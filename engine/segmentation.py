"""共享场景分区概率缓存；缩略图、调色、肤色保护复用一次识别。"""
from collections import OrderedDict
from hashlib import sha256
from pathlib import Path
from threading import RLock
import json
import os
from zipfile import BadZipFile
from uuid import uuid4
import numpy as np
from PIL import Image
from paths import ASSETS

def model_directory(assets):
    legacy = assets / 'segformer'
    mobile = assets / 'pp-mobileseg'
    return mobile if not legacy.exists() and mobile.is_dir() else legacy


MODEL_DIR = model_directory(ASSETS)
_session = None
_cache = OrderedDict()
_lock = RLock()
inference_count = 0
cache_dir = None


def model_files():
    return MODEL_DIR / 'model.onnx', MODEL_DIR / 'config.json'


def probabilities(image):
    global _session, inference_count
    weights, config = model_files()
    mobile = MODEL_DIR.name == 'pp-mobileseg'
    transform = 'pp-mobileseg-512-stride4-v1' if mobile else 'imagenet-512-bicubic-v1'
    signature = str((weights.stat().st_mtime_ns,config.stat().st_mtime_ns,transform))
    digest = sha256(image.tobytes() + signature.encode()).hexdigest()
    key = (image.size, digest)
    with _lock:
        if key in _cache:
            _cache.move_to_end(key)
            return _cache[key]
        labels = {int(k): v for k, v in json.loads(config.read_text())['id2label'].items()}
        disk = Path(cache_dir) / (digest + '.npz') if cache_dir else None
        if disk and disk.exists():
            try:
                with np.load(disk) as stored:
                    probabilities = stored['p']
                    if probabilities.ndim != 3 or probabilities.shape[0] != len(labels) or not np.isfinite(probabilities).all():
                        raise ValueError('invalid segmentation cache')
                    result = (probabilities, labels)
                _cache[key] = result
                while len(_cache) > 8: _cache.popitem(last=False)
                return result
            except (OSError, ValueError, KeyError, EOFError, BadZipFile):
                pass
        import onnxruntime as ort
        if _session is None:
            opts = ort.SessionOptions()
            opts.intra_op_num_threads = 4
            _session = ort.InferenceSession(str(weights), opts, providers=['CPUExecutionProvider'])
        x = np.asarray(image.resize((512, 512), Image.Resampling.BICUBIC), np.float32) / 255
        x = ((x - [0.485, 0.456, 0.406]) / [0.229, 0.224, 0.225]).transpose(2, 0, 1)[None].astype(np.float32)
        logits = _session.run(None, {_session.get_inputs()[0].name: x})[0][0]
        if mobile:
            if logits.shape != (len(labels),512,512):
                raise ValueError('PP-MobileSeg 分区模型输出尺寸与配置不匹配')
            # 在 128 × 128 网格上保留各类概率，沿用现有蒙版与缓存尺寸。
            logits = logits[:,2::4,2::4].copy()
        exp = np.exp(logits - logits.max(0))
        result = (exp / exp.sum(0), labels)
        inference_count += 1
        _cache[key] = result
        if disk:
            disk.parent.mkdir(parents=True, exist_ok=True)
            temporary=disk.with_name(digest+'-'+uuid4().hex+'.npz')
            np.savez_compressed(temporary, p=result[0])
            os.replace(temporary,disk)
        while len(_cache) > 8:
            _cache.popitem(last=False)
        return result


def mask(image, names, result=None):
    p, labels = result if result is not None else probabilities(image)
    ids = [i for i, name in labels.items() if any(n in name.split(', ') for n in names)]
    small = p[ids].sum(0) if ids else np.zeros(p.shape[1:], np.float32)
    return np.clip(np.asarray(Image.fromarray(small).resize(image.size, Image.Resampling.BICUBIC)), 0, 1)


# 室内／人造物：墙面、地面板、家具、窗框。这些类别占满画面时，说明模型看到的不是户外，
# 这时候它给出的「山／土」多半是亮边、反光被看错了（比如一张太空照，黑底认成墙、地球亮边认成山）。
INDOOR = ('wall', 'floor', 'ceiling', 'curtain', 'windowpane', 'door', 'stairway', 'column',
          'bannister', 'table', 'chair', 'cabinet', 'screen', 'computer', 'bed', 'sofa',
          'bookcase', 'counter', 'mirror', 'lamp', 'light', 'armchair', 'wardrobe',
          'chest of drawers', 'coffee table', 'cradle', 'seat', 'shelf')


def dominant_share(image, names, result=None):
    """按「每个像素最可能的类别」算这些类别占多大比例。比平均概率稳：小面积误判不会顶上来。"""
    p, labels = result if result is not None else probabilities(image)
    ids = [i for i, name in labels.items() if any(n in name.split(', ') for n in names)]
    if not ids: return 0.0
    return float(np.isin(p.argmax(0), ids).mean())
