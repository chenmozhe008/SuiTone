import SwiftUI

/// macOS 左侧分栏完整偏好设置中心：通用与画布、对话与审美、AI 改图、导出与直播、快捷键。
struct SettingsSheet: View {
    @Bindable var store: WorkspaceStore
    @State private var selectedProvider = ""
    private var tab: Binding<String> { Binding(get: { store.settingsTab ?? "general" }, set: { store.settingsTab = $0 }) }
    private func close() { store.settingsTab = nil }

    private struct NavItem: Identifiable {
        let id: String
        let title: String
        let icon: String
    }

    private let navItems: [NavItem] = [
        NavItem(id: "general", title: "通用与画布", icon: "macwindow"),
        NavItem(id: "chat", title: "AI 对话", icon: "bubble.left.and.bubble.right"),
        NavItem(id: "image", title: "AI 改图", icon: "sparkles"),
        NavItem(id: "export", title: "导出与直播", icon: "square.and.arrow.up"),
        NavItem(id: "models", title: "本地模型", icon: "square.and.arrow.down"),
        NavItem(id: "shortcuts", title: "快捷键", icon: "keyboard"),
    ]

    var body: some View {
        HStack(spacing: 0) {
            // 左侧 macOS 风格导航栏
            VStack(alignment: .leading, spacing: 4) {
                Text("设置")
                    .font(.system(size: 16, weight: .semibold))
                    .padding(.horizontal, 10).padding(.top, 18).padding(.bottom, 10)
                ForEach(navItems) { item in
                    let active = tab.wrappedValue == item.id
                    Button {
                        tab.wrappedValue = item.id
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: item.icon)
                                .font(.system(size: 12.5, weight: .medium))
                                .frame(width: 18)
                                .foregroundStyle(active ? Color.white : (item.id == "image" ? ToolAccent.ai.text : Color.secondary))
                            Text(item.title).font(.callout.weight(active ? .semibold : .regular))
                            Spacer()
                        }
                        .foregroundStyle(active ? Color.white : Color(white: 0.80))
                        .padding(.horizontal, 11).frame(height: 32)
                        .background(active ? Color(red: 0.22, green: 0.54, blue: 0.96).opacity(0.62) : Color.clear, in: Capsule())
                        .overlay(Capsule().strokeBorder(active ? Color.white.opacity(0.24) : Color.clear, lineWidth: 0.65))
                        .contentShape(Capsule())
                    }.buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(width: 176)
            .background(Color(white: 0.12))

            Divider()

            // 右侧内容区
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Text(navItems.first(where: { $0.id == tab.wrappedValue })?.title ?? "设置")
                        .font(.title3.weight(.semibold))
                    if tab.wrappedValue == "chat" || tab.wrappedValue == "image" {
                        badge
                    }
                    Spacer()
                    Button("完成", action: close)
                        .buttonStyle(GlassPrimaryButtonStyle(tint: Color(red: 0.22, green: 0.54, blue: 0.96)))
                        .keyboardShortcut(.cancelAction)
                }
                .padding(.horizontal, 22).padding(.top, 16).padding(.bottom, 12)
                Divider()

                switch tab.wrappedValue {
                case "general": generalView
                case "chat": chat
                case "image":
                    ScrollView {
                        ImageServiceSheet(store: store, done: close)
                    }
                case "export": exportAndLiveView
                case "models": LocalModelsSettingsView(store: store)
                case "shortcuts": shortcutsView
                default: generalView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .background(Color(white: 0.15))
        }
        .frame(width: 940, height: 620)
        .preferredColorScheme(.dark)
    }

    // MARK: 1. 通用与画布

    private var generalView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                settingsCard("画布外观与衬底") {
                    VStack(alignment: .leading, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("画布背景明暗").font(.callout.weight(.medium))
                            Text("深炭黑衬底能更好地判断照片暗部层次与色彩准确度。").font(.system(size: 13)).foregroundStyle(Color(white: 0.75))
                        }
                        SegmentedChoice(options: [
                            .init(value: "charcoal", title: "深炭黑"),
                            .init(value: "neutral", title: "中性深灰"),
                            .init(value: "soft", title: "柔和灰")
                        ], selection: $store.canvasBackdrop, height: 34)
                    }
                    Divider().opacity(0.4)
                    Toggle("在调整页顶部显示实时 RGB 直方图", isOn: $store.showHistogram)
                    Toggle("默认收起底部胶片条（给照片更大视野）", isOn: $store.filmstripCollapsed)
                }

                settingsCard("清晰度与缩放") {
                    VStack(alignment: .leading, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("工作预览清晰度").font(.callout.weight(.medium))
                            Text("拖动滑块时采用 1080px 流畅代理，松手后自动切换为下方高清预览（新导入或重启后生效）。")
                                .font(.system(size: 13)).foregroundStyle(Color(white: 0.75))
                        }
                        SegmentedChoice(options: [
                            .init(value: 1200, title: "极速 1200px"),
                            .init(value: 1800, title: "高清 1800px"),
                            .init(value: 2400, title: "超清 2400px")
                        ], selection: $store.previewEdge, height: 34)
                    }
                    Divider().opacity(0.4)
                    VStack(alignment: .leading, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("双击照片缩放倍率").font(.callout.weight(.medium))
                            Text("在画布上双击照片时，快速在「整图」和这个放大倍率之间切换。").font(.system(size: 13)).foregroundStyle(Color(white: 0.75))
                        }
                        SegmentedChoice(options: [
                            .init(value: 1.5, title: "1.5×"),
                            .init(value: 2.0, title: "2×"),
                            .init(value: 3.0, title: "3×")
                        ], selection: $store.doubleClickZoom, height: 34)
                    }
                }
            }.padding(22)
        }
    }

    // MARK: 4. 导出与直播

    private var exportAndLiveView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                settingsCard("默认导出参数") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("输出格式").font(.callout.weight(.medium))
                        SegmentedChoice(options: [
                            .init(value: "jpeg", title: "JPEG"),
                            .init(value: "png", title: "PNG"),
                            .init(value: "psd", title: "PSD 分层")
                        ], selection: Binding(
                            get: { store.exportOptions.format ?? "jpeg" },
                            set: { store.exportOptions.format = $0 }
                        ), height: 34)
                    }
                    Divider().opacity(0.4)
                    HStack {
                        Text("JPEG 品质").font(.callout)
                        Spacer()
                        ProSliderTrack(value: Binding(
                            get: { Double(store.exportOptions.quality) },
                            set: { store.exportOptions.quality = Int(round($0)) }
                        ), range: 70...100, title: "JPEG 品质", reset: 94, onEnd: {})
                            .frame(width: 180)
                        Text("\(store.exportOptions.quality)%").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                    }
                    Divider().opacity(0.4)
                    Toggle("导出时保留拍摄元数据（EXIF / 相机与镜头信息）", isOn: $store.exportOptions.metadata)
                }

                settingsCard("照片直播与批量") {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("照片直播热文件夹与 5 场景活动方案本").font(.callout.weight(.medium))
                            Text("支持 4 路后台并发渲染、自动水平拉直、LED 大屏防死白与轻量人像匀肤。")
                                .font(.system(size: 13)).foregroundStyle(Color(white: 0.75))
                        }
                        Spacer()
                        Button("打开照片直播…") {
                            close()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { store.showPhotoLive = true }
                        }.buttonStyle(MatteActionStyle())
                    }
                }
            }.padding(22)
        }
    }

    // MARK: 5. 快捷键

    private var shortcutsView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                settingsCard("修图与预览") {
                    shortcutRow("按住或点按 \\", "切换查看原图")
                    shortcutRow("双击照片", "在「整图」与放大倍率之间切换")
                    shortcutRow("双指捏合", "无级缩放画布（最高 4×）")
                    shortcutRow("⌘Z / ⇧⌘Z", "撤销 / 重做（覆盖调色、改图与分层）")
                    shortcutRow("⌘,", "打开设置")
                }
                settingsCard("选片与批量") {
                    shortcutRow("← / →", "切换上一张 / 下一张照片")
                    shortcutRow("P / X / U", "标记留用 / 排除 / 取消标记")
                    shortcutRow("⇧⌘S", "批量同步调色设置到所选照片")
                    shortcutRow("回车（裁切/复核）", "确认裁切 或 直播待复核通过放行")
                }
            }.padding(22)
        }
    }

    private func shortcutRow(_ key: String, _ desc: String) -> some View {
        HStack {
            Text(desc).font(.system(size: 13.5)).foregroundStyle(Color(white: 0.85))
            Spacer()
            Text(key).font(.system(size: 12.5, weight: .medium, design: .monospaced))
                .foregroundStyle(Color(white: 0.90))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Color(white: 0.24), in: RoundedRectangle(cornerRadius: 5))
        }
    }

    private func settingsCard<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(white: 0.77))
            VStack(alignment: .leading, spacing: 10) {
                content()
            }
            .padding(14)
            .background(Color(white: 0.18), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.06), lineWidth: 1))
        }
    }

    private var badge: some View {
        let (text, ok): (String, Bool) = {
            if tab.wrappedValue == "image" { return store.imageServiceReady ? ("已配置", true) : ("未配置", false) }
            guard store.assistantReady else { return ("未配置", false) }
            if !store.usesAPI { return ("已配置", true) }
            switch store.visionChecks[store.assistantProvider + "|" + (store.apiCredentials?.model ?? "")] {
            case true?: return ("已配置　能看图", true)
            case false?: return ("已配置　看不了图", false)
            default: return ("已配置　看图未验证", true)
            }
        }()
        return Text(text).font(.caption.weight(.medium)).padding(.horizontal, 9).padding(.vertical, 3)
            .foregroundStyle(ok ? Color.green : Color.yellow)
            .background((ok ? Color.green : Color.yellow).opacity(0.15), in: Capsule())
    }

    @ViewBuilder private var chat: some View {
        HStack(alignment: .top, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    group("本机账号（用你的订阅）", store.providers.filter { !$0.isAPI })
                    group("API 密钥（按用量付费）", store.providers.filter(\.isAPI))
                }.padding(12)
            }.frame(width: 238).background(Color(white: 0.13))
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if let provider = store.providers.first(where: { $0.id == selectedProvider }) {
                            detail(provider)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("我的审美偏好（可选）").font(.callout.weight(.semibold))
                    TextField("例如：偏爱自然通透电影感，不要高饱和网红滤镜，肤色干净不发黄", text: $store.tastePreference)
                        .textFieldStyle(.roundedBorder)
                        .font(.callout)
                    Text("每次口述调色都会自动参考这句话，随时可改。").font(.system(size: 13)).foregroundStyle(Color(white: 0.75))
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
                .background(Color(white: 0.135))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        }
        .onAppear { if selectedProvider.isEmpty { selectedProvider = store.assistantProvider } }
    }

    private func group(_ title: String, _ providers: [AssistantProvider]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Color(white: 0.56))
                .padding(.horizontal, 9).padding(.top, 8).padding(.bottom, 2)
            ForEach(providers) { provider in
                let isSelected = selectedProvider == provider.id
                let st = state(provider)
                Button { selectedProvider = provider.id } label: {
                    HStack(spacing: 8) {
                        Text(provider.title)
                            .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? Color.white : Color(white: 0.86))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(st.text)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(isSelected ? Color.white.opacity(0.92) : st.color)
                    }
                    .padding(.horizontal, 10).frame(height: 34)
                    .background(isSelected ? AnyShapeStyle(ToolAccent.blue.fill) : AnyShapeStyle(Color.clear),
                                in: RoundedRectangle(cornerRadius: 7.5))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    private func state(_ provider: AssistantProvider) -> (text: String, color: Color) {
        if provider.id == store.assistantProvider && store.assistantReady { return ("当前使用", .green) }
        if !provider.available { return ("未安装", .secondary) }
        if !provider.isAPI { return ("已安装", .primary) }
        if store.apiKeySaved(provider.id) { return ("已配置", .primary) }
        return ("未配置", .secondary)
    }

    @ViewBuilder private func detail(_ provider: AssistantProvider) -> some View {
        HStack {
            Text(provider.title).font(.headline)
            Spacer()
            if provider.id == store.assistantProvider && store.assistantReady {
                Label("当前使用", systemImage: "checkmark.circle.fill").font(.callout).foregroundStyle(.green)
            } else if provider.available && (!provider.isAPI || store.apiKeySaved(provider.id)) {
                Button("使用此服务") { use(provider) }.buttonStyle(.borderedProminent)
            }
        }.padding(.horizontal, 20).padding(.top, 16)
        if provider.isAPI {
            APISettingsSheet(store: store, provider: provider, done: close, onSave: { use(provider) }).id(provider.id)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text(provider.available ? "使用本机已登录的 \(provider.title)，用你自己的订阅额度，不需要密钥。"
                                        : "这台电脑上没有找到 \(provider.title)。安装并登录后重新打开随心 AI 修图即可使用。")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                if provider.id == "antigravity" {
                    Text("通过本机 Antigravity（agy CLI）直连，支持看图与结构化调色，复用你的本机登录态。")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if provider.id == store.assistantProvider {
                    Text(store.visionEnabled ? "已允许它看照片预览。" : "第一次对话时会请你允许它看照片预览。")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }.padding(20)
        }
    }

    private func use(_ provider: AssistantProvider) {
        store.assistantProvider = provider.id; store.loadAPIKey()
    }
}
