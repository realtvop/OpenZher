import Foundation

// TODO: Implement full Codable models for Worker sync, Zhuzher API, and local caching.

struct CloudSyncConfig: Codable, Equatable {
    var workerUrl: String
    var secret: String
}

struct SharedDeviceProfile: Codable, Equatable {
    var deviceUuid: String
    var model: String
    var osVersion: String
}

struct TokenData: Codable, Equatable {
    var accessToken: String
    var refreshToken: String
    var expires: Int
    var expiresIn: Int
    var userID: String
    var scope: String
    var tokenType: String
}

struct V1TokenData: Codable, Equatable {
    var accessToken: String
    var refreshToken: String
    var expires: Int
    var tokenType: String
}

struct CloudSessionSnapshot: Codable, Equatable {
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
    var vendor: DeviceVendorType
    var supportsBluetooth: Bool
    var supportsRemote: Bool
}

struct OpenDoorResult: Equatable {
    var isSuccess: Bool
    var message: String
}

struct CachedWatchDashboard: Codable, Equatable {
    var currentHouse: HouseInfo
    var houses: [HouseInfo]
    var devices: [AccessDevice]
}
