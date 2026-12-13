"""用户点选导入；调整和历史只引用内容摘要，不能凭配方读任意路径。"""
from functools import lru_cache
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import stat
from tempfile import NamedTemporaryFile

from lut import parse_cube, _MAX_CUBE_BYTES


def directory():
    path = Path.home() / 'Library/Application Support/SuiTone/LUTs'
    if path.is_symlink():
        raise ValueError('LUT 资料库不能是符号链接')
    return path


def validate_id(value):
    if not isinstance(value, str) or not re.fullmatch(r'[0-9a-f]{64}', value):
        raise ValueError('无效的 LUT 编号')


def _read_file(path, limit):
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), 'rb') as handle:
        info = os.fstat(handle.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_size > limit or info.st_size == 0:
            raise ValueError('请选择有效的文件（.cube 不超过 16 MiB）')
        content = handle.read(limit + 1)
        if len(content) != info.st_size:
            raise ValueError('读取时文件发生变化，请重新选择')
        return content


def _publish(folder, name, data):
    with NamedTemporaryFile(dir=folder, delete=False) as stream:
        temp = Path(stream.name)
        try:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
            os.replace(temp, folder / name)
        finally:
            temp.unlink(missing_ok=True)


def import_cube(path):
    if not isinstance(path, str) or not os.path.isabs(path) or Path(path).suffix.lower() != '.cube':
        raise ValueError('请选择 .cube 格式的三维 LUT')
    try:
        data = _read_file(path, _MAX_CUBE_BYTES)
        cube = parse_cube(data)
        digest = sha256(data).hexdigest()
        name = ''.join(c for c in Path(path).stem if c.isprintable()).strip()[:80] or 'LUT'
        item = dict(id=digest, name=name, size=cube.size)
        folder = directory()
        folder.mkdir(mode=0o700, parents=True, exist_ok=True)
        _publish(folder, digest + '.cube', data)
        _publish(folder, digest + '.json', json.dumps(item, ensure_ascii=False).encode('utf-8'))
        return item
    except OSError:
        raise ValueError('无法读取或保存这份 LUT，请检查文件和访问权限') from None


def list_cubes():
    # 菜单只读小型目录项，避免每次展开颜色分组都解析所有网格。
    folder = directory()
    result = []
    for path in folder.glob('*.json'):
        try:
            validate_id(path.stem)
            item = json.loads(_read_file(path, 1024))
            if not isinstance(item, dict) or item.get('id') != path.stem:
                continue
            name, size = item.get('name'), item.get('size')
            if not isinstance(name, str) or not 1 <= len(name) <= 80 or type(size) is not int or not 2 <= size <= 65:
                continue
            cube = path.with_suffix('.cube')
            if not cube.is_symlink() and cube.is_file():
                result.append(dict(id=path.stem, name=name, size=size))
        except (ValueError, OSError):
            continue
    return sorted(result, key=lambda d: (d['name'].casefold(), d['id']))


@lru_cache(maxsize=4)
def _verified(path, digest, identity):
    payload = _read_file(path, _MAX_CUBE_BYTES)
    if sha256(payload).hexdigest() != digest:
        raise ValueError('这份 LUT 已被替换，请重新导入原来的 .cube 文件')
    return parse_cube(payload)


def resolve_cube(digest):
    validate_id(digest)
    path = directory() / (digest + '.cube')
    try:
        info = path.lstat()
        if not stat.S_ISREG(info.st_mode):
            raise ValueError('这份 LUT 不再是普通文件，请重新导入原来的 .cube 文件')
        key = (info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns)
        return _verified(path, digest, key)
    except OSError:
        raise ValueError('缺少这份 LUT，请重新导入原来的 .cube 文件，或在颜色中移除它') from None
