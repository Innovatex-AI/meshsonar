import Foundation
import WatchConnectivity

/// One chat in the list, as the phone sends it (ios/Runner/WatchBridge.swift).
struct WatchChat: Identifiable, Hashable {
  let key: String
  let title: String
  let kind: String
  let unread: Int
  let pinned: Bool
  let lastTsMs: Int64?
  var id: String { key }

  init?(_ any: Any) {
    guard let m = any as? [String: Any], let key = m["key"] as? String, let title = m["title"] as? String else { return nil }
    self.key = key
    self.title = title
    kind = m["kind"] as? String ?? "dm"
    unread = (m["unread"] as? NSNumber)?.intValue ?? 0
    pinned = m["pinned"] as? Bool ?? false
    lastTsMs = (m["lastTsMs"] as? NSNumber)?.int64Value
  }

  /// Person, channel or room, in words and as an SF Symbol.
  var kindSymbol: String {
    switch kind {
    case "channel": return "number"
    case "room": return "person.3"
    default: return "person"
    }
  }
}

/// One message in a thread.
struct WatchMessage: Identifiable, Hashable {
  let id: String
  let sender: String
  let text: String
  let tsMs: Int64
  let out: Bool
  let state: String

  init?(_ any: Any) {
    guard let m = any as? [String: Any], let id = m["id"] as? String, let text = m["text"] as? String else { return nil }
    self.id = id
    self.text = text
    sender = m["sender"] as? String ?? ""
    tsMs = (m["tsMs"] as? NSNumber)?.int64Value ?? 0
    out = m["out"] as? Bool ?? false
    state = m["state"] as? String ?? ""
  }

  var date: Date { Date(timeIntervalSince1970: TimeInterval(tsMs) / 1000) }

  /// What an outgoing message's state means, in the app's words.
  var stateLabel: String? {
    guard out else { return nil }
    switch state {
    case "queued", "sending", "sent", "retrying": return "Sending"
    case "acked": return "Delivered"
    case "heard": return "Heard by a repeater"
    case "failed": return "Not delivered"
    default: return nil
    }
  }
}

/// The radio and drive line at the top of the chat list.
struct WatchStatus: Equatable {
  var connected = false
  var radio: String?
  var driving = false
  var pings = 0
  var heard = 0
  /// The phone answered but MeshSonar's engine was not running there.
  var appOff = false

  init() {}

  init(_ any: Any?) {
    guard let m = any as? [String: Any] else { return }
    connected = m["connected"] as? Bool ?? false
    radio = m["radio"] as? String
    driving = m["driving"] as? Bool ?? false
    pings = (m["pings"] as? NSNumber)?.intValue ?? 0
    heard = (m["heard"] as? NSNumber)?.intValue ?? 0
    appOff = m["appOff"] as? Bool ?? false
  }
}

/// Talks to MeshSonar on the iPhone, which keeps the radio. Requests go with `sendMessage` (the phone is woken for them);
/// the phone also pushes the chat list and status whenever they change (application context).
@MainActor
final class PhoneLink: NSObject, ObservableObject, WCSessionDelegate {
  @Published var chats: [WatchChat] = []
  @Published var status = WatchStatus()
  @Published var reachable = false
  @Published var loaded = false
  @Published var lastError: String?

  override init() {
    super.init()
    if WCSession.isSupported() {
      WCSession.default.delegate = self
      WCSession.default.activate()
    }
  }

  // MARK: Requests

  private func request(_ message: [String: Any]) async throws -> [String: Any] {
    let s = WCSession.default
    guard s.activationState == .activated else { throw LinkError.notReady }
    guard s.isReachable else { throw LinkError.phoneAway }
    return try await withCheckedThrowingContinuation { cont in
      s.sendMessage(message, replyHandler: { cont.resume(returning: $0) }, errorHandler: { cont.resume(throwing: $0) })
    }
  }

  func refresh() async {
    do {
      let r = try await request(["op": "conversations"])
      chats = (r["rows"] as? [Any])?.compactMap(WatchChat.init) ?? []
      let st = try await request(["op": "status"])
      status = WatchStatus(st)
      lastError = nil
    } catch {
      lastError = LinkError.describe(error)
    }
    loaded = true
  }

  func messages(_ key: String) async -> [WatchMessage]? {
    do {
      let r = try await request(["op": "messages", "key": key, "limit": 30])
      lastError = nil
      return (r["rows"] as? [Any])?.compactMap(WatchMessage.init) ?? []
    } catch {
      lastError = LinkError.describe(error)
      return nil
    }
  }

  /// Sends over the radio through the phone. Returns nil when it went, or the reason it did not.
  func send(_ text: String, to key: String) async -> String? {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty else { return "Nothing to send" }
    do {
      let r = try await request(["op": "send", "key": key, "text": t])
      if r["ok"] as? Bool == true { return nil }
      switch r["error"] as? String {
      case "no radio": return "No radio connected on the iPhone"
      case let e?: return e
      default: return "Not sent"
      }
    } catch {
      return LinkError.describe(error)
    }
  }

  func markRead(_ key: String) {
    Task { _ = try? await request(["op": "markRead", "keys": [key]]) }
  }

  // MARK: WCSessionDelegate

  nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
    let ctx = session.receivedApplicationContext
    let reach = session.isReachable
    Task { @MainActor in
      self.reachable = reach
      self.apply(ctx)
      await self.refresh()
    }
  }

  nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
    let reach = session.isReachable
    Task { @MainActor in
      self.reachable = reach
      if reach { await self.refresh() }
    }
  }

  nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
    Task { @MainActor in self.apply(applicationContext) }
  }

  private func apply(_ ctx: [String: Any]) {
    if let rows = ctx["rows"] as? [Any] {
      chats = rows.compactMap(WatchChat.init)
      loaded = true
    }
    if let st = ctx["status"] { status = WatchStatus(st) }
  }
}

enum LinkError: Error {
  case notReady, phoneAway

  static func describe(_ error: Error) -> String {
    switch error {
    case LinkError.notReady: return "Connecting to your iPhone…"
    case LinkError.phoneAway: return "iPhone not in reach. Keep it nearby with MeshSonar on it."
    default: return "Could not reach MeshSonar on your iPhone."
    }
  }
}
