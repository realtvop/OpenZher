import Foundation
import WatchConnectivity

enum WatchConnectivityError: LocalizedError {
    case unsupported
    case phoneUnreachable
    case invalidReply
    case remoteMessage(String)
    case sendFailed(String)

    var errorDescription: String? {
        switch self {
        case .unsupported:
            return "当前设备不支持与 iPhone 同步"
        case .phoneUnreachable:
            return "未连接到 iPhone，请保持手机上的开这儿处于前台或靠近手机"
        case .invalidReply:
            return "从 iPhone 获取到的配对配置无效"
        case .remoteMessage(let message):
            return message
        case .sendFailed(let reason):
            return "向 iPhone 请求配对失败：\(reason)"
        }
    }
}

final class WatchConnectivityReceiver: NSObject, ObservableObject, WCSessionDelegate {
    @Published var isPhoneReachable: Bool = false

    var onReceivePairingPayload: ((_ workerUrl: String, _ secret: String, _ pushedAt: Int64) -> Void)?

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        if session.activationState != .activated {
            session.activate()
        } else {
            updateReachability(session.isReachable)
            handlePayloadIfValid(session.receivedApplicationContext)
        }
    }

    func requestPairingFromPhone() async -> Result<(workerUrl: String, secret: String, pushedAt: Int64), Error> {
        guard WCSession.isSupported() else {
            return .failure(WatchConnectivityError.unsupported)
        }
        let session = WCSession.default
        guard session.activationState == .activated && session.isReachable else {
            return .failure(WatchConnectivityError.phoneUnreachable)
        }

        return await withCheckedContinuation { continuation in
            session.sendMessage(
                ["action": "requestPairingConfig"],
                replyHandler: { reply in
                    if (reply["found"] as? Bool) == true,
                       let rawUrl = reply["workerUrl"] as? String,
                       let rawSecret = reply["secret"] as? String {
                        let workerUrl = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
                        let secret = rawSecret.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !workerUrl.isEmpty, !secret.isEmpty else {
                            continuation.resume(returning: .failure(WatchConnectivityError.invalidReply))
                            return
                        }
                        let pushedAt = (reply["pushedAt"] as? NSNumber)?.int64Value
                            ?? Int64(Date().timeIntervalSince1970 * 1000)
                        continuation.resume(returning: .success((
                            workerUrl: workerUrl,
                            secret: secret,
                            pushedAt: pushedAt
                        )))
                    } else {
                        let message = (reply["message"] as? String)?
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        let fallback = (message?.isEmpty == false)
                            ? message!
                            : "请先在 iPhone 端打开开这儿并登录云同步"
                        continuation.resume(returning: .failure(WatchConnectivityError.remoteMessage(fallback)))
                    }
                },
                errorHandler: { error in
                    continuation.resume(returning: .failure(WatchConnectivityError.sendFailed(error.localizedDescription)))
                }
            )
        }
    }

    // MARK: - WCSessionDelegate

    func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        updateReachability(session.isReachable)
        guard activationState == .activated else { return }
        handlePayloadIfValid(session.receivedApplicationContext)
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        updateReachability(session.isReachable)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        handlePayloadIfValid(applicationContext)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        handlePayloadIfValid(message)
    }

    func session(
        _ session: WCSession,
        didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        handlePayloadIfValid(message)
        replyHandler(["ok": true])
    }

    // MARK: - Private Helpers

    private func updateReachability(_ reachable: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.isPhoneReachable = reachable
        }
    }

    private func handlePayloadIfValid(_ payload: [String: Any]) {
        guard let rawUrl = payload["workerUrl"] as? String,
              let rawSecret = payload["secret"] as? String
        else {
            return
        }
        let workerUrl = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = rawSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !workerUrl.isEmpty, !secret.isEmpty else {
            return
        }
        let pushedAt = (payload["pushedAt"] as? NSNumber)?.int64Value ?? 0
        DispatchQueue.main.async { [weak self] in
            self?.onReceivePairingPayload?(workerUrl, secret, pushedAt)
        }
    }
}
