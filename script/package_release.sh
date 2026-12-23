#!/usr/bin/env bash
# 打发行包：把引擎和模型装进 App，产出可直接双击运行的 zip。
#
#   ./script/package_release.sh               # 打包核心包（~62 MB，不含大体积 AI 模型，推荐）
#   ./script/package_release.sh --with-models # 打包离线完整包（~427 MB，内置全部 AI 模型）
#   ./script/package_release.sh --upload      # 打包并创建 GitHub Release
#
# 前提：本机有 ~/Library/Application Support/SuiTone/runtime/venv（含 pyinstaller）和
#       ~/Library/Application Support/SuiTone/runtime/{segformer,lama,sr} 模型。模型不打进 git。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="$(cat "$ROOT/VERSION")"
ARCH="$(uname -m)"
ASSETS="${HOME}/Library/Application Support/SuiTone/runtime"
[[ -d "${ASSETS}/venv" ]] || ASSETS="${HOME}/.cache/photo-edit"
VENV="${ASSETS}/venv"
OUT="${SUITONE_PACKAGE_OUT:-${ROOT}/tmp/release}"
mkdir -p "${ROOT}/tmp"
BUILD_DIR="$(mktemp -d "${ROOT}/tmp/release-build-${VERSION}-XXXXXX")"
STAGE="${BUILD_DIR}/stage"
PYI="${BUILD_DIR}/pyi"
APP_NAME="随心 AI 修图"
UPLOAD=0
BUNDLE_MODELS="${SUITONE_BUNDLE_MODELS:-0}"
for arg in "$@"; do
  case "$arg" in
    --upload) UPLOAD=1 ;;
    --with-models) BUNDLE_MODELS=1 ;;
    --core) BUNDLE_MODELS=0 ;;
  esac
done

bold() { printf '\033[1m%s\033[0m\n' "$*"; }
info() { printf '  %s\n' "$*"; }
die() { printf '\033[31m错误：%s\033[0m\n' "$*" >&2; exit 1; }

bold "打包 随心 AI 修图 ${VERSION}（${ARCH}）"

[[ -x "${VENV}/bin/pyinstaller" ]] || die "缺少 pyinstaller：${VENV}/bin/pip install pyinstaller"
if [[ "${BUNDLE_MODELS}" == "1" ]]; then
  for d in segformer lama sr; do
    [[ -d "${ASSETS}/${d}" ]] || die "缺少模型目录 ${ASSETS}/${d}，先运行 script/install.sh 下载。"
  done
fi

# ── 1. 引擎打成独立可执行文件 ────────────────────────────────
bold "编译引擎（PyInstaller，约 1–2 分钟）"
# 用 onedir：onefile 每次启动都要解压 100 MB 以上，冷启动要十几秒，界面会先于引擎就绪。
# 仅在 venv 实际安装了 mediapipe 时才收集其二进制，避免缺失时打包中断。
MP_ARGS=()
if "${VENV}/bin/python" -c "import mediapipe" >/dev/null 2>&1; then
  MP_ARGS=(--hidden-import mediapipe.tasks.c --collect-binaries mediapipe)
fi
( cd "${ROOT}/engine" && "${VENV}/bin/pyinstaller" --noconfirm --onedir --name suitone-engine \
    --distpath "${PYI}/dist" --workpath "${PYI}/build" --specpath "${PYI}" \
    --hidden-import ai_recommendation --hidden-import analysis --hidden-import anthropic_provider \
    --hidden-import api_providers --hidden-import assistant --hidden-import cube_store \
    --hidden-import cull --hidden-import cull_v2 --hidden-import enhance --hidden-import export_output \
    --hidden-import geometry --hidden-import grade --hidden-import ideogram_edit --hidden-import image_edit \
    --hidden-import image_io --hidden-import info_bar --hidden-import inpaint --hidden-import jimeng_edit \
    --hidden-import layer_workflow --hidden-import lut --hidden-import masks_v2 --hidden-import match \
    --hidden-import model_manager --hidden-import nano_banana3 --hidden-import paths --hidden-import photo_live --hidden-import photo_live_render \
    --hidden-import photo_live_service --hidden-import photo_review --hidden-import portrait \
    --hidden-import portrait_studio --hidden-import preview_cache --hidden-import psd --hidden-import raw \
    --hidden-import recommendations --hidden-import render --hidden-import segmentation \
    --hidden-import smart --hidden-import style_guide --hidden-import suggestions --hidden-import tuning \
    --hidden-import vision --hidden-import xmp \
    "${MP_ARGS[@]+"${MP_ARGS[@]}"}" \
    service.py >"${BUILD_DIR}/pyinstaller.log" 2>&1 ) || { tail -n 40 "${BUILD_DIR}/pyinstaller.log" >&2; die "引擎编译失败。"; }
ENGINE_DIR="${PYI}/dist/suitone-engine"
[[ -x "${ENGINE_DIR}/suitone-engine" ]] || die "没有产出引擎可执行文件。"
info "引擎：$(du -sh "${ENGINE_DIR}" | cut -f1)"

# ── 2. 编译 App ─────────────────────────────────────────────
bold "编译 App"
bash "${ROOT}/script/build_and_run.sh" --build-only >/dev/null || die "App 编译失败。"

# ── 3. 组装包 ───────────────────────────────────────────────
bold "组装应用包"
mkdir -p "${STAGE}"
ditto "${ROOT}/dist/随心 AI 修图.app" "${STAGE}/${APP_NAME}.app"
BUNDLE="${STAGE}/${APP_NAME}.app"
RES="${BUNDLE}/Contents/Resources"
mkdir -p "${RES}/engine-bin" "${RES}/models"
mkdir -p "${RES}/ThirdPartyNotices"
cp "${ROOT}/docs/licenses/SegFormer-LICENSE.txt" "${RES}/ThirdPartyNotices/SegFormer-LICENSE.txt"
ditto "${ENGINE_DIR}" "${RES}/engine-bin"
chmod +x "${RES}/engine-bin/suitone-engine"
if [[ "${BUNDLE_MODELS}" == "1" ]]; then
  for d in segformer lama sr; do
    ditto "${ASSETS}/${d}" "${RES}/models/${d}"
  done
  if [[ -d "${ASSETS}/face" ]]; then
    ditto "${ASSETS}/face" "${RES}/models/face"
  fi
  info "打包模式：离线完整包（已内置 AI 模型）"
else
  info "打包模式：精简核心包（AI 模型首次按需下载至 ~/Library/Application Support/SuiTone/runtime）"
fi
swiftc -O -target "${ARCH}-apple-macos14.0" "${ROOT}/engine/vision_mask.swift" -o "${RES}/models/vision_mask" \
  || die "Vision 遮罩组件编译失败。"
info "模型目录：$(du -sh "${RES}/models" | cut -f1)"

# 发行包里不再指向本机源码目录，改由包内引擎和模型提供
/usr/libexec/PlistBuddy -c "Delete :PhotoEditProjectRoot" "${BUNDLE}/Contents/Info.plist" 2>/dev/null || true
/usr/libexec/PlistBuddy \
  -c "Set :CFBundleShortVersionString ${VERSION}" \
  -c "Set :CFBundleVersion ${VERSION}" \
  -c "Set :CFBundleIdentifier io.github.chenmozhe008.suitone" \
  "${BUNDLE}/Contents/Info.plist"
# 双击照片「打开方式」直接导入
/usr/libexec/PlistBuddy \
  -c "Add :CFBundleDocumentTypes array" \
  -c "Add :CFBundleDocumentTypes:0 dict" \
  -c "Add :CFBundleDocumentTypes:0:CFBundleTypeName string 图像" \
  -c "Add :CFBundleDocumentTypes:0:CFBundleTypeRole string Viewer" \
  -c "Add :CFBundleDocumentTypes:0:LSHandlerRank string Alternate" \
  -c "Add :CFBundleDocumentTypes:0:LSItemContentTypes array" \
  -c "Add :CFBundleDocumentTypes:0:LSItemContentTypes:0 string public.image" \
  "${BUNDLE}/Contents/Info.plist"

bold "签名（共用的固定证书，钥匙串授权更新后还在）"
if [[ "${SKIP_SIGN:-0}" == "1" ]]; then
  info "已跳过本机签名（由 CI 步骤签名并校验）"
else
  SIGN_SCRIPT="${RELEASE_SIGN_BIN:-$HOME/Coding/tools/mac-app-workflow/release-sign.sh}"
  "$SIGN_SCRIPT" "${BUNDLE}" "io.github.chenmozhe008.suitone" --deep 2>&1 | tail -1
  codesign --verify --strict "${BUNDLE}" || die "签名校验失败。"
fi

# ── 4. 打包 zip ─────────────────────────────────────────────
bold "压缩"
mkdir -p "${OUT}"
if [[ "${BUNDLE_MODELS}" == "1" ]]; then
  ZIP="${OUT}/SuiTone-${VERSION}-${ARCH}-full.zip"
else
  ZIP="${OUT}/SuiTone-${VERSION}-${ARCH}.zip"
fi
[[ ! -e "${ZIP}" ]] || die "安装包已存在，未覆盖：${ZIP}"
ditto -c -k --sequesterRsrc --keepParent "${BUNDLE}" "${ZIP}"
info "产物：${ZIP}（$(du -h "${ZIP}" | cut -f1)）"

if [[ "${UPLOAD}" == "1" ]]; then
  bold "创建 GitHub Release"
  gh release create "v${VERSION}" "${ZIP}" \
    --title "随心 AI 修图 ${VERSION}" \
    --notes-file "${ROOT}/tmp/release-notes.md" 2>&1 | tail -3
fi

bold "完成"
