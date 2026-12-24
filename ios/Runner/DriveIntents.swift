// Siri, Shortcuts and Spotlight: MeshSonar by voice (Dec 7 2026, "basically do everything in Siri").
//
//  * Drive: start, stop, send a ping, "How's my drive?"
//  * Radio: announce me (nearby or through repeaters), open the radio page
//  * Chats: check messages (reads the unread ones), send a message to a person, room or channel
//  * Screens: open any of them by name (MeshSonarScreen; lib/ui/shell/siri_screens.dart keeps the same names)
//  * Map: zoom in and out
//
// Actions that change the app open it with a meshsonar:// link that Dart handles like any other incoming link
// (lib/app/app_state.dart _actionLink), so a phrase, the home-screen widget and a link all take the same path. Chats and
// the drive status ask Dart over the messaging channel (MessagingChannel, lib/platform/car_messaging.dart) and answer in
// Siri's own voice. The built-in "Send a message to Bob with MeshSonar" (MessageIntents.swift) keeps working beside them.
import AppIntents
import CoreLocation
import UIKit

private func openLink(_ s: String) async {
  guard let url = URL(string: s) else { return }
  await MainActor.run { UIApplication.shared.open(url) }
}

/// Calls Dart, first waiting up to [wait] seconds for the Flutter engine (it starts with the app the intent opened).
/// Asks again, within [wait], while there is no answer or Dart says the app is still starting. [timeout] is for one answer: a ping listens for repeaters
/// for up to 15 seconds.
private func ask(_ method: String, _ args: [String: Any] = [:], wait: TimeInterval = 8, timeout: TimeInterval = 8) async -> Any? {
  let deadline = Date().addingTimeInterval(wait)
  while !(await MainActor.run { MessagingChannel.shared.isReady }) && Date() < deadline {
    try? await Task.sleep(nanoseconds: 250_000_000)
  }
  while true {
    let r = await withCheckedContinuation { (c: CheckedContinuation<Any?, Never>) in
      MessagingChannel.shared.call(method, args, timeout: timeout) { c.resume(returning: $0) }
    }
    let starting = r == nil || (r as? [String: Any])?["starting"] as? Bool == true
    guard starting, Date() < deadline else { return r }
    try? await Task.sleep(nanoseconds: 500_000_000)
  }
}

private let notAnswering = "MeshSonar isn't answering yet. Try again in a moment."

/// Presses one of the app's buttons (the same ones as on the car screen) and returns its answer in words.
private func act(_ name: String) async -> String {
  let r = await ask("action", ["name": name], timeout: 18) as? [String: Any]
  return r?["message"] as? String ?? notAnswering
}

// MARK: Drive

struct StartDriveIntent: AppIntent {
  static var title: LocalizedStringResource = "Start drive"
  static var description = IntentDescription("Starts a coverage drive with your connected radio.")
  static var openAppWhenRun = true
  func perform() async throws -> some IntentResult & ProvidesDialog {
    await openLink("meshsonar://drive")
    let said = await act("drive_start")
    return .result(dialog: IntentDialog(stringLiteral: said))
  }
}

/// What Siri says back, computed in Dart (lib/platform/car_speech.dart) so the words are tested.
private func speak(_ what: String, near: Bool = false) async -> [String: Any] {
  var args: [String: Any] = ["what": what]
  if near, let c = CLLocationManager().location?.coordinate {
    args["lat"] = c.latitude
    args["lon"] = c.longitude
  }
  return await ask("speak", args, timeout: 18) as? [String: Any] ?? ["ok": false, "text": notAnswering]
}

/// Stops the drive and says what it did: "Drive saved. 42 minutes, 118 pings, 61 percent heard by a repeater."
struct StopDriveIntent: AppIntent {
  static var title: LocalizedStringResource = "Stop drive"
  static var description = IntentDescription("Stops and saves the drive in progress, and tells you how it went.")
  static var openAppWhenRun = true
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let r = await speak("stop")
    return .result(dialog: IntentDialog(stringLiteral: r["text"] as? String ?? "Drive stopped."))
  }
}

/// Sends a ping, waits for the repeaters' answers and says who heard it: "Heard by 3 repeaters, best Ridge Top."
struct SendPingIntent: AppIntent {
  static var title: LocalizedStringResource = "Send a ping"
  static var description = IntentDescription("Sends a coverage ping now, during a drive, and tells you which repeaters heard it.")
  static var openAppWhenRun = true
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let r = await speak("ping")
    return .result(dialog: IntentDialog(stringLiteral: r["text"] as? String ?? "Ping sent."))
  }
}

/// "How are my repeaters": "All 4 of your repeaters are OK" or which one is quiet and since when.
struct RepeatersStatusIntent: AppIntent {
  static var title: LocalizedStringResource = "How are my repeaters"
  static var description = IntentDescription("Tells you whether your repeaters are on air, and which one is quiet or weak.")
  static var openAppWhenRun = true
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let r = await speak("repeaters")
    return .result(dialog: IntentDialog(stringLiteral: r["text"] as? String ?? "I couldn't check your repeaters."))
  }
}

/// "What's the range tonight": the radio outlook where you are, in meshsonar.com/propagation' words.
struct ConditionsIntent: AppIntent {
  static var title: LocalizedStringResource = "Radio range tonight"
  static var description = IntentDescription("Tells you the radio outlook where you are: normal, some extra range, good extra range or ducting.")
  static var openAppWhenRun = true
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let r = await speak("conditions", near: true)
    return .result(dialog: IntentDialog(stringLiteral: r["text"] as? String ?? "I couldn't load the radio conditions."))
  }
}

/// "Take me to a spot that needs coverage": the nearest silent or unmapped place, then Apple Maps directions.
struct DriveToGapIntent: AppIntent {
  static var title: LocalizedStringResource = "Drive to a coverage gap"
  static var description = IntentDescription("Finds the nearest place that needs coverage and opens directions in Maps.")
  static var openAppWhenRun = true
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let r = await speak("gap", near: true)
    if r["ok"] as? Bool == true, let lat = (r["lat"] as? NSNumber)?.doubleValue, let lon = (r["lon"] as? NSNumber)?.doubleValue {
      var c = URLComponents(string: "maps://")!
      c.queryItems = [URLQueryItem(name: "daddr", value: String(format: "%.6f,%.6f", lat, lon)), URLQueryItem(name: "dirflg", value: "d")]
      if let label = r["label"] as? String { c.queryItems?.append(URLQueryItem(name: "q", value: label)) }
      if let url = c.url { await MainActor.run { UIApplication.shared.open(url) } }
    }
    return .result(dialog: IntentDialog(stringLiteral: r["text"] as? String ?? "I couldn't find a spot to drive."))
  }
}

struct DriveStatusIntent: AppIntent {
  static var title: LocalizedStringResource = "Drive status"
  static var description = IntentDescription("Says whether a drive is running, how many pings went out and how many repeaters heard them.")
  static var openAppWhenRun = true
  func perform() async throws -> some IntentResult & ProvidesDialog {
    guard let s = await ask("status") as? [String: Any] else {
      return .result(dialog: IntentDialog(stringLiteral: notAnswering))
    }
    let connected = s["connected"] as? Bool ?? false
    let driving = s["driving"] as? Bool ?? false
    let pings = (s["pings"] as? NSNumber)?.intValue ?? 0
    let heard = (s["heard"] as? NSNumber)?.intValue ?? 0
    let radio = (s["radio"] as? String).map { " to \($0)" } ?? ""
    if !connected { return .result(dialog: "No radio is connected.") }
    if !driving { return .result(dialog: "Connected\(radio). No drive is running.") }
    let p = pings == 1 ? "1 ping" : "\(pings) pings"
    let h = heard == 1 ? "1 was heard" : "\(heard) were heard"
    return .result(dialog: "Driving. \(p) so far, and \(h) by a repeater.")
  }
}

// MARK: Radio

struct AnnounceIntent: AppIntent {
  static var title: LocalizedStringResource = "Announce me"
  static var description = IntentDescription("Sends your radio's name and position so other radios list you.")
  static var openAppWhenRun = true

  @Parameter(title: "Through repeaters", description: "Send it wider, through repeaters, instead of only to radios nearby.", default: false)
  var wide: Bool

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let said = await act(wide ? "announce_wide" : "announce_near")
    return .result(dialog: IntentDialog(stringLiteral: said))
  }
}

// MARK: Chats

struct CheckMessagesIntent: AppIntent {
  static var title: LocalizedStringResource = "Check messages"
  static var description = IntentDescription("Reads your unread MeshSonar messages.")
  static var openAppWhenRun = true
  func perform() async throws -> some IntentResult & ProvidesDialog {
    await openLink("meshsonar://chats")
    guard let answer = await ask("unread", ["limit": 50]) else { return .result(dialog: IntentDialog(stringLiteral: notAnswering)) }
    let unread = CarMessage.list(answer)
    if unread.isEmpty { return .result(dialog: "No new messages.") }
    let lines = unread.prefix(3).map { m in
      m.kind == "dm" ? "\(m.sender) says: \(m.text)" : "In \(m.conversation), \(m.sender) says: \(m.text)"
    }
    let more = unread.count > 3 ? " And \(unread.count - 3) more." : ""
    let head = unread.count == 1 ? "One new message." : "\(unread.count) new messages."
    return .result(dialog: "\(head) \(lines.joined(separator: " "))\(more)")
  }
}

struct SendMeshMessageIntent: AppIntent {
  static var title: LocalizedStringResource = "Send a mesh message"
  static var description = IntentDescription("Sends a message to a person, room or channel over your radio.")
  static var openAppWhenRun = true

  @Parameter(title: "To", requestValueDialog: "Who should get it? A person, room or channel.")
  var to: String

  @Parameter(title: "Message", requestValueDialog: "What's the message?")
  var message: String

  func perform() async throws -> some IntentResult & ProvidesDialog {
    guard let answer = await ask("find", ["name": to]) else { return .result(dialog: IntentDialog(stringLiteral: notAnswering)) }
    let found = CarConversation.list(answer)
    guard let first = found.first else {
      return .result(dialog: "I couldn't find \(to) in your MeshSonar chats.")
    }
    let exact = found.first { $0.title.lowercased() == to.lowercased() }
    if found.count > 1 && exact == nil {
      let names = found.prefix(3).map(\.title).joined(separator: ", ")
      return .result(dialog: "More than one chat matches \(to): \(names). Say the full name.")
    }
    let target = exact ?? first
    let r = await ask("send", ["key": target.key, "text": message]) as? [String: Any]
    if r?["ok"] as? Bool == true { return .result(dialog: "Sent to \(target.title).") }
    if r?["error"] as? String == "no radio" { return .result(dialog: "Connect your radio first.") }
    if r?["error"] as? String == "not connected" { return .result(dialog: "Radio not connected. Nothing was sent.") }
    if let words = r?["message"] as? String, r?["error"] as? String == "too long" { return .result(dialog: "\(words)") }
    return .result(dialog: "It didn't send. Open MeshSonar to send it.")
  }
}

// MARK: Screens and the map

enum MeshSonarScreen: String, AppEnum {
  case chats, contacts, map, tools, settings, planner, network, radio, radiosettings, repeaters, conditions, drives, trace,
    discover, adverts, rxlog, noisefloor, telemetry, observers, leaderboard, notifications, help

  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Screen"
  static var caseDisplayRepresentations: [MeshSonarScreen: DisplayRepresentation] = [
    .chats: "Chats", .contacts: "Contacts", .map: "Map", .tools: "Tools", .settings: "Settings",
    .planner: "Planner", .network: "Network", .radio: "Radio", .radiosettings: "Radio settings",
    .repeaters: "Repeaters", .conditions: "Propagation Lab", .drives: "Drives", .trace: "Trace",
    .discover: "Discover", .adverts: "Adverts", .rxlog: "RX log", .noisefloor: "Noise floor",
    .telemetry: "Telemetry", .observers: "Observers", .leaderboard: "Leaderboard",
    .notifications: "Notifications", .help: "Help",
  ]
}

struct OpenScreenIntent: AppIntent {
  static var title: LocalizedStringResource = "Open a screen"
  static var description = IntentDescription("Opens a MeshSonar screen: chats, map, planner, conditions, radio and more.")
  static var openAppWhenRun = true

  @Parameter(title: "Screen")
  var screen: MeshSonarScreen

  static var parameterSummary: some ParameterSummary { Summary("Open \(\.$screen)") }

  func perform() async throws -> some IntentResult {
    await openLink("meshsonar://open/\(screen.rawValue)")
    return .result()
  }
}

/// Kept for shortcuts people already made.
struct OpenChatsIntent: AppIntent {
  static var title: LocalizedStringResource = "Open chats"
  static var openAppWhenRun = true
  func perform() async throws -> some IntentResult {
    await openLink("meshsonar://chats")
    return .result()
  }
}

enum ZoomDirection: String, AppEnum {
  case zoomin, zoomout
  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Zoom"
  static var caseDisplayRepresentations: [ZoomDirection: DisplayRepresentation] = [.zoomin: "in", .zoomout: "out"]
}

struct ZoomMapIntent: AppIntent {
  static var title: LocalizedStringResource = "Zoom the map"
  static var description = IntentDescription("Zooms the coverage map in or out.")
  static var openAppWhenRun = true

  @Parameter(title: "Direction", default: .zoomin)
  var direction: ZoomDirection

  @Parameter(title: "Levels", default: 1, inclusiveRange: (1, 6))
  var levels: Int

  static var parameterSummary: some ParameterSummary { Summary("Zoom \(\.$direction) \(\.$levels) levels") }

  func perform() async throws -> some IntentResult {
    await openLink("meshsonar://map/\(direction.rawValue)?by=\(levels)")
    return .result()
  }
}

// MARK: Phrases (Apple allows 10 shortcuts; each phrase names the app)

struct MeshSonarShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(intent: StartDriveIntent(),
                phrases: ["Start a drive in \(.applicationName)", "Start \(.applicationName) drive", "Start wardriving with \(.applicationName)"],
                shortTitle: "Start drive", systemImageName: "car.fill")
    AppShortcut(intent: StopDriveIntent(),
                phrases: ["Stop the drive in \(.applicationName)", "Stop \(.applicationName) drive", "End my \(.applicationName) drive"],
                shortTitle: "Stop drive", systemImageName: "stop.circle")
    AppShortcut(intent: SendPingIntent(),
                phrases: ["Send a ping with \(.applicationName)", "\(.applicationName) ping", "Ping now in \(.applicationName)"],
                shortTitle: "Send ping", systemImageName: "dot.radiowaves.left.and.right")
    AppShortcut(intent: DriveStatusIntent(),
                phrases: ["How's my \(.applicationName) drive", "\(.applicationName) drive status", "How many pings in \(.applicationName)"],
                shortTitle: "Drive status", systemImageName: "speedometer")
    AppShortcut(intent: RepeatersStatusIntent(),
                phrases: ["How are my repeaters in \(.applicationName)", "Check my repeaters in \(.applicationName)", "Are my \(.applicationName) repeaters up"],
                shortTitle: "My repeaters", systemImageName: "dot.radiowaves.up.forward")
    AppShortcut(intent: ConditionsIntent(),
                phrases: ["What's the range tonight in \(.applicationName)", "\(.applicationName) radio conditions", "How's the range in \(.applicationName)"],
                shortTitle: "Range tonight", systemImageName: "cloud.sun")
    AppShortcut(intent: DriveToGapIntent(),
                phrases: ["Take me to a spot that needs coverage in \(.applicationName)", "Find a coverage gap with \(.applicationName)", "Where should I drive in \(.applicationName)"],
                shortTitle: "Drive to a gap", systemImageName: "location.north.circle")
    AppShortcut(intent: CheckMessagesIntent(),
                phrases: ["Check my \(.applicationName) messages", "Read my \(.applicationName) messages", "Any new messages in \(.applicationName)"],
                shortTitle: "Check messages", systemImageName: "bubble.left.and.bubble.right")
    AppShortcut(intent: AnnounceIntent(),
                phrases: ["Announce me in \(.applicationName)", "Send an advert with \(.applicationName)", "\(.applicationName) announce"],
                shortTitle: "Announce me", systemImageName: "megaphone")
    AppShortcut(intent: OpenScreenIntent(),
                phrases: ["Open \(\.$screen) in \(.applicationName)", "Show \(.applicationName) \(\.$screen)", "Go to \(\.$screen) in \(.applicationName)"],
                shortTitle: "Open screen", systemImageName: "square.grid.2x2")
  }
}
