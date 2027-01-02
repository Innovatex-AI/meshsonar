// The core flows on an iPhone simulator, done from the outside like a person: the installed app is found by its bundle id, its
// buttons by the words on them, and the system questions are answered on the real system alerts. Run by scripts/core_flows.sh.
// Every flow prints "FLOW <name> PASS" or "FLOW <name> FAIL <why>".
import XCTest

final class CoreFlows: XCTestCase {
  let app = XCUIApplication(bundleIdentifier: "com.meshsonar.app")
  let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
  let env = ProcessInfo.processInfo.environment
  var radio: String { env["RADIO"] ?? "127.0.0.1:5077" }

  struct Miss: Error { let why: String }

  override func setUp() { continueAfterFailure = true }

  // MARK: finding and tapping

  func all(_ words: String) -> XCUIElementQuery {
    app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@ OR value CONTAINS[c] %@ OR placeholderValue CONTAINS[c] %@", words, words, words))
  }

  func seen(_ words: String, _ seconds: Double = 0) -> Bool {
    let q = all(words)
    let end = Date().addingTimeInterval(seconds)
    repeat {
      if q.firstMatch.exists { return true }
      usleep(300_000)
    } while Date() < end
    return false
  }

  func gone(_ words: String, _ seconds: Double) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    repeat {
      if !all(words).firstMatch.exists { return true }
      usleep(400_000)
    } while Date() < end
    return false
  }

  /// Taps the last match that can be tapped: Flutter lists what is in front last.
  func tap(_ words: String, _ seconds: Double = 15) throws {
    guard seen(words, seconds) else { throw Miss(why: "\"\(words)\" is not on the screen") }
    let q = all(words)
    for i in stride(from: q.count - 1, through: 0, by: -1) {
      let e = q.element(boundBy: i)
      if e.exists && e.isHittable && e.frame.height < 400 { e.tap(); usleep(700_000); return }
    }
    q.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    usleep(700_000)
  }

  /// A tab's words are its name and "Tab 1 of 5", with the number of unread messages in front.
  /// A question can come up a few seconds after the app opened, so a covered tab is looked for again.
  func tab(_ name: String) throws {
    let size = app.frame.height
    let end = Date().addingTimeInterval(20)
    repeat {
      closeQuestions()
      let q = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "\(name)\nTab "))
      for i in stride(from: q.count - 1, through: 0, by: -1) {
        let e = q.element(boundBy: i)
        if e.exists && e.frame.minY > size * 0.85 { e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap(); sleep(2); return }
      }
      usleep(500_000)
    } while Date() < end
    throw Miss(why: "no \(name) tab")
  }

  /// Questions the app asks once: how the antenna is set up (closed with a tap beside the sheet, as people do), alerts, and
  /// keeping location on while the screen is off.
  func closeQuestions() {
    for _ in 0..<3 where all("antenna set up?").firstMatch.exists {
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
      sleep(2)
    }
    for question in ["Get an alert when a message arrives?", "Keep recording when the screen is off"] where all(question).firstMatch.exists {
      sleep(2) // it may still be sliding in, and a moving button cannot be asked whether it can be tapped
      let no = app.buttons["Not now"].firstMatch
      if no.exists && !no.frame.isEmpty { no.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap(); sleep(2) }
    }
  }

  func shot(_ name: String) {
    let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    a.name = name
    a.lifetime = .keepAlways
    add(a)
    if let dir = env["SHOTS"] { try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(name).png")) }
  }

  // MARK: system questions

  /// The system's location question, if it is on the screen.
  func locationQuestion(_ seconds: Double) -> Bool {
    let b = home.buttons["Allow While Using App"]
    return b.waitForExistence(timeout: seconds)
  }

  func allowLocation() { home.buttons["Allow While Using App"].tap(); sleep(1) }

  /// Answers every other system question (Bluetooth, notifications, local network) with yes.
  func answerOthers() {
    for _ in 0..<5 {
      let alert = home.alerts.firstMatch
      guard alert.waitForExistence(timeout: 1.5), !home.buttons["Allow While Using App"].exists else { return }
      for yes in ["Allow", "OK", "Continue"] where alert.buttons[yes].exists { alert.buttons[yes].tap(); break }
      sleep(1)
    }
  }

  // MARK: the flows

  func flow(_ name: String, _ body: () throws -> Void) {
    do {
      try body()
      shot("\(name)")
      print("FLOW \(name) PASS")
    } catch let m as Miss {
      shot("\(name)-failed")
      print("FLOW \(name) FAIL \(m.why)")
      print("ONSCREEN " + app.descendants(matching: .any).allElementsBoundByIndex.prefix(120).map { $0.label }.filter { !$0.isEmpty }.joined(separator: " | ").replacingOccurrences(of: "\n", with: " / "))
      XCTFail("\(name): \(m.why)")
    } catch { print("FLOW \(name) FAIL \(error)"); XCTFail("\(error)") }
  }

  func pastIntro() {
    answerOthers()
    // Up to two minutes: on a Mac short of memory one look at the screen can take half a minute. Done as soon as the app stands on
    // its first welcome page (a new install) or on its tabs (an update).
    let end = Date().addingTimeInterval(120)
    let tabs = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "\nTab ")).firstMatch
    while Date() < end {
      if seen("Skip", 1) { try? tap("Skip"); break }
      if tabs.exists { break }
    }
    answerOthers()
    for close in ["Keep sharing", "Got it", "Not now"] where seen(close, 2) { try? tap(close) }
    answerOthers()
  }

  func map() throws {
    try tab("Map")
    guard seen("OpenStreetMap", 30) else { throw Miss(why: "no map") }
    sleep(12)
    shot("map")
  }

  func locationWorks() throws {
    guard gone("Location is off", 15) else { throw Miss(why: "still says Location is off after it was allowed") }
    guard gone("GPS off", 5) else { throw Miss(why: "still says GPS off") }
  }

  func connect() throws {
    try tab("Map")
    if !seen("Not connected") && !seen("Connect radio") && !seen("No radio") { return } // the saved radio came back by itself
    try tap("Connect radio")
    answerOthers()
    if !seen("Connect over Wi-Fi", 3) { app.swipeUp(); sleep(1) }
    try tap("Connect over Wi-Fi")
    let field = app.textFields.firstMatch
    guard field.waitForExistence(timeout: 8) else { throw Miss(why: "no address field") }
    field.tap()
    field.typeText(radio + "\n")
    answerOthers()
    guard gone("Connect over Wi-Fi", 40) || seen("Disconnect", 5) else { throw Miss(why: "did not connect") }
    // A new install is asked for a name and an antenna now. "Not now": a test run must not make an account on the server.
    let end = Date().addingTimeInterval(8)
    while !seen("Name on the map") && !seen("antenna set up?") && Date() < end { usleep(400_000) }
    if seen("Name on the map") { try tap("Not now") }
    _ = seen("antenna set up?", 3)
    closeQuestions()
  }

  func openChat(_ name: String) throws {
    try tab("Chats")
    if !seen(name, 20) { throw Miss(why: "no chat \(name)") }
    try tap(name)
    sleep(2)
  }

  func back() { app.coordinate(withNormalizedOffset: CGVector(dx: 0.0, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))); sleep(1) }

  func messages(live: Bool) throws {
    try openChat("Core Friend")
    guard seen("Waiting direct message", 20) else { throw Miss(why: "the radio's waiting direct message is not in the chat") }
    if live { guard seen("Live direct message", 40) else { throw Miss(why: "a direct message that arrived while connected is not in the chat") } }
    shot("messages-direct")
    back()
    try openChat("Public")
    guard seen("Waiting on the channel", 20) else { throw Miss(why: "the radio's waiting channel message is not in the chat") }
    let text = "From the phone \(env["KIND"] ?? "")"
    let field = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
    guard field.waitForExistence(timeout: 8) else { throw Miss(why: "no message field") }
    field.tap()
    field.typeText(text)
    try tap("Send")
    _ = seen("Get an alert when a message arrives?", 4)
    closeQuestions()
    guard seen(text, 10) else { throw Miss(why: "the sent message is not in the chat") }
    shot("messages-channel")
    back()
  }

  /// The Stop button of a running drive. The words "Press Stop when you are done" of the first-drive page do not count.
  func driving() -> Bool {
    app.buttons.matching(NSPredicate(format: "label == %@", "Stop")).firstMatch.exists && !seen("Your first drive")
  }

  func drive() throws {
    try startDrive()
    sleep(25)
    guard driving() else { throw Miss(why: "the drive ended by itself") }
    for bad in ["GPS off", "GPS lost", "Location is off"] where seen(bad) { throw Miss(why: "driving with \(bad)") }
    shot("driving-\(env["KIND"] ?? "")")
    try stopDrive()
  }

  func startDrive() throws {
    try tab("Map")
    try tap("Start drive", 25)
    if locationQuestion(2) { allowLocation() }
    if seen("Your first drive", 3) { try tap("Start drive") }
    if locationQuestion(2) { allowLocation() }
    answerOthers()
    let end = Date().addingTimeInterval(20)
    while !driving() && Date() < end { usleep(400_000) }
    guard driving() else { throw Miss(why: "the drive did not start") }
  }

  func stopDrive() throws {
    app.buttons.matching(NSPredicate(format: "label == %@", "Stop")).firstMatch.tap()
    guard seen("Stop this drive?", 8) else { throw Miss(why: "Stop does not ask") }
    try tap("Stop drive")
    let stopped = Date().addingTimeInterval(20)
    while driving() && Date() < stopped { usleep(400_000) }
    guard !driving() else { throw Miss(why: "the drive did not stop") }
  }

  /// A phone that never had the app.
  func testNewInstall() {
    app.launch()
    pastIntro()
    flow("map") { try map() }
    flow("location") {
      try tap("Allow location")
      guard locationQuestion(10) else { throw Miss(why: "the iPhone did not ask") }
      shot("location-question")
      allowLocation()
      try locationWorks()
    }
    flow("connect") { try connect() }
    flow("messages") { try messages(live: true) }
    flow("drive") { try drive() }
  }

  /// A drive with the app out of sight and location on "While Using": the car stands for more than three minutes, then drives on.
  /// core_flows.sh moves the car and reads from the radio and the drive's own record whether checks still went out.
  func testScreenOff() {
    app.launch()
    answerOthers()
    flow("screen-off-start") {
      try connect()
      try startDrive()
      sleep(10)
    }
    FileManager.default.createFile(atPath: "\(env["SHOTS"] ?? "/tmp")/screen-off.start", contents: nil)
    XCUIDevice.shared.press(.home)
    sleep(300)
    app.activate()
    sleep(3)
    flow("screen-off-stop") {
      guard driving() else { throw Miss(why: "the drive ended by itself") }
      try stopDrive()
    }
  }

  /// The version people have now, before the update: used a little, so there is something to keep.
  func testBeforeUpdate() {
    app.launch()
    pastIntro()
    flow("before-location") {
      try tab("Map")
      try tap("Allow location")
      guard locationQuestion(10) else { throw Miss(why: "the iPhone did not ask") }
      allowLocation()
      try locationWorks()
    }
    flow("before-connect") { try connect() }
    flow("before-messages") { try messages(live: false) }
  }

  /// What a phone shows that lost its location answer, on the version people have now. Only a record, nothing to pass.
  func testDroppedAnswerBefore() {
    app.launch()
    sleep(15)
    let asked = locationQuestion(5)
    try? tab("Map")
    print("NOTE dropped answer: question \(asked ? "shown" : "not shown"), Allow location \(seen("Allow location", 3)), Open Settings \(seen("Open Settings"))")
    shot("dropped-before")
  }

  /// Updated, with the location answer kept.
  func testUpdated() {
    app.launch()
    answerOthers()
    flow("map") { try map() }
    flow("location-kept") {
      guard !locationQuestion(1) else { throw Miss(why: "asked again although it was allowed") }
      try locationWorks()
    }
    flow("connect") { try connect() }
    flow("messages") { try messages(live: false) }
    flow("drive") { try drive() }
  }

  /// Updated, and the iPhone dropped the location answer: it has to ask by itself, and Start drive has to work after that.
  func testUpdatedAnswerDropped() {
    app.launch()
    flow("location") {
      guard locationQuestion(30) else { throw Miss(why: "the iPhone did not ask") }
      shot("location-question-dropped")
      allowLocation()
      try tab("Map")
      try locationWorks()
    }
    flow("connect-after-drop") { try connect() }
    flow("drive-after-drop") { try drive() }
  }
}
