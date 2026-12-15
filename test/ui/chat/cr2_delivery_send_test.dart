// CR2 engine rules that remain after messaging plan r2: sending a channel message again, and the engine's flood path (one
// reset path, then the normal send). The timed "No repeater heard it" warning and the long-press Send route choice are gone
// (MeshCore One has neither); the status is an icon (test/ui/chat/conversation_screen_test.dart).
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/db/migrations.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/chat/radio_bridge.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../chat/support.dart' as svc;

void main() {
  test('migration v5 adds outbox.force_flood', () {
    final db = sqlite3.openInMemory();
    migrateDatabase(db, chatMigrations);
    expect(db.select('PRAGMA table_info(outbox)').map((r) => r['name']), contains('force_flood'));
    db.close();
  });

  group('service', () {
    test('Resend sends a channel message again; refused once a repeater relayed it', () async {
      final h = svc.Harness();
      final ch = await h.channel(1, 'Ohio', ChannelKind.private);
      final m = h.service.send(radioId: svc.radioA, convKey: ch.convKey, text: 'anyone?');
      await h.service.pump();
      expect(h.sink.channels, hasLength(1));
      expect(h.service.resendChannel(m.id), isTrue);
      expect(h.store.messages.get(m.id)!.state, MessageState.queued);
      await h.service.pump();
      expect(h.sink.channels, hasLength(2));
      final ts = h.store.messages.get(m.id)!.tsSender;
      h.service.handleInbound(InboundRepeatHeard(radioId: svc.radioA, channelSlot: 1, timestamp: ts, text: 'Me: anyone?', pathHashes: 'a1', hops: 1));
      expect(h.service.resendChannel(m.id), isFalse);
    });

    test('Send by flood: one reset path, then the normal send, which the radio then floods (official app v1.21.0)', () async {
      final h = svc.Harness();
      h.bob(path: true);
      h.service.send(radioId: svc.radioA, convKey: h.bobConv, text: 'normal');
      await h.service.pump();
      h.service.send(radioId: svc.radioA, convKey: h.bobConv, text: 'by flood', forceFlood: true);
      await h.service.pump();
      expect(h.sink.log, ['send', 'reset', 'send']);
      expect(h.sink.directs.map((d) => (d.text, d.flood)), [('normal', false), ('by flood', true)], reason: 'direct or flood is what the radio reported');
    });
  });
}
