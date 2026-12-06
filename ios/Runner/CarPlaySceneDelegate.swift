import CarPlay
import UIKit

/// MeshSonar on the car screen: one list of chats (a CarPlay communication app). Each row is a conversation with its
/// unread dot; tapping one hands it to Siri, which reads the unread messages and takes a spoken reply through
/// MessageIntentHandler. Apple's rules: the car screen never shows message text, and nothing asks the driver to pick up
/// the iPhone. The list refreshes when Dart says chats changed (at most every 2 s).
///
/// Shows only once Apple has granted the `com.apple.developer.carplay-communication` entitlement and it is in
/// Runner.entitlements; until then iOS never connects this scene.
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
  private var interfaceController: CPInterfaceController?
  private var list: CPListTemplate?
  private var observer: NSObjectProtocol?

  func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController
  ) {
    self.interfaceController = interfaceController
    let template = CPListTemplate(title: "Chats", sections: [])
    list = template
    interfaceController.setRootTemplate(template, animated: false, completion: nil)
    observer = NotificationCenter.default.addObserver(forName: MessagingChannel.changed, object: nil, queue: .main) {
      [weak self] _ in self?.reload()
    }
    reload()
  }

  func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene, didDisconnectInterfaceController interfaceController: CPInterfaceController
  ) {
    if let o = observer { NotificationCenter.default.removeObserver(o) }
    observer = nil
    list = nil
    self.interfaceController = nil
  }

  private func reload() {
    guard list != nil else { return }
    let limit = min(CPListTemplate.maximumItemCount, 24)
    MessagingChannel.shared.call("conversations", ["limit": limit]) { [weak self] r in
      guard let self, let list = self.list else { return }
      if r == nil {
        list.emptyViewTitleVariants = ["No radio connected"]
        list.emptyViewSubtitleVariants = ["Chats appear here while MeshSonar is connected to your radio."]
        list.updateSections([])
        return
      }
      let rows = CarConversation.list(r)
      list.emptyViewTitleVariants = ["No chats yet"]
      list.emptyViewSubtitleVariants = []
      list.updateSections([CPListSection(items: rows.map(Self.item))])
    }
  }

  private static let timeFormat: DateFormatter = {
    let f = DateFormatter()
    f.timeStyle = .short
    f.dateStyle = .none
    return f
  }()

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
    var when: String?
    if let d = c.lastDate {
      when = Calendar.current.isDateInToday(d) ? timeFormat.string(from: d) : RelativeDateTimeFormatter().localizedString(for: d, relativeTo: Date())
    }
    // conversationIdentifier: the tap starts Siri on this conversation (read unread, then "reply?").
    return CPMessageListItem(
      conversationIdentifier: c.key,
      text: c.title,
      leadingConfiguration: leading,
      trailingConfiguration: trailing,
      detailText: detail(c),
      trailingText: when
    )
  }
}
