<div align="center">

<img src="docs/images/icon.png" width="96" alt="随心 AI 修图图标">

# 随心 AI 修图 · SuiTone

**像聊天一样修照片**

用自然语言调色、修图，让专业修图变得简单。

**[打开官网](https://suitone-studio.pages.dev/)** ｜ **[下载随心](https://suitone-studio.pages.dev/download/)** ｜ **[登记团队内测](https://suitone-studio.pages.dev/apply/)**

[![Release](https://img.shields.io/github/v/release/chenmozhe008/SuiTone?label=release&color=0A84FF)](https://github.com/chenmozhe008/SuiTone/releases/latest)
![Platform](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-555)
![License: MIT](https://img.shields.io/badge/license-MIT-blue)

</div>

适用于搭载 Apple 芯片的 Mac（macOS 14 及以上）。个人本机修图完全免费，无需登录。

[前往 Releases 下载最新版](https://github.com/chenmozhe008/SuiTone/releases/latest) · [官网下载与安装说明](https://suitone-studio.pages.dev/download/) · [安装说明](#安装)

<a href="docs/images/suitone-070-chat.jpg"><img src="docs/images/suitone-070-chat.jpg" alt="0.7.0 对话调色实机界面。压低日落高光，提亮雪山阴影，右侧可微调效果强度。" width="980"></a>

## 核心功能与优势

- **自然语言多轮对话调色**：用日常口语描述想法，支持「仅把脸提亮，背景不动」「刚才太暖了，退一半」等连续追调；多方案鼠标悬停即可在大图实时试看，点击才应用，并可直接展开滑块微调。
- **逆光与混光肤色保护**：多人逆光按面部与亮背景分别分配暗部提亮，减轻黄蓝混光与冷光暗脸偏青、偏粉，同时保护白衣、大屏与天空高光层次。
- **专业调整、顺滑裁切与高频快捷键**：三段式工作台（对话调色｜专业调整｜AI 改图），内置 70 余款悬停试看风格与曲线/混色/色轮/锐化/三维 LUT；裁切拖动旋转实时预览零闪烁，配备专业区域光标；支持 `Y` 对比、按住 `M` 看原图、`Z` 缩放、`⌘/` 快捷键速查与 `⌘C / ⌘V / ⌥⌘V` 智能复制粘贴调整。
- **智能选片与高效图集管理**：自动区分入选、待复核与排除，支持连拍横向对比、主体优先/全员检查切换、每页最多 6 张同屏复核与闭眼原片局部补查；支持静态 WebP 导入与大图集分批加载。
- **AI 改图与本机去杂物**：支持编号、圈选、涂画、箭头与文字标注局部修改；本机去杂物选区计算迅速，并在分区不可用时自动暂停防误抹。
- **高速导出与专业格式交接**：支持原生 macOS RAW 解码与常见 DNG、原尺寸与 JPEG 并发高速导出、16 位分层 PSD（含人像精修）及 RAW + XMP 交接至 Photoshop / Lightroom。
- **本地离线、保护原片、按需安装**：所有基础调色、选片与导出均在 Mac 本地完成，原片永不被覆盖；基础调色开箱即用，闭眼识别、智能分区、去杂物和放大等高阶 AI 组件可在「设置 → 修图组件」按需下载。

## 像聊天一样调色修图，细节也能接着调

「高光压一点，暗部提亮一点。」<br>
看完效果，接着说「把刚才的调整减半」或「只把脸再提亮，背景别动」。

用「原图」对比修图前后的变化，也可以直接展开滑杆微调参数。原片和调整记录分开保存，随时可撤销。

## 一句话修改整张照片，也可以圈选局部修改

可以直接描述整张照片想要的效果，也可以用编号、选区、涂画、箭头和文字标出要修改的位置。图中标了两个位置，分别写着「加一顶橙色帐篷」和「放两把折叠椅」。

<a href="docs/images/suitone-070-markup.jpg"><img src="docs/images/suitone-070-markup.jpg" alt="0.7.0 AI 改图实机界面。画布上的两个编号和输入框里的两个位置一一对应，黄色文字和箭头说明细节。" width="980"></a>

## 选好照片，把喜欢的风格用到整组

活动拍完，先从「智能选片」检查疑似闭眼、失焦或连拍重复的照片，支持最多 6 张同屏复核。调好一张，再把参数精确同步到所选照片。

## 个人版与团队内测

- **个人版（免费、免登录）**：全部本机修图核心能力——对话调色、专业调整、人像精修、智能选片、精确同步设置、本机去杂物、裁切与原尺寸无水印导出——直接下载安装包即可永久免费使用，无需注册或登录。
- **团队内测（免费申请开通）**：面向商业活动与摄影团队，额外提供**照片直播（边拍边修边交付）**与**按每张照片光线逐张智能批量调色**。

**团队内测开通流程（3 步）：**

1. **提交申请**：前往官网[申请团队内测](https://suitone-studio.pages.dev/apply/)填写资料并保存回执（可随时在[进度查询页](https://suitone-studio.pages.dev/status/)查看进度或撤回申请）。
2. **等待邮件通知**：审核通过后，系统会向你的申请邮箱发送获批通知邮件。
3. **应用内验证码激活**：无需重新下载安装包，直接在 Mac 端「随心 AI 修图」中点击「照片直播」或「批量调色」→「已有邀请？检查登录是否开放」，输入获批邮箱获取 6 位验证码登录即可开通。

<details>
<summary>查看图集和智能选片入口</summary>

<a href="docs/images/suitone-070-select.jpg"><img src="docs/images/suitone-070-select.jpg" alt="0.7.0 图集网格。上方有智能选片、显示全部和全选入口。" width="980"></a>

</details>

<details>
<summary>查看专业调整和风格预览</summary>

<a href="docs/images/suitone-070-adjust.jpg"><img src="docs/images/suitone-070-adjust.jpg" alt="0.7.0 专业调整。预览多种风格、拖动滑杆调节强度，再应用到其他照片。" width="980"></a>

</details>

## 在随心完成调色，在 Adobe 继续精修

- **Photoshop**　导出分层 PSD（含 16 位与人像精修），保留原片和调整效果，继续修局部细节。
- **Lightroom Classic 和 Camera Raw**　导出 RAW 副本和同名 XMP，继续调整兼容的参数。移除杂物和 AI 改图的画面变化请用 PSD 保留。

[查看示例照片与署名](https://suitone-studio.pages.dev/credits/)

> 个人本机调色、精确同步设置和原尺寸导出免费，无需登录，默认不加水印。在线 AI 看图或生成改图需自行配置服务，服务商可能收费。也可以用[系统听写](https://support.apple.com/zh-cn/guide/mac-help/mh40584/mac)语音输入调色要求。

## 更多工具

- **风格和精调**　在人像、风景、胶片、黑白等 70 余款风格中挑选，鼠标悬停即可大图试看，拖动滑杆决定效果强弱。精调时可用曲线、混色、色轮、锐化和三维 LUT。
- **人像精修**　给逆光下的脸补光，减轻肤色偏黄、油光或黑眼圈，改善混光偏色。合影里可以平衡不同人脸的明暗，随时对照原片或撤销。
- **标记和分层**　用点、框、画笔、箭头或文字说明要改的区域。可以在本机把主体和背景分开，配置对应的 Nano Banana 3 服务后还可拆成多个图层，分别移动或调色。
- **本地工具**　支持去杂物、抠图、降噪和放大。打开「设置 → 修图组件」可查看占用空间，按需下载或移除模型。已安装 Topaz Photo 时也能送去继续处理。
- **参考仿色与裁切导出**　可参考喜欢的样片仿色；裁切与自由旋转实时预览零闪烁；支持导出 JPEG、PNG、WebP 导入及三维 LUT（可供达芬奇等软件使用）。需要保留 AI 改图或移除杂物的结果时，请选分层 PSD。

### 如何用 AI 改图？

1. 打开右侧「AI 改图」。改整张照片时直接输入要求，改局部时先点选或圈出范围。
2. 写下具体的要求，例如「在海面上加一群海鸥」。需要参考图时，添加图片后输入 `@` 引用。
3. 核对所选服务、发送内容和费用，再点「生成新版本」。
4. 点缩略图对照新旧版本，原片会保留。

## 支持的 AI 服务

需要理解更复杂的调色要求时，可以用本机已经登录的命令行工具，或配置自己的 API 密钥，再开启看图。

| 类型 | 服务 | 说明 |
| --- | --- | --- |
| 本机账号 | Codex | 需自行安装并登录 Codex CLI，订阅与额度由 OpenAI 账户决定 |
| 本机账号 | Claude Code | 需自行安装并登录 Claude Code CLI |
| 本机账号 | WorkBuddy / CodeBuddy | 需安装并登录 CodeBuddy Code，当前接入固定使用 `glm-5v-turbo` |
| 自备 API | Claude | 原生接口 |
| 自备 API | OpenAI、Gemini、通义千问、豆包、DeepSeek、智谱、Kimi | 走 OpenAI 兼容层，设置里的「测试连接」可拉服务商的模型列表 |
| 自备 API | 自定义地址 | 任何 OpenAI 兼容的接口 |

**使用在线 AI 看图时**，请在「设置 → 对话调色」里做「看图测试」。仅通过「连接测试」不能确认模型能看图。本机基础调色无需配置在线服务。

### 账号、API 和费用怎么选

| 你有什么 | 在哪里配置 | 如何使用与计费 |
| --- | --- | --- |
| 已安装并登录 Codex CLI | 设置 → 对话调色 → Codex | 使用该 CLI 登录的账号；可用额度取决于账号和订阅，超额可能收费。仅安装 Codex 桌面应用不一定代表 CLI 已登录。 |
| 已安装并登录 Claude Code | 设置 → 对话调色 → Claude Code | 使用 Claude Code 登录方式对应的订阅额度或 API 账单；是否可用和费用以 Anthropic 账户为准。 |
| 已安装并登录 CodeBuddy Code | 设置 → 对话调色 → WorkBuddy / CodeBuddy | 使用命令行账号的额度；当前接入固定使用 `glm-5v-turbo`。WorkBuddy 桌面版登录不等于命令行已安装并登录。 |
| 各家模型的 API 密钥 | 设置 → 对话调色 → 选择服务 | 自行填写密钥并选择支持看图的模型，服务商可能按用量收费。Claude API 与 Claude Code 账号是不同的配置方式。 |
| 即梦（火山方舟）或 Gemini 出图 API | 设置 → AI 改图 | 用于生成或修改画面，单独配置，与上面的对话调色配置分开；费用和额度以服务商控制台为准。 |

订阅账号能否直接使用、是否有免费额度以及费用会变化，请以 [Codex 账号说明](https://help.openai.com/en/articles/11369540-using-codex-with-your-chatgpt-plan)、[Claude Code 设置说明](https://docs.anthropic.com/en/docs/claude-code/getting-started) 和各服务商实际账单为准。API 密钥保存在本机当前用户专属的凭据文件。使用在线对话看图时会向所选服务发送照片预览及所选参考图。

### AI 改图能带几张参考图

生成新画面时除了照片本身，还可以带参考图（姿势、风格、物品）。张数按服务商官方文档来，应用里会按你选的模型显示还能加几张，超出就加不上去：

| 服务 | 模型 | 一次请求最多图片数（含原图） |
| --- | --- | --- |
| 即梦（火山方舟） | Seedream 5.0 pro / 5.0 flash | 10 张 |
| 即梦（火山方舟） | Seedream 5.0 lite / 4.5 / 4.0 | 14 张 |
| Gemini | gemini-2.5-flash-image | 3 张 |
| Gemini | Nano Banana 2.1 / Gemini 3 Pro Image | 14 张 |
| Ideogram | Ideogram 4.6 / 4.5 | 5 张（原图和最多 4 张参考图；带选区蒙版时最多 3 张参考图） |

数字来自[火山方舟图片生成 API](https://www.volcengine.com/docs/82379/1541523)、Gemini 的模型规格和 [Ideogram Precise Edit 文档](https://developer.ideogram.ai/api-reference/images/precise-edit/ideogram-4-6)。

## 系统要求

- 系统要求为 macOS 14 或更新版本。
- Apple 芯片（M1 及更新）。当前安装包仅支持 Apple 芯片，尚未提供 Intel 安装包。
- 正式版安装包约 100 MB，自带修图引擎。基础调色无需另装组件。
- 下载安装包、修图组件和使用在线 AI 服务时需要联网。离线工作前，请先装好所需组件。

## 安装

### 方式一　下载安装包（推荐）

1. [前往 Releases 下载最新版](https://github.com/chenmozhe008/SuiTone/releases/latest)（或查看[官网下载与安装说明](https://suitone-studio.pages.dev/download/)，历史版本见 [Releases](https://github.com/chenmozhe008/SuiTone/releases)）。
   国内下载慢？复制一句话给 Codex、WorkBuddy 等 Agent 助手自动安装：
   > 帮我下载并安装最新版「随心 AI 修图」Mac 版（仓库 chenmozhe008/SuiTone 的 latest release，国内如 GitHub 下载慢请自动切换可用镜像加速下载、校验后安装到应用程序）。
2. 双击 ZIP 解压，把「随心 AI 修图」拖到「应用程序」文件夹即可使用。
3. 首次打开若 macOS 提示「无法验证」，点「完成」，再到「系统设置 → 隐私与安全性」点「仍要打开」即可。

安装包自带修图引擎，无需安装 Python 或手动编译。识别闭眼、智能分区、去杂物和画质放大需要相应组件，可在「设置 → 修图组件」按需下载，中断后可以重试。

### 方式二　让 AI 助手帮你装

用 Claude Code、Codex、WorkBuddy 这类助手时，把下面这段发给它：

> 请帮我确认这台 Mac 是否符合随心 AI 修图的系统要求，然后从 [GitHub 正式发布页](https://github.com/chenmozhe008/SuiTone/releases/latest) 下载最新 Apple 芯片版 ZIP，解压后把应用拖入「应用程序」。如果系统弹出安全提示，请停下来告诉我。保留已有的照片、图集和调整记录。

<details>
<summary>给 AI 助手的说明</summary>

- 安装包自带引擎。可选模型通过「设置 → 修图组件」管理，无需直接修改应用包。
- `~/Library/Application Support/SuiTone` 包含图集和调整记录。升级或卸载前请保留。
- 验证：`codesign --verify --strict "/Applications/随心 AI 修图.app"`，`pgrep -x SuiTone` 有输出。

</details>

### 方式三　从公开源码构建（开发者）

> 说明：本仓库以 MIT 许可公开的是 0.6.0 源码（无法据此重建 0.7.x 及之后版本的安装包，团队服务代码未公开）。日常使用请直接采用方式一安装最新版。

```bash
git clone https://github.com/chenmozhe008/SuiTone.git
cd SuiTone
./script/install.sh --src "$PWD"          # 建环境、下模型、编译、安装

./script/build_and_run.sh --build-only    # 只编译到 dist/随心 AI 修图.app
./script/build_and_run.sh --verify        # 编译、启动并确认进程存活
./script/test.sh                          # Swift 与 Python 测试
./script/package_release.sh               # 打自包含发行包（需 pyinstaller 与模型）
```

引擎是纯 Python，可以单独调用。命令行入口见 `engine/cli.py`，模块说明和模型下载地址见 [`engine/README.md`](engine/README.md)。

## 首次使用

1. 启动应用，在首页点「导入照片或文件夹」，或把照片直接拖进窗口；导入时不会自动改照片。
2. 右侧三栏依次为「对话调色｜专业调整｜AI 改图」：在「专业调整」里先试风格，鼠标悬停即可在大图预览，滑块决定强度；按 `Y` 或顶部「原图 / 对比」随时对照前后效果。
3. 想用文字调色，切到「对话调色」，输入「画面暖一点，人脸亮一点」。需要在线 AI 看图时，到「设置 → 对话调色」选择已登录的命令行账号，或填写 API 密钥并完成「看图测试」。
4. 要换背景、加东西或拆图层，切到「AI 改图」：在「设置 → AI 改图」配置即梦（火山方舟）、Gemini 或 Ideogram 出图服务；直接在图上点选或圈出位置（不画就是改整张），写句要求，确认发送内容和费用后点「生成新版本」。
5. 完成后点右上角「导出」保存成新照片；软件也会自动保存调整记录，方便随时继续修改。

| 快捷键 | 作用 |
| --- | --- |
| ⌘O | 导入照片 |
| ⇧⌘R | 添加仿色样片 |
| ⌘, | 打开设置 |
| ⌘/ | 打开快捷键速查 |
| ⌘Z / ⇧⌘Z | 撤销 / 重做 |
| Y | 切换并排对比 |
| 按住 M | 临时查看原图 |
| \ | 切换前后效果 |
| Z | 缩放画布 |
| ⌘C / ⌘V | 复制调色 / 一步粘贴调色（外部图片则导入原片） |
| ⌥⌘V / ⇧⌘V | 选择性粘贴调整（按模块勾选） |
| ⌘K | 保存快照 |
| ⌘S | 保存调整记录 |
| ⇧⌘E | 导出照片 |
| ⌘R | 打开「移除杂物」 |
| ⌘A | 选中全部照片 |

想批量修多张照片时，可以在主界面大图网格里直接点左上角小圆圈勾选，或者按住 Command 在底部照片条里多选，之后的风格、精确同步和导出都会作用到所选照片。

## 数据与隐私

- **照片默认不出本机**：调色、人像微调、去杂物、抠图、挑片和放大全都在你的 Mac 上完成，不会偷偷上传照片。
- **只在你同意后发送**：在线对话看图会发送照片预览及所选参考图；生成改图会向所选服务发送当前照片、修改要求及所选参考图。请先核对发送内容和服务商。
- **密钥存在本机专属文件里**：API 密钥保存在仅当前用户可读的本地凭据文件（`~/Library/Application Support/SuiTone/credentials.json`，权限 `0600`）中，不会写入普通配置或导出的照片里。
- **文件位置**：正式版安装包自带引擎。图集、调整记录和下载的组件保存在 `~/Library/Application Support/SuiTone`，成品照片导出到你指定的文件夹。
- **联网**：安装或下载可选模型、检查软件更新、使用在线服务时会访问网络。

## 目前的能力边界

这些是实测出来的情况，提前说清楚，方便你放心使用：

- **4 倍放大**在手机远景上可能会有点涂抹感，适合应急放大，不建议直接替代高清原片。
- **人像精修**采用双频分离保纹理与自然柔和的五官比例微调（人脸补光、肤色去黄、淡化小红点、合影暗脸均衡，以及十项本机细节与轻微塑形），全部为无损实时参数，不会过度磨皮成「假脸」。
- **导出的调色预设（LUT）只记录颜色变化**：像「只把天空变蓝、不动水面」或脸部塑形这类空间/区域改动，导不出到通用 LUT 文件里，但导出成照片时会全分辨率完整保留。
- **细小物体去杂物**：特别细或和背景颜色接近的东西，建议用方框/画笔多涂一点点边缘，效果更自然。
- **自动区域识别**：动手前请核对选区高亮，可手动补选或擦除。修补时若无法识别要保留的区域，随心会暂停并提示重新选择或改用画笔。
- **处理速度**：日常拖动滑块预览很快很跟手；导出大图或去杂物时（M 系列芯片）通常几秒钟完成一张。

## 常见问题

**第一次打开提示「无法验证开发者」？**
点「完成」，再到「系统设置 → 隐私与安全性」里找到「随心 AI 修图」点「仍要打开」即可。如有疑问，欢迎到 [Issues](https://github.com/chenmozhe008/SuiTone/issues) 反馈。

**模型下载中断了怎么办？**
在「设置 → 修图组件」里单独重试所需的模型即可。普通调色无需下载组件，闭眼识别、智能分区、去杂物和画质放大可按需下载。

**设置里没有我的本机账号？**
确认对应的 CLI 已经安装，并且能在终端里启动。装好后重新打开应用。「已安装」不等于「已登录」。

**WorkBuddy 已经登录了，为什么对话还是不能用？**
安装 WorkBuddy 桌面版不代表 CodeBuddy 命令行已经登录。需要单独安装 CodeBuddy Code 并用同一账号登录。

**导入照片会自动变吗？**
不会。只有你主动点风格、拖滑块或确认 AI 操作后，照片才会变。

**改坏了怎么办？**
每次操作都是独立版本，⌘Z 撤销，或者点历史记录退回任意一步。原图始终没有被修改。

**怎么卸载？**
退出应用后，把「应用程序」里的「随心 AI 修图」移到废纸篓。请先保留 `~/Library/Application Support/SuiTone`，里面有图集和调整记录。

## 反馈

- [GitHub Issues](https://github.com/chenmozhe008/SuiTone/issues)
- 应用内「关于 → 反馈」也可直接打开 GitHub Issues 并复制版本信息

报问题时请附上系统版本、芯片、应用版本（左下角可见）和复现步骤。反馈里不要贴 API 密钥。

最新版完整更新内容见 [Releases 版本说明](https://github.com/chenmozhe008/SuiTone/releases/latest)。

## 第三方组件

随心支持常见相机 RAW 与 DNG 格式，建议保留原片。应用及公开源码使用以下开源项目与模型：

- [ONNX Runtime](https://onnxruntime.ai)（MIT）：本机推理
- [SegFormer](https://github.com/NVlabs/SegFormer)（ADE20K 分区模型）：水、天空、人物等区域识别
- [LaMa](https://github.com/advimman/lama)（Apache-2.0）：去杂物修补
- [Swin2SR](https://github.com/mv-lab/swin2sr)（Apache-2.0）：2 倍 / 4 倍放大
- [MediaPipe](https://github.com/google-ai-edge/mediapipe)（Apache-2.0）：高精度人脸网格定位，用于自然人脸补光、五官精修与轻微塑形
- [OpenCV](https://opencv.org)、[Pillow](https://python-pillow.org)、[NumPy](https://numpy.org)：图像读写与处理

模型不放在源码仓库中，应用内可在「设置 → 修图组件」按需下载，各模型适用其上游许可证。

## 许可证

本仓库公开的源码以 [MIT](LICENSE) 发布，© 沉默者之二。
