import Foundation
import WatchConnectivity

/// The Apple Watch app's link to the phone (ios/MeshSonarWatch). The phone keeps the radio; the watch asks the phone.
///
/// The watch sends `["op": ..., ...]` with `sendMessage` and gets the answer in the reply:
///   conversations          -> ["rows": [[key, title, kind, unread, pinned, lastTsMs]]]
///   messages {key, limit}  -> ["rows": [[id, sender, text, tsMs, out, state, label?, why?, canRetry?]]]
///   send {key, text}       -> ["ok": Bool, "error": String?, "message": String?, "id": String?]
///   retry {id}             -> ["ok": Bool, "message": String?]   (Send again on a failed message)
///   quickReplies           -> ["rows": [String]]                 (the phone's quick replies)
///   markRead {keys}        -> ["ok": true]
///   status                 -> ["connected", "radio", "driving", "pings", "heard"]
///   action {name}          -> ["ok": Bool, "message": String]   (drive_start, drive_stop, ping, announce_near, announce_wide, connect)
///   repeaters              -> ["rows": [[key, name, word, status, lastTsMs, role]]] (My repeaters, worst first), ["failed": true]
///   speak {what}           -> ["ok": Bool, "text": String]       (repeaters, conditions: the sentence Siri and CarPlay say)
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
        if let words = m?["message"] as? String { out["message"] = words }   // "Too long ... Say it shorter."
        if let id = m?["id"] as? String { out["id"] = id }
        replyHandler(out)
      }
    case "retry":   // Send again on a failed message, as on the phone's bubble
      let id = message["id"] as? String ?? ""
      chats.call("retry", ["id": id], timeout: 15) { r in
        let m = r as? [String: Any]
        var out: [String: Any] = ["ok": m?["ok"] as? Bool ?? false]
        if r == nil { out["message"] = "MeshSonar is not running on the iPhone" } else if let w = m?["message"] as? String { out["message"] = w }
        replyHandler(out)
      }
    case "quickReplies":   // the person's own quick replies (Settings > Messages on the phone)
      chats.call("quickReplies") { r in replyHandler(["rows": (r as? [String]) ?? []]) }
    case "markRead":
      let keys = message["keys"] as? [String] ?? []
      chats.call("markRead", ["keys": keys]) { _ in replyHandler(["ok": true]) }
    case "status":
      chats.call("status") { r in
        replyHandler((WatchBridge.plist(r) as? [String: Any]) ?? ["connected": false, "driving": false, "pings": 0, "heard": 0, "appOff": true])
      }
    case "action":   // 1.0.12: the watch drives too (the car's Radio buttons, lib/ui/shell/home_shell.dart _carAction)
      let name = message["name"] as? String ?? ""
      chats.call("action", ["name": name], timeout: 20) { r in
        let m = r as? [String: Any]
        replyHandler(["ok": m?["ok"] as? Bool ?? false, "message": m?["message"] as? String ?? "MeshSonar is not running on the iPhone"])
      }
    case "repeaters":
      chats.call("repeaters", [:], timeout: 25) { r in
        if let rows = WatchBridge.plist(r) as? [Any] { replyHandler(["rows": rows]) } else { replyHandler(["failed": true]) }
      }
    case "speak":
      let what = message["what"] as? String ?? ""
      chats.call("speak", ["what": what], timeout: 25) { r in
        let m = r as? [String: Any]
        replyHandler(["ok": m?["ok"] as? Bool ?? false, "text": m?["text"] as? String ?? ""])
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
