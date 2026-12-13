import AppKit
import SwiftUI

/// 选择导入时套用的风格，导入面板和自动导入共用。
struct ImportStylePicker: View {
    let store: WorkspaceStore
    @Binding var selection: ImportStyle
    var body: some View {
        Picker("导入时应用", selection: $selection) {
            Text("不应用").tag(ImportStyle.none)
            if !store.myStyles.isEmpty {
                Section("我的风格") { ForEach(store.myStyles) { Text($0.name).tag(ImportStyle.mine($0.id)) } }
            }
            Section("内置风格") { ForEach(store.styles) { Text($0.title).tag(ImportStyle.builtin($0.id)) } }
        }
    }
}

/// 放在系统打开面板下方的那一行。
struct ImportPanelAccessory: View {
    let store: WorkspaceStore
    @State private var selection: ImportStyle
    init(store: WorkspaceStore) {
        self.store = store
        _selection = State(initialValue: store.importStyle)
    }
    var body: some View {
        ImportStylePicker(store: store, selection: $selection)
            .fixedSize().padding(.vertical, 10).padding(.horizontal, 16)
            .onChange(of: selection) { _, style in store.setImportStyle(style) }
    }
}

struct AutoImportSheet: View {
    let store: WorkspaceStore
    @State private var settings: AutoImportSettings
    @Environment(\.dismiss) private var dismiss

    init(store: WorkspaceStore) {
        self.store = store
        _settings = State(initialValue: store.autoImport)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("自动导入设置").font(.title2.weight(.semibold))
            Text("文件夹里出现新照片时，自动加入当前图集").font(.callout).foregroundStyle(.secondary).padding(.top, 4)
            VStack(alignment: .leading, spacing: 12) {
                Toggle("启用自动导入", isOn: $settings.enabled).toggleStyle(.checkbox).font(.body.weight(.medium))
                Divider()
                row("监听的文件夹") {
                    Text(settings.folder.isEmpty ? "未选择" : settings.folder).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    Button("选择…") { chooseFolder() }
                }
                row("") { Toggle("包括文件夹里已有的照片", isOn: $settings.includeExisting).toggleStyle(.checkbox) }
                row("导入时应用") { ImportStylePicker(store: store, selection: $settings.style).labelsHidden().fixedSize() }
                Divider()
                Toggle("处理完自动导出", isOn: $settings.autoExport).toggleStyle(.checkbox).font(.body.weight(.medium))
                if settings.autoExport {
                    row("导出预设") {
                        Picker("导出预设", selection: $settings.exportPreset) {
                            ForEach(ExportPreset.builtins + store.exportPresets) { Text($0.name).tag($0.id) }
                        }.labelsHidden().fixedSize()
                    }
                    row("导出到") {
                        Text(store.exportFolder).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                        Button("选择…") { store.chooseExportFolder() }
                    }
                }
            }
            .padding(14)
            .background(Color(white: 0.19), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(ToolAccent.idleBorder))
            .padding(.top, 16)
            HStack(spacing: 8) {
                Button("照片直播…") {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { store.showPhotoLive = true }
                }.buttonStyle(.link)
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("确定") { store.updateAutoImport(settings); dismiss() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(settings.enabled && settings.folder.isEmpty)
            }.padding(.top, 18)
        }.padding(26).frame(width: 520)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { settings.folder = url.path }
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Text(title).foregroundStyle(.secondary).frame(width: 92, alignment: .trailing)
            content()
            Spacer(minLength: 0)
        }.font(.callout)
    }
}
