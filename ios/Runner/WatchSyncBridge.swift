import Flutter
import Foundation
import WatchConnectivity

final class WatchSyncBridge: NSObject, WCSessionDelegate {
  static let channelName = "github.realtvop.openzher/watch_sync"
  private static let lastPayloadKey = "openzher_last_watch_pairing_payload"

  private let defaults: UserDefaults
  private var channel: FlutterMethodChannel?
  private var pendingPushes: [(payload: [String: Any], result: FlutterResult)] = []

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    super.init()
  }

  func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: Self.channelName,
      binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handleMethodCall(call, result: result)
    }
    self.channel = channel
  }

  func activate() {
    guard WCSession.isSupported() else { return }
    let session = WCSession.default
    session.delegate = self
    if session.activationState != .activated {
      session.activate()
    }
  }

  // MARK: - MethodChannel Handling

  private func handleMethodCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "getWatchStatus":
      result(currentWatchStatus())
    case "pushPairingConfig":
      handlePushPairingConfig(call.arguments, result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func currentWatchStatus() -> [String: Any] {
    guard WCSession.isSupported() else {
      return [
        "isSupported": false,
        "isPaired": false,
        "isWatchAppInstalled": false,
        "isReachable": false,
      ]
    }
    let session = WCSession.default
    return [
      "isSupported": true,
      "isPaired": session.isPaired,
      "isWatchAppInstalled": session.isWatchAppInstalled,
      "isReachable": session.isReachable,
    ]
  }

  private func handlePushPairingConfig(_ arguments: Any?, result: @escaping FlutterResult) {
    guard let args = arguments as? [String: Any],
          let rawUrl = args["workerUrl"] as? String,
          let rawSecret = args["secret"] as? String
    else {
      result([
        "ok": false,
        "deliveredImmediately": false,
        "isPaired": WCSession.isSupported() ? WCSession.default.isPaired : false,
        "isWatchAppInstalled": WCSession.isSupported() ? WCSession.default.isWatchAppInstalled : false,
        "message": "配对配置参数不完整",
      ])
      return
    }

    let workerUrl = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    let secret = rawSecret.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !workerUrl.isEmpty, !secret.isEmpty else {
      result([
        "ok": false,
        "deliveredImmediately": false,
        "isPaired": WCSession.isSupported() ? WCSession.default.isPaired : false,
        "isWatchAppInstalled": WCSession.isSupported() ? WCSession.default.isWatchAppInstalled : false,
        "message": "Worker 地址或访问密钥不能为空",
      ])
      return
    }

    let pushedAt: Int64
    if let provided = (args["pushedAt"] as? NSNumber)?.int64Value, provided > 0 {
      pushedAt = provided
    } else {
      pushedAt = Int64(Date().timeIntervalSince1970 * 1000)
    }

    let payload: [String: Any] = [
      "workerUrl": workerUrl,
      "secret": secret,
      "pushedAt": NSNumber(value: pushedAt),
    ]

    // 先持久化到本地，确保手表后续主动拉取时也能立即回复
    saveLastPairingPayload(payload)

    guard WCSession.isSupported() else {
      result([
        "ok": false,
        "deliveredImmediately": false,
        "isPaired": false,
        "isWatchAppInstalled": false,
        "message": "当前设备不支持 Apple Watch 同步",
      ])
      return
    }

    let session = WCSession.default
    if session.delegate == nil {
      session.delegate = self
    }
    if session.activationState != .activated {
      pendingPushes.append((payload: payload, result: result))
      session.activate()
      return
    }

    deliverPairingPayload(payload, using: session, result: result)
  }

  private func deliverPairingPayload(
    _ payload: [String: Any],
    using session: WCSession,
    result: @escaping FlutterResult
  ) {
    guard session.isPaired else {
      result([
        "ok": false,
        "deliveredImmediately": false,
        "isPaired": false,
        "isWatchAppInstalled": false,
        "message": "未检测到已配对的 Apple Watch",
      ])
      return
    }

    guard session.isWatchAppInstalled else {
      result([
        "ok": false,
        "deliveredImmediately": false,
        "isPaired": true,
        "isWatchAppInstalled": false,
        "message": "Apple Watch 尚未安装开这儿手表端 App",
      ])
      return
    }

    do {
      try session.updateApplicationContext(payload)
    } catch {
      result([
        "ok": false,
        "deliveredImmediately": false,
        "isPaired": true,
        "isWatchAppInstalled": true,
        "message": "写入手表同步队列失败：\(error.localizedDescription)",
      ])
      return
    }

    if session.isReachable {
      session.sendMessage(payload, replyHandler: nil, errorHandler: nil)
      result([
        "ok": true,
        "deliveredImmediately": true,
        "isPaired": true,
        "isWatchAppInstalled": true,
        "message": "已实时推送到 Apple Watch",
      ])
    } else {
      result([
        "ok": true,
        "deliveredImmediately": false,
        "isPaired": true,
        "isWatchAppInstalled": true,
        "message": "已写入后台同步队列，打开手表 App 即可接收",
      ])
    }
  }

  // MARK: - Local Persistence

  private func saveLastPairingPayload(_ payload: [String: Any]) {
    defaults.set(payload, forKey: Self.lastPayloadKey)
  }

  private func loadLastPairingPayload() -> [String: Any]? {
    guard let saved = defaults.dictionary(forKey: Self.lastPayloadKey),
          let workerUrl = saved["workerUrl"] as? String,
          let secret = saved["secret"] as? String,
          !workerUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          !secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else {
      return nil
    }
    let pushedAt = (saved["pushedAt"] as? NSNumber)?.int64Value
      ?? Int64(Date().timeIntervalSince1970 * 1000)
    return [
      "workerUrl": workerUrl,
      "secret": secret,
      "pushedAt": NSNumber(value: pushedAt),
    ]
  }

  // MARK: - WCSessionDelegate

  func session(
    _ session: WCSession,
    activationDidCompleteWith activationState: WCSessionActivationState,
    error: Error?
  ) {
    DispatchQueue.main.async { [weak self] in
      guard let self, !self.pendingPushes.isEmpty else { return }
      let items = self.pendingPushes
      self.pendingPushes.removeAll()
      if activationState == .activated {
        for item in items {
          self.deliverPairingPayload(item.payload, using: session, result: item.result)
        }
      } else {
        let reason = error?.localizedDescription ?? "WatchConnectivity 会话未激活"
        for item in items {
          item.result([
            "ok": false,
            "deliveredImmediately": false,
            "isPaired": false,
            "isWatchAppInstalled": false,
            "message": "同步到 Apple Watch 失败：\(reason)",
          ])
        }
      }
    }
  }

  func sessionDidBecomeInactive(_ session: WCSession) {}

  func sessionDidDeactivate(_ session: WCSession) {
    WCSession.default.activate()
  }

  func session(
    _ session: WCSession,
    didReceiveMessage message: [String: Any],
    replyHandler: @escaping ([String: Any]) -> Void
  ) {
    guard (message["action"] as? String) == "requestPairingConfig" else {
      replyHandler([
        "found": false,
        "message": "不支持的同步请求",
      ])
      return
    }

    if let saved = loadLastPairingPayload() {
      var response = saved
      response["found"] = true
      replyHandler(response)
    } else {
      replyHandler([
        "found": false,
        "message": "请先在 iPhone 端打开开这儿并登录云同步",
      ])
    }
  }
}
