import Foundation
import Security

/// API 密钥与登录凭据存放在本机当前用户专属目录的 0600 凭据文件中，不写进项目文件、日志或聊天内容。
/// 改用 0600 本地凭据文件后，安装和后续自动更新都不再反复弹出 macOS 钥匙串授权框；
/// 首次读取旧版钥匙串里的条目时会自动迁入本地凭据文件，之后不再访问钥匙串。
enum Keychain {
    private static let service = AppIdentity.englishName + ".api-key"
    private static let lock = NSLock()

    private static var storeURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent(AppIdentity.englishName, isDirectory: true)
            .appendingPathComponent("credentials.json")
    }

    private static func loadMap() -> [String: String] {
        guard let data = try? Data(contentsOf: storeURL),
              let map = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return map
    }

    @discardableResult
    private static func saveMap(_ map: [String: String]) -> Bool {
        let url = storeURL
        let dir = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(map)
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            return false
        }
    }

    private static func readLegacyKeychain(_ account: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account, kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func deleteLegacyKeychain(_ account: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
    }

    static func read(_ account: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        var map = loadMap()
        if let value = map[account], !value.isEmpty { return value }
        let migrationKey = "credentialsMigrated.v2." + account
        guard !UserDefaults.standard.bool(forKey: migrationKey) else { return nil }
        UserDefaults.standard.set(true, forKey: migrationKey)
        if let legacy = readLegacyKeychain(account), !legacy.isEmpty {
            map[account] = legacy
            _ = saveMap(map)
            return legacy
        }
        return nil
    }

    /// 删掉某个账号的条目；本来就不存在也算成功。
    @discardableResult
    static func delete(_ account: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        var map = loadMap()
        map.removeValue(forKey: account)
        let ok = saveMap(map)
        UserDefaults.standard.set(true, forKey: "credentialsMigrated.v2." + account)
        deleteLegacyKeychain(account)
        return ok
    }

    @discardableResult
    static func save(_ value: String, for account: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        var map = loadMap()
        if value.isEmpty {
            map.removeValue(forKey: account)
        } else {
            map[account] = value
        }
        UserDefaults.standard.set(true, forKey: "credentialsMigrated.v2." + account)
        return saveMap(map)
    }
}
