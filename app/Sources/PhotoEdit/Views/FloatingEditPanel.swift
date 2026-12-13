import SwiftUI

/// 画布内的浮窗，不替换检查器。只有胶囊和面板本身接收鼠标。
struct FloatingEditPanel: View {
    @Bindable var store: WorkspaceStore
    @State private var displacement: CGSize = .zero
    @GestureState private var dragging: CGSize = .zero
    @State private var panelHeight: CGFloat = 0
    @State private var contentHeight: CGFloat = 230
    @State private var options = FloatingEditOptions()
    @State private var minimized = false

    var body: some View {
        GeometryReader { canvas in
            let inset: CGFloat = 18
            let width = max(0, min(326, canvas.size.width - inset * 2))
            let availableHeight = max(0, canvas.size.height - inset * 2)
            if store.floatingEditOpen {
                VStack(spacing: 0) {
                    HStack(spacing: 5) {
                        tab("改图", layers: false)
                        tab("分层", layers: true)
                        Spacer()
                        Image(systemName: "line.3.horizontal")
                            .foregroundStyle(.secondary)
                            .font(.system(size: 11))
                            .frame(minWidth: 40, maxWidth: .infinity, minHeight: 26)
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(coordinateSpace: .named("floating-edit-canvas"))
                                    .updating($dragging) { event, value, _ in value = event.translation }
                                    .onEnded { event in
                                        displacement = bounded(event.translation, canvas.size, width, min(panelHeight, availableHeight))
                                    }
                            )
                            .help("拖动小窗")
                            .accessibilityHidden(true)
                        Button { withAnimation(.easeOut(duration: 0.16)) { minimized.toggle() } } label: {
                            Image(systemName: minimized ? "chevron.up" : "chevron.down").frame(width: 24, height: 24)
                        }.buttonStyle(.plain).foregroundStyle(.secondary)
                            .help(minimized ? "展开改图小窗" : "收起小窗方便在图上标记（不退出标记状态）")
                        Button { minimized = false; store.closeFloatingEdit() } label: {
                            Image(systemName: "xmark").frame(width: 24, height: 24)
                        }.buttonStyle(.plain).foregroundStyle(.secondary)
                            .accessibilityLabel("收起 AI 改图")
                    }.padding(.horizontal, 12).frame(height: 40)
                    if !minimized {
                        Divider()
                        ScrollView {
                            Group {
                                if store.floatingEditLayers { LayerPalette(store: store) }
                                else { AIEditPanel(store: store, compactOptions: options) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { contentHeight = $0 }
                        }.scrollBounceBehavior(.basedOnSize)
                            .frame(height: min(contentHeight, max(0, availableHeight - 41)))
                    }
                }
                .frame(width: width)
                .background(Color(white: 0.15), in: RoundedRectangle(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.12)).allowsHitTesting(false) }
                .shadow(color: .black.opacity(0.42), radius: 16, x: 0, y: 8)
                .background {
                    GeometryReader { size in
                        Color.clear
                            .onChange(of: size.size.height, initial: true) { _, height in panelHeight = height }
                    }.allowsHitTesting(false)
                }
                .offset(bounded(dragging, canvas.size, width, min(panelHeight, availableHeight)))
                .padding(inset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            } else {
                Button { store.openFloatingEdit() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkle").foregroundStyle(ToolAccent.ai.text)
                        Text("AI 改图")
                    }
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 12).frame(height: 28)
                    .background(ToolAccent.idleFill, in: Capsule())
                    .overlay { Capsule().strokeBorder(ToolAccent.idleBorder) }
                }.buttonStyle(.plain)
                    .disabled(store.controlsBlocked || store.current == nil || store.current?.isMissing == true)
                    .padding(inset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
        }
        .coordinateSpace(name: "floating-edit-canvas")
        .onChange(of: store.currentID) { _, _ in options.references.removeAll() }
    }

    private func tab(_ title: String, layers: Bool) -> some View {
        let selected = store.floatingEditLayers == layers
        return Button {
            if layers && store.repairEnabled && store.selectionForAI { store.endFloatingSelection() }
            if !layers {
                store.exitLayerScope()
                store.floatingEditLayers = false
                store.beginFloatingSelection()
            } else {
                store.floatingEditLayers = true
            }
            minimized = false
        } label: {
            Text(title).font(.callout.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.white : .secondary)
                .padding(.horizontal, 10).frame(height: 26)
                .background(selected ? ToolAccent.idleFill : .clear, in: RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func bounded(_ delta: CGSize, _ canvas: CGSize, _ width: CGFloat, _ height: CGFloat) -> CGSize {
        let horizontal = max(0, canvas.width - width - 36)
        let vertical = max(0, canvas.height - height - 36)
        return CGSize(width: min(0, max(-horizontal, displacement.width + delta.width)),
                      height: min(0, max(-vertical, displacement.height + delta.height)))
    }
}
