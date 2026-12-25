<div align="center">

<img src="docs/images/icon.png" width="128" alt="随心 AI 修图图标">

# 随心 AI 修图

**SuiTone**，Mac 上的对话式修图与调色软件

像跟修图师聊天一样修照片：说一句话就能调光影、改颜色、修人像、换背景<br>
也支持一键套风格、自动挑片、拆图层和对接照片直播 · 原片永远不被覆盖

![Version](https://img.shields.io/badge/release-v0.6.0-0A84FF)
![Platform](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-555)
![License: MIT](https://img.shields.io/badge/license-MIT-blue)

</div>

**随心 AI 修图** 是一款为普通摄影爱好者、人像与活动拍摄团队打造的 Mac 修图软件。不用背一堆复杂的修图参数，打开照片就能用**三种方式**轻松修图：

1. **对话式修图、对话式调色**：像聊天一样直接说「把脸提亮一点，背景别动」「天空换得更通透」，软件会先看懂你的照片，给出调好的方案；不满意还能接着拉滑块微调、对比原图、一键撤销。
2. **手动调色与一键风格**：内置 70 款风格，点一下就能换一种感觉；想细调的话，光线、颜色、人像、局部区域（天空 / 水面 / 人物 / 地面）和曲线、色轮、锐化都齐备。这些全在你的 Mac 上完成，不需要联网也不用账号。
3. **说话换背景、加东西、拆图层**：想把背景换成雪山、去掉多余路人、把人抠出来挪个位置，只要在图上点一下、写句要求就行。每次改动都会存成新版本，原照片始终完好无损。

<div align="center">
<img src="docs/images/hero-060.jpg" alt="随心 AI 修图 0.6.0 主界面：深色液态玻璃工作台、顶栏原图对比与图集多选" width="980">
</div>

> **离线即用，开箱轻巧**：核心安装包仅约 **96 MB**（内置 MediaPipe 高精度人脸网格引擎）；导入照片、预设风格、专业调色、全无损人像精修、自动挑片、照片直播与导出均在本机完成。大体积本地 AI 模型（分区识别、去杂物、超分放大）支持在「设置 → 本地模型」中按需下载。没配联网服务时，也可以直接在对话框输入「脸亮一点，背景不动」「肤色黄气收一点」「阴影提一点」，实时查看变化。配合 Mac 听写快捷键还支持语音输入。 [Apple 听写说明](https://support.apple.com/zh-cn/guide/mac-help/mh40584/mac)

### 0.6.0 界面一览

| 全无损实时人像精修 | 智能标记与 AI 改图 | 纯自动智能分层画布 |
| --- | --- | --- |
| ![人像精修面板](docs/images/portrait-060.jpg) | ![AI 改图界面](docs/images/ai-edit-060.jpg) | ![分层画布](docs/images/layers-060.jpg) |

| 自动挑片与场景分组 | 拍立享照片直播工作台 | 干净清爽的首页 |
| --- | --- | --- |
| ![筛片建议窗口](docs/images/cull-050.jpg) | ![照片直播拍立享模式](docs/images/photo-live-050.jpg) | ![首页欢迎页](docs/images/welcome-050.jpg) |

样片来源：[Outdoor portrait](https://commons.wikimedia.org/wiki/File:Outdoor_portrait_(Unsplash).jpg)、[Shinjuku](https://commons.wikimedia.org/wiki/File:Shinjuku_-_Shinjuku255.jpg) 和 Alf van Beem 的 [Interior of old Cafe](https://commons.wikimedia.org/wiki/File:Interior_of_old_Cafe.JPG) 均标注 CC0；Mark Sherman 的 [Portrait of a woman](https://commons.wikimedia.org/wiki/File:Portrait-of-a-woman.jpg) 使用 [CC BY 2.0](https://creativecommons.org/licenses/by/2.0/) 授权。

## 可以做什么

- **对话式修图与调色**：用日常大白话说想怎么调，比如「画面暖一点，人脸亮一点，水面压暗」。软件会给你一条或多条现成方案，点一下就能看到效果，随时能接着微调或退回上一步。
- **70 款风格与专业调色**：覆盖人像、风景、胶片、黑白等场景；提供基础光线、颜色、质感滑块，以及曲线、八色混色、三色轮、三维 LUT 导入与细节锐化。拖动滑块实时响应，顶部工具栏「原图 / 对比」随时对照前后效果，竖屏照片底部无遮挡。
- **全无损实时人像精修**：自动识别天空、水面、人物、地面与人脸网格。支持人脸自然补光（发际线柔和过渡）、肤色去黄、淡化小红点、合影暗脸均衡；「本机细节与塑形」提供匀肤保纹理、淡化瑕疵、眼袋黑眼圈、柔化法令纹、降低油光、亮眼、牙齿净白及轻收脸颊、微收下颌、径向自然放大眼型，全部作为无损参数实时调节、自动保存与导出，无缝支持撤销、重做、对比与复原，并可按需点击眼睛图标预览面部作用区。
- **智能标记改图与分层画布**：提供点/框标记、画笔、圈选、涂画、箭头与文字批注，支持框内直选、丝滑拖动、四角缩放、箭头端点调整及对称撤销/重做/清空，选中后呈现苹果原生克制高亮态。分层画布提供本机免费双层拆解与 Nano Banana 3 纯自动多层语义拆解，支持移动图层、单独调色与融合光影。
- **本地模型按需管理**：核心安装包大幅瘦身至约 **96 MB**（内置 MediaPipe 人脸引擎）；在「设置 → 本地模型」中可查看磁盘占用、一键下载全部缺失模型或按功能单独下载/移除，支持备用镜像回退、实时进度与取消，未下载模型也不影响日常调色、对话、筛片、照片直播与云端改图。
- **照片直播（已打通拍立享工作流）**：活动现场拍摄时，选择拍立享「修图助手」的下载和上传文件夹，软件会自动接片、按你的风格批量快修，保持原文件名放回上传文件夹，方便客户端立刻上传到云相册。支持全自动直出、智能抽检、全部人工确认三种方式。
- **自动挑片与批量修图**：一次导入几百张照片，自动按发言、舞台、合影、风景等场景分类，帮你找出闭眼、虚焦和连拍里最好的一张，还能把同一批照片一键同步调色、拉齐曝光。主界面大图网格直接点左上角圆圈就能多选。
- **去杂物、抠图与画质增强**：圈一下就能去掉电线杆或杂物，点一下主体就能抠出透明背景 PNG，还能降噪和放大清晰度；装了 Topaz Photo 也可以送过去继续精修。
- **参考仿色、裁切与多格式导出**：拖入一张你喜欢的样片就能自动学习它的色调；支持自由裁切、拉直、旋转和常用比例；可直接打开相机 RAW 原片，导出时可顺带加上漂亮的拍摄参数信息条，也可以导出供达芬奇等软件使用的调色预设。

### 说话改图是怎么工作的？

很多人第一次用会担心：「我不会写提示词怎么办？会不会把原照片改坏？」其实非常简单，就像发微信告诉修图师你的想法：

1. **先标一下（可选）**：点右侧「AI 改图」，如果想改整张就不用画；只想改某一处，就在照片上点一下或圈一下。
2. **写一句大白话**：比如「加一群海鸥」「天空换成晚霞」「把背景换成雪山」，也可以点输入框下面的快捷建议直接填入，还能加参考图告诉它你想要的风格。
3. **确认再生成**：点击「生成新版本」前，软件会清楚告诉你这次发给哪个服务、可能产生什么费用。生成时画面正中央会显示进度，随时可以取消。
4. **原片永远不动**：生成出来的画面会作为一个新版本保存，你可以点缩略图对比前后效果，不满意按 `⌘Z` 就能立刻退回原来的样子。

下面是同一张照片的实际效果：先说「加一群海鸥」，再说「天空换成晚霞」：

<div align="center">
<img src="docs/images/ai-edit-steps.jpg" alt="同一张照片：原图 → 加一群海鸥 → 天空换成晚霞" width="1000">
</div>

想用得更顺手？也可以添加参考图（比如另一张照片里的光线、背景或服装），在输入框里打 `@` 引用，直接说「换成这张参考图的晚霞感觉」就行。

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

- macOS 14 Sonoma 或更新版本（推荐 macOS 26 体验完整原生液态玻璃视觉）
- Apple 芯片（M1 及更新）。当前安装包仅支持 Apple 芯片，尚未提供 Intel 安装包
- 磁盘空间：核心安装包约 96 MB（解压后约 250 MB）；如需离线使用分区识别、去杂物、超分放大等本机模型，可在「设置 → 本地模型」按需下载（全部约 420 MB）
- 下载安装包与在线 AI 模型/服务时需要联网；装好后日常调色、人像精修、筛片、照片直播与导出均在本机离线处理

## 安装

### 方式一：下载安装包（推荐）

1. 在 [Releases](https://github.com/chenmozhe008/SuiTone/releases/latest) 下载核心安装包 `SuiTone-<版本>-arm64.zip`（约 96 MB），双击解压
2. 把解压出来的「随心 AI 修图」拖进「应用程序」文件夹
3. 首次打开时，系统可能提示「无法验证开发者」（本应用未做 Apple 公证）。点「完成」，到「系统设置 → 隐私与安全性」，在页面下方点「仍要打开」；也可以在终端运行一次：

   ```bash
   xattr -dr com.apple.quarantine "/Applications/随心 AI 修图.app"
   ```

核心安装包已内置修图引擎运行时，无需安装 Python 或手动编译，打开即可开始导入、调色、人像精修与云端改图；如需使用移除杂物、画质放大等离线 AI 模型，可在应用内「设置 → 本地模型」一键按需下载。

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
- **联网时机**：只在你主动使用在线对话/改图功能，以及检查软件更新时访问网络（每天最多一次，可以在设置里关掉）。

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
- [MediaPipe](https://github.com/google-ai-edge/mediapipe)（Apache-2.0）：高精度人脸网格定位，用于自然人脸补光、五官精修与轻微塑形
- [rawpy](https://github.com/letmaik/rawpy)、[OpenCV](https://opencv.org)、[Pillow](https://python-pillow.org)、[NumPy](https://numpy.org)：图像读写与处理

模型不放在源码仓库中；核心安装包仅包含引擎运行时，用户可在「设置 → 本地模型」按需下载，安装脚本同样从原始地址下载。这些模型适用各自的上游许可证，与代码许可证不同。SegFormer 权重的许可标注为 `other`，其使用与再分发授权仍需进一步确认；[上游 SegFormer 代码许可证](https://github.com/NVlabs/SegFormer/blob/master/LICENSE) 将非商业使用限定为研究或评估用途，不能仅凭“自用、非商用”认定其他用途已获授权。

## 许可证

代码以 [MIT](LICENSE) 发布，© 沉默者之二。
