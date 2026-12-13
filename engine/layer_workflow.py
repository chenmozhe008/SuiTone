"""Editable, full-canvas raster layers for the local workspace."""
import math
import os
import stat
from pathlib import Path
from uuid import uuid4

import numpy as np
from PIL import Image, ImageFilter

from image_io import save_new

MAX_PIXELS = 24_000_000
MAX_AXIS = 8192


def _size(size):
    if min(size) < 1 or max(size) > MAX_AXIS or size[0] * size[1] > MAX_PIXELS:
        raise ValueError('图层尺寸过大，暂不能分层')


def _bounds(alpha):
    # 忽略软蒙版中分散的低强度噪点，只影响可拖框，不改变发丝边缘的实际透明度。
    rect = alpha.point(lambda value: 255 if value > 24 else 0).getbbox() or alpha.getbbox()
    if rect is None:
        raise ValueError('图层没有可见内容')
    w, h = alpha.size
    return [rect[0]/w, rect[1]/h, rect[2]/w, rect[3]/h]


def _save(image, folder, prefix):
    folder.mkdir(parents=True, exist_ok=True)
    path = folder / (prefix + uuid4().hex + '.png')
    return save_new(image, path)


def _held_foreground(person, subject):
    """人像遮罩容易遗漏手里拿的物件。只补入同一主体中与人像连成一片的部分。"""
    if person is None or subject is None or person.shape != subject.shape:
        return person
    import cv2
    h, w = person.shape
    # 连通域分析限长边 1024；裁定后保留原图大小及两个遮罩的软边。
    stride = max(1, math.ceil(max(h, w) / 1024))
    p = person[::stride, ::stride] > .5
    fg = subject[::stride, ::stride] > .5
    n = int(p.sum())
    if n == 0:
        return person
    _, labels = cv2.connectedComponents(fg.astype('uint8'), connectivity=8)
    shares = np.bincount(labels[p])
    shares[0] = 0
    main = int(shares.argmax())
    if main == 0 or shares[main] < n * .85:
        return person
    extra = (labels == main) & ~p
    if not n * .025 < extra.sum() < n * .45 or (p | extra).mean() > .82:
        return person
    # 只放宽被选中连通域的轮廓，绝不把独立物件划到人像中。
    support = cv2.dilate((labels == main).astype('uint8'), np.ones((5,5), 'uint8'))
    support[(labels != main) & (labels != 0)] = 0
    if stride != 1:
        support = cv2.resize(support, (w, h), interpolation=cv2.INTER_NEAREST)
    return np.maximum(person, subject * support)


def split(engine, data):
    from inpaint import MP, remove
    from masks_v2 import vision_masks_and_faces

    if not Path(MP).is_file():
        raise ValueError('缺少本机背景修补模型 LaMa，无法离线分层')
    rendered = engine.render_full_png(data['id'], data.get('params', {}), data.get('quality'))
    with Image.open(rendered['path']) as frame:
        _size(frame.size)
        image = frame.convert('RGB')
    person, subject, faces = vision_masks_and_faces(image)
    # For portraits prefer the accurate person matte; otherwise use Vision's foreground instance matte.
    candidates = (_held_foreground(person, subject), subject) if faces else (subject, person)
    foreground = None
    for matte in candidates:
        if matte is None or matte.shape != image.size[::-1]:
            continue
        alpha = np.clip(matte, 0, 1)
        area = np.count_nonzero(alpha > .5) / alpha.size
        if .002 <= area <= .82:
            foreground = Image.fromarray(np.uint8(np.rint(alpha * 255)))
            break
    if foreground is None:
        raise ValueError('本机没有识别到可单独移动的主体，原照片未改变')

    # Preserve Vision's soft edge on the subject but include its fringes in LaMa's fill area.
    repair = foreground.point(lambda p: 255 if p >= 20 else 0)
    repaired, _ = remove(image, mask=repair, win=768)
    background = repaired.convert('RGBA')
    subject_layer = image.convert('RGBA')
    subject_layer.putalpha(foreground)
    paths = []
    try:
        for layer in (background, subject_layer):
            paths.append(_save(layer, engine.generated_dir, 'layer-'))
    except OSError:
        for path in paths:
            Path(path).unlink(missing_ok=True)
        raise
    return dict(paths=paths, bounds=[_bounds(m.getchannel('A')) for m in (background, subject_layer)])


def _load_generated(folder, path):
    if not isinstance(path, str) or not path or len(path) > 4096 or '\0' in path:
        raise ValueError('图层路径无效')
    root = folder.resolve()
    candidate = Path(path)
    try:
        parts = candidate.relative_to(root).parts
    except ValueError:
        parts = ()
    if (candidate.suffix.lower() != '.png' or '..' in parts or not
            (len(parts) == 1 or len(parts) == 2 and parts[0].startswith('nb3-layers-'))):
        raise ValueError('只能读取此工作区生成的 PNG 图层')
    try:
        flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
        directory = os.open(root, flags)
        try:
            if len(parts) == 2:
                child = os.open(parts[0], flags, dir_fd=directory)
                os.close(directory)
                directory = child
            fd = os.open(parts[-1], os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
            with os.fdopen(fd, 'rb') as stream:
                if not stat.S_ISREG(os.fstat(stream.fileno()).st_mode):
                    raise ValueError('图层文件无效')
                with Image.open(stream) as layer:
                    if layer.format != 'PNG' or getattr(layer, 'n_frames', 1) != 1:
                        raise ValueError('图层必须为静态 PNG')
                    _size(layer.size)
                    return layer.convert('RGBA')
        finally:
            os.close(directory)
    except (OSError, Image.DecompressionBombError):
        raise ValueError('无法读取已生成的 PNG 图层') from None


def _number(v, lower, upper):
    if type(v) not in (float, int) or not lower <= v <= upper or not math.isfinite(v):
        raise ValueError('图层位置或缩放超出范围')
    return v


def _tune(layer, raw):
    limits = {'exposure': (-2,2), 'contrast': (-1,1), 'temperature': (-1,1), 'saturation': (0,2)}
    if not isinstance(raw, dict) or set(raw) - limits.keys():
        raise ValueError('图层调色参数无效')
    for k, v in raw.items():
        _number(v, *limits[k])
    if all(v == (1 if k == 'saturation' else 0) for k, v in raw.items()):
        return layer
    from analysis import Analysis
    from grade import grade
    from service import parameters
    from smart import neutral

    defaults = neutral()
    p = parameters({**defaults, **raw})
    if p == defaults:
        return layer
    rgb = layer.convert('RGB')
    tuned = grade(rgb, analysis=Analysis(rgb), **p).convert('RGBA')
    tuned.putalpha(layer.getchannel('A'))
    return tuned


def _transformed(layer, bounds, x, y, zoom):
    if not x and not y and zoom == 1:
        return layer
    w, h = layer.size
    cx, cy = (bounds[0]+bounds[2])*w/2, (bounds[1]+bounds[3])*h/2
    inv = 1/zoom
    a, b = cx-(cx+x*w)*inv, cy-(cy+y*h)*inv
    return layer.transform(layer.size, Image.Transform.AFFINE, (inv, 0, a, 0, inv, b),
                           Image.Resampling.BICUBIC)


def _shadow(layer):
    """A local preview of contact shadows, not an AI relight."""
    w, h = layer.size
    shadow = Image.new('RGBA', layer.size)
    alpha = layer.getchannel('A')
    box = alpha.point(lambda value: 255 if value > 24 else 0).getbbox() or alpha.getbbox()
    if box is None:
        return shadow
    left, top, right, bottom = box
    width, height = right-left, bottom-top
    footprint = alpha.crop(box).resize((width, max(1, height//6)), Image.Resampling.BICUBIC)
    mat = Image.new('L', layer.size)
    mat.paste(footprint, (left + max(1,w//80), bottom - height//12))
    # 人像常从画面下沿出框，只有落地影时用户几乎看不出变化。加轻微轮廓投影，不改主体色相。
    from PIL import ImageChops
    ambient = Image.new('L', layer.size)
    ambient.paste(alpha, (max(1, round(w*.006)), max(1, round(h*.012))))
    ambient = ambient.filter(ImageFilter.GaussianBlur(max(2, min(w, h)*.018))).point(lambda p: p//6)
    contact = mat.filter(ImageFilter.GaussianBlur(max(2,min(w,h)//90))).point(lambda p: p//3)
    shadow.putalpha(ImageChops.lighter(contact, ambient))
    return shadow


def compose(engine, data):
    records = data.get('layers')
    shadow = data.get('shadow', False)
    if not isinstance(records, list) or not 1 <= len(records) <= 6 or type(shadow) is not bool:
        raise ValueError('图层合成需要 1–6 个图层')
    result = None
    bounds = []
    for index, spec in enumerate(records):
        if not isinstance(spec, dict) or set(spec)-{'path','x','y','scale','visible','params'}:
            raise ValueError('图层格式无效')
        show = spec.get('visible', True)
        if type(show) is not bool:
            raise ValueError('图层可见状态无效')
        x = _number(spec.get('x',0), -1, 1)
        y = _number(spec.get('y',0), -1, 1)
        zoom = _number(spec.get('scale',1), .25, 2)
        layer = _load_generated(engine.generated_dir, spec.get('path'))
        if result is None:
            result = Image.new('RGBA', layer.size)
        elif result.size != layer.size:
            raise ValueError('图层画布尺寸不一致')
        area = _bounds(layer.getchannel('A'))
        bounds.append(area)
        if not show:
            continue
        layer = _transformed(_tune(layer, spec.get('params', {})), area, x, y, zoom)
        if shadow and index > 0 and result.getbbox():
            # 阴影只落到已有底图上，不污染透明输出。
            from PIL import ImageChops
            cast = _shadow(layer)
            existing_alpha = result.getchannel('A')
            cast.putalpha(ImageChops.multiply(cast.getchannel('A'), existing_alpha))
            result.alpha_composite(cast)
            result.putalpha(existing_alpha)
        result.alpha_composite(layer)
    return dict(path=_save(result, engine.folder, 'layer-composite-'), bounds=bounds)
