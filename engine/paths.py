"""资源目录：AI 模型放在哪里。

默认 `~/Library/Application Support/SuiTone/runtime`（源码安装时由 install.sh 下载到这里，
若仅存在旧路径 `~/.cache/photo-edit` 则自动回退兼容）；
发行版把模型放进 App 包内，由 App 通过环境变量 `SUITONE_ASSETS` / `PHOTO_EDIT_ASSETS` 指过来。
"""
import os
from pathlib import Path


def assets() -> Path:
    override = os.environ.get('SUITONE_ASSETS') or os.environ.get('PHOTO_EDIT_ASSETS')
    if override:
        return Path(override).expanduser()
    canonical = Path.home() / 'Library/Application Support/SuiTone/runtime'
    legacy = Path.home() / '.cache/photo-edit'
    if canonical.exists() or not legacy.exists():
        return canonical
    return legacy


ASSETS = assets()
