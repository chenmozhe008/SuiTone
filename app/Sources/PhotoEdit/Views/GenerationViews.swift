import AppKit
import SwiftUI

/// 对话里的「生成新图」确认卡：写清发给谁、发什么、可能收费、结果是新图；点「生成」才发送。
struct GenerationCardView: View {
    @Bindable var store: WorkspaceStore
    let messageID: UUID
    let card: GenerationCard
    @State private var retryConsent = false
    @State private var retryService = ""
    @State private var retryModel = ""
    @State private var retrySnapshot: EditSnapshot?

    private var service: ImageService? { store.imageServices.first { $0.id == store.imageService } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon).font(.callout.weight(.semibold))
            Text(card.prompt).font(.callout).foregroundStyle(.secondary).inspectorTextSelection()
                .fixedSize(horizontal: false, vertical: true)
            switch card.state {
            case "proposed":
                VStack(alignment: .leading, spacing: 4) {
                    row("发送到", service?.title ?? "尚未设置出图服务")
                    if let service { row("模型", store.imageModels[service.id] ?? service.defaultModel) }
                    row("比例", card.aspectRatio ?? "自动（参考原图）")
                    row("发送内容", "当前照片效果（含调色、裁切及画质调整），长边最多 2048 像素")
                    if card.selection != nil, service?.id == "ideogram" { row("选区", "发送蒙版，供模型限定编辑范围") }
                    row("费用", service.map { $0.paid ? "按\($0.title)的标准计费" : "不收费" } ?? "—")
                    row("结果", "生成新版本，当前调整固化到画面；可撤销恢复原有参数")
                }
                HStack {
                    if store.imageServiceReady {
                        Button("生成") { store.startGeneration(messageID) }.buttonStyle(.borderedProminent)
                            .disabled(store.generationTask != nil || store.controlsBlocked)
                    } else {
                        Button("设置出图服务…") { store.settingsTab = "image" }.buttonStyle(.borderedProminent)
                    }
                    Button("不用了") { store.dismissGeneration(messageID) }
                    Spacer()
                    if store.imageServiceReady { Button("更换服务…") { store.settingsTab = "image" }.buttonStyle(.link) }
                }
            case "running":
                HStack { ProgressView().controlSize(.small); Text("正在生成，通常需要十几秒到一分钟").font(.callout); Spacer()
                    Button("取消") { store.cancelGeneration(messageID) } }
            case "done":
                if let preview = card.preview {
                    LocalPhoto(path: preview).frame(maxHeight: 160).clipShape(RoundedRectangle(cornerRadius: 6))
                }
                Text("已换成生成版本，可以继续调色；点下面的撤销换回原来的照片。").font(.callout).foregroundStyle(.secondary)
                if let before = card.beforePreview, let raw = card.modelPreview,
                   store.currentID == card.photoID {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack { Button("生成前") { showComparison(before) }; Button("模型原图") { showComparison(raw) } }
                        HStack { Button("融合结果") { showComparison(card.preview) }; Button("返回当前") { showComparison(nil) } }
                    }.controlSize(.small)
                    Text("临时查看对照，不会替换照片；关闭软件后不保留模型原图。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            case "failed":
                Text(card.error ?? "生成未完成").font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 14) {
                    Button("重试") {
                        if service?.id == "mock" { store.startGeneration(messageID) }
                        else if !store.imageServiceReady { store.settingsTab = "image" }
                        else {
                            retryService = store.imageService
                            retryModel = store.imageModelName
                            retrySnapshot = store.current?.snapshot
                            retryConsent = true
                        }
                    }.disabled(store.generationTask != nil || store.currentID != card.photoID || store.controlsBlocked)
                    // 额度用尽这类错误，光重试没用，得去服务商控制台开通或调额。
                    if let link = consoleLink(card.error) {
                        Link("去控制台开通 / 调额度", destination: link)
                    }
                    Button("换个模型…") { store.settingsTab = "image" }.buttonStyle(.link)
                    Spacer()
                }
            case "cancelled":
                Text("已取消，原照片未改变。").font(.callout).foregroundStyle(.secondary)
            default:
                Text("没有生成，原照片未改变。").font(.callout).foregroundStyle(.secondary)
            }
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(white: 0.21), in: RoundedRectangle(cornerRadius: 10))
            .alert("再次发送照片？", isPresented: $retryConsent) {
                Button("取消", role: .cancel) {}
                Button("确认重试") {
                    guard retryService == store.imageService, retryModel == store.imageModelName,
                          retrySnapshot == store.current?.snapshot, store.currentID == card.photoID else { return }
                    store.startGeneration(messageID)
                }
            } message: {
                Text("将把当前照片、修改要求及 \(card.references.count) 张参考图发送到 \(service?.title ?? "所选服务")（\(retryModel)），可能产生费用。")
            }
    }

    private func showComparison(_ path: String?) {
        store.openFloatingEdit()
        guard store.floatingEditOpen else { return }
        store.floatingEditLayers = false
        store.exitLayerScope()
        store.showOriginal = false
        store.splitCompare = false
        store.versionPreview = path
    }

    /// 错误文本里附带的控制台地址（例如火山方舟开通管理页），取出来做成可点的入口。
    private func consoleLink(_ message: String?) -> URL? {
        guard let message, let start = message.range(of: "https://") else { return nil }
        let tail = message[start.lowerBound...]
        let stop = tail.firstIndex { $0 == " " || $0 == "）" || $0 == "\n" } ?? tail.endIndex
        return URL(string: String(tail[..<stop]))
    }

    private var title: String {
        switch card.state {
        case "done": return "已生成新版本"
        case "running": return "正在生成新图"
        default: return "这一步需要生成新图"
        }
    }
    private var icon: String { card.state == "done" ? "checkmark.circle" : "sparkles" }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).font(.callout).foregroundStyle(.secondary).frame(width: 60, alignment: .leading)
            Text(value).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// 出图服务设置：选服务、填密钥（存钥匙串）、模型名。
struct ImageServiceSheet: View {
    @Bindable var store: WorkspaceStore
    var done: () -> Void
    @State private var selected = ""
    @State private var key = ""
    @State private var model = ""
    @State private var manualModel = false
    /// 密钥是否已经存在钥匙串（值从 UserDefaults 标记同步过来，删掉后立刻变 false）
    @State private var storedKey = false
    @State private var confirmingDelete = false
    @State private var discoveredModels: [String] = []
    @State private var notice: String?
    @State private var testing = false
    @State private var testOK: Bool?
    @State private var testDetail: String?
    private var modelChoice: Binding<String> {
        Binding(get: { manualModel ? "\u{0}manual" : (model.isEmpty ? service?.defaultModel ?? "" : model) },
                set: { if $0 == "\u{0}manual" { manualModel = true } else { model = $0; manualModel = false } })
    }

    private var service: ImageService? { store.imageServices.first { $0.id == selected } }
    private var savedKey: Bool { storedKey }
    /// 模型 ID 只能是字母数字和 . _ -（如 doubao-seedream-5-0-pro-260628，或在线推理的 ep-2026… 接入点）。
    private var modelIssue: String? {
        let text = model.trimmingCharacters(in: .whitespaces)
        guard manualModel, !text.isEmpty else { return nil }
        guard text.range(of: "^[A-Za-z0-9._-]{1,128}$", options: .regularExpression) != nil else {
            return "模型 ID 只能有字母、数字和 . _ -，不能有空格或中文。"
        }
        return nil
    }

    private func refreshImageModels() {
        guard selected == "jimeng", let secret = Keychain.read("image.jimeng"), !secret.isEmpty else { return }
        Task {
            struct Models: Decodable { var models: [String] }
            if let result: Models = try? await store.engine.request("image-models", body: ["api_key": secret]), selected == "jimeng" {
                discoveredModels = result.models
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Picker("服务", selection: $selected) {
                    ForEach(store.imageServices) { Text($0.title).tag($0.id) }
                }
                if selected != "mock" {
                    SecureField("API 密钥", text: $key, prompt: Text(savedKey ? "已保存，留空则不修改" : "粘贴密钥"))
                    Picker("模型", selection: modelChoice) {
                        ForEach(Array((discoveredModels + (service?.models ?? []).filter { !discoveredModels.contains($0) }).enumerated()), id: \.element) { _, name in
                            Text(name).tag(name)
                        }
                        if !model.isEmpty && !(service?.models ?? []).contains(model) && !discoveredModels.contains(model) && !manualModel { Text(model).tag(model) }
                        if selected != "ideogram" {
                            Divider()
                            Text("手动填写…").tag("\u{0}manual")
                        }
                    }
                    if manualModel {
                        TextField("模型名称", text: $model, prompt: Text("例：doubao-seedream-5-0-pro-260628"))
                        if let modelIssue {
                            Text(modelIssue).font(.callout).foregroundStyle(.orange)
                        }
                    }
                }
            }.formStyle(.grouped).scrollDisabled(true).frame(height: selected == "mock" ? 80 : (manualModel ? 230 : 175))
            if selected == "jimeng" {
                HStack(spacing: 6) {
                    Text("模型 ID 以「doubao-seedream」开头，后面必须带日期后缀，例如 doubao-seedream-5-0-pro-260628；不要填 Seedream 5.0 pro 这种展示名。")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("官方模型列表") { NSWorkspace.shared.open(URL(string: "https://www.volcengine.com/docs/82379/1330310")!) }
                        .buttonStyle(.link).font(.callout)
                }.padding(.horizontal, 24)
            }
            Text(notice ?? "密钥保存在本机钥匙串。出图按服务商标准计费。可点击下方「测试连接」验证密钥与网络是否连通（不扣生图费用）。")
                .font(.callout)
                .foregroundStyle(notice == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.orange))
                .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 24)
            if let detail = testDetail {
                HStack(spacing: 8) {
                    Image(systemName: testOK == true ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(testOK == true ? Color.green : Color.orange)
                    Text(detail).font(.callout)
                        .foregroundStyle(testOK == true ? Color.green : Color.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background((testOK == true ? Color.green : Color.orange).opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                .padding(.horizontal, 24).padding(.top, 10)
            }
            HStack(spacing: 12) {
                if selected != "mock" && savedKey {
                    Button(role: .destructive) { confirmingDelete = true } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "trash").font(.callout)
                            Text("删除密钥").font(.callout.weight(.medium))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Color(red: 0.42, green: 0.15, blue: 0.15), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(red: 1, green: 0.42, blue: 0.38).opacity(0.55), lineWidth: 1))
                        .contentShape(RoundedRectangle(cornerRadius: 6))
                    }.buttonStyle(.plain)
                        .help("删掉这台电脑上保存的密钥（存在钥匙串里），模型选择保留")
                }
                Button {
                    runConnectionTest()
                } label: {
                    HStack(spacing: 6) {
                        if testing { ProgressView().controlSize(.small) }
                        else { Image(systemName: "network") }
                        Text(testing ? "正在测试…" : "测试连接")
                    }
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Color.white.opacity(0.90))
                    .padding(.horizontal, 12).padding(.vertical, 5.5)
                    .background(Color(white: 0.24), in: RoundedRectangle(cornerRadius: 6.5))
                    .overlay(RoundedRectangle(cornerRadius: 6.5).stroke(Color.white.opacity(0.12), lineWidth: 1))
                }.buttonStyle(.plain)
                    .disabled(testing || selected.isEmpty || (selected != "mock" && key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !savedKey))
                Spacer()
                Button("取消", action: done).keyboardShortcut(.cancelAction)
                Button("保存") {
                    let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
                    store.saveImageService(selected, key: trimmed.isEmpty ? nil : trimmed,
                                           model: model.trimmingCharacters(in: .whitespaces).isEmpty ? (service?.defaultModel ?? "") : model)
                    done()
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(selected.isEmpty || modelIssue != nil || (selected != "mock" && key.isEmpty && !savedKey))
            }.padding(24)
        }
        .onAppear {
            if let preferred = store.preferredImageServiceInSettings,
               store.imageServices.contains(where: { $0.id == preferred }) {
                selected = preferred
                store.preferredImageServiceInSettings = nil
            } else {
                selected = store.imageServices.contains { $0.id == store.imageService } ? store.imageService : (store.imageServices.first?.id ?? "")
            }
            model = store.imageModels[selected] ?? ""
            storedKey = UserDefaults.standard.bool(forKey: "imageKeySaved." + selected)
            refreshImageModels()
        }
        .onChange(of: selected) { _, id in
            key = ""; manualModel = false; model = store.imageModels[id] ?? ""
            storedKey = UserDefaults.standard.bool(forKey: "imageKeySaved." + id)
            notice = nil; testOK = nil; testDetail = nil; confirmingDelete = false; discoveredModels = []
            refreshImageModels()
        }
        .alert("删除这台的 \(service?.title ?? "服务") 密钥？", isPresented: $confirmingDelete) {
            Button("删除密钥", role: .destructive) {
                store.removeImageServiceKey(selected)
                key = ""; storedKey = false
                notice = "密钥已从钥匙串删除。要再次出图，请重新粘贴密钥并保存。"
            }
            Button("取消", role: .cancel) { }
        } message: {
            Text("删除后这台电脑上不再保存这个密钥，需要重新粘贴才能出图。已经生成的图片不受影响，模型选择也会保留。")
        }
    }

    private func runConnectionTest() {
        guard !testing else { return }
        testing = true
        testOK = nil
        testDetail = nil
        let targetService = selected
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = trimmed.isEmpty ? (Keychain.read("image." + targetService) ?? "") : trimmed
        let chosenModel = model.trimmingCharacters(in: .whitespaces).isEmpty ? (service?.defaultModel ?? "") : model
        Task {
            defer { testing = false }
            struct TestResult: Decodable { var ok: Bool; var detail: String }
            do {
                let res: TestResult = try await store.engine.request("image-test", body: [
                    "service": targetService, "api_key": secret, "model": chosenModel
                ])
                if selected == targetService {
                    testOK = res.ok
                    testDetail = res.detail
                }
            } catch {
                if selected == targetService {
                    testOK = false
                    testDetail = error.localizedDescription
                }
            }
        }
    }
}
