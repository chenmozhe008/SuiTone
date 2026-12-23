"""API 密钥接入：Claude 走原生接口，其余各家走 OpenAI 兼容接口；密钥只由调用方在内存中提供。"""
import base64
import json
import re
import unicodedata
from urllib.error import HTTPError, URLError
from urllib.parse import urlsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener

# models 只是常见的看图模型，作为默认与提示；各家改名频繁，界面可从服务商拉取完整列表或手填。
# schema=True 表示支持 json_schema 结构化输出，其余用 json_object 并把 Schema 写进提示词。
CATALOG = [
    dict(id='anthropic', title='Claude', kind='anthropic', base_url='https://api.anthropic.com/v1',
         models=['claude-sonnet-5-5', 'claude-opus-5-5', 'claude-haiku-5-5'], schema=True),
    dict(id='openai', title='OpenAI', kind='openai', base_url='https://api.openai.com/v1',
         models=['gpt-5.5', 'gpt-5.5-mini'], schema=True),
    dict(id='gemini', title='Gemini', kind='openai',
         base_url='https://generativelanguage.googleapis.com/v1beta/openai',
         models=['gemini-3-flash', 'gemini-3-pro'], schema=True),
    dict(id='qwen', title='通义千问', kind='openai', base_url='https://dashscope.aliyuncs.com/compatible-mode/v1',
         models=['qwen3-vl-plus', 'qwen3-vl-flash'], schema=False),
    dict(id='doubao', title='豆包', kind='openai', base_url='https://ark.cn-beijing.volces.com/api/v3',
         models=['doubao-seed-1-6-vision-250815'], schema=False),
    dict(id='deepseek', title='DeepSeek', kind='openai', base_url='https://api.deepseek.com',
         models=['deepseek-flash'], schema=False),
    dict(id='zhipu', title='智谱 GLM', kind='openai', base_url='https://open.bigmodel.cn/api/paas/v4',
         models=['glm-4.5v'], schema=False),
    dict(id='kimi', title='Kimi', kind='openai', base_url='https://api.moonshot.cn/v1',
         models=['kimi-latest'], schema=False),
    dict(id='custom', title='自定义（OpenAI 兼容）', kind='openai', base_url='', models=[], schema=False),
]
BY_ID = {item['id']: item for item in CATALOG}


class _NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def _open(request, timeout):
    return build_opener(_NoRedirect()).open(request, timeout=timeout)


def public_catalog():
    return [dict(id=p['id'], title=p['title'], models=p['models'], base_url=p['base_url'],
                 needs_base_url=not p['base_url']) for p in CATALOG]


def resolve(data):
    """校验并整理调用参数；返回 (provider, key, model, base_url)。"""
    provider = BY_ID.get(data.get('provider'))
    if provider is None:raise ValueError('请选择可用的对话引擎')
    key = data.get('api_key')
    key = clean_key(key) if isinstance(key, str) else None
    if not key or len(key) > 512:
        raise ValueError('请先配置 '+provider['title']+' API 密钥')
    model = data.get('model') or (provider['models'][0] if provider['models'] else '')
    if not isinstance(model, str) or not 0 < len(model.strip()) <= 128:raise ValueError('请填写模型名称')
    base_url = provider['base_url'] or data.get('base_url') or ''
    if not isinstance(base_url, str) or len(base_url) > 300:raise ValueError('接口地址无效')
    parts = urlsplit(base_url.strip())
    local = parts.hostname in ('127.0.0.1', 'localhost')
    if not parts.hostname or not (parts.scheme == 'https' or (parts.scheme == 'http' and local)):
        raise ValueError('接口地址需以 https:// 开头（本机服务可用 http://localhost）')
    return provider, key, model.strip(), base_url.strip().rstrip('/')


def _name(provider):
    return provider['title'].split('（')[0]


def clean_key(key):
    """去掉粘贴时混进来的空白、零宽字符，并把全角字母数字转半角；密钥本身只含 ASCII。"""
    text = unicodedata.normalize('NFKC', key)
    return ''.join(c for c in text if c.isascii() and c.isprintable() and not c.isspace())


def _read_error(exc, key):
    """读服务商返回的错误原文，返回（给用户看的详情，错误码，未脱敏的原话）。"""
    try:
        body = json.loads(exc.read(8192))
        error = body.get('error', body) if isinstance(body, dict) else body
        if isinstance(error, dict):
            code = str(error.get('code') or error.get('type') or '')
            message = str(error.get('message') or '')
        else:
            code, message = '', str(error or '')
    except Exception:
        return '', '', ''
    raw = message.strip()
    if key and len(key) > 4: message = message.replace(key, '****'+key[-4:])
    shown = message.strip()[:200]
    return (('（服务商返回：'+shown+'）') if shown else ''), code, raw


def _detail(exc, key):
    """取服务商返回的错误原话，便于判断原因；抹掉其中可能出现的密钥。"""
    return _read_error(exc, key)[0]



def _send(request, provider, opener, timeout=90, limit=2*1024*1024, key=''):
    name = _name(provider)
    try:
        with opener(request, timeout=timeout) as response:
            return response.read(limit)
    except HTTPError as exc:
        detail, code, raw = _read_error(exc, key)
        if exc.code == 401:raise ValueError(name+' 不认这个密钥'+(detail or '，请核对是否完整复制')) from None
        if exc.code == 403:raise ValueError(name+' 拒绝访问，密钥可能没有开通这个模型'+detail) from None
        if exc.code == 402:raise ValueError(name+' 账户余额不足'+detail) from None
        if exc.code == 404:raise ValueError(name+' 找不到这个模型或接口地址，请检查模型名称'+detail) from None
        if exc.code == 429:
            # 方舟的 429 有两种：真限流，和「安心体验模式」下免费额度用完导致模型服务被暂停。
            # 后者等多久都不会好，必须去控制台关掉该模式或调高用量上限，所以提示要分开。
            blob = (code+' '+raw+' '+detail).lower()
            if re.search(r'setlimitexceeded|set usage limit|has been paused|model activation|safe experience|用量上限|服务暂停', blob):
                raise ValueError(name+' 这个模型的免费额度已用完，平台把这个模型的服务暂停了。'
                                 '去火山方舟控制台「开通管理」页，把该模型的用量上限调高、或关掉「安心体验模式」；'
                                 '也可以先换成列表里的其它模型。'
                                 '控制台：https://console.volcengine.com/ark/region:ark+cn-beijing/openManagement'
                                 +detail) from None
            if re.search(r'request burst|system protection|slow down traffic', blob):
                raise ValueError(name+' 触发了火山方舟服务端突发限流保护，请先等 15–30 秒再重试（不要连点）；'
                                 '若持续触发，可在设置里切换其他 Seedream 模型，或去火山方舟控制台查看并发与限额'
                                 +detail) from None
            raise ValueError(name+' 请求太频繁，等几十秒再试；如果一直失败，去控制台看下用量和限额'+detail) from None
        if exc.code == 400:
            hint = '所选模型不支持这个请求或参数' if re.search(r'not supported|unsupported|不支持的参数', detail, re.I) else '请求内容或参数不被接受'
            raise ValueError(name+' 拒绝了请求，'+hint+detail) from None
        raise ValueError(name+' API 未完成请求（HTTP '+str(exc.code)+'）'+detail) from None
    except (URLError, TimeoutError, OSError):
        raise ValueError('无法连接 '+name+' API，请检查网络后重试') from None


def _check(images, image_consent, cancel, provider):
    if not isinstance(image_consent, bool):raise ValueError('图片发送开关无效')
    if images and not image_consent:raise ValueError('尚未允许向 '+_name(provider)+' 发送照片')
    if cancel is not None and cancel.is_set():raise InterruptedError()


def _payload(body):
    payload = json.dumps(body, ensure_ascii=False).encode('utf-8')
    if len(payload) > 30*1024*1024:raise ValueError('图片预览过多，请减少所选照片')
    return payload


def _json_text(text):
    if not isinstance(text, str):
        raise ValueError('empty')
    cleaned = re.sub(r'<think>.*?</think>', '', text, flags=re.S | re.I).strip()
    if '```' in cleaned:
        m = re.search(r'```(?:json)?\s*\n(.*?)```', cleaned, flags=re.S | re.I)
        if m:
            cleaned = m.group(1).strip()
        elif cleaned.startswith('```'):
            cleaned = cleaned.split('\n', 1)[1] if '\n' in cleaned else ''
            cleaned = cleaned.rsplit('```', 1)[0].strip()
    for candidate in (cleaned, re.sub(r',\s*([}\]])', r'\1', cleaned)):
        try:
            obj = json.loads(candidate)
            if isinstance(obj, dict):
                return obj
        except ValueError:
            pass
    # 扫描最外层平衡的大括号 JSON 对象，容错模型在 JSON 前后附加说明文字
    start = cleaned.find('{')
    while start != -1:
        depth = 0
        in_str = False
        esc = False
        for idx in range(start, len(cleaned)):
            ch = cleaned[idx]
            if in_str:
                if esc: esc = False
                elif ch == '\\': esc = True
                elif ch == '"': in_str = False
                continue
            if ch == '"': in_str = True
            elif ch == '{': depth += 1
            elif ch == '}':
                depth -= 1
                if depth == 0:
                    snippet = cleaned[start:idx + 1]
                    for cand in (snippet, re.sub(r',\s*([}\]])', r'\1', snippet)):
                        try:
                            obj = json.loads(cand)
                            if isinstance(obj, dict):
                                return obj
                        except ValueError:
                            pass
                    break
        start = cleaned.find('{', start + 1)
    raise ValueError('not json object')


def invoke(data, prompt, schema, images=(), *, cancel=None, opener=_open):
    provider, key, model, base_url = resolve(data)
    image_consent = data.get('image_consent', False)
    _check(images, image_consent, cancel, provider)
    if provider['kind'] == 'anthropic':
        from anthropic_provider import invoke as claude
        return claude(key, prompt, schema, images, image_consent=image_consent, model=model,
                      cancel=cancel, opener=opener)
    content = [dict(type='text', text=prompt if provider['schema'] else
                    prompt+'\n只输出一个 JSON 对象，不要其他文字，严格符合以下 JSON Schema：\n'
                    +json.dumps(schema, ensure_ascii=False))]
    for image in images:
        content.append(dict(type='text', text=image['label']))
        content.append(dict(type='image_url', image_url=dict(
            url='data:image/jpeg;base64,'+base64.b64encode(image['data']).decode('ascii'))))
    messages = [dict(role='user', content=content)]
    for attempt in range(2):
        body = dict(model=model, messages=messages,
                    response_format=dict(type='json_schema', json_schema=dict(name='plan', strict=True, schema=schema))
                    if provider['schema'] else dict(type='json_object'))
        if provider['id'] == 'deepseek' or model.lower().startswith('deepseek'):
            body['thinking'] = dict(type='disabled')
        request = Request(base_url+'/chat/completions', data=_payload(body), method='POST', headers={
            'Content-Type':'application/json', 'Authorization':'Bearer '+key})
        response_bytes = _send(request, provider, opener, key=key)
        if cancel is not None and cancel.is_set():raise InterruptedError()
        try:
            choice = json.loads(response_bytes)['choices'][0]
            reason = choice.get('finish_reason')
            if reason == 'length':
                raise ValueError(_name(provider)+' 的回复被截断，请简化要求或减少一次生成的方案')
            if reason not in ('stop', None):
                raise ValueError(_name(provider)+' 未完整返回回复（结束原因：'+str(reason)[:40]+'）')
            return _json_text(choice['message']['content'])
        except ValueError as exc:
            if str(exc).startswith(_name(provider)): raise
            if attempt == 0 and opener is _open:
                messages = [dict(role='user', content=content),
                            dict(role='user', content='上一次输出无法解析为 JSON。请严格只输出一个合法 JSON 对象，不要任何解释、Markdown 代码块或多余文字。')]
                continue
            raise ValueError(_name(provider)+' 返回的内容不是有效的结构化回复，请重试或更换模型') from None
        except (KeyError, IndexError, TypeError, AttributeError):
            raise ValueError(_name(provider)+' 返回的内容不完整，请重试或更换模型') from None


def list_models(data, *, opener=_open):
    """从服务商读取可用模型名，供界面挑选；不判断是否支持看图。"""
    provider, key, _, base_url = resolve(dict(data, model=data.get('model') or 'x'))
    headers = {'anthropic-version':'2023-06-01', 'x-api-key':key} if provider['kind'] == 'anthropic' \
        else {'Authorization':'Bearer '+key}
    response_bytes = _send(Request(base_url+'/models', headers=headers), provider, opener, timeout=20, key=key)
    try:
        items = json.loads(response_bytes)['data']
        names = sorted({str(item['id']).removeprefix('models/') for item in items if item.get('id')})
    except (KeyError, TypeError, ValueError):
        raise ValueError(_name(provider)+' 没有返回模型列表，可直接填写模型名称') from None
    return dict(models=names[:300])


def vision_check(data, *, opener=_open):
    """看图能力测试：只发一张程序生成的左红右蓝小图（不发用户照片），模型答对两边颜色才算能看图。"""
    from io import BytesIO
    from PIL import Image
    image = Image.new('RGB', (64, 64), (220, 30, 30))
    image.paste(Image.new('RGB', (32, 64), (30, 60, 220)), (32, 0))
    buffer = BytesIO(); image.save(buffer, 'JPEG', quality=95)
    schema = dict(type='object', additionalProperties=False, required=['left', 'right'],
                  properties=dict(left=dict(type='string'), right=dict(type='string')))
    prompt = '这是一张测试图。分别用一个中文颜色词回答左半边和右半边的颜色，只输出 JSON：{"left":"…","right":"…"}'
    try:
        answer = invoke(dict(data, image_consent=True), prompt, schema,
                        [dict(label='测试图', data=buffer.getvalue())], opener=opener)
    except ValueError as exc:
        return dict(vision=False, detail=str(exc))
    left, right = str(answer.get('left', '')), str(answer.get('right', ''))
    ok = '红' in left and '蓝' in right
    return dict(vision=ok, detail='答对了测试图的颜色' if ok else f'模型回答「{left}／{right}」，看不清测试图')
