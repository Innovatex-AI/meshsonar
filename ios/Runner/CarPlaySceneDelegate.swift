import AVFoundation
import CarPlay
import CoreLocation
import Flutter
import MapKit
import UIKit

/// MeshSonar on the car screen as a CarPlay driving task app (build 103; Apple granted
/// `com.apple.developer.carplay-driving-task` on 8 Dec 2026 and an app holds one CarPlay category, so the messaging tabs of
/// builds 101-102 are gone from the car screen; Siri messaging keeps working, MessageIntents.swift). Build 104 tabs, most
/// important first (a car that allows fewer drops the last): Map (with a Layers button: repeaters near you, my repeaters,
/// spots to drive), Drive here (coverage gaps, Directions hands off to Apple Maps), Drive (with the radio), Propagation
/// (the radio outlook where you are), Repeaters (my repeaters). What they hold:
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
  CPPointOfInterestTemplateDelegate, AVSpeechSynthesizerDelegate, CLLocationManagerDelegate
{
  /// Every template change passes this: without a completion handler CarPlay raises an exception when a change fails (two
  /// sheets at once, a car that just disconnected), which would close the app in the middle of a drive.
  private static let settled: (Bool, Error?) -> Void = { _, _ in }

  private var interfaceController: CPInterfaceController?
  private var tabs: CPTabBarTemplate?
  private var map: CPPointOfInterestTemplate?
  private var radio: CPListTemplate?
  private var drive: CPListTemplate?
  private var repeaters: CPListTemplate?
  private var gaps: CPListTemplate?
  private var conditions: CPInformationTemplate?
  private var scene: CPTemplateApplicationScene?
  private var gapsTimer: Timer?
  private var conditionsTimer: Timer?
  /// The map's layer: repeaters (all nearby), mine, or spots (coverage gaps). Kept between drives.
  private var layer: String {
    get { UserDefaults.standard.string(forKey: "carplay.mapLayer") ?? "repeaters" }
    set { UserDefaults.standard.set(newValue, forKey: "carplay.mapLayer") }
  }
  private var observer: NSObjectProtocol?
  private var radioTimer: Timer?
  private var repeatersTimer: Timer?
  private var mapTimer: Timer?
  private var busy = false
  /// Where the person moved the map to and when; after three minutes the pins follow the car again.
  private var mapCenter: CLLocationCoordinate2D?
  private var mapMovedAt: Date?
  /// When its pins were last asked for (Apple: at most once a minute) and last set (setting them moves the map by itself).
  private var mapLoadedAt: Date?
  private var pinsSetAt: Date?
  /// Answers without a pin since the last one with pins: the app may still be loading its repeater lists.
  private var emptyMaps = 0
  /// When the Drive tab was last loaded, and whether the other tabs were loaded since the app got ready to answer them.
  private var radioLoadedAt: Date?
  private var loadedAll = false
  private var retrying: Set<String> = []
  private var driving = false
  private let location = CLLocationManager()

  func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController
  ) {
    self.interfaceController = interfaceController
    scene = templateApplicationScene
    let map = CPPointOfInterestTemplate(title: Self.layerTitle(layer), pointsOfInterest: [], selectedIndex: NSNotFound)
    map.pointOfInterestDelegate = self
    map.tabTitle = "Map"
    map.tabImage = UIImage(systemName: "map.fill")
    map.trailingNavigationBarButtons = [
      CPBarButton(title: "Layers") { [weak self] _ in self?.pickLayer() },
    ]
    let gaps = Self.tab(CPListTemplate(title: "Drive here", sections: []), "Drive here", "location.north.circle.fill")
    gaps.emptyViewTitleVariants = ["Finding places to drive"]
    gaps.emptyViewSubtitleVariants = ["Spots near you that no repeater has answered yet."]
    // Drive and radio share a tab (the radio is only there to drive with).
    let drive = Self.tab(CPListTemplate(title: "Drive", sections: []), "Drive", "car.fill")
    let conditions = CPInformationTemplate(title: "Radio conditions", layout: .leading, items: [
      CPInformationItem(title: "Loading", detail: "The outlook where you are"),
    ], actions: [])
    conditions.tabTitle = "Propagation"
    conditions.tabImage = UIImage(systemName: "cloud.sun.fill")
    let repeaters = Self.tab(CPListTemplate(title: "My repeaters", sections: []), "Repeaters", "dot.radiowaves.up.forward")
    self.map = map
    self.gaps = gaps
    self.drive = drive
    self.conditions = conditions
    self.repeaters = repeaters
    self.radio = drive
    // Most important first; a car that allows fewer tabs drops the last ones (My repeaters is also a map layer).
    let all: [CPTemplate] = [map, gaps, drive, conditions, repeaters]
    let bar = CPTabBarTemplate(templates: Array(all.prefix(max(1, CPTabBarTemplate.maximumTabCount))))
    bar.delegate = self
    tabs = bar
    interfaceController.setRootTemplate(bar, animated: false, completion: Self.settled)
    observer = NotificationCenter.default.addObserver(forName: MessagingChannel.changed, object: nil, queue: .main) {
      [weak self] _ in
      guard let self else { return }
      self.reloadRadio(force: !self.loadedAll)
    }
    location.delegate = self
    location.desiredAccuracy = kCLLocationAccuracyHundredMeters
    freshFix()
    loadedAll = false
    reloadRadio(force: true)
    if Self.asleep { reloadAll() }  // says to open the app; an app that is up answers "ready" and everything loads then
    startMapTimer()
    speech.delegate = self
    startSpeechTimer()
  }

  func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene,
    didDisconnectInterfaceController interfaceController: CPInterfaceController
  ) {
    if let o = observer { NotificationCenter.default.removeObserver(o) }
    observer = nil
    for t in [radioTimer, repeatersTimer, mapTimer, gapsTimer, conditionsTimer] { t?.invalidate() }
    gapsTimer = nil
    conditionsTimer = nil
    speechTimer?.invalidate()
    speechTimer = nil
    speech.stopSpeaking(at: .immediate)
    mapCenter = nil
    mapMovedAt = nil
    retrying = []
    gaps = nil
    conditions = nil
    scene = nil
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
    for t in [radioTimer, repeatersTimer, gapsTimer, conditionsTimer] { t?.invalidate() }
    radioTimer = nil
    repeatersTimer = nil
    gapsTimer = nil
    conditionsTimer = nil
    if selectedTemplate === gaps {
      reloadGaps()
      gapsTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.reloadGaps() }
    } else if selectedTemplate === conditions {
      reloadConditions()
      conditionsTimer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in self?.reloadConditions() }
    } else if selectedTemplate === radio || selectedTemplate === drive {
      reloadRadio(force: true)
      radioTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.reloadRadio(force: true) }
    } else if selectedTemplate === repeaters {
      reloadRepeaters()
      repeatersTimer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
        self?.reloadRepeaters()
      }
    } else if selectedTemplate === map {
      reloadMap(force: false)
    }
  }

  /// Every tab but Drive.
  private func reloadAll() {
    reloadRepeaters()
    reloadGaps()
    reloadConditions()
    reloadMap(force: true)
  }

  /// The app's Flutter side starts with the iPhone app's own screen. When the car started MeshSonar by itself nothing can
  /// answer yet, and the car says what to do instead of loading for ever.
  private static var asleep: Bool { !MessagingChannel.shared.isReady }
  private static let openTitle = "Open MeshSonar on the iPhone"
  private static let openDetail = "It loads here as soon as the app is open."

  /// One more try in 10 s for a tab that is still loading (its own timer is a minute or more).
  private func retry(_ tab: String, _ load: @escaping () -> Void) {
    guard retrying.insert(tab).inserted else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
      guard let self, self.interfaceController != nil else { return }
      self.retrying.remove(tab)
      load()
    }
  }

  // MARK: Location

  private var locationOff: Bool {
    let s = location.authorizationStatus
    return s == .denied || s == .restricted
  }

  /// Asks the iPhone for one position when the last one is over a minute old, so the map, the gaps and the outlook follow the
  /// car when no drive is running. Only while the car shows MeshSonar.
  private func freshFix() {
    let s = location.authorizationStatus
    guard s == .authorizedAlways || s == .authorizedWhenInUse, scene?.activationState != .background else { return }
    if let at = location.location?.timestamp, Date().timeIntervalSince(at) < 60 { return }
    location.requestLocation()
  }

  // The next refresh reads location.location; requestLocation needs both of these.
  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {}
  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

  // MARK: Map

  /// Pins follow the car: every minute, around the car, or where the person moved the map to in the last three minutes.
  private func startMapTimer() {
    mapTimer?.invalidate()
    mapTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
      self?.freshFix()
      self?.reloadMap(force: false)
    }
  }

  func pointOfInterestTemplate(_ template: CPPointOfInterestTemplate, didChangeMapRegion region: MKCoordinateRegion) {
    // Before the first pins and just after new ones the map moves by itself.
    guard let at = pinsSetAt, Date().timeIntervalSince(at) >= 3 else { return }
    mapCenter = region.center
    mapMovedAt = Date()
    reloadMap(force: false)
  }

  func pointOfInterestTemplate(_ template: CPPointOfInterestTemplate, didSelectPointOfInterest pointOfInterest: CPPointOfInterest) {}

  private func reloadMap(force: Bool) {
    guard map != nil else { return }
    if !force, let at = mapLoadedAt, Date().timeIntervalSince(at) < 59 { return }
    mapLoadedAt = Date()
    if let at = mapMovedAt, Date().timeIntervalSince(at) > 180 {
      mapCenter = nil
      mapMovedAt = nil
    }
    reloadRadio()  // whether a drive runs decides the pins' buttons
    var args = whereArgs(mapCenter)
    args["layer"] = layer
    // The pins come drawn by the app in the person's Map look; they follow the car's light or dark appearance.
    args["dark"] = (interfaceController?.carTraitCollection.userInterfaceStyle ?? .dark) != .light
    MessagingChannel.shared.call("map", args, timeout: 20) { [weak self] r in
      guard let self, let map = self.map else { return }
      let rows = r as? [[String: Any]]
      let pins = (rows ?? []).prefix(12).compactMap { self.pin($0) }
      if pins.isEmpty {
        // Just opened, the app has no list yet: ask again in 10 s instead of saying for a minute or two that nothing is near.
        self.emptyMaps += 1
        if self.emptyMaps <= 3 { self.retry("map") { self.reloadMap(force: true) } }
        if rows == nil, !map.pointsOfInterest.isEmpty { return }  // no answer: the pins from before stay
      } else {
        self.emptyMaps = 0
      }
      // A card the person has open stays open over the refresh.
      let i = map.selectedIndex
      var selected = NSNotFound
      if map.pointsOfInterest.indices.contains(i), let key = map.pointsOfInterest[i].userInfo as? String {
        selected = pins.firstIndex(where: { ($0.userInfo as? String) == key }) ?? NSNotFound
      }
      self.pinsSetAt = Date()
      map.title = pins.isEmpty ? self.emptyMapTitle(located: args["lat"] != nil) : Self.layerTitle(self.layer)
      map.setPointsOfInterest(pins, selectedIndex: selected)
    }
  }

  /// The car's position for Dart: the map's centre when given, else the phone's last fix (Dart falls back to the last ping).
  private func whereArgs(_ center: CLLocationCoordinate2D? = nil) -> [String: Any] {
    guard let c = center ?? location.location?.coordinate else { return [:] }
    var args: [String: Any] = ["lat": c.latitude, "lon": c.longitude]
    // Where the car itself is, so the app's region follows it while the phone stays in a pocket.
    if let fix = location.location {
      args["here"] = ["lat": fix.coordinate.latitude, "lon": fix.coordinate.longitude,
                      "atMs": Int64(fix.timestamp.timeIntervalSince1970 * 1000)] as [String: Any]
    }
    return args
  }

  private static func layerTitle(_ layer: String) -> String {
    switch layer {
    case "mine": return "My repeaters"
    case "spots": return "Spots to drive"
    default: return "Repeaters near you"
    }
  }

  /// This template has no empty screen of its own, so the title says why there are no pins.
  private func emptyMapTitle(located: Bool) -> String {
    if Self.asleep { return Self.openTitle }
    if !located { return locationOff ? "Location is off for MeshSonar" : "Waiting for your location" }
    if emptyMaps <= 3 { return "Loading" }
    switch layer {
    case "mine": return "No repeaters of yours yet"
    case "spots": return "No spots to drive nearby"
    default: return "No repeaters nearby"
    }
  }

  /// Layers: all nearby repeaters, only mine, or the coverage gaps worth driving to.
  private func pickLayer() {
    guard let ic = interfaceController else { return }
    func choice(_ title: String, _ id: String) -> CPAlertAction {
      CPAlertAction(title: (layer == id ? "✓ " : "") + title, style: .default) { [weak self] _ in
        ic.dismissTemplate(animated: true, completion: Self.settled)
        guard let self else { return }
        self.layer = id
        self.emptyMaps = 0
        self.map?.title = Self.layerTitle(id)
        self.reloadMap(force: true)
      }
    }
    let sheet = CPActionSheetTemplate(title: "Show on the map", message: nil, actions: [
      choice("Repeaters near you", "repeaters"),
      choice("My repeaters", "mine"),
      choice("Spots to drive", "spots"),
      CPAlertAction(title: "Cancel", style: .cancel) { _ in ic.dismissTemplate(animated: true, completion: Self.settled) },
    ])
    ic.presentTemplate(sheet, animated: true, completion: Self.settled)
  }

  // MARK: Drive here

  /// Coverage gaps near the car, nearest first: driven but silent, or never driven (the site's Drive next rules).
  private func reloadGaps() {
    guard gaps != nil else { return }
    var args = whereArgs()
    // The ring colours come from the app (the Map Definition), for the car's light or dark appearance.
    args["dark"] = (interfaceController?.carTraitCollection.userInterfaceStyle ?? .dark) != .light
    MessagingChannel.shared.call("gaps", args, timeout: 20) { [weak self] r in
      guard let self, let list = self.gaps else { return }
      let m = r as? [String: Any] ?? [:]
      let state = m["state"] as? String ?? "loading"
      let rows = (m["rows"] as? [[String: Any]]) ?? []
      switch state {
      case _ where Self.asleep:
        list.emptyViewTitleVariants = [Self.openTitle]
        list.emptyViewSubtitleVariants = [Self.openDetail]
      case "nofix":
        list.emptyViewTitleVariants = [self.locationOff ? "Location is off for MeshSonar" : "Waiting for your location"]
        list.emptyViewSubtitleVariants = [self.locationOff
          ? "Turn it on in the iPhone's Settings app."
          : "Places to drive appear once the iPhone knows where you are."]
        self.retry("gaps") { [weak self] in self?.reloadGaps() }
      case "elsewhere":
        list.emptyViewTitleVariants = ["The app shows another region"]
        list.emptyViewSubtitleVariants = ["Choose the region you are in on the iPhone to see places near you."]
      case "failed":
        list.emptyViewTitleVariants = ["Coverage did not load"]
        list.emptyViewSubtitleVariants = ["It loads again when the phone has a connection."]
      case "loading":
        list.emptyViewTitleVariants = ["Finding places to drive"]
        list.emptyViewSubtitleVariants = ["Loading the measured coverage near you."]
        self.retry("gaps") { [weak self] in self?.reloadGaps() }
      default:
        list.emptyViewTitleVariants = ["Nothing left to drive nearby"]
        list.emptyViewSubtitleVariants = ["Every place near you has been driven and answered."]
      }
      let items: [CPListTemplateItem] = rows.map { row in
        let silent = (row["kind"] as? String) == "silent"
        let item = CPListItem(text: row["title"] as? String ?? "", detailText: row["detail"] as? String,
                              image: Self.gapImage(silent: silent, ring: Self.argb(row["ring"])))
        item.accessoryType = .disclosureIndicator
        item.handler = { [weak self] _, done in
          self?.showGap(row)
          done()
        }
        return item
      }
      list.updateSections(items.isEmpty ? [] : [CPListSection(items: items, header: "Nearest first", sectionIndexTitle: nil)])
    }
  }

  /// A gap's card: what it is, how far, and Directions (Apple Maps) or Start drive.
  private func showGap(_ row: [String: Any]) {
    guard let ic = interfaceController, let lat = (row["lat"] as? NSNumber)?.doubleValue,
      let lon = (row["lon"] as? NSNumber)?.doubleValue
    else { return }
    let silent = (row["kind"] as? String) == "silent"
    var actions = [
      CPTextButton(title: "Directions", textStyle: .confirm) { [weak self] _ in
        self?.directions(lat, lon, row["label"] as? String)
      },
    ]
    if !driving {
      actions.append(CPTextButton(title: "Start drive", textStyle: .normal) { [weak self] _ in self?.run("drive_start") })
    }
    let info = CPInformationTemplate(
      title: silent ? "Silent spot" : "Not driven yet", layout: .leading,
      items: [
        CPInformationItem(title: row["title"] as? String, detail: row["detail"] as? String),
        CPInformationItem(title: "Why go", detail: silent
          ? "Pings here went unanswered. Drive through to check, or to find where coverage starts."
          : "Nobody has mapped this place. One pass adds it to the coverage map."),
      ], actions: actions)
    ic.pushTemplate(info, animated: true, completion: Self.settled)
  }

  /// Hands the drive to Apple Maps (allowed for driving task apps: the navigation app does the navigating).
  private func directions(_ lat: Double, _ lon: Double, _ label: String?) {
    var c = URLComponents(string: "maps://")!
    c.queryItems = [URLQueryItem(name: "daddr", value: String(format: "%.6f,%.6f", lat, lon)), URLQueryItem(name: "dirflg", value: "d")]
    if let label { c.queryItems?.append(URLQueryItem(name: "q", value: label)) }
    guard let url = c.url else { return }
    if let scene { scene.open(url, options: nil, completionHandler: nil) } else { UIApplication.shared.open(url) }
  }

  // MARK: Conditions

  /// The radio outlook where the car is, in meshsonar.com/propagation' words (refreshed every 10 minutes while shown).
  private func reloadConditions() {
    guard conditions != nil else { return }
    MessagingChannel.shared.call("conditions", whereArgs(), timeout: 25) { [weak self] r in
      guard let self, let t = self.conditions else { return }
      let m = r as? [String: Any] ?? [:]
      var items: [CPInformationItem] = []
      switch m["state"] as? String {
      case "ok":
        let word = m["word"] as? String ?? "Normal range"
        let score = (m["score"] as? NSNumber)?.intValue ?? 0
        items.append(CPInformationItem(title: word, detail: "Outlook \(score) of 10 for 915 MHz where you are"))
        if let pct = (m["extraRangePct"] as? NSNumber)?.intValue, pct != 0 {
          items.append(CPInformationItem(title: "Range", detail: pct > 0 ? "Radio horizon about \(pct)% farther than normal" : "Radio horizon about \(-pct)% shorter than normal"))
        }
        if m["ducting915"] as? Bool == true {
          items.append(CPInformationItem(title: "Ducting", detail: "Signals may carry much farther than normal"))
        } else if m["ductPossible"] as? Bool == true {
          // Site wording: the average bend can read normal or short while one thin layer bends sharply.
          items.append(CPInformationItem(title: "Duct possible", detail: "One thin layer is bending signals sharply. If a duct forms, far repeaters can hear each other."))
        }
        if let until = (m["untilMs"] as? NSNumber).map({ Date(timeIntervalSince1970: $0.doubleValue / 1000) }) {
          items.append(CPInformationItem(title: "Until", detail: Self.clock(until)))
        }
        if let best = m["bestWord"] as? String, let at = (m["bestAtMs"] as? NSNumber).map({ Date(timeIntervalSince1970: $0.doubleValue / 1000) }) {
          items.append(CPInformationItem(title: "Best ahead", detail: "\(best) around \(Self.clock(at))"))
        }
      case _ where Self.asleep:
        items.append(CPInformationItem(title: Self.openTitle, detail: Self.openDetail))
      case "nofix":
        items.append(self.locationOff
          ? CPInformationItem(title: "Location is off for MeshSonar", detail: "Turn it on in the iPhone's Settings app.")
          : CPInformationItem(title: "Waiting for your location", detail: "The outlook is for where you are."))
        self.retry("conditions") { [weak self] in self?.reloadConditions() }
      case "none":
        items.append(CPInformationItem(title: "No outlook here", detail: "MeshSonar has no conditions for this area yet."))
      case "failed":
        items.append(CPInformationItem(title: "The outlook did not load", detail: "It loads again when the phone has a connection."))
      default:
        items.append(CPInformationItem(title: "Loading", detail: "The outlook where you are"))
        self.retry("conditions") { [weak self] in self?.reloadConditions() }
      }
      t.items = items
    }
  }

  private static func clock(_ d: Date) -> String {
    let f = DateFormatter()
    f.timeStyle = .short
    f.dateStyle = Calendar.current.isDateInToday(d) ? .none : .short
    return f.string(from: d)
  }

  private func pin(_ row: [String: Any]) -> CPPointOfInterest? {
    guard let lat = (row["lat"] as? NSNumber)?.doubleValue, let lon = (row["lon"] as? NSNumber)?.doubleValue else { return nil }
    let name = row["name"] as? String ?? "Repeater"
    let word = row["word"] as? String ?? ""
    let status = row["status"] as? String
    let mine = row["mine"] as? Bool ?? false
    let km = (row["km"] as? NSNumber)?.doubleValue
    // In the app's own units; an older app side sends only km.
    let miles = row["away"] as? String ?? km.map { Self.distance(km: $0) }
    let heard = (row["lastTsMs"] as? NSNumber).map {
      (word.hasPrefix("Heard") ? "" : "heard ") + RelativeDateTimeFormatter().localizedString(for: Date(timeIntervalSince1970: $0.doubleValue / 1000), relativeTo: Date())
    }
    let item = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon)))
    item.name = name
    let subtitle = [mine ? "Yours" : nil, word.isEmpty ? nil : word].compactMap { $0 }.joined(separator: " · ")
    let poi = CPPointOfInterest(
      location: item, title: name, subtitle: subtitle, summary: miles,
      detailTitle: name, detailSubtitle: [word, heard].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · "),
      detailSummary: miles.map { "\($0) away" },
      pinImage: (row["gap"] as? Bool == true)
        ? Self.gapImage(silent: status == "silent", ring: Self.argb(row["ring"]), size: 34)
        : Self.lookPin(row) ?? Self.labelledPin(name: name, status: (row["lastPing"] as? Bool == true) ? "ok" : status, mine: mine,
                           heardLastPing: row["lastPing"] as? Bool == true, snr: (row["snr"] as? NSNumber)?.doubleValue))
    poi.userInfo = row["key"] as? String
    if row["gap"] as? Bool == true {
      poi.primaryButton = CPTextButton(title: "Directions", textStyle: .confirm) { [weak self] _ in
        self?.directions(lat, lon, name)
      }
      poi.secondaryButton = driving ? nil : CPTextButton(title: "Start drive", textStyle: .normal) { [weak self] _ in self?.run("drive_start") }
      return poi
    }
    poi.primaryButton = CPTextButton(title: "Send a ping", textStyle: .confirm) { [weak self] _ in self?.run("ping") }
    poi.secondaryButton = driving
      ? CPTextButton(title: "Stop drive", textStyle: .normal) { [weak self] _ in
        self?.confirm("Stop and save the drive?", action: "Stop drive") { self?.run("drive_stop") }
      }
      : CPTextButton(title: "Start drive", textStyle: .normal) { [weak self] _ in self?.run("drive_start") }
    return poi
  }

  /// Miles in the US, UK and Liberia's units, kilometres elsewhere (the phone's region).
  private static func distance(km: Double) -> String {
    if Locale.current.measurementSystem == .metric { return String(format: km < 10 ? "%.1f km" : "%.0f km", km) }
    let mi = km * 0.621371
    return String(format: mi < 10 ? "%.1f mi" : "%.0f mi", mi)
  }

  /// An ARGB int from Dart (lib/platform/car_pin_image.dart carGapRingArgb) as a colour; nil when the row has none.
  private static func argb(_ v: Any?) -> UIColor? {
    guard let n = (v as? NSNumber)?.uint32Value else { return nil }
    return UIColor(
      red: CGFloat((n >> 16) & 0xFF) / 255, green: CGFloat((n >> 8) & 0xFF) / 255, blue: CGFloat(n & 0xFF) / 255,
      alpha: CGFloat((n >> 24) & 0xFF) / 255)
  }

  /// A coverage gap: a hollow ring for a silent spot, a dashed ring for a place nobody drove. [ring] is the colour the app sends
  /// from the Map Definition (accent for silent, plain grey otherwise); an older app build without it keeps the old colours.
  private static func gapImage(silent: Bool, ring ringColour: UIColor? = nil, size side: CGFloat = 24) -> UIImage {
    let key = "gap-\(silent)-\(side)-\(ringColour?.description ?? "")"
    if let cached = dotImages[key] { return cached }
    let size = CGSize(width: side, height: side)
    let image = UIGraphicsImageRenderer(size: size).image { _ in
      let inset = side * 0.18
      let ring = UIBezierPath(ovalIn: CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset))
      ring.lineWidth = side * 0.14
      if silent {
        (ringColour ?? UIColor(red: 1, green: 0.478, blue: 0, alpha: 1)).setStroke()
      } else {
        (ringColour ?? UIColor.systemGray).setStroke()
        ring.setLineDash([side * 0.16, side * 0.11], count: 2, phase: 0)
      }
      UIColor(white: 0, alpha: 0.35).setFill()
      ring.fill()
      ring.stroke()
    }.withRenderingMode(.alwaysOriginal)
    dotImages[key] = image
    return image
  }

  /// The pin the app drew in the person's Map look (icon set, name style, font and colour; lib/platform/car_pin_image.dart), so the
  /// car shows the same Beacon pins, Chart hexagons or Pulse discs as the phone and meshsonar.com. Nil when the row has none.
  private static func lookPin(_ row: [String: Any]) -> UIImage? {
    guard let data = (row["icon"] as? FlutterStandardTypedData)?.data else { return nil }
    let scale = (row["iconScale"] as? NSNumber).map { CGFloat($0.doubleValue) } ?? 3
    return UIImage(data: data, scale: scale)?.withRenderingMode(.alwaysOriginal)
  }

  /// The older pin, kept for a row with no drawn icon: a map pin with its label drawn in, as on MeshSonar's own drive map: the status dot (a bright ring when it heard the
  /// last ping), the repeater's short name under it and, after a ping, the signal ("−7 dB"). Drawn for the screen's scale,
  /// with a dark halo so it reads on light and dark maps.
  private static func labelledPin(name: String, status: String?, mine: Bool, heardLastPing: Bool, snr: Double?) -> UIImage {
    let short = name.count > 11 ? String(name.prefix(10)) + "…" : name
    let snrText = snr.map { String(format: "%@%.0f dB", $0 < 0 ? "−" : "", abs($0)) }
    let key = "lp-\(short)-\(status ?? "")-\(mine)-\(heardLastPing)-\(snrText ?? "")"
    if let cached = dotImages[key] { return cached }
    let width: CGFloat = 84, dot: CGFloat = heardLastPing ? 26 : 22
    let height: CGFloat = dot + 4 + 13 + (snrText == nil ? 0 : 12)
    let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height)).image { ctx in
      let dotRect = CGRect(x: (width - dot) / 2, y: 2, width: dot, height: dot)
      if heardLastPing {
        UIColor.systemGreen.withAlphaComponent(0.35).setFill()
        UIBezierPath(ovalIn: dotRect.insetBy(dx: -2, dy: -2)).fill()
      }
      UIColor.white.setFill()
      UIBezierPath(ovalIn: dotRect).fill()
      color(status).setFill()
      UIBezierPath(ovalIn: dotRect.insetBy(dx: mine ? 5 : 3, dy: mine ? 5 : 3)).fill()
      let shadow = NSShadow()
      shadow.shadowColor = UIColor.black.withAlphaComponent(0.85)
      shadow.shadowBlurRadius = 3
      shadow.shadowOffset = .zero
      let para = NSMutableParagraphStyle()
      para.alignment = .center
      para.lineBreakMode = .byTruncatingTail
      let nameAttrs: [NSAttributedString.Key: Any] = [
        .font: UIFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: UIColor.white,
        .shadow: shadow, .paragraphStyle: para,
      ]
      (short as NSString).draw(in: CGRect(x: 0, y: dot + 4, width: width, height: 14), withAttributes: nameAttrs)
      if let snrText {
        let snrAttrs: [NSAttributedString.Key: Any] = [
          .font: UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .bold),
          .foregroundColor: UIColor(red: 0.18, green: 0.76, blue: 0.49, alpha: 1), .shadow: shadow, .paragraphStyle: para,
        ]
        (snrText as NSString).draw(in: CGRect(x: 0, y: dot + 17, width: width, height: 12), withAttributes: snrAttrs)
      }
      _ = ctx
    }.withRenderingMode(.alwaysOriginal)
    dotImages[key] = image
    return image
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

  /// Fills the Drive and Radio tabs from one status call. Not forced (a busy channel says "changed" every 2 s): at most every
  /// 10 s, Apple's limit.
  private func reloadRadio(force: Bool = false) {
    guard radio != nil else { return }
    if !force, let at = radioLoadedAt, Date().timeIntervalSince(at) < 9 { return }
    radioLoadedAt = Date()
    MessagingChannel.shared.call("status") { [weak self] r in
      guard let self, let radioList = self.radio else { return }
      let s = r as? [String: Any] ?? [:]
      if !self.loadedAll, s["ready"] as? Bool == true {
        // The app came up after the car did: the other tabs can load now.
        self.loadedAll = true
        self.driving = s["driving"] as? Bool ?? false
        self.reloadAll()
      }
      let connected = s["connected"] as? Bool ?? false
      let name = s["radio"] as? String
      let driveSections = self.driveSections(r == nil ? nil : s)

      var status: [CPListTemplateItem] = []
      if r == nil {
        status.append(CPListItem(text: Self.asleep ? Self.openTitle : "MeshSonar is starting", detailText: Self.asleep ? Self.openDetail : nil))
      } else if connected {
        status.append(CPListItem(text: name ?? "Radio connected", detailText: "Connected", image: Self.dot("ok")))
      } else {
        status.append(CPListItem(text: "No radio connected", detailText: "Turn the radio on and keep it in the car.",
                                 image: Self.dot("quiet")))
      }
      var actions: [CPListTemplateItem] = []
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
      if radioList === self.drive {
        radioList.updateSections(driveSections + radioSections)  // one Drive tab: the drive, then the radio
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
      return []  // the Radio section below says why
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
      if connected {
        actions.append(button("Start drive", "Pings as you go and maps what hears you", "play.circle") { self.run("drive_start") })
      } else {
        actions.append(button("Connect my radio", "Tries your saved radio now", "antenna.radiowaves.left.and.right") {
          self.run("connect")
        })
      }
    }
    let voice = CPListItem(text: speakPings ? "Say who heard each ping: On" : "Say who heard each ping: Off",
                           detailText: speakPings ? "Reads each ping's result aloud, softly over your audio" : "Tap to hear each ping's result",
                           image: UIImage(systemName: speakPings ? "speaker.wave.2.fill" : "speaker.slash"))
    voice.handler = { [weak self] _, done in
      guard let self else { return done() }
      self.speakPings.toggle()
      self.lastSpokenPingMs = 0
      self.reloadRadio(force: true)
      done()
    }
    actions.append(voice)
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
        ic.dismissTemplate(animated: true) { _, _ in go() }  // the answer opens a sheet of its own: wait for this one to go
      },
      CPAlertAction(title: "Cancel", style: .cancel) { _ in ic.dismissTemplate(animated: true, completion: Self.settled) },
    ])
    ic.presentTemplate(alert, animated: true, completion: Self.settled)
  }

  /// Runs one Radio tab button in Dart and shows its answer for two seconds.
  private func run(_ name: String) {
    if busy { return }
    busy = true
    // Ping and Stop answer in words (who heard the ping; what the drive did), as Siri says them.
    if name == "ping" || name == "drive_stop" {
      if name == "ping" { showListening() }
      MessagingChannel.shared.call("speak", ["what": name == "ping" ? "ping" : "stop"], timeout: 25) { [weak self] r in
        guard let self else { return }
        self.busy = false
        let text = (r as? [String: Any])?["text"] as? String ?? "MeshSonar didn't answer. Try again in the app."
        self.flash(text)  // takes the listening screen's place
        self.reloadRadio(force: true)
        self.reloadMap(force: true)  // the repeaters that heard it turn green
      }
      return
    }
    MessagingChannel.shared.call("action", ["name": name], timeout: 20) { [weak self] r in
      guard let self else { return }
      self.busy = false
      let m = r as? [String: Any]
      let text = m?["message"] as? String ?? "MeshSonar didn't answer. Try again in the app."
      self.flash(text)
      self.reloadRadio(force: true)
      if name == "drive_start" { self.reloadMap(force: true) }  // the pins' cards offer Stop drive now
    }
  }

  /// While a ping listens for answers (about 10 s): Apple's voice control screen on cars that allow it (iOS 26.4+).
  private func showListening() {
    guard let ic = interfaceController, ic.presentedTemplate == nil else { return }
    if #available(iOS 26.4, *) {
      let state = CPVoiceControlState(identifier: "ping", titleVariants: ["Listening for repeaters…", "Listening…"],
                                      image: nil, repeats: false)
      let t = CPVoiceControlTemplate(voiceControlStates: [state])
      ic.presentTemplate(t, animated: true, completion: Self.settled)
    }
  }

  // MARK: Spoken ping results

  private var speakPings: Bool {
    get { UserDefaults.standard.bool(forKey: "carplay.speakPings") }
    set { UserDefaults.standard.set(newValue, forKey: "carplay.speakPings") }
  }
  private var lastSpokenPingMs: Int64 = 0
  private var speechTimer: Timer?
  private let speech = AVSpeechSynthesizer()

  /// Every 10 s during a drive (Apple's refresh limit): say who heard the newest ping, ducking the car's audio.
  private func startSpeechTimer() {
    speechTimer?.invalidate()
    speechTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.speakLatestPing() }
  }

  private func speakLatestPing() {
    // The app answers "not ok" when no drive runs, so a drive started on the iPhone is spoken too.
    guard speakPings, !busy else { return }
    MessagingChannel.shared.call("speak", ["what": "lastping"]) { [weak self] r in
      guard let self, let m = r as? [String: Any], m["ok"] as? Bool == true,
        let at = (m["atMs"] as? NSNumber)?.int64Value, let text = m["text"] as? String
      else { return }
      if self.lastSpokenPingMs == 0 {  // first look: don't read out an old ping
        self.lastSpokenPingMs = at
        return
      }
      guard at > self.lastSpokenPingMs else { return }
      self.lastSpokenPingMs = at
      self.say(text)
    }
  }

  private func say(_ text: String) {
    let session = AVAudioSession.sharedInstance()
    try? session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
    try? session.setActive(true)
    speech.speak(AVSpeechUtterance(string: text))
  }

  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
  }

  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
  }

  /// Shows [text] for a moment. CarPlay takes one sheet at a time: one that is up (the listening screen) goes first.
  private func flash(_ text: String) {
    guard let ic = interfaceController else { return }
    if ic.presentedTemplate != nil {
      ic.dismissTemplate(animated: false) { [weak self] _, _ in self?.present(text) }
    } else {
      present(text)
    }
  }

  private func present(_ text: String) {
    guard let ic = interfaceController else { return }
    let alert = CPAlertTemplate(titleVariants: [text], actions: [
      CPAlertAction(title: "OK", style: .cancel) { _ in ic.dismissTemplate(animated: true, completion: Self.settled) },
    ])
    ic.presentTemplate(alert, animated: true, completion: Self.settled)
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak ic, weak alert] in
      guard let ic, let alert, ic.presentedTemplate === alert else { return }
      ic.dismissTemplate(animated: true, completion: Self.settled)
    }
  }

  // MARK: Repeaters

  private func reloadRepeaters() {
    guard repeaters != nil else { return }
    MessagingChannel.shared.call("repeaters", [:], timeout: 25) { [weak self] r in
      guard let self, let list = self.repeaters else { return }
      guard let rows = r as? [[String: Any]] else {
        list.emptyViewTitleVariants = [Self.asleep ? Self.openTitle : "Your repeaters did not load"]
        list.emptyViewSubtitleVariants = [Self.asleep ? Self.openDetail : "They load again when the phone has a connection."]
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
