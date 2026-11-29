import Foundation
import Security

final class WatchStorage {
    private static let keychainService = "com.openzher.watch.storage"
    private static let configAccount = "cloud_sync_config"
    private static let sessionAccount = "cloud_session_snapshot"

    private static let dashboardKey = "openzher_watch_dashboard"
    private static let preferencesKey = "openzher_watch_preferences"
    private static let streetCodeKey = "openzher_watch_street_code"
    private static let projectCodeKey = "openzher_watch_project_code"
    private static let cookiesKey = "openzher_watch_cookies"
    private static let favoriteKeyPrefix = "openzher_watch_favorites_"
    private static let encryptInfoKeyPrefix = "openzher_watch_encrypt_info_"
    private static let lastHandledPushTimestampKey = "openzher_watch_last_handled_push_ts"

    private let defaults: UserDefaults
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.encoder = JSONEncoder()
        self.encoder.dateEncodingStrategy = .iso8601
        self.decoder = JSONDecoder()
        self.decoder.dateDecodingStrategy = .iso8601
    }

    // MARK: - Keychain (Sensitive)

    func loadCloudSyncConfig() -> CloudSyncConfig? {
        guard let data = loadKeychainData(account: Self.configAccount) else {
            return nil
        }
        return try? decoder.decode(CloudSyncConfig.self, from: data)
    }

    func saveCloudSyncConfig(_ config: CloudSyncConfig) {
        guard let data = try? encoder.encode(config) else { return }
        saveKeychainData(data, account: Self.configAccount)
    }

    func loadCloudSession() -> CloudSessionSnapshot? {
        guard let data = loadKeychainData(account: Self.sessionAccount) else {
            return nil
        }
        return try? decoder.decode(CloudSessionSnapshot.self, from: data)
    }

    func saveCloudSession(_ snapshot: CloudSessionSnapshot) {
        guard let data = try? encoder.encode(snapshot) else { return }
        saveKeychainData(data, account: Self.sessionAccount)
    }

    // MARK: - UserDefaults (Non-sensitive Cache)

    func loadDashboard() -> CachedWatchDashboard? {
        guard let data = defaults.data(forKey: Self.dashboardKey) else {
            return nil
        }
        return try? decoder.decode(CachedWatchDashboard.self, from: data)
    }

    func saveDashboard(_ dashboard: CachedWatchDashboard) {
        guard let data = try? encoder.encode(dashboard) else { return }
        defaults.set(data, forKey: Self.dashboardKey)
    }

    func clearDashboard() {
        defaults.removeObject(forKey: Self.dashboardKey)
    }

    func loadPreferences() -> CloudPreferencesSnapshot? {
        guard let data = defaults.data(forKey: Self.preferencesKey) else {
            return nil
        }
        return try? decoder.decode(CloudPreferencesSnapshot.self, from: data)
    }

    func savePreferences(_ preferences: CloudPreferencesSnapshot) {
        guard let data = try? encoder.encode(preferences) else { return }
        defaults.set(data, forKey: Self.preferencesKey)
    }

    func clearPreferences() {
        defaults.removeObject(forKey: Self.preferencesKey)
    }

    func loadFavoriteKeys(projectCode: String) -> Set<String> {
        guard let prefs = loadPreferences(), !projectCode.isEmpty else {
            return []
        }
        return Set(prefs.favoriteDevicesByProject[projectCode] ?? [])
    }

    func loadQuickDeviceOrder(projectCode: String) -> [String] {
        guard let prefs = loadPreferences(), !projectCode.isEmpty else {
            return []
        }
        return prefs.quickDeviceOrderByProject[projectCode] ?? []
    }

    func loadStreetCode() -> String {
        defaults.string(forKey: Self.streetCodeKey) ?? ""
    }

    func saveStreetCode(_ code: String) {
        defaults.set(code, forKey: Self.streetCodeKey)
    }

    func loadProjectCode() -> String {
        defaults.string(forKey: Self.projectCodeKey) ?? ""
    }

    func saveProjectCode(_ code: String) {
        defaults.set(code, forKey: Self.projectCodeKey)
    }

    func loadCookies() -> [String: [String: String]] {
        guard let data = defaults.data(forKey: Self.cookiesKey),
              let decoded = try? decoder.decode([String: [String: String]].self, from: data) else {
            return [:]
        }
        return CloudSessionSnapshot.filterCookies(decoded)
    }

    func saveCookies(_ cookies: [String: [String: String]]) {
        let filtered = CloudSessionSnapshot.filterCookies(cookies)
        if filtered.isEmpty {
            defaults.removeObject(forKey: Self.cookiesKey)
            return
        }
        guard let data = try? encoder.encode(filtered) else { return }
        defaults.set(data, forKey: Self.cookiesKey)
    }

    func loadEncryptInfo(projectCode: String) -> String? {
        guard !projectCode.isEmpty else { return nil }
        guard let value = defaults.string(forKey: Self.encryptInfoKeyPrefix + projectCode),
              !value.isEmpty else {
            return nil
        }
        return value
    }

    func saveEncryptInfo(_ encryptInfo: String, projectCode: String) {
        guard !projectCode.isEmpty else { return }
        let key = Self.encryptInfoKeyPrefix + projectCode
        if encryptInfo.isEmpty {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(encryptInfo, forKey: key)
        }
    }

    func clearAllEncryptInfo() {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Self.encryptInfoKeyPrefix) {
            defaults.removeObject(forKey: key)
        }
    }

    func loadLastHandledPushTimestamp() -> Int64 {
        guard let number = defaults.object(forKey: Self.lastHandledPushTimestampKey) as? NSNumber else {
            return 0
        }
        return number.int64Value
    }

    func saveLastHandledPushTimestamp(_ timestamp: Int64) {
        let existing = loadLastHandledPushTimestamp()
        let next = max(existing, timestamp)
        defaults.set(NSNumber(value: next), forKey: Self.lastHandledPushTimestampKey)
    }

    // MARK: - Session Apply & Local Unpair

    func applyCloudSession(_ snapshot: CloudSessionSnapshot, config: CloudSyncConfig) {
        let previousUserId = loadCloudSession()?.token.userID
        if let previousUserId, previousUserId != snapshot.token.userID {
            clearDashboard()
            clearPreferences()
            clearAllEncryptInfo()
            defaults.removeObject(forKey: Self.streetCodeKey)
            defaults.removeObject(forKey: Self.projectCodeKey)
        }
        saveCloudSyncConfig(config)
        saveCloudSession(snapshot)
        saveCookies(snapshot.cookies)
    }

    /// 仅清除手表本地配对与缓存数据，绝对不请求 Worker 删除云端会话。
    /// 注意：不清除 lastHandledPushTimestamp，而是推进到当前时间戳，防止下次启动被旧的 applicationContext 自动重连。
    func clearLocalPairing() {
        deleteKeychainData(account: Self.configAccount)
        deleteKeychainData(account: Self.sessionAccount)
        defaults.removeObject(forKey: Self.dashboardKey)
        defaults.removeObject(forKey: Self.preferencesKey)
        defaults.removeObject(forKey: Self.streetCodeKey)
        defaults.removeObject(forKey: Self.projectCodeKey)
        defaults.removeObject(forKey: Self.cookiesKey)
        for key in defaults.dictionaryRepresentation().keys
        where key.hasPrefix(Self.favoriteKeyPrefix) || key.hasPrefix(Self.encryptInfoKeyPrefix) {
            defaults.removeObject(forKey: key)
        }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        saveLastHandledPushTimestamp(nowMs)
    }

    // MARK: - Private Helpers

    private func baseKeychainQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: account
        ]
    }

    private func saveKeychainData(_ data: Data, account: String) {
        let query = baseKeychainQuery(account: account)
        let updateAttributes: [String: Any] = [
            kSecValueData as String: data
        ]
        let status = SecItemUpdate(query as CFDictionary, updateAttributes as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(addQuery as CFDictionary, nil)
        }
    }

    private func loadKeychainData(account: String) -> Data? {
        var query = baseKeychainQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }

    private func deleteKeychainData(account: String) {
        let query = baseKeychainQuery(account: account)
        SecItemDelete(query as CFDictionary)
    }
}
