"""高精度局部遮罩（第 2 层）：
1. macOS 原生 Vision：发丝级人像遮罩（person）+ 前景主体遮罩（subject），零模型下载；
2. MediaPipe 478 点人脸网格：精准脸部皮肤遮罩（自动挖空眼睛、眉毛、嘴唇），并输出每张脸的亮度统计；
3. 天空遮罩边缘引导精修：消除 128×128 锯齿，压低雾景远山误判。
所有增强均带缓存与安全回退，非 macOS 或依赖缺失时自动回退到现有分割，不报错不阻塞。
"""
from collections import OrderedDict
from hashlib import sha256
from pathlib import Path
from threading import RLock
import subprocess
import sys
import tempfile
import cv2
import numpy as np
from PIL import Image

from paths import ASSETS

_SWIFT_SRC = Path(__file__).resolve().parent / 'vision_mask.swift'
_BIN_PATH = ASSETS / 'vision_mask'
_lock = RLock()
_vision_cache = OrderedDict()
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
    if _BIN_PATH.exists() and _BIN_PATH.stat().st_mtime >= _SWIFT_SRC.stat().st_mtime:
        return _BIN_PATH
    with _lock:
        if _BIN_PATH.exists() and _BIN_PATH.stat().st_mtime >= _SWIFT_SRC.stat().st_mtime:
            return _BIN_PATH
        if _compile_attempted or not _SWIFT_SRC.exists():
            return None
        _compile_attempted = True
        try:
            _BIN_PATH.parent.mkdir(parents=True, exist_ok=True)
            tmp_bin = _BIN_PATH.with_suffix('.tmp')
            res = subprocess.run(
                ['swiftc', '-O', str(_SWIFT_SRC), '-o', str(tmp_bin)],
                capture_output=True, timeout=60,
            )
            if res.returncode == 0 and tmp_bin.exists():
                tmp_bin.replace(_BIN_PATH)
                return _BIN_PATH
        except (OSError, subprocess.SubprocessError):
            pass
    return None


def vision_masks(image):
    """返回 (person_mask, subject_mask)，均在 [0,1] float32、与 image 同尺寸；不可用时对应项为 None。"""
    binary = _ensure_vision_binary()
    if binary is None:
        return None, None
    rgb = image.convert('RGB')
    digest = sha256(rgb.tobytes()).hexdigest()
    key = (rgb.size, digest)
    with _lock:
        if key in _vision_cache:
            _vision_cache.move_to_end(key)
            return _vision_cache[key]
    person_m, subject_m = None, None
    try:
        with tempfile.TemporaryDirectory(prefix='vision-mask-') as folder:
            root = Path(folder)
            src_path = root / 'in.jpg'
            p_path = root / 'person.png'
            s_path = root / 'subject.png'
            # Vision 推理在长边 1024 上精度和速度最佳，再双三次缩放回原尺寸。
            work = rgb.copy()
            work.thumbnail((1024, 1024), Image.Resampling.LANCZOS)
            work.save(src_path, format='JPEG', quality=92)
            res = subprocess.run([str(binary), str(src_path), str(p_path), str(s_path)],
                                 capture_output=True, timeout=15)
            if res.returncode == 0:
                if p_path.exists():
                    with Image.open(p_path) as pm:
                        person_m = np.asarray(pm.convert('L').resize(rgb.size, Image.Resampling.BICUBIC), np.float32) / 255.0
                if s_path.exists():
                    with Image.open(s_path) as sm:
                        subject_m = np.asarray(sm.convert('L').resize(rgb.size, Image.Resampling.BICUBIC), np.float32) / 255.0
    except (OSError, subprocess.SubprocessError):
        return None, None
    result = (person_m, subject_m)
    with _lock:
        _vision_cache[key] = result
        while len(_vision_cache) > 12:
            _vision_cache.popitem(last=False)
    return result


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


def face_skin_and_stats(image, lab):
    """用 MediaPipe 478 点提取精准人脸皮肤遮罩（挖空眼/眉/唇），同时统计各张脸亮度。
    返回 (face_skin_mask_or_None, faces_list)。
    """
    global _face_detector
    W, H = image.size
    with _face_lock:
        detector = _get_face_detector()
        if detector is None:
            return None, []
        try:
            import mediapipe as mp
            work = image.convert('RGB')
            arr = np.asarray(work, np.uint8)
            mp_img = mp.Image(image_format=mp.ImageFormat.SRGB, data=arr)
            detected = detector.detect(mp_img)
        except Exception:
            _face_detector = None
            return None, []
    landmarks_list = getattr(detected, 'face_landmarks', None) or []
    if not landmarks_list:
        return None, []

    mask = np.zeros((H, W), np.float32)
    faces = []
    bg_luma = float(np.median(lab[..., 0]))
    for lm in landmarks_list:
        if len(lm) < 468:
            continue
        pts = lambda idxs: np.array([[int(round(lm[i].x * W)), int(round(lm[i].y * H))] for i in idxs], np.int32)
        oval = pts(_FACE_OVAL)
        single = np.zeros((H, W), np.uint8)
        cv2.fillPoly(single, [oval], 255)
        # 挖空眼睛、眉毛和嘴唇，确保磨皮/提亮/去黄不糊五官
        for hole in (_LEFT_EYE, _RIGHT_EYE, _LEFT_BROW, _RIGHT_BROW, _LIPS_OUTER):
            cv2.fillPoly(single, [pts(hole)], 0)
        # 轻微羽化边界
        k = max(3, (min(W, H) // 160) | 1)
        soft = cv2.GaussianBlur(single.astype(np.float32) / 255.0, (k, k), 0)
        mask = np.maximum(mask, soft)

        xs = oval[:, 0] / max(W, 1)
        ys = oval[:, 1] / max(H, 1)
        inside = single > 127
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
    return (mask if mask.any() else None), faces


def refine_sky_mask(sky, lab):
    """对 128×128 升采样的天空遮罩做边缘引导精修，贴齐山脊/树冠/建筑轮廓。"""
    if sky.max() < 0.05:
        return sky
    from grade import _guided
    H, W = sky.shape[:2]
    r = max(W // 80, 4)
    guide = (lab[..., 0].astype(np.float32) / 100.0)
    refined = np.clip(_guided(guide, sky.astype(np.float32), r, eps=3e-4), 0.0, 1.0)
    return refined.astype(np.float64)
