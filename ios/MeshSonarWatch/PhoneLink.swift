import Foundation
import SwiftUI
import WatchConnectivity

/// One chat in the list, as the phone sends it (ios/Runner/WatchBridge.swift).
struct WatchChat: Identifiable, Hashable {
  let key: String
  let title: String
  let kind: String
  private(set) var unread: Int
  let pinned: Bool
  let lastTsMs: Int64?
  var id: String { key }

  /// The same chat with its unread count changed (marked read on the watch before the phone's next push).
  func with(unread: Int) -> WatchChat {
    var copy = self
    copy.unread = unread
    return copy
  }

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
  /// The phone's own status word (Sending, Sent, Heard 2 times, Delivered, Not delivered); nil from an older phone build.
  let label: String?
  /// Why it was not delivered, in the phone's words.
  let why: String?
  let canRetry: Bool

  init?(_ any: Any) {
    guard let m = any as? [String: Any], let id = m["id"] as? String, let text = m["text"] as? String else { return nil }
    self.id = id
    self.text = text
    sender = m["sender"] as? String ?? ""
    tsMs = (m["tsMs"] as? NSNumber)?.int64Value ?? 0
    out = m["out"] as? Bool ?? false
    state = m["state"] as? String ?? ""
    label = m["label"] as? String
    why = m["why"] as? String
    canRetry = m["canRetry"] as? Bool ?? false
  }

  var date: Date { Date(timeIntervalSince1970: TimeInterval(tsMs) / 1000) }

  /// What an outgoing message's state means, in the app's words.
  var stateLabel: String? {
    guard out else { return nil }
    if let label, !label.isEmpty { return label }
    switch state {
    case "queued", "sending", "sent", "retrying": return "Sending"
    case "acked": return "Delivered"
    case "heard": return "Heard by a repeater"
    case "failed": return "Not delivered"
    default: return nil
    }
  }
}

/// One of my repeaters (claimed or added in MeshSonar), worst first, as the car's Repeaters tab shows them.
struct WatchRepeater: Identifiable, Hashable {
  let key: String
  let name: String
  let word: String
  let status: String
  let lastTsMs: Int64?
  var id: String { key }

  init?(_ any: Any) {
    guard let m = any as? [String: Any], let key = m["key"] as? String else { return nil }
    self.key = key
    name = m["name"] as? String ?? String(key.prefix(8))
    word = m["word"] as? String ?? ""
    status = m["status"] as? String ?? ""
    lastTsMs = (m["lastTsMs"] as? NSNumber)?.int64Value
  }

  var lastHeard: Date? { lastTsMs.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000) } }

  /// The app's owner-status words (OK, Weak, Quiet, No data) as symbols: ok = heard in 24 h, weak = 3 days, quiet = longer.
  var symbol: String {
    switch status {
    case "ok": return "checkmark.circle.fill"
    case "weak": return "exclamationmark.circle.fill"
    case "quiet": return "xmark.circle.fill"
    default: return "questionmark.circle"
    }
  }

  /// Good green, warning amber, bad red, as in the app's status pills.
  var tone: Color {
    switch status {
    case "ok": return Color(red: 0.20, green: 0.78, blue: 0.35)
    case "weak": return Color(red: 0.96, green: 0.70, blue: 0.13)
    case "quiet": return Color(red: 0.94, green: 0.33, blue: 0.31)
    default: return .secondary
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
  /// When the phone last pushed a change (a new message, a delivery state): an open thread reloads on it.
  @Published var changedAt: Double = 0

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
      if let words = r["message"] as? String, !words.isEmpty { return words }   // the phone's own words (too long, no radio)
      switch r["error"] as? String {
      case "no radio": return "No radio connected on the iPhone"
      case let e?: return e
      default: return "Not sent"
      }
    } catch {
      return LinkError.describe(error)
    }
  }

  /// A Radio button, as on CarPlay: drive_start, drive_stop, ping, announce_near, announce_wide, connect. The answer is a few
  /// words to show.
  func action(_ name: String) async -> (ok: Bool, message: String) {
    do {
      let r = try await request(["op": "action", "name": name])
      let ok = r["ok"] as? Bool ?? false
      Task { await self.refresh() }
      return (ok, r["message"] as? String ?? (ok ? "Done" : "Not done"))
    } catch {
      return (false, LinkError.describe(error))
    }
  }

  /// My repeaters, worst first; nil when they could not load.
  func repeaters() async -> [WatchRepeater]? {
    do {
      let r = try await request(["op": "repeaters"])
      if r["failed"] as? Bool == true { return nil }
      return (r["rows"] as? [Any])?.compactMap(WatchRepeater.init) ?? []
    } catch {
      lastError = LinkError.describe(error)
      return nil
    }
  }

  /// The sentence Siri says about "repeaters" or "conditions" (the Propagation Lab outlook where the iPhone is).
  func speak(_ what: String) async -> (ok: Bool, text: String) {
    do {
      let r = try await request(["op": "speak", "what": what])
      return (r["ok"] as? Bool ?? false, r["text"] as? String ?? "")
    } catch {
      return (false, LinkError.describe(error))
    }
  }

  func markRead(_ key: String) {
    // The badge goes at once; the phone's next push confirms it.
    chats = chats.map { $0.key == key ? $0.with(unread: 0) : $0 }
    Task { _ = try? await request(["op": "markRead", "keys": [key]]) }
  }

  /// Try again on a failed message. Returns nil when it is on its way again, or the reason it is not.
  func retry(_ id: String) async -> String? {
    do {
      let r = try await request(["op": "retry", "id": id])
      return r["ok"] as? Bool == true ? nil : (r["message"] as? String ?? "Not sent")
    } catch {
      return LinkError.describe(error)
    }
  }

  /// The quick replies set on the phone (Settings > Messages); nil when the phone could not answer.
  func quickReplies() async -> [String]? {
    guard let r = try? await request(["op": "quickReplies"]), let rows = r["rows"] as? [String], !rows.isEmpty else { return nil }
    return rows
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
    if let at = ctx["at"] as? Double { changedAt = at }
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
