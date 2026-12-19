// The time a bubble shows (messaging plan r2, D7; MeshCore One SyncCoordinator.correctTimestampIfNeeded): the sender's
// time, unless it is more than 5 minutes ahead of the receive time or more than 6 months (180 days) behind it; then the
// receive time with the adjusted mark. Own messages show the phone's time. Day lines and runs follow the shown time.
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/bubble_grouping.dart';
import 'package:meshsonar/chat/message_time.dart';
import 'package:meshsonar/chat/models.dart';

final received = DateTime(2026, 12, 14, 20).millisecondsSinceEpoch;

ChatMessage msg(String id, {required int senderMs, int? localMs, bool out = false, String sender = 'Ann'}) => ChatMessage(
      id: id,
      radioId: 'r',
      convKind: ConvKind.channel,
      convKey: 'c:1',
      direction: out ? Direction.outgoing : Direction.incoming,
      senderName: out ? 'Me' : sender,
      tsSender: senderMs ~/ 1000,
      tsLocalMs: localMs ?? received,
      text: id,
      state: out ? MessageState.sent : MessageState.received,
      dedupeKey: id,
    );

void main() {
  const s = 1000, m = 60 * s, d = 86400 * s;

  test('a sender time within the window is shown as it is', () {
    final t = correctedSenderTime((received - 2 * m) ~/ 1000, received);
    expect(t.adjusted, isFalse);
    expect(t.ms, received - 2 * m);
  });

  test('edges: 4 min 59 s ahead is kept, 5 min 1 s ahead is adjusted', () {
    expect(correctedSenderTime((received + 4 * m + 59 * s) ~/ 1000, received).adjusted, isFalse);
    final ahead = correctedSenderTime((received + 5 * m + 1 * s) ~/ 1000, received);
    expect(ahead.adjusted, isTrue);
    expect(ahead.ms, received);
  });

  test('edges: 179 days behind is kept, 181 days behind is adjusted, timestamp 0 is adjusted', () {
    expect(correctedSenderTime((received - 179 * d) ~/ 1000, received).adjusted, isFalse);
    expect(correctedSenderTime((received - 181 * d) ~/ 1000, received).adjusted, isTrue);
    final zero = correctedSenderTime(0, received);
    expect(zero.adjusted, isTrue);
    expect(zero.ms, received);
  });

  test('own messages always show the phone\'s time', () {
    final t = messageTime(msg('a', senderMs: received + 3 * d, localMs: received - m, out: true));
    expect(t.adjusted, isFalse);
    expect(t.ms, received - m);
  });

  test('a backlog of three sent 10 minutes apart and received together shows three times, in one receive block', () {
    final at = received;
    final list = [
      msg('c', senderMs: at - 10 * m, localMs: at + 2),
      msg('b', senderMs: at - 20 * m, localMs: at + 1),
      msg('a', senderMs: at - 30 * m, localMs: at),
    ];
    final slots = groupMessages(list, showSenders: true);
    expect(slots.map((x) => x.timeMs), [at - 10 * m, at - 20 * m, at - 30 * m]);
    expect(slots.map((x) => x.timeAdjusted), [false, false, false]);
    expect(slots.map((x) => x.joinsOlder), [false, false, false], reason: 'runs are 300 s of sender time: 10 minutes apart are separate runs');
  });

  test('runs and day lines use the shown time: a day line across midnight in the phone\'s zone', () {
    final midnight = DateTime(2026, 12, 15).millisecondsSinceEpoch;
    final list = [
      msg('b', senderMs: midnight + 2 * m, localMs: midnight + 3 * m),
      msg('a', senderMs: midnight - 2 * m, localMs: midnight + 3 * m - 1),
    ];
    final slots = groupMessages(list, showSenders: true);
    expect(slots[0].dayAbove, isTrue, reason: 'the sender\'s day changed although both arrived after midnight');
    expect(slots[0].joinsOlder, isFalse);
  });

  test('a clearly wrong clock is marked adjusted in the grouping', () {
    final slots = groupMessages([msg('a', senderMs: received - 400 * d)], showSenders: true);
    expect(slots.single.timeAdjusted, isTrue);
    expect(slots.single.timeMs, received);
  });
}
