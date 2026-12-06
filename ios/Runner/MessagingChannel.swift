import Flutter
import Foundation
import Intents

/// The app's chats for Siri and CarPlay, answered by Dart (lib/platform/car_messaging.dart) over
/// `app.meshsonar/messaging`. Registered when the app's Flutter engine starts; until then every call answers nil, which
/// Siri reports as a failure and the car list shows as "No radio connected".
final class MessagingChannel {
  static let shared = MessagingChannel()
  /// Posted when Dart says the chat list changed (at most every 2 s) and when the channel first comes up.
  static let changed = Notification.Name("MeshSonarConversationsChanged")

  private var channel: FlutterMethodChannel?
  var isReady: Bool { channel != nil }

  func register(messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "app.meshsonar/messaging", binaryMessenger: messenger)
    ch.setMethodCallHandler { call, result in
      switch call.method {
      case "changed":
        NotificationCenter.default.post(name: MessagingChannel.changed, object: nil)
        result(nil)
      case "requestSiri":
        // Asks only if the person was never asked; Dart calls this once notifications are allowed.
        if INPreferences.siriAuthorizationStatus() == .notDetermined {
          INPreferences.requestSiriAuthorization { _ in }
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    channel = ch
    NotificationCenter.default.post(name: MessagingChannel.changed, object: nil)
  }

  /// Calls Dart on the main thread. The completion runs once, on the main thread: Dart's answer, or nil when the engine is
  /// not running, Dart failed, or nothing came back within [timeout] seconds.
  func call(_ method: String, _ args: [String: Any] = [:], timeout: TimeInterval = 8, completion: @escaping (Any?) -> Void) {
    DispatchQueue.main.async {
      guard let ch = self.channel else {
        completion(nil)
        return
      }
      var done = false
      let finish: (Any?) -> Void = { value in
        if done { return }
        done = true
        completion(value)
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { finish(nil) }
      ch.invokeMethod(method, arguments: args) { r in
        if r is FlutterError { finish(nil); return }
        if let o = r as? NSObject, o === FlutterMethodNotImplemented { finish(nil); return }
        finish(r)
      }
    }
  }
}

/// One row of the chat list as Dart sends it. Names, counts and times only: the car screen never shows message text.
struct CarConversation {
  let key: String
  let title: String
  let kind: String
  let unread: Int
  let pinned: Bool
  let lastTsMs: Int64?

  init?(_ any: Any) {
    guard let m = any as? [String: Any], let key = m["key"] as? String, let title = m["title"] as? String else { return nil }
    self.key = key
    self.title = title
    kind = m["kind"] as? String ?? "dm"
    unread = (m["unread"] as? NSNumber)?.intValue ?? 0
    pinned = m["pinned"] as? Bool ?? false
    lastTsMs = (m["lastTsMs"] as? NSNumber)?.int64Value
  }

  static func list(_ any: Any?) -> [CarConversation] {
    (any as? [Any])?.compactMap(CarConversation.init) ?? []
  }

  var isGroup: Bool { kind != "dm" }

  /// The person (or channel/room) Siri resolves to. The handle is the conversation key, which `send` takes back.
  var person: INPerson {
    INPerson(
      personHandle: INPersonHandle(value: key, type: .unknown),
      nameComponents: nil,
      displayName: title,
      image: nil,
      contactIdentifier: nil,
      customIdentifier: key
    )
  }

  var lastDate: Date? { lastTsMs.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000) } }
}

/// One unread message for Siri to read aloud.
struct CarMessage {
  let id: String
  let key: String
  let conversation: String
  let kind: String
  let sender: String
  let text: String
  let tsMs: Int64

  init?(_ any: Any) {
    guard let m = any as? [String: Any], let id = m["id"] as? String, let key = m["key"] as? String,
      let text = m["text"] as? String
    else { return nil }
    self.id = id
    self.key = key
    self.text = text
    conversation = m["conversation"] as? String ?? ""
    kind = m["kind"] as? String ?? "dm"
    sender = m["sender"] as? String ?? conversation
    tsMs = (m["tsMs"] as? NSNumber)?.int64Value ?? 0
  }

  static func list(_ any: Any?) -> [CarMessage] {
    (any as? [Any])?.compactMap(CarMessage.init) ?? []
  }

  /// Siri hands this back to mark the message read; the conversation key comes first.
  var identifier: String { "\(key)|\(id)" }

  static func conversationKey(ofIdentifier identifier: String) -> String? {
    guard let bar = identifier.firstIndex(of: "|") else { return nil }
    let key = String(identifier[..<bar])
    return key.isEmpty ? nil : key
  }

  var intentMessage: INMessage {
    INMessage(
      identifier: identifier,
      conversationIdentifier: key,
      content: text,
      dateSent: Date(timeIntervalSince1970: TimeInterval(tsMs) / 1000),
      sender: INPerson(
        personHandle: INPersonHandle(value: kind == "dm" ? key : nil, type: .unknown),
        nameComponents: nil,
        displayName: sender,
        image: nil,
        contactIdentifier: nil,
        customIdentifier: nil
      ),
      recipients: nil,
      groupName: kind == "dm" ? nil : INSpeakableString(spokenPhrase: conversation),
      messageType: .text
    )
  }
}
