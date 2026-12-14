"""AI 说目标，引擎算参数：在缩小的代理图上二分，量真实结果，碰到护栏就停。"""
from copy import deepcopy
import cv2
import numpy as np
from analysis import Analysis
from grade import grade_array, rgb2lab, local_mask

PROXY_EDGE = 480
METRICS = ('brightness', 'warmth', 'tint', 'saturation', 'contrast', 'clarity')
GOAL_REGIONS = ('all', 'water', 'sky', 'land', 'person', 'subject', 'background', 'selected')
LEVELS = ('slight', 'moderate', 'strong')
DIRECTIONS = ('up', 'down')
# 三档目标：brightness/warmth/tint 是 Lab 变化量，saturation 是色度倍数减一，contrast/clarity 是反差变化比例。
# 2026-12 引擎已放宽色温/色调（±2.5）与对比（-1..4）上限，强档暖/冷/反差可直接到位。
TARGETS = dict(brightness=(5., 8., 12.), warmth=(4., 6.5, 9.), tint=(2., 3., 4.5),
               saturation=(.15, .25, .40), contrast=(.04, .08, .14), clarity=(.05, .08, .12))
# 整张提亮用 light：只推中间调，曝光会很快把高光顶爆。
GLOBAL_KEYS = dict(brightness='light', warmth='temperature', tint='tint', saturation='saturation',
                   contrast='contrast', clarity='dehaze_amt')
LOCAL_FIELDS_BY_METRIC = dict(brightness='exposure', warmth='temperature', saturation='saturation', contrast='contrast')
SEARCH = dict(light=(-1, 1), temperature=(-2.5, 2.5), tint=(-2.5, 2.5), saturation=(0, 2), contrast=(-1, 4), dehaze_amt=(0, 1))
LOCAL_SEARCH = (-1, 1)
MAX_GOALS = 8
NEUTRAL_CHROMA, NEUTRAL_SHARE = 12., .02
MATCH_TOLERANCE, MATCH_COLOR_LIMIT = .5, .5
MATCH_EV = (-2., 2.)
TONE_WARM_HUE, TONE_COOL_HUE = 70., -110.
TONE_HIGHLIGHT, TONE_SHADOW = 16., 8.
STEPS = 7
TOLERANCE = .08
# 容忍少量灯泡、反光溢出和暗角死黑；卡太严等于回到「调了看不出来」。
HIGHLIGHT_LIMIT, SHADOW_LIMIT = .01, .02
# 通透＝去雾加黑白点一起走，单靠去雾在没有雾的照片上几乎没变化。
CLARITY_LEVELS = .6
# 拉到头还不到目标三成就算没效果，不留一个白白改动的参数（比如没雾的照片开满去雾）。
MIN_PROGRESS = .3
OUTSIDE_LIMIT = 1.5
WHITE_L, BLACK_L = 99.5, 1.
DETAIL_HIGH, DETAIL_LOW = 95., 5.
# 遮罩可信度：边界点附近（5 像素内）画面梯度低于 ALIGN_GRADIENT 算没贴边，超过 UNALIGNED_LIMIT 就不信这张遮罩。
# 公开样片实测：雾里远山被认成天空 0.59，剪影日落的人物 0.50；贴边的人像、天空、婚纱逆光 0–0.36。
ALIGN_GRADIENT, UNALIGNED_LIMIT = 1.5, .4
# 不可信的遮罩上再量假边界：调整量的变化比画面本身还陡，看起来就是一块色斑。
SEAM_GRADIENT, SEAM_LIMIT = .03, .015
REGION_TITLES = dict(all='整张', water='水面', sky='天空', land='地面', person='人物', subject='主体', background='背景', selected='选区')
METRIC_TITLES = dict(brightness='亮度', warmth='冷暖', tint='色调', saturation='饱和', contrast='对比', clarity='通透')


def proxy(analysis, edge=PROXY_EDGE):
    """同一张照片只缩一次，遮罩和图像按同一比例；缓存放在 Analysis 上，随它一起失效。"""
    cache_attr = 'tuning_proxy' if edge == PROXY_EDGE else f'tuning_proxy_{edge}'
    cached = analysis.__dict__.get(cache_attr)
    if cached is not None:
        return cached
    image = analysis.image.convert('RGB')
    if max(image.size) <= edge:
        setattr(analysis, cache_attr, analysis)
        return analysis
    image.thumbnail((edge, edge))
    small = Analysis.__new__(Analysis)
    small.image = image
    small.rgb = cv2.resize(analysis.rgb, image.size, interpolation=cv2.INTER_AREA)
    small.lab = rgb2lab(small.rgb)
    small.dehazed = None
    small.indoor_share = getattr(analysis, 'indoor_share', 0.)
    for name in ('water', 'sky', 'land', 'person', 'skin', 'subject', 'background', 'face_light_mask'):
        if hasattr(analysis, name):
            setattr(small, name, cv2.resize(np.asarray(getattr(analysis, name), np.float32), image.size,
                                            interpolation=cv2.INTER_AREA).astype(np.float64))
    setattr(analysis, cache_attr, small)
    return small


def render_lab(analysis, params):
    return rgb2lab(np.clip(grade_array(analysis.image, analysis=analysis, **params), 0, 1))


def measure(lab, inside, metric):
    pixels = lab[inside]
    if metric == 'brightness':
        return float(np.median(pixels[:, 0]))
    if metric == 'warmth':
        return float(pixels[:, 2].mean())
    if metric == 'tint':
        return float(pixels[:, 1].mean())
    if metric == 'saturation':
        return float(np.hypot(pixels[:, 1], pixels[:, 2]).mean())
    low, high = np.percentile(pixels[:, 0], [5, 95])
    return float(high - low)


def change(before, after, metric):
    """有方向的变化量，与 TARGETS 同单位。"""
    if metric in ('brightness', 'warmth', 'tint'):
        return after - before
    return after / before - 1 if before > 1e-6 else 0.


def parse_goals(goals):
    if goals is None:
        return []
    if not isinstance(goals, list) or len(goals) > MAX_GOALS:
        raise ValueError('AI 的调整目标无效，设置未改变')
    seen = set()
    for goal in goals:
        if (not isinstance(goal, dict) or set(goal) != {'metric', 'region', 'direction', 'level'}
                or goal['metric'] not in METRICS or goal['region'] not in GOAL_REGIONS
                or goal['direction'] not in DIRECTIONS or goal['level'] not in LEVELS):
            raise ValueError('AI 的调整目标无效，设置未改变')
        key = (goal['metric'], goal['region'])
        if key in seen:
            raise ValueError('AI 的调整目标重复，设置未改变')
        seen.add(key)
    return goals


def _parameter(goal):
    """返回 (AI 操作名, 搜索边界)；不支持的组合返回 None。"""
    if goal['region'] == 'all':
        key = GLOBAL_KEYS[goal['metric']]
        return key, SEARCH[key]
    field = LOCAL_FIELDS_BY_METRIC.get(goal['metric'])
    return ('local_' + goal['region'] + '_' + field, LOCAL_SEARCH) if field else None


def _current(params, key, selected):
    if not key.startswith('local_'):
        return float(params[key])
    name, field = key[6:].split('_', 1)
    if name == 'selected':
        name = selected[0]
    return float(params['local'].get(name, {}).get(field, 0.))


def _with_value(params, key, value, analysis, selected):
    from smart import apply_operations
    operations = [dict(parameter=key, mode='set', value=float(value))]
    if key == 'dehaze_amt':
        operations.append(dict(parameter='black_white', mode='set', value=max(float(params['black_white']), float(value) * CLARITY_LEVELS)))
    return apply_operations(params, operations, analysis, selected=selected)[0]


def _masks(small, params, goal, key, selected):
    """目标内外的像素；整张目标没有「目标外」。"""
    if goal['region'] == 'all':
        # 开着肤色保护时皮肤本来就不跟着变色，只量皮肤以外，否则人像永远「没达到」。
        if goal['metric'] in ('warmth', 'tint', 'saturation') and params.get('skin_protect') and (np.asarray(small.skin) < .3).mean() > .1:
            return np.asarray(small.skin) < .3, None
        return np.ones(small.lab.shape[:2], bool), None
    name = selected[0] if goal['region'] == 'selected' else goal['region']
    values = params['local'][name]
    mask = local_mask(small, name, float(values.get('feather', 0.)), small.lab.shape[1], params.get('manual_masks'))
    return mask > .5, mask < .02


def _guard(base, lab, outside, untrusted=False):
    """违反护栏时返回原因；只算原来有细节、被调没了的像素，夜景本来就黑的和灯泡本来就爆的不算。"""
    if ((lab[..., 0] >= WHITE_L) & (base[..., 0] < DETAIL_HIGH)).mean() > HIGHLIGHT_LIMIT:
        return 'highlight'
    if ((lab[..., 0] <= BLACK_L) & (base[..., 0] > DETAIL_LOW)).mean() > SHADOW_LIMIT:
        return 'shadow'
    if outside is not None:
        if outside.any() and np.sqrt(((lab - base)[outside] ** 2).sum(-1)).mean() > OUTSIDE_LIMIT:
            return 'outside'
        if untrusted and _false_edges(base, lab) > SEAM_LIMIT:
            return 'seam'
    return None


def _gradient(lab):
    total = 0.
    for channel in range(3):
        smooth = cv2.GaussianBlur(lab[..., channel].astype(np.float32), (0, 0), 1.5)
        total = total + cv2.Sobel(smooth, cv2.CV_32F, 1, 0, ksize=3) ** 2 + cv2.Sobel(smooth, cv2.CV_32F, 0, 1, ksize=3) ** 2
    return np.sqrt(total) / 8


def _untrusted(small, region):
    """识别出来的区域边界是否大多落在没有真实边缘的地方。用户自己选的区域不算。"""
    if region in ('all', 'selected'):
        return False
    inside = (np.asarray(small.region(region)) > .5).astype(np.uint8)
    boundary = cv2.dilate(inside, np.ones((3, 3), np.uint8)) > inside
    if not boundary.any():
        return False
    nearby = cv2.dilate(_gradient(small.lab), np.ones((11, 11), np.uint8))
    return float((nearby[boundary] < ALIGN_GRADIENT).mean()) > UNALIGNED_LIMIT


def _false_edges(base, lab):
    moved = _gradient(lab - base)
    return float(((moved > SEAM_GRADIENT) & (moved > _gradient(base))).mean())


def solve_goal(params, goal, analysis, selected=None):
    """解一个目标，返回 (新参数, 报告)。参数不变时报告里 reached=False 并写明原因。"""
    report = dict(goal=deepcopy(goal), reached=False, reason=None, parameter=None, before=None, after=None,
                  achieved=0., target=None)
    target = TARGETS[goal['metric']][LEVELS.index(goal['level'])]
    sign = 1 if goal['direction'] == 'up' else -1
    report['target'] = sign * target
    choice = _parameter(goal)
    if choice is None:
        report['reason'] = 'unsupported'
        return params, report
    key, (low, high) = choice
    region = goal['region']
    if region == 'selected':
        if selected is None:
            raise ValueError('请先选择要局部调整的区域')
    elif region in ('subject', 'background'):
        avail = analysis.subject_summary()['available'] if hasattr(analysis, 'subject_summary') else bool(analysis.region('subject').any())
        if not avail:
            report['reason'] = 'no_region'
            return params, report
    elif region != 'all' and not analysis.summary()[region]['available']:
        report['reason'] = 'no_region'
        return params, report
    small = proxy(analysis)
    # 先写一次当前值：局部目标此时才带上默认羽化，遮罩才取得到。
    start = _current(params, key, selected)
    report.update(parameter=key, before=start, after=start)
    prepared = _with_value(params, key, start, small, selected)
    base = render_lab(small, prepared)
    inside, outside = _masks(small, prepared, goal, key, selected)
    if not inside.any():
        report['reason'] = 'no_region'
        return params, report
    origin = measure(base, inside, goal['metric'])
    limit = high if sign > 0 else low
    if (limit - start) * sign <= 0:
        report['reason'] = 'limit'
        return params, report

    untrusted = _untrusted(small, region)

    def trial(value):
        lab = render_lab(small, _with_value(params, key, value, small, selected))
        return sign * change(origin, measure(lab, inside, goal['metric']), goal['metric']) / target, _guard(base, lab, outside, untrusted)

    near, far = start, limit
    best, best_progress, reason = start, 0., None
    progress, blocked = trial(far)
    if blocked is None and progress <= 1 + TOLERANCE:
        best, best_progress, reason = far, progress, None if progress >= 1 - TOLERANCE else 'limit'
    else:
        for _ in range(STEPS):
            middle = (near + far) / 2
            progress, blocked = trial(middle)
            if blocked is None and progress <= 1 + TOLERANCE:
                near = middle
                if progress > best_progress:
                    best, best_progress = middle, progress
                if progress >= 1 - TOLERANCE:
                    reason = None
                    break
            else:
                far = middle
                if blocked:
                    reason = blocked
    # 被护栏拦住的部分进度要留下；只有拉到头也没效果才算白改。
    if best == start or (best_progress < MIN_PROGRESS and reason in (None, 'limit')):
        report['reason'] = reason if reason not in (None, 'limit') else 'no_effect'
        return params, report
    result = _with_value(params, key, best, analysis, selected)
    report.update(after=float(best), achieved=float(sign * target * best_progress),
                  reached=best_progress >= 1 - TOLERANCE, reason=None if best_progress >= 1 - TOLERANCE else (reason or 'limit'))
    if goal['metric'] == 'warmth' and region == 'all' and report['reason'] == 'limit':
        result = _warm_tones(result, report, small, inside, origin, base, sign, target)
    return result, report


def _warm_tones(params, report, small, inside, origin, base, sign, target):
    """色温只推中间调，亮部多的照片拉满也不够，缺的用高光和阴影染色补。已有染色的风格不动。"""
    if params['highlight_chroma'] or params['shadow_chroma']:
        return params
    from smart import apply_operations
    hue = TONE_WARM_HUE if sign > 0 else TONE_COOL_HUE

    def toned(amount):
        operations = [dict(parameter='highlight_hue', mode='set', value=hue), dict(parameter='shadow_hue', mode='set', value=hue),
                      dict(parameter='highlight_chroma', mode='set', value=amount * TONE_HIGHLIGHT),
                      dict(parameter='shadow_chroma', mode='set', value=amount * TONE_SHADOW)]
        return apply_operations(params, operations, small)[0]

    near, far, best, best_progress, blocked_by = 0., 1., None, 0., None
    for _ in range(STEPS):
        middle = (near + far) / 2
        lab = render_lab(small, toned(middle))
        progress, blocked = sign * change(origin, measure(lab, inside, 'warmth'), 'warmth') / target, _guard(base, lab, None)
        if blocked is None and progress <= 1 + TOLERANCE:
            near = middle
            if progress > best_progress:
                best, best_progress = middle, progress
            if progress >= 1 - TOLERANCE:
                break
        else:
            far = middle
            blocked_by = blocked or blocked_by
    if best is None or best_progress * target <= abs(report['achieved']):
        return params
    reached = best_progress >= 1 - TOLERANCE
    report.update(achieved=float(sign * target * best_progress), reached=reached, reason=None if reached else (blocked_by or 'limit'))
    return toned(best)


def apply_goals(params, goals, analysis, selected=None):
    """按顺序解目标，返回 (参数, 改动说明, 没达成时给用户看的实话)。"""
    notes, unmet = [], []
    for goal in parse_goals(goals):
        params, report = solve_goal(params, goal, analysis, selected)
        name = REGION_TITLES[goal['region']] + METRIC_TITLES[goal['metric']]
        # 没有雾的照片去雾没用，「通透」就只能靠拉开反差。
        if goal['metric'] == 'clarity' and report['reason'] == 'no_effect':
            params, report = solve_goal(params, dict(goal, metric='contrast'), analysis, selected)
            goal = dict(goal, metric='contrast')
        if report['after'] is not None and report['after'] != report['before']:
            orig_metric = 'clarity' if '通透' in name else goal['metric']
            dir_word = {'brightness': ('提亮', '压暗'), 'warmth': ('变暖', '偏冷'), 'tint': ('偏洋红', '偏绿'),
                        'saturation': ('更浓郁', '更清淡'), 'contrast': ('增强反差', '柔和反差'), 'clarity': ('通透增强', '通透柔和')}[orig_metric][0 if goal['direction'] == 'up' else 1]
            region_prefix = '' if goal['region'] == 'all' else REGION_TITLES[goal['region']]
            notes.append(f"{region_prefix}{dir_word}（实测 {_amount(goal['metric'], report['achieved'])}）")
        if not report['reached']:
            unmet.append(_explain(name, report))
    return params, notes, unmet


def _amount(metric, value):
    return f'{value * 100:+.0f}%' if metric in ('saturation', 'contrast', 'clarity') else f'{value:+.1f}'


def _explain(name, report):
    partial = report['after'] is not None and report['after'] != report['before']
    head = f'{name}只调到目标的一部分' if partial else f'{name}没有调整'
    reasons = dict(highlight='再调高光会溢出', shadow='再调暗部会死黑', outside='再调会影响到这个区域以外的画面',
                   seam='这个区域的边界识别得不准，再调会出现色块，可以用选区工具圈出来单独调',
                   limit='已经到这个参数的上限', no_effect='这张照片上这个调整几乎没有效果',
                   no_region='这张照片里没有识别到可靠的这个区域', unsupported='这个区域暂不支持单独调这一项')
    return head + '：' + reasons[report['reason']] + '。'


def compare(before_analysis, before_params, after_analysis, after_params):
    """复看用：前后真实渲染的差值，让 AI 依据数字判断方向和幅度。尺寸不同（改过底图）时返回 None。"""
    first, second = proxy(before_analysis), proxy(after_analysis)
    if first.lab.shape != second.lab.shape:
        return None
    a, b = render_lab(first, before_params), render_lab(second, after_params)
    result = {}
    summary = second.summary()
    regions = [('all', np.ones(a.shape[:2], bool))]
    regions += [(name, second.region(name) > .65) for name in ('water', 'sky', 'land', 'person') if summary[name]['available']]
    if hasattr(second, 'subject_summary') and second.subject_summary()['available']:
        regions += [('subject', second.region('subject') > .65), ('background', second.region('background') > .65)]
    skin_inside = np.asarray(second.skin) > .5
    if skin_inside.mean() > .002:
        regions.append(('skin', skin_inside))
    for name, inside in regions:
        if not inside.any():
            continue
        values = {metric: change(measure(a, inside, metric), measure(b, inside, metric), metric)
                  for metric in ('brightness', 'warmth', 'tint', 'saturation', 'contrast')}
        values['delta_e'] = float(np.sqrt(((b - a)[inside] ** 2).sum(-1)).mean())
        result[name] = {key: round(float(value), 3) for key, value in values.items()}
    return result


def _neutral_cast(lab):
    """近中性像素的偏色；没有足够的中性像素时返回 None，这时颜色不可比。"""
    neutral = (np.hypot(lab[..., 1], lab[..., 2]) < NEUTRAL_CHROMA) & (lab[..., 0] > 20) & (lab[..., 0] < 92)
    if neutral.mean() < NEUTRAL_SHARE:
        return None
    return float(lab[..., 1][neutral].mean()), float(lab[..., 2][neutral].mean())


def _match_value(small, params, key, low, high, base, error_of):
    """二分到 error_of(渲染结果) 过零；碰到高光或暗部护栏就留在安全一侧。"""
    from smart import apply_operations

    def trial(value):
        return render_lab(small, apply_operations(params, [dict(parameter=key, mode='set', value=value)], small)[0])

    start = float(params[key])
    if abs(error_of(base)) < MATCH_TOLERANCE:
        return start
    # 这几个参数都是加大数值、指标变大：差值为负往上找，为正往下找。
    up = error_of(base) < 0
    near, far = start, high if up else low
    best = start
    for _ in range(STEPS):
        middle = (near + far) / 2
        lab = trial(middle)
        error = error_of(lab)
        if _guard(base, lab, None) is not None or (error > 0) == up:
            far = middle
            continue
        near = best = middle
        if abs(error) < MATCH_TOLERANCE:
            break
    return best


def can_meter_globally(params):
    """全局测光无需识别人脸和天空；真正依赖内容的编辑仍走原来的分析路径。"""
    # 默认肤色保护只影响成片的色度，测光不把它当作需要重新分割的修饰操作。
    if any(params['enabled'].get(k, True) for k in ('water', 'sky', 'land')):
        return False
    return not any(params[k] for k in (
        'dehaze_amt', 'auto_dehaze', 'regions', 'local', 'skin_match', 'smooth',
        'bright', 'face_light', 'skin_deyellow', 'skin_rosy', 'skin_spot_fade', 'group_face_balance'))


def _meter_context(rgb):
    from types import SimpleNamespace
    from PIL import Image
    blank = np.zeros(rgb.shape[:2], dtype=np.float32)
    return SimpleNamespace(image=Image.fromarray(np.uint8(np.clip(rgb*255+.5, 0, 255))),
                           rgb=rgb, lab=rgb2lab(rgb), water=blank, sky=blank, skin=blank)


def metering_proxy(path, pixels_path=None, edge=80):
    """80 px 估计曝光，保留 480 px 用于复查高光和暗部，不重新解码。"""
    from PIL import Image

    if pixels_path:
        frame = np.load(pixels_path, mmap_mode='r')
    else:
        with Image.open(path) as image:
            frame = np.asarray(image.convert('RGB'))

    def downsample(rgb, limit):
        h, w = rgb.shape[:2]
        if max(h, w) <= limit:
            return rgb
        scale = limit / max(h, w)
        size = max(1, round(w*scale)), max(1, round(h*scale))
        return cv2.resize(rgb, size, interpolation=cv2.INTER_AREA)

    detail = downsample(frame, PROXY_EDGE).astype(np.float32)
    if not pixels_path:
        detail /= 255.
    small = _meter_context(downsample(detail, edge))
    small.meter_detail = detail
    return small


def _guard_meter_result(small, params, matched):
    """小图合并了细亮线和阴影；在普通分析的分辨率上复核曝光与白平衡叠加后的结果。"""
    from grade import linear_balance
    from smart import neutral

    keys = ('exposure', 'temperature', 'tint')
    delta = {k: matched[k] - params[k] for k in keys}
    if not any(delta.values()) or not hasattr(small, 'meter_detail'):
        return matched

    detail = _meter_context(small.meter_detail)
    # 未调色的照片只需计算线性曝光和白平衡，免去逐张跑全套调色节点。
    plain = params == dict(neutral(), white_balance_version=params['white_balance_version'])
    base = detail.lab if plain else render_lab(detail, params)
    for fraction in (1., .9, .75, .5):
        candidate = {k: params[k] + fraction * delta[k] for k in keys}
        if plain and (params['white_balance_version'] == 2 or not (candidate['temperature'] or candidate['tint'])):
            output = rgb2lab(linear_balance(detail.rgb, candidate['temperature'], candidate['tint'],
                                             candidate['exposure'], 0., 0.))
        else:
            output = render_lab(detail, dict(params, **candidate))
        if _guard(base, output, None) is None:
            return candidate
    return {k: params[k] for k in keys}


def match_scene_exposure(reference,params,target):
    """用同场景的原片中间调估计小幅曝光补偿，限制大屏、白衣等亮部溢出。"""
    def linear_median(shot):
        return (max(shot['median'],16.)/255.)**2.2
    correction=float(np.clip(np.log2(linear_median(reference)/linear_median(target)),-.45,.45))
    if target['highlight']>.12:correction=min(correction,.1)
    return float(np.clip(params['exposure']+correction,*MATCH_EV))


def match_exposure(reference, reference_params, analysis, params, *, ref_lab=None):
    """让这张的明暗和白平衡接近参考照片，只动曝光、色温和色调。中性像素不够时不动颜色。"""
    from smart import apply_operations
    if ref_lab is None:
        ref_lab = render_lab(proxy(reference), reference_params)
    small = proxy(analysis)
    result = deepcopy(params)
    goal_l = float(np.median(ref_lab[..., 0]))
    base = render_lab(small, result)
    # 曝光差是整体的，高光也要跟着走，所以用曝光，不用只推中间调的 light。
    exposure = _match_value(small, result, 'exposure', MATCH_EV[0], MATCH_EV[1], base, lambda lab: float(np.median(lab[..., 0])) - goal_l)
    result = apply_operations(result, [dict(parameter='exposure', mode='set', value=exposure)], small)[0]
    goal = _neutral_cast(ref_lab)
    if goal is not None:
        for position, key in ((0, 'tint'), (1, 'temperature')):
            base = render_lab(small, result)
            if _neutral_cast(base) is None:
                break
            start = float(result[key])
            value = _match_value(small, result, key, max(-1., start - MATCH_COLOR_LIMIT), min(1., start + MATCH_COLOR_LIMIT), base,
                                 lambda lab, position=position: (_neutral_cast(lab) or goal)[position] - goal[position])
            result = apply_operations(result, [dict(parameter=key, mode='set', value=value)], small)[0]
    matched = dict(exposure=float(result['exposure']), temperature=float(result['temperature']), tint=float(result['tint']))
    return _guard_meter_result(small, params, matched)
