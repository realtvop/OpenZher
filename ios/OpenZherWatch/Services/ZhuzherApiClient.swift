import Foundation

struct ZhuzherApiError: Error, LocalizedError, Equatable {
    let code: Int
    let message: String

    var isSessionExpired: Bool {
        code == 401 || code == 403
    }

    var errorDescription: String? {
        message.isEmpty ? "请求失败 (\(code))" : message
    }
}

struct UserDetailDTO {
    let id: String
    let nickname: String
    let fullname: String
    let realname: String
    let mobile: String
    let mainHouseCode: String
    let mainHouseName: String
    let mainBuildingCode: String
    let mainBuildingName: String
    let mainProjectCode: String
    let mainProjectName: String
    let mainStreetCode: String

    init(json: [String: Any]) {
        id = Self.stringValue(json["id"])
        nickname = Self.stringValue(json["nickname"])
        fullname = Self.stringValue(json["fullname"])
        realname = Self.stringValue(json["realname"])
        mobile = Self.stringValue(json["mobile"])
        mainHouseCode = Self.stringValue(json["mainHouseCode"])
        mainHouseName = Self.stringValue(json["mainHouseName"])
        // 兼容住这儿后端历史拼写错误 `mainBuidingCode`
        let buildingTypo = Self.stringValue(json["mainBuidingCode"])
        mainBuildingCode = !buildingTypo.isEmpty ? buildingTypo : Self.stringValue(json["mainBuildingCode"])
        mainBuildingName = Self.stringValue(json["mainBuildingName"])
        mainProjectCode = Self.stringValue(json["mainProjectCode"])
        mainProjectName = Self.stringValue(json["mainProjectName"])
        mainStreetCode = Self.stringValue(json["mainStreetCode"])
    }

    var bestDisplayName: String {
        if !fullname.isEmpty { return fullname }
        if !realname.isEmpty { return realname }
        if !nickname.isEmpty { return nickname }
        return mobile
    }

    func toMainHouse(fallbackStreetCode: String = "") -> HouseInfo? {
        if mainProjectCode.isEmpty && mainHouseCode.isEmpty {
            return nil
        }
        return HouseInfo(
            houseCode: mainHouseCode,
            houseName: mainHouseName,
            buildingCode: mainBuildingCode,
            buildingName: mainBuildingName,
            projectCode: mainProjectCode,
            projectName: mainProjectName,
            streetCode: !mainStreetCode.isEmpty ? mainStreetCode : fallbackStreetCode
        )
    }

    private static func stringValue(_ raw: Any?) -> String {
        guard let raw, !(raw is NSNull) else { return "" }
        return "\(raw)"
    }
}

struct EasygoDeviceDTO {
    let deviceId: String
    let deviceCode: String
    let deviceName: String
    let deviceType: String
    let deviceModel: String
    let bluetooth: Int
    let remoteOpen: Int
    let onlineStatus: Int
    let houseCode: String?
    let buildingCode: String?
    let projectCode: String?

    init(json: [String: Any]) {
        deviceId = ZhuzherApiClient.stringValue(json["deviceId"])
        deviceCode = ZhuzherApiClient.stringValue(json["deviceCode"])
        deviceName = ZhuzherApiClient.stringValue(json["deviceName"])
        deviceType = ZhuzherApiClient.stringValue(json["deviceType"])
        deviceModel = ZhuzherApiClient.stringValue(json["deviceModel"])
        bluetooth = ZhuzherApiClient.intValue(json["bluetooth"], fallback: -1)
        remoteOpen = ZhuzherApiClient.intValue(json["remoteOpen"], fallback: 0)
        onlineStatus = ZhuzherApiClient.intValue(json["onlineStatus"], fallback: 1)
        houseCode = ZhuzherApiClient.optionalStringValue(json["houseCode"])
        buildingCode = ZhuzherApiClient.optionalStringValue(json["buildingCode"])
        projectCode = ZhuzherApiClient.optionalStringValue(json["projectCode"])
    }

    func toDomain(currentHouse: HouseInfo, isFavorite: Bool = false) -> AccessDevice {
        let keySuffix = !deviceCode.isEmpty ? deviceCode : deviceId
        return AccessDevice(
            uniqueKey: "easygo:\(keySuffix)",
            deviceId: deviceId,
            code: deviceCode,
            name: deviceName,
            deviceType: deviceType,
            deviceModel: deviceModel,
            vendor: .easygo,
            supportsBluetooth: bluetooth == 1,
            supportsRemote: remoteOpen == 1,
            isOnline: onlineStatus == 1,
            houseCode: houseCode ?? currentHouse.houseCode,
            buildingCode: buildingCode ?? currentHouse.buildingCode,
            projectCode: projectCode ?? currentHouse.projectCode,
            isFavorite: isFavorite
        )
    }
}

struct WrDeviceDTO {
    let devId: String
    let devName: String
    let devPwd: String?
    let openType: String
    let devType: String?

    init(json: [String: Any]) {
        let primaryId = ZhuzherApiClient.stringValue(json["devId"])
        devId = !primaryId.isEmpty ? primaryId : ZhuzherApiClient.stringValue(json["id"])
        let rawName = ZhuzherApiClient.stringValue(json["devName"])
        devName = rawName.isEmpty ? "万睿门禁" : rawName
        devPwd = ZhuzherApiClient.optionalStringValue(json["devPwd"])
            ?? ZhuzherApiClient.optionalStringValue(json["pwd"])
        let rawOpenType = ZhuzherApiClient.stringValue(json["openType"])
        openType = rawOpenType.isEmpty ? "3" : rawOpenType
        devType = ZhuzherApiClient.optionalStringValue(json["devType"])
    }

    func toDomain(currentHouse: HouseInfo, isFavorite: Bool = false) -> AccessDevice {
        // openType: 1=纯蓝牙, 2=纯远程, 3=双通道, 4=蓝牙广播/仅蓝牙
        let supportsBle = openType == "1" || openType == "3" || openType == "4"
        let supportsNet = openType == "2" || openType == "3"
        return AccessDevice(
            uniqueKey: "wr:\(devId)",
            deviceId: devId,
            code: devId,
            name: devName,
            deviceType: "万睿",
            deviceModel: devType ?? "",
            vendor: .wanrui,
            supportsBluetooth: supportsBle,
            supportsRemote: supportsNet,
            isOnline: true,
            houseCode: currentHouse.houseCode,
            buildingCode: currentHouse.buildingCode,
            projectCode: currentHouse.projectCode,
            wrOpenType: openType,
            wrDevPwd: devPwd,
            isFavorite: isFavorite
        )
    }
}

struct YdDeviceDTO {
    let uuid: String
    let name: String

    init(json: [String: Any]) {
        let rawUuid = ZhuzherApiClient.stringValue(json["uuid"])
        let rawDeviceId = ZhuzherApiClient.stringValue(json["device_id"])
        let rawCode = ZhuzherApiClient.stringValue(json["code"])
        uuid = !rawUuid.isEmpty ? rawUuid : (!rawDeviceId.isEmpty ? rawDeviceId : rawCode)

        let rawName = ZhuzherApiClient.stringValue(json["name"])
        let rawDeviceName = ZhuzherApiClient.stringValue(json["device_name"])
        name = !rawName.isEmpty ? rawName : (!rawDeviceName.isEmpty ? rawDeviceName : "云丁门禁")
    }

    func toDomain(currentHouse: HouseInfo, isFavorite: Bool = false) -> AccessDevice {
        AccessDevice(
            uniqueKey: "yd:\(uuid)",
            deviceId: uuid,
            code: uuid,
            name: name,
            deviceType: "云丁",
            vendor: .yunding,
            supportsBluetooth: false,
            supportsRemote: true,
            isOnline: true,
            houseCode: currentHouse.houseCode,
            buildingCode: currentHouse.buildingCode,
            projectCode: currentHouse.projectCode,
            isFavorite: isFavorite
        )
    }
}

final class ZhuzherApiClient {
    static let apiBaseUrl = "https://api.5th.zone"
    static let chaosBaseUrl = "https://api.5th.zone/p/chaos"
    static let acsBaseUrl = "https://acs.vankeservice.com/acs-app-api"

    private static let requestTimeout: TimeInterval = 12
    private let storage: WatchStorage
    private let session: URLSession
    private let cookieLock = NSLock()
    private var cookieJar: [String: [String: String]]

    init(storage: WatchStorage) {
        self.storage = storage
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = Self.requestTimeout
        configuration.timeoutIntervalForResource = Self.requestTimeout
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        self.session = URLSession(configuration: configuration)
        self.cookieJar = storage.loadCookies()
    }

    func reloadCookiesFromStorage() {
        cookieLock.lock()
        defer { cookieLock.unlock() }
        cookieJar = storage.loadCookies()
    }

    // MARK: - Query APIs

    func fetchMainStreetCode() async throws -> String? {
        guard let url = URL(string: "\(Self.apiBaseUrl)/hermes/api/street/main") else {
            throw ZhuzherApiError(code: -1, message: "无效请求地址")
        }
        let result = try await performRequest(url: url, method: "GET", includeContentType: false)
        guard let dict = result as? [String: Any] else { return nil }
        let code = Self.stringValue(dict["streetCode"])
        return code.isEmpty ? nil : code
    }

    func fetchUserDetail() async throws -> UserDetailDTO {
        guard let url = URL(string: "\(Self.chaosBaseUrl)/snare/api/zhuzher/user/detail") else {
            throw ZhuzherApiError(code: -1, message: "无效请求地址")
        }
        let result = try await performRequest(url: url, method: "GET", includeContentType: false)
        guard let dict = result as? [String: Any] else {
            throw ZhuzherApiError(code: -1, message: "无法解析用户详情")
        }
        return UserDetailDTO(json: dict)
    }

    func fetchProjectHouses(projectCode: String, streetCode: String = "") async throws -> [HouseInfo] {
        let encodedProject = projectCode.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? projectCode
        guard let url = URL(string: "\(Self.chaosBaseUrl)/snare/api/zhuzher/project/houses/\(encodedProject)") else {
            throw ZhuzherApiError(code: -1, message: "无效请求地址")
        }
        let result = try await performRequest(
            url: url,
            method: "GET",
            includeContentType: false,
            overrideProjectCode: projectCode
        )
        guard let list = result as? [[String: Any]] else {
            return []
        }
        return list.map { dict in
            HouseInfo(
                houseCode: Self.stringValue(dict["houseCode"]),
                houseName: Self.stringValue(dict["houseName"]),
                buildingCode: Self.stringValue(dict["buildingCode"]),
                buildingName: Self.stringValue(dict["buildingName"]),
                projectCode: Self.stringValue(dict["projectCode"]),
                projectName: Self.stringValue(dict["projectName"]),
                streetCode: streetCode
            )
        }
    }

    func fetchEasygoDevices(
        buildingCode: String,
        houseCode: String,
        projectCode: String
    ) async throws -> [EasygoDeviceDTO] {
        guard let url = URL(string: "\(Self.chaosBaseUrl)/spass/api/open/v2/devices") else {
            throw ZhuzherApiError(code: -1, message: "无效请求地址")
        }
        let bodyStr = "[\(Self.buildJsonObject([("buildingCode", buildingCode), ("houseCode", houseCode), ("projectCode", projectCode)]))]"
        let result = try await performRequest(
            url: url,
            method: "POST",
            body: Data(bodyStr.utf8),
            overrideProjectCode: projectCode
        )
        guard let list = result as? [[String: Any]] else {
            return []
        }
        return list.map(EasygoDeviceDTO.init(json:))
    }

    func fetchYundingDevices(projectCode: String? = nil) async throws -> [YdDeviceDTO] {
        guard let url = URL(string: "\(Self.chaosBaseUrl)/fd/api/entrance/v1/devices?type=yunding") else {
            throw ZhuzherApiError(code: -1, message: "无效请求地址")
        }
        let result = try await performRequest(
            url: url,
            method: "GET",
            includeContentType: false,
            overrideProjectCode: projectCode
        )
        guard let dict = result as? [String: Any],
              let list = dict["yunding"] as? [[String: Any]] else {
            return []
        }
        return list.map(YdDeviceDTO.init(json:))
    }

    func fetchAcsAuthList(
        propertyCode: String,
        projectCode: String,
        userName: String
    ) async throws -> [WrDeviceDTO] {
        let bodyStr = Self.buildJsonObject([
            ("propertyCode", propertyCode),
            ("projectCode", projectCode),
            ("userName", userName)
        ])
        let timestampSec = Int(Date().timeIntervalSince1970)
        let sign = ZhuzherCrypto.computeAcsSign(jsonBody: bodyStr, timestampSec: timestampSec)

        var components = URLComponents(string: "\(Self.acsBaseUrl)/appi/busi/reserve/getAuthList")
        components?.queryItems = [
            URLQueryItem(name: "sign", value: sign),
            URLQueryItem(name: "timestamp", value: String(timestampSec))
        ]
        guard let url = components?.url else {
            throw ZhuzherApiError(code: -1, message: "无效请求地址")
        }

        let result = try await performRequest(
            url: url,
            method: "POST",
            body: Data(bodyStr.utf8),
            overrideProjectCode: projectCode
        )
        guard let list = result as? [[String: Any]] else {
            return []
        }
        return list.map(WrDeviceDTO.init(json:)).filter { !$0.devId.isEmpty }
    }

    /// §5.3 获取 VK 蓝牙门禁加密通行信息：`POST /p/chaos/spass/api/open/v2/generate/info`。
    func fetchGenerateInfo(
        projectCode: String,
        houseCode: String
    ) async throws -> OpenInfoDTO {
        guard let url = URL(string: "\(Self.chaosBaseUrl)/spass/api/open/v2/generate/info") else {
            throw ZhuzherApiError(code: -1, message: "无效请求地址")
        }
        let bodyStr = Self.buildJsonObject([
            ("projectCode", projectCode),
            ("houseCode", houseCode)
        ])
        let result = try await performRequest(
            url: url,
            method: "POST",
            body: Data(bodyStr.utf8),
            overrideProjectCode: projectCode
        )
        guard let dict = result as? [String: Any] else {
            throw ZhuzherApiError(code: -1, message: "获取加密通行信息失败")
        }
        return OpenInfoDTO(json: dict)
    }

    // MARK: - Remote Door Open APIs

    func openEasygoRemote(deviceCode: String) async throws {
        await reportEasygoStage(way: 2, status: 2)
        guard let url = URL(string: "\(Self.chaosBaseUrl)/fd/api/entrance/v1/easygo/open") else {
            throw ZhuzherApiError(code: -1, message: "无效请求地址")
        }
        let bodyStr = Self.buildJsonObject([("device_code", deviceCode)])
        _ = try await performRequest(url: url, method: "POST", body: Data(bodyStr.utf8))
        await reportEasygoStage(way: 1, status: 1)
    }

    func openWanruiRemote(
        userName: String,
        devId: String,
        buildingCode: String,
        propertyCode: String,
        projectCode: String
    ) async throws {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let timestampSec = Int(nowMs / 1000)
        let openUnique = ZhuzherCrypto.randomHex(byteCount: 16)

        let bodyStr = Self.buildJsonObject([
            ("userName", userName),
            ("devId", devId),
            ("openUnique", openUnique),
            ("openDate", String(nowMs)),
            ("devName", devId),
            ("openWay", "3"),
            ("buildingCode", buildingCode),
            ("propertyCode", propertyCode),
            ("projectCode", projectCode)
        ])

        let sign = ZhuzherCrypto.computeAcsSign(jsonBody: bodyStr, timestampSec: timestampSec)
        var components = URLComponents(string: "\(Self.acsBaseUrl)/appi/busi/remote/openRemote")
        components?.queryItems = [
            URLQueryItem(name: "sign", value: sign),
            URLQueryItem(name: "timestamp", value: String(timestampSec)),
            URLQueryItem(name: "accessToken", value: ZhuzherCrypto.acsAccessToken),
            URLQueryItem(name: "mchId", value: ZhuzherCrypto.acsMchId)
        ]
        guard let url = components?.url else {
            throw ZhuzherApiError(code: -1, message: "无效请求地址")
        }

        _ = try await performRequest(
            url: url,
            method: "POST",
            body: Data(bodyStr.utf8),
            overrideProjectCode: projectCode
        )
    }

    func openYundingRemote(uuid: String) async throws {
        var components = URLComponents(string: "\(Self.chaosBaseUrl)/fd/api/entrance/v1/open_access_control")
        components?.queryItems = [
            URLQueryItem(name: "uuid", value: uuid)
        ]
        guard let url = components?.url else {
            throw ZhuzherApiError(code: -1, message: "无效请求地址")
        }
        _ = try await performRequest(url: url, method: "GET", includeContentType: false)
    }

    // MARK: - Private Request Pipeline

    private func reportEasygoStage(way: Int, status: Int) async {
        guard let url = URL(string: "\(Self.chaosBaseUrl)/fd/api/entrance/v1/open_easygo") else {
            return
        }
        let bodyStr = "{\"way\":\(way),\"status\":\(status)}"
        _ = try? await performRequest(url: url, method: "POST", body: Data(bodyStr.utf8))
    }

    private func performRequest(
        url: URL,
        method: String,
        body: Data? = nil,
        includeContentType: Bool = true,
        overrideProjectCode: String? = nil
    ) async throws -> Any? {
        guard let snapshot = storage.loadCloudSession() else {
            throw ZhuzherApiError(code: 401, message: "登录会话不存在，请先同步")
        }
        let token = snapshot.token
        if token.accessToken.isEmpty || token.isExpired {
            throw ZhuzherApiError(code: 401, message: "登录会话已过期")
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = Self.requestTimeout
        request.httpBody = body

        let headers = buildHeaders(
            url: url,
            snapshot: snapshot,
            includeContentType: includeContentType,
            overrideProjectCode: overrideProjectCode
        )
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }

        do {
            let (data, rawResponse) = try await session.data(for: request)
            guard let httpResponse = rawResponse as? HTTPURLResponse else {
                throw ZhuzherApiError(code: -1, message: "响应格式异常")
            }
            updateCookiesFromResponse(url: url, response: httpResponse)
            return try unwrapBaseResponse(data: data, response: httpResponse)
        } catch let error as ZhuzherApiError {
            throw error
        } catch let urlError as URLError where urlError.code == .timedOut {
            throw ZhuzherApiError(code: -1, message: "网络请求超时")
        } catch {
            throw ZhuzherApiError(code: -1, message: "网络连接失败")
        }
    }

    private func buildHeaders(
        url: URL,
        snapshot: CloudSessionSnapshot,
        includeContentType: Bool,
        overrideProjectCode: String?
    ) -> [String: String] {
        let profile = snapshot.deviceProfile
        let timestampMs = String(Int64(Date().timeIntervalSince1970 * 1000))
        let projectCode = overrideProjectCode ?? storage.loadProjectCode()
        let streetCode = storage.loadStreetCode()

        var headers: [String: String] = [
            "X-Platform": ZhuzherCrypto.platformName,
            "X-Version": ZhuzherCrypto.appVersionName,
            "X-API-Version": ZhuzherCrypto.appVersionCode,
            "X-Device-ID": profile.deviceUuid,
            "X-Timestamp": timestampMs,
            "User-Agent": "Zhuzher-\(ZhuzherCrypto.platformName)-\(ZhuzherCrypto.appVersionName)-\(profile.model)-\(profile.osVersion)",
            "Zhuzher-Project-Code": projectCode,
            "Authorization": "Bearer \(snapshot.token.accessToken)"
        ]

        if includeContentType {
            headers["Content-Type"] = "application/json; charset=UTF-8"
        }
        if !streetCode.isEmpty {
            headers["Zhuzher-Street-Code"] = streetCode
        }
        if let host = url.host {
            cookieLock.lock()
            let hostCookies = cookieJar[host]
            cookieLock.unlock()
            if let hostCookies, !hostCookies.isEmpty {
                headers["Cookie"] = hostCookies
                    .sorted { $0.key < $1.key }
                    .map { "\($0.key)=\($0.value)" }
                    .joined(separator: "; ")
            }
        }
        return headers
    }

    private func updateCookiesFromResponse(url: URL, response: HTTPURLResponse) {
        guard let host = url.host,
              CloudSessionSnapshot.allowedCookieHosts.contains(host) else {
            return
        }
        var rawSetCookie: String?
        for (key, value) in response.allHeaderFields {
            if let keyStr = key as? String,
               keyStr.lowercased() == "set-cookie",
               let valStr = value as? String {
                rawSetCookie = valStr
                break
            }
        }
        guard let headerValue = rawSetCookie, !headerValue.isEmpty else { return }

        // 拆分多个 Set-Cookie，忽略 Expires=Sun, 26-Apr-... 中的逗号
        let cookieParts = splitSetCookieHeader(headerValue)
        cookieLock.lock()
        var hostMap = cookieJar[host] ?? [:]
        for part in cookieParts {
            let firstSegment = part.split(separator: ";", maxSplits: 1).first.map(String.init)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard let eqIndex = firstSegment.firstIndex(of: "="), eqIndex > firstSegment.startIndex else {
                continue
            }
            let name = String(firstSegment[..<eqIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            let value = String(firstSegment[firstSegment.index(after: eqIndex)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty {
                hostMap.removeValue(forKey: name)
            } else {
                hostMap[name] = value
            }
        }
        cookieJar[host] = hostMap
        let snapshotToSave = cookieJar
        cookieLock.unlock()
        storage.saveCookies(snapshotToSave)
    }

    private func splitSetCookieHeader(_ raw: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: ",(?=\\s*[A-Za-z0-9_\\-]+=)") else {
            return [raw]
        }
        let nsRange = NSRange(raw.startIndex..., in: raw)
        let matches = regex.matches(in: raw, range: nsRange)
        if matches.isEmpty {
            return [raw]
        }
        var parts: [String] = []
        var currentStart = raw.startIndex
        for match in matches {
            guard let range = Range(match.range, in: raw) else { continue }
            parts.append(String(raw[currentStart..<range.lowerBound]))
            currentStart = range.upperBound
        }
        parts.append(String(raw[currentStart...]))
        return parts
    }

    private func unwrapBaseResponse(data: Data, response: HTTPURLResponse) throws -> Any? {
        guard (200..<300).contains(response.statusCode) else {
            throw ZhuzherApiError(
                code: response.statusCode,
                message: "网络请求失败 (HTTP \(response.statusCode))"
            )
        }
        guard let map = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ZhuzherApiError(code: -1, message: "响应格式异常")
        }
        let code = Self.intValue(map["code"], fallback: 200)
        if code != 200 && code != 0 {
            let rawMsg = Self.stringValue(map["message"])
            let rawErrMsg = Self.stringValue(map["errMsg"])
            let message = !rawMsg.isEmpty ? rawMsg : (!rawErrMsg.isEmpty ? rawErrMsg : "请求失败 (\(code))")
            throw ZhuzherApiError(code: code, message: message)
        }
        if let result = map["result"], !(result is NSNull) {
            return result
        }
        if let dataObj = map["data"], !(dataObj is NSNull) {
            return dataObj
        }
        return nil
    }

    // MARK: - JSON & Parsing Utilities

    static func stringValue(_ raw: Any?) -> String {
        guard let raw, !(raw is NSNull) else { return "" }
        return "\(raw)"
    }

    static func optionalStringValue(_ raw: Any?) -> String? {
        guard let raw, !(raw is NSNull) else { return nil }
        let str = "\(raw)"
        return str.isEmpty ? nil : str
    }

    static func intValue(_ raw: Any?, fallback: Int = 0) -> Int {
        if let intVal = raw as? Int { return intVal }
        if let numVal = raw as? NSNumber { return numVal.intValue }
        if let strVal = raw as? String, let parsed = Int(strVal) { return parsed }
        return fallback
    }

    private static func buildJsonObject(_ pairs: [(String, String)]) -> String {
        let fields = pairs.map { key, value in
            "\"\(escapeJsonString(key))\":\"\(escapeJsonString(value))\""
        }
        return "{\(fields.joined(separator: ","))}"
    }

    private static func escapeJsonString(_ value: String) -> String {
        var escaped = ""
        escaped.reserveCapacity(value.count)
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": escaped.append("\\\"")
            case "\\": escaped.append("\\\\")
            case "\n": escaped.append("\\n")
            case "\r": escaped.append("\\r")
            case "\t": escaped.append("\\t")
            default:
                if scalar.value < 0x20 {
                    escaped.append(String(format: "\\u%04x", scalar.value))
                } else {
                    escaped.unicodeScalars.append(scalar)
                }
            }
        }
        return escaped
    }
}
