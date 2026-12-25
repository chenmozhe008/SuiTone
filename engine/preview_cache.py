"""Reusable source previews. Cache entries contain only derived image files."""
from hashlib import sha256
import os
from shutil import rmtree
from tempfile import TemporaryDirectory
from pathlib import Path

from PIL import Image

MAX_BYTES = 768 * 1024 * 1024
VERSION = 'jpeg-preview-1200-v1'


def source_identity(stat):
    return stat.st_dev, stat.st_ino, stat.st_size, stat.st_mtime_ns, stat.st_ctime_ns


def source_digest(path):
    digest = sha256()
    with path.open('rb') as source:
        for block in iter(lambda: source.read(1024 * 1024), b''):
            digest.update(block)
    return digest.hexdigest()


class PreviewCache:
    def __init__(self, root):
        self.root = root

    def entry(self, path, identity):
        key = sha256(repr((VERSION, str(path), identity)).encode()).hexdigest()
        return self.root / key

    def restore(self, entry, preview, thumbnail, pixels=None):
        try:
            try:
                os.link(entry / 'preview.png', preview)
                os.link(entry / 'thumb.jpg', thumbnail)
                if pixels is not None and (entry / 'pixels.npy').is_file():
                    os.link(entry / 'pixels.npy', pixels)
                with Image.open(preview) as image:
                    if image.format != 'PNG' or max(image.size) > 2400:
                        raise ValueError('Unexpected cached preview')
                    image.verify()
                with Image.open(thumbnail) as image:
                    if image.format != 'JPEG' or image.width > 200 or image.height > 160:
                        raise ValueError('Unexpected cached thumbnail')
                    image.load()
            except (OSError, ValueError, SyntaxError, Image.DecompressionBombError):
                preview.unlink(missing_ok=True)
                thumbnail.unlink(missing_ok=True)
                if pixels is not None:
                    pixels.unlink(missing_ok=True)
                rmtree(entry, ignore_errors=True)
                return False
            try:
                os.utime(entry, None)
            except OSError:
                pass
            return True
        except OSError:
            return False

    def read_digest(self, entry):
        try:
            digest = (entry / 'source.sha256').read_text(encoding='ascii').strip()
        except (OSError, UnicodeError):
            return None
        return digest if len(digest) == 64 and all(c in '0123456789abcdef' for c in digest) else None

    def remember_digest(self, entry, preview, digest):
        try:
            with TemporaryDirectory(prefix='preview-digest-', dir=preview.parent) as staging:
                pending = Path(staging) / 'source.sha256'
                pending.write_text(digest, encoding='ascii')
                os.replace(pending, entry / pending.name)
        except OSError:
            pass

    def store(self, entry, preview, thumbnail, digest, pixels=None):
        try:
            self.root.mkdir(mode=0o700, parents=True, exist_ok=True)
            # Publication is atomic. Interrupted writes stay in the disposable session folder.
            with TemporaryDirectory(prefix='preview-', dir=preview.parent) as staging:
                os.link(preview, os.path.join(staging, 'preview.png'))
                os.link(thumbnail, os.path.join(staging, 'thumb.jpg'))
                if pixels is not None and pixels.is_file():
                    os.link(pixels, os.path.join(staging, 'pixels.npy'))
                (Path(staging) / 'source.sha256').write_text(digest, encoding='ascii')
                os.rename(staging, entry)
        except OSError:
            pass

    def prune(self, limit=MAX_BYTES):
        try:
            entries = list(self.root.iterdir())
        except OSError:
            return
        cached = []
        for entry in entries:
            if len(entry.name) != 64 or any(c not in '0123456789abcdef' for c in entry.name):
                continue
            try:
                size = (entry / 'preview.png').stat().st_size + (entry / 'thumb.jpg').stat().st_size
                px = entry / 'pixels.npy'
                if px.is_file():
                    size += px.stat().st_size
                cached.append((entry.stat().st_mtime_ns, size, entry))
            except OSError:
                continue
        total = sum(size for _, size, _ in cached)
        for _, size, entry in sorted(cached):
            if total <= limit:
                break
            try:
                rmtree(entry)
            except OSError:
                continue
            total -= size
