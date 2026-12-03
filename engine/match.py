"""参考图分区反推：公开的 Lab 目标值、色度比例和单调影调曲线。"""
from copy import deepcopy
import numpy as np
from analysis import Analysis, REGIONS
from grade import grade_array, rgb2lab, ss

QUANTILES = np.array([.02, .1, .25, .5, .75, .9, .98])


def statistics(lab, mask):
    selected = lab[mask > .65]
    if len(selected) < 32:
        return None
    low, high = np.quantile(selected, [.02, .98], axis=0)
    robust = np.clip(selected, low, high)
    return {'mean': robust.mean(0), 'std': robust.std(0),
            'luma': np.quantile(selected[:, 0], QUANTILES)}


def whole(lab):
    """整张照片的统计：一条全局影调曲线，是所有区域共用的底。"""
    return statistics(lab, np.ones(lab.shape[:2], np.float32))


def bounded_curve(x, y):
    """限斜率、压回 0–100，并保证严格递增，避免断层和反转影调。"""
    y = np.array(y, dtype=np.float64)
    for i in range(1, len(y)):
        step = max(x[i] - x[i-1], .5)
        lo, hi = y[i-1] + .2*step, y[i-1] + 3.*step
        y[i] = min(max(y[i], lo), hi)
    if y[-1] > 100:
        y = y * (100 / y[-1])
    if y[0] < 0:
        y = (y - y[0]) * (100 / (y[-1] - y[0]))
    return y


def region_weight(region, residual, explicit):
    """区域残差的可信度：面积太小、差异太大都往回收，避免和全局拧成两套。

    explicit 是用户明确「只学天空」这类指令，可以更贴近他的选择；
    「所有区域」时最多只让每个区域贡献 80% 的残差，接缝才不会跳。
    """
    area = float(region.get('area', 0))
    confidence = float(region.get('confidence', 0))
    area_w = float(np.clip(area / .22, .25, 1.))
    conf_w = .55 + .45 * float(np.clip((confidence - .7) / .3, 0., 1.))
    magnitude = float(np.hypot(residual[1], residual[2]) / 16. + abs(residual[0]) / 22.)
    damp = 1. / (1. + magnitude)
    limit = .95 if explicit else .8
    return float(np.clip(limit * area_w * conf_w * damp, .15, limit))


def match_face_color(target, references, params):
    """学习参考人脸的色偏，将校正限制在目标脸部皮肤。"""
    from geometry import GEOMETRY_KEYS, is_neutral
    view = {key: params[key] for key in GEOMETRY_KEYS if key in params} if not is_neutral(params) else None
    mask = face_match_mask(target, view)
    sources = []
    for reference in references:
        face = face_match_mask(reference)
        if face is not None:
            sample = statistics(reference.lab, face)
            if sample is not None:
                sources.append(sample['mean'][1:])
    result = dict(params=params, learned=[], notes=[], boundary='调整脸部肤色色偏，保留原来的明暗和纹理。')
    if mask is None or np.count_nonzero(mask > .65) < 32:
        result['notes'].append('目标照片没有可匹配的人脸肤色，保持原设置')
        return result
    if not sources:
        result['notes'].append('参考图没有可匹配的人脸肤色，保持原设置')
        return result
    baseline = rgb2lab(grade_array(target.image, analysis=target, **dict(params, skin_match=None)))
    source = statistics(baseline, mask)
    shift = np.median(sources, axis=0) - source['mean'][1:]
    norm = np.linalg.norm(shift)
    if norm > 12:
        shift *= 12 / norm
    recipe = dict(a_shift=float(shift[0]), b_shift=float(shift[1]), strength=.7)
    if view is not None:
        recipe['geometry'] = view
    result['params'] = dict(params, skin_match=recipe)
    result['learned'].append('skin')
    result['notes'].append('脸部肤色已按 70% 强度匹配')
    return result


def face_match_mask(analysis, view=None):
    """已匹配的脸部随底片保留，原来裁掉的内容保持在遮罩外。"""
    import cv2
    from PIL import Image
    from geometry import apply, recover_mask

    mask = getattr(analysis, 'face_chroma_mask', None)
    if mask is None:
        mask = getattr(analysis, 'face_light_mask', None)
        instances = getattr(analysis, 'face_instances', ())
        if mask is not None and instances:
            mask = np.zeros_like(mask)
            for left, top, face in instances:
                height, width = face.shape
                face_slice = np.s_[top:top+height, left:left+width]
                lightness = analysis.lab[face_slice][..., 0]
                inside = np.uint8(face > .5)
                if not inside.any():
                    continue
                # 向脸内羽化，给发际线和五官留出过渡。相对同一张脸的亮度保护深色镜框。
                distance = cv2.distanceTransform(inside, cv2.DIST_L2, 5)
                edge = ss(distance, 0, max(3, min(height, width) * .08))
                middle = np.median(lightness[inside > 0])
                detail = ss(lightness, max(4, middle * .36), max(12, middle * .65))
                mask[face_slice] = np.maximum(mask[face_slice], face * edge * detail)
            analysis.face_chroma_mask = mask
    if mask is None or not view:
        return mask
    trace = []
    visible = apply(Image.new('L', analysis.image.size, 255), view, trace)
    return mask * recover_mask(np.asarray(visible, dtype=np.float32) / 255, trace)


def match(target, references, params=None, only=None, reference_regions=None):
    """references 接受 Analysis 或 PIL 图；只改变双方确实存在的区域。"""
    target = target if isinstance(target, Analysis) else Analysis(target)
    references = [r if isinstance(r, Analysis) else Analysis(r) for r in references]
    reference_regions=reference_regions or [None]*len(references)
    if not references:
        raise ValueError('请先添加至少一张参考图')
    if only == 'skin':
        selected = [ref for ref, scope in zip(references, reference_regions) if scope in (None, 'skin')]
        return match_face_color(target, selected, deepcopy(params or {}))
    if only is None and 'skin' in reference_regions:
        skin_refs = [ref for ref, scope in zip(references, reference_regions) if scope == 'skin']
        rest = [(ref, scope) for ref, scope in zip(references, reference_regions) if scope != 'skin']
        if not rest:
            return match_face_color(target, skin_refs, deepcopy(params or {}))
        refs, scopes = zip(*rest)
        result = match(target, refs, params, reference_regions=scopes)
        skin = match_face_color(target, skin_refs, result['params'])
        result['params'] = skin['params']
        result['learned'] += skin['learned']
        result['notes'] += skin['notes']
        return result
    if only is not None and only not in REGIONS:
        raise ValueError('未知匹配区域')
    output = deepcopy(params or {})
    baseline_params = deepcopy(output)
    baseline_params.pop('regions', None)
    baseline_params.pop('skin_match', None)
    baseline_params.pop('analysis', None)
    baseline = rgb2lab(grade_array(target.image, analysis=target, **baseline_params))
    adjustments = deepcopy(output.get('regions') or {})
    summary = target.summary()
    notes = []
    learned = []
    gaps = {}
    names = {'water': '水', 'sky': '天空', 'land': '土地', 'person': '人物'}
    # 先算整张的影调与色偏，作为所有区域共用的底；区域只补「这块相对它自己整体」的差异。
    target_all = whole(baseline)
    refs_all = [r for r in (whole(ref.lab) for ref in references) if r is not None]
    if target_all is None or not refs_all:
        raise ValueError('参考图太小，无法学习颜色')
    base_mean = np.mean([r['mean'] for r in refs_all], 0)
    base_std = np.mean([r['std'] for r in refs_all], 0)
    base_luma = np.mean([r['luma'] for r in refs_all], 0)
    gx = target_all['luma']
    keep = np.r_[True, np.diff(gx) > .05]
    gx, gy = gx[keep], base_luma[keep]
    if len(gx) < 2:
        gx = np.array([0., 100.])
        gy = np.clip(gx + base_mean[0] - target_all['mean'][0], 0, 100)
    gy = bounded_curve(gx, gy)
    shift = base_mean[1:] - target_all['mean'][1:]
    # 整张色偏差得离谱时收着点：参考和照片本来就不是一个光，
    # 全量搬过来会把整片画面染色（阴天配夜景就是这种）。
    shift = shift / (1. + max(float(np.hypot(*shift)) - 12., 0.) / 24.)
    global_chroma = np.clip(base_std[1:] / np.maximum(target_all['std'][1:], 1.), .3, 2.)
    for region in ([only] if only else REGIONS):
        if not summary[region]['available']:
            notes.append(f'目标图的{names[region]}区域不足或识别不确定，保持原设置')
            continue
        refs = [statistics(r.lab, r.region(region)) for r,scope in zip(references,reference_regions)
                if (scope is None or scope==region) and r.summary()[region]['available']]
        refs = [r for r in refs if r is not None]
        if not refs:
            notes.append(f'参考图没有可用的{names[region]}区域，保持原设置')
            continue
        source = statistics(baseline, target.region(region))
        if source is None:
            continue
        ref_mean = np.mean([r['mean'] for r in refs], 0)
        ref_std = np.mean([r['std'] for r in refs], 0)
        # 残差＝参考图这块相对它整张偏了多少，而不是这块的绝对色值。
        residual = ref_mean - base_mean
        weight = region_weight(summary[region], residual, explicit=only is not None)
        y = np.interp(source['luma'], gx, gy) + residual[0]*weight
        y = bounded_curve(source['luma'], y)
        # 色相：所有区域共用整张的那一份偏移，区域之间才不会各走各路。
        # 只有用户明确「只学天空」这类指令时，才让这个区域带自己的色相残差。
        ab_residual = residual[1:]*weight if only is not None else np.zeros(2)
        mean = np.r_[source['mean'][0],
                     np.clip(source['mean'][1:] + shift + ab_residual, -128, 127)]
        ratio = np.clip(ref_std[1:] / np.maximum(source['std'][1:], 1.), .25, 2.)
        chroma = np.exp(np.log(ratio)*weight + np.log(global_chroma)*(1-weight))
        adjustments[region] = {
            'mean': mean.tolist(), 'source_mean': source['mean'].tolist(),
            'chroma_scale': np.clip(chroma, .25, 2.).tolist(),
            'luma_x': source['luma'].tolist(), 'luma_y': y.tolist(),
            'reference_luma_mean': float(mean[0]),
            'strength': 1.0, 'reference_count': len(refs),
        }
        learned.append(region)
        # 强度按「参考图和这张照片原本差多少」定，不按衰减后的目标算，
        # 否则区域越保守、强度反而越高，最后又被整体放大回去。
        gaps[region] = (float(ref_mean[0]-source['mean'][0]),
                        float(np.hypot(*(ref_mean[1:]-source['mean'][1:]))))
    if learned:
        output['regions'] = adjustments
        output['match_strength'], advice = suggested_strength(gaps, names)
        notes.extend(advice)
    return {'params': output, 'learned': learned, 'notes': notes,
            'boundary': '只学习颜色与影调；光线方向和光比不会改变。结果可继续微调。'}


def suggested_strength(gaps, names):
    """参考图和照片差得越多，越不能照搬：按最大差异把强度压到 0.45–0.8，并说明原因。"""
    worst = max(max(abs(dl) / 30, dc / 35) for dl, dc in gaps.values())
    strength = float(np.clip(.8 - .25 * max(worst - .5, 0), .45, .8))
    advice = []
    for region, (dl, dc) in gaps.items():
        if abs(dl) >= 18:
            advice.append(f'参考图的{names[region]}比这张{"亮" if dl > 0 else "暗"}很多')
        elif dc >= 25:
            advice.append(f'参考图的{names[region]}颜色和这张差别较大')
    if advice:
        advice = ['，'.join(advice) + f'，照搬会显得生硬，已按 {strength*100:.0f}% 强度匹配，可拖「参考强度」调整']
    else:
        advice = [f'已按 {strength*100:.0f}% 强度匹配，可拖「参考强度」调整']
    return strength, advice


def _curve(values, x, y):
    result = np.interp(values, x, y)
    left = np.clip((y[1]-y[0])/(x[1]-x[0]), .2, 3)
    right = np.clip((y[-1]-y[-2])/(x[-1]-x[-2]), .2, 3)
    result = np.where(values < x[0], y[0]+(values-x[0])*left, result)
    return np.where(values > x[-1], y[-1]+(values-x[-1])*right, result)


def apply_regions(lab, analysis, regions, strength=1.0):
    output = lab.copy()
    delta = np.zeros_like(lab)
    total = np.zeros(lab.shape[:2], np.float64)
    for region in REGIONS:
        if region not in regions:
            continue
        p = regions[region]
        k = float(np.clip(strength*p.get('strength', 1.), 0, 1))
        if k <= 0:
            continue
        # 0.8 次方把边界往外推一点：区域之间是渐变，不是一条硬线。
        m = np.clip(np.asarray(analysis.region(region), np.float64), 0, 1)**.8*k
        if m.max() <= 0:
            continue
        changed = lab.copy()
        changed[..., 0] = _curve(lab[..., 0], p['luma_x'], p['luma_y'])
        changed[..., 0] += p['mean'][0]-p['reference_luma_mean']
        for i in (1, 2):
            changed[..., i] = (lab[..., i]-p['source_mean'][i])*p['chroma_scale'][i-1]+p['mean'][i]
        # 每个区域互斥或柔和相接；始终以输入为基准计算，不串染其他区域。
        delta += (changed-lab)*m[..., None]
        total += m
    if total.max() > 0:
        # 区域互相覆盖时按权重归一，避免同一处被拉两遍、颜色冲过头。
        scale = np.where(total > 1, 1/np.maximum(total, 1e-6), 1.)
        output += delta*scale[..., None]
    return output
