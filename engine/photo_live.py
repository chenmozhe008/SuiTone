"""随心活动交付：本地接片、耐重启复核、非覆盖导出。完全不接平台或网络。"""
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
import errno
import hashlib
import fcntl
import json
import os
from pathlib import Path
import re
import shutil
import stat
import tempfile
import threading
import time
import sys
from uuid import uuid4

SOURCE_EXTENSIONS = frozenset({".jpg", ".jpeg", ".png", ".tiff", ".tif", ".heic", ".heif",
                               ".dng", ".cr2", ".cr3", ".nef", ".arw", ".raf", ".rw2", ".orf"})
SCENES = ("speaker", "stage", "audience", "group", "venue")
MODES = ("manual", "smart", "auto")
MAX_SOURCE_BYTES = 256 * 1024 * 1024
MIN_FREE_BYTES = 512 * 1024 * 1024


class IncompletePhoto(ValueError):
    """文件仍在传输或解码尚未完成，允许退避后重试。"""


@dataclass(frozen=True)
class Rendered:
    content: bytes
    flags: tuple = ()
    scene: str = "venue"


def _signature(info):
    if not stat.S_ISREG(info.st_mode) or info.st_size <= 0:
        return None
    return [info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns]


def _fingerprint(path):
    return _signature(path.stat(follow_symlinks=False))


def _copy_stable_input(root, path, signature, target):
    # Traverse only directory descriptors and refuse symlinks at each component.
    # The renderer receives a private snapshot, not a path another app can swap.
    directory=os.open(root,os.O_RDONLY|os.O_DIRECTORY|os.O_NOFOLLOW)
    try:
        relative=path.relative_to(root)
        for name in relative.parts[:-1]:
            next_dir=os.open(name,os.O_RDONLY|os.O_DIRECTORY|os.O_NOFOLLOW,dir_fd=directory)
            os.close(directory)
            directory=next_dir
        fd=os.open(relative.name,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK,dir_fd=directory)
        with os.fdopen(fd,'rb') as file:
            if _signature(os.fstat(file.fileno()))!=signature:
                raise IncompletePhoto("收片文件已变化")
            with target.open('xb') as private:
                shutil.copyfileobj(file,private,1024*1024)
            if _signature(os.fstat(file.fileno()))!=signature:
                raise IncompletePhoto("传输未完成")
    finally:
        os.close(directory)


def _identifier(relative, signature):
    return hashlib.sha256(json.dumps([relative, signature], ensure_ascii=False).encode()).hexdigest()


def _folder(path):
    raw = Path(path).expanduser().absolute()
    if raw.is_symlink():
        raise ValueError("不使用指向其他位置的文件夹")
    return raw.resolve()


def _store_json(destination, data):
    fd, path = tempfile.mkstemp(prefix=".suitone-state-", dir=destination.parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as stream:
            json.dump(data, stream, ensure_ascii=False, allow_nan=False)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(path, destination)
    finally:
        Path(path).unlink(missing_ok=True)


def _directory_identity(st):
    if not stat.S_ISDIR(st.st_mode):
        raise OSError("交付目录已变化")
    return (st.st_dev, st.st_ino)


def _publish(destination, data, directory_identity=None):
    """先写隐藏文件，再原子提交；不曝光半截成片、不覆盖同名。"""
    folder=os.open(destination.parent,os.O_RDONLY|os.O_DIRECTORY|os.O_NOFOLLOW)
    filename=destination.name
    staging=".suitone-render-"+uuid4().hex
    try:
        if directory_identity is not None and _directory_identity(os.fstat(folder)) != directory_identity:
            raise OSError("交付目录已变化")
        fd=os.open(staging,os.O_WRONLY|os.O_CREAT|os.O_EXCL|os.O_NOFOLLOW,0o600,dir_fd=folder)
        with os.fdopen(fd,"wb") as out:
            out.write(data)
            out.flush()
            os.fsync(out.fileno())
        try:
            os.link(staging,filename,src_dir_fd=folder,dst_dir_fd=folder,follow_symlinks=False)
        except OSError as exc:
            if sys.platform!="darwin" or exc.errno not in {errno.ENOTSUP,errno.EPERM,errno.EMLINK}:
                raise
            # Darwin SDK <sys/stdio.h>; on volumes which don't support hardlinks,
            # exclusive rename provides the same no-overwrite property if supported.
            import ctypes
            libc=ctypes.CDLL(None,use_errno=True)
            rename=libc.renameatx_np
            rename.argtypes=(ctypes.c_int,ctypes.c_char_p,ctypes.c_int,ctypes.c_char_p,ctypes.c_uint)
            rename.restype=ctypes.c_int
            if rename(folder,os.fsencode(staging),folder,os.fsencode(filename),0x00000004)!=0:
                code=ctypes.get_errno()
                raise OSError(code,os.strerror(code),filename)
    finally:
        try:
            os.unlink(staging,dir_fd=folder)
        except FileNotFoundError:
            pass
        finally:
            os.close(folder)


class PhotoLiveQueue:
    """tick 可以放在普通后台线程中；不持有 App 主线程、工程库或前台渲染锁。

    render(original_path, scene_recipes) 返回 Rendered。本类不向网络发送；destination
    只能是显式选的另外一个本地目录。未指定时成果仅存复核区，不被上传工具看见。
    """
    def __init__(self, incoming, workspace, render, *, mode="smart", destination=None,
                 allow_publish=False, workers=4, settle_seconds=1.0, clock=time.monotonic,
                 recipes=None, include_existing=False):
        self.incoming = _folder(incoming)
        self.workspace = _folder(workspace)
        self.destination = _folder(destination) if destination is not None else None
        if not self.incoming.is_dir():
            raise ValueError("找不到收片文件夹")
        if mode not in MODES or int(workers) not in range(1, 7):
            raise ValueError("复核模式或并发设置无效")
        if self.incoming in (self.workspace, self.destination) or self.incoming.is_relative_to(self.workspace):
            raise ValueError("收片、复核和交付目录必须分开")
        if self.workspace.is_relative_to(self.incoming):
            raise ValueError("复核目录不能放在收片目录里")
        if self.destination is not None:
            if not allow_publish or not self.destination.is_dir():
                raise ValueError("请明确开启向这个本地目录交付")
            if (self.destination.is_relative_to(self.incoming)
                    or self.incoming.is_relative_to(self.destination)
                    or self.destination.is_relative_to(self.workspace)
                    or self.workspace.is_relative_to(self.destination)):
                raise ValueError("交付目录不能与收片或复核目录互相包含")
        self.destination_identity = (_directory_identity(self.destination.stat(follow_symlinks=False))
                                     if self.destination is not None else None)
        self.workspace.mkdir(parents=True, exist_ok=True)
        self.staged = self.workspace / "待复核"
        self.staged.mkdir(exist_ok=True)
        if self.staged.is_symlink() or not self.staged.is_dir():
            raise ValueError("复核目录无效")
        self._guard_file = os.fdopen(os.open(self.workspace/".live.lock", os.O_RDWR|os.O_CREAT|os.O_NOFOLLOW, 0o600), "rb+")
        try:
            fcntl.flock(self._guard_file.fileno(), fcntl.LOCK_EX|fcntl.LOCK_NB)
        except OSError as exc:
            self._guard_file.close()
            raise ValueError("此收片目录正在使用，请稍候") from exc
        self.ledger = self.workspace / "live-state.json"
        if self.ledger.is_symlink():
            raise ValueError("工作记录位置无效")
        self.render, self.mode, self.clock = render, mode, clock
        self.recipes = validate_recipes(recipes or {})
        self.settle_seconds = max(0., float(settle_seconds))
        self.pool = ThreadPoolExecutor(max_workers=int(workers), thread_name_prefix="suitone-live")
        self.workers = int(workers)
        self.lock = threading.Lock()
        self.observed, self.futures = {}, {}
        self.paused, self.closed = False, False
        if self.ledger.exists():
            self.data = json.loads(self.ledger.read_text(encoding="utf-8"))
            if (not isinstance(self.data, dict) or self.data.get("input") != str(self.incoming)
                    or not isinstance(self.data.get("items"), dict) or int(self.data.get("version", 0)) != 1):
                raise ValueError("已有工作记录不属于此收片目录，未覆盖")
            for row in self.data["items"].values():
                if row["status"] == "running":
                    row["status"], row["retry_at"] = "retry", 0
                if row["status"] == "retry":
                    row["retry_at"] = 0  # monotonic 时间不能跨机器重启比较
        else:
            self.data = {"version": 1, "input": str(self.incoming), "items": {}}
            if not include_existing:
                for path, relative, signature in self._scan():
                    key = _identifier(relative, signature)
                    self.data["items"][key] = {"relative": relative, "signature": signature,
                                                "status": "before_start", "attempts": 0}
            self._save()

    def _save(self):
        _store_json(self.ledger, self.data)

    def _scan(self):
        for root, directories, files in os.walk(self.incoming, followlinks=False):
            root = Path(root)
            directories[:] = sorted(d for d in directories if d != "已上传"
                                     and not d.startswith(".") and not (root/d).is_symlink())
            for name in sorted(files):
                path = root/name
                if name.startswith(".") or path.suffix.lower() not in SOURCE_EXTENSIONS:
                    continue
                try:
                    fingerprint = _fingerprint(path)
                    if fingerprint:
                        yield path, str(path.relative_to(self.incoming)), fingerprint
                except OSError:  # 日常文件到达/消失，不打断整批
                    continue

    def _render(self, path, signature):
        try:
            if _fingerprint(path) != signature or not path.resolve().is_relative_to(self.incoming):
                raise IncompletePhoto("收片文件已变化")
            if signature[2]>MAX_SOURCE_BYTES:
                raise ValueError("单张照片过大")
            if shutil.disk_usage(self.workspace).free < MIN_FREE_BYTES + signature[2]:
                raise IncompletePhoto("磁盘空间不足，暂缓接片")
            with tempfile.TemporaryDirectory(prefix="live-input-",dir=self.workspace) as raw:
                snapshot=Path(raw)/path.name
                _copy_stable_input(self.incoming,path,signature,snapshot)
                output=self.render(snapshot,self.recipes)
            if _fingerprint(path) != signature:
                raise IncompletePhoto("处理期间文件发生变化，未导出")
            if not isinstance(output, Rendered) or not output.content or output.scene not in SCENES:
                raise ValueError("后台修图没有返回有效成片")
            return output
        except (FileNotFoundError,NotADirectoryError) as exc:
            raise IncompletePhoto("收片文件暂不可读") from exc

    def _stage_path(self, key):
        if re.fullmatch("[0-9a-f]{64}", key) is None:
            raise ValueError("无效的复核项目")
        return self.staged / (key + ".jpg")

    def _output_name(self, row):
        return Path(row["relative"]).with_suffix(".jpg").name if Path(row["relative"]).suffix.lower() not in (".jpg",".jpeg") else Path(row["relative"]).name

    def _release(self, key, row):
        if self.destination is None:
            row["status"] = "local_ready"
            return
        name = self._output_name(row)
        try:
            staged = self._stage_path(key)
            if staged.is_symlink():
                raise OSError("复核成片位置无效")
            data = staged.read_bytes()
            dest = self.destination / name
            if _directory_identity(self.destination.stat(follow_symlinks=False)) != self.destination_identity:
                raise OSError("交付目录已变化")
            # 断点续做：仅可认领这个项目此前明确记录过、内容也完全一致的交付。
            recorded_pub = row.get("publishing")
            same_dest = False
            if isinstance(recorded_pub, str) and recorded_pub:
                if recorded_pub == str(dest):
                    same_dest = True
                else:
                    try:
                        rec_path = Path(recorded_pub)
                        same_dest = (rec_path.name == dest.name and rec_path.parent.resolve() == dest.parent)
                    except OSError:
                        same_dest = False
            if dest.exists() and same_dest and not dest.is_symlink():
                if hashlib.sha256(dest.read_bytes()).digest() == hashlib.sha256(data).digest():
                    row.update(status="exported", output=name)
                    return
            if dest.exists() or dest.is_symlink():
                raise FileExistsError()
            row["publishing"] = str(dest)
            self._save()
            _publish(dest, data, directory_identity=self.destination_identity)
            row.update(status="exported", output=name)
        except FileExistsError:
            row.update(status="review", delivery="交付目录已有同名文件，未覆盖")
        except OSError:
            row.update(status="review", delivery="本地交付失败，可再次确认")

    def _collect(self):
        for key, future in list(self.futures.items()):
            if not future.done():
                continue
            del self.futures[key]
            row = self.data["items"][key]
            try:
                out = future.result()
                staged = self._stage_path(key)
                # 若进程在原子写后、账本写前退出，允许同一个来源认领同一内容。
                try:
                    _publish(staged, out.content)
                except FileExistsError:
                    if staged.is_symlink() or staged.read_bytes() != out.content:
                        raise ValueError("复核区发现不同成片，已保留原文件")
                row.update(flags=list(dict.fromkeys(out.flags)), scene=out.scene, status="review")
                if not self.paused and (self.mode == "auto" or (self.mode == "smart" and not out.flags)):
                    self._release(key, row)
            except IncompletePhoto as exc:
                row["status"] = "retry" if row["attempts"] < 5 else "failed"
                row["retry_at"] = self.clock() + min(8., .5 * 2 ** (row["attempts"] - 1))
                row["delivery"] = str(exc) or "照片未传完或无法解码"
            except Exception:
                row["status"], row["delivery"] = "failed", "后台修图未完成，已保留原片"
            self._save()

    def tick(self):
        with self.lock:
            if self.closed:
                return
            self._collect()
            if self.paused:
                return
            current = self.clock()
            new_observed = {}
            for path, relative, signature in self._scan():
                before = self.observed.get(relative)
                first = before[1] if before and before[0] == signature else current
                new_observed[relative] = (signature, first)
                if (before is None or before[0] != signature or current - first < self.settle_seconds
                        or len(self.futures) >= self.workers):
                    continue
                key = _identifier(relative, signature)
                row = self.data["items"].get(key)
                if row and (row["status"] != "retry" or row.get("retry_at", 0) > current):
                    continue
                if not row:
                    row = self.data["items"].setdefault(key, {"relative": relative, "signature": signature, "attempts": 0})
                row["status"] = "running"
                row["attempts"] += 1
                self._save()
                self.futures[key] = self.pool.submit(self._render, path, signature)
            self.observed = new_observed

    def approve(self, key, *, exposure=0):
        with self.lock:
            row = self.data["items"].get(key)
            if not row or row["status"] != "review":
                return False
            if type(exposure) not in (float, int) or not -.5 <= exposure <= .5:
                raise ValueError("交付前微调范围无效")
            if exposure and not row.get("exposure_applied"):
                # 工作区成片可重算；不动收片路径或已交付文件。
                from io import BytesIO
                from PIL import Image, ImageEnhance
                p=self._stage_path(key)
                if p.is_symlink():raise ValueError("成片位置无效")
                with Image.open(p) as im:
                    result=ImageEnhance.Brightness(im.convert("RGB")).enhance(2 ** exposure)
                    buf=BytesIO(); result.save(buf,"JPEG",quality=94,icc_profile=im.info.get("icc_profile"))
                fd,temp=tempfile.mkstemp(prefix=".live-revised-",dir=p.parent)
                try:
                    with os.fdopen(fd,"wb") as file:
                        file.write(buf.getvalue()); file.flush(); os.fsync(file.fileno())
                    os.replace(temp,p)
                finally:
                    Path(temp).unlink(missing_ok=True)
                row["exposure_applied"]=float(exposure)
                self._save()
            self._release(key, row)
            self._save()
            return row["status"] in {"exported", "local_ready"}

    def exclude(self, key):
        with self.lock:
            row = self.data["items"].get(key)
            if not row or row["status"] != "review":
                return False
            row["status"] = "excluded"
            self._save()
            return True

    def pause(self, paused=True):
        with self.lock:
            self.paused = bool(paused)

    def snapshot(self):
        with self.lock:
            return {"paused": self.paused, "active": len(self.futures),
                    "items": {k: dict(v) for k, v in self.data["items"].items()}}

    def close(self):
        with self.lock:
            if self.closed:
                return
            self.paused, self.closed = True, True
        self.pool.shutdown(wait=True, cancel_futures=False)
        with self.lock:
            try: self._collect()
            finally: self._guard_file.close()


def validate_recipes(data):
    if not isinstance(data, dict) or set(data) - set(SCENES):
        raise ValueError("活动方案里的场景无效")
    result = {}
    ranges = dict(exposure=(-3,3), temperature=(-3,3), tint=(-3,3), highlights=(-1,1),
                  group_face_balance=(0,1), contrast=(-1,4), saturation=(0,2),
                  vibrance=(-1,1), light=(-1,1), skin_l=(0,100), skin_a=(-128,127), skin_b=(-128,127),
                  portrait_smooth=(0,1), portrait_spots=(0,1))
    for key, settings in data.items():
        if not isinstance(settings, dict) or set(settings) - set(ranges):
            raise ValueError("活动方案的参数无效")
        normalized = {}
        for field, value in settings.items():
            if type(value) not in (int, float) or not ranges[field][0] <= value <= ranges[field][1]:
                raise ValueError("活动配方参数超出范围")
            normalized[field] = float(value)
        skin=set(normalized) & {"skin_l","skin_a","skin_b"}
        if skin and len(skin)!=3:raise ValueError("样张肤色需三个分量")
        result[key] = normalized
    return result


def load_event(path):
    path = Path(path)
    if path.suffix.lower() != ".suievent" or path.stat().st_size > 256 * 1024:
        raise ValueError("需要随心活动方案文件")
    data = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(data, dict) or set(data) != {"version", "recipes"} or data["version"] != 1:
        raise ValueError("活动方案文件格式无法识别")
    return validate_recipes(data["recipes"])


def save_event(path, recipes):
    path = Path(path)
    if path.suffix.lower() != ".suievent":
        raise ValueError("活动方案请使用 .suievent 扩展名")
    _store_json(path, {"version": 1, "recipes": validate_recipes(recipes)})
