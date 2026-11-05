"""筛片分析：只给每张照片量指标，入选还是拒绝由界面按用户的标准判定，用户确认后才生效。

指标都在长边 1600 的缩小图上算，一张约 0.1 秒。闭眼用 MediaPipe 的眨眼分数；模型或依赖缺失时
eyes_checked=False，界面如实说明没查闭眼，其余指标照常。
"""
from datetime import datetime
from pathlib import Path
from threading import Lock
import cv2
import numpy as np
from PIL import Image, ImageOps
from paths import ASSETS

EDGE = 1600
TILE = 8
HASH_SIZE = 16
# 16×16 明暗哈希的差异位数（共 256 位）：时间紧挨时放宽，没有时间信息时要更像才算连拍。
SIMILAR_BITS, SIMILAR_BITS_NEAR = 26, 64
BURST_SECONDS = 8
MODEL = ASSETS / 'face' / 'face_landmarker.task'

_lock = Lock()
_detector = None


def _landmarker():
    """创建失败返回 None。MediaPipe 出错后实例不能再用，由调用方清掉重建。"""
    global _detector
    if _detector is None and MODEL.exists():
        try:
            from mediapipe.tasks import python as tasks
            from mediapipe.tasks.python import vision
            options = vision.FaceLandmarkerOptions(base_options=tasks.BaseOptions(model_asset_path=str(MODEL)),
                                                   output_face_blendshapes=True, num_faces=12,
                                                   min_face_detection_confidence=.3)
            _detector = vision.FaceLandmarker.create_from_options(options)
        except (ImportError, RuntimeError, OSError, ValueError):
            return None
    return _detector


def _faces(rgb):
    """返回 (人脸列表, 是否查过)。每张脸：归一化框 box、两眼眨眼分数 blink。"""
    global _detector
    with _lock:
        detector = _landmarker()
        if detector is None:
            return [], False
        import mediapipe as mp
        try:
            result = detector.detect(mp.Image(image_format=mp.ImageFormat.SRGB, data=rgb))
        except (RuntimeError, ValueError):
            _detector = None
            return [], False
    faces = []
    for points, shapes in zip(result.face_landmarks, result.face_blendshapes):
        xs, ys = [p.x for p in points], [p.y for p in points]
        scores = {shape.category_name: shape.score for shape in shapes}
        faces.append(dict(box=[max(min(xs), 0.), max(min(ys), 0.), min(max(xs), 1.), min(max(ys), 1.)],
                          blink=(scores.get('eyeBlinkLeft', 0.) + scores.get('eyeBlinkRight', 0.)) / 2))
    return faces, True


def _focus(gray):
    """最清楚那几块的拉普拉斯方差：背景虚化不会拖低，主体糊了才低。"""
    h, w = gray.shape
    laplacian = cv2.Laplacian(gray, cv2.CV_32F)
    tiles = [float(laplacian[h * i // TILE:h * (i + 1) // TILE, w * j // TILE:w * (j + 1) // TILE].var())
             for i in range(TILE) for j in range(TILE)]
    return float(np.percentile(tiles, 90))


def _face_focus(gray, face):
    h, w = gray.shape
    left, top, right, bottom = face['box']
    crop = gray[int(top * h):max(int(bottom * h), int(top * h) + 1), int(left * w):max(int(right * w), int(left * w) + 1)]
    if min(crop.shape) < 16:
        return None
    return float(cv2.Laplacian(crop, cv2.CV_32F).var())


def capture_time(path):
    from service import source_exif
    try:
        data = source_exif(path)
        if not data:
            return None
        exif = Image.Exif()
        exif.load(data)
        text = exif.get_ifd(0x8769).get(0x9003) or exif.get(0x0132)
        return datetime.strptime(str(text).strip(), '%Y:%m:%d %H:%M:%S').timestamp() if text else None
    except (OSError, ValueError, SyntaxError):
        return None


def analyze(image, source=None, crops=None):
    """量一张照片。crops 是目录时把人脸小图存进去，确认时能直接看清谁闭眼。"""
    image = ImageOps.exif_transpose(image).convert('RGB')
    image.thumbnail((EDGE, EDGE))
    rgb = np.asarray(image)
    gray = cv2.cvtColor(rgb, cv2.COLOR_RGB2GRAY)
    faces, eyes_checked = _faces(rgb)
    for index, face in enumerate(faces):
        face['focus'] = _face_focus(gray, face)
        if crops is not None:
            left, top, right, bottom = face['box']
            margin = (right - left) * .25
            box = (max(0, int((left - margin) * image.width)), max(0, int((top - margin) * image.height)),
                   min(image.width, int((right + margin) * image.width)), min(image.height, int((bottom + margin) * image.height)))
            path = Path(crops) / f'{Path(source).stem if source else "face"}-{id(image)}-{index}.jpg'
            image.crop(box).save(path, quality=85)
            face['crop'] = str(path)
    bits = np.asarray(image.resize((HASH_SIZE, HASH_SIZE), Image.Resampling.BOX).convert('L'), np.float32)
    return dict(focus=_focus(gray), faces=faces, eyes_checked=eyes_checked,
                highlight=float((gray >= 250).mean()), shadow=float((gray <= 5).mean()), median=float(np.median(gray)),
                time=capture_time(source) if source else None, bits=(bits > bits.mean()).astype(int).ravel().tolist())


def groups(items):
    """按拍摄顺序把连拍归组：只和前一张比，避免同地点隔很久的照片被串到一起。返回每张的组号，单张是 None。"""
    assigned, current, size = [None] * len(items), 0, 1
    for index in range(1, len(items)):
        before, now = items[index - 1], items[index]
        difference = int(np.count_nonzero(np.asarray(before['bits']) != np.asarray(now['bits'])))
        near = before.get('time') is not None and now.get('time') is not None and abs(now['time'] - before['time']) <= BURST_SECONDS
        if difference <= (SIMILAR_BITS_NEAR if near else SIMILAR_BITS):
            assigned[index - 1] = assigned[index] = current
            size += 1
        else:
            if size > 1:
                current += 1
            size = 1
    return assigned
