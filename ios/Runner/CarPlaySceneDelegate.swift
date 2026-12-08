import CarPlay
import CoreLocation
import MapKit
import UIKit

/// MeshSonar on the car screen as a CarPlay driving task app (build 103; Apple granted
/// `com.apple.developer.carplay-driving-task` on 8 Dec 2026 and an app holds one CarPlay category, so the messaging tabs of
/// builds 101-102 are gone from the car screen; Siri messaging keeps working, MessageIntents.swift). Four tabs:
///
///  * Map: Apple's map with the 12 repeaters that matter near the car as coloured pins (the person's own first when close,
///    then the nearest; green OK or heard a ping of this drive, yellow Weak, red Quiet, grey not heard). A pin's card shows
///    its status and when it was last heard, with Send a ping and Start or Stop drive. Driving task apps get the point of
///    interest template only (no custom map, no coverage cells), and its pins may change at most once a minute.
///  * Drive: time driving, pings, the share heard, the last ping, and Start, Send a ping and Stop.
///  * Repeaters: My repeaters with their status word and when each was last heard, worst first.
///  * Radio: the connected radio, Connect when none is, and announce nearby or through repeaters (asks first).
///
/// Apple's rules for a driving task app (CarPlay Developer Guide, October 2026): only its templates, data refreshed no more
/// than once every 10 s, points of interest no more than once a minute, at most 3 templates deep. Data comes from Dart over
/// MessagingChannel (lib/platform/car_messaging.dart, car_map.dart).
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate, CPTabBarTemplateDelegate,
  CPPointOfInterestTemplateDelegate
{
  private var interfaceController: CPInterfaceController?
  private var tabs: CPTabBarTemplate?
  private var map: CPPointOfInterestTemplate?
  private var radio: CPListTemplate?
  private var drive: CPListTemplate?
  private var repeaters: CPListTemplate?
  private var observer: NSObjectProtocol?
  private var radioTimer: Timer?
  private var repeatersTimer: Timer?
  private var mapTimer: Timer?
  private var busy = false
  /// The map's last centre and when its pins last changed (Apple: at most once a minute).
  private var mapCenter: CLLocationCoordinate2D?
  private var mapLoadedAt: Date?
  private var driving = false
  private let location = CLLocationManager()

  func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController
  ) {
    self.interfaceController = interfaceController
    let map = CPPointOfInterestTemplate(title: "Repeaters near you", pointsOfInterest: [], selectedIndex: NSNotFound)
    map.pointOfInterestDelegate = self
    map.tabTitle = "Map"
    map.tabImage = UIImage(systemName: "map.fill")
    let drive = Self.tab(CPListTemplate(title: "Drive", sections: []), "Drive", "car.fill")
    let repeaters = Self.tab(CPListTemplate(title: "My repeaters", sections: []), "Repeaters", "dot.radiowaves.up.forward")
    let radio = Self.tab(CPListTemplate(title: "Radio", sections: []), "Radio", "antenna.radiowaves.left.and.right")
    self.map = map
    self.drive = drive
    self.repeaters = repeaters
    self.radio = radio
    let bar = CPTabBarTemplate(templates: [map, drive, repeaters, radio])
    bar.delegate = self
    tabs = bar
    interfaceController.setRootTemplate(bar, animated: false, completion: nil)
    observer = NotificationCenter.default.addObserver(forName: MessagingChannel.changed, object: nil, queue: .main) {
      [weak self] _ in self?.reloadRadio()
    }
    reloadRadio()
    reloadRepeaters()
    reloadMap(force: true)
    startMapTimer()
  }

  func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene,
    didDisconnectInterfaceController interfaceController: CPInterfaceController
  ) {
    if let o = observer { NotificationCenter.default.removeObserver(o) }
    observer = nil
    for t in [radioTimer, repeatersTimer, mapTimer] { t?.invalidate() }
    radioTimer = nil
    repeatersTimer = nil
    mapTimer = nil
    map = nil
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
      radioTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.reloadRadio() }
    } else if selectedTemplate === repeaters {
      reloadRepeaters()
      repeatersTimer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
        self?.reloadRepeaters()
      }
    } else if selectedTemplate === map {
      reloadMap(force: false)
    }
  }

  // MARK: Map

  /// Pins follow the car: every minute, around where the map is centred (or the phone is).
  private func startMapTimer() {
    mapTimer?.invalidate()
    mapTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.reloadMap(force: false) }
  }

  func pointOfInterestTemplate(_ template: CPPointOfInterestTemplate, didChangeMapRegion region: MKCoordinateRegion) {
    mapCenter = region.center
    reloadMap(force: false)
  }

  func pointOfInterestTemplate(_ template: CPPointOfInterestTemplate, didSelectPointOfInterest pointOfInterest: CPPointOfInterest) {}

  private func reloadMap(force: Bool) {
    guard map != nil else { return }
    if !force, let at = mapLoadedAt, Date().timeIntervalSince(at) < 60 { return }
    mapLoadedAt = Date()
    var args: [String: Any] = [:]
    if let c = mapCenter ?? location.location?.coordinate {
      args["lat"] = c.latitude
      args["lon"] = c.longitude
    }
    MessagingChannel.shared.call("map", args, timeout: 20) { [weak self] r in
      guard let self, let map = self.map else { return }
      let rows = (r as? [[String: Any]]) ?? []
      let pins = rows.prefix(12).compactMap { self.pin($0) }
      map.setPointsOfInterest(pins, selectedIndex: NSNotFound)
    }
  }

  private func pin(_ row: [String: Any]) -> CPPointOfInterest? {
    guard let lat = (row["lat"] as? NSNumber)?.doubleValue, let lon = (row["lon"] as? NSNumber)?.doubleValue else { return nil }
    let name = row["name"] as? String ?? "Repeater"
    let word = row["word"] as? String ?? ""
    let status = row["status"] as? String
    let mine = row["mine"] as? Bool ?? false
    let km = (row["km"] as? NSNumber)?.doubleValue
    let miles = km.map { String(format: "%.1f mi", $0 * 0.621371) }
    let heard = (row["lastTsMs"] as? NSNumber).map {
      "heard " + RelativeDateTimeFormatter().localizedString(for: Date(timeIntervalSince1970: $0.doubleValue / 1000), relativeTo: Date())
    }
    let item = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon)))
    item.name = name
    let subtitle = [mine ? "Yours" : nil, word.isEmpty ? nil : word].compactMap { $0 }.joined(separator: " · ")
    let poi = CPPointOfInterest(
      location: item, title: name, subtitle: subtitle, summary: miles,
      detailTitle: name, detailSubtitle: [word, heard].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · "),
      detailSummary: miles.map { "\($0) away" }, pinImage: Self.pinImage(status, mine: mine))
    poi.primaryButton = CPTextButton(title: "Send a ping", textStyle: .confirm) { [weak self] _ in self?.run("ping") }
    poi.secondaryButton = driving
      ? CPTextButton(title: "Stop drive", textStyle: .normal) { [weak self] _ in
        self?.confirm("Stop and save the drive?", action: "Stop drive") { self?.run("drive_stop") }
      }
      : CPTextButton(title: "Start drive", textStyle: .normal) { [weak self] _ in self?.run("drive_start") }
    return poi
  }

  /// A map pin: a status-coloured disc with a white ring (a thicker ring for the person's own repeaters).
  private static func pinImage(_ status: String?, mine: Bool) -> UIImage {
    let key = "pin-\(status ?? "")-\(mine)"
    if let cached = dotImages[key] { return cached }
    let size = CGSize(width: 34, height: 34)
    let image = UIGraphicsImageRenderer(size: size).image { _ in
      UIColor.white.setFill()
      UIBezierPath(ovalIn: CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 2)).fill()
      color(status).setFill()
      UIBezierPath(ovalIn: CGRect(origin: .zero, size: size).insetBy(dx: mine ? 7 : 5, dy: mine ? 7 : 5)).fill()
    }.withRenderingMode(.alwaysOriginal)
    dotImages[key] = image
    return image
  }

  // MARK: Radio

  /// Fills the Drive and Radio tabs from one status call.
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

      self.driving = s["driving"] as? Bool ?? false
      radioList.updateSections(radioSections)
      self.drive?.updateSections(driveSections)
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

  /// Green OK (or heard a ping of this drive), yellow Weak, red Quiet, grey anything else: the Repeaters tab and the map.
  private static func color(_ status: String?) -> UIColor {
    switch status {
    case "ok", "heard": return .systemGreen
    case "weak": return .systemYellow
    case "quiet": return .systemRed
    default: return .systemGray
    }
  }

  private static func dot(_ status: String?) -> UIImage {
    let key = status ?? ""
    if let cached = dotImages[key] { return cached }
    let image = drawDot(color(status))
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
