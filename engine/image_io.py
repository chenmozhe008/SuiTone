"""本地解码、色彩管理和独占写入；不裁切、不覆盖。"""
from io import BytesIO
from pathlib import Path
import subprocess
import tempfile
from PIL import Image, ImageCms, ImageOps

RAW_EXTENSIONS = {'.dng', '.cr2', '.cr3', '.crw', '.nef', '.nrw', '.arw', '.srf', '.sr2', '.raf', '.rw2', '.rwl', '.orf', '.pef',
                  '.srw', '.3fr', '.fff', '.iiq', '.x3f', '.erf', '.kdc', '.dcr', '.mrw', '.mos', '.mef', '.raw'}
EXTENSIONS = RAW_EXTENSIONS | {'.jpg', '.jpeg', '.png', '.heic', '.heif', '.tif', '.tiff'}
SRGB = ImageCms.ImageCmsProfile(ImageCms.createProfile('sRGB')).tobytes()


def load_pixels(path,long=None):
    path=Path(path)
    if path.suffix.lower() in RAW_EXTENSIONS:
        import numpy as np
        from raw import load_raw_array
        rgb=load_raw_array(str(path),long=long)
        return Image.fromarray(np.uint8(rgb*255+.5)),rgb
    return load_image(path,long),None


def load_image(path, long=None):
    path = Path(path).expanduser().resolve(strict=True)
    if path.suffix.lower() in RAW_EXTENSIONS:
        from raw import load_raw
        return load_raw(str(path), long=long)
    if path.suffix.lower() in {'.heic', '.heif'}:
        with tempfile.TemporaryDirectory(prefix='photo-edit-heic-') as folder:
            target = Path(folder) / 'decoded.tiff'
            subprocess.run(['/usr/bin/sips', '-s', 'format', 'tiff', str(path), '--out', str(target)],
                           check=True, capture_output=True)
            return load_image(target, long=long)
    with Image.open(path) as source:
        if long and source.format == 'JPEG' and max(source.size) > long:
            scale = long / max(source.size)
            source.draft(None, tuple(max(1, int(length * scale + .5)) for length in source.size))
        im = ImageOps.exif_transpose(source)
        profile = source.info.get('icc_profile')
        if profile:
            im = ImageCms.profileToProfile(im.convert('RGB'), ImageCms.ImageCmsProfile(BytesIO(profile)),
                                          ImageCms.createProfile('sRGB'), outputMode='RGB')
        else:
            im = im.convert('RGB')
        if long and max(im.size) > long:
            im.thumbnail((long, long), Image.Resampling.LANCZOS)
        return im.copy()


def save_new(image, path, quality=94, exif=None):
    """O_EXCL 在检查与写入之间也不会覆盖已有文件。"""
    path = Path(path)
    fmt = 'PNG' if path.suffix.lower() == '.png' else 'JPEG'
    with path.open('xb') as handle:
        image.save(handle, format=fmt, icc_profile=SRGB, **({'exif': exif} if exif else {}), **({'quality': quality, 'subsampling': 0} if fmt == 'JPEG' else {'compress_level':1}))
    return str(path)


def transform_rgb_planes(rgb, transform):
    """使用 Pillow 的浮点单通道完成几何变换，避免 RGB 模式降为 8 位。"""
    import numpy as np
    channels = [np.asarray(transform(Image.fromarray(rgb[..., channel].astype(np.float32))))
                for channel in range(3)]
    return np.stack(channels, axis=-1)
