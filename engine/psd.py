"""写分层 PSD：Photoshop 打开后直接能继续编辑。按 Adobe 公开的文件格式规范写，不依赖第三方库。

图层用 ZIP 压缩；合并图用不压缩的原始数据，不支持图层的看图软件也能显示。
"""
import struct
import zlib
import numpy as np
from image_io import SRGB

MAX_SIDE = 30000


def _pascal(name):
    """图层名：MacRoman 兼容的 Pascal 串补齐到 4 字节，真实名字放 Unicode 附加块。"""
    raw = name.encode('ascii', 'replace')[:255]
    data = bytes([len(raw)]) + raw
    return data + b'\0' * (-len(data) % 4)


def _unicode_name(name):
    text = struct.pack('>I', len(name)) + name.encode('utf-16-be')
    text += b'\0' * (-len(text) % 4)
    return b'8BIM' + b'luni' + struct.pack('>I', len(text)) + text


def _resources():
    """ICC 用 sRGB，颜色和导出的 JPEG 一致；1005 写 72 像素／英寸。"""
    def block(code, data):
        return b'8BIM' + struct.pack('>H', code) + b'\0\0' + struct.pack('>I', len(data)) + data + b'\0' * (len(data) % 2)
    return block(1005, struct.pack('>IHHIHH', 72 << 16, 1, 1, 72 << 16, 1, 1)) + block(1039, SRGB)


def write(path, layers):
    """layers 是 [(图层名, RGB uint8 数组)]，下层在前，尺寸相同；合并图取最上面一层。新文件，不覆盖已有。"""
    arrays = [np.asarray(pixels, np.uint8) for _, pixels in layers]
    height, width = arrays[0].shape[:2]
    if max(height, width) > MAX_SIDE:
        raise ValueError('照片太大，PSD 边长不能超过 30000 像素')
    if any(a.shape != (height, width, 3) for a in arrays):
        raise ValueError('PSD 图层尺寸不一致')
    channel_images = []
    records = b''
    for (name, _), pixels in zip(layers, arrays):
        channels = []
        for index in range(3):
            # 压缩方式 2＝ZIP，每个通道前有 2 字节压缩标记。
            channels.append(struct.pack('>H', 2) + zlib.compress(pixels[..., index].tobytes(), 4))
        extra = struct.pack('>I', 0) + struct.pack('>I', 0) + _pascal(name) + _unicode_name(name)
        record = struct.pack('>iiii', 0, 0, height, width) + struct.pack('>H', 3)
        for channel_id, data in enumerate(channels):
            record += struct.pack('>hI', channel_id, len(data))
        # 正常混合、不透明度 255、可见。
        record += b'8BIM' + b'norm' + bytes([255, 0, 0, 0]) + struct.pack('>I', len(extra)) + extra
        records += record
        channel_images.extend(channels)
    layer_info = struct.pack('>h', len(layers)) + records + b''.join(channel_images)
    layer_info += b'\0' * (len(layer_info) % 2)
    section = struct.pack('>I', len(layer_info)) + layer_info + struct.pack('>I', 0)
    top = arrays[-1]
    with open(path, 'xb') as handle:
        handle.write(b'8BPS' + struct.pack('>H', 1) + b'\0' * 6 + struct.pack('>HIIHH', 3, height, width, 8, 3))
        handle.write(struct.pack('>I', 0))
        resources = _resources()
        handle.write(struct.pack('>I', len(resources)) + resources)
        handle.write(struct.pack('>I', len(section)) + section)
        handle.write(struct.pack('>H', 0))
        for index in range(3):
            handle.write(top[..., index].tobytes())
    return str(path)
