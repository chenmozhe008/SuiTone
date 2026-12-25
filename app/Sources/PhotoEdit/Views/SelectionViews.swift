import SwiftUI

/// 选区的工具卡片：选法、添加／减去、笔刷大小、撤销一笔、清除。
/// 以前这块压在照片上方，挡画面、选中了也看不出来；现在放在右栏。
/// 选中态只有一种样子（蓝色实底 + 亮边），选法和添加／减去共用，
/// 不再一个蓝一个绿——那会让人以为两种颜色代表两种不同的东西。
struct SelectionToolsCard: View {
    @Bindable var store: WorkspaceStore

    private var tools: [(id: String, title: String, icon: String, hint: String)] {
        if store.selectionForAI && store.supportsJimengSelection {
            return [
                ("mark", "标记", "plus.viewfinder", "点一下标出物件，拖一下框出区域；每处自动编号，提示词里可以用「标记1」「标记2」分别指代。"),
                ("brush", "画笔", "paintbrush.pointed.fill", "涂出要改的位置。"),
                ("lasso", "圈选", "lasso", "沿边缘圈一圈，松手自动闭合。"),
                ("ink", "涂画", "pencil.tip", "在画面上画线，用颜色或形状向 AI 说明要求。"),
                ("arrow", "箭头", "arrow.up.right", "拖出箭头，指出要修改的位置。"),
                ("text", "文字", "textformat", "双击空白写字，回车结束；拖动文字可移动，双击修改。")
            ]
        }
        return [
        ("brush", "画笔", "paintbrush.pointed.fill", "在要处理的地方涂抹，可以分几笔涂。"),
        ("lasso", "套索", "lasso", "沿外沿圈一圈，松手自动闭合。"),
        ("object", "点选", "hand.point.up.left.fill", "点一下要选中的人或物，自动找出轮廓。"),
        ("box", "方框", "rectangle.dashed", "拖出一个方框，只处理框里的内容。")
        ]
    }

    private var hint: String {
        tools.first { $0.id == store.repairTool }?.hint ?? ""
    }

    /// 选中的那条（必须真是文字）：颜色、改字、删除都按它来。
    private var activeTextIndex: Int? {
        guard let index = store.activeAnnotationIndex, store.aiAnnotations.indices.contains(index),
              store.aiAnnotations[index].kind == "text" else { return nil }
        return index
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(store.selectionForAI && store.supportsJimengSelection ? "即梦选区定位" : "选法").font(.callout.weight(.semibold))
                Spacer()
                if !store.selectionParts.isEmpty {
                    Text("已画 \(store.selectionParts.count) 笔")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: store.selectionForAI && store.supportsJimengSelection ? 3 : 2), spacing: 6) {
                ForEach(tools, id: \.id) { tool in
                    toolButton(tool.id, title: tool.title, icon: tool.icon)
                }
            }
            Text(hint).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if store.selectionForAI && store.supportsJimengSelection {
                HStack {
                    Text("批注颜色").font(.caption)
                    ForEach(["red", "yellow", "green", "blue", "white"], id: \.self) { color in
                        let tint: Color = ["red": .red, "yellow": .yellow, "green": .green, "blue": .cyan, "white": .white][color] ?? .white
                        Button {
                            store.changeAnnotationColor(color)
                        } label: {
                            Circle().fill(tint).frame(width: 18, height: 18)
                                .overlay(Circle().stroke(.white, lineWidth: store.annotationColor == color ? 2 : 0))
                        }.buttonStyle(.plain).help(color)
                    }
                }
                if !store.aiAnnotations.isEmpty {
                    HStack {
                        Text("批注 \(store.aiAnnotations.count) 笔").font(.caption)
                        if activeTextIndex != nil {
                            Button("删除选中文字") { store.deleteActiveAnnotationText() }.buttonStyle(.link)
                        }
                        Button("撤销") { store.undo() }.buttonStyle(.link).disabled(!store.canUndo && store.editingAnnotationIndex == nil)
                        Button("清除批注") { store.clearAnnotations() }.buttonStyle(.link)
                    }
                }
                Text("批注只发送给 AI，不直接写入原图；请在编辑要求中说明如何使用。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if store.selectionForAI && store.supportsJimengSelection && !store.selectionParts.isEmpty {
                Text(store.selectionParts.contains(where: { $0.point != nil && !$0.subtract })
                     ? "点标记交由模型判断范围，生成时其他位置也可能变化。"
                     : (store.aiSelectionGuidance == "marked" ? "发给即梦的是带青色标记的副本，生成后按选区及附近合成。" : "每个标记按编号转成坐标发给即梦；提示词里写「标记1」「标记2」即可分别指代。"))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            // 添加／减去只对画笔、圈选等选区蒙版有意义；编号标记与批注不显示。
            if !["mark", "ink", "arrow", "text"].contains(store.repairTool) { SegmentedChoice(options: [
                .init(value: false, title: "加选", icon: "plus", help: "把这一笔画进选区"),
                .init(value: true, title: "擦除", icon: "minus", help: "从选区里挖掉这一笔（按住 ⌥ 也能临时切换）")
            ], selection: $store.selectionSubtract, height: 34, disabled: store.busy) }

            if store.repairTool == "brush" {
                HStack(spacing: 10) {
                    Text("笔刷").font(.callout).foregroundStyle(.secondary)
                    ProSliderTrack(value: $store.brushSize, range: 0.005...0.08, title: "笔刷", reset: 0.025, onEnd: {})
                    Text("\(Int(store.brushSize * 1000))").font(.callout).monospacedDigit()
                        .foregroundStyle(.secondary).frame(width: 30, alignment: .trailing)
                }
            }

            HStack(spacing: 8) {
                sideButton("撤销", icon: "arrow.uturn.backward", enabled: store.canUndoMarkup) {
                    store.undoMarkup()
                }
                sideButton("重做", icon: "arrow.uturn.forward", enabled: store.canRedoMarkup) {
                    store.redoMarkup()
                }
                sideButton("清空", icon: "trash", enabled: !store.selectionParts.isEmpty || !store.aiAnnotations.isEmpty) {
                    store.clearAllMarkupWithUndo()
                }
            }
        }
        .padding(14)
        .background(Color(white: 0.19), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.09)))
    }

    /// 选法与添加／减去共用同一套按钮样式：只有「选中／没选中」两种样子，
    /// 不再按按钮的语义换颜色，避免同一张卡片里出现两种强调色。
    private func toolButton(_ id: String, title: String, icon: String) -> some View {
        let selected = store.repairTool == id
        return Button { store.repairTool = id } label: {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                Text(title).font(.callout.weight(selected ? .semibold : .regular))
            }
            .frame(maxWidth: .infinity).frame(height: store.selectionForAI && store.supportsJimengSelection ? 44 : 52)
            .chipStyle(selected)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .disabled(store.busy)
    }

    private func sideButton(_ title: String, icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.callout)
                .frame(maxWidth: .infinity).frame(height: 30)
                .background(ToolAccent.idleFill, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(ToolAccent.idleBorder))
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? Color.white.opacity(0.9) : Color.white.opacity(0.3))
        .disabled(!enabled || store.busy)
        .help(title == "撤销一笔" ? "去掉最后画的一笔" : "清掉全部选区，重新画")
    }
}

/// 卡片里所有按钮共用的外观：选中＝蓝色实底 + 亮边，没选中＝同一块灰底。
private struct ChipStyle: ViewModifier {
    var active: Bool
    var corner: CGFloat = 9

    func body(content: Content) -> some View {
        content
            .foregroundStyle(active ? Color.white : Color.white.opacity(0.72))
            .background {
                if active {
                    RoundedRectangle(cornerRadius: corner).fill(ToolAccent.blue.fill)
                } else {
                    RoundedRectangle(cornerRadius: corner).fill(ToolAccent.idleFill)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: corner)
                    .stroke(active ? ToolAccent.blue.border : ToolAccent.idleBorder,
                            lineWidth: active ? 1.2 : 0.8)
            }
    }
}

private extension View {
    func chipStyle(_ active: Bool, corner: CGFloat = 9) -> some View {
        modifier(ChipStyle(active: active, corner: corner))
    }
}

/// 「选区」工具的右栏：怎么画、画了哪几笔、拿这个选区去做什么，已保存的选区可再打开。
struct SelectionPanel: View {
    @Bindable var store: WorkspaceStore
    private var saved: [String] { store.current?.parameters.manualMasks.keys.sorted() ?? [] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if store.selectionForAI {
                    // 标题和「返回 AI 改图」都在右栏顶上那一行，这里只留一句怎么画，
                    // 免得同一个动作出现两个按钮、标题也写两遍。
                    Text(store.supportsJimengSelection
                         ? "点一下标物件，拖一下框区域，每处自动编号；标完点上面的「返回 AI 改图」写要求。"
                         : "涂或圈出要改的地方，也可以点选物件；画完点上面的「返回 AI 改图」写要求。")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                SelectionToolsCard(store: store)
                if store.selectionForAI && !store.supportsJimengSelection {
                    Text("这家模型只认软件选区：把它当遮罩用，编号和「标记1」这类写法只在即梦的新型号里出现。")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if !store.selectionParts.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(store.selectionParts.enumerated()), id: \.offset) { index, part in
                            HStack(spacing: 8) {
                                Text(part.subtract ? "−" : (store.selectionForAI && store.supportsJimengSelection && part.isNumberedAIMarker
                                     ? "\(store.selectionParts.prefix(index).filter(\.isNumberedAIMarker).count + 1)" : "+"))
                                    .font(.system(size: 10, weight: .bold)).monospacedDigit()
                                    .foregroundStyle(part.subtract ? Color.white.opacity(0.8) : Color(red: 0.03, green: 0.16, blue: 0.19))
                                    .frame(width: 18, height: 18)
                                    .background(Circle().fill(part.subtract ? Color(white: 0.42) : Color(red: 0.36, green: 0.9, blue: 1)))
                                Text(part.kind)
                                Image(systemName: part.subtract ? "minus.circle.fill" : "plus.circle.fill")
                                    .foregroundStyle(Color.white.opacity(0.45))
                                Text(part.subtract ? "减去" : "添加").foregroundStyle(.secondary)
                            }.font(.callout)
                        }
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text("用这个选区").font(.callout.weight(.semibold))
                        HStack(spacing: 8) {
                            action("局部调色", "slider.horizontal.3") { store.useSelectionForLocal() }
                            action("移除", "bandage") { store.inspectorTab = "repair" }
                            // 已经在 AI 改图流程里：再给一个「AI 局部改图」既是原地打转，
                            // 也是画面上唯一一块紫色实底，看着像这页还停在 AI 改图。
                            if !store.selectionForAI {
                                action("AI 局部改图", "sparkles", highlighted: true) {
                                    store.openFloatingEdit()
                                    store.floatingEditLayers = false
                                    store.exitLayerScope()
                                }
                            }
                        }
                        if store.editingSelectionKey != nil {
                            Text("正在编辑已保存的选区，点「局部调色」会更新它。").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if !saved.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("已保存的选区").font(.callout.weight(.semibold))
                        FlowLayout(spacing: 8) {
                            ForEach(Array(saved.enumerated()), id: \.element) { index, key in
                                Button { store.editSavedSelection(key) } label: {
                                    Text("选区 \(index + 1)" + (store.editingSelectionKey == key ? "（编辑中）" : ""))
                                        .font(.callout).padding(.horizontal, 11).padding(.vertical, 6)
                                        .background(store.editingSelectionKey == key ? Color(red: 0.24, green: 0.31, blue: 0.48) : Color(white: 0.22), in: Capsule())
                                }.buttonStyle(.plain)
                            }
                        }
                        Text("点开可以继续加减。").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.padding(16).disabled(store.controlsBlocked)
        }
    }

    private func action(_ title: String, _ icon: String, highlighted: Bool = false, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 4) { Image(systemName: icon); Text(title).font(.callout).lineLimit(1).minimumScaleFactor(0.8) }
                .frame(maxWidth: .infinity).padding(.vertical, 10)
                .foregroundStyle(highlighted ? Color.white : Color.primary)
                .background(highlighted ? Color(red: 0.40, green: 0.27, blue: 0.66) : Color(white: 0.22), in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
