import CarPlay
import UIKit

/// MeshSonar on the car screen (build 101; Apple granted `com.apple.developer.carplay-communication` on 7 Dec 2026).
/// Five tabs (Drive folds into Radio on a car that allows only four):
///
///  * Drive: time driving, pings, the share heard, the last ping (how many repeaters heard it, best signal), and Start,
///    Send a ping and Stop. Refreshes every 5 s while shown. (No map: Apple allows a map on CarPlay only to navigation apps.)
///  * Chats: every conversation (people, rooms, channels), newest first, with unread dots. A tap hands it to Siri, which
///    reads the unread messages aloud and takes a spoken reply (MessageIntents.swift).
///  * Contacts: the people and rooms in the radio's contact book, with or without messages yet. A tap starts a new
///    message by voice in the same way.
///  * Radio: the connected radio, Connect when none is, and announce nearby or through repeaters (asks first).
///  * Repeaters: My repeaters with their status word (OK, Weak or Quiet) and when each was last heard, worst first.
///
/// Apple's rules for a communication app: the car screen never shows message text, only list, tab bar and alert
/// templates, and nothing asks the driver to pick up the iPhone. Data comes from Dart over MessagingChannel
/// (lib/platform/car_messaging.dart); the lists refresh when Dart says chats changed (at most every 2 s), the Radio tab
/// every 10 s while shown, and Repeaters every 2 minutes while shown.
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate, CPTabBarTemplateDelegate {
  private var interfaceController: CPInterfaceController?
  private var tabs: CPTabBarTemplate?
  private var chats: CPListTemplate?
  private var contacts: CPListTemplate?
  private var radio: CPListTemplate?
  private var drive: CPListTemplate?
  /// True when the car allows fewer than five tabs: the Drive sections then sit at the top of the Radio tab.
  private var driveInRadio = false
  private var repeaters: CPListTemplate?
  private var observer: NSObjectProtocol?
  private var radioTimer: Timer?
  private var repeatersTimer: Timer?
  private var busy = false

  func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController
  ) {
    self.interfaceController = interfaceController
    let chats = Self.tab(CPListTemplate(title: "Chats", sections: []), "Chats", "message.fill")
    let contacts = Self.tab(CPListTemplate(title: "Contacts", sections: []), "Contacts", "person.2.fill")
    let drive = Self.tab(CPListTemplate(title: "Drive", sections: []), "Drive", "car.fill")
    driveInRadio = CPTabBarTemplate.maximumTabCount < 5
    let radio = Self.tab(CPListTemplate(title: driveInRadio ? "Drive and radio" : "Radio", sections: []), "Radio",
                         "antenna.radiowaves.left.and.right")
    let repeaters = Self.tab(CPListTemplate(title: "Repeaters", sections: []), "Repeaters", "dot.radiowaves.up.forward")
    self.chats = chats
    self.contacts = contacts
    self.radio = radio
    self.repeaters = repeaters
    if driveInRadio {
      radio.tabTitle = "Drive"
      radio.tabImage = UIImage(systemName: "car.fill")
    } else {
      self.drive = drive
    }
    let bar = CPTabBarTemplate(templates: driveInRadio ? [chats, contacts, radio, repeaters] : [drive, chats, contacts, radio, repeaters])
    bar.delegate = self
    tabs = bar
    interfaceController.setRootTemplate(bar, animated: false, completion: nil)
    observer = NotificationCenter.default.addObserver(forName: MessagingChannel.changed, object: nil, queue: .main) {
      [weak self] _ in
      self?.reloadChats()
      self?.reloadContacts()
      self?.reloadRadio()
    }
    reloadChats()
    reloadContacts()
    reloadRadio()
    reloadRepeaters()
  }

  func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene,
    didDisconnectInterfaceController interfaceController: CPInterfaceController
  ) {
    if let o = observer { NotificationCenter.default.removeObserver(o) }
    observer = nil
    radioTimer?.invalidate()
    repeatersTimer?.invalidate()
    radioTimer = nil
    repeatersTimer = nil
    chats = nil
    contacts = nil
    radio = nil
    drive = nil
    repeaters = nil
    tabs = nil
    self.interfaceController = nil
  }

  // MARK: Tabs

  private static func tab(_ t: CPListTemplate, _ title: String, _ symbol: String) -> CPListTemplate {
    t.tabTitle = title
    t.tabImage = UIImage(systemName: symbol)
    return t
  }

  func tabBarTemplate(_ tabBarTemplate: CPTabBarTemplate, didSelect selectedTemplate: CPTemplate) {
    radioTimer?.invalidate()
    repeatersTimer?.invalidate()
    radioTimer = nil
    repeatersTimer = nil
    if selectedTemplate === radio || selectedTemplate === drive {
      reloadRadio()
      radioTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.reloadRadio() }
    } else if selectedTemplate === repeaters {
      reloadRepeaters()
      repeatersTimer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
        self?.reloadRepeaters()
      }
    } else if selectedTemplate === contacts {
      reloadContacts()
    } else {
      reloadChats()
    }
  }

  // MARK: Chats and Contacts

  private var listLimit: Int { min(CPListTemplate.maximumItemCount, 24) }

  private func reloadChats() {
    guard chats != nil else { return }
    MessagingChannel.shared.call("conversations", ["limit": listLimit]) { [weak self] r in
      guard let self, let list = self.chats else { return }
      if r == nil { return self.noRadio(list, "Chats appear here while MeshSonar is connected to your radio.") }
      let rows = CarConversation.list(r)
      list.emptyViewTitleVariants = ["No chats yet"]
      list.emptyViewSubtitleVariants = ["Open Contacts to start one by voice."]
      list.updateSections([CPListSection(items: rows.map(Self.item))])
    }
  }

  private func reloadContacts() {
    guard contacts != nil else { return }
    MessagingChannel.shared.call("contacts", ["limit": min(CPListTemplate.maximumItemCount, 60)]) { [weak self] r in
      guard let self, let list = self.contacts else { return }
      if r == nil { return self.noRadio(list, "Your radio's contacts appear here while it is connected.") }
      let rows = CarConversation.list(r)
      list.emptyViewTitleVariants = ["No contacts yet"]
      list.emptyViewSubtitleVariants = ["Radios you add on the iPhone appear here."]
      list.updateSections([CPListSection(items: rows.map(Self.item))])
    }
  }

  private func noRadio(_ list: CPListTemplate, _ subtitle: String) {
    list.emptyViewTitleVariants = ["No radio connected"]
    list.emptyViewSubtitleVariants = [subtitle]
    list.updateSections([])
  }

  private static let timeFormat: DateFormatter = {
    let f = DateFormatter()
    f.timeStyle = .short
    f.dateStyle = .none
    return f
  }()

  private static func when(_ d: Date?) -> String? {
    guard let d else { return nil }
    if Calendar.current.isDateInToday(d) { return timeFormat.string(from: d) }
    return RelativeDateTimeFormatter().localizedString(for: d, relativeTo: Date())
  }

  private static func detail(_ c: CarConversation) -> String {
    let kind: String
    switch c.kind {
    case "channel": kind = "Channel"
    case "room": kind = "Room"
    default: kind = "Direct"
    }
    if c.unread == 0 { return kind }
    return "\(kind) · \(c.unread) unread"
  }

  private static func item(_ c: CarConversation) -> CPMessageListItem {
    let leading = CPMessageListItemLeadingConfiguration(
      leadingItem: c.pinned ? .pin : .none, leadingImage: nil, unread: c.unread > 0)
    let trailing = CPMessageListItemTrailingConfiguration(trailingItem: .none, trailingImage: nil)
    // conversationIdentifier: the tap starts Siri on this conversation (read unread, then "reply?" or "what's the message?").
    return CPMessageListItem(
      conversationIdentifier: c.key,
      text: c.title,
      leadingConfiguration: leading,
      trailingConfiguration: trailing,
      detailText: detail(c),
      trailingText: when(c.lastDate)
    )
  }

  // MARK: Radio

  /// Fills the Drive and Radio tabs from one status call (Drive first on the Radio tab when they share it).
  private func reloadRadio() {
    guard radio != nil else { return }
    MessagingChannel.shared.call("status") { [weak self] r in
      guard let self, let radioList = self.radio else { return }
      let s = r as? [String: Any] ?? [:]
      let connected = s["connected"] as? Bool ?? false
      let name = s["radio"] as? String
      let driveSections = self.driveSections(r == nil ? nil : s)

      var status: [CPListTemplateItem] = []
      if r == nil {
        status.append(CPListItem(text: "MeshSonar is starting", detailText: "Open it on the iPhone once if this stays."))
      } else if connected {
        status.append(CPListItem(text: name ?? "Radio connected", detailText: "Connected", image: Self.dot("ok")))
      } else {
        status.append(CPListItem(text: "No radio connected", detailText: "Turn the radio on, or tap Connect below.",
                                 image: Self.dot("quiet")))
      }
      var actions: [CPListTemplateItem] = []
      if r != nil && !connected {
        actions.append(self.button("Connect my radio", "Tries your saved radio now", "antenna.radiowaves.left.and.right") {
          self.run("connect")
        })
      }
      if connected {
        actions.append(self.button("Announce me nearby", "Radios in direct range list you", "dot.radiowaves.left.and.right") {
          self.run("announce_near")
        })
        actions.append(self.button("Announce me through repeaters", "Wider, uses more airtime", "point.3.connected.trianglepath.dotted") {
          self.confirm("Announce through repeaters?", action: "Announce") { self.run("announce_wide") }
        })
      }
      var radioSections = [CPListSection(items: status, header: "Radio", sectionIndexTitle: nil)]
      if !actions.isEmpty { radioSections.append(CPListSection(items: actions, header: nil, sectionIndexTitle: nil)) }

      if self.driveInRadio {
        radioList.updateSections(driveSections + radioSections)
      } else {
        radioList.updateSections(radioSections)
        self.drive?.updateSections(driveSections)
      }
    }
  }

  private static func minutes(since ms: NSNumber?) -> Int? {
    guard let ms else { return nil }
    return max(0, Int(Date().timeIntervalSince1970 - ms.doubleValue / 1000) / 60)
  }

  private static func duration(_ m: Int) -> String {
    m < 60 ? "\(m) min" : "\(m / 60) h \(m % 60) min"
  }

  /// The drive in words (time, pings, heard share, last ping) and its buttons. Nil status = Dart not up yet.
  private func driveSections(_ s: [String: Any]?) -> [CPListSection] {
    guard let s else {
      return [CPListSection(items: [CPListItem(text: "MeshSonar is starting", detailText: "Open it on the iPhone once if this stays.")])]
    }
    let connected = s["connected"] as? Bool ?? false
    let driving = s["driving"] as? Bool ?? false
    let pings = (s["pings"] as? NSNumber)?.intValue ?? 0
    let heard = (s["heard"] as? NSNumber)?.intValue ?? 0
    let pct = (s["heardPercent"] as? NSNumber)?.intValue
    var info: [CPListTemplateItem] = []
    var actions: [CPListTemplateItem] = []
    if driving {
      let mins = Self.minutes(since: s["startedAtMs"] as? NSNumber)
      let p = pings == 1 ? "1 ping" : "\(pings) pings"
      let share = pct.map { " (\($0)%)" } ?? ""
      info.append(CPListItem(text: mins.map { "Driving · \(Self.duration($0))" } ?? "Driving",
                             detailText: "\(p) · \(heard) heard by a repeater\(share)", image: Self.dot("ok")))
      if let ago = Self.minutes(since: s["lastPingAtMs"] as? NSNumber) {
        let n = (s["lastPingRepeaters"] as? NSNumber)?.intValue ?? 0
        let snr = (s["lastPingBestSnr"] as? NSNumber)?.doubleValue
        let detail = n == 0
          ? "No repeater heard it"
          : "Heard by \(n) \(n == 1 ? "repeater" : "repeaters")" + (snr.map { String(format: " · best %.1f dB", $0) } ?? "")
        info.append(CPListItem(text: ago == 0 ? "Last ping just now" : "Last ping \(ago) min ago", detailText: detail,
                               image: Self.dot(n == 0 ? "quiet" : "ok")))
      }
      actions.append(button("Send a ping now", "Checks coverage right here", "scope") { self.run("ping") })
      actions.append(button("Stop drive", "Saves it and uploads the coverage", "stop.circle") {
        self.confirm("Stop and save the drive?", action: "Stop drive") { self.run("drive_stop") }
      })
    } else {
      info.append(CPListItem(text: "No drive running",
                             detailText: connected ? "Start one to map coverage as you go." : "Connect your radio, then start a drive.",
                             image: Self.dot(nil)))
      actions.append(button("Start drive", "Pings as you go and maps what hears you", "play.circle") { self.run("drive_start") })
      if !connected {
        actions.append(button("Connect my radio", "Tries your saved radio now", "antenna.radiowaves.left.and.right") {
          self.run("connect")
        })
      }
    }
    return [
      CPListSection(items: info, header: "Drive", sectionIndexTitle: nil),
      CPListSection(items: actions, header: nil, sectionIndexTitle: nil),
    ]
  }

  private func button(_ text: String, _ detail: String, _ symbol: String, _ tap: @escaping () -> Void) -> CPListItem {
    let item = CPListItem(text: text, detailText: detail, image: UIImage(systemName: symbol))
    item.handler = { _, completion in
      tap()
      completion()
    }
    return item
  }

  private func confirm(_ title: String, action: String, _ go: @escaping () -> Void) {
    guard let ic = interfaceController else { return }
    let alert = CPAlertTemplate(titleVariants: [title], actions: [
      CPAlertAction(title: action, style: .default) { _ in
        ic.dismissTemplate(animated: true, completion: nil)
        go()
      },
      CPAlertAction(title: "Cancel", style: .cancel) { _ in ic.dismissTemplate(animated: true, completion: nil) },
    ])
    ic.presentTemplate(alert, animated: true, completion: nil)
  }

  /// Runs one Radio tab button in Dart and shows its answer for two seconds.
  private func run(_ name: String) {
    if busy { return }
    busy = true
    MessagingChannel.shared.call("action", ["name": name], timeout: 20) { [weak self] r in
      guard let self else { return }
      self.busy = false
      let m = r as? [String: Any]
      let text = m?["message"] as? String ?? "MeshSonar didn't answer. Try again in the app."
      self.flash(text)
      self.reloadRadio()
    }
  }

  private func flash(_ text: String) {
    guard let ic = interfaceController else { return }
    let alert = CPAlertTemplate(titleVariants: [text], actions: [
      CPAlertAction(title: "OK", style: .cancel) { _ in ic.dismissTemplate(animated: true, completion: nil) },
    ])
    ic.presentTemplate(alert, animated: true, completion: nil)
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak ic, weak alert] in
      guard let ic, let alert, ic.presentedTemplate === alert else { return }
      ic.dismissTemplate(animated: true, completion: nil)
    }
  }

  // MARK: Repeaters

  private func reloadRepeaters() {
    guard repeaters != nil else { return }
    MessagingChannel.shared.call("repeaters", [:], timeout: 25) { [weak self] r in
      guard let self, let list = self.repeaters else { return }
      guard let rows = r as? [[String: Any]] else {
        list.emptyViewTitleVariants = ["Your repeaters did not load"]
        list.emptyViewSubtitleVariants = ["They load again when the phone has a connection."]
        list.updateSections([])
        return
      }
      list.emptyViewTitleVariants = ["No repeaters yet"]
      list.emptyViewSubtitleVariants = ["Claim or star repeaters in My repeaters on the iPhone."]
      let items: [CPListTemplateItem] = rows.prefix(CPListTemplate.maximumItemCount).map { row in
        let name = row["name"] as? String ?? "Repeater"
        let word = row["word"] as? String ?? ""
        let heard = (row["lastTsMs"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
        let heardText = heard.map { "heard " + RelativeDateTimeFormatter().localizedString(for: $0, relativeTo: Date()) } ?? "never heard"
        let room = (row["role"] as? String) == "room" ? " · room" : ""
        let item = CPListItem(text: name, detailText: "\(word) · \(heardText)\(room)", image: Self.dot(row["status"] as? String))
        return item
      }
      list.updateSections([CPListSection(items: items)])
    }
  }

  private static func dot(_ status: String?) -> UIImage {
    let color: UIColor
    switch status {
    case "ok": color = .systemGreen
    case "weak": color = .systemYellow
    case "quiet": color = .systemRed
    default: color = .systemGray
    }
    let key = status ?? ""
    if let cached = dotImages[key] { return cached }
    let image = drawDot(color)
    dotImages[key] = image
    return image
  }

  /// CarPlay draws SF Symbols as templates (one colour), so a status dot has to be a real bitmap to keep its colour.
  private static var dotImages: [String: UIImage] = [:]

  private static func drawDot(_ color: UIColor) -> UIImage {
    let size = CGSize(width: 22, height: 22)
    let image = UIGraphicsImageRenderer(size: size).image { _ in
      color.setFill()
      UIBezierPath(ovalIn: CGRect(x: 3, y: 3, width: 16, height: 16)).fill()
    }
    return image.withRenderingMode(.alwaysOriginal)
  }
}
