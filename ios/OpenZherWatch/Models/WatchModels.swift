import Foundation

struct CloudSyncConfig: Codable, Equatable {
    var workerUrl: String
    var secret: String
    var syncedVersion: Int?
    var preferencesSyncedVersion: Int?
    var lastSyncedAt: Date?
    var lastRefreshedAt: Date?
    var lastRefreshStatus: String
    var lastRefreshErrorCode: Int?

    init(
        workerUrl: String,
        secret: String,
        syncedVersion: Int? = nil,
        preferencesSyncedVersion: Int? = nil,
        lastSyncedAt: Date? = nil,
        lastRefreshedAt: Date? = nil,
        lastRefreshStatus: String = "never",
        lastRefreshErrorCode: Int? = nil
    ) {
        self.workerUrl = Self.normalizeWorkerUrl(workerUrl)
        self.secret = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        self.syncedVersion = syncedVersion
        self.preferencesSyncedVersion = preferencesSyncedVersion
        self.lastSyncedAt = lastSyncedAt
        self.lastRefreshedAt = lastRefreshedAt
        self.lastRefreshStatus = lastRefreshStatus
        self.lastRefreshErrorCode = lastRefreshErrorCode
    }

    var workerHost: String {
        if Self.validateWorkerUrl(workerUrl) == nil,
           let host = URLComponents(string: workerUrl)?.host,
           !host.isEmpty {
            return host
        }
        return workerUrl
    }

    static func validateWorkerUrl(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              !trimmed.contains("\\"),
              let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "https",
              let host = components.host,
              !host.isEmpty else {
            return "请输入有效的 HTTPS Worker 地址"
        }

        let hasUserInfo = components.user != nil
            || components.password != nil
            || trimmed.range(of: "^https://[^/?#]*@", options: [.regularExpression, .caseInsensitive]) != nil
        if hasUserInfo || components.query != nil || components.fragment != nil
            || trimmed.contains("?") || trimmed.contains("#") {
            return "Worker 地址不能包含用户信息、查询参数或片段"
        }
        return nil
    }

    static func normalizeWorkerUrl(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard validateWorkerUrl(trimmed) == nil else {
            return trimmed
        }
        var normalized = trimmed
        while normalized.hasSuffix("/") {
            normalized.removeLast()
        }
        return normalized
    }

    static func validateSecret(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count < 32 {
            return "访问密钥至少需要 32 个字符"
        }
        for scalar in trimmed.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar)
                || scalar == ","
                || scalar.value <= 0x1F
                || scalar.value == 0x7F {
                return "访问密钥不能包含空白、逗号或控制字符"
            }
        }
        return nil
    }

    static func tryParsePairingInput(_ raw: String) -> (workerUrl: String, secret: String)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let url = object["url"] as? String,
              let secret = object["secret"] as? String,
              validateWorkerUrl(url) == nil,
              validateSecret(secret) == nil else {
            return nil
        }
        return (
            workerUrl: normalizeWorkerUrl(url),
            secret: secret.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
}

struct SharedDeviceProfile: Codable, Equatable {
    var deviceUuid: String
    var model: String
    var osVersion: String

    var isValid: Bool {
        let trimmed = deviceUuid.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && deviceUuid.count <= 64
    }
}

struct TokenData: Codable, Equatable {
    var accessToken: String
    var refreshToken: String
    var expires: Int
    var expiresIn: Int
    var userID: String
    var scope: String
    var tokenType: String

    enum CodingKeys: String, CodingKey {
        case accessToken
        case refreshToken
        case expires
        case expiresIn
        case userID
        case userId
        case scope
        case tokenType
    }

    init(
        accessToken: String,
        refreshToken: String,
        expires: Int,
        expiresIn: Int = 604800,
        userID: String,
        scope: String = "all",
        tokenType: String = "Bearer"
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expires = expires
        self.expiresIn = expiresIn
        self.userID = userID
        self.scope = scope
        self.tokenType = tokenType
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        accessToken = try container.decode(String.self, forKey: .accessToken)
        refreshToken = try container.decode(String.self, forKey: .refreshToken)
        expires = try container.decode(Int.self, forKey: .expires)
        expiresIn = try container.decodeIfPresent(Int.self, forKey: .expiresIn) ?? 604800
        if let uid = try container.decodeIfPresent(String.self, forKey: .userID) {
            userID = uid
        } else if let uid = try container.decodeIfPresent(String.self, forKey: .userId) {
            userID = uid
        } else {
            throw DecodingError.keyNotFound(
                CodingKeys.userID,
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Missing userID/userId")
            )
        }
        scope = try container.decodeIfPresent(String.self, forKey: .scope) ?? "all"
        tokenType = try container.decodeIfPresent(String.self, forKey: .tokenType) ?? "Bearer"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(accessToken, forKey: .accessToken)
        try container.encode(refreshToken, forKey: .refreshToken)
        try container.encode(expires, forKey: .expires)
        try container.encode(expiresIn, forKey: .expiresIn)
        try container.encode(userID, forKey: .userID)
        try container.encode(scope, forKey: .scope)
        try container.encode(tokenType, forKey: .tokenType)
    }

    var shouldRefresh: Bool {
        let nowSec = Int(Date().timeIntervalSince1970)
        return (expires - nowSec) < 172800
    }

    var isExpired: Bool {
        let nowSec = Int(Date().timeIntervalSince1970)
        return expires <= nowSec
    }

    var isValid: Bool {
        !accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && expires >= 1
            && !userID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && expiresIn >= 0
    }
}

struct V1TokenData: Codable, Equatable {
    var accessToken: String
    var refreshToken: String
    var expires: Int
    var tokenType: String

    var isValid: Bool {
        !accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && expires >= 0
    }
}

struct CloudSessionSnapshot: Codable, Equatable {
    static let allowedCookieHosts: Set<String> = [
        "api.5th.zone",
        "acs.vankeservice.com"
    ]

    var schemaVersion: Int
    var version: Int
    var updatedAt: Int
    var lastRefreshedAt: Int
    var lastRefreshStatus: String
    var lastRefreshErrorCode: Int?
    var deviceProfile: SharedDeviceProfile
    var token: TokenData
    var v1Token: V1TokenData?
    var cookies: [String: [String: String]]
    var mobile: String
    var nickname: String

    enum CodingKeys: String, CodingKey {
        case schemaVersion
        case version
        case updatedAt
        case lastRefreshedAt
        case lastRefreshStatus
        case lastRefreshErrorCode
        case deviceProfile
        case token
        case v1Token
        case cookies
        case mobile
        case nickname
    }

    init(
        schemaVersion: Int = 1,
        version: Int,
        updatedAt: Int,
        lastRefreshedAt: Int,
        lastRefreshStatus: String,
        lastRefreshErrorCode: Int? = nil,
        deviceProfile: SharedDeviceProfile,
        token: TokenData,
        v1Token: V1TokenData? = nil,
        cookies: [String: [String: String]] = [:],
        mobile: String = "",
        nickname: String = ""
    ) {
        self.schemaVersion = schemaVersion
        self.version = version
        self.updatedAt = updatedAt
        self.lastRefreshedAt = lastRefreshedAt
        self.lastRefreshStatus = lastRefreshStatus
        self.lastRefreshErrorCode = lastRefreshErrorCode
        self.deviceProfile = deviceProfile
        self.token = token
        self.v1Token = v1Token
        self.cookies = Self.filterCookies(cookies)
        self.mobile = mobile
        self.nickname = nickname
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        version = try container.decode(Int.self, forKey: .version)
        updatedAt = try container.decode(Int.self, forKey: .updatedAt)
        lastRefreshedAt = try container.decode(Int.self, forKey: .lastRefreshedAt)
        lastRefreshStatus = try container.decode(String.self, forKey: .lastRefreshStatus)
        lastRefreshErrorCode = try container.decodeIfPresent(Int.self, forKey: .lastRefreshErrorCode)
        deviceProfile = try container.decode(SharedDeviceProfile.self, forKey: .deviceProfile)
        token = try container.decode(TokenData.self, forKey: .token)
        v1Token = try container.decodeIfPresent(V1TokenData.self, forKey: .v1Token)
        let rawCookies = try container.decodeIfPresent([String: [String: String]].self, forKey: .cookies) ?? [:]
        cookies = Self.filterCookies(rawCookies)
        mobile = try container.decodeIfPresent(String.self, forKey: .mobile) ?? ""
        nickname = try container.decodeIfPresent(String.self, forKey: .nickname) ?? ""

        guard isValid else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "无效的云端会话")
            )
        }
    }

    var isValid: Bool {
        let validStatuses: Set<String> = ["never", "ok", "failed"]
        return schemaVersion == 1
            && version >= 1
            && updatedAt >= 0
            && lastRefreshedAt >= 0
            && validStatuses.contains(lastRefreshStatus)
            && deviceProfile.isValid
            && token.isValid
            && (v1Token == nil || v1Token!.isValid)
    }

    static func filterCookies(_ raw: [String: [String: String]]) -> [String: [String: String]] {
        var result: [String: [String: String]] = [:]
        for host in allowedCookieHosts {
            if let entries = raw[host], !entries.isEmpty {
                result[host] = entries
            }
        }
        return result
    }
}

struct CloudPreferencesSnapshot: Codable, Equatable {
    var schemaVersion: Int
    var version: Int
    var updatedAt: Int
    var favoriteDevicesByProject: [String: [String]]
    var quickDeviceOrderByProject: [String: [String]]

    enum CodingKeys: String, CodingKey {
        case schemaVersion
        case version
        case updatedAt
        case favoriteDevicesByProject
        case quickDeviceOrderByProject
    }

    init(
        schemaVersion: Int = 1,
        version: Int,
        updatedAt: Int,
        favoriteDevicesByProject: [String: [String]] = [:],
        quickDeviceOrderByProject: [String: [String]] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.version = version
        self.updatedAt = updatedAt
        self.favoriteDevicesByProject = favoriteDevicesByProject
        self.quickDeviceOrderByProject = quickDeviceOrderByProject
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        version = try container.decode(Int.self, forKey: .version)
        updatedAt = try container.decode(Int.self, forKey: .updatedAt)
        favoriteDevicesByProject = try container.decodeIfPresent([String: [String]].self, forKey: .favoriteDevicesByProject) ?? [:]
        quickDeviceOrderByProject = try container.decodeIfPresent([String: [String]].self, forKey: .quickDeviceOrderByProject) ?? [:]

        guard isValid else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "无效的云端偏好")
            )
        }
    }

    var isValid: Bool {
        schemaVersion == 1 && version >= 1 && updatedAt >= 0
    }
}

struct HouseInfo: Codable, Equatable, Identifiable {
    var id: String { "\(projectCode):\(buildingCode):\(houseCode)" }
    var houseCode: String
    var houseName: String
    var buildingCode: String
    var buildingName: String
    var projectCode: String
    var projectName: String
    var streetCode: String

    init(
        houseCode: String,
        houseName: String,
        buildingCode: String,
        buildingName: String,
        projectCode: String,
        projectName: String,
        streetCode: String = ""
    ) {
        self.houseCode = houseCode
        self.houseName = houseName
        self.buildingCode = buildingCode
        self.buildingName = buildingName
        self.projectCode = projectCode
        self.projectName = projectName
        self.streetCode = streetCode
    }

    var displayLabel: String {
        if !projectName.isEmpty && houseName.hasPrefix(projectName) {
            let shortHouse = String(houseName.dropFirst(projectName.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !shortHouse.isEmpty {
                return "\(projectName) · \(shortHouse)"
            }
        }
        if !projectName.isEmpty && !houseName.isEmpty {
            return "\(projectName) · \(houseName)"
        }
        return !houseName.isEmpty ? houseName : projectName
    }

    func isSameHouse(as other: HouseInfo) -> Bool {
        houseCode == other.houseCode
            && projectCode == other.projectCode
            && buildingCode == other.buildingCode
    }
}

struct DiscoveredBlePeripheral: Equatable, Codable, Identifiable {
    var id: UUID { remoteId }
    var remoteId: UUID
    var advertisedName: String
    var rssi: Int
    var seenAt: Date

    init(
        remoteId: UUID,
        advertisedName: String,
        rssi: Int,
        seenAt: Date = Date()
    ) {
        self.remoteId = remoteId
        self.advertisedName = advertisedName
        self.rssi = rssi
        self.seenAt = seenAt
    }
}

struct OpenInfoDTO: Codable, Equatable {
    var enclosureStr: String
    var expireTime: String
    var host: String
    var ryxHouseCode: String
    var ryxUserId: String
    var salt: String
    var version: String
    var userType: String

    init(
        enclosureStr: String,
        expireTime: String,
        host: String,
        ryxHouseCode: String,
        ryxUserId: String,
        salt: String,
        version: String,
        userType: String
    ) {
        self.enclosureStr = enclosureStr
        self.expireTime = expireTime
        self.host = host
        self.ryxHouseCode = ryxHouseCode
        self.ryxUserId = ryxUserId
        self.salt = salt
        self.version = version
        self.userType = userType
    }

    init(json: [String: Any]) {
        enclosureStr = Self.stringValue(json["enclosureStr"])
        let primaryExpire = Self.stringValue(json["expireTime"])
        expireTime = !primaryExpire.isEmpty ? primaryExpire : Self.stringValue(json["expireDate"])
        host = Self.stringValue(json["host"])
        ryxHouseCode = Self.stringValue(json["ryxHouseCode"])
        ryxUserId = Self.stringValue(json["ryxUserId"])
        salt = Self.stringValue(json["salt"])
        version = Self.stringValue(json["version"])
        userType = Self.stringValue(json["userType"])
    }

    func computeEncryptInfo() -> String {
        ZhuzherCrypto.generateEncryptInfo(
            userType: userType,
            ryxUserId: ryxUserId,
            enclosureStr: enclosureStr,
            expireTime: expireTime,
            version: version,
            salt: salt
        )
    }

    private static func stringValue(_ raw: Any?) -> String {
        guard let raw, !(raw is NSNull) else { return "" }
        return "\(raw)"
    }
}

enum OpenChannel: String, Codable, Equatable {
    case remote
    case bluetooth
    case dualRace
}

enum DeviceVendorType: String, Codable {
    case easygo
    case wanrui
    case yunding
}

struct AccessDevice: Codable, Equatable, Identifiable {
    var id: String { uniqueKey }
    var uniqueKey: String
    var deviceId: String
    var code: String
    var name: String
    var deviceType: String
    var deviceModel: String
    var vendor: DeviceVendorType
    var supportsBluetooth: Bool
    var supportsRemote: Bool
    var isOnline: Bool
    var houseCode: String?
    var buildingCode: String?
    var projectCode: String?
    var wrOpenType: String?
    var wrDevPwd: String?
    var isFavorite: Bool
    var matchedBlePeripheral: DiscoveredBlePeripheral? = nil

    enum CodingKeys: String, CodingKey {
        case uniqueKey
        case deviceId
        case code
        case name
        case deviceType
        case deviceModel
        case vendor
        case supportsBluetooth
        case supportsRemote
        case isOnline
        case houseCode
        case buildingCode
        case projectCode
        case wrOpenType
        case wrDevPwd
        case isFavorite
    }

    init(
        uniqueKey: String,
        deviceId: String,
        code: String,
        name: String,
        deviceType: String = "",
        deviceModel: String = "",
        vendor: DeviceVendorType,
        supportsBluetooth: Bool,
        supportsRemote: Bool,
        isOnline: Bool = true,
        houseCode: String? = nil,
        buildingCode: String? = nil,
        projectCode: String? = nil,
        wrOpenType: String? = nil,
        wrDevPwd: String? = nil,
        isFavorite: Bool = false,
        matchedBlePeripheral: DiscoveredBlePeripheral? = nil
    ) {
        self.uniqueKey = uniqueKey
        self.deviceId = deviceId
        self.code = code
        self.name = name
        self.deviceType = deviceType
        self.deviceModel = deviceModel
        self.vendor = vendor
        self.supportsBluetooth = supportsBluetooth
        self.supportsRemote = supportsRemote
        self.isOnline = isOnline
        self.houseCode = houseCode
        self.buildingCode = buildingCode
        self.projectCode = projectCode
        self.wrOpenType = wrOpenType
        self.wrDevPwd = wrDevPwd
        self.isFavorite = isFavorite
        self.matchedBlePeripheral = matchedBlePeripheral
    }

    var isBleNearby: Bool {
        matchedBlePeripheral != nil
    }

    var vendorLabel: String {
        switch vendor {
        case .easygo:
            return deviceType.isEmpty ? "睿开" : deviceType
        case .wanrui:
            return "万睿门禁"
        case .yunding:
            return "云丁门禁"
        }
    }
}

struct OpenDoorResult: Equatable {
    var isSuccess: Bool
    var channel: OpenChannel?
    var message: String
    var errorCode: Int?

    init(
        isSuccess: Bool,
        channel: OpenChannel? = nil,
        message: String,
        errorCode: Int? = nil
    ) {
        self.isSuccess = isSuccess
        self.channel = channel
        self.message = message
        self.errorCode = errorCode
    }
}

struct CachedWatchDashboard: Codable, Equatable {
    var currentHouse: HouseInfo
    var mainHouse: HouseInfo?
    var houses: [HouseInfo]
    var devices: [AccessDevice]
    var userMobile: String
    var userDisplayName: String
    var updatedAt: Date
}
