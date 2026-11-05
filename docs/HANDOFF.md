# 随心调色 · SuiTone 开发移交

> 2026-10-28 定稿，2026-10-29 更新进度。**接手开发以本文为准**，产品方向已和用户对齐。
> 阅读顺序：`CLAUDE.md` → 本文第 0 节（现状和下一步）→ 第 1–8 节（方向与约束）→ `docs/APP_SPEC.md` 第 5、6 节（数据边界与验收用例）→ `engine/README.md`。
> APP_SPEC 第 1–4 节的旧界面和优先级作废；旧审阅记录、阶段 2 逐条评分过程在 `docs/archive/`，只在需要查历史证据时看。

---

## 近期补充（2026-11-05）

- **修图能力的全部待办和进度在 `docs/RETOUCH_ROADMAP.md` 顶部。当前优先做完软件功能，修图学习暂缓。**
- **批量工作流（0.4.43，用户拍板学 Lightroom，不做场景模式）**：都做成通用功能，长在现有界面上：胶片条筛选和 P/X/U、`SyncSheet`、`ExportSheet`、`ImportViews`、`WorkspaceBatch`、`WorkspaceAutoImport`。标记沿用 `starred`（界面叫留用）和 `excluded`。多选时调整本来就作用于所选，所以没有「自动同步」开关。
- **导出性能的结论**：渲染改用 float32 后，24MP 单路约 7.6 秒/张，两路约 4 秒/张（实测，测试集有重复照片，分析结果有缓存，真实批次可能略慢）；输出和 float64 相比每个像素最多差 1 级。限制长边时先缩再调色，长边 2048 约 2.5 秒/张。
- **未验收**：导入面板下方的风格选择器（系统面板无法用启动参数打开）没截过图；PSD 没在真 Photoshop 里开过。PSD 现在每步修图一层：原图、移除杂物 N、AI 改图 N、调色结果。筛片设计见 `docs/CULLING_DESIGN.md`。mediapipe 必须 `--no-deps` 安装。

## 近期补充（2026-11-01）

- **文字双击与标记预览再次修正**：用户反馈旧窗口仍会单击弹文字框、标记预览缺编号且动画有多余边框。空白双击增加前次落点校验及输入状态重置；标记预览改用单张带编号的全景连续放大，已存在的标记块也更新预览路径和位置。参考录屏在桌面 `录屏2026-11-01 15.55.01.mov` 与 `录屏2026-11-01 16.51.01.mov`；真实窗口验证单击/双击，动画已检查首、中、末帧，实际手感仍待用户确认。
- **文字、标记及选区后续修复**：按用户最新要求，单击空白只取消选择，双击空白新建文字；单击文字选中、双击修改，去掉文字上的“拖动”字样。即梦点标记和框标记才编号并进入输入框，画笔与圈选不编号；预览局部及全景带对应标记框和编号。选区叠加层平滑边缘并修正透明色合成。文字与混合标记已在独立窗口实操；边缘外观及悬停手感仍需用户在实际照片上确认。下方旧的“待后续优化”记录保留作历史。
- **文字交互参考录屏**：`/Users/forwardyan/Desktop/录屏2026-11-01 16.51.01.mov` 展示的是即梦文字工具的操作，可供后续对照；它不是随心 AI 修图上述故障的复现录像。两条反馈仍按用户决定暂缓优化，后续需在随心 AI 修图中用真实鼠标验证。

- **遗留待办：文字工具两条用户反馈未解决（用户拍板「先记下，后续再优化」，2026-11-01 18:00）**：① **单击还是能打字**——期望「单击已有文字只选中、双击才进编辑」（commit 4ce65f6 改了 `AnnotationTextRules.click(hit:doubleTap:)`，画布自算 0.4s 双击窗口），注入事件验收是通的，但用户真机点还是单击就进打字。**未复现，下次先让用户录屏或现场复现**；可疑点：真鼠标的两次 down/up 间隔与注入不同、SwiftUI DragGesture 对真双击的两次 onEnded 时序、`activeAnnotationIndex` 残留让规则走了 edit 分支。② **悬停时出现一个「圆点」，用户问是什么**——预期是框内浮「四向箭头」徽标（`hoverTextIndex` + `Image(systemName: "arrow.move")`），实测用户看到的像个圆点，疑似 SF Symbol 没渲染成箭头（或徽标太小看不出形状）。修的时候考虑：徽标改自绘四向箭头（不依赖符号渲染）、放大一点、或换成即梦那种框角手柄样式。

- **用户看到的其实是 0.4.39（重要教训）**：用户反馈「单击没反应、要双击才能写下一个字」，复查发现 `/Applications/随心 AI 修图.app` 一直是 0.4.39——0.4.40/0.4.41 的新交互只存在于 dist 和提交里，从没装进 /Applications，用户从启动台打开的一直是旧版。上午反馈的「字显示不全」「中间有十字」「白线粗糙」同样是旧版现象。已把 0.4.41 正式装入 /Applications（固定开发证书签名），并清掉 `tmp/` 里 5 份历史打包副本（release-build-0.4.35/0.4.37/0.4.39×2、installed-before-ai-edit，约 2.7GB）——Spotlight 搜「随心AI」以前能搜出 5 个 .app 就是它们；现在只剩 /Applications 正式版和 dist 开发副本（install.sh 装完会自动删 dist 副本，聚焦不会再出两个）。**钥匙串每次都要授权**也是签名问题：ad-hoc 签名（`codesign --sign -`）的二进制每次重编译身份都变，钥匙串认不出；固定用 `Apple Development` 证书签（`build_and_run.sh` 本来就会自动选）后不再问。验收时新加 `-debugType "测试\n"`（注入真实打字＋回车）和 `-debugClick2`（打字后补第二次点击），并用注入事件全程验证了 0.4.41 的文字流程：单击建框 → 打字 → 回车 → 再单击空白又建新框，全通。**踩坑**：`-selectionMarks` 的解析原来在切页之后，面板 onAppear 按「有没有标记」定 onlySelection 时标记还没到，会把 selectionForAI 清掉——已把标记解析提前到切页前（applyLaunchOptions 内）。

- **0.4.41 四个随手修（用户点名）**：① **文字截断**：`AnnotationTextLayout.fieldWidth` 从「字数×字号」估算改成 `NSString.size` 真实测量（中英文混排不再短一截），显示、命中仍同源。② **移动光标**：选中文字中间的十字图标删掉，悬停时推入自绘的 `PhotoCanvas.moveCursor`（SF Symbol `arrow.move` 白色＋黑影，AppKit 没有 `.move` 光标），离开始出栈，进输入框换成 I 形。③ **白线抗锯齿**：`engine/service.py` 新增模块函数 `antialiased_outline(inside, width, fill=None)`——距离场（内外 distanceTransform 相减得有符号距离），白线骑在边界、`clip(half+1-|d|)` 保证线宽为偶数时峰值也满（旧式二值膨胀现在看起来是一圈毛边），填充色 `clip(in_d-0.5)` 只在区域内（`+0.5` 会把整张画面外圈蒙上一层）；`selection_overlay` 和 `region_outline` 都换用它，新增 `tests/test_outline_antialias.py` 5 项。④ **模型老变回 pro**：根因是验收钩子 `-debugImageKey` 每次启动都写 `imageModels[id] = defaultModel`——验收期间反复启动把用户保存的 flash 覆盖了；钩子改成只补缺，不动已有选择。编译器坑：`PhotoCanvas` 的文字行视图树太复杂导致 type-check 超时，拆成 `annotationTextRow`／`annotationTextBinding`／`border(for:)` 三个方法。Swift 129 项、Python 151 项通过；长文字标注截图确认「把这片天空换成日落的粉橙色晚霞」完整显示。

- **0.4.40 文字工具改成即梦手感 + 标记块进输入框（用户点名：「写完回车之后一拖就新建了一个」「即梦的输入框只把标记引入到框里」「预览效果看这个视频」）**：① **文字工具三步走**：点照片写字 → 回车确定（接着能拖、能换颜色、再点一下能改字）→ 拖着走。以前点空白就新建、回车完一动就多出一个空框；现在判定集中在 `Support/AnnotationTextEditing.swift`（`AnnotationTextLayout` 框与命中同源、`AnnotationTextRules.click` 状态机），批注状态挪进 `Stores/WorkspaceAnnotations.swift`，画布只管画和手势；去掉了侧栏「添加文字／改文字」按钮和画面上的十字手柄。② **标记自动嵌进提示词**：`MentionEditor` 新增 `marks: [PromptMark]`，画面标好的位置自动以「小图 + 标记N」嵌进输入框（`syncMarkChips` 只补新出现的，退格删掉不再塞回），光标能停在块前后；发出去的文字就是「标记1」「标记2」。③ **标记块预览**：点/悬停块弹出 `MentionPreviewPanel`，先亮整张照片全景、0.3 秒放大到标记特写（`MarkThumbnail` 出三张图：chip 16pt 小格、preview 外扩到画面 45%、overview 整图）。特写源图外扩后点标记不会再裁出一条细缝（之前 144×36 的条导致预览面板拒显）。④ 实测：`-debugMentionPreview 1` 日志「命中=标记1 旁边命中=标记2、悬浮窗 289×136 可见=true」；Swift 129 项、Python 146 项通过。**待办**：全景→放大的动画节奏只核对了日志和首末帧，实际手感需用户点一遍；即梦的标记块还带用户起的名字（「衣服改成红色」直接是提示词的一部分），我们目前只有「标记N」，要不要给标记命名待用户拍板。

- **0.4.39 分段控件统一（用户点名：「整张照片 / 参考选区 高度多一些、区别明显一些、不同界面逻辑一致」）**：以前同一件事有两种长相——系统 `Picker(.segmented)` 约 24pt 高、选中只比底色亮一点（编辑范围、风格类型、修复前/后），自绘分段 36pt、蓝底白字（选区卡的添加/减去）。新增 `Views/SegmentedChoice.swift`：一块 `Color(white:0.15)` 深底、等宽几格、选中填 `ToolAccent.blue` 加亮边，可带 `icon`／`detail`（第二行小字）／`help`。用在四处：AI 改图「编辑范围」54pt 带副标题（整张照片·按整张重新画／参考选区·只改标出的位置）、调整页「风格类型」40pt、移除页「修复前/后」40pt、选区卡「添加/减去」36pt；`ChipStyle` 里给分段用的 `quiet` 分支随之删掉。设置与关于窗口的页签仍用系统分段——它们是窗口级页签，不是照片上的选择。

- **0.4.39 选区页不再让 AI 改图「一直亮着」＋回去的路做明显（用户点名：「AI 改图还是亮的，还是选中状态，去选区那块就不要选中了」「返回 AI 改图那个框很不明显」）**：① 根因是两处紫：工具条上的 AI 胶囊**没选中**时也铺 `Color(0.45,0.30,0.95).opacity(0.22)` 紫底、描紫边、写紫字，切到选区页它照样亮着，看着像 AI 改图那页没退出去。`ToolAccent` 新增 `ai`（紫渐变／边／字色），只有 `inspectorTab == "aiedit"` 才填色，别的页跟旁边按钮一样是透明底，只留一颗紫色星星做提示——填色＝选中，这条规则不再有例外。② 选区页的「返回 AI 改图」原来是 56pt 行尾一个细边框小灰块（`borderedProminent` 被全局 `.tint(white 0.8)` 染成灰色），现在是同色实心按钮（`ToolAccent.ai.fill` + 白字 + 退格箭头），并挂 `.keyboardShortcut(.defaultAction)`：回车＝返回（实测 `页=selection → 页=aiedit`），Esc 本来就能退。③ 标题改成两行：紫色小字「AI 改图 › 选区」交代来路，下面「标出要改的位置」交代这一页——以前只写「选区」，跟独立选区工具分不开。④ 一页只留一个出口：删掉面板里重复的「完成」按钮和重复的标题（同一个动作以前有两个按钮，标题也写两遍），提示改成「标完点上面的『返回 AI 改图』」；AI 流程里同时去掉「AI 局部改图」这个原地打转的紫实底按钮，只留「局部调色」「移除」。⑤ 截图核对：选区页 AI 胶囊已是透明底、右上是紫实心返回、右栏只剩两个用途按钮；AI 改图页胶囊仍是唯一填色的那个。Swift 114 项、Python 137 项通过。

## 近期补充（2026-10-31）

- **0.4.38 参考图分区域不再生硬 + 即梦式标记 + 撤销栈补全（用户点名三条 bug）**：① **参考图匹配按「整张打底＋区域微调」重写**（`engine/match.py`）：以前每个区域各自反推一套均值曲线，天空往蓝、地面往黄，交界处一条缝，用户原话「分区域就很生硬，应用得并不好」。现在先算整张的影调与色偏（`whole()`、`bounded_curve()` 斜率限幅保证单调、不越界），区域只补「这块相对自己整张」的残差；`region_weight()` 按面积／置信度／差异幅度降权（面积 <22% 线性衰减、置信度 <0.7 打折、残差越大越收），显式指定区域上限 0.95、自动 0.8。`apply_regions` 改成先累加 `delta` 再按覆盖度归一（`scale = 1/max(total,1e-6)`），重叠处不会被拉两遍，边缘用 `mask**0.8` 过渡。色相只跟整张走——只按区域推色相会把白天街道的地面染成粉的（夜景参考那次的真实现象）。新增 `engine/tests/test_match_balance.py` 5 项（共用色偏、显式 only 保留自身残差、暗参考不压黑、重叠不双计、降权生效）。验证方式：用同一张照片轻微暖化的参考做对照，新算法与旧算法输出差 <1 Lab 单位——差别只在「跨场景」的参考上才起作用。② **学习范围跟着识别结果走**：`ReferencePanel.regions` 从硬编码 `RegionNames.all` 改成 `analysis.regions[*].available == true`，照片里没水面就不再列水面；措辞统一成「整张」「只调天空」；一个区域都没有时给一句「只能整张一起匹配」。`match()` 也把过期的 `matchOnly` 退回 `all`（换照片后那个区域可能不存在）。③ **即梦式标记**：AI 改图里加「标记」工具（`repairTool == "mark"`），点一下＝点（`<point>`），拖一下＝框（`<bbox>`），画布上按 `selectionParts` 顺序钉编号 ①②③（框的编号钉左上角，不挡框里东西），侧栏列表同号，减去不占号；`image_edit.jimeng_interactive_prompt` 按标记逐个转坐标，提示词里的「标记1」「①②」会自动换成对应坐标标签，未引用的标记也一并列出；`marked_selection_image` 画带编号的青色标记副本走 `selection_guidance="marked"`（画笔／圈选／有减去时用这条）。④ **标记不再分割照片**：`drawsMarksLocally`（全是点／框的即梦标记）时画布自己画青色框和点环，不再请求 `/selection-overlay`——按点分割在云和树叶上会糊出一圈白噪点，比标记本身还显眼，也不像即梦（标记给的是坐标，不是遮罩）。实测截图：两个标记只剩编号＋半透明青框，画面干净。⑤ **撤销栈补全**：`WorkspaceChange` 加 `referenceBefore/After`（`ReferenceState`：参考图列表＋每张学习范围＋匹配范围），添加／移除参考图、改学习范围都进 ⌘Z，`ImportedPhoto` 加 `Equatable` 用来比较；⌘Z 现在按焦点走（`undoCommand()` 先看 `NSApp.keyWindow?.firstResponder` 是不是 `NSTextView`，是就撤文字），菜单加 ⌘[ / ⌘] 上一步下一步、Esc「完成当前操作」。新增 `WorkspaceKeyCatcher`（窗口级 `keyDown` 兜底）：←/→ 换照片（到头停住，`stepPhoto`）、⌫ 删最后一笔选区、Esc 退出选区页；三个键都先看 `firstResponder` 是不是 `NSTextView`，打字时一律让给文字。⑥ **选区页**：顶部「标出要改的位置 · 完成」，完成回 AI 改图并 `focusAIEditor` 把光标放进输入框（`MentionEditorModel.focus()` + 150ms 延迟）；非即梦服务文案改成「圈出要改的位置」，并说明那家只认软件选区。⑦ **验收脚手架**：`-selectionMarks "p:x,y|b:x1,y1,x2,y2"`（一次摆好多个标记）、`-aiSelection 1`（直接进「从 AI 改图画选区」态）、`-debugAction finishAISelection`、`-debugKey left|right|delete|escape`（`DebugKey.press` 走 `NSApp.sendEvent`，和真手同一条路）。**踩坑**：后台启动时窗口虽已建好但 `isVisible` 是 false，`DebugKey` 原有的过滤条件会一直「找不到窗口」，改成先 `NSApp.activate` 再按面积挑窗口。实测日志：⌫ 前 选区笔数=2 → 后 1；→ 当前照片 id 变了；Esc 前 页=selection → 后 页=aiedit。Swift 114 项、Python 137 项通过。

- **0.4.37 风格首屏不再等 + 按照片内容挑（用户点名：「轻微调色和风格化会等一下才出现」「风景照里先给人像胶片不合适」）**：① **慢的原因不是引擎慢，是调度**：`style_tiles` 一次把 34 款全算完才返回，而面板首屏只显示 6 格（`styles.prefix(6)`）。实测 34 张 0.95s（单张 28ms）＋首次分析 1.2s ＝ 2.15s，UI 又是「全有或全无」，所以看着像卡一下。② **分批**：引擎 `/style-tiles` 加 `ids`，只算传来的几款（已缓存的直接命中）；App 先要首屏 6 张、900ms 后再补一批、展开「全部」时分批补齐。实测首批 6 张（含首次分析）1.99s、第二批 0.23s、剩余 22 张 0.91s、缓存命中 0.043s——常规路径（切照片时 `loadAnalysis` 已预热）首屏约 0.2s。③ **推荐**：新 `engine/style_guide.py`，用 `describe()` 的区域面积与亮度判主导场景（人像 / 风光 / 夜色 / 日常），`smart.STYLE_SCENES` 给 34 款各打场景标签，按场景匹配＋曝光方向＋色度打分排序，天然水到渠成；人像照片剔除 `skin_protect=False` 的 `mono/sepia/silver/noir`（会吃肤色）——只剔出推荐，仍在「展开全部」里。`/style-recommend` 返回 `{scene, sceneTitle, reason, natural[6], creative[6]}`。④ **阈值**：人占 12% 以上才算人像，且要么 ≥20%、要么不是开阔风景——远景里的小人仍按风光处理（实测《应许之地》那张人占 10%，改前判人像、改后判风光）。⑤ UI：首屏 6 格＝推荐 6 款，**不加任何标记或说明文字**——先是标题旁的小闪光标＋一行理由，用户反馈「星号还以为是 AI」，全部去掉，排序在后台静默生效；未出图时显示骨架而不是会被替换的图标；展开全部仍按推荐顺序排。⑥ 新增 `tests/test_style_guide.py` 8 项；Swift 104 项、Python 126 项通过。⑦ **已发布 v0.4.37**：安装包 `SuiTone-0.4.37-arm64.zip`（465,128,581 字节，约 444 MB），SHA-256 `a377cc5c14c98555cd037ad90c97401fdc082f7ed37947ecf31679141d5d599`；README 的调整面板图换成 0.4.37 实拍（`docs/images/adjust-037.jpg`，人像照首屏即复古 CCD／日系通透／奶油清新／暖胶片／人像胶片／青橙电影），补一句「首屏先摆这张照片用得上的几款，展开能看到全部」。
- **0.4.36 往图集补照片时选中新照片（用户点名：「添加一张新照片，选中的还是老照片」）**：`importURLs` 以前只在 `currentID == nil` 时设当前照片，往已有图集加照片时光标留在老照片上，画布还显示旧图，看着像没导入。现在记下这一轮新加的 `addedIDs`，导入结束 `activate(第一张新的)`，选中跟着换成它；`grid` 从「照片总数 > 1」改成「这一轮新加的多于 1 张」，补一张就停在单张视图。裁切框有未应用改动时 `activate` 会先弹「应用裁切？」，这种情况不硬切、选中也不动（`currentID == newest` 才改选中）。新增 `testAddingPhotoToAlbumSelectsTheNewOne`（Swift 104 项、Python 118 项通过）。随 0.4.37 一并发布。

- **0.4.35 首页按「对话式修图」重做（用户点名：「主打就是对话式修图」「logo 底下那个也改一下」「这三个重点放下边」）**：① `ContentView.WelcomeView` 改成「图标 → 随心 AI 修图 → 对话式修图 → 导入照片或文件夹 → 三张卡片」。卡片固定 262×176、等高三列：对话式修图（蓝）、预设调色（金，常规·风格化）、AI 改图（紫，和最右边的 AI 胶囊同一个色）。用户连改四轮收口：去掉两行长说明、去掉「也可以把照片拖进这个窗口」、去掉底部「左侧图集里还有之前导入的照片」、按钮去掉省略号并加大（15pt + 内边距）。② **图集栏默认收起**：`showLibrary` 从 `true` 改成读 `UserDefaults["showLibrary"]`、默认 false，`didSet` 写回，展开一次就记住——首页本来是门面，带着侧栏时 hero 会偏左。③ 截图脚手架 `-debugWelcome 1`（停在首页、不导入、不自动开图集）、`-hideLibrary 1`；`-windowSize` 要连按三次（600/1600/3000ms）才落得住，SwiftUI 建窗和恢复窗口状态都会把尺寸改回去。**本机 `open -n -g --args` 传不进参数**（窗口一直是默认尺寸、debugWelcome 不生效），直接跑 `dist/SuiTone.app/Contents/MacOS/SuiTone -debugWelcome 1 ...` 才有效。④ README 换成新首页图 + 用户提供的真实 AI 改图结果图（`docs/images/ai-edit-current.jpg`，即梦 `doubao-seedream-5.0-flash` 生成的飞艇），仓库简介改成「对话式修图的 macOS 照片编辑器」。Swift 103 项、Python 118 项通过；发行包 449 MB，SHA-256 `36a9435…04f5`。

- **0.4.15 出图密钥可删 + 主界面显示模型（用户点名：「设置怎么没有删除密钥」「选择后 app 不显示具体模型名称」「删除密钥颜色不清楚」）**：① `ImageServiceSheet` 底部加「删除密钥」——只在 `imageKeySaved.<id>` 为真时出现，`Keychain.delete(account:)`（新增，`errSecItemNotFound` 也算成功）删钥匙串，`UserDefaults` 标记置 false，弹一句确认再执行，删后提示「重新粘贴才能出图」，模型选择保留。② `WorkspaceStore` 加 `imageKeyRevision`：`imageServiceReady` 读它一下，密钥增删时自增，否则改的是 UserDefaults 不是可观察属性，「已配置/未配置」不会自刷。③ **模型名进界面**：`AIEditPanel` 的「生成服务」加 `info("模型", store.imageModelName)`；`GenerationCardView` 的「发送到」下面加「模型」行。原来只写服务名，选完模型在主界面看不出用的是哪一个。④ **删除按钮配色**：先试 `bordered` + `.tint(.red)` 得到灰底暗红字（用户原话「删除密钥颜色不清楚」），改成自绘暗红底 `(0.42,0.15,0.15)` + 白字 + 红描边 `opacity 0.55`，与裁切确认卡同一个教训：暗色界面别用红字。⑤ 验收脚手架 `-debugImageKey <service>`：只写 `imageKeySaved` 标记和 `imageModels`（**不写钥匙串**——评审副本与正式版共用 `AppIdentity.englishName + ".api-key"` 这个 service 名，写/删会碰到用户真实密钥）。实测截图：设置底部红底白字「删除密钥」清晰；AI 改图面板列出「模型 doubao-seedream-5-0-pro-260628」。Swift 89 项、Python 97 项通过。

- **0.4.14 裁切的三个收尾（用户点名：「回车不起作用」「切下一张裁切还在」「切页应取消 AI 改图的选区」）**：① **回车＝确定**：`.keyboardShortcut(.defaultAction)` 在带 ScrollView 的右栏里抢不到键盘事件，改用 `ReturnKeyCatcher`（`NSViewRepresentable` + `NSEvent.addLocalMonitorForEvents`）在窗口层兜底，只认无修饰键的 Return/小键盘 Enter，`firstResponder is NSTextView` 时让给输入框；卡片挂着时回车＝应用并切换、Esc＝取消。② **换照片先问裁切**：`activate()` 拆成 `activate()`（先 `requestCropSwitch`）+ `performActivate()`（真换）。`cropDirty` 比对 `cropDraft` 与 `parameters.crop`（满幅等价 nil）；有改动就把目标挂到 `pendingCropSwitchTarget` 并置 `cropSwitchPrompt`，`selectPhoto()` 也在改选中态之前拦，取消时能原样退回。三个出口：应用并切换 / 放弃裁切直接切 / 取消；`performActivate` 里把 `cropDraft` 重置成新照片自己的裁切（这条同时修掉「上一张的框留在新照片上」）。③ 确认卡片自己画（`CropSwitchDialog`）——系统 `confirmationDialog` 的 `role: .destructive` 在暗色底上是暗红字看不清（用户原话「红色和底色看起来看不清」）；现在蓝底主按钮 + 灰底次按钮 + 白字取消。④ **离开 AI 改图页就清选区**：`InspectorView.onChange` 拿到 old tab，`old == "aiedit"` 且新页不是 selection/repair 时调 `leaveAIEdit()`（清 `selectionParts`/`selectionOverlay`/`versionPreview`）——以前切到对话页会残留一个白框。⑤ 验收加了 `-debugKey return`（`DebugKey.pressReturn`，走 `NSApp.sendEvent`，与真手同一条路）和 `-debugSwitchPhoto apply|discard|cancel|ask|return`。实测：回车前 `已写入=nil` → 回车后 `已写入=[0.2,0.2,0.5,0.6]` 且仍在 crop 页；apply 分支第一张裁切写入且新照片框回整张、discard 分支不写入、cancel 分支不换照片；卡片上回车等于应用并切换。Swift 89 项通过（新增 6 条）。

- **0.4.13 @ 图片块的悬停预览（用户点名：「点上去没有图片的小预览图，即梦官方能实现」）**：① 输入框里的「图N」胶囊现在存 `.mentionPath`（原来只存名字），鼠标停在上面 0.18 秒或点一下，就在胶囊正上方弹出独立小窗 `MentionPreviewPanel`（borderless、非激活、`ignoresMouseEvents`、level=popUpMenu），最多 300×220 按比例缩，左下角深色胶囊写「图N · 文件名」，长名截断；点一下钉住，再点/点别处/打字/滚动/窗口失焦都收。② 胶囊重画为 2 倍像素位图，缩略图改成「铺满方格再裁」（`MentionTextView.aspectFill`），原来 1 倍像素 + 强制正方形，Retina 上糊且竖图变形。③ 命中判定 `mention(at:)` 从私有改成内部方法并加了 3 条测试（块心命中、块右边与上方的字不命中、路径随块保存）。④ **验收脚本坑**：`-aiMention` 这种不带值的开关会被 `NSUserDefaults` argument domain 整个丢掉，必须 `-aiMention 1`；`-aiMention` 的演示插入还要等 `editor.view` 就位（加了 4 秒轮询），否则面板刚开时插不进去。⑤ `script/test.sh` 加 `--disable-sandbox`——本机命令行环境下 SwiftPM 的 manifest 沙箱 apply 会失败。实测：独立副本 + `-debugMentionPreview 1` 截图核对胶囊（图1/图2/图3 带缩略图）与预览卡片（176×220，图3 配餐盘照）；日志「命中=图1、右侧命中=图2」确认命中判定。Swift 83 项、Python 97 项通过。

- **0.4.12 品牌区排版 + AI 改图两个根因 bug（用户点名）**：① 顶栏品牌区改成单行（logo 40 + 名字 18pt），左边距 14 与左栏内容对齐，`图集`/`添加照片` 单独成组；名字下面那行「N 张照片」取消，张数改到缩略图条上方当提示（`SidebarView.FilmstripView` 首行：`共 N 张 · 改动作用于当前照片`，多选时 `已选 M 张 · 共 N 张 · 改动作用于所选照片`）。② 点版本条「原图」画面变糊：`photoVersions` 第一项把 `imported.thumbnail` 当画布路径，现在拆成 `(title, path, thumb)`——`path` 给画布（原图用 `imported.original`），`thumb` 只给版本条，`AIEditPanel` 相应改用 `version.thumb`。③ AI 改图页切图集画面不换：`activate()` 没有清 `versionPreview`，画布一直显示上一张的版本图；现在换照片／换图集时一起清。④ `PhotoCanvas.displayPath` 里「原图」提到版本预览之前，看版本时按原图也能真回到原图。新增 `PhotoVersionTests`（3 项）守住这三条。

- **0.4.11 选区卡片只留一种强调色（用户点名）**：以前「点选」蓝底、「添加」绿底，同一张卡片两种颜色，看着像两种不同性质的按钮，用户要求「要么都用一个相同的颜色，要么都别要」。现在：① 所有选中态统一为 `ToolAccent.blue` 实底加亮边，和裁切页比例按钮同一套；`ToolAccent` 里删掉 green／orange，避免再被误用。② 「添加／减去」改为深色容器内的分段开关（`polaritySegment` + `ChipStyle(quiet:)`），不再是两块并排独立按钮——它本来就是同一开关的两个方向。③ 撤销一笔／清除与选法按钮统一用 `idleFill` / `idleBorder`（原来 0.26 对 0.22 深浅不一）。④ 笔迹列表里的小圆点标记改中性灰，卡片内不再出现第二种色相。绿色／橙色只保留在画布笔迹上（红＝添加、橙＝减去）。已在独立评审实例截图核对选区页与移除页；Swift 77 项、Python 97 项通过。

## 近期补充（2026-10-30）

- **0.4.10 裁切交互按 PS 的习惯收口（用户第二次点名）**：① 点「确定」不再跳页——以前 `finishCrop()` 会 `inspectorTab = lastMainTab`，裁完想接着拉直得再点回来；现在确定只 `commitCrop()`，人留在裁切页，换页由用户点上方页签（离开时 `InspectorView.onChange` 自动 commit）。裁切页右上角那个「完成」按钮同理去掉（它原来也直接跳页），换成「回车应用，换页点上方页签」的提示。② 画布左下角加裁切提示：框是整张时「在照片上拖一下，框出要保留的范围」，框定后「框内拖＝移动 · 四角四边＝改大小 · 框外拖＝重新框」——和 PS 的模型一致（满幅框内拖动＝重画新框）。③ `commitCrop()` 加了「框没变就不记历史」，连点确定不会把历史堆满。④ 裁切拖动层从「只盖照片矩形」改成「铺满整块画布」（`PhotoCanvas.cropDragLayer`，坐标从画布换算到照片，超出部分收进边界）——之前手落在照片外的灰底上完全没反应，很容易被当成「框拖不动」。④ **验收方式**：以前「拖不动」只能靠用户反馈，现在加 `-debugDrag "x0,y0,x1,y1;..."`（`Support/DebugDrag.swift`）往自己窗口 `NSApp.sendEvent` 注入真实鼠标事件——和手按下去走同一条路（命中测试 → SwiftUI 手势），不需要辅助功能授权；`-debugAction finishCrop` 用来核对确定后是否跳页。实测日志：整张时拖出 `[0.188,0.204,0.615,0.550]`、框内拖动只改位置不改尺寸、拉左上角缩到 `[0.291,0.302,0.513,0.452]`、框外拖重新框、确定前后 `页=crop` 且 `历史条数=1`。Swift 77 项、Python 97 项通过，新增 `CropCommitTests`。
- **0.4.9 修三处界面问题（用户点名）**：① 裁切拖不动——根因是进裁切页时框是整张画面，按下落在框内被判成「移动」，满幅框挪不动，等于没反应；现在裁切拖动全部由画布那一个手势处理（CropOverlay 只负责画、不接手势），框内拖＝重新框，框定后框内＝移动、四角四边＝改大小，光标跟着变。② 选区工具条原来浮在照片上方挡画面、选中态看不出来，改成右栏 SelectionToolsCard（蓝底选中、绿／橙区分添加减去），画布只留左下角提示。③ 旋转松手跳变——引擎 `geometry._largest_inside` 以前按「任意比例的最大内接矩形」裁，和界面里拖动时的「保持原比例放大盖住」不一致；现在引擎也保持原比例（并留 1 像素，避免 `rotate(expand=True)` 中心差半像素切出黑角），拉直范围收紧到 ±45°。裁切拖拽的命中与移动逻辑在 `CropGeometry`（纯函数，有测试）。实测：Swift 75 项、Python 97 项通过；裁切框、右侧面板在独立评审实例里截图核对，鼠标拖动本身因本机没有辅助功能权限无法脚本模拟，需用户点一遍。

- 导入照片不再执行智能初调，保持默认参数和原图；多选时以所选列表第一张作为当前预览，调整页说明风格缩略图和批量作用范围；页签顺序改为「调整／对话」。已在独立窗口用公开样片核对，并增加导入与多选测试。
- 新增「WorkBuddy / CodeBuddy」本机账号：本机官方 CLI 放在 `~/Library/Application Support/SuiTone/codebuddy/`，同账号已由用户登录；固定 `glm-5v-turbo`。红蓝测试图识别正确，公开人像的真实请求返回匹配目标及调整参数；尚未验证用户的真实对话或其他模型。发送照片前仍须用户在应用内同意；调用消耗账户积分。其他电脑需安装并登录官方 CodeBuddy CLI，不能仅凭安装 WorkBuddy 假定命令行已登录。

- 应用显示名改为「随心修图」，英文及项目目录为 `SuiTone`；保留内部 bundle ID、数据目录和钥匙串服务名。关于包含反馈邮件草稿、开发记录与 GitHub 历史版本，底栏新增版本、更新提示和下载进度。更新组件支持自动检查、确认后下载替换和重开，要求 GitHub SHA-256、匹配版本和 bundle ID、Apple 签名及相同团队；解析和比较有测试。拟用仓库 `chenmozhe008/SuiTone` 尚未创建，也没有正式安装包，真实更新与整套界面仍待验收。正式分发所需的可迁移打包、签名、公证和依赖授权核查仍未完成，见 `docs/RELEASE_READINESS.md`。用户要求先验收，再商量 GitHub 上传。

- **当前施工计划以 `docs/IMAGE_EDIT_ROADMAP.md` 的「2026-10-30 评审调整」节为准**（用户确认按调整后的方案逐项施工）。该节 1–6 项及第二、三轮（选区加减、统一设置、AI 改图面板、按钮带文字、服务只在设置里管、模型用最新、一键复原）已全部完成并提交（系统主体抠图、工具栏按钮与选区轮廓、生成版本数据层、对话生成确认卡、即梦适配器、看图测试），剩下的都需要用户出面（真实密钥、收费调用、试用、两个待决定项），清单在该节末尾。下面几条是上一轮另一个 agent 完成的内容，第 0 节是 10-29 的基线状态。

- **2026-10-30 图片编辑进度**：对话明细折叠、图片工具菜单、选区转移、API 测试状态澄清已做；基础点选抠图可预览和另存透明 PNG，但公开样片头发边缘残留背景。Gemini 仅有未接入 UI 的模拟测试适配器，即梦和生成式模式未实现；具体缺口、验证和下一步见 `docs/IMAGE_EDIT_ROADMAP.md`。
- **当前任务入口**：用户要求整体图片编辑、抠图、两种 AI 模式与 API 设置，先读 `docs/IMAGE_EDIT_ROADMAP.md`；其中勾选状态和实际验证为交接依据。

- 对话支持一次返回最多 12 个独立参数方案：模型根据对话决定直接调整或展示方案，界面生成可点击预览；选用可撤销，照片被后续手动修改时旧方案不能覆盖。三方案端到端仅用公开样片和模拟模型验证，DeepSeek 本轮真实请求未重试；方案不支持修复、画质或参考匹配操作，也不生成或重绘图像。

- 个人自用版：对话选区支持方框、画笔、套索和点选形状，选区可在调整面板中编辑、保存、撤销并用于导出；公开样片的框选已实测保存重开及导出，选区外像素未变。模拟 AI 走通选区对话与复看；本次真实在线模型因额度限制未通过，不能当成实测通过。
- 建议卡片应用后在对话中显示照片、实际参数变化和撤销入口；本机建议依据原图亮度及可用分区筛选，AI 建议仅在授权看图且服务可用时接替。区域分割是自动识别，可能需要查看遮罩核对。
- 风格类型显示为“轻微调整 / 风格化 / 我的风格”；局部区域使用两列入口，保留手动选区。界面已在独立测试窗口检查，不关闭用户正在使用的实例。

## 0. 当前进度与下一步（2026-10-29）

### 已完成（代码已提交，测试通过；标“待试用”的界面用户还没逐项点过）

| 内容 | 状态 | 要点 |
|---|---|---|
| 阶段 1 统一操作层 | 完成 | 第 6 节四个已知问题已修，有测试 |
| 多家 API 接入 | 完成，DeepSeek 实测通过 | `engine/api_providers.py`：Claude 原生；OpenAI、Gemini、通义、豆包、DeepSeek、智谱、Kimi、自定义地址走 OpenAI 兼容。默认模型名只是起点，设置里「测试连接」可拉服务商模型列表。密钥存钥匙串（`Support/Keychain.swift`） |
| 对话必须看图 | 完成 | 用户定：不同意看图就不能用对话；每个服务商同意一次后记住 |
| 阶段 3 界面重排 | 完成，待试用 | 效果图 `output/mockups/stage3-20261029/`（用户确认）。右栏只剩对话／调整；修复、画质在画布工具栏；调整页＝风格（轻微调整／风格化调整／我的风格）→ 光线／颜色／质感三组 → 局部区域 → 参考图；去掉「整批／所选／当前」，选片条多选（含当前）＝所选，否则当前 |
| 引擎新参数 | 完成 | `light`、`vibrance`、`texture`（暗角＋柔光＋颗粒）、`whites`、`blacks`、`local.{区域}.{exposure…feather}`、`/region-at`；分条导出无接缝有测试；AI 操作清单已同步 |
| 修复四种选法 | 完成，待试用 | 画笔／套索／点选物体（大片背景拒绝）／方框；`RemovalOperation` 加 strokes、radius、polygon、point |
| 参考图 | 完成，待试用 | 缩略图带 ✕；匹配强度按差异自动 45%–80% 并说明原因；AI 先判断参考是否合适 |
| 阶段 4 风格库 | 完成，待用户肉眼确认 | `engine/smart.py` 的 `STYLES` 表：轻微调整 10 款、风格化调整 24 款（都带 `texture`），App 从 `/styles` 读列表；对比图 `output/style-review-20261029/`（人像、夜景、逆光、风光、RAW 各一张；RAW 用 raw.pixls.us 的 CC0 索尼 A7M3 样片）|
| 临时文件自动清理 | 完成 | 引擎启动时删掉已退出会话的 `tmp/app-session-*`，识别缓存超 500MB 从旧删起 |
| 其他 | 完成 | 左右滑动对比；缩略图铺满去黑边；回车发送（输入法选字不误发）；CLI 没额度运行中即报错；转圈显示秒数 |

### 未完成 / 待验证

1. **阶段 2 验收没收尾**：20 条固定案例里 04、08、12、20（能力边界）和 14（日出剪影调暖，用户判不通过）未过；原始评分 `output/stage2-score-audit-20261029.json` 是早期快照，后续重测记录在 `docs/archive/RESUME_20261029.md`。重测时区分“同一案例重测”和“换图／换话术的新证据”，不能把未通过改成通过。用户同意这些与后续并行补，不卡进度。
2. 阶段 3 验收已补齐：拖滑块预览 310–420 ms（JPG 与 RAW，含质感＋局部）；1050×720 最小窗口三页无竖排、按钮可达；建议卡片已改成标签式。
3. **AI 对新参数的使用**（局部、质感、参考图判断）只改了提示词和校验，还没用真实对话验证。
4. 钥匙串：旧版临时签名存的密钥，新版读出后会自动重存一次以停止反复弹窗。若用户仍说每次弹，改成本机 0600 文件存储（先跟用户说清安全性差异）。

### 下一步（按用户定的顺序）

1. 等用户看 `output/style-review-20261029/` 的风格对比图，按意见调 `STYLES` 参数。
2. 补阶段 2 剩余验收和 AI 新能力的真实对话验证（上面 1、3 条，需用户的 API 或 CLI 额度）。
3. 阶段 5 对外发行准备（见第 7 节）。

### 开发环境的坑（本机只有命令行工具，没有 Xcode）

- SDK 27 缺 SwiftUI 宏插件、也没有 XCTest：`script/swift_env.sh` 改用 26.5 SDK，测试已改写成 Swift Testing。**跑测试只用 `./script/test.sh`**，不要直接 `swift test`。编辑器里 SourceKit 报的 “StateMacro not found / Cannot find type” 是误报，以实际编译为准。
- `build_and_run.sh` 用 Apple Development 证书签名（钥匙串靠固定签名认 App）；`--build-only` 不关正在用的 App。用户可能开着 App，**重启前先确认**。
- 验收截图不抢鼠标：`open -n -g dist/SuiTone.app --args -libraryDirectory tmp/ui-library -assistantProvider codex -importOnLaunch "a.jpg|b.jpg" -selectCount 2 -openTab adjust -localRegion sky -windowSize 1050x720`（`-assistantProvider codex` 避免读钥匙串在用户屏幕上弹窗），（**必须带 `-libraryDirectory`，否则测试照片会写进用户真实图集**；`-openSheet sync|export`、`-gridOnLaunch`、`-markPicked 0,1` 可直接打开对应界面）**绝不用全屏截图或系统级按键做验收**，只能按窗口号截测试实例，用户可能正在用别的软件。等约 20 秒导入完成后用 `script/window_id.swift`（文件头有编译和用法）取窗口号，`screencapture -l` 截图，再 `kill` 掉这个测试进程。测试样片、截图放项目 `tmp/`，用完移到废纸篓。
- 命令行 `cli.py grade` 的默认参数还是湖水案例那套（水色目标、天空色相默认开启），看真实效果要传 `"enabled":{"water":false,"sky":false,"land":false}`，App 里用的是 `smart.neutral()`。

### 和用户协作（这个项目里用户反复提过的）

- 用户不写代码，语音输入常有错别字，能推断就直接做；界面问题按截图说话，**改界面前先出效果图对齐**，确认后再写代码。
- 界面审美：字别太小（正文至少 callout），提示要醒目（未完成的设置用黄色提示框），一行只说一件事、不用「·」串信息，文案像专业软件不像 AI。
- 不要在用户屏幕上弹钥匙串授权、不要关掉用户开着的 App；需要用户额度的真实 AI 测试留给用户，或先问。
- 用户现在用 DeepSeek API（`deepseek-flash`）测对话；Codex 额度曾用完。
- 公开测试样片可以自己下载使用（用户 2026-10-29 授权），私人照片不发出去。
- 做完一段就提交 git（本地，不 push），汇报区分「实测通过」「代码推断」「待用户试用」。

交接时代码基准：提交 `43edc95` 之后的 HEAD，工作区干净。

---

## 1. 产品是什么

**说一句话或点一个风格，把一组照片调好；结果永远是可以继续拉的滑块，不是重画的图。**

用户要的两种结果：
- **自然**：轻量、真实，修正曝光和颜色，像“拍得好”而不是“修过”；
- **出片**：风格明显，发小红书、朋友圈惊艳，主要靠预设。

使用者分三步走：用户本人自用（现在）→ 开源 → 卖给别人。架构从一开始按三步考虑。

### 和市面产品的区别

| 类型 | 代表 | 问题 |
|---|---|---|
| 生成式 AI 修图 | Google 相册对话修图、Photoshop AI 助手接的 Nano Banana／FLUX、各种“文字改图”App | 整张图重画：细节会变、分辨率受限、一组照片不统一、改完不能拉滑块 |
| 参数式调色 | Lightroom、Apple 照片、醒图滤镜 | 强的难学，简单的不能用话说清复杂需求 |

**随心调色 = 用对话驱动参数式调色。** AI 看懂画面和意图，输出滑块数值和区域调整；原画质、原尺寸、一组能统一、改完能手调。生成式只用于去杂物这类必须补像素的场景（现有 LaMa）。

---

## 2. 借鉴什么

| 来源 | 做法 | 落到本产品 |
|---|---|---|
| Lightroom 快速操作 | 先分析照片，只给相关的一键调整：有人才出“人像”，有天空才出“天空” | **建议卡片**，替代固定的水／天空／土地／人物栏目 |
| Lightroom 自适应预设 + AI 蒙版 | 预设自动对天空、主体分别处理；蒙版带羽化、边缘 | 风格按区域分别作用，用户只感觉点了一个风格 |
| Photoshop AI 助手（2026-03 公测） | 聊天面板；一句话串多步；在照片上画一笔再写要求；语音 | 对话面板；点／圈一块再说；一句话可执行多个操作；语音后置 |
| Photoshop 光线调整层 | 曝光、对比、高光、阴影、白色、黑色一组 | “光线”总滑块的展开内容 |
| Apple 照片 | 总滑块带多项、点三角展开、每组“自动”、按住看原图 | 调整面板结构 |
| 醒图 | 一键出片、收藏滤镜、参考图调风格 | “我的风格”：满意结果或参考图存成自己的预设 |
| VSCO／Apple 摄影风格 | 风格只有一根强度滑块 | 风格卡 |

**不借**：Photoshop 图层体系、Lightroom 图库管理、生成式整图重绘调色、美颜瘦脸液化、节点式界面（达芬奇思路只留在引擎内部）。

---

## 3. 界面

```
┌──────────────────────────────┬────────────────────┐
│ 画布上方：对比｜修复｜画质｜导出   │ [对话] [调整]        │
│                              │                    │
│          照片（主角）          │ 对话视图（默认）       │
│   点一下画面 = 选中该区域        │  建议卡片（按画面生成）  │
│                              │  对话记录＋实际改动     │
│                              │  输入框              │
├──────────────────────────────┴────────────────────┤
│ 选片条（多选 = 改动作用于所选）                          │
└──────────────────────────────────────────────────┘
```

### 对话视图（默认打开）
- 顶部 3–5 张建议卡片，按当前照片内容生成（“天空更通透”“提亮人物”“压一下高光”），点一下直接执行；照片里没有的区域不出卡片。
- 输入要求；或先在照片上点／圈一块再说；参考图拖进来 = “照这张调”。
- 每条 AI 回复列出实际改动（照片名、参数从几到几）和撤销按钮；被撤销后卡片标“已撤销”。改动后在照片上短暂高亮被改区域。

### 调整视图：一个面板三层，默认只显示第一层
1. **风格**：“自然”一组（智能、清透、柔和……）、“出片”一组（青橙电影、暖胶片、复古……）、“我的风格”。一根强度滑块。出片类风格带颗粒、暗角、柔光等质感，不只调颜色。
2. **总滑块**：光线、颜色、质感三根；点三角展开细项（光线 → 曝光／对比／高光／阴影／白色／黑色）。每组有“自动”。
3. **局部**：列出这张照片识别到的区域（不存在的不列），也可在照片上点选；选中后用同一套光线／颜色滑块，带羽化。

三层和对话改的是同一份参数：AI 改完，滑块同步移动到新位置。

### 通用规则
- 不做“简单／专业”模式切换。
- **批量**：删除顶部“整批／所选／当前”三段开关。默认改当前；选片条多选后改动作用于所选；另有“把这张的调整同步到…”。对话说“这几张都…”按所选执行。
- 修复、画质点了才进入对应模式，做完回到原视图。
- 出片信息条、尺寸比例、LUT 在导出窗口里。
- 双击滑块复位；按住画面（或快捷键）看原图。
- 照片永远最大；界面中性灰；不加口号、装饰、编号。

---

## 4. AI 接入

| 方式 | 谁用 | 说明 |
|---|---|---|
| 自带账号（本机已登录的 Codex／Claude Code 等） | 用户本人日常；有订阅的用户 | 用用户自己的额度。保留现有 `engine/assistant.py` 实现，补上发图 |
| API key（用户自填） | 没订阅的用户、对外发行版 | 已实现（`engine/api_providers.py`）：Claude 原生＋OpenAI 兼容层覆盖国内外多家 |
| 本机视觉小模型 | 后置实验，不进主线 | M2／16GB 上 2B–4B 能跑，但审美判断弱、和现有三个模型抢内存、下载 2–3GB 以上 |

要求：
- 两种方式共用一个“引擎”接口，设置里选，App 其他部分不关心底下是哪家。
- **必须看图**：每次附当前预览（长边约 1024px）、选区图、参考图。Codex CLI 有 `--image`；Claude Code 的接法需实测（当前为安全起见关闭了全部工具）。
- 执行后把新预览再给模型看一次，必要时追调，**最多 1 轮**。
- 首次发图前提示会发送到哪个服务。2026-10-29 用户定：**对话调整必须看图**，每个服务商同意一次后记住；不同意则不能用对话（滑块和风格照常），不再有“只发统计摘要”的退路。
- 建议卡片用同一个引擎生成（导入后后台跑一次并缓存）；没配置 AI 时用本地规则，按识别到的区域给固定卡片。
- 对外售卖时，自带账号方式要确认各家条款。

---

## 5. 技术地基：统一操作层

**这是第一件要做的事，后面全部依赖它。**

把所有编辑定义成一张操作清单：应用风格、改总滑块／细项、改某区域、参考匹配、修复（需选区）、降噪、放大、存为我的风格、撤销。
- 风格卡、建议卡片、滑块、对话**全部调用同一套操作**，写进同一个编辑事务和撤销栈。
- AI 只能调用清单里有的操作，清单就是 AI 的能力边界；一句话可以串多个操作。
- **AI 的回复依据执行结果生成**（成功几张、哪些因照片已被改动而跳过），不让模型先宣布成功。
- 分工：视觉模型理解意图和画面；SegFormer 出区域遮罩；Python 引擎处理像素。不让大模型出遮罩或改像素。
- 总滑块到细项的映射、风格的分区域处理，定义在 Python 引擎里，Swift 只显示。

---

## 6. 现有实现：保留什么、改什么、删什么

架构：SwiftUI → 常驻本机 HTTP 服务（随机凭证）→ Python 引擎。照片处理全部本地。

| 部分 | 位置 | 处理 |
|---|---|---|
| 浮点调色、抖动量化、肤色保护、RAW、分条带原尺寸渲染 | `engine/grade.py`、`render.py`、`portrait.py`、`raw.py` | **保留** |
| 区域识别 SegFormer、去杂物 LaMa、放大 Swin2SR、降噪 | `engine/segmentation.py`、`inpaint.py`、`enhance.py` | **保留** |
| 参考匹配 | `engine/match.py` | 按差异自动定强度并说明原因；入口在调整页和对话输入框 |
| 16 款风格 | `engine/smart.py` | 阶段 4 待重做：“出片”扩到 20 款以上并加质感 |
| 局部调整、质感、光线／颜色总滑块 | `engine/grade.py`（`apply_local`、`apply_texture`） | 已实现 |
| API 接入 | `engine/api_providers.py` | 已实现 |
| HTTP 服务、分析与预览缓存 | `engine/service.py` | 保留，按操作清单整理接口 |
| CLI 桥接、JSON Schema、校验、取消 | `engine/assistant.py` | 保留，改成引擎接口的一个实现；Schema 扩展为完整操作清单 |
| 编辑事务、撤销重做、预览调度 | `app/.../Stores/WorkspaceStore.swift` | 保留，作为统一操作层的落点 |
| AI 请求与应用 | `app/.../Stores/WorkspaceAssistant.swift` | 已在统一操作层上 |
| 修复、画质事务 | `Stores/WorkspaceRepair.swift`、`WorkspaceQuality.swift` | 入口在画布工具栏；修复四种选法 |
| 导入、保存记录、导出 | `Stores/WorkspaceFiles.swift`、`Views/ExportSheet.swift` | 保留 |
| 右栏 | `Views/InspectorView.swift`（对话／调整两页＋修复、画质模式）、`AdjustPanel.swift`、`AssistantPanel.swift`、`ChatInputField.swift`、`RepairPanel.swift` | 已按第 3 节重排 |
| 节点、分区面板；顶部作用范围三段开关 | — | 已从界面删除；作用范围改为选片条多选 |

### 已知问题（阶段 1，均已修复，留作背景）
1. **AI 撤销会连带退回画质**（读代码推断，未复现）：`WorkspaceAssistant.swift` 在发送时保存撤销前状态，返回时只比较调色参数、不比较画质。等待期间用户改了画质，撤销 AI 会把画质一起退回。先写测试复现。
2. **撤销后对话卡片不更新**：仍显示“已调整 1 张”和旧数值（证据：`output/ai-product-review-20261028/04-chat-after-undo.png`）。
3. **取消可能无效**：任务 ID 返回前点取消，`cancelChat()` 直接返回。
4. **AI 回复会承诺做不到的事**：如“框选后告诉我就能处理”，但对话没有修复接口。统一操作层 + 依据执行结果生成回复后应消失。

---

## 7. 开发顺序与验收

每个阶段做完先跑验收，通过后再进下一阶段；涉及界面的阶段先出截图给用户确认。

**阶段 1 · 统一操作层 + 事务问题**
- 建操作清单，UI 与 AI 共用；修第 6 节四个问题。
- 验收：AI 能触发降噪、放大、修复（有选区时）、参考匹配；问题 1–3 各有一条自动测试且通过；`./script/test.sh` 全部通过。

**阶段 2 · AI 看图 + 两种接入 + 建议卡片**
- 引擎接口；自带账号补发图；接第一家 API；发图提示开关；执行后复看 1 轮；建议卡片。
- 准备 20 句固定测试话术（含局部“天空太灰”“人脸偏暗”，含“调成小红书那种胶片感”，含做不到的要求），覆盖人像、夜景、风景、逆光、城市 5 类公开照片。
- 验收：方向和区域都对 ≥ 16／20（用户人工打分）；做不到的不返回假操作、不承诺；回复中的改动与实际参数一致；建议卡片不出现照片里没有的区域。

**阶段 3 · 界面重排**
- 先出 3 张静态截图（对话视图、调整三层展开、局部选中）给用户确认，再实现。
- 验收：默认只见照片、选片条、对话；任何地方没有常驻区域栏目和节点面板；不看说明能走通“导入 → 点建议卡片 → 说一句话 → 撤销 → 选出片风格 → 展开光线细调 → 点天空调蓝 → 存为我的风格 → 导出”；滑块暖缓存预览 < 1 秒；最小窗口下中文不竖排、按钮可达。

**阶段 4 · 风格与视觉质量**
- 重做风格库：“自然”求真，“出片”求惊艳（颗粒、暗角、柔光）；“我的风格”保存与套用。
- 跑 APP_SPEC 第 6 节全部用例；风格在人像、夜景、逆光、RAW 上过一遍，用户肉眼确认。

**阶段 5 · 对外发行准备**
- 模型许可证核查：SegFormer 官方权重来自 NVIDIA，许可证疑似限制商用，先查清，必要时换可商用分割模型；LaMa、Swin2SR 逐个核对。
- Python 环境与模型打包、首次启动下载、签名公证；设置页管理账号方式和 API key。
- 导出尺寸比例预设（如小红书 3:4）；LUT 导出最后做。

---

## 8. 工作约束

- Python 只用 `~/.cache/photo-edit/venv/bin/python -B`；不装全局依赖；新增依赖或下载模型前先问用户，说清体积和位置。
- 测试只用 `cases/` 的副本或公开照片，**不覆盖、不修改真实原图**。
- 不悄悄上传照片；任何发图都要用户知情。
- 不把单个案例（湖水色）的参数当全局默认。
- 不自动加编号、装饰、文字；界面不放口号。
- 已有的 `cases/`、`output/`、`tmp/`、`dist/` 不入 git，不清理。
- 改了 engine 先跑 `cli.py grade` 冒烟测试，再跑相关验收用例。
- 汇报区分“实测通过”“代码推断”“待验证”，测试通过不等于视觉验收通过。
- git push、删除文件、改密钥类操作先问用户。

### 常用命令

```bash
cd '~/Coding/Coding Project/SuiTone'
./script/test.sh                              # Swift + Python 测试；本机只有命令行工具，参数见 script/swift_env.sh
bash script/build_and_run.sh --build-only    # 只编译签名，不关正在用的 App
bash script/build_and_run.sh --verify        # 会停掉旧 App 并重启，先确认用户没有未保存的编辑
~/.cache/photo-edit/venv/bin/python -B script/ai_acceptance.py   # 真实调用 CLI，消耗额度
```

应用包：`dist/SuiTone.app`。

---

## 参考来源

- Photoshop AI 助手：[Adobe 帮助](https://helpx.adobe.com/photoshop/desktop/get-started/set-up-toolbars-panels/edit-images-with-ai-assistant.html)、[PetaPixel 2026-03](https://petapixel.com/2026/03/10/photographers-can-now-tell-photoshop-how-to-edit-their-images/)、[光线调整层](https://www.digitalcameraworld.com/photography/software/finally-photoshop-is-giving-light-its-own-non-destructive-layer-and-the-new-tool-looks-a-lot-like-well-loved-lightroom-and-adobe-camera-raw-sliders)
- Lightroom：[快速操作](https://helpx.adobe.com/lightroom-cc/using/actions-lightroom-ios.html)、[网页版更新记录](https://helpx.adobe.com/ie/lightroom/web/whats-new/release-notes.html)
- 醒图：[App Store](https://apps.apple.com/cn/app/id1500526240)
- Google 相册对话修图：[TechCrunch](https://techcrunch.com/2025/09/23/google-photos-users-on-android-can-now-edit-their-photos-by-talking-to-or-texting-the-ai/)
