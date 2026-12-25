"""高精度局部遮罩（第 2 层）：
1. macOS 原生 Vision：发丝级人像遮罩（person）+ 前景主体遮罩（subject），零模型下载；
2. MediaPipe 478 点人脸网格：精准脸部皮肤遮罩（自动挖空眼睛、眉毛、嘴唇），并输出每张脸的亮度统计；
3. 天空遮罩边缘引导精修：消除 128×128 锯齿，压低雾景远山误判。
所有增强均带缓存与安全回退，非 macOS 或依赖缺失时自动回退到现有分割，不报错不阻塞。
"""
from collections import OrderedDict
from hashlib import sha256
import json
import os
from pathlib import Path
from platform import machine
from threading import RLock
import subprocess
import sys
import tempfile
import cv2
import numpy as np
from PIL import Image

from paths import ASSETS

_SWIFT_SRC = Path(__file__).resolve().parent / 'vision_mask.swift'
_BIN_OVERRIDE = os.environ.get('SUITONE_VISION_MASK', '').strip()
_BIN_PATH = Path(_BIN_OVERRIDE) if _BIN_OVERRIDE else (ASSETS / 'vision_mask')
_lock = RLock()
_vision_cache = OrderedDict()
_cull_cache = OrderedDict()
_compile_attempted = False

# MediaPipe FaceMesh 478 点标准轮廓索引（脸廓、双眉、双眼、外唇）
_FACE_OVAL = [10, 338, 297, 332, 284, 251, 389, 356, 454, 323, 361, 288,
              397, 365, 379, 378, 400, 377, 152, 148, 176, 149, 150, 136,
              172, 58, 132, 93, 234, 127, 162, 21, 54, 103, 67, 109]
_LEFT_EYE = [33, 246, 161, 160, 159, 158, 157, 173, 133, 155, 154, 153, 145, 144, 163, 7]
_RIGHT_EYE = [362, 398, 384, 385, 386, 387, 388, 466, 263, 249, 390, 373, 374, 380, 381, 382]
_LEFT_BROW = [70, 63, 105, 66, 107, 55, 65, 52, 53, 46]
_RIGHT_BROW = [300, 293, 334, 296, 336, 285, 295, 282, 283, 276]
_LIPS_OUTER = [61, 185, 40, 39, 37, 0, 267, 269, 270, 409, 291, 375, 321, 405, 314, 17, 84, 181, 91, 146]

_face_lock = RLock()
_face_detector = None


def _ensure_vision_binary():
    global _compile_attempted
    if sys.platform != 'darwin':
        return None
    if not _SWIFT_SRC.is_file():
        return _BIN_PATH if _BIN_PATH.is_file() else None
    source_mtime = _SWIFT_SRC.stat().st_mtime
    if _BIN_PATH.is_file() and _BIN_PATH.stat().st_mtime >= source_mtime:
        return _BIN_PATH
    with _lock:
        if not _compile_attempted:
            _compile_attempted = True
            try:
                import fcntl
                _BIN_PATH.parent.mkdir(parents=True, exist_ok=True)
                # 多个引擎进程共用缓存，只有第一个需要重新编译组件。
                with open(_BIN_PATH.with_suffix('.lock'), 'a') as lock_file:
                    fcntl.flock(lock_file.fileno(), fcntl.LOCK_EX)
                    if _BIN_PATH.is_file() and _BIN_PATH.stat().st_mtime >= source_mtime:
                        return _BIN_PATH
                    with tempfile.TemporaryDirectory(prefix='.vision-build-', dir=_BIN_PATH.parent) as folder:
                        tmp_bin = Path(folder) / _BIN_PATH.name
                        res = subprocess.run(
                            ['swiftc', '-O', '-target', f'{machine()}-apple-macos14.0',
                             str(_SWIFT_SRC), '-o', str(tmp_bin)],
                            capture_output=True, timeout=60,
                        )
                        if res.returncode == 0 and tmp_bin.is_file():
                            tmp_bin.replace(_BIN_PATH)
            except (OSError, subprocess.SubprocessError):
                pass
    return _BIN_PATH if _BIN_PATH.is_file() else None


def vision_masks_and_faces(image):
    """返回与原图同尺寸的人像、主体遮罩，以及左上角为原点的归一化人脸候选框。"""
    binary = _ensure_vision_binary()
    if binary is None:
        return None, None, None
    rgb = image.convert('RGB')
    digest = sha256(rgb.tobytes()).hexdigest()
    key = (rgb.size, digest)
    with _lock:
        if key in _vision_cache:
            _vision_cache.move_to_end(key)
            return _vision_cache[key]
    person_m, subject_m, face_boxes = None, None, None
    try:
        with tempfile.TemporaryDirectory(prefix='vision-mask-') as folder:
            root = Path(folder)
            src_path = root / 'in.jpg'
            p_path = root / 'person.png'
            s_path = root / 'subject.png'
            faces_path = root / 'faces.json'
            # Vision 推理在长边 1024 上精度和速度最佳，再双三次缩放回原尺寸。
            work = rgb.copy()
            work.thumbnail((1024, 1024), Image.Resampling.LANCZOS)
            work.save(src_path, format='JPEG', quality=92)
            res = subprocess.run([str(binary), str(src_path), str(p_path), str(s_path), str(faces_path)],
                                 capture_output=True, timeout=15)
            if res.returncode == 0:
                if p_path.exists():
                    with Image.open(p_path) as pm:
                        person_m = np.asarray(pm.convert('L').resize(rgb.size, Image.Resampling.BICUBIC), np.float32) / 255.0
                if s_path.exists():
                    with Image.open(s_path) as sm:
                        subject_m = np.asarray(sm.convert('L').resize(rgb.size, Image.Resampling.BICUBIC), np.float32) / 255.0
                if faces_path.exists():
                    face_boxes = json.loads(faces_path.read_text())
    except (OSError, subprocess.SubprocessError, ValueError):
        pass
    result = (person_m, subject_m, face_boxes)
    with _lock:
        _vision_cache[key] = result
        while len(_vision_cache) > 12:
            _vision_cache.popitem(last=False)
    return result


def vision_instance_at(image, point):
    """返回点中单个显著前景的二值遮罩。点到背景或原生分割不可用时返回 None。"""
    binary = _ensure_vision_binary()
    if binary is None:
        return None
    work = image.convert('RGB')
    work.thumbnail((1024, 1024), Image.Resampling.LANCZOS)
    x, y = point
    try:
        with tempfile.TemporaryDirectory(prefix='vision-instance-') as folder:
            root = Path(folder)
            source, output = root / 'input.jpg', root / 'mask.png'
            work.save(source, quality=92)
            result = subprocess.run([str(binary), str(source), '--instance-at', str(x), str(y), str(output)],
                                    capture_output=True, timeout=15)
            if result.returncode != 0 or not output.is_file():
                return None
            with Image.open(output) as mask:
                inside = np.asarray(mask.convert('L').resize(image.size, Image.Resampling.BILINEAR)) > 127
            column = min(int(x * image.width), image.width - 1)
            row = min(int(y * image.height), image.height - 1)
            return inside if inside[row, column] else None
    except (OSError, subprocess.SubprocessError, ValueError):
        return None


def vision_cull_signals(image):
    """低开销的场景标签与人脸框，筛片、构图和样片推荐共用。"""
    if min(image.size) < 96:
        return None
    binary = _ensure_vision_binary()
    if binary is None:
        return None
    work = image.copy()
    work.thumbnail((1200, 1200), Image.Resampling.LANCZOS)
    key = (work.size, sha256(work.tobytes()).digest())
    with _lock:
        if key in _cull_cache:
            _cull_cache.move_to_end(key)
            return _cull_cache[key]
    try:
        with tempfile.TemporaryDirectory(prefix='vision-scene-') as folder:
            root = Path(folder)
            source, output = root / 'input.jpg', root / 'scene.json'
            work.save(source, quality=92)
            command = [str(binary), str(source), '--cull-signals', str(output)]
            try:
                result = subprocess.run(command, capture_output=True, timeout=8)
            except subprocess.TimeoutExpired:
                # 忙时短暂超时，先重试标签，再退回简化的场景分组。
                output.unlink(missing_ok=True)
                result = subprocess.run(command, capture_output=True, timeout=20)
            if result.returncode != 0 or not output.is_file():
                return None
            signals = json.loads(output.read_text())
    except (OSError, subprocess.SubprocessError, ValueError):
        return None
    with _lock:
        _cull_cache[key] = signals
        while len(_cull_cache) > 256:
            _cull_cache.popitem(last=False)
    return signals


def _get_face_detector():
    global _face_detector
    model = ASSETS / 'face' / 'face_landmarker.task'
    if _face_detector is None and model.exists():
        try:
            from mediapipe.tasks import python as tasks
            from mediapipe.tasks.python import vision
            options = vision.FaceLandmarkerOptions(
                base_options=tasks.BaseOptions(model_asset_path=str(model)),
                num_faces=12,
                min_face_detection_confidence=0.35,
            )
            _face_detector = vision.FaceLandmarker.create_from_options(options)
        except Exception:
            return None
    return _face_detector


def _refine_face_landmarks(image, detect, face_boxes):
    width, height = image.size
    landmarks = list(detect(image))
    def oval_geometry(points):
        outline = points[_FACE_OVAL]
        low, high = outline.min(axis=0), outline.max(axis=0)
        return (low + high) / 2, high - low

    # Vision 提供候选位置，只有 MediaPipe 在放大后的局部确认了脸才补进蒙版。
    if face_boxes and not landmarks:
        # 活动照片常把主体放在中上部。全幅失败时补一次较大的取景，
        # 防止后排的小脸被 Vision 找到，正中偏侧脸的主角却被漏掉。
        crop = (width // 4, 0, width * 3 // 4, height * 2 // 3)
        view = image.crop(crop)
        for points in detect(view):
            center_x, center_y = points[1]
            if 0 < center_x < view.width and 0 < center_y < view.height:
                landmarks.append(points + [crop[0], crop[1]])

    candidates = sorted(face_boxes or (), key=lambda box: (box[2] - box[0]) * (box[3] - box[1]), reverse=True)
    for box in candidates[:12]:
        if len(landmarks) >= 12:
            break
        left, top, right, bottom = np.clip(box, 0, 1) * [width, height, width, height]
        face_width, face_height = right - left, bottom - top
        if min(face_width, face_height) < 8:
            continue
        x, y = (left + right) / 2, (top + bottom) / 2
        # 侧脸的鼻尖可落到检测框边缘，用脸部轮廓来匹配同一张脸。
        center = np.array([x, y])
        tolerance = np.array([face_width, face_height]) * .45
        if any(np.all(np.abs(oval_geometry(points)[0] - center) < tolerance) for points in landmarks):
            continue
        radius = max(face_width, face_height) * .95
        x0, y0 = max(0, int(x - radius)), max(0, int(y - radius))
        x1, y1 = min(width, int(x + radius + 1)), min(height, int(y + radius + 1))
        for points in detect(image.crop((x0, y0, x1, y1))):
            points = points + [x0, y0]
            face_center, size = oval_geometry(points)
            if (np.all(np.abs(face_center - center) < tolerance)
                    and size[0] <= face_width * 1.2 and size[1] <= face_height * 1.35):
                landmarks.append(points)
                break
    return landmarks


def _vision_box_face_skin(image, lab, face_boxes):
    """MediaPipe 缺失时的 macOS Vision 人脸框零依赖兜底：
    以每张人脸框生成柔和椭圆遮罩，并在皮肤亮度/色度范围内收紧，避开头发、背景与深黑眼瞳。
    """
    if not face_boxes:
        return None, [], []
    W, H = image.size
    rgb = np.asarray(image.convert('RGB'), np.uint8)
    ycbcr = cv2.cvtColor(rgb, cv2.COLOR_RGB2YCrCb)
    skin_like = ((ycbcr[..., 1] >= 125) & (ycbcr[..., 1] <= 185)
                 & (ycbcr[..., 2] >= 72) & (ycbcr[..., 2] <= 140)
                 & (ycbcr[..., 0] >= 35)).astype(np.float32)

    mask = np.zeros((H, W), np.float32)
    faces = []
    instances = []
    bg_luma = float(np.median(lab[..., 0]))
    for box in face_boxes[:12]:
        try:
            x0, y0, x1, y1 = (float(v) for v in np.clip(box, 0, 1))
        except (TypeError, ValueError):
            continue
        if x1 <= x0 or y1 <= y0:
            continue
        px0, py0, px1, py1 = x0 * W, y0 * H, x1 * W, y1 * H
        bw, bh = px1 - px0, py1 - py0
        if min(bw, bh) < 8:
            continue
        cx, cy = (px0 + px1) * 0.5, py0 + bh * 0.52
        rx, ry = max(2, int(round(bw * 0.44))), max(2, int(round(bh * 0.48)))
        single = np.zeros((H, W), np.uint8)
        cv2.ellipse(single, (int(round(cx)), int(round(cy))), (rx, ry), 0, 0, 360, 255, -1)
        inside_oval = single > 127
        if not inside_oval.any():
            continue
        # 若椭圆内肤色占比足够，结合肤色权重避免把头发/头盔/背景提亮；极度逆光/黑白照则回退椭圆。
        weighted = (single.astype(np.float32) / 255.0)
        if float(skin_like[inside_oval].mean()) >= 0.18:
            # 对肤色先轻度膨胀，避免五官边缘出现硬洞
            sk = cv2.GaussianBlur(skin_like, (max(3, (min(W, H) // 160) | 1),) * 2, 0)
            weighted = weighted * np.clip(sk * 1.15 + 0.18, 0.0, 1.0)
        k = max(5, (min(W, H) // 90) | 1)
        soft = cv2.GaussianBlur(weighted, (k, k), 0)
        mask = np.maximum(mask, soft)

        sample = inside_oval & (skin_like > 0.5)
        if np.count_nonzero(sample) < 30:
            sample = inside_oval
        f_l = float(np.median(lab[..., 0][sample]))
        f_a = float(np.mean(lab[..., 1][sample]))
        f_b = float(np.mean(lab[..., 2][sample]))
        faces.append(dict(
            box=[round(x0, 3), round(y0, 3), round(x1, 3), round(y1, 3)],
            luma=round(f_l, 1), a=round(f_a, 1), b=round(f_b, 1),
            backlit=bool(bg_luma - f_l > 16.0 and f_l < 52.0),
        ))
        left = max(0, int(px0 - k))
        top = max(0, int(py0 - k))
        right = min(W, int(px1 + k))
        bottom = min(H, int(py1 + k))
        if right > left and bottom > top:
            instances.append((left, top, soft[top:bottom, left:right].copy()))
    return (mask if mask.any() else None), faces, instances


def face_skin_and_stats(image, lab, face_boxes=()):
    """用 MediaPipe 478 点提取精准人脸皮肤遮罩（挖空眼/眉/唇），同时统计各张脸亮度。
    当 MediaPipe 或模型缺失时，自动回退到 macOS Vision 人脸框 + 肤色权重柔和遮罩，确保人像功能开箱可用。
    返回全脸遮罩、每张脸的统计，以及对应的局部遮罩和左上角坐标。
    """
    global _face_detector
    W, H = image.size
    with _face_lock:
        detector = _get_face_detector()
        if detector is None:
            return _vision_box_face_skin(image, lab, face_boxes)
        try:
            import mediapipe as mp
            def detect(view):
                rgb = np.asarray(view, np.uint8)
                result = detector.detect(mp.Image(image_format=mp.ImageFormat.SRGB, data=rgb))
                return [np.array([(point.x * view.width, point.y * view.height) for point in points])
                        for points in (result.face_landmarks or []) if len(points) >= 468]

            landmarks_list = _refine_face_landmarks(image.convert('RGB'), detect, face_boxes)
        except Exception:
            _face_detector = None
            return _vision_box_face_skin(image, lab, face_boxes)
    if not landmarks_list:
        return _vision_box_face_skin(image, lab, face_boxes)

    mask = np.zeros((H, W), np.float32)
    faces = []
    instances = []
    bg_luma = float(np.median(lab[..., 0]))
    # MediaPipe _FACE_OVAL 顶缘停在额头中上部，补光时会在发际线下方切出硬亮边；
    # 沿面部中轴将额头顶点自然向上外扩到发际线，并用肤色相似度门控自动贴合发际线边界。
    _FOREHEAD_TOP = {10, 338, 297, 332, 284, 54, 103, 67, 109}
    for lm in landmarks_list:
        pixels = np.rint(lm).astype(np.int32)
        oval = pixels[_FACE_OVAL]
        # 计算面部向上单位向量（下巴 152 → 额头 10）与脸高/脸宽
        chin_pt = lm[152].astype(np.float32)
        top_pt = lm[10].astype(np.float32)
        up_vec = top_pt - chin_pt
        face_h = float(np.linalg.norm(up_vec))
        face_w = float(np.linalg.norm(lm[454] - lm[234]))
        up_dir = up_vec / max(face_h, 1.0)

        extended_pts = lm[_FACE_OVAL].astype(np.float32).copy()
        for idx_pos, lm_idx in enumerate(_FACE_OVAL):
            if lm_idx in _FOREHEAD_TOP:
                # 额头正中向上延伸最多 ~26% 脸高，两侧太阳穴柔和收窄
                dist_x = abs(float(lm[lm_idx, 0] - top_pt[0])) / max(face_w * 0.5, 1.0)
                lift = max(0.0, 1.0 - 0.65 * dist_x * dist_x) * face_h * 0.26
                extended_pts[idx_pos] = extended_pts[idx_pos] + up_dir * lift
        ext_oval = np.rint(extended_pts).astype(np.int32)

        base_mask = np.zeros((H, W), np.uint8)
        cv2.fillPoly(base_mask, [oval], 255)
        ext_mask = np.zeros((H, W), np.uint8)
        cv2.fillPoly(ext_mask, [ext_oval], 255)

        # 用脸部内部真实肤色中值门控新增的上额头区域，自动在发际线止步、不提亮头发
        core_skin = base_mask.copy()
        for hole in (_LEFT_EYE, _RIGHT_EYE, _LEFT_BROW, _RIGHT_BROW, _LIPS_OUTER):
            cv2.fillPoly(core_skin, [pixels[hole]], 0)
        inside_core = core_skin > 127
        if inside_core.any():
            ref_l = float(np.median(lab[..., 0][inside_core]))
            ref_a = float(np.median(lab[..., 1][inside_core]))
            ref_b = float(np.median(lab[..., 2][inside_core]))
            da = lab[..., 1] - ref_a
            db = lab[..., 2] - ref_b
            dl = lab[..., 0] - ref_l
            chroma_sim = np.exp(-(da * da + db * db) / (2.0 * 11.5 * 11.5))
            luma_sim = np.exp(-(dl * dl) / (2.0 * 24.0 * 24.0))
            skin_gate = (chroma_sim * luma_sim).astype(np.float32)
        else:
            skin_gate = np.ones((H, W), np.float32)

        forehead_band = np.clip(ext_mask.astype(np.float32) - base_mask.astype(np.float32), 0.0, 255.0) / 255.0
        combined = np.clip(base_mask.astype(np.float32) / 255.0 + forehead_band * skin_gate, 0.0, 1.0)

        # 大半径柔和羽化外轮廓，彻底消除额头和下颌的硬切亮边
        outer_k = max(11, int(min(max(face_w, 40.0) * 0.14, min(W, H) * 0.09)) | 1)
        soft = cv2.GaussianBlur(combined, (outer_k, outer_k), 0)

        # 温和挖空眼/眉/唇（独立小半径羽化，确保补光不糊五官且不留生硬黑圈）
        holes = np.zeros((H, W), np.uint8)
        for hole in (_LEFT_EYE, _RIGHT_EYE, _LEFT_BROW, _RIGHT_BROW, _LIPS_OUTER):
            cv2.fillPoly(holes, [pixels[hole]], 255)
        hole_k = max(5, int(max(face_w, 40.0) * 0.03) | 1)
        hole_soft = cv2.GaussianBlur(holes.astype(np.float32) / 255.0, (hole_k, hole_k), 0)
        soft = np.clip(soft * (1.0 - hole_soft * 0.85), 0.0, 1.0)
        mask = np.maximum(mask, soft)

        xs = np.clip(oval[:, 0] / W, 0, 1)
        ys = np.clip(oval[:, 1] / H, 0, 1)
        inside = core_skin > 127
        if inside.any():
            f_l = float(np.median(lab[..., 0][inside]))
            f_a = float(np.mean(lab[..., 1][inside]))
            f_b = float(np.mean(lab[..., 2][inside]))
            faces.append(dict(
                box=[round(float(xs.min()), 3), round(float(ys.min()), 3),
                     round(float(xs.max()), 3), round(float(ys.max()), 3)],
                luma=round(f_l, 1), a=round(f_a, 1), b=round(f_b, 1),
                backlit=bool(bg_luma - f_l > 16.0 and f_l < 52.0),
            ))
            x, y, width, height = cv2.boundingRect(ext_oval)
            left, top = max(0, x - outer_k), max(0, y - outer_k)
            right, bottom = min(W, x + width + outer_k), min(H, y + height + outer_k)
            instances.append((left, top, soft[top:bottom, left:right].copy()))
    return (mask if mask.any() else None), faces, instances


def refine_edge_mask(mask, lab, eps=4e-4):
    """对语义遮罩做原图亮度引导边缘精修，贴齐建筑/毛发/水面/物体真实轮廓。"""
    if mask is None or mask.max() < 0.05:
        return mask
    from grade import _guided
    H, W = mask.shape[:2]
    r = max(W // 90, 4)
    guide = (lab[..., 0].astype(np.float32) / 100.0)
    refined = np.clip(_guided(guide, mask.astype(np.float32), r, eps=eps), 0.0, 1.0)
    return refined.astype(np.float64)


def refine_sky_mask(sky, lab):
    """对 128×128 升采样的天空遮罩做边缘引导精修，贴齐山脊/树冠/建筑轮廓。"""
    return refine_edge_mask(sky, lab, eps=3e-4)


def portrait_detector_unavailable_reason():
    """区分「环境缺少依赖/模型」与「照片里真的没有检测到人脸」，避免误报。"""
    model = ASSETS / 'face' / 'face_landmarker.task'
    if not model.exists():
        return "缺少本机人脸网格模型（face_landmarker.task），请先在「设置 → 本地模型」补齐。"
    try:
        import mediapipe  # noqa: F401
    except ImportError:
        return "本机人像精修组件（mediapipe）尚未安装，请运行安装脚本补齐运行环境。"
    if _get_face_detector() is None:
        return "本机人脸网格检测器初始化失败，请重启应用后再试。"
    return None


def portrait_landmarks(image):
    """Mesh positions on this exact rendered image; unknown models return no mask."""
    with _face_lock:
        detector = _get_face_detector()
        if detector is None:
            return []
        try:
            import mediapipe as mp
            view = image.convert('RGB')
            view.thumbnail((1200,1200))
            out = detector.detect(mp.Image(image_format=mp.ImageFormat.SRGB, data=np.asarray(view, np.uint8)))
            return [np.array([(p.x*image.width,p.y*image.height) for p in mesh])
                    for mesh in (out.face_landmarks or []) if len(mesh) >= 468]
        except (ImportError, OSError, RuntimeError, ValueError):
            return []
