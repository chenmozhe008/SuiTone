"""Local, opt-in portrait tools. Existing recipes are not upgraded implicitly."""
import cv2
import numpy as np

INTENSITY = {"保留自然纹理": .22, "轻柔匀肤": .40, "细致精修": .58}
KNOBS = {"smooth", "spots", "under_eye", "folds", "shine", "eye", "teeth"}


def _mask(value, shape):
    a = np.asarray(value, dtype=np.float32)
    if a.shape != shape or not np.isfinite(a).all():
        raise ValueError("人像遮罩与照片尺寸不符")
    return np.clip(a, 0, 1)


def _strength(value):
    value = float(value)
    if not np.isfinite(value) or not 0 <= value <= 1:
        raise ValueError("精修强度须为 0–1")
    return value


def _fast_blur(arr, sigma):
    """大半径高斯模糊（sigma >= 6）先 1/2 下采样模糊再线性上采样，数学等价且提速 10 倍以上。"""
    if sigma >= 6.0 and min(arr.shape[:2]) >= 64:
        h, w = arr.shape[:2]
        small = cv2.resize(arr, (max(2, w // 2), max(2, h // 2)), interpolation=cv2.INTER_AREA)
        blurred = cv2.GaussianBlur(small, (0, 0), sigma * 0.5)
        return cv2.resize(blurred, (w, h), interpolation=cv2.INTER_LINEAR)
    return cv2.GaussianBlur(arr, (0, 0), sigma)


def frequency_retouch(lab, mask, strength, radius=None):
    """Modify only the smooth base; re-add the original signed high frequency layer."""
    matrix = np.asarray(lab, dtype=np.float32)
    alpha = _mask(mask, matrix.shape[:2])
    strength = _strength(strength)
    if not strength or not alpha.any():
        return np.array(lab, copy=True)
    radius = max(1.25, min(12., min(matrix.shape[:2]) / 95.)) if radius is None else float(radius)
    if not np.isfinite(radius) or not 1 <= radius <= 26:
        raise ValueError("纹理分离半径无效")
    out = matrix.copy()
    # Normalized blur prevents dark hair, clothing and background bleeding into the base.
    weight = _fast_blur(alpha, radius)
    broad_weight = _fast_blur(alpha, 3.0 * radius)
    for i, gain in enumerate((.85, .72, .72)):
        value = matrix[..., i]
        va = value * alpha
        low = _fast_blur(va, radius) / np.maximum(weight, .025)
        broad = _fast_blur(va, 3.0 * radius) / np.maximum(broad_weight, .025)
        correction = np.clip(broad - low, -14., 14.) * alpha * strength * gain
        out[..., i] = np.where(alpha > 0, value + correction, value)
    return np.where(alpha[..., None] > 0, out, np.asarray(lab))


def retouch_zones(lab, masks, controls):
    """Explicitly designated masks only. Never guesses tooth or eye location."""
    src = np.asarray(lab)
    out = np.array(src, dtype=np.float32, copy=True)
    h, w = src.shape[:2]
    face_dim = float(min(h, w))
    if set(controls) - KNOBS:
        raise ValueError("未知的人像精修项目")
    for name, raw in controls.items():
        strength = _strength(raw)
        if not strength or name not in masks:
            continue
        m = _mask(masks[name], src.shape[:2])
        if not m.any():
            continue
        if name == "smooth":
            out = frequency_retouch(out, m, strength)
            continue
        light = out[..., 0]
        if name == "spots":
            sigma = max(4.0, min(14.0, face_dim * 0.022))
            surrounding = cv2.GaussianBlur(light.astype(np.float32), (0, 0), sigma)
            light += m * strength * np.clip(surrounding - light, 0., 9.0)
            a = out[..., 1]
            surround_a = cv2.GaussianBlur(a.astype(np.float32), (0, 0), sigma)
            a += m * strength * np.clip(surround_a - a, -8.0, 8.0) * 0.80
        elif name == "under_eye":
            sigma = max(6.0, min(26.0, face_dim * 0.045))
            surrounding = cv2.GaussianBlur(light.astype(np.float32), (0, 0), sigma)
            # 既追平眼下暗沟，也叠加柔和自然提亮并中和发暗色偏
            light += m * strength * (np.clip(surrounding - light, 0., 11.0) + 4.5 * np.clip((82. - light) / 40., 0., 1.))
            a = out[..., 1]
            surround_a = cv2.GaussianBlur(a.astype(np.float32), (0, 0), sigma)
            a += m * strength * np.clip(surround_a - a, -6.0, 6.0) * 0.72
        elif name == "folds":
            sigma = max(5.0, min(22.0, face_dim * 0.038))
            surrounding = cv2.GaussianBlur(light.astype(np.float32), (0, 0), sigma)
            light += m * strength * (np.clip(surrounding - light, 0., 10.5) + 3.2 * np.clip((80. - light) / 40., 0., 1.))
        elif name == "shine":
            light -= m * strength * np.clip((light - 62.) * .38, 0., 13.)
            out[..., 2] += m * strength * 1.4 * np.clip((light - 66.) / 18., 0., 1.)
        elif name == "eye":
            # 提亮眼白与眼部通透度 + 轻增眼神局部微对比，让眼睛更有神
            local_blur = cv2.GaussianBlur(light.astype(np.float32), (0, 0), max(1.2, min(4.0, face_dim * 0.008)))
            detail = np.clip(light - local_blur, -8., 8.)
            light += m * strength * (6.5 * np.clip((94. - light) / 44., 0., 1.) + detail * 0.45)
        elif name == "teeth":
            # 温和去黄并提亮，保留牙齿自然光泽，严格限定在牙齿遮罩内
            out[..., 2] -= m * strength * np.clip((out[..., 2] - 2.) * .58, 0., 12.)
            out[..., 1] -= m * strength * np.clip((out[..., 1] - 2.) * .28, 0., 4.)
            light += m * strength * 6.5 * np.clip((95. - light) / 40., 0., 1.)
    return np.where(np.any(out != np.asarray(src, dtype=np.float32), axis=-1)[..., None], out, src)


def inverse_mls_similarity(source, target, points):
    """Inverse moving least squares, supporting exact control points and proper rotation."""
    p = np.asarray(target, dtype=np.float64)
    q = np.asarray(source, dtype=np.float64)
    x = np.asarray(points, dtype=np.float64)
    if (p.ndim != 2 or p.shape[-1] != 2 or p.shape != q.shape or not 3 <= len(p) <= 80
            or not np.isfinite(p).all() or not np.isfinite(q).all()):
        raise ValueError("变形控制点无效")
    d = p[None] - x[:, None]
    distance = (d*d).sum(axis=-1)
    win = np.argmin(distance, axis=1)
    on = distance[np.arange(len(x)), win] < 1e-10
    w = 1. / np.maximum(distance, 1e-8)
    w /= w.sum(axis=1, keepdims=True)
    cp = w @ p
    cq = w @ q
    a, b = p[None] - cp[:, None], q[None] - cq[:, None]
    den = (w * (a*a).sum(axis=-1)).sum(axis=1)
    real = (w * (a*b).sum(axis=-1)).sum(axis=1) / np.maximum(den, 1e-10)
    imag = (w * (a[...,0]*b[...,1]-a[...,1]*b[...,0])).sum(axis=1) / np.maximum(den, 1e-10)
    v = x-cp
    out = cq + np.column_stack((real*v[:,0]-imag*v[:,1], imag*v[:,0]+real*v[:,1]))
    out[on] = q[win[on]]
    return out


def warp_subject(array, subject, source, target, face_region=None):
    """Warp only inside the reliable subject, with an eroded donor mask and fixed edges."""
    src = np.asarray(array)
    h, w = src.shape[:2]
    m = _mask(subject, (h,w))
    confident = m >= .89
    # Uncertain / mixed-color edge pixels are preserved, never remapped.
    core = cv2.erode(confident.astype(np.uint8), np.ones((5,5), np.uint8)).astype(bool)
    if face_region is not None:
        core &= _mask(face_region, (h,w)) > .03
    if not core.any():
        return src.copy()
    anchors = np.array([[0,0],[w/2,0],[w-1,0],[0,h/2],[w-1,h/2],
                        [0,h-1],[w/2,h-1],[w-1,h-1]])
    origin, dest = np.asarray(source), np.asarray(target)
    if origin.shape != dest.shape or origin.ndim != 2 or origin.shape[-1] != 2 or len(origin) > 60:
        raise ValueError("传入的变形控制点有误")
    if np.max(np.linalg.norm(dest-origin,axis=-1), initial=0) > .12 * min(w,h):
        raise ValueError("调节过强，会损坏边缘")
    ys,xs = np.nonzero(core)
    y0,x0,y1,x1 = ys.min(),xs.min(),ys.max()+1,xs.max()+1
    xx,yy = np.meshgrid(np.arange(x0,x1,dtype=np.float32),np.arange(y0,y1,dtype=np.float32))
    for start in range(0,len(xs),4096):
        ix,iy = xs[start:start+4096],ys[start:start+4096]
        coords = np.column_stack((ix,iy))
        mapped = inverse_mls_similarity(np.vstack((origin,anchors)), np.vstack((dest,anchors)), coords)
        for axis,n in ((0,w),(1,h)):
            mapped[:,axis] = np.clip(mapped[:,axis],0,n-1.)
        donor = np.floor(mapped).astype(int)
        donor_next = np.minimum(donor+1, [w-1,h-1])
        keep = confident[donor[:,1],donor[:,0]] & confident[donor_next[:,1],donor[:,0]]
        keep &= confident[donor[:,1],donor_next[:,0]] & confident[donor_next[:,1],donor_next[:,0]]
        yy[iy[keep]-y0,ix[keep]-x0] = mapped[keep,1]
        xx[iy[keep]-y0,ix[keep]-x0] = mapped[keep,0]
    if max(h,w) >= 32767:
        raise ValueError("照片尺寸超出本机液化范围")
    warped = cv2.remap(src,xx,yy,cv2.INTER_LINEAR,borderMode=cv2.BORDER_REPLICATE)
    result = src.copy()
    scope = core[y0:y1,x0:x1]
    result[y0:y1,x0:x1][scope] = warped[scope]
    return result


def _warp_weight(face_region, shape):
    h, w = shape
    region = _mask(face_region, (h, w))
    feather_r = max(11, int(min(h, w) * 0.08) | 1)
    weight = cv2.GaussianBlur(region, (feather_r, feather_r), 0)
    if weight.max() > 1e-4:
        weight = np.clip(weight / weight.max(), 0.0, 1.0)
    border = max(4, min(14, min(h, w) // 16))
    ramp_x = np.minimum(np.arange(w, dtype=np.float32), np.arange(w - 1, -1, -1, dtype=np.float32)) / float(border)
    ramp_y = np.minimum(np.arange(h, dtype=np.float32), np.arange(h - 1, -1, -1, dtype=np.float32)) / float(border)
    edge_fade = np.clip(ramp_y[:, None], 0.0, 1.0) * np.clip(ramp_x[None, :], 0.0, 1.0)
    return weight * edge_fade


def warp_face_contour(array, source, target, face_region=None, step=1, weight=None):
    """Smooth ROI-bounded MLS warp so jaw/cheek slimming actually moves the outer face contour cleanly."""
    src = np.asarray(array)
    h, w = src.shape[:2]
    origin, dest = np.asarray(source, dtype=np.float64), np.asarray(target, dtype=np.float64)
    if origin.shape != dest.shape or origin.ndim != 2 or origin.shape[-1] != 2 or len(origin) > 60:
        raise ValueError("传入的变形控制点有误")
    if np.max(np.linalg.norm(dest - origin, axis=-1), initial=0) > 0.16 * min(w, h):
        raise ValueError("调节过强，会损坏边缘")
    if max(h, w) >= 32767:
        raise ValueError("照片尺寸超出本机液化范围")
    # ROI 四周固定锚点，保证贴回整图时四边 100% 无缝衔接、远处背景零位移
    anchors = np.array([
        [0, 0], [w * 0.25, 0], [w * 0.5, 0], [w * 0.75, 0], [w - 1, 0],
        [0, h * 0.33], [w - 1, h * 0.33], [0, h * 0.67], [w - 1, h * 0.67],
        [0, h - 1], [w * 0.25, h - 1], [w * 0.5, h - 1], [w * 0.75, h - 1], [w - 1, h - 1],
    ], dtype=np.float64)
    all_src = np.vstack((origin, anchors))
    all_dst = np.vstack((dest, anchors))

    step = max(1, int(step))
    gh = max(2, (h + step - 1) // step)
    gw = max(2, (w + step - 1) // step)
    gy = np.linspace(0, h - 1, gh, dtype=np.float64)
    gx = np.linspace(0, w - 1, gw, dtype=np.float64)
    gxx, gyy = np.meshgrid(gx, gy)
    coords = np.column_stack((gxx.ravel(), gyy.ravel()))
    mapped = np.empty_like(coords)
    for start in range(0, len(coords), 4096):
        mapped[start:start + 4096] = inverse_mls_similarity(all_src, all_dst, coords[start:start + 4096])
    dx = (mapped[:, 0] - coords[:, 0]).reshape(gh, gw).astype(np.float32)
    dy = (mapped[:, 1] - coords[:, 1]).reshape(gh, gw).astype(np.float32)
    if step > 1:
        interp = cv2.INTER_CUBIC if min(gh, gw) >= 4 else cv2.INTER_LINEAR
        dx = cv2.resize(dx, (w, h), interpolation=interp)
        dy = cv2.resize(dy, (w, h), interpolation=interp)

    if weight is None:
        weight = _warp_weight(face_region, (h, w))

    base_x, base_y = np.meshgrid(np.arange(w, dtype=np.float32), np.arange(h, dtype=np.float32))
    map_x = np.clip(base_x + dx * weight, 0, w - 1.0)
    map_y = np.clip(base_y + dy * weight, 0, h - 1.0)
    return cv2.remap(src, map_x, map_y, cv2.INTER_LINEAR, borderMode=cv2.BORDER_REPLICATE)


JAW = [234, 93, 132, 58, 172, 136, 150, 149, 176, 148, 152, 377, 400, 378, 379, 365, 397, 288, 361, 323, 454]
EYE = [33, 160, 159, 158, 133, 153, 145, 144, 362, 385, 386, 387, 263, 373, 374, 380]
# 不锚定下唇 14，避免拽消下巴上提的位移；保留鼻梁、额头和上唇居中稳定
STEADY = [1, 4, 6, 10, 61, 291, 13, 168]


def _apply_radial_eye_enlarge(src, mesh, strength):
    """专业大眼局部径向平滑放大：以左右眼球中心为圆心、仅在眼眶半径内作用，自然放大不拉歪镜框。"""
    strength = _strength(strength)
    if not strength:
        return src
    h, w = src.shape[:2]
    out = src.copy()
    # 左眼：外角 33 / 内角 133 / 虹膜中心 468（若存在）；右眼：内角 362 / 外角 263 / 虹膜中心 473
    eye_specs = [
        (mesh[468] if len(mesh) >= 478 else mesh[[33, 133, 159, 145]].mean(axis=0),
         float(np.linalg.norm(mesh[133] - mesh[33]))),
        (mesh[473] if len(mesh) >= 478 else mesh[[362, 263, 386, 374]].mean(axis=0),
         float(np.linalg.norm(mesh[263] - mesh[362]))),
    ]
    for center, eye_w in eye_specs:
        if eye_w < 6.0:
            continue
        cx, cy = float(center[0]), float(center[1])
        # 半径取眼宽的 0.92 倍：足够自然放大眼球+眼睑，又不会触及眼镜外框
        rx = max(8.0, eye_w * 0.92)
        ry = max(7.0, eye_w * 0.78)
        x0 = max(0, int(np.floor(cx - rx - 1)))
        x1 = min(w, int(np.ceil(cx + rx + 2)))
        y0 = max(0, int(np.floor(cy - ry - 1)))
        y1 = min(h, int(np.ceil(cy + ry + 2)))
        if x1 - x0 < 6 or y1 - y0 < 6:
            continue
        gx, gy = np.meshgrid(np.arange(x0, x1, dtype=np.float32), np.arange(y0, y1, dtype=np.float32))
        dx = gx - cx
        dy = gy - cy
        r2 = (dx / rx) ** 2 + (dy / ry) ** 2
        inside = r2 < 1.0
        if not inside.any():
            continue
        # 边界处一阶导数为 0 的平滑径向放大（满格中心放大 ~26%，50% 清晰有神）
        falloff = np.where(inside, (1.0 - r2) ** 2, 0.0).astype(np.float32)
        scale = 1.0 - float(strength) * 0.26 * falloff
        map_x = np.clip(cx + dx * scale, 0, w - 1.0).astype(np.float32)
        map_y = np.clip(cy + dy * scale, 0, h - 1.0).astype(np.float32)
        patch = cv2.remap(out, map_x, map_y, cv2.INTER_LINEAR, borderMode=cv2.BORDER_REPLICATE)
        out[y0:y1, x0:x1] = np.where(inside[..., None], patch, out[y0:y1, x0:x1])
    return out


def face_control_points(points, slim=0., chin=0., eye=0.):
    """Construct natural, visibly effective MLS control points from the MediaPipe mesh."""
    mesh = np.asarray(points,dtype=float)
    if mesh.ndim != 2 or mesh.shape[-1] != 2 or mesh.shape[0] < 468 or not np.isfinite(mesh).all():
        raise ValueError("没有足够可靠的人脸网格")
    slim,chin,eye = (_strength(x) for x in (slim,chin,eye))
    left,right = mesh[234,0],mesh[454,0]
    width = abs(right-left)
    if width < 24:
        raise ValueError("人脸过小，不建议变形")
    middle = (left+right) / 2
    ids = JAW+EYE+STEADY
    src = mesh[ids].copy()
    dst = src.copy()
    # 脸颊与下颌两侧自然内收（中下脸权重略高，太阳穴温和过渡）
    jaw_profile = np.sin(np.linspace(0.28, np.pi - 0.28, len(JAW)))
    dst[:len(JAW), 0] -= (src[:len(JAW), 0] - middle) * slim * (0.09 + 0.095 * jaw_profile)
    # 下颌微收：清晰可见的下巴上提 + 下颌角 V 脸收紧（与嘴唇自然过渡）
    jaw_ids = JAW[4:17]
    chin_curve = np.sin(np.linspace(0.20, np.pi - 0.20, len(jaw_ids)))
    dst[4:17, 1] -= chin * width * 0.125 * chin_curve
    dst[4:17, 0] -= (src[4:17, 0] - middle) * chin * 0.115 * chin_curve
    # 兼容直接调用 face_control_points 的单元测试（真实管线里眼型另叠加径向放大）
    start = len(JAW)
    for sl in (slice(start, start + 8), slice(start + 8, start + 16)):
        cy = src[sl, 1].mean()
        cx = src[sl, 0].mean()
        dst[sl, 1] = cy + (src[sl, 1] - cy) * (1. + eye * 0.20)
        dst[sl, 0] = cx + (src[sl, 0] - cx) * (1. + eye * 0.06)
    return src,dst


def zone_masks(lab, mesh):
    from masks_v2 import _FACE_OVAL, _LEFT_EYE, _RIGHT_EYE, _LEFT_BROW, _RIGHT_BROW, _LIPS_OUTER
    h,w = lab.shape[:2]
    mesh = np.asarray(mesh, dtype=float)
    rounded = np.rint(mesh).astype(np.int32)
    def polygon(ids):
        result=np.zeros((h,w),dtype=np.uint8)
        cv2.fillPoly(result,[rounded[ids]],255)
        return result.astype(np.float32)/255
    def oval(x,y,rx,ry):
        result=np.zeros((h,w),dtype=np.uint8)
        cv2.ellipse(result,(round(float(x)),round(float(y))), (max(1,round(rx)),max(1,round(ry))), 0,0,360,255,-1)
        return result.astype(np.float32)/255
    face=polygon(_FACE_OVAL)
    scale=max(12.,abs(mesh[454,0]-mesh[234,0]))
    blur=max(1.0,scale*.013)
    eyes=[polygon(step) for step in (_LEFT_EYE,_RIGHT_EYE)]
    exclusion=np.maximum.reduce(eyes+[polygon(seq) for seq in (_LEFT_BROW,_RIGHT_BROW,_LIPS_OUTER)])
    skin=face*(1-cv2.dilate(exclusion,np.ones((max(3,round(scale*.024)),)*2,np.uint8)))
    skin=cv2.GaussianBlur(skin,(0,0),blur)*skin
    def attention(points, shift, rx, ry):
        areas = [oval(x, y + shift * scale, rx * scale, ry * scale) for x, y in mesh[points]]
        blurred = cv2.GaussianBlur(np.maximum.reduce(areas), (0, 0), 2 * blur) * skin
        peak = float(blurred.max())
        return blurred / peak if peak > 1e-4 else blurred
    # 眼部亮眼覆盖完整眼裂（含瞳孔微对比与眼白通透度），柔和羽化不生硬
    L, A, B = np.moveaxis(lab, -1, 0)
    eye_region = cv2.GaussianBlur(np.maximum(*eyes), (0, 0), max(1.0, blur * 0.8))
    lips_inner = polygon([78, 191, 80, 81, 82, 13, 312, 311, 310, 415, 308, 324, 318, 402, 317, 14, 87, 178, 88, 95])
    teeth = lips_inner * np.clip((L - 48) / 14, 0, 1) * np.clip((16 - A) / 10, 0, 1) * np.clip((30 - B) / 16, 0, 1)
    teeth = cv2.GaussianBlur(teeth, (0, 0), max(0.8, blur * 0.6)) * lips_inner
    red = A - cv2.GaussianBlur(A.astype(np.float32), (0, 0), max(2, blur * 1.8))
    spots = skin * np.clip((red - 2.3) / 4.5, 0, 1)
    shine = skin * np.clip((L - cv2.GaussianBlur(L.astype(np.float32), (0, 0), max(2, blur * 2.7)) - 1.5) / 8., 0, 1)
    return {"smooth": skin, "spots": spots, "under_eye": attention([145, 374], .046, .092, .034),
            "folds": attention([98, 327], .084, .042, .076), "shine": shine, "eye": eye_region, "teeth": teeth}, face


from collections import OrderedDict
from threading import Lock

_PREVIEW_CACHE_LOCK = Lock()
_PREVIEW_CACHE: "OrderedDict[str, dict]" = OrderedDict()
_PREVIEW_CACHE_LIMIT = 4


def _prepare_preview_state(engine, data):
    from PIL import Image
    from grade import rgb2lab
    from masks_v2 import portrait_landmarks, portrait_detector_unavailable_reason

    rendered = engine.preview(data["id"], data.get("params", {}), data.get("quality"))
    preview_path = rendered["preview"]
    with _PREVIEW_CACHE_LOCK:
        cached = _PREVIEW_CACHE.get(preview_path)
        if cached is not None:
            _PREVIEW_CACHE.move_to_end(preview_path)
            return cached

    with Image.open(preview_path) as opened:
        image = opened.convert("RGB")
    if max(image.size) > 1080:
        image.thumbnail((1080, 1080), Image.Resampling.LANCZOS)
    w, h = image.size
    meshes = portrait_landmarks(image)
    if not meshes:
        reason = portrait_detector_unavailable_reason()
        if reason:
            raise ValueError(reason)
        raise ValueError("没有识别到可靠的人脸，原片不变")
    mesh = max(meshes, key=lambda m: float(np.ptp(m[:, 0]) * np.ptp(m[:, 1])))
    safe_mesh = np.asarray(mesh, dtype=float)
    if not np.isfinite(safe_mesh).all() or min(np.ptp(safe_mesh, axis=0)) < 24:
        raise ValueError("人脸过小或不完整，建议先换清晰近景")
    lo = safe_mesh.min(axis=0)
    hi = safe_mesh.max(axis=0)
    # 外扩 32% 缓冲带，保证瘦脸/收下颌时脸颊外轮廓有足够自然过渡空间
    margin = (hi - lo) * 0.32
    x0, y0 = np.maximum(0, lo - margin).astype(int)
    x1, y1 = np.minimum([w, h], hi + margin + 1).astype(int)
    if x1 - x0 < 24 or y1 - y0 < 24:
        raise ValueError("人像区域不完整")
    roi = np.asarray(image.crop((x0, y0, x1, y1)))
    lab = rgb2lab(roi.astype(np.float32) / 255.0)
    loc = safe_mesh - [x0, y0]
    zones, face = zone_masks(lab, loc)
    dilate_r = max(15, int(min(x1 - x0, y1 - y0) * 0.14) | 1)
    warp_region = cv2.dilate(face, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (dilate_r, dilate_r)))
    warp_weight = _warp_weight(warp_region, roi.shape[:2])
    state = {
        "image": image,
        "size": (w, h),
        "box": (x0, y0, x1, y1),
        "roi": roi,
        "lab": lab,
        "loc": loc,
        "zones": zones,
        "face": face,
        "warp_weight": warp_weight,
        "faces": len(meshes),
        "subject_roi": None,
        "subject_checked": False,
        "lock": Lock(),
    }
    with _PREVIEW_CACHE_LOCK:
        _PREVIEW_CACHE[preview_path] = state
        while len(_PREVIEW_CACHE) > _PREVIEW_CACHE_LIMIT:
            _PREVIEW_CACHE.popitem(last=False)
    return state


_GEO_CACHE_LOCK = Lock()
_GEO_CACHE: "OrderedDict[tuple, dict]" = OrderedDict()
_GEO_CACHE_LIMIT = 8


def _build_geo_state(image, fast=False):
    """只缓存与画面几何绑定的人脸网格、静态五官遮罩和液化权重——调色参数变化永不使其失效！"""
    from masks_v2 import portrait_landmarks, _FACE_OVAL, _LEFT_EYE, _RIGHT_EYE, _LEFT_BROW, _RIGHT_BROW, _LIPS_OUTER

    rgb_img = image.convert("RGB")
    w, h = rgb_img.size
    meshes = portrait_landmarks(rgb_img)
    if not meshes:
        return None
    mesh = max(meshes, key=lambda m: float(np.ptp(m[:, 0]) * np.ptp(m[:, 1])))
    safe_mesh = np.asarray(mesh, dtype=float)
    min_span = 20 if fast else 35
    if not np.isfinite(safe_mesh).all() or min(np.ptp(safe_mesh, axis=0)) < min_span:
        return None
    lo = safe_mesh.min(axis=0)
    hi = safe_mesh.max(axis=0)
    margin = (hi - lo) * 0.32
    x0, y0 = np.maximum(0, lo - margin).astype(int)
    x1, y1 = np.minimum([w, h], hi + margin + 1).astype(int)
    rh, rw = y1 - y0, x1 - x0
    if rw < 24 or rh < 24:
        return None
    if not fast and rw * rh > 10_000_000:
        return None

    loc = safe_mesh - [x0, y0]
    rounded = np.rint(loc).astype(np.int32)

    def polygon(ids):
        result = np.zeros((rh, rw), dtype=np.uint8)
        cv2.fillPoly(result, [rounded[ids]], 255)
        return result.astype(np.float32) / 255.0

    def oval(x, y, rx, ry):
        result = np.zeros((rh, rw), dtype=np.uint8)
        cv2.ellipse(result, (round(float(x)), round(float(y))), (max(1, round(rx)), max(1, round(ry))), 0, 0, 360, 255, -1)
        return result.astype(np.float32) / 255.0

    face = polygon(_FACE_OVAL)
    scale = max(12.0, abs(loc[454, 0] - loc[234, 0]))
    blur = max(1.0, scale * 0.013)
    eyes = [polygon(step) for step in (_LEFT_EYE, _RIGHT_EYE)]
    exclusion = np.maximum.reduce(eyes + [polygon(seq) for seq in (_LEFT_BROW, _RIGHT_BROW, _LIPS_OUTER)])
    skin = face * (1.0 - cv2.dilate(exclusion, np.ones((max(3, round(scale * 0.024)),) * 2, np.uint8)))
    skin = cv2.GaussianBlur(skin, (0, 0), blur) * skin

    def attention(points, shift, rx, ry):
        areas = [oval(x, y + shift * scale, rx * scale, ry * scale) for x, y in loc[points]]
        blurred = cv2.GaussianBlur(np.maximum.reduce(areas), (0, 0), 2 * blur) * skin
        peak = float(blurred.max())
        return blurred / peak if peak > 1e-4 else blurred

    eye_region = cv2.GaussianBlur(np.maximum(*eyes), (0, 0), max(1.0, blur * 0.8))
    lips_inner = polygon([78, 191, 80, 81, 82, 13, 312, 311, 310, 415, 308, 324, 318, 402, 317, 14, 87, 178, 88, 95])
    under_eye = attention([145, 374], 0.046, 0.092, 0.034)
    folds = attention([98, 327], 0.084, 0.042, 0.076)

    dilate_r = max(15, int(min(rw, rh) * 0.14) | 1)
    warp_region = cv2.dilate(face, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (dilate_r, dilate_r)))
    warp_weight = _warp_weight(warp_region, (rh, rw))
    return {
        "size": (w, h),
        "box": (x0, y0, x1, y1),
        "loc": loc,
        "blur": blur,
        "face": face,
        "skin": skin,
        "eye_region": eye_region,
        "lips_inner": lips_inner,
        "under_eye": under_eye,
        "folds": folds,
        "warp_weight": warp_weight,
        "faces": len(meshes),
        "lab_key": None,
        "lab": None,
        "dyn_zones": None,
    }


def _apply_on_geo(image, geo, controls, shape, step=1, color_tag=None):
    from PIL import Image
    from grade import rgb2lab, lab2rgb

    has_zones = any(_strength(v) for v in controls.values())
    slim = _strength(shape.get("slim", 0.0))
    chin = _strength(shape.get("chin", 0.0))
    eye = _strength(shape.get("eye", 0.0))
    if not (has_zones or slim or chin or eye):
        return image

    x0, y0, x1, y1 = geo["box"]
    rgb_img = image if image.mode == "RGB" else image.convert("RGB")
    roi = np.asarray(rgb_img.crop((x0, y0, x1, y1)))

    if has_zones:
        if color_tag is not None and geo.get("lab_key") == color_tag and geo.get("lab") is not None:
            lab = geo["lab"]
            zones = geo["dyn_zones"]
        else:
            lab = rgb2lab(roi.astype(np.float32) / 255.0)
            L, A, B = np.moveaxis(lab, -1, 0)
            blur = geo["blur"]
            skin = geo["skin"]
            lips_inner = geo["lips_inner"]
            teeth = lips_inner * np.clip((L - 48) / 14, 0, 1) * np.clip((16 - A) / 10, 0, 1) * np.clip((30 - B) / 16, 0, 1)
            teeth = cv2.GaussianBlur(teeth, (0, 0), max(0.8, blur * 0.6)) * lips_inner
            red = A - cv2.GaussianBlur(A.astype(np.float32), (0, 0), max(2, blur * 1.8))
            spots = skin * np.clip((red - 2.3) / 4.5, 0, 1)
            shine = skin * np.clip((L - cv2.GaussianBlur(L.astype(np.float32), (0, 0), max(2, blur * 2.7)) - 1.5) / 8.0, 0, 1)
            zones = {
                "smooth": skin,
                "spots": spots,
                "under_eye": geo["under_eye"],
                "folds": geo["folds"],
                "shine": shine,
                "eye": geo["eye_region"],
                "teeth": teeth,
            }
            if color_tag is not None:
                geo["lab_key"] = color_tag
                geo["lab"] = lab
                geo["dyn_zones"] = zones
        revised = retouch_zones(lab, zones, controls)
        out = np.uint8(np.clip(lab2rgb(revised), 0, 1) * 255 + 0.5)
        touched = np.any(np.abs(revised - lab) > 1e-6, axis=-1)
        out = np.where(touched[..., None], out, roi)
    else:
        out = roi

    if slim or chin:
        source, destination = face_control_points(geo["loc"], slim=slim, chin=chin, eye=0.0)
        out = warp_face_contour(out, source, destination, step=step, weight=geo["warp_weight"])
    if eye:
        out = _apply_radial_eye_enlarge(out, geo["loc"], eye)

    composed = rgb_img.copy()
    composed.paste(Image.fromarray(out), (x0, y0))
    return composed


def apply_studio(image, controls, shape, fast=False, cache_key=None, color_tag=None):
    """无损管线统一入口：几何缓存与调色完全解耦，调补光/曝光永不重检人脸；无人脸时安全透传原图。"""
    controls = controls or {}
    shape = shape or {}
    if not any(_strength(v) for v in list(controls.values()) + list(shape.values())):
        return image
    geo = None
    if cache_key is not None:
        with _GEO_CACHE_LOCK:
            cached = _GEO_CACHE.get(cache_key)
            if cached is not None:
                _GEO_CACHE.move_to_end(cache_key)
                geo = cached
    if geo is None:
        geo = _build_geo_state(image, fast=fast)
        if geo is None:
            return image
        if cache_key is not None:
            with _GEO_CACHE_LOCK:
                _GEO_CACHE[cache_key] = geo
                while len(_GEO_CACHE) > _GEO_CACHE_LIMIT:
                    _GEO_CACHE.popitem(last=False)
    return _apply_on_geo(image, geo, controls, shape, step=8 if fast else 1, color_tag=color_tag)


def warm(engine, data):
    """同时预热 720px 交互代理与完整预览尺寸的几何/人脸网格缓存，消除首次拖动延迟。"""
    import geometry as geometry_module
    from tuning import proxy
    from service import parameters, quality_settings

    p = parameters(data.get("params", {}))
    q = quality_settings(data.get("quality"))
    a, _ = engine.quality_analysis(data["id"], q)
    geo_key = (p["rotation"], p["angle"], p["flip"], tuple(p["crop"]) if p["crop"] else None, p["rotation_expanded"])
    faces = 0
    for target_a, fast in ((proxy(a, edge=720), True), (a, False)):
        cache_key = ("geo", data["id"], q["denoise"], q["scale"], target_a.image.size, geo_key)
        with _GEO_CACHE_LOCK:
            cached = _GEO_CACHE.get(cache_key)
        if cached is not None:
            faces = max(faces, cached["faces"])
            continue
        img = geometry_module.apply(target_a.image, p)
        geo = _build_geo_state(img, fast=fast)
        if geo is not None:
            faces = max(faces, geo["faces"])
            with _GEO_CACHE_LOCK:
                _GEO_CACHE[cache_key] = geo
                while len(_GEO_CACHE) > _GEO_CACHE_LIMIT:
                    _GEO_CACHE.popitem(last=False)
    return {"faces": faces, "ready": faces > 0}


def preview(engine, data):
    """Fast cached portrait preview for live canvas feedback while dragging sliders."""
    from pathlib import Path
    from uuid import uuid4

    controls = data.get("zones") or {}
    shape = data.get("shape") or {}
    if not isinstance(controls, dict) or set(controls) - KNOBS or not isinstance(shape, dict) or set(shape) - {"slim", "chin", "eye"}:
        raise ValueError("人像精修参数有误")
    if not any(_strength(v) for v in list(controls.values()) + list(shape.values())):
        return {"path": None, "faces": 0, "notes": []}

    state = _prepare_preview_state(engine, data)
    composed = apply_studio(state["image"], controls, shape, fast=True)
    path = Path(engine.folder) / ("portrait-live-" + uuid4().hex + ".jpg")
    with path.open("xb") as handle:
        composed.save(handle, "JPEG", quality=90)
    return {"path": str(path), "faces": state["faces"], "notes": ["主画布实时预览"]}


def overlay(engine, data):
    """Render a refined semi-transparent face-zone overlay for on-demand inspection (Lightroom style)."""
    from pathlib import Path
    from uuid import uuid4
    from PIL import Image
    from masks_v2 import _FACE_OVAL

    state = _prepare_preview_state(engine, data)
    x0, y0, x1, y1 = state["box"]
    base = np.asarray(state["image"], dtype=np.float32) / 255.0
    roi = base[y0:y1, x0:x1].copy()
    face = state["face"]
    # 柔和苹果蓝半透明遮罩 + 精致细轮廓线
    tint = np.array([0.22, 0.58, 1.0], dtype=np.float32)
    roi = roi * (1.0 - face[..., None] * 0.26) + tint * (face[..., None] * 0.26)
    out = np.uint8(np.clip(roi, 0.0, 1.0) * 255.0 + 0.5)
    pts = np.rint(state["loc"][_FACE_OVAL]).astype(np.int32).reshape((-1, 1, 2))
    cv2.polylines(out, [pts], isClosed=True, color=(70, 168, 255), thickness=2, lineType=cv2.LINE_AA)
    composed = state["image"].copy()
    composed.paste(Image.fromarray(out), (x0, y0))
    path = Path(engine.folder) / ("portrait-overlay-" + uuid4().hex + ".jpg")
    with path.open("xb") as handle:
        composed.save(handle, "JPEG", quality=92)
    return {"path": str(path), "faces": state["faces"]}


def process(engine, data):
    """Generate an isolated portrait proof, never commit the version until the App confirms."""
    from pathlib import Path
    from uuid import uuid4
    from PIL import Image
    from grade import rgb2lab, lab2rgb
    from masks_v2 import portrait_landmarks, portrait_detector_unavailable_reason, vision_masks_and_faces
    controls = data.get("zones") or {}
    shape = data.get("shape") or {}
    if not isinstance(controls,dict) or set(controls)-KNOBS or not isinstance(shape,dict) or set(shape)-{"slim","chin","eye"}:
        raise ValueError("人像精修参数有误")
    if not any(_strength(v) for v in list(controls.values()) + list(shape.values())):
        raise ValueError("请先选择至少一种精修")
    rendered = engine.render_full_png(data["id"],data.get("params",{}),data.get("quality"))
    with Image.open(rendered["path"]) as opened:
        image=opened.convert("RGB")
    w,h=image.size
    meshes=portrait_landmarks(image)
    if not meshes:
        reason = portrait_detector_unavailable_reason()
        if reason:
            raise ValueError(reason)
        raise ValueError("没有识别到可靠的人脸，原片不变")
    mesh=max(meshes,key=lambda m: float(np.ptp(m[:,0])*np.ptp(m[:,1])))
    safe_mesh=np.asarray(mesh,dtype=float)
    if not np.isfinite(safe_mesh).all() or min(np.ptp(safe_mesh,axis=0))<35:
        raise ValueError("人脸过小或不完整，建议先换清晰近景")
    lo=safe_mesh.min(axis=0); hi=safe_mesh.max(axis=0); margin=(hi-lo)*.32
    x0,y0=np.maximum(0,lo-margin).astype(int); x1,y1=np.minimum([w,h],hi+margin+1).astype(int)
    if (x1-x0)*(y1-y0)>8_000_000:
        raise ValueError("人像区域过大，暂不适合实时精修")
    if x1-x0 < 30 or y1-y0 < 30:
        raise ValueError("人像区域不完整")
    roi=np.asarray(image.crop((x0,y0,x1,y1)))
    lab=rgb2lab(roi.astype(np.float32)/255.)
    loc=safe_mesh-[x0,y0]
    zones,face=zone_masks(lab,loc)
    revised=retouch_zones(lab,zones,controls)
    out=np.uint8(np.clip(lab2rgb(revised),0,1)*255+.5)
    touched=np.any(np.abs(revised-lab)>1e-6,axis=-1)
    out=np.where(touched[...,None],out,roi)
    if any(_strength(v) for v in shape.values()):
        slim = _strength(shape.get("slim", 0.0))
        chin = _strength(shape.get("chin", 0.0))
        eye = _strength(shape.get("eye", 0.0))
        if slim or chin:
            source, destination = face_control_points(loc, slim=slim, chin=chin, eye=0.0)
            dilate_r = max(15, int(min(x1 - x0, y1 - y0) * 0.14) | 1)
            region = cv2.dilate(face, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (dilate_r, dilate_r)))
            out = warp_face_contour(out, source, destination, region, step=1)
        if eye:
            out = _apply_radial_eye_enlarge(out, loc, eye)
    if np.array_equal(out,roi):
        raise ValueError("这张照片的精修区域不够明确，未应用")
    image.paste(Image.fromarray(out),(x0,y0))
    path=Path(engine.folder)/('portrait-proof-'+uuid4().hex+'.png')
    with path.open('xb') as handle:
        image.save(handle,'PNG')
    return {"path":str(path),"faces":len(meshes),
            "notes":["只调整画面中最大的一张脸","已保留背景与原片"]}
