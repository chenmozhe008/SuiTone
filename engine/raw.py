"""RAW 读取：先用 LibRaw（rawpy），它不认识的新机型退回 macOS 自带解码器。

亮度以相机内嵌 JPEG 为准：夜景不会被拉亮，一组照片的明暗关系也保得住。
输出是接近相机直出观感的 sRGB 浮点图，给 grade() 用。
用法：
  from raw import load_raw ; img = load_raw('x.DNG', long=4032)
"""
from io import BytesIO
from pathlib import Path
import subprocess
import tempfile
import numpy as np
from PIL import Image

DEFAULT_GAIN = 2.  # 没有内嵌 JPEG 时用：线性解码比相机直出约暗一档
GAIN_RANGE = (.2, 8.)
CONTRAST, SATURATION = .35, 1.08


def source_orientation(path):
    """返回随心解码时采用的 RAW 方向，编码遵照 TIFF Orientation。"""
    import rawpy

    # LibRaw 的翻转位使用输出坐标到传感器坐标的映射，和 TIFF 的编号不同。
    tiff_codes = (1, 2, 4, 3, 5, 8, 6, 7)
    try:
        with rawpy.imread(str(path)) as raw:
            flip = raw.sizes.flip
    except (rawpy.LibRawError, OSError, ValueError):
        return None
    return tiff_codes[flip] if 0 <= flip < len(tiff_codes) else None


def embedded_jpeg(path):
    """相机写在 RAW 里的 JPEG 字节；没有或读不了时返回 None。"""
    import rawpy
    try:
        with rawpy.imread(str(path)) as raw:
            thumb = raw.extract_thumb()
    except (rawpy.LibRawError, OSError, ValueError):
        return None
    return thumb.data if thumb.format == rawpy.ThumbFormat.JPEG else None


def _tone(linear):
    """线性到显示：亮部柔和压缩救高光，再加一点 S 曲线，不然 RAW 直出发灰。"""
    knee = .7
    over = np.maximum(linear - knee, 0)
    x = np.where(linear > knee, knee + over / (1 + over / .24), linear)
    srgb = np.where(x <= .0031308, 12.92 * x, 1.055 * np.maximum(x, 1e-9) ** (1 / 2.4) - .055)
    srgb = np.clip(srgb, 0, 1)
    return (1 - CONTRAST) * srgb + CONTRAST * srgb * srgb * (3 - 2 * srgb)


def camera_gain(linear, target):
    """找到让中位亮度等于相机 JPEG 的增益。target 是 0–1 的显示亮度。"""
    sample = linear[::8, ::8].mean(-1)
    low, high = GAIN_RANGE
    for _ in range(24):
        middle = (low * high) ** .5
        if float(np.median(_tone(sample * middle))) < target:
            low = middle
        else:
            high = middle
    return (low * high) ** .5


def _target(path):
    data = embedded_jpeg(path)
    if data is None:
        return None
    try:
        with Image.open(BytesIO(data)) as image:
            image.thumbnail((512, 512))
            return float(np.median(np.asarray(image.convert('L'), np.float32))) / 255
    except OSError:
        return None


def _system_decode(path, long):
    """LibRaw 不支持的机型交给 macOS（比如尼康 Z8 的高效率压缩）。这条路拿到的是 8 位。"""
    with tempfile.TemporaryDirectory(prefix='photo-edit-raw-') as folder:
        target = Path(folder) / 'decoded.tiff'
        done = subprocess.run(['/usr/bin/sips', '-s', 'format', 'tiff', str(path), '--out', str(target)], capture_output=True)
        if done.returncode or not target.exists():
            raise ValueError('这台相机的 RAW 暂不支持：' + Path(path).name)
        with Image.open(target) as image:
            rgb = image.convert('RGB')
            if long and max(rgb.size) > long:
                rgb.thumbnail((long, long), Image.Resampling.LANCZOS)
            return np.asarray(rgb, np.float32) / 255


def load_raw_array(path, exposure=0.0, long=4032):
    import cv2
    import rawpy
    try:
        with rawpy.imread(str(path)) as raw:
            sizes = raw.sizes
            # 预览只要小图时用半尺寸解码，快 3–4 倍，颜色算法不变。
            half = bool(long) and max(sizes.width, sizes.height) >= long * 2
            rgb = raw.postprocess(use_camera_wb=True, no_auto_bright=True, output_bps=16, gamma=(1, 1), half_size=half,
                                  highlight_mode=rawpy.HighlightMode.Blend, output_color=rawpy.ColorSpace.sRGB)
    except (rawpy.LibRawError, OSError) as error:
        if not isinstance(error, (rawpy.LibRawFileUnsupportedError, rawpy.LibRawDataError, OSError)):
            raise
        return _system_decode(path, long)
    linear = rgb.astype(np.float32) / 65535
    del rgb
    target = _target(path)
    gain = camera_gain(linear, target) if target else DEFAULT_GAIN
    linear *= gain * 2 ** exposure
    luma = linear.mean(-1, keepdims=True)
    linear = np.maximum(luma + (linear - luma) * SATURATION, 0)
    srgb = _tone(linear).astype(np.float32)
    if long and max(srgb.shape[:2]) > long:
        h, w = srgb.shape[:2]
        scale = long / max(h, w)
        srgb = cv2.resize(srgb, (round(w * scale), round(h * scale)), interpolation=cv2.INTER_AREA)
    return srgb


def load_raw(path, exposure=0.0, long=4032):
    """兼容旧 CLI 的 PIL 包装；App 的颜色计算直接用浮点解码结果。"""
    rgb = load_raw_array(path, exposure, long)
    return Image.fromarray((rgb * 255 + 0.5).astype(np.uint8))
