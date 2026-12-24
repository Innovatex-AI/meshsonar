import 'models.dart';

enum ChatEventKind {
  /// A new message was stored (incoming or outgoing). [ChatEvent.message] is set. [ChatEvent.notify] says if it deserves a notification.
  messageAdded,

  /// Delivery state of a message changed.
  messageUpdated,

  /// Unread count, mute, pin, draft or last-message of a conversation changed.
  conversationChanged,
  contactsChanged,
  channelsChanged,

  /// Wardrive (system) channel traffic or counters changed. Never chat: no unread, no notification.
  systemChanged,

  /// Messages went away, came back or moved: read the thread again.
  historyDeleted,

  /// A node this phone had never heard announced itself (not a contact yet). [ChatEvent.convKey] is its public key,
  /// [ChatEvent.name] its name.
  nodeDiscovered,
}

class ChatEvent {
  final ChatEventKind kind;
  final String? convKey;
  final String? messageId;
  final ChatMessage? message;
  final bool notify;

  /// [ChatEventKind.messageAdded]: it waited on the radio while the phone was away; many can come at once.
  final bool backlog;
  final String? name;
  const ChatEvent._(this.kind, {this.convKey, this.messageId, this.message, this.notify = false, this.backlog = false, this.name});

  factory ChatEvent.added(ChatMessage m, {required bool notify, bool backlog = false}) =>
      ChatEvent._(ChatEventKind.messageAdded, convKey: m.convKey, messageId: m.id, message: m, notify: notify, backlog: backlog);
  factory ChatEvent.updated(String convKey, String messageId) => ChatEvent._(ChatEventKind.messageUpdated, convKey: convKey, messageId: messageId);
  factory ChatEvent.conversation(String convKey) => ChatEvent._(ChatEventKind.conversationChanged, convKey: convKey);
  const ChatEvent.contacts() : this._(ChatEventKind.contactsChanged);
  const ChatEvent.channels() : this._(ChatEventKind.channelsChanged);
  factory ChatEvent.discovered(String publicKey, String name) => ChatEvent._(ChatEventKind.nodeDiscovered, convKey: publicKey, name: name);
  factory ChatEvent.system(String? convKey) => ChatEvent._(ChatEventKind.systemChanged, convKey: convKey);
  /// Messages of [convKey] were added or moved to another time: open screens read the thread again.
  factory ChatEvent.reloaded(String convKey) => ChatEvent._(ChatEventKind.historyDeleted, convKey: convKey);
  factory ChatEvent.deleted(String? convKey) => ChatEvent._(ChatEventKind.historyDeleted, convKey: convKey);

  @override
  String toString() => 'ChatEvent($kind, $convKey, $messageId, notify=$notify)';
}
