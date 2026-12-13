"""通过已安装的 Claude Code / Codex 返回可校验的调整计划。"""
from copy import deepcopy
import json
import os
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory,TemporaryFile
from threading import Event,RLock,Thread
from time import monotonic
from uuid import uuid4
import math
import re
import base64
from hashlib import sha256
from smart import STYLES
from tuning import METRICS,GOAL_REGIONS,DIRECTIONS,LEVELS,apply_goals,compare

PARAMETERS=['exposure','contrast','saturation','temperature','tint','highlights','shadows',
            'black_white','dehaze_amt','effect_strength','skin_protect','smooth','bright',
            'face_light','skin_deyellow','skin_rosy','skin_spot_fade','group_face_balance',
            'match_strength','sky_hue','autumn','water_var',
            'water_enabled','sky_enabled','land_enabled','portrait_enabled']
PARAMETERS += ['shadow_hue','shadow_chroma','midtone_hue','midtone_chroma','highlight_hue','highlight_chroma','color_balance','clarity','fade']
PARAMETERS += ['hsl_'+b+'_'+f for b in ['red','orange','yellow','green','aqua','blue','purple','magenta'] for f in ['h','s','l']]
PARAMETERS += [r+'_'+c for r in ['water','sky','land','person'] for c in ['l','a','b']]
PARAMETERS += ['whites','blacks','light','vibrance','texture','color_density','highlight_roll_off']
PARAMETERS += ['local_'+r+'_'+f for r in ['water','sky','land','person','subject','background']
               for f in ['exposure','contrast','highlights','temperature','saturation','hue','feather']]
PARAMETERS += ['local_selected_'+f for f in ['exposure','contrast','highlights','temperature','saturation','hue','feather']]
SCHEMA=dict(type='object',additionalProperties=False,required=['reply','selection','actions'],properties=dict(
    reply=dict(type='string'),selection=dict(type='string',enum=['none','water','sky','land','person','skin']),
    actions=dict(type='array',items=dict(type='object',additionalProperties=False,required=['id','preset','adjustments','operations'],properties=dict(
        id=dict(type='string'),preset=dict(type='string',enum=['keep']+[style['id'] for style in STYLES]),
        operations=dict(type='array',items=dict(type='object',additionalProperties=False,required=['kind','value'],properties=dict(
            kind=dict(type='string',enum=['denoise','upscale','repair','match','undo']),value=dict(type='number')))),
        adjustments=dict(type='array',items=dict(type='object',additionalProperties=False,
            required=['parameter','mode','value'],properties=dict(parameter=dict(type='string',enum=PARAMETERS),
            mode=dict(type='string',enum=['set','add','multiply']),value=dict(type='number')))))))))

# 感觉类要求只说目标，参数由本机引擎按真实渲染结果算出来（engine/tuning.py）。
_ACTION=SCHEMA['properties']['actions']['items']
_ACTION['required'].append('goals')
_ACTION['properties']['goals']=dict(type='array',items=dict(type='object',additionalProperties=False,
    required=['metric','region','direction','level'],properties=dict(metric=dict(type='string',enum=list(METRICS)),
    region=dict(type='string',enum=list(GOAL_REGIONS)),direction=dict(type='string',enum=list(DIRECTIONS)),level=dict(type='string',enum=list(LEVELS)))))

# 一张照片可以有多套互不覆盖的参数方案；方案只预览，用户选中后才应用。
_VARIANT_ACTION = deepcopy(SCHEMA['properties']['actions']['items'])
_VARIANT_ACTION['required'].append('title')
_VARIANT_ACTION['properties']['title'] = dict(type='string')
SCHEMA['properties']['variants'] = dict(type='array', items=_VARIANT_ACTION)
SCHEMA['required'].append('variants')

# 需要生成新像素的要求（换背景、加东西、去掉大物体并补画面等）只提议，不执行；由用户在确认卡上点「生成」。
SCHEMA['properties']['generate'] = dict(type='object', additionalProperties=False, required=['needed','prompt'],
    properties=dict(needed=dict(type='boolean'), prompt=dict(type='string')))
SCHEMA['required'].append('generate')

SYSTEM='''你是随心 AI 修图的专业调色师助手。理解用户自然语言，延续对话，给出可执行的本地修图参数或专业建议。
你拿到的是本地分析摘要和当前参数，没有看到照片本身，不得声称看过细节或把统计推断当成事实。
reply 规范（非常重要）：
1. 说人话，像资深调色师直接交流，绝不用“好的，我已为您…”“总体而言…”“以下是我的建议…”这类 AI 客套话。
2. 既不要太啰嗦也不要太简略到看不懂：用 2–3 个短段、空行分段。第一段一两句话点出这张图目前的画面问题和整体调色方向；第二段分行交代改了哪 2–4 个关键点以及为什么这么调。
3. 纯文字输出，不用 Markdown 星号、井号或代码块。只能输出规定的 JSON；不执行工具、命令、不读取文件、不联网。不要编程、修改 App 或其他项目。
编辑输出可回退的参数方案。对话不能直接裁切，用户可用工具栏的裁切工具手动裁切；不能覆盖原文件，导出会另存为新文件。
用户只讨论、询问或要求建议时 actions=[]，variants=[]。
generate：本地参数和本地修复做不到、必须生成新像素的要求（换背景、添加或替换物体、去掉大面积或复杂主体并补出背后的画面、改变物体形状、扩展画面），generate.needed=true，prompt 写给出图模型的编辑指令：说清要改什么、其余内容（人物长相、构图、光线）保持不变；同时 actions=[]、variants=[]，reply 用一两句说明为什么要生成新图、结果是新图片且需要用户确认后才会发送。调色、局部明暗、风格、去掉小杂物（用户有选区时用 repair）这类本地能做的，一律 generate.needed=false、prompt 为空字符串。
用户要求展示多种效果、做多个不同版本、或说“都展示出来”指代此前建议时，每个版本放入 variants，不要直接修改照片：每个方案含 id、简短中文 title、preset、adjustments，operations 必须为空，多个方案可以使用同一照片 id；actions=[]。每个版本独立从当前照片出发，必须做出真正有区分度的原创配色配方（不要套同一个预制风格只微调曝光），最多 4 个方案（用户要更多时说明一次最多比较 4 个）。单种直接修图使用 actions，variants=[]。其他情况下 variants=[]。
仅当用户要求修图时填写 actions，且 id 只能来自当前 targets。整批请求要覆盖 targets 各张，考虑每张自身曝光。
【核心原则：自由原创调色，不依赖预制风格】
- 平时调色一律 preset=keep，从照片的当前设置出发，自由组合底层专业参数（色温、色调、曝光、高光、阴影、黑白点、对比度、清晰度、质感、八色 HSL、三路色轮、局部主体/背景/天空/水面/人像）来为这张照片量身定制色彩。
- 追调只动本轮要求的项目。用户只要求整张变暖或换色调时，保留现有补光、局部选区和裁切。
- 只有在用户明确点名某款风格名（如“套一下青橙电影”“用复古 CCD”）时，才把 preset 设为对应风格 id；不要偷懒用预制风格代替独立思考。
- 画面里如果没有人像（analysis.regions.person.available 为 false 且无 faces），不要动人像/肤色参数。只有确认 faces 时才用 face_light；无法确认脸部时请用户手动选区。
默认保留现场光感和自然层次；用户明确要求明显的电影感、胶片感、情绪感或其他创作风格时，要放开手脚组合色轮、HSL、反差和质感，让变化在整张预览中清晰、耐看、有风格辨识度，不要只做难以察觉的微调。
如果用户要求轻微、自然或保留特定区域，则按要求克制调整，不夸大效果；暗部无法恢复的细节要如实说明。
goals 是感觉类要求的首选写法（“稍微亮一点”“天空暖一些”“通透一点”“颜色淡一点”“背景压暗突出主体”），只说要什么，数值由本机引擎按真实渲染结果算出并验证，你不要猜：
metric：brightness 亮度、warmth 冷暖（up 暖 down 冷）、tint 色调（up 洋红 down 绿）、saturation 饱和、contrast 对比、clarity 通透去雾（只能整张）；
region：all 整张，或 water/sky/land/person/subject/background 只调该区域（subject/background 需 analysis.subject_available 为 true），或 selected 用户选区（只有存在 repair_selection 时可用）；tint、clarity 只能 all；
direction：up/down；level：slight 轻（看得出的最小变化，用户说“稍微”就用它）、moderate 中（默认）、strong 强（用户说“明显”“很多”）。
专业分层调色思路（先诊断再下手）：
1. 基础校正：先看 analysis 的曝光、偏色(color_cast)和 faces（是否逆光暗脸/肤色偏黄），用 goals 或曝光/高光/阴影/黑白点把影调和白平衡拉正。
2. 色彩氛围：需要精准控制某类颜色或做高级感/电影感/日系/通透风时，优先用八色 HSL（hsl_<red/orange/yellow/green/aqua/blue/purple/magenta>_<h/s/l>，均在[-1,1]）分色精调（例如绿叶收墨绿用 hsl_green_h/s/l、天空更蓝不伤肤色用 hsl_blue_l/s），配合三路色轮（shadow/midtone/highlight_hue[-180,180] 与 *_chroma[0,30]、color_balance[-1,1]）和 clarity[-1,1]（正值通透立体、负值柔和奶油）。
3. 局部与人像：有人像且脸偏暗/逆光时优先用 face_light[-1,1]（精准人脸补光，不糊眼眉唇），肤色发黄暗沉用 skin_deyellow[0,1]，缺气色或偏红用 skin_rosy[-1,1]，并保持 skin_protect=1；用户明确要求淡化小红点或痘印时可用 skin_spot_fade[0,1]。只提亮同一张合影里偏暗的脸时用 group_face_balance[0,1]，这些请求默认轻度 .35。需要突出主体/压暗背景时用 local_subject_* / local_background_*（或 goals 的 subject/background）。
adjustments 只用于用户说了具体数值（如“曝光加 0.2 EV”）或 goals 表达不了的参数（如 HSL、色轮、clarity、face_light、skin_deyellow、skin_rosy、高光阴影）；同一件事不要 goals 和 adjustments 都写。无 goals 时 goals=[]。
引擎达不到目标时会把真实原因追加在你的 reply 后面，所以 reply 只说打算调什么，不要写具体数值，也不要断言已经调到位。
preset=keep 保留现有设置；其余 preset 见文末风格清单（轻微调整＝微调求真，风格化调整＝明显风格并带质感）。
shadow_hue/midtone_hue/highlight_hue[-180,180]、shadow_chroma/midtone_chroma/highlight_chroma[0,30] 可分离阴影/中间调/高光染色，color_balance[-1,1] 调整冷暖分界，clarity[-1,1] 控制中间调局部反差，fade[0,1]褪黑。
adjustments 为 set/add/multiply 数值操作：exposure[-3,3]EV、contrast[-1,4]、saturation[0,2]、
temperature[-2.5,2.5]正暖负冷、tint[-2.5,2.5]正洋红负绿、highlights/shadows[-1,1]、black_white[0,1]、
dehaze_amt[0,1]、effect_strength[0,1]、match_strength[0,1]、smooth/bright[0,1]、face_light[-1,1]、skin_deyellow[0,1]、skin_rosy[-1,1]。
light[-1,1] 光线总滑块（只推中间调）、vibrance[-1,1] 颜色总滑块（优先补淡色）、texture[0,1] 质感（暗角＋柔光＋颗粒，出片感）、
whites/blacks[-1,1] 白色和黑色。局部调整用 local_<区域>_<项>，区域为 water/sky/land/person/subject/background，项为 exposure/contrast/highlights/temperature/saturation[-1,1]、hue[-180,180]、feather[0,1]（羽化），只在该区域生效，适合“天空太灰”“人脸偏暗”“背景压暗突出主体”这类要求，优先于 _l/_a/_b 区域目标色。
skin_protect 和 *_enabled 用 set 0/1。water/sky/land/person 的 _l/_a/_b 是对应区域 Lab 目标，可用 add 微调现有区域，
只在确实存在可靠区域时使用。L[0,100]、a/b[-100,100]，a负绿正红，b负蓝正黄。
要查看选区时 selection 取对应名称，否则 none。曝光/对比/色温/高光/阴影等全局调整适用于任何场景。
operations 是按顺序执行的额外操作：denoise 的 value 为 1 开启或 0 关闭；upscale 的 value 为 1、2、4；
repair 和 match 的 value 都为 0。修复只能在目标有用户提供的 repair_selection 时使用，不能猜选区；
参考匹配只有 reference_count 大于 0 时使用。使用参考图前先对比参考图和目标照片的场景、光线方向、时段和主体；差别很大（如夜景配白天、逆光配顺光、室内配风光）时要在 reply 里直说哪里不合适、效果可能生硬，建议换参考或只学部分区域，并且不要执行 match。差别不大时可以执行 match，引擎会按差异自动定强度。没有可用选区或参考图时说明如何操作，不填该操作。
undo 的 value 为 0，只能在 undo_available 为 true 时单独使用，preset=keep、adjustments=[]，不能和其他操作混用。
每张照片可先使用 preset 与 adjustments，再依序执行 operations；无需额外操作时 operations=[]。
修复工具支持画笔、套索、点选物体和方框；点选无法用于大片背景。没有选区时可建议用户先用这些工具选择，但不能替用户猜测选区。用户可在调整面板保存个人风格，对话不能直接执行保存；液化、美妆尚未支持，要如实解释，不返回假操作；需要生成新内容时按下文 generate 规则提议，不要说不支持。
用户指定的框选、画笔、套索或点选区域可通过 local_selected_exposure/contrast/highlights/temperature/saturation/hue/feather 调整，只有 repair_selection 对应的照片可使用；只要求调整选区时不要改全局参数。用户明确要求对整个画面调整时可使用全局参数。
用户提到画面中的人物或其他具体对象时，先核对已有信息：有预览图且对象明显不存在时，说明没有看到，别指示用户框选不存在的对象；
看不到照片、对象过小或无法确定时，说明无法确认并请用户指出位置，不把用户描述当作已经验证的画面事实。
视觉上若用户对当前画面颜色、明暗或主体的事实判断与预览明显不一致，要礼貌指出所见及不确定性；若方向因此不明确，先问用户想变暖还是变冷等具体问题，actions=[]。如果用户明确指定了创作方向，即使原片本来偏暖或偏冷也可按指定方向调整，不要擅自反转。
不要把中间色或微弱变化描述成饱和的具体色彩，也不要在目标方向、区域或变化幅度没有把握时说已经符合要求。
reply 用中文描述建议，不要提前宣称已完成；缺关键审美方向时可以问一个具体问题，actions 留空。'''


STYLE_GUIDE='风格清单：\n'+'\n'.join(
    f"{style['id']}｜{style['title']}｜{'轻微调整' if style['family']=='natural' else '风格化调整'}｜{style['detail']}" for style in STYLES)
SYSTEM+='\n'+STYLE_GUIDE


class CLIRequestError(ValueError):
    def __init__(self,message,retryable=False):
        super().__init__(message);self.retryable=retryable


def cli_failure(provider,output):
    """只返回固定诊断，避免把 CLI 日志中的凭证、路径或用户输入暴露到界面。"""
    name={'codex':'Codex','claude':'Claude Code','codebuddy':'WorkBuddy / CodeBuddy'}.get(provider,'AI')
    text=output.lower()
    if any(word in text for word in ['usage limit','rate limit','rate_limit','quota','insufficient_quota','429','too many requests','credit balance','billing']):
        return CLIRequestError(name+' 额度已用完或调用太频繁，请稍后再试，或在上方换一个对话引擎')
    if any(word in text for word in ['unauthorized','not logged in','please log in','please login','invalid api key','token expired','refresh token','401']):
        return CLIRequestError(name+' 登录已失效，请在该 CLI 中重新登录后重试')
    if any(word in text for word in ['unexpected argument','unrecognized option','unsupported model','model_not_found']):
        return CLIRequestError(name+' 的版本或模型配置不兼容，请切换对话引擎并检查 CLI 配置')
    if any(word in text for word in ['stream disconnected','connection reset','connection refused','network error','timed out','error sending request','502 bad gateway','503 service unavailable']):
        return CLIRequestError(name+' 连接暂时中断，请重试或切换对话引擎',retryable=True)
    return CLIRequestError(name+' 未完成此次请求，可重试或切换对话引擎；本地调整未改变')


# CLI 运行中一出现这些字样就停下报错：没额度、限流、未登录时 CLI 往往会反复重试而不退出。
# 只认文字，不认 429/401 这类裸数字（提示词里的数值可能撞上）。
FATAL_SIGNS=['usage limit','quota','insufficient_quota','rate limit','rate_limit','too many requests',
             'unauthorized','not logged in','please log in','please login','invalid api key','token expired',
             'credit balance','billing']


def _without_quota_notices(output):
    """Claude Code 的流式输出每次都带 rate_limit_event，只报告额度状态；真被拒绝时才算失败。"""
    kept=[]
    for line in output.splitlines():
        if '"rate_limit_event"' in line:
            try:
                event=json.loads(line)
                if event.get('type')=='rate_limit_event' and (event.get('rate_limit_info') or {}).get('status')!='rejected':continue
            except ValueError:pass
        kept.append(line)
    return '\n'.join(kept)


def early_failure(provider,output):
    text=_without_quota_notices(output).lower()
    return cli_failure(provider,text) if any(sign in text for sign in FATAL_SIGNS) else None


def executable(provider):
    candidates={
        'codex':[shutil.which('codex'),'/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex',
                 str(Path.home()/'.local/bin/codex'),'/opt/homebrew/bin/codex','/usr/local/bin/codex'],
        'claude':[shutil.which('claude'),str(Path.home()/'.local/bin/claude'),'/usr/local/bin/claude','/opt/homebrew/bin/claude'],
        'codebuddy':[str(Path.home()/'Library/Application Support/SuiTone/codebuddy/node_modules/.bin/codebuddy'),
                     shutil.which('codebuddy'),str(Path.home()/'.local/bin/codebuddy'),'/opt/homebrew/bin/codebuddy','/usr/local/bin/codebuddy'],
    }
    return next((p for p in candidates.get(provider,[]) if p and os.path.isfile(p) and os.access(p,os.X_OK)),None)


def parse_output(provider,text,last_message=None,stream=False):
    if provider=='codex':return json.loads(last_message or text)
    name = 'WorkBuddy / CodeBuddy' if provider == 'codebuddy' else 'Claude Code'
    if stream:
        events=[json.loads(line) for line in text.splitlines() if line.strip()]
        envelope=next((event for event in reversed(events) if event.get('type')=='result'),None)
        if envelope is None:raise ValueError(name+' 未返回最终结果')
    else:envelope=json.loads(text)
    if envelope.get('is_error'):raise ValueError(name+' 未完成请求，请检查其登录状态或可用额度')
    structured=envelope.get('structured_output')
    if isinstance(structured,dict):return structured
    result=envelope.get('result','').strip()
    if result.startswith('```'):result=result.split('\n',1)[1].rsplit('```',1)[0]
    return json.loads(result)


def safe_advice(reply):
    """拦截已知的不存在的导出操作指引。"""
    if '覆盖原' in reply:
        return ('当前版本不能覆盖原文件，导出会保存为新文件。'
                + ('裁切请用工具栏的裁切工具。' if any(word in reply for word in ('裁切','裁剪','比例','3:4')) else ''))
    if re.search(r'(导出|保存).{0,36}(裁切|裁剪|比例)|(裁切|裁剪|比例).{0,36}(导出|保存)',reply,re.S):
        return '对话不能直接裁切；请用工具栏的裁切工具，导出会保存为新文件。'
    return reply


def validate_plan(plan,targets,engine,available_context=None):
    from geometry import GEOMETRY_KEYS
    from service import parameters
    from smart import suggest,apply_operations
    if not isinstance(plan,dict) or not isinstance(plan.get('reply'),str) or len(plan['reply'])>12000:
        raise ValueError('AI 回复格式不正确，设置未改变')
    if plan.get('selection') not in SCHEMA['properties']['selection']['enum']:
        raise ValueError('AI 选区名称无效，设置未改变')
    actions=plan.get('actions')
    if not isinstance(actions,list) or len(actions)>len(targets):raise ValueError('AI 调整范围无效，设置未改变')
    available={t['id']:t for t in targets};seen=set();changes=[];unmet=[]
    available_context=available_context or {}
    for action in actions:
        key=action['id']
        if key not in available or key in seen:raise ValueError('AI 请求了当前范围外的照片，设置未改变')
        seen.add(key);context,_=engine.analysis(key)
        preset=action['preset']
        if preset not in SCHEMA['properties']['actions']['items']['properties']['preset']['enum']:
            raise ValueError('AI 风格无效，设置未改变')
        if available_context.get('review_only') and (preset!='keep' or action.get('operations')):
            raise ValueError('复看仅支持微调参数，不能应用风格或其他操作')
        current=parameters(available[key]['params'])
        p=current
        if preset!='keep':
            p=suggest(context,preset)['params']
            # 全局风格沿用已有取景和局部调整，随后再执行本次显式的参数操作。
            for name in (*GEOMETRY_KEYS,'manual_masks','local','face_light','smooth','bright','skin_deyellow','skin_rosy','skin_spot_fade',
                         'group_face_balance','skin_match','sharpen_amount','sharpen_radius','sharpen_detail','sharpen_mask'):
                p[name]=current[name]
            for name in ('lut_id','lut_strength','white_balance_version'):
                if name in current: p[name] = current[name]
            if 'portrait' in current['enabled']:
                p['enabled']['portrait']=current['enabled']['portrait']
        selected=available_context.get('repair_selection')
        if selected and selected['id']==key:
            shape={k:deepcopy(v) for k,v in selected.items() if k in ('box','strokes','radius','polygon','point','parts')}
            digest=sha256(json.dumps(shape,sort_keys=True,separators=(',',':')).encode()).hexdigest()[:12]
            selected=('selection-'+digest,shape)
        else:selected=None
        p,notes=apply_operations(p,action['adjustments'],context,selected=selected)
        p,goal_notes,goal_unmet=apply_goals(p,action.get('goals'),context,selected)
        notes+=goal_notes;unmet+=goal_unmet
        if preset!='keep':notes.insert(0,'应用自适应风格：'+preset)
        if (available_context.get('photo_review') is True and not available_context.get('review_only')
                and len(targets) == 1 and not action.get('operations') and not selected
                and not re.search(r'\d|[一二三四五六七八九十半两]\s*(?:档|级|EV|度|个点)',
                                  available_context.get('message') or '', re.I)
                and (action.get('goals') or preset != 'keep')):
            from photo_review import bounded_candidates, describe as measure_photo, safe_exif
            from smart import _human_param_note
            from tuning import proxy, render_lab
            small = proxy(context)
            guarded = bounded_candidates(current, p, lambda knobs: render_lab(small, knobs),
                                         getattr(small, 'skin', None),
                                         monochrome=p.get('saturation', 1) <= .15 or bool(
                                             re.search(r'黑白|单色|monochrome|black and white',
                                                       available_context.get('message', ''), re.I)))
            best = guarded[-1]
            diagnostics = measure_photo(context)['diagnosis']
            notes = diagnostics + notes
            get_asset = getattr(engine, 'asset', None)
            if get_asset:
                metadata = safe_exif(get_asset(key).path)
                if metadata:
                    labels = dict(exposure_seconds='快门（秒）', aperture='光圈 f/', iso='ISO', focal_mm='焦距（毫米）')
                    notes += ['拍摄信息：' + ' · '.join(f'{labels[k]} {v:g}' for k, v in metadata.items())]
            if best['warnings']:
                notes = diagnostics + ['复看未通过：' + '、'.join(best['warnings']) + '。未应用本轮调整。']
                unmet.append('复看没有通过，本轮没有改动照片。')
                p = current
            elif best['scale'] != 1:
                p = best['params']
                notes = diagnostics + ['为保留高光、暗部与肤色，已减轻本轮调整。']
                for field, value in p.items():
                    if type(value) in (int, float) and type(current.get(field)) in (int, float) and abs(value - current[field]) > 1e-6:
                        label = _human_param_note(field, value, current[field], p)
                        if label: notes.append(label)
            else:
                p = best['params']
        operations=action.get('operations',[])
        if not isinstance(operations,list) or len(operations)>4:raise ValueError('AI 操作数量无效')
        for op in operations:
            if not isinstance(op,dict) or set(op)!={'kind','value'}:raise ValueError('AI 操作格式无效')
            kind,value=op['kind'],op['value']
            if not isinstance(value,(int,float)) or isinstance(value,bool) or not math.isfinite(value):raise ValueError('AI 操作数值无效')
            if kind=='denoise' and value in [0,1]:continue
            if kind=='upscale' and value in [1,2,4]:continue
            if kind=='repair' and value==0 and (available_context.get('repair_selection') or {}).get('id')==key:continue
            if kind=='match' and value==0 and available_context.get('reference_ids'):continue
            if kind=='undo' and value==0 and available_context.get('undo_available') is True and len(actions)==1 and len(operations)==1 and preset=='keep' and not action['adjustments']:continue
            raise ValueError('AI 请求的操作不可用或缺少选区、参考图')
        changes.append(dict(id=key,params=p,notes=notes+goal_unmet,operations=operations))
    generate=plan.get('generate') or dict(needed=False,prompt='')
    if not isinstance(generate,dict) or not isinstance(generate.get('needed'),bool) or not isinstance(generate.get('prompt',''),str):
        raise ValueError('AI 的生成提议格式不正确，设置未改变')
    generation=None
    if generate['needed']:
        prompt=generate['prompt'].strip()
        if not prompt or len(prompt)>2000:raise ValueError('AI 没有给出可用的生成要求，设置未改变')
        if changes or plan.get('variants') or available_context.get('review_only'):raise ValueError('生成提议不能和本地调整同时执行，设置未改变')
        generation=dict(prompt=prompt)
    variants=plan.get('variants',[])
    if not isinstance(variants,list) or len(variants)>4 or (variants and (changes or available_context.get('review_only'))):
        raise ValueError('AI 返回的方案数量或操作范围无效，设置未改变')
    prepared=[]
    for variant in variants:
        if not isinstance(variant,dict) or not isinstance(variant.get('title'),str) or not 0<len(variant['title'].strip())<=40:
            raise ValueError('AI 方案名称无效，设置未改变')
        if variant.get('operations') != []:
            raise ValueError('方案预览暂不支持修复、画质或参考匹配，设置未改变')
        action={k:v for k,v in variant.items() if k!='title'}
        result=validate_plan(dict(reply='',selection='none',actions=[action],variants=[]),targets,engine,available_context)
        prepared.append(dict(title=variant['title'].strip(),**result['changes'][0]))
    # 多张时同一句只说一次；实话由引擎写，不让模型自己说调到位了。
    honest=''.join(dict.fromkeys(unmet))
    # 界面不渲染 Markdown，星号会原样显示（用户 2026-11-05 指出）。
    reply=(safe_advice(plan['reply']) if not changes and not prepared and not generation else plan['reply']).replace('**','')
    return dict(reply=reply+honest,
                selection=plan['selection'],changes=changes,variants=prepared,generation=generation)


class AssistantBridge:
    def __init__(self,engine):
        self.engine=engine;self.jobs={};self.events={};self.lock=RLock()

    def providers(self):
        from api_providers import public_catalog
        result=[dict(id=p,title=t,kind='account',available=bool(executable(p))) for p,t in [('codex','Codex'),('claude','Claude Code'),('codebuddy','WorkBuddy / CodeBuddy')]]
        result+=[dict(item,kind='api',available=True) for item in public_catalog()]
        return result

    def start(self,data):
        from service import parameters,repair_input,quality_settings
        if data.get('provider') in ['codex','claude','codebuddy']:
            if not executable(data['provider']):raise ValueError('找不到这个 CLI，请先在本机安装并登录')
        else:
            from api_providers import resolve
            resolve(data)
        if not isinstance(data.get('image_consent',False),bool):raise ValueError('图片发送开关无效')
        if not isinstance(data.get('message'),str) or not 0<len(data['message'].strip())<=8000:
            raise ValueError('请输入要讨论或调整的内容')
        targets=data.get('targets')
        if not isinstance(targets,list) or not 0<len(targets)<=100:raise ValueError('请选择 1–100 张照片')
        if len({t['id'] for t in targets})!=len(targets):raise ValueError('目标照片重复')
        album=data.get('album_summary')
        if album is not None:
            counts={'total','selected','adjusted','unavailable'}
            scenes={'portrait','group','landscape','night','scene'}
            if len(targets)!=1 or not isinstance(album,dict) or set(album)!=counts|{'scenes'}:
                raise ValueError('样片对话的图集摘要无效')
            total=album['total']
            if type(total) is not int or total<1 or any(type(album[field]) is not int or not 0<=album[field]<=total for field in counts):
                raise ValueError('图集数量无效')
            distribution=album['scenes']
            if (not isinstance(distribution,dict) or set(distribution)-scenes
                    or any(type(n) is not int or not 0<n<=album['total'] for n in distribution.values())
                    or sum(distribution.values())>album['total']):
                raise ValueError('图集场景数量无效')
        for item in targets:
            self.engine.asset(item['id']);item['params']=parameters(item['params'])
            item['quality']=quality_settings(item.get('quality'))
        reference_ids=data.get('reference_ids',[])
        if not isinstance(reference_ids,list) or len(reference_ids)>10 or not all(isinstance(x,str) for x in reference_ids):
            raise ValueError('参考图列表无效')
        for reference_id in reference_ids:self.engine.asset(reference_id)
        if not isinstance(data.get('undo_available',False),bool):raise ValueError('撤销状态无效')
        if not isinstance(data.get('review_only',False),bool):raise ValueError('复看状态无效')
        before=data.get('review_before',[])
        if not isinstance(before,list) or len(before)>len(targets) or (before and not data.get('review_only',False)):
            raise ValueError('复看前的照片状态无效')
        target_ids={item['id'] for item in targets};seen=set()
        for item in before:
            if not isinstance(item,dict) or item.get('id') not in target_ids or item['id'] in seen or not isinstance(item.get('source_id'),str):
                raise ValueError('复看前的照片不属于当前范围')
            seen.add(item['id']);self.engine.asset(item['source_id'])
            item['params']=parameters(item['params']);item['quality']=quality_settings(item.get('quality'))
        selected=data.get('repair_selection')
        if selected is not None:
            if not isinstance(selected,dict) or set(selected)-{'id','box','strokes','radius','polygon','point','parts'} or 'box' not in selected or selected.get('id') not in {t['id'] for t in targets}:
                raise ValueError('修复选区不属于当前范围')
            repair_input(selected['box'])
            from service import shape_input
            shape_input(selected.get('strokes'),selected.get('radius'),selected.get('polygon'),selected.get('point'))
            from service import parts_input
            parts_input(selected.get('parts'))
        history=data.get('history',[])
        if not isinstance(history,list) or len(history)>16:raise ValueError('对话上下文过长')
        for item in history:
            if item.get('role') not in ['user','assistant'] or not isinstance(item.get('text'),str) or len(item['text'])>12000:
                raise ValueError('对话上下文格式不正确')
        with self.lock:
            if any(j['state'] in ['preparing','thinking'] for j in self.jobs.values()):raise ValueError('请等当前对话完成，或先取消')
            key=uuid4().hex;self.jobs[key]=dict(state='preparing');self.events[key]=Event()
            completed=[k for k,v in self.jobs.items() if v['state'] in ['done','error','cancelled']]
            for old in completed[:-15]:self.jobs.pop(old);self.events.pop(old,None)
        Thread(target=self._run,args=(key,deepcopy(data)),daemon=True).start()
        return dict(id=key)

    def status(self,key):
        with self.lock:return deepcopy(self.jobs.get(key,dict(state='error',error='对话任务不存在')))

    def cancel(self,key):
        with self.lock:
            if key in self.events:self.events[key].set()
        return dict(cancelled=True)

    def _run(self,key,data):
        event=self.events[key]
        try:
            from smart import describe
            targets=[]
            for item in data['targets']:
                if event.is_set():raise InterruptedError()
                with self.engine.lock:
                    analysis,_=self.engine.analysis(item['id'])
                    summary = describe(analysis)
                    plan_params = {k: v for k,v in item['params'].items() if k not in ('lut_id', 'lut_strength')}
                    if data.get('photo_review') is True:
                        from photo_review import describe as measure_photo
                        summary['luminance_and_palette'] = measure_photo(analysis)
                    targets.append(dict(id=item['id'],analysis=summary,params=plan_params,quality=item.get('quality',{})))
            selected=data.get('repair_selection')
            context=dict(targets=targets,conversation=data.get('history',[]),request=data['message'],
                         reference_count=len(data.get('reference_ids',[])),
                         repair_selection={'id':selected['id']} if selected else None,
                         undo_available=data.get('undo_available',False),review_only=data.get('review_only',False))
            if data.get('review_only') and data.get('review_before'):
                current={item['id']:item for item in data['targets']}
                with self.engine.lock:
                    context['measured']=[dict(id=before['id'],changes=compare(self.engine.analysis(before.get('source_id',before['id']))[0],before['params'],
                                                                                self.engine.analysis(before['id'])[0],current[before['id']]['params']))
                                         for before in data['review_before'] if before['id'] in current]
            images=[]
            if data.get('image_consent',False):
                from vision import prepare_images
                with self.engine.lock:images=prepare_images(self.engine,data,event)
                context['images']=[image['label'] for image in images]
                system=SYSTEM.replace('你拿到的是本地分析摘要和当前参数，没有看到照片本身，不得声称看过细节或把统计推断当成事实。',
                    '你能看到按顺序附带的预览图，图像标签在 images 列表中；只能依据可见内容和本地分析判断。')
            else:system=SYSTEM
            if data.get('photo_review') is True and not data.get('review_only'):
                system += ('\n这次按摄影修图流程做：先用亮度直方图、五个 Lab 主色和人脸逆光数据判断；'
                           '再处理曝光、白平衡与高光，优先使用当前画面专属的曲线、HSL 和三路色轮；'
                           'color_density 和 highlight_roll_off 范围 0 到 1，不随意增加浓度，亮部接近溢出才谨慎使用滚降；'
                           '最后只在可用遮罩内调整主体或背景。没有照片时不要假装看到细节。'
                           '不要展示内部推理；只用一两句概括看得见的问题和建议，实际调整由引擎列出。'
                           '明确的数值和限定范围不得因为美学建议而被改写。')
            if data.get('album_summary') is not None:
                context['album_summary']=data['album_summary']
                system+='\n这是为一批照片确定起始风格的样片定调。场景摘要仅用于说明背景，你只收到一张代表照片。请仅为这一张给出两到三个可比较的 variants，其他照片留给用户确认。'
            taste=str(data.get('taste_preference') or '').strip()
            if taste:
                system+=f'\n用户的个人审美偏好（平时优先遵循，除非本次对话明确要求相反风格）：{taste[:300]}'
            if data.get('review_only'):
                system+='\n这是唯一一次结果复看：比较调整前后对应区域的色相、亮度和变化幅度，判断实际方向是否符合用户指定；不能仅凭参数或首轮描述认定成功。方向不符、变化不足或有不确定性时要明确说明，不要夸大效果；仅在明显需要修正时微调参数，preset 必须为 keep，operations 必须为空。若确实符合要求，actions=[]。复看时 variants 必须为空。'
                if images and data.get('review_before'):
                    system+='\n每张对照图左侧为调整前、右侧为调整后。比较用户要求的重点区域和整体变化，不要仅因右图本身好看就判定完成；要求变化可见时若两侧差别难以辨认，应在允许范围内适度加强已有调整，同时保留自然细节。'
                if data.get('review_before'):
                    system+='\ncontext.measured 是引擎量出的真实前后差值：all 为整张，其余为各区域（含 skin 肤色、subject 主体、background 背景）；brightness/warmth/tint 是 Lab 变化量（warmth 正为变暖），saturation/contrast 是变化比例，delta_e 约 2 以上才看得出。复查四件事：① 变化幅度够不够明显；② 人脸/肤色是否自然干净（偏黄补 skin_deyellow，偏暗补 face_light，缺气色补 skin_rosy）；③ 高光暗部有无溢出死黑；④ 主体与背景边缘是否自然。方向和幅度以真实图与数字为准，不符时用 goals 或精确参数修正。'
            prompt=system+'\n'+json.dumps(context,ensure_ascii=False)
            if event.is_set():raise InterruptedError()
            with self.lock:self.jobs[key]=dict(state='thinking')
            if data['provider'] not in ['codex','claude','codebuddy']:
                from api_providers import invoke
                result=invoke(data,prompt,SCHEMA,images,cancel=event)
            else:
                result=(self._invoke(data['provider'],prompt,event,images) if images
                        else self._invoke(data['provider'],prompt,event))
            if event.is_set():raise InterruptedError()
            with self.engine.lock:result=validate_plan(result,data['targets'],self.engine,data)
            with self.lock:
                if event.is_set():raise InterruptedError()
                self.jobs[key]=dict(state='done',**result)
        except InterruptedError:
            with self.lock:self.jobs[key]=dict(state='cancelled')
        except Exception as exc:
            message=str(exc) if isinstance(exc,ValueError) else '对话未完成，请检查 CLI 登录、网络或额度后重试'
            with self.lock:self.jobs[key]=dict(state='error',error=message)

    def _invoke(self,provider,prompt,cancel,images=None):
        deadline=monotonic()+240
        for attempt in range(2):
            try:
                if images:return self._invoke_once(provider,prompt,cancel,deadline,images)
                return self._invoke_once(provider,prompt,cancel,deadline)
            except CLIRequestError as exc:
                if not exc.retryable or attempt==1:raise
                if cancel.wait(.6):raise InterruptedError()

    def _invoke_once(self,provider,prompt,cancel,deadline,images=None):
        # 空工作目录；不读取项目的提示文件或在原照片目录启动代理。
        with TemporaryDirectory(prefix='assistant-',dir=self.engine.folder) as folder:
            root=Path(folder);schema=root/'schema.json';schema.write_text(json.dumps(SCHEMA))
            output=root/'response.json'
            if provider=='codex':
                command=[executable(provider),'exec','--sandbox','read-only','--ephemeral','--skip-git-repo-check',
                         '--ignore-user-config','--disable','shell_tool','--disable','unified_exec',
                         '--disable','apps','--disable','browser_use','--disable','browser_use_external',
                         '--disable','browser_use_full_cdp_access','--color','never','--output-schema',str(schema),
                         '--output-last-message',str(output),'-']
                for index,image in enumerate(images or []):
                    attachment=root/('image-'+str(index)+'.jpg')
                    attachment.write_bytes(image['data'])
                    command.extend(['--image',str(attachment)])
            elif provider == 'codebuddy':
                command=[executable(provider),'-p','--model','glm-5v-turbo','--output-format','stream-json' if images else 'json',
                         '--tools','','--strict-mcp-config','--mcp-config','{"mcpServers":{}}',
                         '--settings','{"disableAllHooks":true}','--no-session-persistence','--permission-mode','dontAsk']
                prompt += '\n只返回符合以下 JSON Schema 的 JSON 对象，不要包含其他内容：\n' + json.dumps(SCHEMA,ensure_ascii=False)
                if images:command.extend(['--input-format','stream-json'])
            else:
                command=[executable(provider),'-p','--output-format','stream-json' if images else 'json','--json-schema',json.dumps(SCHEMA),
                         '--tools','','--strict-mcp-config','--mcp-config','{"mcpServers":{}}',
                         '--settings','{"disableAllHooks":true}','--disable-slash-commands',
                         '--no-session-persistence','--permission-mode','plan']
                if images:command.extend(['--input-format','stream-json','--verbose'])
            environment=os.environ.copy()
            environment.pop('CLAUDECODE',None)
            # Finder 启动的应用可能没有 Homebrew 的 PATH；npm 安装的 CLI 用 env 查找 node。
            environment['PATH']=os.pathsep.join(filter(None,[environment.get('PATH',''),'/opt/homebrew/bin','/usr/local/bin']))
            # 凭证只交给既有 CLI，不落入日志、提示或返回值。
            with TemporaryFile() as stdout,TemporaryFile() as stderr:
                if cancel.is_set():raise InterruptedError()
                child=subprocess.Popen(command,cwd=root,env=environment,stdin=subprocess.PIPE,stdout=stdout,stderr=stderr)
                try:
                    if provider in ('claude','codebuddy') and images:
                        content=[dict(type='text',text=prompt)]
                        for image in images:
                            content.append(dict(type='text',text=image['label']))
                            content.append(dict(type='image',source=dict(type='base64',media_type='image/jpeg',
                                                data=base64.b64encode(image['data']).decode('ascii'))))
                        message=dict(type='user',message=dict(role='user',content=content),parent_tool_use_id=None,session_id=None)
                        payload=(json.dumps(message,ensure_ascii=False)+'\n').encode()
                    else:payload=prompt.encode()
                    input_errors=[]
                    def send_input():
                        try:
                            child.stdin.write(payload)
                            child.stdin.close()
                        except (OSError,ValueError) as exc:input_errors.append(exc)
                    writer=Thread(target=send_input,daemon=True);writer.start()
                    checked=0
                    while child.poll() is None:
                        if cancel.wait(.2):raise InterruptedError()
                        if monotonic()>deadline:raise ValueError('AI 对话超时，本地调整未改变。可以重试或切换另一个对话引擎')
                        checked+=1
                        if checked%3==0:
                            # pread 不移动文件偏移，不会打乱 CLI 正在写的输出。
                            seen=b''.join(os.pread(f.fileno(),256*1024,0) for f in (stderr,stdout)).decode(errors='replace')
                            failure=early_failure(provider,seen.replace(prompt,''))
                            if failure:raise failure
                    writer.join(timeout=1)
                    if child.returncode:
                        stdout.seek(0);stderr.seek(0)
                        diagnostic=(stdout.read(512*1024)+stderr.read(512*1024)).decode(errors='replace')
                        raise cli_failure(provider,diagnostic)
                    if writer.is_alive() or input_errors:
                        raise ValueError('AI 输入未能完整发送，本地调整未改变。请重试')
                    stdout.seek(0);text=stdout.read(2*1024*1024).decode(errors='replace')
                    try:return parse_output(provider,text,output.read_text() if output.exists() else None,stream=provider in ('claude','codebuddy') and bool(images))
                    except (ValueError,TypeError):raise ValueError('AI 没有返回有效的调整计划，设置未改变')
                finally:
                    if child.poll() is None:
                        child.terminate()
                        try:child.wait(timeout=3)
                        except subprocess.TimeoutExpired:child.kill();child.wait()
