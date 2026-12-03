"""写分层 PSD：Photoshop 打开后直接能继续编辑。按 Adobe 公开的文件格式规范写，不依赖第三方库。

图层用 ZIP 压缩；合并图用不压缩的原始数据，不支持图层的看图软件也能显示。
"""
import os
import struct
import zlib
import numpy as np
from image_io import SRGB

MAX_SIDE = 30000
MAX_BYTES = 2_000_000_000


def _pascal(name):
    """图层名：MacRoman 兼容的 Pascal 串补齐到 4 字节，真实名字放 Unicode 附加块。"""
    raw = name.encode('ascii', 'replace')[:255]
    data = bytes([len(raw)]) + raw
    return data + b'\0' * (-len(data) % 4)


def _unicode_name(name):
    encoded = name.encode('utf-16-be')
    text = struct.pack('>I', len(encoded) // 2) + encoded
    text += b'\0' * (-len(text) % 4)
    return b'8BIM' + b'luni' + struct.pack('>I', len(text)) + text


def _resources():
    """ICC 用 sRGB，颜色和导出的 JPEG 一致；1005 写 72 像素／英寸。"""
    def block(code, data):
        return b'8BIM' + struct.pack('>H', code) + b'\0\0' + struct.pack('>I', len(data)) + data + b'\0' * (len(data) % 2)
    return block(1005, struct.pack('>IHHIHH', 72 << 16, 1, 1, 72 << 16, 1, 1)) + block(1039, SRGB)


def write(path, layers):
    """传入同尺寸、同位深的 RGB 图层，下层在前。合并图取最上面一层。"""
    arrays = [np.asarray(pixels) for _, pixels in layers]
    top = arrays[-1]
    height, width = top.shape[:2]
    if top.dtype not in (np.uint8, np.uint16):
        raise ValueError('PSD 图层应为 8 或 16 位无符号像素')
    depth = top.itemsize * 8
    channel_dtype = np.dtype('>u2' if depth == 16 else 'u1')
    if max(height, width) > MAX_SIDE:
        raise ValueError('照片太大，PSD 边长不能超过 30000 像素')
    if any(a.shape != (height, width, 3) or a.dtype != top.dtype for a in arrays):
        raise ValueError('PSD 图层尺寸或位深不一致')
    resources = _resources()
    if top.nbytes + len(resources) >= MAX_BYTES:
        raise ValueError('PSD 超过 2 GB，请减小导出尺寸')
    channel_images = []
    records = b''
    for (name, _), pixels in zip(layers, arrays):
        channels = []
        for index in range(3):
            # 压缩方式 2＝ZIP，每个通道前有 2 字节压缩标记。
            raw = pixels[..., index].astype(channel_dtype, copy=False).tobytes()
            channels.append(struct.pack('>H', 2) + zlib.compress(raw, 4))
        extra = struct.pack('>I', 0) + struct.pack('>I', 0) + _pascal(name) + _unicode_name(name)
        record = struct.pack('>iiii', 0, 0, height, width) + struct.pack('>H', 3)
        for channel_id, data in enumerate(channels):
            record += struct.pack('>hI', channel_id, len(data))
        # 正常混合、不透明度 255、可见。
        record += b'8BIM' + b'norm' + bytes([255, 0, 0, 0]) + struct.pack('>I', len(extra)) + extra
        records += record
        channel_images.extend(channels)
    layer_size = 2 + len(records) + sum(map(len, channel_images))
    padding = b'\0' * (-layer_size % (4 if depth == 16 else 2))
    layer_size += len(padding)
    # Photoshop 把 16 位图层放在 Lr16 附加块，常规图层信息与全局蒙版留空。
    if depth == 16:
        prefix = struct.pack('>II4s4sI', 0, 0, b'8BIM', b'Lr16', layer_size)
        suffix = b''
    else:
        prefix = struct.pack('>I', layer_size)
        suffix = struct.pack('>I', 0)
    section_size = len(prefix) + layer_size + len(suffix)
    if 40 + len(resources) + section_size + top.nbytes >= MAX_BYTES:
        raise ValueError('PSD 超过 2 GB，请减小导出尺寸')
    handle = open(path, 'xb')
    created = os.fstat(handle.fileno())
    try:
        with handle:
            handle.write(b'8BPS' + struct.pack('>H', 1) + b'\0' * 6 + struct.pack('>HIIHH', 3, height, width, depth, 3))
            handle.write(struct.pack('>I', 0))
            handle.write(struct.pack('>I', len(resources)) + resources)
            handle.write(struct.pack('>I', section_size) + prefix + struct.pack('>h', len(layers)) + records)
            for channel in channel_images:
                handle.write(channel)
            handle.write(padding + suffix)
            handle.write(struct.pack('>H', 0))
            for index in range(3):
                handle.write(top[..., index].astype(channel_dtype, copy=False).tobytes())
    except BaseException:
        try:
            if os.path.samestat(os.lstat(path), created):
                os.unlink(path)
        except OSError:
            pass
        raise
    return str(path)
