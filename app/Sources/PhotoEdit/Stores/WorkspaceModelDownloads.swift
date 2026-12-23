import Foundation

struct ModelPackStatus: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let description: String
    let requiredFor: String
    let sizeMb: Int
    let installed: Bool
    let diskBytes: Int64
    let downloading: Bool
    let progress: Double
    let receivedBytes: Int64
    let totalBytes: Int64
    let message: String
    let error: String?
}

struct LocalModelsStatus: Codable, Equatable {
    let root: String
    let bundled: Bool
    let downloading: Bool
    let activeIds: [String]
    let allInstalled: Bool
    let installedBytes: Int64
    let error: String?
    let packs: [ModelPackStatus]
}

extension WorkspaceStore {
    func modelPack(_ id: String) -> ModelPackStatus? {
        localModels?.packs.first(where: { $0.id == id })
    }

    /// 如果尚未拉取过状态，保守返回 true，不阻塞正常操作。
    func isModelPackInstalled(_ id: String) -> Bool {
        guard let pack = modelPack(id) else { return true }
        return pack.installed
    }

    var missingModelCount: Int {
        localModels?.packs.filter { !$0.installed }.count ?? 0
    }

    func refreshModels() async {
        do {
            let state: LocalModelsStatus = try await engine.get("models/status")
            localModels = state
            if state.downloading {
                scheduleModelPolling()
            }
        } catch {
            // 静默忽略：不影响主界面正常编辑
        }
    }

    func downloadModels(_ ids: [String]? = nil) {
        modelPollTask?.cancel()
        modelPollTask = Task {
            do {
                var body: [String: Any] = [:]
                if let ids { body["ids"] = ids }
                let state: LocalModelsStatus = try await engine.request("models/download", body: body)
                localModels = state
                if state.downloading {
                    scheduleModelPolling()
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func cancelModelDownload() {
        Task {
            do {
                let state: LocalModelsStatus = try await engine.request("models/cancel")
                localModels = state
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func deleteModelPack(_ id: String) {
        Task {
            do {
                let state: LocalModelsStatus = try await engine.request("models/delete", body: ["id": id])
                localModels = state
                status = "已移除本地模型"
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func scheduleModelPolling() {
        modelPollTask?.cancel()
        modelPollTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(450))
                if Task.isCancelled { break }
                do {
                    let state: LocalModelsStatus = try await engine.get("models/status")
                    localModels = state
                    if !state.downloading {
                        if let err = state.error, !err.isEmpty {
                            status = "模型下载未完成"
                        } else {
                            status = "本地模型已就绪"
                        }
                        break
                    }
                } catch {
                    break
                }
            }
        }
    }

    /// 供「移除杂物 / 画质放大」在触发前快速拦截并弹出友好下载引导。
    func requireModelPacks(_ ids: [String], feature: String) -> Bool {
        guard let state = localModels else { return true }
        let missing = ids.filter { id in state.packs.contains(where: { $0.id == id && !$0.installed }) }
        guard !missing.isEmpty else { return true }
        let names = missing.compactMap { modelPack($0)?.title }.joined(separator: "、")
        let totalMb = missing.compactMap { modelPack($0)?.sizeMb }.reduce(0, +)
        status = "「\(feature)」需要先下载「\(names)」（约 \(totalMb) MB）"
        settingsTab = "models"
        return false
    }
}
