import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/chat/radio_bridge.dart';

import 'support.dart';

void main() {
  test('a hidden sender\'s channel messages are dropped as they arrive; others keep coming; it survives a restart', () async {
    final h = Harness();
    final ch = await h.channel(1, 'Ohio', ChannelKind.private);
    h.service.blockedSenders.setBlocked('Spammer', true);
    h.service.handleInbound(InboundChannelText(radioId: radioA, channelSlot: 1, timestamp: 100, text: 'Spammer: buy now', snr: 1, pathLen: 1));
    h.service.handleInbound(InboundChannelText(radioId: radioA, channelSlot: 1, timestamp: 101, text: 'Al: hello', snr: 1, pathLen: 1));
    final msgs = h.service.page(ch.convKey, limit: 10).messages;
    expect(msgs.map((m) => m.senderName), ['Al']);
    expect(h.service.conversation(ch.convKey)!.unread, 1);
    expect(h.store.db.setting('blocked_senders'), '["Spammer"]');
    h.service.blockedSenders.setBlocked('Spammer', false);
    expect(h.store.db.setting('blocked_senders'), isNull);
  });
}
