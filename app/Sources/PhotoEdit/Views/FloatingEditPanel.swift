import SwiftUI

/// 右栏「AI 改图」全高宽敞工作区（支持自由拉宽 340~520px），顶部双切「即梦 / AI 改图」与「分层画布」。
struct AIEditWorkspacePanel: View {
    @Bindable var store: WorkspaceStore
    @State private var options = FloatingEditOptions()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                subTab("生成与改图", icon: "sparkles", layers: false)
                subTab("分层画布", icon: "square.3.layers.3d", layers: true)
            }
            .padding(3)
            .appleGlassCapsule()
            .padding(.horizontal, 12).padding(.vertical, 8)
            AppleHairline()
            ScrollView {
                Group {
                    if store.floatingEditLayers {
                        LayerPalette(store: store)
                    } else {
                        AIEditPanel(store: store, compactOptions: options)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
        }
        .onChange(of: store.currentID) { _, _ in options.references.removeAll() }
    }

    private func subTab(_ title: String, icon: String, layers: Bool) -> some View {
        let selected = store.floatingEditLayers == layers
        return Button {
            if layers {
                store.finishAnnotationText()
                store.repairEnabled = false
                store.floatingEditLayers = true
            } else {
                store.exitLayerScope()
                store.floatingEditLayers = false
                store.selectionForAI = true
                store.repairEnabled = false
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? (layers ? ToolAccent.blue.text : ToolAccent.ai.text) : Color.white.opacity(0.58))
                Text(title)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.white : Color.white.opacity(0.68))
            }
            .frame(maxWidth: .infinity).frame(height: 27)
            .background(selected ? Color.white.opacity(0.15) : Color.clear, in: Capsule())
            .overlay(Capsule().strokeBorder(selected ? Color.white.opacity(0.18) : Color.clear, lineWidth: 0.65))
            .contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Adobe Photoshop 风格画布底部极薄上下文工具条：
/// 仅在「AI 改图」模式下居中浮于照片下沿，绝不遮挡画面主体，且支持自由拖动。
struct CanvasContextualBar: View {
    @Bindable var store: WorkspaceStore
    @State private var offset: CGSize = .zero
    @GestureState private var dragging: CGSize = .zero

    private struct BarTool: Identifiable {
        let id: String
        let title: String
        let icon: String
        let tip: String
    }

    private var tools: [BarTool] {
        if store.supportsJimengSelection {
            return [
                BarTool(id: "mark", title: "标记", icon: "plus.viewfinder", tip: "点一下标出物件，拖一下框出区域，自动编号「标记1」"),
                BarTool(id: "brush", title: "画笔", icon: "paintbrush.pointed", tip: "涂抹要改的位置"),
                BarTool(id: "lasso", title: "圈选", icon: "lasso", tip: "沿边缘圈一圈，松手闭合"),
                BarTool(id: "ink", title: "涂画", icon: "pencil.tip", tip: "在画面上画线说明修改方向"),
                BarTool(id: "arrow", title: "箭头", icon: "arrow.up.right", tip: "拖出箭头指出修改位置"),
                BarTool(id: "text", title: "文字", icon: "character.textbox", tip: "双击空白写批注文字"),
            ]
        }
        return [
            BarTool(id: "box", title: "方框", icon: "rectangle.dashed", tip: "拖出方框限定修改区域"),
            BarTool(id: "brush", title: "画笔", icon: "paintbrush.pointed", tip: "涂抹要改的位置"),
            BarTool(id: "lasso", title: "套索", icon: "lasso", tip: "沿外沿圈选区域"),
            BarTool(id: "object", title: "点选", icon: "hand.point.up.left", tip: "点一下自动选中物体轮廓"),
        ]
    }

    private var hasAnyMarks: Bool {
        !store.selectionParts.isEmpty || !store.aiAnnotations.isEmpty
    }

    var body: some View {
        VStack {
            Spacer()
            HStack(spacing: 4) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5).frame(height: 26)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture()
                            .updating($dragging) { value, state, _ in state = value.translation }
                            .onEnded { value in
                                offset = CGSize(width: offset.width + value.translation.width,
                                                height: offset.height + value.translation.height)
                            }
                    )
                    .help("拖动工具条位置")

                if store.floatingEditLayers {
                    layerControls
                } else {
                    markingControls
                }
            }
            .padding(.horizontal, 9).padding(.vertical, 6)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 11))
            .background(Color(white: 0.10).opacity(0.72), in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.white.opacity(0.15)))
            .shadow(color: .black.opacity(0.55), radius: 18, y: 8)
            .offset(x: offset.width + dragging.width, y: offset.height + dragging.height)
            .padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var markingControls: some View {
        ForEach(tools) { tool in
            let active = store.repairEnabled && store.selectionForAI && store.repairTool == tool.id
            Button {
                if active {
                    store.finishAnnotationText()
                    store.repairEnabled = false
                } else {
                    store.openAISelection()
                    store.repairTool = tool.id
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: tool.icon).font(.system(size: 11, weight: .medium))
                    Text(tool.title).font(.caption.weight(active ? .semibold : .regular))
                }
                .foregroundStyle(active ? Color.white : Color(white: 0.80))
                .padding(.horizontal, 8).frame(height: 26)
                .background(active ? Color(red: 0.18, green: 0.42, blue: 0.57) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
            }.buttonStyle(.plain).help(tool.tip)
        }

        if store.supportsJimengSelection && store.repairEnabled && ["ink", "arrow", "text"].contains(store.repairTool) {
            Divider().frame(height: 16).padding(.horizontal, 2)
            HStack(spacing: 5) {
                ForEach(["red", "yellow", "green", "blue", "white"], id: \.self) { color in
                    let tint: Color = ["red": .red, "yellow": .yellow, "green": .green, "blue": .cyan, "white": .white][color] ?? .white
                    Button { store.changeAnnotationColor(color) } label: {
                        Circle().fill(tint).frame(width: 13, height: 13)
                            .overlay(Circle().stroke(.white, lineWidth: store.annotationColor == color ? 1.8 : 0))
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 2)
        } else if store.repairEnabled && store.repairTool == "brush" {
            Divider().frame(height: 16).padding(.horizontal, 2)
            ProSliderTrack(value: $store.brushSize, range: 0.005...0.08, title: "笔刷", reset: 0.025, onEnd: {})
                .frame(width: 68)
                .help("笔刷大小")
        }

        if store.repairEnabled && !["mark", "ink", "arrow", "text"].contains(store.repairTool) {
            Divider().frame(height: 16).padding(.horizontal, 2)
            HStack(spacing: 2) {
                Button { store.selectionSubtract = false } label: {
                    Image(systemName: "plus").font(.system(size: 10, weight: .bold))
                        .foregroundStyle(!store.selectionSubtract ? Color.white : Color.secondary)
                        .frame(width: 22, height: 22)
                        .background(!store.selectionSubtract ? Color(red: 0.22, green: 0.54, blue: 0.96).opacity(0.75) : Color.clear, in: Capsule())
                }.buttonStyle(.plain).help("加选区域")
                Button { store.selectionSubtract = true } label: {
                    Image(systemName: "minus").font(.system(size: 10, weight: .bold))
                        .foregroundStyle(store.selectionSubtract ? Color.white : Color.secondary)
                        .frame(width: 22, height: 22)
                        .background(store.selectionSubtract ? Color.orange.opacity(0.75) : Color.clear, in: Capsule())
                }.buttonStyle(.plain).help("擦除选区（按住 ⌥ 也可临时切换）")
            }
            .padding(2)
            .appleGlassCapsule()
        }

        if hasAnyMarks || store.canUndoMarkup || store.canRedoMarkup {
            Divider().frame(height: 16).padding(.horizontal, 2)
            Button {
                store.undoMarkup()
            } label: {
                Image(systemName: "arrow.uturn.backward").font(.system(size: 11))
                    .foregroundStyle(store.canUndoMarkup ? Color.white.opacity(0.86) : Color.white.opacity(0.28))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(!store.canUndoMarkup).help("撤销上一步标记（⌘Z）")
            Button {
                store.redoMarkup()
            } label: {
                Image(systemName: "arrow.uturn.forward").font(.system(size: 11))
                    .foregroundStyle(store.canRedoMarkup ? Color.white.opacity(0.86) : Color.white.opacity(0.28))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(!store.canRedoMarkup).help("反撤回 / 重做（⇧⌘Z）")
            if hasAnyMarks {
                Button {
                    store.clearAllMarkupWithUndo()
                } label: {
                    Image(systemName: "trash").font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help("清空全部标记与批注（⌘Z 可撤销）")
            }
        }
    }

    @ViewBuilder
    private var layerControls: some View {
        if let active = store.activeLayer {
            Text("\(active.name) · 直接拖动")
                .font(.caption).foregroundStyle(Color(red: 0.62, green: 0.86, blue: 1))
                .padding(.horizontal, 6)
            Divider().frame(height: 16)
            Button {
                store.setLayerScope(active)
            } label: {
                Text("仅调此层").font(.caption.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8).frame(height: 26)
                    .background(Color(red: 0.18, green: 0.42, blue: 0.57), in: RoundedRectangle(cornerRadius: 7))
            }.buttonStyle(.plain)
            Button {
                store.flipLocalShadow()
            } label: {
                Label(store.layerRecipe?.shadow == true ? "取消投影" : "融合光影", systemImage: "sparkles").font(.caption.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8).frame(height: 26)
                    .background(ToolAccent.ai.fill, in: RoundedRectangle(cornerRadius: 7))
            }.buttonStyle(.plain).disabled(store.layerTask != nil || store.controlsBlocked)
            Button {
                store.editLayer(active.id, title: "复位图层") { $0.x = 0; $0.y = 0; $0.scale = 1 }
            } label: {
                Text("复位").font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 6).frame(height: 26)
            }.buttonStyle(.plain)
        } else {
            Text("在右侧点击「本机分层」或「AI 拆层」开始编辑图层")
                .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 6)
        }
    }
}
