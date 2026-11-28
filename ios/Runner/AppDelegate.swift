import Darwin
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let watchSyncBridge = WatchSyncBridge()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let watchRegistrar = engineBridge.pluginRegistry.registrar(forPlugin: "WatchSync") {
      watchSyncBridge.register(with: watchRegistrar)
    }
    watchSyncBridge.activate()
    if let deviceRegistrar = engineBridge.pluginRegistry.registrar(forPlugin: "DeviceInfo") {
      let deviceChannel = FlutterMethodChannel(
        name: "github.realtvop.openzher/device_info",
        binaryMessenger: deviceRegistrar.messenger()
      )
      deviceChannel.setMethodCallHandler { call, result in
        guard call.method == "getDeviceInfo" else {
          result(FlutterMethodNotImplemented)
          return
        }
        var systemInfo = utsname()
        uname(&systemInfo)
        let machine = withUnsafeBytes(of: &systemInfo.machine) { bytes in
          String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? machine
        result(["model": model, "osVersion": UIDevice.current.systemVersion])
      }
    }

    if let appInfoRegistrar = engineBridge.pluginRegistry.registrar(forPlugin: "AppInfo") {
      let appInfoChannel = FlutterMethodChannel(
        name: "github.realtvop.openzher/app_info",
        binaryMessenger: appInfoRegistrar.messenger()
      )
      appInfoChannel.setMethodCallHandler { call, result in
        guard call.method == "getAppVersion" else {
          result(FlutterMethodNotImplemented)
          return
        }
        let info = Bundle.main.infoDictionary
        let versionName = info?["CFBundleShortVersionString"] as? String ?? ""
        let buildNumber = info?["CFBundleVersion"] as? String ?? ""
        result(["versionName": versionName, "buildNumber": buildNumber])
      }
    }
  }
}
