"""导出输出：文件命名、长边缩放、输出锐化、水印。颜色在这之前已经定稿，这里只管出片。"""
import errno
from io import BytesIO
import os
import re
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory
import cv2
import numpy as np
from PIL import Image, ImageDraw, ImageFont, ImageOps
from image_io import SRGB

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
    return dict(quality=quality, long_edge=long_edge, sharpen=sharpen, on_conflict=conflict, rename=rename,
                subfolder=subfolder, max_kb=max_kb, watermark=watermark, metadata=options.get('metadata', True) is not False)


def stem(settings, source_stem, index):
    rename = settings['rename']
    return f"{rename['text']}-{rename['start'] + index:04d}" if rename else source_stem


def write_raw_pair(source, raw_path, xmp_path, text):
    """先在目标卷上准备好原片和调整，再以不覆盖旧文件的方式交付。"""
    with TemporaryDirectory(prefix='.suitone-xmp-', dir=raw_path.parent) as directory:
        staged_raw=Path(directory)/raw_path.name
        staged_xmp=Path(directory)/xmp_path.name
        shutil.copy2(source,staged_raw)
        staged_xmp.write_text(text,encoding='utf-8')
        created=[]
        try:
            # 原片最后出现。监听文件夹的工具看到原片时，旁车已经完整。
            for staged,target in ((staged_xmp,xmp_path),(staged_raw,raw_path)):
                try:
                    identity=staged.stat()
                    os.link(staged,target)
                    created.append((target,identity))
                except OSError as error:
                    if error.errno not in (errno.ENOTSUP,errno.EOPNOTSUPP,errno.EPERM,errno.ENOSYS,errno.EXDEV,errno.EMLINK):
                        raise
                    # exFAT 等不支持硬链接的卷仍以独占方式创建，避免并发覆盖。
                    with staged.open('rb') as src,target.open('xb') as output:
                        created.append((target,os.fstat(output.fileno())))
                        shutil.copyfileobj(src,output)
                    shutil.copystat(staged,target)
        except BaseException:
            for target,identity in reversed(created):
                try:
                    if os.path.samestat(target.lstat(),identity):target.unlink()
                except OSError:
                    pass
            raise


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
    buffer = BytesIO()
    # 4:4:4 只在高品质时划算；压文件大小时色度抽样省得最多，肉眼也看不出。
    image.save(buffer, format='JPEG', quality=quality, subsampling=0 if quality >= 85 else 2, optimize=True,
               icc_profile=SRGB, **({'exif': exif} if exif else {}))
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
    # 半径跟输出尺寸走，小图和大图的锐化观感才一致。
    blurred = cv2.GaussianBlur(pixels, (0, 0), max(.6, max(image.size) / 2500))
    return Image.fromarray(np.uint8(np.clip(pixels + (pixels - blurred) * amount + .5, 0, 255)))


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


def watermark(image, settings):
    if not settings:
        return image
    mark = _mark(settings, *image.size)
    # 水印不能比画面大。
    fit = min(1, image.width * .9 / mark.width, image.height * .9 / mark.height)
    if fit < 1:
        mark = mark.resize((max(1, round(mark.width * fit)), max(1, round(mark.height * fit))), Image.Resampling.LANCZOS)
    alpha = mark.getchannel('A').point(lambda value: round(value * settings['opacity']))
    gap = round(min(image.size) * .025)
    x = {'top_left': gap, 'bottom_left': gap, 'center': (image.width - mark.width) // 2}.get(settings['position'], image.width - mark.width - gap)
    y = {'top_left': gap, 'top_right': gap, 'center': (image.height - mark.height) // 2}.get(settings['position'], image.height - mark.height - gap)
    result = image.copy()
    result.paste(mark.convert('RGB'), (x, y), alpha)
    return result


def smart_crop(size, ratio, faces):
    """取这个比例下最大的框，水平和垂直都尽量让人脸在画面里；没有人脸就居中。返回 0–1 的 [左, 上, 宽, 高]。"""
    width, height = size
    if ratio <= 0:
        raise ValueError('裁切比例无效')
    crop_w, crop_h = (height * ratio, height) if width / height > ratio else (width, width / ratio)
    x, y = (width - crop_w) / 2, (height - crop_h) / 2
    if faces:
        left = min(f['box'][0] for f in faces) * width
        right = max(f['box'][2] for f in faces) * width
        top = min(f['box'][1] for f in faces) * height
        bottom = max(f['box'][3] for f in faces) * height
        x = (left + right) / 2 - crop_w / 2
        # 竖向按三分法把脸放在上部，头顶留空比下巴多会显得飘。
        y = (top + bottom) / 2 - crop_h * .38
        x, y = min(max(x, 0), width - crop_w), min(max(y, 0), height - crop_h)
    return [x / width, y / height, crop_w / width, crop_h / height]
