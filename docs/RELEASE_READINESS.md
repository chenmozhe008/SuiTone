# 随心调色发行准备

## 2026-12-04 基线

- 本机开发版通过项目目录启动。Apple Silicon 独立候选包由 `script/package_release.sh` 组装，使用包内引擎及模型，移除 `PhotoEditProjectRoot`。
- 0.4.86 候选包解压后能启动引擎并调整天空，人脸补光因缺少 MediaPipe 的动态库未生效。0.4.87 打包修复同时收集动态库和用于查找它的资源包。
- 0.4.87 已从 ZIP 解压并在独立测试目录运行包内引擎。引擎读到 34 款风格，人脸补光 15%、天空曝光 −15% 均生效，成功导出带 ICC 的 1440 × 960 JPEG。Ricoh GR III DNG 加 XMP 也成功导出，RAW 副本与原片校验值相同。记录见 `SuiToneData/本机验收/0.4.86 独立安装.02eU0M/0.4.87 修复后/独立运行/包内引擎验收.json`。
- 0.4.87 的原生窗口也从本机临时目录导入样片并完成组合调色。调色卡显示人脸 15%、天空 −15%，随后从原生导出窗口写出 1440 × 960 sRGB JPEG。通过启动参数导入外置盘文件时，macOS 系统日志确认应用在等待可移动卷访问授权。随后通过「添加照片」的系统选图窗口选择同一外置盘样片，成功导入并将外置盘原路径写入临时图集。正常选图入口验收通过。
- 0.4.87 解压后的候选应用通过内部组件签名完整性检查。macOS 预分发检查仍报告缺少公证票据。本机可见的签名身份中没有 Developer ID Application。[Apple 分发签名说明](https://developer.apple.com/developer-id/)
- 分区模型仍是公司日常部署前的关键依赖。隔离测试在移除 SegFormer 后复现预览失败。临时模拟未分类蒙版时，原生 Vision 和人脸模型可以继续补光、调整全局曝光并渲染全尺寸，但天空自动调整没有可用选区。[NVIDIA SegFormer 许可](https://github.com/NVlabs/SegFormer/blob/master/LICENSE)
- PP-MobileSeg 候选接入了隔离验证路径，包含 27 张同图蒙版对照、原生窗口调色和导出、两套模型的回归。公司正式部署仍需核对具体权重的授权链，并复审复杂天空与地景。[分区模型替换验收](SEGMENTATION_EVAL.md)

## 2026-10-30 历史验证

- 已在临时目录打包独立引擎（PyInstaller）；隔离工作目录中验证了服务启动、34 款风格、公开样片导入和预览。
- 临时应用候选包使用包内引擎，移除项目路径配置后在本机独立窗口导入公开样片成功；仍使用这台电脑已有模型和系统环境，尚未在干净机器验收，不应发布为安装包。
- 机器当前只有 Apple Development 签名，未发现 Developer ID 签名；候选包为临时签名，未进行公证。
- 模型文件没有随候选包打入；SegFormer 权重的适用和再分发授权仍需明确。模型缺失的首次启动、下载安装流程和多架构尚未完成。

## 必须解决

1. **分区模型授权**：当前 ONNX 仓库声明其基础模型是 NVIDIA SegFormer B2。NVIDIA 的 [SegFormer 源码许可证](https://github.com/NVlabs/SegFormer/blob/master/LICENSE) 第 3.3 条限定非商业研究或评估用途；[上游模型页](https://huggingface.co/nvidia/segformer-b2-finetuned-ade-512-512)只标注 `other`，没有给出明确的权重商业授权。不能根据转换仓库的存在认定权重可商用。发行前取得权利人明确授权，或更换权利链清楚的模型，并重验天空、水、人物、土地及物体选区。
2. **运行环境**　独立候选包已经包含 Python 运行时和嵌套组件。仍需在没有开发环境的另一台 Mac 上验证下载后首次打开、导入和导出，另验旧版升级保留现有图集。
3. **分发签名与公证**：本机开发构建用 Apple Development 签名；对外分发还需适用的 Developer ID、嵌套代码签名、加固运行时、公证及干净机器验证。当前构建成功不等于完成这些步骤。
4. **模型与依赖随包或下载**：确定各文件来源、版本、校验和、许可证与告知文件；模型下载和存储位置应对用户明确。必须验证缺失、损坏、下载中断及重试，不能依赖开发机已有缓存。
5. **最终验收**：阶段 2 固定案例原有未通过记录仍保留；真实对话、参考匹配、修复、RAW、导出和首次启动需在最终分发构建上验证。不能将单元测试或本机开发包构建视为视觉验收和发行验收。

## 其他模型的已查证据

- [Carve LaMa ONNX](https://huggingface.co/Carve/LaMa-ONNX) 标注 Apache-2.0，称其为原始 big-lama 的转换；[上游 LaMa 仓库](https://github.com/advimman/lama/blob/main/LICENSE)采用 Apache-2.0。分发前仍应固定具体文件版本并随包提供适用许可与声明。
- [Swin2SR 官方项目](https://github.com/mv-lab/swin2sr)及其 [2 倍](https://huggingface.co/caidas/swin2SR-classical-sr-x2-64)、[4 倍](https://huggingface.co/caidas/swin2SR-realworld-sr-x4-64-bsrgan-psnr)模型页标注 Apache-2.0；现用的是转换版，需固定版本并核对转换来源和附带许可。
- 第三方模型卡上的许可标签不能自动解决其训练数据、基础权重和转换过程的权利问题。替代方案必须覆盖本产品所需类别，且实际验证遮罩质量与速度。
