import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var bridge: NativeBridge?

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let registrar = engineBridge.applicationRegistrar
    bridge = NativeBridge(messenger: registrar.messenger(), textures: registrar.textures())
  }
}

/// lib/native.dart와 짝을 이룬다.
final class NativeBridge: NSObject, FlutterStreamHandler {
  private var sink: FlutterEventSink?
  private lazy var wifi = WifiMonitor { [weak self] in self?.sink?($0) }
  private lazy var video = VideoPlayer(textures: textures) { [weak self] in self?.sink?($0) }
  private let textures: FlutterTextureRegistry

  init(messenger: FlutterBinaryMessenger, textures: FlutterTextureRegistry) {
    self.textures = textures
    super.init()
    FlutterMethodChannel(name: "wifi_roaming", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in self?.handle(call, result) }
    FlutterEventChannel(name: "wifi_roaming/events", binaryMessenger: messenger)
      .setStreamHandler(self)
  }

  func onListen(withArguments _: Any?, eventSink: @escaping FlutterEventSink) -> FlutterError? {
    sink = eventSink
    return nil
  }

  func onCancel(withArguments _: Any?) -> FlutterError? {
    sink = nil
    return nil
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "info":
      return result(info())
    case "locationStatus":
      return wifi.locationStatus { result($0) }
    case "requestLocation":
      wifi.requestLocation()
    case "requestNotification":
      UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    case "openSettings":
      UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!)
    case "start":
      wifi.start()
    case "stop":
      wifi.stop()
    case "notify":
      notify(title: args["title"] as? String ?? "", body: args["body"] as? String ?? "")
    case "share":
      share(path: args["path"] as? String ?? "")
    case "videoPlay":
      video.play(
        url: args["url"] as? String ?? "", tcp: args["tcp"] as? Bool ?? true,
        serial: args["serial"] as? Int ?? 0)
      return result(video.textureId)
    case "videoStop":
      video.stop()
    default:
      return result(FlutterMethodNotImplemented)
    }
    result(nil)
  }

  private func info() -> [String: String] {
    // 화면이 꺼지면 iOS가 Wi-Fi 정보를 늦게 갱신할 수 있으므로 앱을 보는 동안은 켜 둔다.
    UIApplication.shared.isIdleTimerDisabled = true
    var system = utsname()
    uname(&system)
    let model = withUnsafeBytes(of: &system.machine) {
      String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
    }
    let files = FileManager.default
    let support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    try? files.createDirectory(at: support, withIntermediateDirectories: true)
    return [
      "model": "Apple \(model)",
      "system": "iOS \(UIDevice.current.systemVersion)",
      "private": support.path,
      "documents": files.urls(for: .documentDirectory, in: .userDomainMask)[0].path,
    ]
  }

  private func notify(title: String, body: String) {
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = body
    content.sound = .default
    // 같은 id를 쓰면 새 알림이 이전 알림을 대신한다.
    UNUserNotificationCenter.current().add(
      UNNotificationRequest(identifier: "disconnect", content: content, trigger: nil))
  }

  private func share(path: String) {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    guard let root = scene?.windows.first(where: \.isKeyWindow)?.rootViewController else { return }
    let sheet = UIActivityViewController(
      activityItems: [URL(fileURLWithPath: path)], applicationActivities: nil)
    root.present(sheet, animated: true)
  }
}
