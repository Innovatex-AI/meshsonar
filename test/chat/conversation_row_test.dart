// The Chats list row model (chat/conversation_row.dart, messaging plan r2 4.1): one list, ordering, pin, the wardrive
// channel left out, drafts, the failed-send disc, the "@" disc, an own reaction skipped in the preview, the filter, muted
// conversations kept out of the badge, and 500 rows computed in one go.
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/conversation_row.dart';
import 'package:meshsonar/chat/models.dart';

const radio = 'aa00000000000000000000000000000000000000000000000000000000000001';
const now = 1000000000000;

/// The first 12 hex characters (the conversation key) differ per index.
String keyOf(int i) => i.toRadixString(16).padLeft(12, '0').padRight(64, '0');

ConversationSummary dm(int i, {int? ts, int unread = 0, bool pinned = false, NotifyMode mode = NotifyMode.all, int? mutedUntil, String? preview}) => ConversationSummary(
      key: ConvKey.dm(keyOf(i)),
      kind: ConvKind.dm,
      radioId: radio,
      title: 'Person $i',
      lastPreview: preview ?? 'hello $i',
      lastTsMs: ts,
      unread: unread,
      pinned: pinned,
      notifyMode: mode,
      mutedUntilMs: mutedUntil,
    );

Contact person(int i, {ContactType type = ContactType.companion}) => Contact(radioId: radio, publicKey: keyOf(i), type: type, name: 'Person $i');

List<ConversationRow> build({
  List<ConversationSummary> summaries = const [],
  List<Channel> channels = const [],
  List<Contact> contacts = const [],
  Map<String, LastMessageInfo> last = const {},
  Map<String, String> drafts = const {},
  Set<String> failed = const {},
  Set<String> mentions = const {},
  Map<String, String> fallback = const {},
}) =>
    buildConversationRows(
        summaries: summaries,
        channels: channels,
        contacts: contacts,
        lastMessages: last,
        drafts: drafts,
        nowMs: now,
        failedUnseen: failed,
        mentionUnread: mentions,
        previewFallback: fallback);

void main() {
  test('pinned first, then newest first, ties broken by title so the order never shuffles', () {
    final rows = build(summaries: [
      dm(1, ts: 100),
      dm(2, ts: 300),
      dm(3, ts: 200, pinned: true),
      dm(4, ts: 300),
    ], contacts: [for (var i = 1; i <= 4; i++) person(i)]);
    expect(rows.map((r) => r.title), ['Person 3', 'Person 2', 'Person 4', 'Person 1']);
  });

  test('the wardrive (System) channel is not a chat: it is left out of the list (it is in Tools)', () {
    final ch = const Channel(id: 9, radioId: radio, slot: 0, name: '#wardriving', kind: ChannelKind.system);
    final sys = ConversationSummary(key: 'c:9', kind: ConvKind.channel, radioId: radio, title: '#wardriving', lastTsMs: 999, lastPreview: 'ping', isSystem: true);
    final rows = build(summaries: [sys, dm(1, ts: 5)], channels: [ch], contacts: [person(1)]);
    expect(rows.map((r) => r.title), ['Person 1']);
  });

  test('people, channels and rooms are ONE list, newest first', () {
    final ch = const Channel(id: 3, radioId: radio, slot: 1, name: 'Ohio', kind: ChannelKind.public);
    final rows = build(
      summaries: [
        dm(1, ts: 10),
        ConversationSummary(key: 'c:3', kind: ConvKind.channel, radioId: radio, title: 'Ohio', lastTsMs: 30, lastPreview: 'net'),
        ConversationSummary(key: ConvKey.room(keyOf(5)), kind: ConvKind.room, radioId: radio, title: 'Room', lastTsMs: 20, lastPreview: 'hi'),
      ],
      channels: [ch],
      contacts: [person(1), person(5, type: ContactType.room)],
    );
    expect(rows.map((r) => r.title), ['Ohio', 'Person 5', 'Person 1']);
  });

  test('joined channels are listed even with no messages; empty DMs are not', () {
    final ch = const Channel(id: 3, radioId: radio, slot: 1, name: 'Ohio', kind: ChannelKind.hashtag);
    final empty = ConversationSummary(key: ConvKey.dm(keyOf(7)), kind: ConvKind.dm, radioId: radio, title: 'Nobody');
    final rows = build(summaries: [empty], channels: [ch]);
    expect(rows.map((r) => r.title), ['Ohio']);
    expect(rows.single.kind, RowKind.hashtagChannel);
    expect(rows.single.hasHistory, isFalse);
  });

  test('a channel that only lives on the phone is flagged off-radio', () {
    final ch = const Channel(id: 3, radioId: radio, name: 'Old', kind: ChannelKind.private);
    expect(build(channels: [ch]).single.offRadio, isTrue);
  });

  test('a MeshTrack message as the last one reads as words, not wire text (sim tour)', () {
    final rows = build(summaries: [dm(1, ts: 50, preview: 'MT1 @86GV429W+H34 s40 c46')], contacts: [person(1)]);
    expect(rows.single.preview, 'Shared their position (MeshTrack)');
  });

  test('a draft lists a conversation that has no messages yet, but is not shown as the preview (MeshCore One)', () {
    final key = ConvKey.dm(keyOf(2));
    final rows = build(summaries: [dm(1, ts: 50)], contacts: [person(1), person(2)], drafts: {key: ' are you still there ', ConvKey.dm(keyOf(1)): 'typing'});
    expect(rows.map((r) => r.key), contains(key));
    final d = rows.firstWhere((r) => r.key == key);
    expect(d.hasDraft, isTrue);
    expect(d.preview, '', reason: 'no messages yet: the row says "No messages yet"');
    expect(d.title, 'Person 2');
    expect(rows.firstWhere((r) => r.title == 'Person 1').preview, 'hello 1', reason: 'the last message, not the draft');
  });

  test('the red disc and the "@" disc come from the store\'s sets', () {
    final k1 = ConvKey.dm(keyOf(1)), k2 = ConvKey.dm(keyOf(2));
    final rows = build(summaries: [dm(1, ts: 1), dm(2, ts: 2)], contacts: [person(1), person(2)], failed: {k1}, mentions: {k2});
    expect(rows.firstWhere((r) => r.key == k1).failedUnseen, isTrue);
    expect(rows.firstWhere((r) => r.key == k1).mentionUnread, isFalse);
    expect(rows.firstWhere((r) => r.key == k2).mentionUnread, isTrue);
    expect(rows.firstWhere((r) => r.key == k2).failedUnseen, isFalse);
  });

  test('an own sent reaction is skipped in the preview: the message before it shows', () {
    final k = ConvKey.dm(keyOf(1));
    final rows = build(summaries: [dm(1, ts: 1, preview: '👍\nzd3bpqv3')], contacts: [person(1)], fallback: {k: 'see you at 8'});
    expect(rows.single.preview, 'see you at 8');
  });

  test('channel rows have no sender prefix (MeshCore One)', () {
    final ch = const Channel(id: 3, radioId: radio, slot: 1, name: 'Ohio', kind: ChannelKind.public);
    final rows = build(
      summaries: [ConversationSummary(key: 'c:3', kind: ConvKind.channel, radioId: radio, title: 'Ohio', lastTsMs: 10, lastPreview: 'net at 8')],
      channels: [ch],
      last: {'c:3': const LastMessageInfo(direction: Direction.incoming, state: MessageState.received, senderName: 'Dave')},
    );
    expect(rows.single.preview, 'net at 8');
  });

  group('filter', () {
    final ch = const Channel(id: 3, radioId: radio, slot: 1, name: 'Ohio', kind: ChannelKind.public);
    List<ConversationRow> rows() => build(
          summaries: [
            dm(1, ts: 1, unread: 2),
            dm(2, ts: 2, unread: 3, mode: NotifyMode.muted),
            ConversationSummary(key: 'c:3', kind: ConvKind.channel, radioId: radio, title: 'Ohio', lastTsMs: 3, lastPreview: 'x'),
            ConversationSummary(key: ConvKey.room(keyOf(5)), kind: ConvKind.room, radioId: radio, title: 'Room', lastTsMs: 4, lastPreview: 'hi', unread: 1),
          ],
          channels: [ch],
          contacts: [person(1), person(2), person(5, type: ContactType.room)],
        );
    List<String> under(ChatFilter f) => [for (final r in rows()) if (r.shownUnder(f)) r.title];

    test('All shows everything', () => expect(under(ChatFilter.all).length, 4));
    test('Unread leaves muted chats out', () => expect(under(ChatFilter.unread), ['Person 5', 'Person 1']));
    test('DMs, Channels, Rooms', () {
      expect(under(ChatFilter.dms), ['Person 2', 'Person 1']);
      expect(under(ChatFilter.channels), ['Ohio']);
      expect(under(ChatFilter.rooms), ['Person 5']);
    });
  });

  test('the unread count is loud for All, quiet when muted or mentions only', () {
    final rows = build(summaries: [dm(1, ts: 1, unread: 1), dm(2, ts: 2, unread: 1, mode: NotifyMode.muted), dm(3, ts: 3, unread: 1, mode: NotifyMode.mentionsOnly)],
        contacts: [person(1), person(2), person(3)]);
    expect(rows.firstWhere((r) => r.title == 'Person 1').loudUnread, isTrue);
    expect(rows.firstWhere((r) => r.title == 'Person 2').loudUnread, isFalse);
    expect(rows.firstWhere((r) => r.title == 'Person 3').loudUnread, isFalse);
    expect(rows.firstWhere((r) => r.title == 'Person 3').mentionsOnly, isTrue);
  });

  test('contact types pick the avatar kind; a repeater is not a chat', () {
    final rows = build(
      summaries: [
        for (var i = 1; i <= 4; i++) dm(i, ts: i),
        ConversationSummary(key: ConvKey.room(keyOf(5)), kind: ConvKind.room, radioId: radio, title: 'Room', lastTsMs: 9, lastPreview: 'hi'),
      ],
      contacts: [person(1), person(2, type: ContactType.repeater), person(3, type: ContactType.sensor), person(4, type: ContactType.room), person(5, type: ContactType.room)],
    );
    RowKind k(String t) => rows.firstWhere((r) => r.title == t).kind;
    expect(k('Person 1'), RowKind.person);
    expect(rows.map((r) => r.title), isNot(contains('Person 2')), reason: 'its commands and answers live on its own page');
    expect(k('Person 3'), RowKind.sensor);
    expect(k('Person 4'), RowKind.room);
  });

  group('tab badge', () {
    test('sums unread MESSAGES, not conversations', () {
      final rows = build(summaries: [dm(1, ts: 1, unread: 3), dm(2, ts: 2, unread: 4)], contacts: [person(1), person(2)]);
      expect(unreadMessageTotal(rows), 7);
    });
    test('muted conversations are excluded, a mute that has run out counts again', () {
      final rows = build(
        summaries: [
          dm(1, ts: 1, unread: 3, mode: NotifyMode.muted), // until I unmute
          dm(2, ts: 2, unread: 4, mode: NotifyMode.muted, mutedUntil: now + 60000), // still muted
          dm(3, ts: 3, unread: 5, mode: NotifyMode.muted, mutedUntil: now - 1), // expired
          dm(4, ts: 4, unread: 1),
        ],
        contacts: [for (var i = 1; i <= 4; i++) person(i)],
      );
      expect(rows.firstWhere((r) => r.title == 'Person 1').muted, isTrue);
      expect(rows.firstWhere((r) => r.title == 'Person 3').muted, isFalse);
      expect(unreadMessageTotal(rows), 6);
    });
    test('wardrive (System) unread never counts', () {
      final ch = const Channel(id: 9, radioId: radio, slot: 0, name: '#wardriving', kind: ChannelKind.system);
      final sys = ConversationSummary(key: 'c:9', kind: ConvKind.channel, radioId: radio, title: '#wardriving', lastTsMs: 1, unread: 40, isSystem: true);
      expect(unreadMessageTotal(build(summaries: [sys], channels: [ch])), 0);
    });
  });

  test('500 rows: ordered, unique keys, computed quickly', () {
    final summaries = [
      for (var i = 0; i < 400; i++) dm(i, ts: 1000 + (i * 37) % 997, unread: i % 5, pinned: i % 50 == 0),
      for (var i = 0; i < 100; i++)
        ConversationSummary(key: 'c:$i', kind: ConvKind.channel, radioId: radio, title: 'Chan $i', lastTsMs: 2000 + i, lastPreview: 'm', unread: 1),
    ];
    final channels = [for (var i = 0; i < 100; i++) Channel(id: i, radioId: radio, slot: i % 8, name: 'Chan $i', kind: ChannelKind.private)];
    final sw = Stopwatch()..start();
    final rows = build(summaries: summaries, channels: channels, contacts: [for (var i = 0; i < 400; i++) person(i)]);
    sw.stop();
    expect(rows.length, 500);
    expect(rows.map((r) => r.key).toSet().length, 500);
    final pinnedCount = rows.where((r) => r.pinned).length;
    expect(pinnedCount, 8);
    expect(rows.take(pinnedCount).every((r) => r.pinned), isTrue, reason: 'pinned rows lead');
    for (var i = pinnedCount; i < rows.length - 1; i++) {
      expect((rows[i].lastTsMs ?? 0) >= (rows[i + 1].lastTsMs ?? 0), isTrue, reason: 'row $i is not older than the next');
    }
    expect(sw.elapsedMilliseconds, lessThan(500));
  });
}
