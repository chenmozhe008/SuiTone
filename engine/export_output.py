"""导出输出：文件命名、长边缩放、输出锐化、水印。颜色在这之前已经定稿，这里只管出片。"""
import errno
from io import BytesIO
from math import ceil, floor, isfinite
import os
import re
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory
import cv2
import numpy as np
from PIL import Image, ImageDraw, ImageFont, ImageOps
from image_io import SRGB, transform_rgb_planes

MAX_LONG_EDGE = 20000
SHARPEN = dict(none=0., screen=.35, print=.7)
POSITIONS = ('top_left', 'top_right', 'bottom_left', 'bottom_right', 'center')
CONFLICTS = ('rename', 'skip')
MIN_FILE_KB, LOWEST_QUALITY, SMALLEST_EDGE = 50, 40, 640
FONTS = ('/System/Library/Fonts/PingFang.ttc', '/System/Library/Fonts/STHeiti Medium.ttc')


def _safe_name(text):
    """文件名里不能带路径。"""
    return re.sub(r'[\\/:*?"<>|\x00-\x1f]', '_', str(text)).strip(' .')


def parse(options):
    """校验导出选项，缺的给默认值；提前报错，免得导到一半才失败。"""
    quality = options.get('quality', 94)
    if not isinstance(quality, int) or isinstance(quality, bool) or not 1 <= quality <= 100:
        raise ValueError('导出品质应为 1 到 100')
    psd_depth = options.get('psd_depth', 8)
    if type(psd_depth) is not int or psd_depth not in (8, 16):
        raise ValueError('PSD 位深应为 8 或 16 位')
    long_edge = options.get('long_edge', 0)
    if not isinstance(long_edge, int) or isinstance(long_edge, bool) or not 0 <= long_edge <= MAX_LONG_EDGE:
        raise ValueError('长边像素无效')
    sharpen = options.get('sharpen', 'none')
    if sharpen not in SHARPEN:
        raise ValueError('输出锐化设置无效')
    conflict = options.get('on_conflict', 'rename')
    if conflict not in CONFLICTS:
        raise ValueError('现有文件的处理方式无效')
    rename = options.get('rename') or None
    if rename is not None:
        start = rename.get('start', 1)
        if not isinstance(start, int) or isinstance(start, bool) or start < 0:
            raise ValueError('起始编号无效')
        if not _safe_name(rename.get('text', '')):
            raise ValueError('请填写文件名')
        rename = dict(text=_safe_name(rename['text']), start=start)
    max_kb = options.get('max_file_kb')
    if max_kb is not None and (not isinstance(max_kb, int) or isinstance(max_kb, bool) or not MIN_FILE_KB <= max_kb <= 200000):
        raise ValueError(f'文件大小上限应不小于 {MIN_FILE_KB} KB')
    subfolder = options.get('subfolder')
    if subfolder is not None:
        subfolder = _safe_name(subfolder)
    watermark = options.get('watermark') or None
    if watermark is not None:
        text, logo = str(watermark.get('text') or '').strip(), watermark.get('logo') or None
        if not text and not logo:
            watermark = None
        else:
            position = watermark.get('position', 'bottom_right')
            opacity, size = watermark.get('opacity', .6), watermark.get('size', .04)
            if position not in POSITIONS:
                raise ValueError('水印位置无效')
            if not 0 < opacity <= 1 or not .01 <= size <= .5:
                raise ValueError('水印设置无效')
            if logo and not Path(logo).expanduser().is_file():
                raise ValueError('找不到水印图片')
            watermark = dict(text=text, logo=logo, position=position, opacity=float(opacity), size=float(size))
    return dict(quality=quality, psd_depth=psd_depth, long_edge=long_edge, sharpen=sharpen, on_conflict=conflict, rename=rename,
                subfolder=subfolder, max_kb=max_kb, watermark=watermark, metadata=options.get('metadata', True) is not False)


def stem(settings, source_stem, index):
    rename = settings['rename']
    return f"{rename['text']}-{rename['start'] + index:04d}" if rename else source_stem


def publish_files(files):
    """把同一目标卷上的完整文件放到交付位置，失败时回收本次写入的部分。"""
    created = []
    try:
        for staged, target in files:
            try:
                identity = staged.stat()
                os.link(staged, target)
                created.append((target, identity))
            except OSError as error:
                if error.errno not in (errno.ENOTSUP, errno.EOPNOTSUPP, errno.EPERM, errno.ENOSYS, errno.EXDEV, errno.EMLINK):
                    raise
                # exFAT 等卷不能硬链接，仍用独占方式创建。
                with staged.open('rb') as source, target.open('xb') as output:
                    created.append((target, os.fstat(output.fileno())))
                    shutil.copyfileobj(source, output)
                shutil.copystat(staged, target)
    except BaseException:
        for target, identity in reversed(created):
            try:
                if os.path.samestat(target.lstat(), identity):
                    target.unlink()
            except OSError:
                pass
        raise


def write_raw_pair(source, raw_path, xmp_path, text):
    """先在目标卷上准备好原片和调整，再以不覆盖旧文件的方式交付。"""
    with TemporaryDirectory(prefix='.suitone-xmp-', dir=raw_path.parent) as directory:
        staged_raw=Path(directory)/raw_path.name
        staged_xmp=Path(directory)/xmp_path.name
        shutil.copy2(source,staged_raw)
        staged_xmp.write_text(text,encoding='utf-8')
        # 监听文件夹的工具看到原片时，旁车已经完整。
        publish_files(((staged_xmp, xmp_path), (staged_raw, raw_path)))


def output_paths(path, with_lut):
    return (path.with_suffix('.cube'), path) if with_lut else (path,)


def publish_render(staged_files, path, on_conflict):
    """成片最后出现。LUT 与照片共用同一组名称。"""
    candidate = path
    number = 1
    while True:
        targets = output_paths(candidate, len(staged_files) == 2)
        if not any(os.path.lexists(target) for target in targets):
            try:
                publish_files(zip(staged_files, targets))
                return str(candidate)
            except FileExistsError:
                pass
        if on_conflict == 'skip':
            return None
        number += 1
        candidate = path.with_stem(f'{path.stem}-{number}')


def resize(image, long_edge):
    """只缩小不放大。"""
    if not long_edge or max(image.size) <= long_edge:
        return image
    scale = long_edge / max(image.size)
    return image.resize((max(1, round(image.width * scale)), max(1, round(image.height * scale))), Image.Resampling.LANCZOS)


def shrink_source(image, pixels, params, long_edge):
    """目标尺寸远小于原图时先缩再调色，小图导出快很多。缩到裁切后仍不小于目标，有旋转拉直时不缩。"""
    if not long_edge or params.get('angle') or int(params.get('rotation') or 0) % 360:
        return image, pixels
    crop = params.get('crop') or (0, 0, 1, 1)
    kept = max(image.width * crop[2], image.height * crop[3])  # crop 是 [左, 上, 宽, 高]
    scale = long_edge / max(kept, 1)
    if scale >= .9:
        return image, pixels
    size = (max(1, round(image.width * scale)), max(1, round(image.height * scale)))
    if pixels is not None:
        pixels = cv2.resize(pixels, size, interpolation=cv2.INTER_AREA)
    return image.resize(size, Image.Resampling.LANCZOS), pixels


def _jpeg(image, quality, exif):
    # 4:4:4 只在高品质时划算；压文件大小时色度抽样省得最多，肉眼也看不出。
    options = dict(format='JPEG', quality=quality, subsampling=0 if quality >= 85 else 2, icc_profile=SRGB)
    if exif:
        options['exif'] = exif
    buffer = BytesIO()
    try:
        image.save(buffer, optimize=True, **options)
    except OSError:
        # 部分高噪点图会让 libjpeg 的优化编码失败。用同品质的普通编码继续试体积。
        buffer = BytesIO()
        image.save(buffer, optimize=False, **options)
    return buffer.getvalue()


def limited_jpeg(image, limit_kb, quality, exif=None):
    """压到上限以内：先降品质，品质到底还超就缩小尺寸。返回 (字节, 实际品质, 实际尺寸)。"""
    limit = limit_kb * 1024
    while True:
        data = _jpeg(image, quality, exif)
        if len(data) <= limit:
            return data, quality, image.size
        low, high, best = LOWEST_QUALITY, quality - 1, None
        while low <= high:
            middle = (low + high) // 2
            data = _jpeg(image, middle, exif)
            if len(data) <= limit:
                best, low = (data, middle), middle + 1
            else:
                high = middle - 1
        if best:
            return best[0], best[1], image.size
        if max(image.size) <= SMALLEST_EDGE:
            raise ValueError(f'压到最小也超过 {limit_kb} KB，请放宽上限')
        image = image.resize((max(1, round(image.width * .8)), max(1, round(image.height * .8))), Image.Resampling.LANCZOS)


def fit_layer(image, size):
    """把修图过程中的一步对齐到成片尺寸。比例不同（AI 生成图换了比例）时居中裁，不拉变形。"""
    return image if image.size == size else ImageOps.fit(image, size, Image.Resampling.LANCZOS)


def sharpen(image, mode):
    amount = SHARPEN[mode]
    if not amount:
        return image
    pixels = np.asarray(image, np.float32)
    return Image.fromarray(np.uint8(np.clip(_sharpen_pixels(pixels, amount) + .5, 0, 255)))


def _sharpen_pixels(pixels, amount):
    # 半径跟输出尺寸走，小图和大图的锐化观感才一致。
    blurred = cv2.GaussianBlur(pixels, (0, 0), max(.6, max(pixels.shape[:2]) / 2500))
    return pixels + (pixels - blurred) * amount


def _font(size):
    for path in FONTS:
        if Path(path).exists():
            return ImageFont.truetype(path, size)
    return ImageFont.load_default(size)


def _mark(settings, width, height):
    side = min(width, height)
    if settings['logo']:
        with Image.open(Path(settings['logo']).expanduser()) as logo:
            mark = logo.convert('RGBA')
        target = max(1, round(side * settings['size'] * 2.5))
        return mark.resize((max(1, round(mark.width * target / mark.height)), target), Image.Resampling.LANCZOS)
    font = _font(max(8, round(side * settings['size'])))
    left, top, right, bottom = font.getbbox(settings['text'])
    margin = max(2, round(side * .004))
    mark = Image.new('RGBA', (right - left + margin * 2, bottom - top + margin * 2), (0, 0, 0, 0))
    draw = ImageDraw.Draw(mark)
    # 浅色字压一层细描边，亮背景上也看得清。
    draw.text((margin - left, margin - top), settings['text'], font=font, fill=(255, 255, 255, 255),
              stroke_width=max(1, round(margin / 2)), stroke_fill=(0, 0, 0, 110))
    return mark


def _placed_mark(settings, width, height):
    mark = _mark(settings, width, height)
    # 水印不能比画面大。
    fit = min(1, width * .9 / mark.width, height * .9 / mark.height)
    if fit < 1:
        mark = mark.resize((max(1, round(mark.width * fit)), max(1, round(mark.height * fit))), Image.Resampling.LANCZOS)
    alpha = mark.getchannel('A').point(lambda value: round(value * settings['opacity']))
    gap = round(min(width, height) * .025)
    x = {'top_left': gap, 'bottom_left': gap, 'center': (width - mark.width) // 2}.get(settings['position'], width - mark.width - gap)
    y = {'top_left': gap, 'top_right': gap, 'center': (height - mark.height) // 2}.get(settings['position'], height - mark.height - gap)
    return mark, alpha, x, y


def watermark(image, settings):
    if not settings:
        return image
    mark, alpha, x, y = _placed_mark(settings, *image.size)
    result = image.copy()
    result.paste(mark.convert('RGB'), (x, y), alpha)
    return result


def psd16_layers(rendered, stages, params, settings, info=None):
    """完成 16 位图层的几何、尺寸、出片锐化和局部叠加。"""
    from geometry import apply, is_neutral
    height, width = rendered.shape[:2]
    limit = settings['long_edge']
    if not is_neutral(params) or (limit and max(width, height) > limit):
        rendered = _round_u16(transform_rgb_planes(rendered, lambda plane: resize(apply(plane, params), limit)))
    height, width = rendered.shape[:2]
    amount = SHARPEN[settings['sharpen']]
    if amount:
        rendered = _round_u16(_sharpen_pixels(rendered.astype(np.float32), amount))

    bar = None
    if info:
        from info_bar import bar_image
        bar = np.asarray(bar_image((width, height), *info), dtype=np.uint16) * 257
        rendered = np.concatenate((rendered, bar), axis=0)
    mark_settings = settings['watermark']
    if mark_settings:
        mark, alpha, x, y = _placed_mark(mark_settings, width, rendered.shape[0])
        target = rendered[y:y + mark.height, x:x + mark.width]
        coverage = np.asarray(alpha, dtype=np.float32)[..., None] / 255
        mark_rgb = np.asarray(mark.convert('RGB'), dtype=np.float32) * 257
        target[:] = _round_u16(target * (1 - coverage) + mark_rgb * coverage)

    layers = []
    for name, stage in stages:
        if isinstance(stage, np.ndarray):
            source = stage
            if not is_neutral(params) or source.shape[:2] != (height, width):
                source = transform_rgb_planes(source, lambda plane: fit_layer(apply(plane, params), (width, height)))
            aligned = _round_u16(source * 65535)
        else:
            aligned = np.asarray(fit_layer(apply(stage, params), (width, height)), dtype=np.uint16) * 257
        if bar is not None:
            aligned = np.pad(aligned, ((0, bar.shape[0]), (0, 0), (0, 0)))
        layers.append((name, aligned))
    return layers + [('调色结果', rendered)]


def _round_u16(rgb):
    return np.rint(np.clip(rgb, 0, 65535)).astype(np.uint16)


def smart_crop(size, ratio, faces, flip=''):
    """返回能保留全部已识别人脸的最大裁切框。比例内放不下时返回 None。"""
    width, height = size
    if not isfinite(ratio) or ratio <= 0:
        raise ValueError('裁切比例无效')
    crop_w, crop_h = (height * ratio, height) if width / height > ratio else (width, width / ratio)
    x, y = (width - crop_w) / 2, (height - crop_h) / 2
    if faces:
        left = floor(min(f['box'][0] for f in faces) * width)
        right = ceil(max(f['box'][2] for f in faces) * width)
        top = floor(min(f['box'][1] for f in faces) * height)
        bottom = ceil(max(f['box'][3] for f in faces) * height)
        if flip == 'h':
            left, right = width-right, width-left
        if flip == 'v':
            top, bottom = height-bottom, height-top
        if right-left > crop_w or bottom-top > crop_h:
            return None
        x = (left + right) / 2 - crop_w / 2
        y = (top + bottom) / 2 - crop_h * .38
        x = min(max(x, 0, right-crop_w), left, width-crop_w)
        y = min(max(y, 0, bottom-crop_h), top, height-crop_h)
    return [x / width, y / height, crop_w / width, crop_h / height]
