import Foundation
import WatchConnectivity

/// The Apple Watch app's link to the phone (ios/MeshSonarWatch). The phone keeps the radio; the watch asks the phone.
///
/// The watch sends `["op": ..., ...]` with `sendMessage` and gets the answer in the reply:
///   conversations          -> ["rows": [[key, title, kind, unread, pinned, lastTsMs]]]
///   messages {key, limit}  -> ["rows": [[id, sender, text, tsMs, out, state]]]
///   send {key, text}       -> ["ok": Bool, "error": String?]
///   markRead {keys}        -> ["ok": true]
///   status                 -> ["connected", "radio", "driving", "pings", "heard"]
/// Every answer comes from Dart over the same channel Siri and CarPlay use (MessagingChannel, lib/platform/car_messaging.dart).
/// When the chat list changes the phone also pushes the list and the status as the application context, so the watch
/// shows the latest even when it was not asking.
final class WatchBridge: NSObject, WCSessionDelegate {
  static let shared = WatchBridge()

  private let chats = MessagingChannel.shared
  private var observer: NSObjectProtocol?

  func start() {
    guard WCSession.isSupported() else { return }
    WCSession.default.delegate = self
    WCSession.default.activate()
    observer = NotificationCenter.default.addObserver(forName: MessagingChannel.changed, object: nil, queue: .main) { [weak self] _ in
      self?.pushContext()
    }
  }

  // MARK: Push

  private func pushContext() {
    let s = WCSession.default
    guard s.activationState == .activated, s.isPaired, s.isWatchAppInstalled else { return }
    chats.call("conversations", ["limit": 24]) { rows in
      self.chats.call("status") { status in
        var ctx: [String: Any] = ["rows": WatchBridge.plist(rows) ?? [], "at": Date().timeIntervalSince1970]
        if let st = WatchBridge.plist(status) { ctx["status"] = st }
        try? s.updateApplicationContext(ctx)
      }
    }
  }

  // MARK: Requests from the watch

  func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
    let op = message["op"] as? String ?? ""
    switch op {
    case "conversations":
      chats.call("conversations", ["limit": 40]) { r in replyHandler(["rows": WatchBridge.plist(r) ?? []]) }
    case "messages":
      let key = message["key"] as? String ?? ""
      let limit = (message["limit"] as? NSNumber)?.intValue ?? 30
      chats.call("messages", ["key": key, "limit": limit]) { r in replyHandler(["rows": WatchBridge.plist(r) ?? []]) }
    case "send":
      let key = message["key"] as? String ?? ""
      let text = message["text"] as? String ?? ""
      chats.call("send", ["key": key, "text": text], timeout: 15) { r in
        let m = r as? [String: Any]
        var out: [String: Any] = ["ok": m?["ok"] as? Bool ?? false]
        if r == nil { out["error"] = "MeshSonar is not running on the iPhone" } else if let e = m?["error"] as? String { out["error"] = e }
        replyHandler(out)
      }
    case "markRead":
      let keys = message["keys"] as? [String] ?? []
      chats.call("markRead", ["keys": keys]) { _ in replyHandler(["ok": true]) }
    case "status":
      chats.call("status") { r in
        replyHandler((WatchBridge.plist(r) as? [String: Any]) ?? ["connected": false, "driving": false, "pings": 0, "heard": 0, "appOff": true])
      }
    default:
      replyHandler(["ok": false, "error": "unknown request"])
    }
  }

  /// Dart's answer with every null dropped: WatchConnectivity only carries property-list values.
  static func plist(_ any: Any?) -> Any? {
    switch any {
    case let m as [String: Any]:
      var out: [String: Any] = [:]
      for (k, v) in m { if let p = plist(v) { out[k] = p } }
      return out
    case let a as [Any]:
      return a.compactMap { plist($0) }
    case is NSNull, nil:
      return nil
    case let n as NSNumber:
      return n
    case let s as String:
      return s
    case let b as Bool:
      return b
    default:
      return nil
    }
  }

  // MARK: WCSessionDelegate (iPhone side)

  func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
    if activationState == .activated { DispatchQueue.main.async { self.pushContext() } }
  }

  func sessionDidBecomeInactive(_ session: WCSession) {}

  func sessionDidDeactivate(_ session: WCSession) {
    // A new watch was paired: start again with it.
    WCSession.default.activate()
  }

  func sessionWatchStateDidChange(_ session: WCSession) {
    DispatchQueue.main.async { self.pushContext() }
  }
}
