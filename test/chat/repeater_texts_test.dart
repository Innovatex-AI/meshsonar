// Texts with a repeater are commands and answers, never a chat (Andy, Dec 25 2026): no row, no count, no search hit, no alert. What is stored stays.
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/chat/radio_bridge.dart';

import '../ui/chat/chat_kit.dart';

const repeaterKey = 'fefd000000000000000000000000000000000000000000000000000000000001';
const sensorKey = 'fefe000000000000000000000000000000000000000000000000000000000001';

void main() {
  late ChatKit kit;
  setUp(() => kit = ChatKit());
  tearDown(() => kit.dispose());

  void text(String key, String text) => kit.service
      .handleInbound(InboundDirectText(radioId: radioA, senderPrefix: key.substring(0, 12), timestamp: kit.clockMs ~/ 1000, text: text));
  void contact(String key, ContactType type) => kit.store.contacts.upsert(Contact(radioId: radioA, publicKey: key, type: type, name: type.name));
  List<String> rows() => [for (final r in kit.controller.conversationRows()) r.key];
  final conv = ConvKey.dm(repeaterKey.substring(0, 12));

  test('no row, no count, no search hit; the texts stay stored', () {
    kit.bob();
    contact(repeaterKey, ContactType.repeater);
    text(repeaterKey, '> answer one');
    text(bobKey, 'answer me');
    expect(rows(), [ConvKey.dm(bobKey.substring(0, 12))]);
    expect(kit.service.unreadMessages(), 1);
    expect(kit.service.unreadBadge(), 1);
    expect([for (final m in kit.service.search('answer')) m.text], ['answer me']);
    expect([for (final m in kit.store.messages.page(conv).messages) m.text], ['> answer one']);
  });

  test('a repeater that is no contact is known from the network\'s list', () {
    text(repeaterKey, 'hello');
    expect(rows(), [conv], reason: 'nothing says that it is a repeater');
    kit.service.knownRepeater = (p) => repeaterKey.startsWith(p);
    expect(rows(), isEmpty);
    expect(kit.service.unreadMessages(), 0);
  });

  test('a sensor sends real alerts: it stays a chat', () {
    contact(sensorKey, ContactType.sensor);
    text(sensorKey, 'Low battery');
    expect(rows(), [ConvKey.dm(sensorKey.substring(0, 12))]);
    expect(kit.service.unreadMessages(), 1);
  });
}
