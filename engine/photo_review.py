"""有限的画面测量与候选门控；不联网、不触碰原片。"""
from __future__ import annotations

import numpy as np
from PIL import Image


def _samples(lab):
    lab = np.asarray(lab)
    if lab.ndim != 3 or lab.shape[-1] != 3 or not lab.size:
        raise ValueError("没有可测量的图像")
    stride = max(1, int(np.ceil((lab.shape[0] * lab.shape[1] / 16000) ** .5)))
    return lab[::stride, ::stride], stride


def _kmeans_lab(sample, count=5):
    # Deterministic seeds spread along the most variable channel; drop empty clusters.
    x = sample.reshape(-1, 3)
    weights = np.array([.8, 1., 1.])
    x = x[np.isfinite(x).all(axis=1)] * weights
    if len(x) == 0:
        return []
    order = np.argsort(x[:, np.argmax(x.var(axis=0))], kind="stable")
    seeds = np.linspace(.06, .94, count)
    centers = x[order[(seeds * (len(x)-1)).astype(int)]].copy()
    for _ in range(8):
        dist = np.square(x[:, None] - centers).sum(axis=2)
        groups = np.argmin(dist, axis=1)
        next_centers = centers.copy()
        for i in range(count):
            selected = groups == i
            if selected.any():
                next_centers[i] = x[selected].mean(axis=0)
        if np.max(np.abs(next_centers-centers)) < .03:
            centers = next_centers
            break
        centers = next_centers
    groups = np.argmin(np.square(x[:, None] - centers).sum(axis=2), axis=1)
    counts = np.bincount(groups, minlength=count)
    result = [(int(n), c / weights) for n, c in zip(counts, centers) if n]
    result.sort(key=lambda item: -item[0])
    return [{"lab": [round(float(v), 1) for v in c], "share": round(n / len(x), 4)}
            for n, c in result]


def safe_exif(path):
    """只读快门/光圈/ISO/焦距。人名、位置、时间和序列号不需要。"""
    try:
        with Image.open(path) as image:
            exif = image.getexif()
            exposure = exif.get_ifd(34665)
            values = dict(exposure_seconds=33434, aperture=33437, iso=34855, focal_mm=37386)
            result = {}
            for name, tag in values.items():
                raw = exposure.get(tag, exif.get(tag))
                if raw is not None:
                    value = float(raw)
                    if np.isfinite(value) and 0 < value < 10_000_000:
                        result[name] = round(value, 6)
            return result
    except (TypeError, ValueError, OSError, KeyError, AttributeError, ZeroDivisionError):
        return {}


def describe(analysis):
    sample, _ = _samples(analysis.lab)
    light = sample[..., 0]
    counts = np.histogram(light, bins=16, range=(0, 100))[0]
    n = int(counts.sum())
    if not n:
        return {"luma_bins": [], "palette": [], "diagnosis": []}
    faces = [f for f in (getattr(analysis, "faces", []) or []) if isinstance(f, dict)]
    diagnoses = []
    black, white = float((light <= 2).mean()), float((light >= 98).mean())
    if white >= .04:
        diagnoses.append("高光面积较大")
    if black >= .08:
        diagnoses.append("画面有大片暗部")
    if any(f.get("backlit") for f in faces):
        diagnoses.append("检测到逆光人物")
    cast = _neutral_ab(sample)
    if cast and abs(cast[0]) >= 4:
        diagnoses.append("近中性色偏绿" if cast[0] < 0 else "近中性色偏洋红")
    return {"luma_bins": [round(int(z) / n, 4) for z in counts],
            "palette": _kmeans_lab(sample), "diagnosis": diagnoses,
            "faces": len(faces)}


def _neutral_ab(lab):
    mask = ((np.hypot(lab[..., 1], lab[..., 2]) < 18) &
            (lab[..., 0] > 18) & (lab[..., 0] < 92))
    return tuple(float(x) for x in np.median(lab[mask, 1:], axis=0)) if mask.mean() >= .04 else ()


def compare_proxy(before, after, skin=None):
    """只报调整新引入的异常；霓虹、暗调照片原本的风格不是缺陷。"""
    base, stride = _samples(before)
    new = np.asarray(after)[::stride, ::stride]
    if base.shape != new.shape:
        raise ValueError("复看前后需要同一画幅")
    old_l, new_l = base[..., 0], new[..., 0]
    clipped = float((new_l >= 99).mean() - (old_l >= 99).mean())
    crushed = float((new_l <= 1).mean() - (old_l <= 1).mean())
    flags = []
    if clipped >= .018:
        flags.append("新增高光溢出")
    if crushed >= .032:
        flags.append("新增暗部死黑")
    nmask = ((np.hypot(base[..., 1], base[..., 2]) < 12) & (old_l > 20) & (old_l < 88))
    if nmask.mean() >= .06:
        delta_a = float(np.median((new[..., 1] - base[..., 1])[nmask]))
        if delta_a <= -4.5:
            flags.append("中性色明显偏绿")
    old_c = np.hypot(base[..., 1], base[..., 2])
    new_c = np.hypot(new[..., 1], new[..., 2])
    vivid = (old_c >= 12) & (old_l > 15) & (old_l < 94)
    if vivid.mean() >= .10 and float(np.median(new_c[vivid] / old_c[vivid])) < .53:
        flags.append("有色区域明显发灰")
    if skin is not None and np.asarray(skin).shape == np.asarray(before).shape[:2]:
        mask = np.asarray(skin)[::stride, ::stride] > .7
        if mask.mean() >= .008:
            xd = np.abs(new_c[mask] - old_c[mask])
            if float(np.median(xd)) > 15:
                flags.append("肤色变化过重")
    return flags


SCALAR_TONE = frozenset({
    "exposure", "contrast", "saturation", "temperature", "tint", "dehaze_amt",
    "highlights", "shadows", "whites", "blacks", "light", "vibrance", "clarity",
    "color_density", "highlight_roll_off", "fade", "color_balance", "black_white",
    "shadow_chroma", "midtone_chroma", "highlight_chroma", "skin_deyellow",
    "skin_rosy", "smooth", "bright", "face_light",
})


def bounded_candidates(original, suggested, render, skin=None, *, monochrome=False):
    """从同一参数方案依次尝试原强度、65%、35%，最多两轮纠偏，不再调用模型。"""
    base = render(original)
    candidates = []
    for scale in (1.0, .65, .35):
        params = dict(suggested)
        for field, after in suggested.items():
            before = original.get(field)
            if field in SCALAR_TONE and type(before) in (float, int) and type(after) in (float, int):
                params[field] = before + (after - before) * scale
        if all(params == c["params"] for c in candidates) and candidates:
            break
        flags = compare_proxy(base, render(params), skin)
        if monochrome:
            flags = [v for v in flags if v != "有色区域明显发灰"]
        candidates.append({"params": params, "scale": scale, "warnings": flags})
        if not flags:
            break
    return candidates
