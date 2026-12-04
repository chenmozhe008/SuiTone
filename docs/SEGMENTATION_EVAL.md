# 分区模型替换验收

2026-12-04 · Apple Silicon 本机。验证 PP-MobileSeg-Base 能否承担随心的场景分区，覆盖天空、水面、地景和人物。

## 模型来源与使用范围

- 评估了 PaddleSeg 的 PP-MobileSeg-Base ADE20K 150 类版本。上游配置固定在 `3c4db66de1d9d59d0628ed87590b6308a2f4aa2a`。转换作者在模型卡中列出官方权重来源，声明 ONNX 转换件采用 Apache-2.0，并提供数值对照。随心本次核对了下载文件的校验值，权重和转换链仍需在公司正式部署前确认。[PaddleSeg 上游配置](https://raw.githubusercontent.com/PaddlePaddle/PaddleSeg/3c4db66de1d9d59d0628ed87590b6308a2f4aa2a/configs/pp_mobileseg/pp_mobileseg_base_ade20k_512x512_80k.yml) · [ONNX 转换作者的模型卡](https://huggingface.co/srom5/pp-mobileseg-base-ade20k-onnx/tree/3d2263fef56e6e9ad46292c76df5bde354ff9261)
- ADE20K 网站对原始训练图像和标注适用不同条款，原图限非商业研究或教育。评估只下载了模型和类别表，使用本地已有样片，未使用 ADE20K 原图。[MIT CSAIL 数据条款](https://sceneparsing.csail.mit.edu/terms/) · [MIT 类别表](https://github.com/CSAILVision/semantic-segmentation-pytorch/blob/master/data/object150_info.csv)

## 同图对照

共 27 张，包含日落、夜景、雪山、雾景、海岸、人像、室内、合影和馆藏图。比较的是现用模型与候选模型的同图输出，覆盖率和交并比反映两者差异，没有像素级人工标注。相同的照片预处理和蒙版细化规则下，分区推理中位数为 **491.2 ms 和 67.7 ms**。计时覆盖分区输入处理和前向推理，完整预览还包括 Vision、渲染和文件写入。

| 区域 | 现用模型可用张数 | 候选可用张数 | 两者均可用张数 | 蒙版交并比中位数 |
| --- | ---: | ---: | ---: | ---: |
| 天空 | 14 | 14 | 13 | 0.969 |
| 水面 | 3 | 4 | 3 | 0.935 |
| 地景 | 16 | 14 | 14 | 0.830 |
| 人物 | 10 | 10 | 10 | 1.000 |

海岸、雪山和近景人像的蒙版大体重合。浓色日落漏掉一部分贴近地平线的天空，林间人物图选入较多枝梢背景，森林风景画的小块云被误认成水。人物在多数样片沿用 macOS Vision 的结果，人物交并比不能单独用来评估候选模型对人物的识别质量。

## 在随心里验收

- 隔离的模型目录只包含候选分区模型，健康检查通过。相同的本机对话指令完成补脸 15%、天空曝光 −15%。原生窗口显示两处微调入口，单次撤销同时恢复。导出的 1440 × 960 JPEG 带 sRGB 配置，原片校验值一致。
- 现用模型和候选模型分别通过 241 项 Python 测试。新增回归验证候选保留 128 × 128 分类概率，并与现用模型缓存区分。
- 实现使用 `PHOTO_EDIT_ASSETS` 指定隔离资源目录。将权重放在 `pp-mobileseg/model.onnx`，将类别表置于同目录 `config.json` 的 `id2label` 字段，使用从零开始的 150 类编号。目录里有原 `segformer` 时优先走现用模型。本次未改变开发版资源目录或安装包的默认模型。

对照图、成片、逐图计时及验收结果在外置盘 `SuiToneData/本机验收/分区模型替换验证 2026-12-04`。权重 SHA-256 为 `7ce5e6dd5ca4496bab5b995dc14b6c5218d48f75c0abbb5c90093473614c033f`。
