// Live Activity for a drive (Lock Screen and Dynamic Island), driven from Dart (lib/platform/drive_live_activity.dart).
// Channel `app.meshsonar/live_activity`: start(map), update(map), end(). Everything is best effort: when Live Activities
// are off for the app, the calls do nothing.
import ActivityKit
import Flutter
import Foundation

final class DriveActivityChannel {
  private static var current: Activity<DriveActivityAttributes>?

  static func register(messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(name: "app.meshsonar/live_activity", binaryMessenger: messenger).setMethodCallHandler { call, result in
      switch call.method {
      case "start":
        start(call.arguments as? [String: Any] ?? [:])
        result(nil)
      case "update":
        update(call.arguments as? [String: Any] ?? [:])
        result(nil)
      case "end":
        end()
        result(nil)
      case "enabled":
        result(ActivityAuthorizationInfo().areActivitiesEnabled)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func state(_ m: [String: Any]) -> DriveActivityAttributes.ContentState {
    DriveActivityAttributes.ContentState(
      pings: m["pings"] as? Int ?? 0,
      heard: m["heard"] as? Int ?? 0,
      repeaters: m["repeaters"] as? Int ?? 0,
      distance: m["distance"] as? String ?? "",
      status: m["status"] as? String ?? "",
      lastHeard: m["lastHeard"] as? Bool)
  }

  private static func start(_ m: [String: Any]) {
    guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
    end()
    let ms = m["startedAtMs"] as? Int ?? Int(Date().timeIntervalSince1970 * 1000)
    let attrs = DriveActivityAttributes(startedAt: Date(timeIntervalSince1970: Double(ms) / 1000))
    current = try? Activity.request(attributes: attrs, content: .init(state: state(m), staleDate: nil), pushType: nil)
  }

  private static func update(_ m: [String: Any]) {
    guard let a = current else { return }
    let s = state(m)
    Task { await a.update(.init(state: s, staleDate: Date().addingTimeInterval(15 * 60))) }
  }

  private static func end() {
    // Also any activity left over from a run that was killed mid-drive.
    let all = Activity<DriveActivityAttributes>.activities
    current = nil
    for a in all {
      Task { await a.end(nil, dismissalPolicy: .immediate) }
    }
  }
}
