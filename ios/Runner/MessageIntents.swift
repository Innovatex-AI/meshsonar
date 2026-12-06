import Intents

/// Siri messaging, handled inside the app (AppDelegate `application(_:handlerFor:)`). These three intents are what Apple
/// requires of a CarPlay communication app: send a message, read messages, and mark them read. They work on the iPhone
/// too ("Send a message to Bob with MeshSonar", "Read my MeshSonar messages").
///
/// A conversation is named by its key (`d:` person, `r:` room, `c:` channel). Siri gets it back as the recipient's
/// handle, the group name's vocabulary identifier, or the conversation identifier a CarPlay row carries.
final class MessageIntentHandler: NSObject, INSendMessageIntentHandling, INSearchForMessagesIntentHandling,
  INSetMessageAttributeIntentHandling
{
  private let chats = MessagingChannel.shared

  // MARK: Send

  func resolveRecipients(
    for intent: INSendMessageIntent, with completion: @escaping ([INSendMessageRecipientResolutionResult]) -> Void
  ) {
    if let id = intent.conversationIdentifier, !id.isEmpty {
      completion([.notRequired()])  // a CarPlay row or a reply: the conversation is already known
      return
    }
    guard let people = intent.recipients, !people.isEmpty else {
      // A channel by name ("send to Columbus Mesh") comes in as the group name instead.
      completion(intent.speakableGroupName == nil ? [.needsValue()] : [.notRequired()])
      return
    }
    if people.count > 1 {
      // A mesh message goes to one person, room or channel.
      completion(people.map { _ in .unsupported(forReason: .noAccount) })
      return
    }
    let person = people[0]
    if let handle = person.personHandle?.value, handle.count > 2, handle.dropFirst().hasPrefix(":") {
      completion([.success(with: person)])
      return
    }
    let name = person.displayName
    chats.call("find", ["name": name]) { r in
      let found = CarConversation.list(r)
      switch found.count {
      case 0: completion([.unsupported(forReason: .noAccount)])
      case 1: completion([.success(with: found[0].person)])
      default: completion([.disambiguation(with: found.prefix(5).map(\.person))])
      }
    }
  }

  func resolveSpeakableGroupName(
    for intent: INSendMessageIntent, with completion: @escaping (INSpeakableStringResolutionResult) -> Void
  ) {
    guard let group = intent.speakableGroupName else {
      completion(.notRequired())
      return
    }
    if let id = group.vocabularyIdentifier, id.contains(":") {
      completion(.success(with: group))
      return
    }
    chats.call("find", ["name": group.spokenPhrase]) { r in
      let found = CarConversation.list(r).filter(\.isGroup)
      let spoken = found.map { INSpeakableString(vocabularyIdentifier: $0.key, spokenPhrase: $0.title, pronunciationHint: nil) }
      switch spoken.count {
      case 0: completion(.unsupported())
      case 1: completion(.success(with: spoken[0]))
      default: completion(.disambiguation(with: Array(spoken.prefix(5))))
      }
    }
  }

  func resolveContent(for intent: INSendMessageIntent, with completion: @escaping (INStringResolutionResult) -> Void) {
    if let text = intent.content?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
      completion(.success(with: text))
    } else {
      completion(.needsValue())
    }
  }

  func handle(intent: INSendMessageIntent, completion: @escaping (INSendMessageIntentResponse) -> Void) {
    let key =
      intent.conversationIdentifier
      ?? intent.recipients?.first?.personHandle?.value
      ?? intent.speakableGroupName?.vocabularyIdentifier
    guard let key, let text = intent.content, !text.isEmpty else {
      completion(INSendMessageIntentResponse(code: .failure, userActivity: nil))
      return
    }
    chats.call("send", ["key": key, "text": text]) { r in
      let ok = (r as? [String: Any])?["ok"] as? Bool ?? false
      completion(INSendMessageIntentResponse(code: ok ? .success : .failure, userActivity: nil))
    }
  }

  // MARK: Read

  func handle(intent: INSearchForMessagesIntent, completion: @escaping (INSearchForMessagesIntentResponse) -> Void) {
    // Only unread messages are kept for reading aloud; a request for everything reads the unread ones too.
    let fail = { completion(INSearchForMessagesIntentResponse(code: .failure, userActivity: nil)) }
    let reply: (Any?) -> Void = { r in
      guard r != nil else { return fail() }
      let response = INSearchForMessagesIntentResponse(code: .success, userActivity: nil)
      response.messages = CarMessage.list(r).map(\.intentMessage)
      completion(response)
    }
    if let key = intent.conversationIdentifiers?.first, !key.isEmpty {
      chats.call("unread", ["key": key], completion: reply)
      return
    }
    let name = intent.senders?.first?.displayName ?? intent.speakableGroupNames?.first?.spokenPhrase
    guard let name, !name.isEmpty else {
      chats.call("unread", [:], completion: reply)
      return
    }
    chats.call("find", ["name": name]) { r in
      guard let key = CarConversation.list(r).first?.key else {
        // Nobody by that name: nothing to read (not a failure).
        let response = INSearchForMessagesIntentResponse(code: .success, userActivity: nil)
        response.messages = []
        completion(response)
        return
      }
      self.chats.call("unread", ["key": key], completion: reply)
    }
  }

  // MARK: Mark read

  func handle(intent: INSetMessageAttributeIntent, completion: @escaping (INSetMessageAttributeIntentResponse) -> Void) {
    guard intent.attribute == .read else {
      // Unread, flagged and unflagged have no meaning on the mesh.
      completion(INSetMessageAttributeIntentResponse(code: .failure, userActivity: nil))
      return
    }
    let keys = Set((intent.identifiers ?? []).compactMap(CarMessage.conversationKey(ofIdentifier:)))
    guard !keys.isEmpty else {
      completion(INSetMessageAttributeIntentResponse(code: .failureMessageNotFound, userActivity: nil))
      return
    }
    chats.call("markRead", ["keys": Array(keys)]) { _ in
      completion(INSetMessageAttributeIntentResponse(code: self.chats.isReady ? .success : .failure, userActivity: nil))
    }
  }
}
