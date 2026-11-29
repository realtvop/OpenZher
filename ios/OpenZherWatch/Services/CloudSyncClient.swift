import Foundation

enum CloudFetchResult: Equatable {
    case notModified
    case empty
    case session(CloudSessionSnapshot)
}

enum CloudPreferencesFetchResult: Equatable {
    case notModified
    case empty
    case preferences(CloudPreferencesSnapshot)
}

struct CloudSyncError: Error, LocalizedError, Equatable {
    let code: Int
    let message: String
    let isAuthOrNotFound: Bool

    init(code: Int, message: String, isAuthOrNotFound: Bool = false) {
        self.code = code
        self.message = message
        self.isAuthOrNotFound = isAuthOrNotFound
    }

    var errorDescription: String? { message }

    static let uninitializedWorkerMessage = "Worker 尚未初始化，请先在手机 App 登录并同步到 Worker"
}

private final class NoRedirectSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

final class CloudSyncClient {
    private static let requestTimeout: TimeInterval = 12
    private let session: URLSession
    private let delegate = NoRedirectSessionDelegate()

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = Self.requestTimeout
        configuration.timeoutIntervalForResource = Self.requestTimeout
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        self.session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    func fetchSession(
        workerUrl: String,
        secret: String,
        ifNoneMatchVersion: Int? = nil
    ) async throws -> CloudFetchResult {
        let (data, response) = try await request(
            method: "GET",
            path: "/v1/session",
            workerUrl: workerUrl,
            secret: secret,
            ifNoneMatchVersion: ifNoneMatchVersion
        )
        if response.statusCode == 304 {
            return .notModified
        }
        let json = try parseSuccessJson(data: data, response: response)
        if let hasSession = json["hasSession"] as? Bool, !hasSession {
            return .empty
        }
        let snapshot = try decodeSessionSnapshot(from: json)
        return .session(snapshot)
    }

    func refreshSession(
        workerUrl: String,
        secret: String
    ) async throws -> (session: CloudSessionSnapshot, refreshed: Bool) {
        let (data, response) = try await request(
            method: "POST",
            path: "/v1/session/refresh",
            workerUrl: workerUrl,
            secret: secret
        )
        let json = try parseSuccessJson(data: data, response: response)
        guard let refreshed = json["refreshed"] as? Bool else {
            throw Self.invalidResponseError
        }
        let snapshot = try decodeSessionSnapshot(from: json)
        return (session: snapshot, refreshed: refreshed)
    }

    func fetchPreferences(
        workerUrl: String,
        secret: String,
        ifNoneMatchVersion: Int? = nil
    ) async throws -> CloudPreferencesFetchResult {
        let (data, response) = try await request(
            method: "GET",
            path: "/v1/preferences",
            workerUrl: workerUrl,
            secret: secret,
            ifNoneMatchVersion: ifNoneMatchVersion
        )
        if response.statusCode == 304 {
            return .notModified
        }
        let json = try parseSuccessJson(data: data, response: response)
        if let hasPreferences = json["hasPreferences"] as? Bool, !hasPreferences {
            return .empty
        }
        let snapshot = try decodePreferencesSnapshot(from: json)
        return .preferences(snapshot)
    }

    // MARK: - Private Helpers

    private static let invalidResponseError = CloudSyncError(
        code: -1,
        message: "Worker 响应格式异常"
    )

    private func request(
        method: String,
        path: String,
        workerUrl: String,
        secret: String,
        ifNoneMatchVersion: Int? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        if let urlError = CloudSyncConfig.validateWorkerUrl(workerUrl) {
            throw CloudSyncError(code: 400, message: urlError)
        }
        if let secretError = CloudSyncConfig.validateSecret(secret) {
            throw CloudSyncError(code: 400, message: secretError)
        }

        let baseUrl = CloudSyncConfig.normalizeWorkerUrl(workerUrl)
        guard let url = URL(string: "\(baseUrl)\(path)") else {
            throw CloudSyncError(code: 400, message: "请输入有效的 HTTPS Worker 地址")
        }

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = method
        urlRequest.timeoutInterval = Self.requestTimeout
        urlRequest.setValue("Bearer \(secret.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        if let version = ifNoneMatchVersion {
            urlRequest.setValue("\"\(version)\"", forHTTPHeaderField: "If-None-Match")
        }

        do {
            let (data, rawResponse) = try await session.data(for: urlRequest)
            guard let httpResponse = rawResponse as? HTTPURLResponse else {
                throw Self.invalidResponseError
            }
            return (data, httpResponse)
        } catch let error as CloudSyncError {
            throw error
        } catch let urlError as URLError where urlError.code == .timedOut {
            throw CloudSyncError(code: -1, message: "连接 Worker 超时")
        } catch {
            throw CloudSyncError(code: -1, message: "无法连接 Worker")
        }
    }

    private func parseSuccessJson(data: Data, response: HTTPURLResponse) throws -> [String: Any] {
        guard response.statusCode == 200 else {
            throw mapResponseError(data: data, statusCode: response.statusCode)
        }
        guard let json = decodeJsonObject(data) else {
            throw Self.invalidResponseError
        }
        return json
    }

    private func decodeJsonObject(_ data: Data) -> [String: Any]? {
        guard !data.isEmpty,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return object
    }

    private func decodeSessionSnapshot(from json: [String: Any]) throws -> CloudSessionSnapshot {
        guard let hasSession = json["hasSession"] as? Bool,
              hasSession,
              let sessionObj = json["session"] as? [String: Any],
              JSONSerialization.isValidJSONObject(sessionObj),
              let sessionData = try? JSONSerialization.data(withJSONObject: sessionObj),
              let snapshot = try? JSONDecoder().decode(CloudSessionSnapshot.self, from: sessionData),
              snapshot.isValid else {
            throw Self.invalidResponseError
        }
        return snapshot
    }

    private func decodePreferencesSnapshot(from json: [String: Any]) throws -> CloudPreferencesSnapshot {
        guard let hasPreferences = json["hasPreferences"] as? Bool,
              hasPreferences,
              let prefsObj = json["preferences"] as? [String: Any],
              JSONSerialization.isValidJSONObject(prefsObj),
              let prefsData = try? JSONSerialization.data(withJSONObject: prefsObj),
              let snapshot = try? JSONDecoder().decode(CloudPreferencesSnapshot.self, from: prefsData),
              snapshot.isValid else {
            throw Self.invalidResponseError
        }
        return snapshot
    }

    private func mapResponseError(data: Data, statusCode: Int) -> CloudSyncError {
        switch statusCode {
        case 401, 403, 404:
            return CloudSyncError(
                code: 404,
                message: "无法连接 Worker 或访问密钥无效",
                isAuthOrNotFound: true
            )
        case 502:
            let json = decodeJsonObject(data)
            let upstreamCode: Int?
            if let errorType = json?["error"] as? String,
               errorType == "upstream_refresh_failed",
               let code = json?["code"] as? Int {
                upstreamCode = code
            } else {
                upstreamCode = nil
            }
            return CloudSyncError(
                code: upstreamCode ?? statusCode,
                message: "Worker 刷新住这儿会话失败"
            )
        default:
            return CloudSyncError(
                code: statusCode,
                message: "Worker 请求失败 (\(statusCode))"
            )
        }
    }
}
