// Deleting messages (1.0.10): a deleted message stays deleted when the radio hands the same message to the phone again
// (a sender's next try carries the same timestamp and text; the radio's inbox re-sends what the app had not confirmed
// before a link drop; a channel copy is heard late). Undo and backup restore bring it back on purpose. A message still
// being tried stops when deleted (official MeshCore app v1.44).
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/db/message_repository.dart';
import 'package:meshsonar/chat/db/migrations.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/chat/radio_bridge.dart';
import 'package:sqlite3/sqlite3.dart';

import 'support.dart';

void main() {
  late Harness h;
  setUp(() => h = Harness());

  InboundDirectText dm(int ts, String text) => InboundDirectText(radioId: radioA, senderPrefix: bobKey.substring(0, 12), timestamp: ts, text: text);
  List<ChatMessage> thread(String conv) => h.service.page(conv).messages;

  test('a deleted direct message does not come back when the sender tries again (same timestamp and text)', () {
    h.bob();
    h.service.handleInbound(dm(100, 'hello'));
    final m = thread(h.bobConv).single;
    expect(h.service.deleteMessage(m.id), isTrue);
    expect(thread(h.bobConv), isEmpty);
    h.service.handleInbound(dm(100, 'hello')); // the sender's second try, or the radio inbox after a dropped link
    expect(thread(h.bobConv), isEmpty);
    h.service.handleInbound(dm(101, 'hello')); // a new message with the same words is a new message
    expect(thread(h.bobConv).single.tsSender, 101);
  });

  test('a deleted channel message does not come back from a late copy', () async {
    final ch = await h.channel(1, 'Ohio', ChannelKind.public);
    h.service.handleInbound(const InboundChannelText(radioId: radioA, channelSlot: 1, timestamp: 50, text: 'Ann: morning'));
    final m = thread(ch.convKey).single;
    h.service.deleteMessage(m.id);
    h.service.handleInbound(const InboundChannelText(radioId: radioA, channelSlot: 1, timestamp: 50, text: 'Ann: morning'));
    expect(thread(ch.convKey), isEmpty);
  });

  test('Undo clears the deleted mark: the message is back and a later copy is a duplicate as before', () {
    h.bob();
    h.service.handleInbound(dm(100, 'hello'));
    final m = thread(h.bobConv).single;
    h.service.deleteMessage(m.id);
    expect(h.store.messages.isDeleted(radioA, m.dedupeKey), isTrue);
    h.service.restoreMessages([m]);
    expect(h.store.messages.isDeleted(radioA, m.dedupeKey), isFalse);
    h.service.handleInbound(dm(100, 'hello'));
    expect(thread(h.bobConv).single.id, m.id);
  });

  test('Clear messages: nothing of the cleared conversation comes back; new messages still arrive', () {
    h.bob();
    for (var i = 0; i < 5; i++) {
      h.service.handleInbound(dm(100 + i, 'm$i'));
    }
    expect(h.service.deleteHistory(h.bobConv), 5);
    for (var i = 0; i < 5; i++) {
      h.service.handleInbound(dm(100 + i, 'm$i'));
    }
    expect(thread(h.bobConv), isEmpty);
    h.service.handleInbound(dm(200, 'new'));
    expect(thread(h.bobConv).single.text, 'new');
  });

  test('Select > Delete removes several messages at once and Undo puts all of them back', () async {
    final ch = await h.channel(1, 'Ohio', ChannelKind.public);
    for (var i = 0; i < 6; i++) {
      h.clock.advance(1000);
      h.service.handleInbound(InboundChannelText(radioId: radioA, channelSlot: 1, timestamp: 10 + i, text: 'Ann: n$i'));
    }
    final all = thread(ch.convKey);
    final pick = [all[0], all[2], all[4]];
    expect(h.service.deleteMessages(pick.map((m) => m.id)), 3);
    expect(thread(ch.convKey).map((m) => m.text), ['n4', 'n2', 'n0']);
    expect(h.store.messages.conversation(ch.convKey)!.lastPreview, 'n4');
    h.service.restoreMessages(pick);
    expect(thread(ch.convKey).length, 6);
    expect(h.store.messages.conversation(ch.convKey)!.lastPreview, 'n5');
  });

  test('deleting a message still being tried stops it: nothing more goes to the radio (official app v1.44)', () async {
    h.bob();
    final m = h.service.send(radioId: radioA, convKey: h.bobConv, text: 'stop me');
    await h.service.pump();
    final sent = h.sink.directs.length;
    expect(sent, 1);
    expect(h.service.deleteMessage(m.id), isTrue);
    expect(h.store.outbox.count(), 0);
    for (var i = 0; i < 20; i++) {
      h.clock.advance(10000);
      await h.service.pump();
    }
    expect(h.sink.directs.length, sent, reason: 'no further try after delete');
    expect(h.store.messages.get(m.id), isNull);
  });

  test('deleted marks are forgotten after deletedKeepDays (pruned with retention)', () {
    h.bob();
    h.service.handleInbound(dm(100, 'old'));
    h.service.deleteMessage(thread(h.bobConv).single.id);
    expect(h.store.messages.deletedCount, 1);
    h.clock.advance((MessageRepository.deletedKeepDays - 1) * 86400000);
    h.service.applyRetention();
    expect(h.store.messages.deletedCount, 1);
    h.clock.advance(2 * 86400000);
    h.service.applyRetention();
    expect(h.store.messages.deletedCount, 0);
  });

  test('wipe all forgets the deleted marks too', () async {
    h.bob();
    h.service.handleInbound(dm(100, 'x'));
    h.service.deleteMessage(thread(h.bobConv).single.id);
    await h.service.wipeAll();
    expect(h.store.messages.deletedCount, 0);
  });

  test('migration 7 adds deleted_messages to a version-6 database without touching messages', () {
    final db = sqlite3.openInMemory();
    migrateDatabase(db, chatMigrations.sublist(0, 6));
    expect(db.select("SELECT name FROM sqlite_master WHERE name = 'deleted_messages'"), isEmpty);
    expect(migrateDatabase(db, chatMigrations), chatMigrations.last.version);
    expect(db.select("SELECT name FROM sqlite_master WHERE name = 'deleted_messages'"), hasLength(1));
    db.close();
  });
}
