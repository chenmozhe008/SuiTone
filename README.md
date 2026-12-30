<div align="center">

<img src="docs/images/icon.png" width="96" alt="随心 AI 修图图标">

# 随心 AI 修图 · SuiTone

**像聊天一样修照片**

用自然语言调色、修图，让专业修图变得简单。

**[打开官网](https://suitone-studio.pages.dev/)** ｜ **[下载随心](https://suitone-studio.pages.dev/download/)** ｜ **[登记团队内测](https://suitone-studio.pages.dev/apply/)**

![Version](https://img.shields.io/badge/release-v0.6.0-0A84FF)
![Platform](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-555)
![License: MIT](https://img.shields.io/badge/license-MIT-blue)

</div>

**当前公开版为 0.6.0**，适用于搭载 Apple 芯片的 Mac，要求 macOS 14 或更新版本。

[从 GitHub 下载 0.6.0（ZIP · 91.2 MB）](https://github.com/chenmozhe008/SuiTone/releases/download/v0.6.0/SuiTone-0.6.0-arm64.zip) · [安装说明](#安装) · [版本说明](https://github.com/chenmozhe008/SuiTone/releases/tag/v0.6.0)

以下为 **0.7.0 界面预览**，新版正在准备中。

<a href="docs/images/suitone-070-chat.jpg"><img src="docs/images/suitone-070-chat.jpg" alt="0.7.0 对话调色实机界面。压低日落高光，提亮雪山阴影，右侧可微调效果强度。" width="980"></a>

## 像聊天一样调色修图，细节也能接着调

「高光压一点，暗部提亮一点。」<br>
看完效果，接着说「把刚才的调整减半」。

用「原图」对比修图前后的变化。觉得天空太亮，或人脸还在阴影里，可以接着输入要求，也可以拖动滑杆调整。原片和调整记录分开保存。

## 一句话修改整张照片，也可以圈选局部修改

可以直接描述整张照片想要的效果，也可以标出要修改的位置。图中标了两个位置，分别写着「加一顶橙色帐篷」和「放两把折叠椅」。

<a href="docs/images/suitone-070-markup.jpg"><img src="docs/images/suitone-070-markup.jpg" alt="0.7.0 AI 改图实机界面。画布上的两个编号和输入框里的两个位置一一对应，黄色文字和箭头说明细节。" width="980"></a>

## 选好照片，把喜欢的风格用到整组

活动拍完，先从「智能选片」检查可能闭眼、失焦或重复的照片。选好要留下的照片，调好一张，再把调整用到同组照片。用「照片直播」时，可先试修一张，再让后续收到的照片按预设调色。

> 个人和团队都可以[登记内测](https://suitone-studio.pages.dev/apply/)。请保存回执，用于[查询进度或撤回申请](https://suitone-studio.pages.dev/status/)。目前仅开放登记，使用团队功能还需等待审核和开通。
>
> 0.7.0 的智能整组调色和照片直播需要团队资格。正在用 0.6.0 做照片直播时，请先完成本场交付。

<details>
<summary>查看图集和智能选片入口</summary>

<a href="docs/images/suitone-070-select.jpg"><img src="docs/images/suitone-070-select.jpg" alt="0.7.0 图集网格。上方有智能选片、显示全部和全选入口。" width="980"></a>

</details>

<details>
<summary>查看专业调整和风格预览</summary>

<a href="docs/images/suitone-070-adjust.jpg"><img src="docs/images/suitone-070-adjust.jpg" alt="0.7.0 专业调整。预览多种风格、拖动滑杆调节强度，再应用到其他照片。" width="980"></a>

</details>

## 在随心完成调色，在 Adobe 继续精修

- **Photoshop**　导出分层 PSD，保留原片和调整效果，继续修局部细节。
- **Lightroom Classic 和 Camera Raw**　导出 RAW 副本和同名 XMP，继续调整兼容的参数。移除杂物和 AI 改图的画面变化请用 PSD 保留。

[查看示例照片与署名](https://suitone-studio.pages.dev/credits/) · [查看 0.6.0 的界面和说明](https://github.com/chenmozhe008/SuiTone/tree/d11f95004760c2da1caeb30ef7ecd92cd72e309f#060-界面一览)

> 个人本机调色和导出无需登录。部分模型需要在「设置 → 本地模型」里下载。使用外部 AI 改图前，请确认要发送的图片和要求，服务商可能收费。也可以用[系统听写](https://support.apple.com/zh-cn/guide/mac-help/mh40584/mac)输入要求。

## 更多工具

- **风格和精调**　在人像、风景、胶片、黑白等 70 款风格中挑选，拖动滑杆决定效果强弱。精调时可用曲线、混色、色轮、锐化和三维 LUT。
- **人像精修**　给逆光下的脸补光，减轻肤色偏黄、油光或黑眼圈。合影里可以平衡不同人脸的明暗，随时对照原片或撤销。
- **标记和分层**　用点、框、画笔、箭头或文字说明要改的区域。可以在本机把主体和背景分开，配置对应的 Nano Banana 3 服务后还可拆成多个图层，分别移动或调色。
- **本地工具**　支持去杂物、抠图、降噪和放大。打开「设置 → 本地模型」可查看占用空间，按需下载或移除模型。已安装 Topaz Photo 时也能送去继续处理。
- **参考仿色和导出**　可以参考喜欢的样片调色，裁切、拉直、旋转后导出 JPEG 或 PNG。导出 LUT 可供达芬奇等软件使用。需要保留 AI 改图或移除杂物的结果时，请选分层 PSD，XMP 无法记录这些内容。

### 如何用 AI 改图？

1. 打开「AI 改图」。改整张照片时直接输入要求，改局部时先点选或圈出范围。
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

**一个提醒**：连接成功不代表模型能看图。设置里「连接测试」和「看图测试」是两回事，只有后者通过，对话才真的能修图。

### 账号、API 和费用怎么选

| 你有什么 | 在哪里配置 | 如何使用与计费 |
| --- | --- | --- |
| 已安装并登录 Codex CLI | 设置 → 对话和看图 → Codex | 使用该 CLI 登录的账号；可用额度取决于账号和订阅，超额可能收费。仅安装 Codex 桌面应用不一定代表 CLI 已登录。 |
| 已安装并登录 Claude Code | 设置 → 对话和看图 → Claude Code | 使用 Claude Code 登录方式对应的订阅额度或 API 账单；是否可用和费用以 Anthropic 账户为准。 |
| 已安装并登录 CodeBuddy Code | 设置 → 对话和看图 → WorkBuddy / CodeBuddy | 使用命令行账号的额度；当前接入固定使用 `glm-5v-turbo`。WorkBuddy 桌面版登录不等于命令行已安装并登录。 |
| 各家模型的 API 密钥 | 设置 → 对话和看图 → 选择服务 | 自行填写密钥并选择支持看图的模型，服务商可能按用量收费。Claude API 与 Claude Code 账号是不同的配置方式。 |
| 即梦（火山方舟）或 Gemini 出图 API | 设置 → AI 改图 | 用于生成或修改画面，单独配置，与上面的对话调色配置分开；费用和额度以服务商控制台为准。 |

订阅账号能否直接使用、是否有免费额度以及费用会变化，请以 [Codex 账号说明](https://help.openai.com/en/articles/11369540-using-codex-with-your-chatgpt-plan)、[Claude Code 设置说明](https://docs.anthropic.com/en/docs/claude-code/getting-started) 和各服务商实际账单为准。API 密钥保存在本机当前用户专属的凭据文件；使用联网 AI 时会向所选服务发送照片预览及所选参考图。

### AI 改图能带几张参考图

生成新画面时除了照片本身，还可以带参考图（姿势、风格、物品）。张数按服务商官方文档来，应用里会按你选的模型显示还能加几张，超出就加不上去：

| 服务 | 模型 | 一次请求最多图片数（含原图） |
| --- | --- | --- |
| 即梦（火山方舟） | Seedream 5.0 pro / 5.0 flash | 10 张 |
| 即梦（火山方舟） | Seedream 5.0 lite / 4.5 / 4.0 | 14 张 |
| Gemini | gemini-2.5-flash-image | 3 张 |
| Gemini | Nano Banana 2.1 / Gemini 3 Pro Image | 14 张 |
| Ideogram | Ideogram 4.6 / 4.5 | 5 张（原图和最多 4 张参考图；带选区蒙版时最多 3 张参考图） |

数字来自[火山方舟图片生成 API](https://www.volcengine.com/docs/82379/1541523)、Gemini 的模型规格和 [Ideogram Precise Edit 文档](https://developer.ideogram.ai/api-reference/images/precise-edit/ideogram-4-6)，改代码时按官方文档更新，不要自行放宽。

## 系统要求

- 系统要求为 macOS 14 或更新版本。
- Apple 芯片（M1 及更新）。当前安装包仅支持 Apple 芯片，尚未提供 Intel 安装包
- 0.6.0 安装包为 91.2 MB，解压后约 250 MB。分区识别、去杂物和放大等本机模型可按需下载，全部约 420 MB。
- 首次下载安装包和模型时需要联网。日常调色、人像精修、筛片和导出可在本机完成。在线 AI 服务和照片直播工具的云端上传需要联网。

## 安装

### 方式一　下载安装包（推荐）

1. [从 GitHub 下载 0.6.0](https://github.com/chenmozhe008/SuiTone/releases/download/v0.6.0/SuiTone-0.6.0-arm64.zip)，双击解压 `SuiTone-0.6.0-arm64.zip`。其他版本请查看 [Releases](https://github.com/chenmozhe008/SuiTone/releases)。
2. 把「随心 AI 修图」拖到「应用程序」文件夹。
3. 0.6.0 尚未经过 Apple 公证。如果系统提示无法验证开发者，请暂停安装，核对来源和[版本说明](https://github.com/chenmozhe008/SuiTone/releases/tag/v0.6.0)。

<details>
<summary>核对 0.6.0 安装包的 SHA-256</summary>

`656e8284f7218aadab63ade0edc031933f3c323837af1ff9b2a026d1cf7dc892`

</details>

安装包自带修图引擎，无需安装 Python 或手动编译。需要移除杂物或放大照片时，可在「设置 → 本地模型」里下载对应模型。

应用可以检查更新并打开 GitHub 下载页。0.6.0 需要手动更新。正在拍摄活动时，建议先完成本场交付，备份图集和收片记录后再升级。

### 方式二　一行命令（自己跟进代码）

打开「终端」，粘贴下面这行回车：

```bash
curl -fsSL https://raw.githubusercontent.com/chenmozhe008/SuiTone/master/script/install.sh | bash
```

脚本会自动完成这些事，并打开应用：

1. 检查系统版本、芯片和 Xcode 命令行工具（缺命令行工具时先运行 `xcode-select --install`）
2. 找 Python 3.10 以上版本，没有就用 Homebrew 装一个
3. 把源码放到 `~/SuiTone`，建好虚拟环境并安装依赖
4. 下载 AI 模型（约 420 MB）
5. 编译应用，安装到「应用程序」文件夹

第一次大约 5–15 分钟，取决于网速。再次运行同一个命令就是更新。这条路适合想自己改代码的人；只是想用的话，装方式一的包就可以。

仅准备环境、暂不下载模型（缺少模型时，调色预览、分区、去杂物、放大及导出可能不可用）：

```bash
curl -fsSL https://raw.githubusercontent.com/chenmozhe008/SuiTone/master/script/install.sh | bash -s -- --no-models
```

国内网络下载模型慢，可以先设代理：

```bash
export https_proxy=http://127.0.0.1:7897
curl -fsSL https://raw.githubusercontent.com/chenmozhe008/SuiTone/master/script/install.sh | bash
```

默认装到「应用程序」。想装到别处用 `--prefix <目录>`，想指定源码目录用 `--src <目录>`。

如果上面那行拉不到脚本（GitHub 国内访问受限），改成先克隆再本地执行，效果一样：

```bash
git clone https://github.com/chenmozhe008/SuiTone.git ~/SuiTone
bash ~/SuiTone/script/install.sh
```

### 方式三　让 AI 助手帮你装

用 Claude Code、Codex、WorkBuddy 这类助手时，把下面这段发给它：

> 请帮我确认这台 Mac 是否符合随心 AI 修图的系统要求，从 [GitHub 正式发布页](https://github.com/chenmozhe008/SuiTone/releases/latest) 核对版本、文件和来源，下载 Apple 芯片版 ZIP。解压后把应用拖入「应用程序」。如果系统发出安全提示，请停下来告诉我。保留已有的照片、图集和调整记录。

<details>
<summary>给 AI 助手的说明</summary>

- 安装包自带引擎。可选模型通过「设置 → 本地模型」管理，无需直接修改应用包。
- 当前 0.6.0 使用临时签名，尚未经过 Apple 公证。遇到安全提示时请先暂停，核对文件来源。
- `~/Library/Application Support/SuiTone` 包含图集和调整记录。升级或卸载前请先备份，默认保留。
- 如果用户想改代码，改用源码方式：`script/install.sh`（虚拟环境 `~/Library/Application Support/SuiTone/runtime/venv`，模型 `~/Library/Application Support/SuiTone/runtime/{segformer,lama,sr}`）
- 验证：`codesign --verify --strict "/Applications/随心 AI 修图.app"`，`pgrep -x SuiTone` 有输出

</details>

### 方式四　从源码构建（开发者）

```bash
git clone https://github.com/chenmozhe008/SuiTone.git
cd SuiTone
./script/install.sh --src "$PWD"          # 建环境、下模型、编译、安装

./script/build_and_run.sh --build-only    # 只编译到 dist/随心 AI 修图.app
./script/build_and_run.sh --verify        # 编译、启动并确认进程存活
./script/test.sh                          # Swift 与 Python 测试
./script/package_release.sh               # 打自包含发行包（需 pyinstaller 与模型）
```

引擎是纯 Python，可以单独调用。命令行入口见 `engine/cli.py`，模块说明和模型下载地址见 [`engine/README.md`](engine/README.md)。发行包里引擎用 PyInstaller 打包成独立可执行文件，模型随包分发，运行时通过 `PHOTO_EDIT_ASSETS` 指定资源目录。

## 首次使用

1. 启动应用，在首页点「导入照片或文件夹」，或把照片直接拖进窗口；导入时不会自动改照片。
2. 右侧「调整」里先试风格：点缩略图即可预览，滑块决定强度；顶部工具栏「原图 / 对比」按钮随时可以对比前后效果。
3. 想用文字调色，切到「对话」：在「设置 → 对话和看图」选择已登录的命令行账号，或填写 API 密钥并选支持看图的模型。先做「看图测试」，同意发送预览后输入「画面暖一点，人脸亮一点」；看到建议后点一下就能应用。
4. 要换背景、加东西或拆图层，切到右侧「AI 改图」：在「设置 → AI 改图」配置即梦（火山方舟）、Gemini 或 Ideogram 出图服务；直接在图上点选或圈出位置（不画就是改整张），写句要求，确认发送内容和费用后点「生成新版本」。
5. 完成后点右上角「导出」保存成新照片；想以后接着修，软件也会自动保存你的调整记录。

| 快捷键 | 作用 |
| --- | --- |
| ⌘O | 导入照片 |
| ⇧⌘R | 添加仿色样片 |
| ⌘, | 打开设置 |
| ⌘Z / ⇧⌘Z | 撤销 / 重做 |
| \ | 切换查看原图 |
| ⌘K | 保存快照 |
| ⌘S | 保存调整记录 |
| ⇧⌘E | 导出照片 |
| ⌘R | 打开「移除杂物」 |
| ⌘A | 选中全部照片 |

想批量修多张照片时，可以在主界面大图网格里直接点左上角小圆圈勾选，或者按住 Command 在底部照片条里多选，之后的风格、同步和导出都会作用到所选照片。

## 数据与隐私

- **照片默认不出本机**：调色、人像微调、去杂物、抠图、挑片和放大全都在你的 Mac 上完成，不会偷偷上传照片。
- **只在你同意后发送**：使用在线对话或 AI 改图时，第一次会明确提示要发送什么内容给哪家服务，你点同意后才会发，而且发送的是压缩后的预览图。
- **密钥存在本机专属文件里**：API 密钥保存在仅当前用户可读的本地凭据文件（`~/Library/Application Support/SuiTone/credentials.json`，权限 `0600`）中，不会写入普通配置或导出的照片里。
- **文件位置**：你的图集、调整记录、修图引擎和本地模型统一存放在 `~/Library/Application Support/SuiTone`，导出的成品照片由你自己指定文件夹。
- **联网**　安装或下载可选模型、检查软件更新、使用在线服务时会访问网络。接入照片直播工具后，该工具可能把交付目录中的照片自动上传到云相册。

## 目前的能力边界

这些是实测出来的情况，提前说清楚，方便你放心使用：

- **4 倍放大**在手机远景上可能会有点涂抹感，适合应急放大，不建议直接替代高清原片。
- **人像精修**采用双频分离保纹理与自然柔和的五官比例微调（人脸补光、肤色去黄、淡化小红点、合影暗脸均衡，以及十项本机细节与轻微塑形），全部为无损实时参数；不会过度磨皮成「假脸」。
- **导出的调色预设（LUT）只记录颜色变化**：像「只把天空变蓝、不动水面」或脸部塑形这类空间/区域改动，导不出到通用 LUT 文件里，但导出成照片时会全分辨率完整保留。
- **细小物体去杂物**：特别细或和背景颜色接近的东西，建议用方框/画笔多涂一点点边缘，效果更自然。
- **自动区域识别**：虽然已经很准，但动手前建议扫一眼选区高亮，不满意随时可以手动补选或擦除。
- **处理速度**：日常拖动滑块预览很快很跟手；导出大图或去杂物时（M 系列芯片）通常几秒钟完成一张。

## 常见问题

**第一次打开提示「无法验证开发者」？**
0.6.0 尚未经过 Apple 公证。请暂停安装，核对安装包来源、版本和校验值。如有疑问，请到项目的 [Issues](https://github.com/chenmozhe008/SuiTone/issues) 反馈。

**0.6.0 调整曝光后看不到预览？**

打开「设置 → 本地模型」，检查「智能分区」是否已安装。如果还没安装，请先下载这个模型，完成后再试一次。

**模型下载中断了怎么办？**

在「设置 → 本地模型」里单独重试所需的模型即可。去杂物和画质放大等功能可以按需下载。

**提示缺少 Xcode 命令行工具？**
在终端运行 `xcode-select --install`，装完重新执行安装命令。应用是原生 SwiftUI 编译的，必须要有命令行工具。

**提示缺少 Python？**
脚本会尝试用 Homebrew 装 `python@3.12`。没有 Homebrew 的话先装 Homebrew（https://brew.sh）。系统自带的 Python 3.9 太旧，装不了这些依赖。

**打开应用后提示找不到引擎？**
说明 `~/SuiTone` 被删掉或移动了。重新运行安装命令即可恢复；源码目录是运行依赖，不要删。

**为什么第一次安装要十几分钟？**
要装 Python 依赖、下 420 MB 模型、编译 Swift 应用。之后启动只需要一两秒。

**设置里没有我的本机账号？**
确认对应的 CLI 已经安装，并且能在终端里启动。装好后重新打开应用。「已安装」不等于「已登录」。

**WorkBuddy 已经登录了，为什么对话还是不能用？**
安装 WorkBuddy 桌面版不代表 CodeBuddy 命令行已经登录。需要单独安装 CodeBuddy Code 并用同一账号登录。

**导入照片会自动变吗？**
不会。只有你主动点风格、拖滑块或确认 AI 操作后，照片才会变。

**改坏了怎么办？**
每次操作都是独立版本，⌘Z 撤销，或者点版本对比退回任意一步。原图始终没有被修改。

**怎么卸载？**
退出应用后，把「应用程序」里的「随心 AI 修图」移到废纸篓。请先保留 `~/Library/Application Support/SuiTone`，里面有图集和调整记录。只有从源码安装的用户才需要检查源码目录，清理前请备份自己的修改。

## 反馈

- [GitHub Issues](https://github.com/chenmozhe008/SuiTone/issues)
- 应用内「关于 → 反馈」也可直接打开 GitHub Issues 并复制版本信息

报问题时请附上系统版本、芯片、应用版本（左下角可见）和复现步骤。反馈里不要贴 API 密钥。

更新记录见 [CHANGELOG.md](CHANGELOG.md)。

## 第三方组件

本应用站在这些项目的肩上：

- [ONNX Runtime](https://onnxruntime.ai)（MIT）：本机推理
- [SegFormer](https://github.com/NVlabs/SegFormer)（ADE20K 分区模型）：水、天空、人物等区域识别
- [LaMa](https://github.com/advimman/lama)（Apache-2.0）：去杂物修补
- [Swin2SR](https://github.com/mv-lab/swin2sr)（Apache-2.0）：2 倍 / 4 倍放大
- [MediaPipe](https://github.com/google-ai-edge/mediapipe)（Apache-2.0）：高精度人脸网格定位，用于自然人脸补光、五官精修与轻微塑形
- [rawpy](https://github.com/letmaik/rawpy)、[OpenCV](https://opencv.org)、[Pillow](https://python-pillow.org)、[NumPy](https://numpy.org)：图像读写与处理

模型不放在源码仓库中；核心安装包仅包含引擎运行时，用户可在「设置 → 本地模型」按需下载，安装脚本同样从原始地址下载。这些模型适用各自的上游许可证，与代码许可证不同。SegFormer 权重的许可标注为 `other`，其使用与再分发授权仍需进一步确认；[上游 SegFormer 代码许可证](https://github.com/NVlabs/SegFormer/blob/master/LICENSE) 将非商业使用限定为研究或评估用途，不能仅凭“自用、非商用”认定其他用途已获授权。

## 许可证

代码以 [MIT](LICENSE) 发布，© 沉默者之二。
