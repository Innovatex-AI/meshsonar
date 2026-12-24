// Live Activity for a drive (Lock Screen and Dynamic Island), driven from Dart (lib/platform/drive_live_activity.dart).
// Channel `app.meshsonar/live_activity`: start(map), update(map), end(). Everything is best effort: when Live Activities
// are off for the app, the calls do nothing.
import ActivityKit
import Flutter
import Foundation
import UIKit

final class DriveActivityChannel {
  private static var current: Activity<DriveActivityAttributes>?

  /// An update older than this is shown as "No recent update" (the app was closed or stopped by iOS). Dart sends one at
  /// least every 5 minutes while a drive runs.
  private static let staleAfter: TimeInterval = 15 * 60

  static func register(messenger: FlutterBinaryMessenger) {
    end()  // a drive the app was closed in the middle of: its activity would count on for hours
    // Runs in place (queue nil): the app is gone when this notification has been handled.
    NotificationCenter.default.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: nil) { _ in
      endBeforeExit()
    }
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
    current = try? Activity.request(attributes: attrs, content: .init(state: state(m), staleDate: Date().addingTimeInterval(staleAfter)), pushType: nil)
  }

  private static func update(_ m: [String: Any]) {
    guard let a = current else { return }
    let s = state(m)
    Task { await a.update(.init(state: s, staleDate: Date().addingTimeInterval(staleAfter))) }
  }

  private static func end() {
    // Also any activity left over from a run that was killed mid-drive.
    let all = Activity<DriveActivityAttributes>.activities
    current = nil
    for a in all {
      Task { await a.end(nil, dismissalPolicy: .immediate) }
    }
  }

  /// The app is being closed (swiped away) during a drive: takes the activity down before the app is gone. Waits at most
  /// two seconds, inside the time iOS gives.
  private static func endBeforeExit() {
    let all = Activity<DriveActivityAttributes>.activities
    guard !all.isEmpty else { return }
    let done = DispatchSemaphore(value: 0)
    Task.detached {
      for a in all { await a.end(nil, dismissalPolicy: .immediate) }
      done.signal()
    }
    _ = done.wait(timeout: .now() + 2)
  }
}
