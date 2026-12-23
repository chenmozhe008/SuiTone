"""本地 AI 模型清单与按需下载管理器。

默认安装到可写目录 `~/Library/Application Support/SuiTone/runtime`（与 paths.ASSETS 对齐）；
若运行的是内置模型的离线完整包（`.app/Contents/Resources/models`），则标记为只读内置模式。
"""
from __future__ import annotations

import os
import threading
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any

from paths import ASSETS


def _hf_urls(repo: str, filename: str) -> list[str]:
    base_override = (os.environ.get("SUITONE_MODEL_BASE_URL") or "").strip().rstrip("/")
    urls: list[str] = []
    if base_override:
        urls.append(f"{base_override}/{filename.replace('/', '_')}")
    urls.append(f"https://huggingface.co/{repo}/resolve/main/{filename}")
    urls.append(f"https://hf-mirror.com/{repo}/resolve/main/{filename}")
    return urls


def _google_urls(url: str, fallback_name: str) -> list[str]:
    base_override = (os.environ.get("SUITONE_MODEL_BASE_URL") or "").strip().rstrip("/")
    urls: list[str] = []
    if base_override:
        urls.append(f"{base_override}/{fallback_name}")
    urls.append(url)
    return urls


PACKS: list[dict[str, Any]] = [
    {
        "id": "segformer",
        "title": "智能分区",
        "description": "自动识别天空、水面、植物、建筑、人物等区域，用于局部调色、智能选区和按类别消除。",
        "required_for": "局部智能选区 / 按类别消除",
        "size_mb": 102,
        "files": [
            {
                "relpath": "segformer/model.onnx",
                "min_bytes": 100_000_000,
                "approx_bytes": 107_000_000,
                "label": "分区识别模型（SegFormer）",
                "urls": _hf_urls("Xenova/segformer-b2-finetuned-ade-512-512", "onnx/model.onnx"),
            },
            {
                "relpath": "segformer/config.json",
                "min_bytes": 5_000,
                "approx_bytes": 7_000,
                "label": "分区识别配置",
                "urls": _hf_urls("Xenova/segformer-b2-finetuned-ade-512-512", "config.json"),
            },
        ],
    },
    {
        "id": "lama",
        "title": "去杂物修复",
        "description": "在本地把涂抹、圈选或点选的路人、电线、杂物抹掉并自然补全背景，照片不上传。",
        "required_for": "移除杂物",
        "size_mb": 199,
        "files": [
            {
                "relpath": "lama/lama_fp32.onnx",
                "min_bytes": 190_000_000,
                "approx_bytes": 208_000_000,
                "label": "去杂物模型（LaMa）",
                "urls": _hf_urls("Carve/LaMa-ONNX", "lama_fp32.onnx"),
            },
        ],
    },
    {
        "id": "sr",
        "title": "画质放大 2×/4×",
        "description": "本地超分辨率放大，适合裁切过的小图、老照片或需要打印的照片；降噪无需此模型。",
        "required_for": "2 倍 / 4 倍放大",
        "size_mb": 92,
        "files": [
            {
                "relpath": "sr/swin2SR-classical-sr-x2-64.onnx",
                "min_bytes": 40_000_000,
                "approx_bytes": 48_000_000,
                "label": "2 倍放大模型（Swin2SR）",
                "urls": _hf_urls("Xenova/swin2SR-classical-sr-x2-64", "onnx/model.onnx"),
            },
            {
                "relpath": "sr/swin2SR-realworld-sr-x4-64-bsrgan-psnr.onnx",
                "min_bytes": 40_000_000,
                "approx_bytes": 48_000_000,
                "label": "4 倍放大模型（Swin2SR）",
                "urls": _hf_urls("Xenova/swin2SR-realworld-sr-x4-64-bsrgan-psnr", "onnx/model.onnx"),
            },
        ],
    },
    {
        "id": "face",
        "title": "人脸与闭眼检测",
        "description": "高精度人脸网格与筛片闭眼检测；未下载时仍自动使用 macOS 原生 Vision 人脸补光与肤色保护。",
        "required_for": "筛片闭眼检测 / 精细五官保护",
        "size_mb": 4,
        "files": [
            {
                "relpath": "face/face_landmarker.task",
                "min_bytes": 3_000_000,
                "approx_bytes": 3_800_000,
                "label": "人脸与闭眼模型（MediaPipe）",
                "urls": _google_urls(
                    "https://storage.googleapis.com/mediapipe-models/face_landmarker/face_landmarker/float16/1/face_landmarker.task",
                    "face_landmarker.task",
                ),
            },
        ],
    },
]

PACK_BY_ID = {p["id"]: p for p in PACKS}


def _file_installed(root: Path, spec: dict[str, Any]) -> tuple[bool, int]:
    path = root / spec["relpath"]
    if not path.is_file():
        return False, 0
    try:
        size = path.stat().st_size
    except OSError:
        return False, 0
    return size >= int(spec["min_bytes"]), size


def _is_bundled_readonly(root: Path) -> bool:
    s = str(root)
    return ".app/Contents/Resources/" in s


def _make_opener() -> urllib.request.OpenerDirector:
    proxy = (os.environ.get("SUITONE_PROXY") or os.environ.get("https_proxy") or os.environ.get("HTTPS_PROXY") or "").strip()
    if proxy:
        return urllib.request.build_opener(urllib.request.ProxyHandler({"http": proxy, "https": proxy}))
    return urllib.request.build_opener()


class ModelManager:
    def __init__(self, root: Path | None = None, packs: list[dict[str, Any]] | None = None):
        self.root = Path(root) if root is not None else ASSETS
        self.packs = packs if packs is not None else PACKS
        self.pack_map = {p["id"]: p for p in self.packs}
        self._lock = threading.RLock()
        self._thread: threading.Thread | None = None
        self._cancel = threading.Event()
        self._state: dict[str, dict[str, Any]] = {}
        self._active_ids: list[str] = []
        self._global_error: str | None = None

    @property
    def bundled(self) -> bool:
        return _is_bundled_readonly(self.root)

    def _pack_installed(self, pack: dict[str, Any]) -> tuple[bool, int]:
        all_ok = True
        total_bytes = 0
        for f in pack["files"]:
            ok, sz = _file_installed(self.root, f)
            total_bytes += sz
            if not ok:
                all_ok = False
        return all_ok, total_bytes

    def missing_pack_ids(self) -> list[str]:
        return [p["id"] for p in self.packs if not self._pack_installed(p)[0]]

    def status(self) -> dict[str, Any]:
        with self._lock:
            items: list[dict[str, Any]] = []
            total_installed_bytes = 0
            downloading_any = self._thread is not None and self._thread.is_alive()
            for p in self.packs:
                pid = p["id"]
                installed, disk_bytes = self._pack_installed(p)
                total_installed_bytes += disk_bytes
                st = self._state.get(pid, {})
                items.append(
                    {
                        "id": pid,
                        "title": p["title"],
                        "description": p["description"],
                        "requiredFor": p["required_for"],
                        "sizeMb": p["size_mb"],
                        "installed": installed,
                        "diskBytes": disk_bytes,
                        "downloading": bool(st.get("downloading")) and downloading_any,
                        "progress": float(st.get("progress", 0.0)),
                        "receivedBytes": int(st.get("received_bytes", 0)),
                        "totalBytes": int(st.get("total_bytes", 0)),
                        "message": str(st.get("message", "")),
                        "error": st.get("error"),
                    }
                )
            return {
                "root": str(self.root),
                "bundled": self.bundled,
                "downloading": downloading_any,
                "activeIds": list(self._active_ids) if downloading_any else [],
                "allInstalled": all(i["installed"] for i in items),
                "installedBytes": total_installed_bytes,
                "error": self._global_error,
                "packs": items,
            }

    def start_download(self, ids: list[str] | None = None) -> dict[str, Any]:
        if self.bundled:
            raise ValueError("当前是内置模型的离线完整包，无需下载模型。")
        with self._lock:
            if self._thread is not None and self._thread.is_alive():
                return self.status()
            if not ids:
                targets = self.missing_pack_ids()
            else:
                targets = []
                for pid in ids:
                    if pid not in self.pack_map:
                        raise ValueError(f"未知模型组：{pid}")
                    if pid not in targets and not self._pack_installed(self.pack_map[pid])[0]:
                        targets.append(pid)
            if not targets:
                return self.status()
            self._cancel.clear()
            self._global_error = None
            self._active_ids = list(targets)
            for pid in targets:
                self._state[pid] = {
                    "downloading": True,
                    "progress": 0.0,
                    "received_bytes": 0,
                    "total_bytes": sum(int(f["approx_bytes"]) for f in self.pack_map[pid]["files"]),
                    "message": "准备下载…",
                    "error": None,
                }
            self._thread = threading.Thread(target=self._run_downloads, args=(targets,), daemon=True)
            self._thread.start()
            return self.status()

    def cancel(self) -> dict[str, Any]:
        self._cancel.set()
        with self._lock:
            for pid in self._active_ids:
                if pid in self._state:
                    self._state[pid]["message"] = "正在取消…"
        return self.status()

    def delete_pack(self, pack_id: str) -> dict[str, Any]:
        if self.bundled:
            raise ValueError("离线完整包内置的模型无法单独移除。")
        if pack_id not in self.pack_map:
            raise ValueError(f"未知模型组：{pack_id}")
        with self._lock:
            if self._thread is not None and self._thread.is_alive() and pack_id in self._active_ids:
                raise ValueError("该模型正在下载中，请先取消后再移除。")
            pack = self.pack_map[pack_id]
            for f in pack["files"]:
                target = self.root / f["relpath"]
                for candidate in (target, target.with_name(target.name + ".part")):
                    try:
                        if candidate.is_file():
                            candidate.unlink()
                    except OSError:
                        pass
            self._state.pop(pack_id, None)
        return self.status()

    def _run_downloads(self, targets: list[str]) -> None:
        opener = _make_opener()
        try:
            for pid in targets:
                if self._cancel.is_set():
                    with self._lock:
                        self._state[pid]["downloading"] = False
                        self._state[pid]["message"] = "已取消"
                    continue
                pack = self.pack_map[pid]
                self._download_one_pack(opener, pack)
        finally:
            with self._lock:
                for pid in targets:
                    if pid in self._state:
                        self._state[pid]["downloading"] = False
                self._active_ids = []

    def _download_one_pack(self, opener: urllib.request.OpenerDirector, pack: dict[str, Any]) -> None:
        pid = pack["id"]
        files = pack["files"]
        approx_total = sum(int(f["approx_bytes"]) for f in files)
        completed_bytes = 0
        try:
            for idx, f in enumerate(files, start=1):
                if self._cancel.is_set():
                    raise InterruptedError("已取消下载")
                ok, sz = _file_installed(self.root, f)
                if ok:
                    completed_bytes += sz
                    continue
                dest = self.root / f["relpath"]
                dest.parent.mkdir(parents=True, exist_ok=True)
                part = dest.with_name(dest.name + ".part")
                label = f["label"]
                last_err: Exception | None = None
                succeeded = False
                for url_idx, url in enumerate(f["urls"]):
                    if self._cancel.is_set():
                        raise InterruptedError("已取消下载")
                    src_note = "备用镜像" if url_idx > 0 else "主源"
                    with self._lock:
                        self._state[pid]["message"] = f"下载 {label}（{src_note} {idx}/{len(files)}）…"
                    try:
                        req = urllib.request.Request(url, headers={"User-Agent": "SuiTone-ModelManager/1.0"})
                        with opener.open(req, timeout=30) as resp:
                            content_len = int(resp.headers.get("Content-Length") or 0)
                            file_total = content_len or int(f["approx_bytes"])
                            est_total = max(approx_total, completed_bytes + file_total)
                            received = 0
                            with part.open("wb") as out:
                                while True:
                                    if self._cancel.is_set():
                                        raise InterruptedError("已取消下载")
                                    chunk = resp.read(256 * 1024)
                                    if not chunk:
                                        break
                                    out.write(chunk)
                                    received += len(chunk)
                                    with self._lock:
                                        total_done = completed_bytes + received
                                        pct = min(0.99, total_done / max(est_total, 1))
                                        self._state[pid]["received_bytes"] = total_done
                                        self._state[pid]["total_bytes"] = est_total
                                        self._state[pid]["progress"] = pct
                        if received < int(f["min_bytes"]):
                            raise ValueError(f"文件不完整（仅 {received} 字节）")
                        os.replace(part, dest)
                        completed_bytes += received
                        succeeded = True
                        break
                    except InterruptedError:
                        try:
                            if part.is_file():
                                part.unlink()
                        except OSError:
                            pass
                        raise
                    except (urllib.error.URLError, TimeoutError, OSError, ValueError) as exc:
                        last_err = exc
                        try:
                            if part.is_file():
                                part.unlink()
                        except OSError:
                            pass
                        continue
                if not succeeded:
                    raise RuntimeError(f"{label} 下载失败：{last_err or '网络不可达'}")
            with self._lock:
                self._state[pid] = {
                    "downloading": False,
                    "progress": 1.0,
                    "received_bytes": completed_bytes,
                    "total_bytes": completed_bytes,
                    "message": "已就绪",
                    "error": None,
                }
        except InterruptedError:
            with self._lock:
                self._state[pid]["downloading"] = False
                self._state[pid]["progress"] = 0.0
                self._state[pid]["message"] = "已取消"
                self._state[pid]["error"] = None
        except Exception as exc:
            msg = str(exc)
            with self._lock:
                self._state[pid]["downloading"] = False
                self._state[pid]["error"] = msg
                self._state[pid]["message"] = "下载失败"
                self._global_error = msg
