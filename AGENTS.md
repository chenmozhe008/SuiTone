# 本机开发版安装

用户日常使用安装后的开发版。用户要求安装此项目开发版时，在确认构建和相关测试后，使用 `./script/build_and_run.sh --install-dev`；它会保留旧安装版并自动刷新已有 Dock 图标。应用正在运行时先保存并退出，不强制关闭。不要把正式版或项目中的临时构建误当作已安装开发版。

## 版本号规范

- 统一遵循顶层 `~/Coding/AGENTS.md` 的「应用版本号与开发版规范（SemVer 双轨制）」：对外正式版连续递增 `X.Y.Z`，本机开发版使用 `X.Y.Z-dev.N`（正式发版时去后缀汇总日志）。

## 正式发版方式

- **优先使用本机直接打包并上传**：更新 `VERSION` 与 `CHANGELOG.md`、创建中文发版提交与 `vX.Y.Z` 标签后，执行 `./script/package_release.sh`（默认精简核心包，如需离线完整包加 `--with-models`），再用 `gh release create vX.Y.Z tmp/release/SuiTone-X.Y.Z-arm64.zip --title "随心 AI 修图 X.Y.Z" --notes-file tmp/release-notes.md --latest` 发布。复用本机 Swift/Python 缓存与固定签名证书，约 1 分钟即可完成打包，避免 GitHub Actions `macos-26` 排队。
- `.github/workflows/release.yml` 仅作为云端备用打包通道（手动触发或本机环境不可用时使用）。

## 提交信息

- 所有 App 的 Git 提交说明（Message Content）只用中文：标题和正文均用中文，不另附英文翻译。版本号、产品名、文件名和必要的技术标识保留原样；GitHub 自动生成的合并提交除外。
- 普通提交用一句中文说明改了什么。需要正文时，补充范围、原因或验证结果，不重复标题。发版提交标题用「发布 x.y.z：要点」。
- GitHub Release 是另一份交付物：中文更新说明在前，可在其后附英文 What's New；安装包名、附件名和标签沿用各项目规范。这些不是 Git 提交说明的例外。
- 提交前核对新标题和正文；已公开的历史不为改措辞而重写或强推。
