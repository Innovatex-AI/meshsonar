import CoreLocation
import Flutter
import Intents
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // S1 experiment: only does anything when the person armed it (see BleWakeKeeper.swift).
    BleWakeKeeper.shared.startIfArmed()
    // flutter_local_notifications: taps and foreground presentation are delivered through the plugin.
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // APNs (My repeaters alerts): the device token goes to PushChannel; a failure answers its waiting call with nil.
  override func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    PushChannel.shared.gotToken(deviceToken)
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
  }

  override func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
    PushChannel.shared.gotToken(nil)
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
  }

  // A repeater alert (payload key "ms") is ours; every other notification goes on to flutter_local_notifications.
  override func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    if PushChannel.shared.handleTap(response.notification.request.content.userInfo) {
      completionHandler()
      return
    }
    super.userNotificationCenter(center, didReceive: response, withCompletionHandler: completionHandler)
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if PushChannel.isRepeaterAlert(notification.request.content.userInfo) {
      completionHandler([.banner, .list, .sound])
      return
    }
    super.userNotificationCenter(center, willPresent: notification, withCompletionHandler: completionHandler)
  }

  /// Siri messaging (send, read, mark read), handled in the app: MessageIntents.swift. Also what CarPlay uses.
  override func application(_ application: UIApplication, handlerFor intent: INIntent) -> Any? {
    switch intent {
    case is INSendMessageIntent, is INSearchForMessagesIntent, is INSetMessageAttributeIntent:
      return MessageIntentHandler()
    default:
      return super.application(application, handlerFor: intent)
    }
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let messenger = engineBridge.pluginRegistry.registrar(forPlugin: "MeshSonarAlerts")?.messenger() else { return }

    HapticsChannel.register(messenger: messenger)
    GeocoderChannel.register(messenger: messenger)
    LowPowerModeChannel.register(messenger: messenger)
    DriveLocationHold.shared.register(messenger: messenger)
    DriveActivityChannel.register(messenger: messenger)
    MessagingChannel.shared.register(messenger: messenger)
    // My repeaters alerts (app 1.0): APNs token and alert taps (lib/platform/push_channel.dart).
    PushChannel.shared.register(messenger: messenger)

    // Badge count on the app icon (lib/platform/local_notifications_plugin.dart).
    FlutterMethodChannel(name: "app.meshsonar/alerts", binaryMessenger: messenger).setMethodCallHandler { call, result in
      if call.method == "setBadge", let n = call.arguments as? Int {
        if #available(iOS 16.0, *) {
          UNUserNotificationCenter.current().setBadgeCount(n) { _ in }
        } else {
          DispatchQueue.main.async { UIApplication.shared.applicationIconBadgeNumber = n }
        }
        result(nil)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    // The wake keeper experiment (lib/platform/ios_wake_keeper.dart).
    FlutterMethodChannel(name: "app.meshsonar/ble_wake", binaryMessenger: messenger).setMethodCallHandler { call, result in
      switch call.method {
      case "arm":
        if let id = call.arguments as? String { BleWakeKeeper.shared.arm(id) }
        result(nil)
      case "disarm":
        BleWakeKeeper.shared.disarm()
        result(nil)
      case "report":
        result(BleWakeKeeper.shared.report())
      case "clearReport":
        BleWakeKeeper.shared.clearReport()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

/// Keeps the app's location use alive for a whole drive (lib/platform/drive_location_hold.dart says why). It reads no position: the
/// coarsest accuracy, so it adds no GPS work of its own; the drive's own stream decides how precise the GPS runs.
final class DriveLocationHold: NSObject, CLLocationManagerDelegate {
  static let shared = DriveLocationHold()
  private var manager: CLLocationManager?

  func register(messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(name: "app.meshsonar/drive_location", binaryMessenger: messenger).setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "hold":
        self?.hold()
        result(nil)
      case "release":
        self?.release()
        result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  private func hold() {
    guard manager == nil else { return }
    let m = CLLocationManager()
    m.delegate = self
    m.desiredAccuracy = kCLLocationAccuracyThreeKilometers
    m.distanceFilter = 1000
    m.activityType = .automotiveNavigation
    m.pausesLocationUpdatesAutomatically = false
    m.allowsBackgroundLocationUpdates = true
    m.showsBackgroundLocationIndicator = true
    m.startUpdatingLocation()
    manager = m
  }

  private func release() {
    manager?.stopUpdatingLocation()
    manager = nil
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {}
  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}

/// iPhone Low Power Mode for the battery profile (lib/platform/low_power_mode.dart): `isOn` answers the current state, the event
/// channel sends it once on listen and again on every NSProcessInfoPowerStateDidChange.
final class LowPowerModeChannel: NSObject, FlutterStreamHandler {
  private static var shared: LowPowerModeChannel?
  private var sink: FlutterEventSink?
  private var observer: NSObjectProtocol?

  static func register(messenger: FlutterBinaryMessenger) {
    let handler = LowPowerModeChannel()
    shared = handler
    FlutterMethodChannel(name: "meshsonar/power", binaryMessenger: messenger).setMethodCallHandler { call, result in
      if call.method == "isOn" {
        result(ProcessInfo.processInfo.isLowPowerModeEnabled)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    FlutterEventChannel(name: "meshsonar/power/events", binaryMessenger: messenger).setStreamHandler(handler)
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    events(ProcessInfo.processInfo.isLowPowerModeEnabled)
    observer = NotificationCenter.default.addObserver(
      forName: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil, queue: .main
    ) { [weak self] _ in
      self?.sink?(ProcessInfo.processInfo.isLowPowerModeEnabled)
    }
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    if let o = observer { NotificationCenter.default.removeObserver(o) }
    observer = nil
    sink = nil
    return nil
  }
}

/// My repeaters alerts (app 1.0, lib/platform/push_channel.dart): asks for notification permission and an APNs token, and hands
/// alert taps to Flutter ("tap" while running; takeLaunchTap for the tap that opened the app). Payload: {"ms": {"kind": "repeater",
/// "event": "quiet" | "back" | "test", "key": "<64 hex>"}} (server: meshcore-insights src/lib/platform/repeater-watch.ts).
final class PushChannel {
  static let shared = PushChannel()
  private var channel: FlutterMethodChannel?
  private var waiting: [FlutterResult] = []
  private var launchTap: [String: String]?

  static func isRepeaterAlert(_ info: [AnyHashable: Any]) -> Bool {
    (info["ms"] as? [String: Any])?["kind"] as? String == "repeater"
  }

  func register(messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "app.meshsonar/push", binaryMessenger: messenger)
    channel = ch
    ch.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(nil) }
      switch call.method {
      case "register": self.requestToken(result)
      case "status":
        UNUserNotificationCenter.current().getNotificationSettings { s in
          let word: String
          switch s.authorizationStatus {
          case .authorized: word = "authorized"
          case .denied: word = "denied"
          case .provisional, .ephemeral: word = "provisional"
          default: word = "notDetermined"
          }
          DispatchQueue.main.async { result(word) }
        }
      case "takeLaunchTap":
        result(self.launchTap)
        self.launchTap = nil
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  private func requestToken(_ result: @escaping FlutterResult) {
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
      DispatchQueue.main.async {
        guard granted else { return result(nil) }
        self.waiting.append(result)
        UIApplication.shared.registerForRemoteNotifications()
      }
    }
  }

  func gotToken(_ token: Data?) {
    #if DEBUG
    let env = "sandbox"
    #else
    let env = "production"
    #endif
    let answer: Any? = token.map { ["token": $0.map { String(format: "%02x", $0) }.joined(), "env": env] }
    let w = waiting
    waiting.removeAll()
    for r in w { r(answer) }
  }

  func handleTap(_ info: [AnyHashable: Any]) -> Bool {
    guard PushChannel.isRepeaterAlert(info), let ms = info["ms"] as? [String: Any], let key = ms["key"] as? String else { return false }
    let tap = ["key": key, "event": (ms["event"] as? String) ?? "quiet"]
    // Kept for a cold start, when Flutter is not listening yet and takes it once (takeLaunchTap); dropped when "tap" got there.
    launchTap = tap
    channel?.invokeMethod("tap", arguments: tap) { [weak self] r in
      if r == nil { self?.launchTap = nil }
    }
    return true
  }
}
