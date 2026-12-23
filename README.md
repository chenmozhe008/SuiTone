<div align="center">

<img src="docs/images/icon.png" width="128" alt="随心 AI 修图图标">

# 随心 AI 修图

**SuiTone**，原生 **macOS 26 Liquid Glass** 对话式 AI 修图应用

说一句话调光影色彩 · 70 款风格与局部精调 · AI 改图与智能分层 · 拍立享照片直播闭环<br>
导入照片后随心调整，原片永不覆盖

![Version](https://img.shields.io/badge/release-v0.5.0-0A84FF)
![Platform](https://img.shields.io/badge/macOS-14%2B%20(Liquid%20Glass%20on%2026%2B)-black?logo=apple)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-555)
![SwiftUI](https://img.shields.io/badge/SwiftUI-native-orange?logo=swift)
![Engine](https://img.shields.io/badge/engine-Python%20%2B%20ONNX-3776AB?logo=python&logoColor=white)
![License: MIT](https://img.shields.io/badge/license-MIT-blue)

</div>

随心 AI 修图是一款专为摄影师、活动团队与日常修图打造的原生 Mac 修图应用。**0.5.0 全面接入 macOS 26 原生 Liquid Glass 液态玻璃设计**，集成了**对话式调色、70 款风格与专业精调（曲线 / 八色混色 / 三色轮 / 3D LUT / 锐化）、即梦点选标记改图、本机/云端智能分层、活动智能筛片**与**拍立享照片直播双目录闭环**。

<div align="center">
<img src="docs/images/hero-050.jpg" alt="随心 AI 修图 0.5.0 主工作区：macOS 原生液态玻璃顶栏、网格多选与对话式修图" width="980">
</div>

**对话式修图有三种用法，从轻到重：**

1. **说一句话**：比如「画面暖一点，人脸亮一点」，AI 先看照片，再给出可继续拖动微调的参数方案；不满意可对比或一键撤销。
2. **套一档预设 + 精调**：70 款内置风格、曲线、八色混色、三色轮、3D LUT（`.cube`）、随心锐化与局部区域精修（天空 / 水面 / 人物 / 地面 / 选区）。全部本机计算，无需 AI 账号。
3. **AI 改图与分层画布**：换背景、加物体、按即梦点选标记局部改图，或一键**本机免费智能分层** / **Nano Banana 3 自动多层拆解**；结果存为新版本，原图永不覆盖。

本地调色、人像精修（macOS Vision 零依赖人脸识别兜底）、智能筛片、拍立享照片直播和常规导出均可开箱即用。AI 对话和 AI 改图使用你自己的账号或 API，可能消耗已有订阅额度或产生服务商费用，详情见下方说明。

还没配置看图服务时，可以先在对话框说「脸亮一点，背景不动」「肤色黄气收一点，背景别动」「把阴影提一点」或「把脸提亮一点，再把天空压暗一点」。这些指令在本机处理，同一句执行的调整可一起撤销。说话输入时，把光标放在对话框，用 Mac 的听写快捷键录入，确认文字后回车。 [Apple 听写说明](https://support.apple.com/zh-cn/guide/mac-help/mh40584/mac)

### 0.5.0 界面一览

| 专业调整与直方图 | AI 改图（画布标记 + 动态建议） | 分层画布（本机免费 / 智能多层） |
| --- | --- | --- |
| ![调整面板](docs/images/adjust-050.jpg) | ![AI 改图界面](docs/images/ai-edit-050.jpg) | ![分层画布](docs/images/layers-050.jpg) |

| 智能筛片建议（场景分组与人物聚类） | 照片直播（拍立享修图助手闭环） | 首页与原生液态玻璃体验 |
| --- | --- | --- |
| ![筛片建议窗口](docs/images/cull-050.jpg) | ![照片直播拍立享模式](docs/images/photo-live-050.jpg) | ![首页欢迎页](docs/images/welcome-050.jpg) |

样片来源：[Outdoor portrait](https://commons.wikimedia.org/wiki/File:Outdoor_portrait_(Unsplash).jpg)、[Shinjuku](https://commons.wikimedia.org/wiki/File:Shinjuku_-_Shinjuku255.jpg) 和 Alf van Beem 的 [Interior of old Cafe](https://commons.wikimedia.org/wiki/File:Interior_of_old_Cafe.JPG) 均标注 CC0；Mark Sherman 的 [Portrait of a woman](https://commons.wikimedia.org/wiki/File:Portrait-of-a-woman.jpg) 使用 [CC BY 2.0](https://creativecommons.org/licenses/by/2.0/) 授权。

## 可以做什么

- **原生 Liquid Glass 界面**：macOS 26 下全站采用原生 `.glassEffect` 液态玻璃工具栏、分段切换、悬浮输入舱与卡片，低版本系统自动回退柔和磨砂材质；顶部工具栏精简清爽，**原图 / 对比** 始终悬浮居中在照片画布正下方。
- **对话调整**：用日常的话描述效果，例如「把水面压暗一点，人脸的暖光留住」。AI 返回一条或多条参数方案，点一下就能在照片上看效果，不满意可换一条或直接撤销。
- **专业调色**：70 款内置风格、光线/颜色/质感滑块、**曲线、八色混色、三色轮、3D LUT（`.cube`）与随心锐化**；OpenCV 加速去雾与 `720px` 快速 JPEG 交互预览，拖动丝滑跟手。
- **人像精修与局部区域**：自动识别天空、水面、人物、地面及人脸（macOS Vision 零依赖兜底，无需额外下载人脸模型）；支持人脸补光、肤色去黄、淡化小红点、合影暗脸均衡与手动选区。
- **AI 改图与分层画布**：支持即梦原生点选标记与动态场景快捷建议（无人物风景不会误推「去掉人物」），生成期间主画布中央显示呼吸进度条；支持**一键本机免费双层拆解**与 **Nano Banana 3 自动智能分层（可选 3–6 层）**，可随时「退出分层」或融合光影。
- **照片直播（拍立享修图助手闭环）**：三步式对接工作台，自动记忆拍立享「下载目录 → 上传目录」，强制保留原文件名、输出标准 sRGB JPEG 到上传目录第一层级、自动跳过「已上传」子目录，并提供全自动直出 / 智能抽检 / 全部人工确认三种模式与实时状态监控。
- **智能筛片与批量工作流**：按场景分组、闭眼与虚焦检测、匿名相似人物聚类、连拍优选与肤色批量匹配；主界面网格视图支持悬停圆圈多选与 `⌘/⇧` 连续多选，批量同步设置与匹配曝光。
- **修复与画质**：框选或点选杂物后用本机 LaMa 模型自动移除，抠出主体存为透明 PNG，降噪与 2 倍 / 4 倍超分放大；安装 Topaz Photo 后支持外部副本编辑。
- **参考仿色 / 多版本 / 裁切 / RAW 导出**：拖入样片即可仿色匹配；AI 改图保留可撤销的多版本；支持 90° 旋转、自由拉直与 8 种常用比例；直接读取 DNG / CR2 / NEF / ARW 并支持添加 EXIF 出片信息条。

### AI 改图是怎么工作的

切到「AI 改图」，写下想要的效果并选择出图服务，就可以生成照片的新版本。下面是同一张照片的实际案例：先说「加一群海鸥」，再说「天空换成晚霞」：

<div align="center">
<img src="docs/images/ai-edit-steps.jpg" alt="同一张照片：原图 → 加一群海鸥 → 天空换成晚霞" width="1000">
</div>

当前画布的裁切、调色和画质效果会随照片发送。生成结果作为新版本，原图不动；已有调整固化到新版本，滑块重新归零，撤销可恢复生成前的画面和参数。

也可以添加参考图，分别说明想借鉴的场景、光线或风格。即梦和 Gemini 支持选择生成比例；Ideogram 精确编辑与选区改图沿用输入图片的比例。即梦 5.0 Pro / Flash 支持用坐标或画线标记定位，模型生成及自动融合仍可能改变局部边缘，结果可撤销。

上方的 AI 改图界面展示了填写编辑要求的操作；完成服务配置后，提交请求即可生成新版本。示例提示词仅用于展示输入，未在截图中提交生成。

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

- macOS 14 Sonoma 或更新版本
- Apple 芯片（M1 及更新）。当前安装包仅支持 Apple 芯片，尚未提供 Intel 安装包
- 磁盘约 700 MB（安装包版本，引擎和模型都在包内）
- 下载安装包时需要联网；装好之后调色、识别、导出在本机处理，AI 对话、AI 改图和检查更新需要联网

## 安装

### 方式一：下载安装包（推荐）

1. 在 [Releases](https://github.com/chenmozhe008/SuiTone/releases/latest) 下载 `SuiTone-<版本>-arm64.zip`（约 450 MB），双击解压
2. 把解压出来的「随心 AI 修图」拖进「应用程序」文件夹
3. 首次打开时，系统可能提示「无法验证开发者」（本应用未做 Apple 公证）。点「完成」，到「系统设置 → 隐私与安全性」，在页面下方点「仍要打开」；也可以在终端运行一次：

   ```bash
   xattr -dr com.apple.quarantine "/Applications/随心 AI 修图.app"
   ```

安装包里已经带了修图引擎和全部模型，不需要装 Python、不需要编译、不需要额外下载。打开就能用。

应用可以检查新版本并打开 GitHub 下载页；由于当前安装包为临时签名，暂不支持在应用内自动替换安装，请下载新版后手动替换。

### 方式二：一行命令（自己跟进代码）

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

### 方式三：让 AI 助手帮你装

用 Claude Code、Codex、WorkBuddy 这类助手时，把下面这段发给它：

> 请帮我安装「随心 AI 修图」（https://github.com/chenmozhe008/SuiTone）：优先从 https://github.com/chenmozhe008/SuiTone/releases/latest 下载 `SuiTone-<版本>-arm64.zip`，解压后把「随心 AI 修图.app」放进 /Applications，再运行 `xattr -dr com.apple.quarantine "/Applications/随心 AI 修图.app"`。装好后告诉我怎么导入第一张照片。

<details>
<summary>给 AI 助手的说明</summary>

- 安装包是自包含的：`Contents/Resources/engine-bin` 里是引擎，`Contents/Resources/models` 里是模型，运行时通过 `PHOTO_EDIT_ASSETS` 指向包内，不要把模型拷到别处
- 应用为临时签名（ad-hoc），未做 Apple 公证，所以需要清一次隔离属性，或让用户在「隐私与安全性」里点「仍要打开」
- 用户数据在 `~/Library/Application Support/SuiTone`（会话与版本），卸载时连它一起删
- 如果用户想改代码，改用源码方式：`script/install.sh`（虚拟环境 `~/Library/Application Support/SuiTone/runtime/venv`，模型 `~/Library/Application Support/SuiTone/runtime/{segformer,lama,sr}`）
- 验证：`codesign --verify --strict "/Applications/随心 AI 修图.app"`，`pgrep -x SuiTone` 有输出

</details>

### 方式四：从源码构建（开发者）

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
2. 右侧「调整」里先试风格：点缩略图即可预览，滑块决定强度。
3. 想用文字调色，切到「对话」：在「设置 → 对话和看图」选择已登录的命令行账号，或填写 API 密钥并选支持看图的模型。先做「看图测试」，同意发送预览后输入「画面暖一点，人脸亮一点」；检查建议并按界面提示应用。
4. 要换背景或加东西，点工具栏「AI 改图」：在「设置 → AI 改图」配置即梦（火山方舟）、Gemini 或 Ideogram 出图服务；选择整张照片或画选区，按需添加参考图，写清要求，确认发送内容和费用后点「生成」。
5. 「导出」生成新照片；「保存调整记录」保留可继续编辑的工程。

| 快捷键 | 作用 |
| --- | --- |
| ⌘O | 导入照片 |
| ⇧⌘R | 添加参考图 |
| ⌘, | 打开设置 |
| ⌘Z / ⇧⌘Z | 撤销 / 重做 |
| \ | 按住对比原图 |
| ⌘K | 保存快照 |
| ⌘S | 保存调整记录 |
| ⇧⌘E | 导出照片 |
| ⌘R | 打开「移除杂物」 |
| ⌘A | 选中全部照片 |

导入多张照片时按住 Command 在照片条里多选，调整会作用到所选照片；风格缩略图以选中的第一张为例。

## 数据与隐私

- **照片不出本机**：调色、分区识别、去杂物、放大全部在本机用 ONNX 推理完成，没有上传代码。
- **只在同意后发送**：对话和 AI 改图需要把图发给 AI 服务。每个服务第一次使用时会明确提示发送内容，同意后才发送，且发送的是缩小后的预览。
- **密钥进钥匙串**：API 密钥保存在 macOS 钥匙串，不写入配置文件，也不会出现在导出文件里。
- **文件位置**：会话、版本、模型与 Python 运行时统一在 `~/Library/Application Support/SuiTone`（运行时位于 `runtime/` 子目录），导出的照片由你自己选目录。
- **联网时机**：只在你主动使用 AI 服务，以及检查更新时访问网络（每天最多一次，可在设置里关闭）。

## 能力边界

这些是实测出来的限制，先说清楚，省得你踩坑：

- **4 倍放大**在手机远景上有涂抹感，只适合救急，不适合成片交付。
- **人像**只做肤色保护和轻修饰，不做精修；精修还是交给专业工具。
- **LUT 只认颜色**：同一个颜色映射到同一个颜色，所以分区调色导不进 LUT（灰蓝的水和灰蓝的雾山分不开）。实际做法是导一个底子 LUT，水和天在达芬奇里用 Magic Mask 单独建节点。
- **细小物体**或被模型认错的物体（比如被识别成 building 的信号塔），要用方框 + 「保留天空」这类组合来框，别指望点选一次就中。
- **分区识别是自动的**，动手前建议看一眼遮罩，不对就手动补选区。
- **速度**（M 系列 CPU）：4032px 调色约 10 秒；去杂物每个 640px 窗口约 1 秒。

## 常见问题

**第一次打开提示「无法验证开发者」？**
应用没有做 Apple 公证。在「系统设置 → 隐私与安全性」页面下方点「仍要打开」，或运行 `xattr -dr com.apple.quarantine "/Applications/随心 AI 修图.app"`，之后就可以正常双击打开。

**安装时卡在下载模型？**
模型来自 HuggingFace，国内网络需要代理。设好 `https_proxy` 后重新运行安装命令，已下载的部分会跳过。用安装包的话没有这一步，模型已经在包里。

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
退出应用，删除 `/Applications/随心 AI 修图.app`、`~/SuiTone` 和 `~/Library/Application Support/SuiTone`。最后一个包含模型、运行时和会话数据，删掉会连同调整记录一起清空。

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
- [rawpy](https://github.com/letmaik/rawpy)、[OpenCV](https://opencv.org)、[Pillow](https://python-pillow.org)、[NumPy](https://numpy.org)：图像读写与处理

模型不放在源码仓库中；安装脚本从各自的原始页面下载，现有安装包包含模型。这些模型适用各自的上游许可证，与代码许可证不同。SegFormer 权重的许可标注为 `other`，其使用与再分发授权仍需进一步确认；[上游 SegFormer 代码许可证](https://github.com/NVlabs/SegFormer/blob/master/LICENSE) 将非商业使用限定为研究或评估用途，不能仅凭“自用、非商用”认定其他用途已获授权。

## 许可证

代码以 [MIT](LICENSE) 发布，© 沉默者之二。
