import Foundation
import Observation

enum PhotoLivePlatform: String, CaseIterable, Identifiable, Codable {
    case pailixiang, generic
    var id: Self { self }
    var title: String {
        switch self {
        case .pailixiang: "拍立享（修图助手）"
        case .generic: "通用热文件夹"
        }
    }
    var subtitle: String {
        switch self {
        case .pailixiang: "对接拍立享官方「修图助手」下载/上传目录，保留原文件名直出根目录"
        case .generic: "监听本地收片文件夹，修完自动写入指定目录或先人工复核"
        }
    }
}

enum PhotoLiveMode: String, CaseIterable, Identifiable, Codable {
    case manual, smart, auto
    var id: Self { self }
    var title: String {
        switch self {
        case .auto: "全自动直出"
        case .smart: "智能抽检"
        case .manual: "全部人工确认"
        }
    }
    var detail: String {
        switch self {
        case .auto: "修完立即交付，适合快节奏直播"
        case .smart: "正常图直出，异常图进待复核"
        case .manual: "每张先预览确认后再交付"
        }
    }
}

enum PhotoLiveScene: String, CaseIterable, Identifiable {
    case speaker, stage, audience, group, venue
    var id: Self { self }
    var title: String {
        switch self {
        case .speaker: "发言人特写"
        case .stage: "主舞台大屏"
        case .audience: "观众会场"
        case .group: "多人大合影"
        case .venue: "空镜与展板"
        }
    }
}

struct PhotoLiveSettings: Codable, Equatable {
    var platform = PhotoLivePlatform.pailixiang
    var incoming = ""
    var destination = ""
    var mode = PhotoLiveMode.smart
    var includeExisting = false
    var allowPublish = false
    var recipes: [String: [String: Double]] = [:]

    private static let defaultsKey = "suitone.photoLiveSettings.v1"

    static func loadSaved() -> PhotoLiveSettings {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              var decoded = try? JSONDecoder().decode(PhotoLiveSettings.self, from: data) else {
            return PhotoLiveSettings()
        }
        // 重启后不自动保留「允许写入外部目录」授权开关，需用户点开核对确认。
        decoded.allowPublish = false
        return decoded
    }

    func save() {
        var copy = self
        copy.allowPublish = false
        if let data = try? JSONEncoder().encode(copy) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }
}

struct PhotoLiveRow: Decodable, Identifiable {
    var id: String
    var relative: String
    var status: String
    var scene: String?
    var flags: [String]?
    var delivery: String?
    var preview: String?
    var source: String?
    var output: String?
    var name: String { URL(fileURLWithPath: relative).lastPathComponent }
}

struct PhotoLiveState: Decodable {
    var running = false
    var paused = false
    var active = 0
    var platform: String?
    var incoming: String?
    var destination: String?
    var counts: [String: Int]?
    var warning: String?
    var items: [PhotoLiveRow] = []
}

struct PhotoLiveAction: Decodable {
    var ok: Bool
}

extension WorkspaceStore {
    var photoLiveReview: [PhotoLiveRow] { photoLiveState.items.filter { $0.status == "review" } }
    var photoLiveLocallyExported: Int {
        if let c = photoLiveState.counts {
            return (c["local_ready"] ?? 0) + (c["exported"] ?? 0)
        }
        return photoLiveState.items.filter { $0.status == "local_ready" || $0.status == "exported" }.count
    }
    var photoLiveFailedCount: Int {
        if let c = photoLiveState.counts { return c["failed"] ?? 0 }
        return photoLiveState.items.filter { $0.status == "failed" }.count
    }

    func refreshPhotoLive() async {
        guard !Task.isCancelled else { return }
        do {
            let state: PhotoLiveState = try await engine.get("photo-live")
            if !Task.isCancelled { photoLiveState = state }
        } catch {
            if !Task.isCancelled { photoLiveWarning = error.localizedDescription }
        }
    }

    func startPhotoLive(_ liveSettings: PhotoLiveSettings) async {
        guard !photoLivePending else { return }
        if autoImport.enabled,
           URL(fileURLWithPath:autoImport.folder).resolvingSymlinksInPath()==URL(fileURLWithPath:liveSettings.incoming).resolvingSymlinksInPath(){
            photoLiveWarning = "这个目录正在自动导入，请先停止，避免两次处理同一张照片。"
            return
        }
        if !liveSettings.destination.isEmpty && !liveSettings.allowPublish {
            photoLiveWarning = "已选择交付目录，请勾选「确认写入此目录」后再开始监听。"
            return
        }
        photoLivePending = true
        defer { photoLivePending = false }
        do {
            var body: [String: Any] = [
                "platform": liveSettings.platform.rawValue,
                "incoming": liveSettings.incoming,
                "mode": liveSettings.mode.rawValue,
                "recipes": liveSettings.recipes,
                "include_existing": liveSettings.includeExisting
            ]
            if !liveSettings.destination.isEmpty && liveSettings.allowPublish {
                body["destination"] = liveSettings.destination
                body["allow_publish"] = true
            }
            struct Started: Decodable { var running: Bool }
            let _: Started = try await engine.request("photo-live/start", body: body)
            photoLiveSettings = liveSettings
            liveSettings.save()
            photoLiveWarning = nil
            await refreshPhotoLive()
            photoLiveMonitor?.cancel()
            photoLiveMonitor = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(1.25)) } catch { return }
                    guard let self else { return }
                    await self.refreshPhotoLive()
                    if !self.photoLiveState.running { return }
                }
            }
        } catch { photoLiveWarning = error.localizedDescription }
    }

    func stopPhotoLive() async {
        do {
            struct Stopped: Decodable { var running: Bool }
            let _: Stopped = try await engine.request("photo-live/stop")
            photoLiveMonitor?.cancel()
            photoLiveMonitor = nil
            photoLiveState.running = false
            photoLiveState.active = 0
            showPhotoLiveReview = false
            photoLiveWarning = nil
        } catch { photoLiveWarning = error.localizedDescription }
    }

    func pausePhotoLive() async {
        do {
            let _: PhotoLiveAction = try await engine.request("photo-live/pause",
                                                            body: ["paused": !photoLiveState.paused])
            await refreshPhotoLive()
        } catch { photoLiveWarning = error.localizedDescription }
    }

    func reviewPhotoLive(_ id: String, approve: Bool, exposure: Double) async {
        guard !photoLivePending else { return }
        photoLivePending = true
        defer { photoLivePending = false }
        do {
            let result: PhotoLiveAction = try await engine.request("photo-live/review", body:
                ["id": id, "action": approve ? "approve" : "exclude", "exposure": approve ? exposure : 0])
            photoLiveWarning = result.ok ? nil : "这张暂未交付。请查看复核原因。"
            await refreshPhotoLive()
        } catch { photoLiveWarning = error.localizedDescription }
    }
}
