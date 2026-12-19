// Grouping of a thread into runs of bubbles, as MeshCore One (messaging plan r2, 4.2 rules 3, 4, 8). Pure Dart.
//
// * A run is consecutive messages from the same sender (all your own messages count as one sender) whose shown times
//   (lib/chat/message_time.dart) are at most [runGap] (300 seconds) apart, on the same day.
// * Spacing above a bubble: 14 pt when the side changes, 8 pt when a new run starts, 2 pt inside a run.
// * In channels and rooms the sender's name sits above the first bubble of an incoming run and a 28 pt avatar beside the
//   last; never on your own bubbles, never in a direct message.
// * A centred line with the full date sits where the shown day changes.
import 'message_time.dart';
import 'models.dart';

const Duration runGap = Duration(seconds: 300);

/// Space above a bubble.
const double gapSideChange = 14;
const double gapNewRun = 8;
const double gapInRun = 2;

class BubbleSlot {
  final ChatMessage message;

  /// The time the bubble shows (sender time, corrected; your own: the phone's time).
  final int timeMs;

  /// The sender's clock was replaced by the receive time (the bubble shows the adjusted icon).
  final bool timeAdjusted;

  /// Same sender as the next OLDER message within [runGap] (this bubble continues a run upward).
  final bool joinsOlder;

  /// Same sender as the next NEWER message within [runGap].
  final bool joinsNewer;

  /// A day line (the full date) is drawn above this bubble.
  final bool dayAbove;

  /// Sender name above this bubble (first of an incoming run, channels and rooms only).
  final bool showSender;

  /// Space above the bubble ([gapSideChange], [gapNewRun] or [gapInRun]; 0 for the oldest loaded).
  final double gapAbove;

  const BubbleSlot({
    required this.message,
    int? timeMs,
    this.timeAdjusted = false,
    required this.joinsOlder,
    required this.joinsNewer,
    this.dayAbove = false,
    required this.showSender,
    this.gapAbove = 0,
  }) : timeMs = timeMs ?? 0;

  bool get firstOfRun => !joinsOlder;
  bool get lastOfRun => !joinsNewer;
}

bool sameLocalDay(int a, int b) {
  final x = DateTime.fromMillisecondsSinceEpoch(a), y = DateTime.fromMillisecondsSinceEpoch(b);
  return x.year == y.year && x.month == y.month && x.day == y.day;
}

bool _sameSender(ChatMessage a, ChatMessage b) {
  if (a.isOutgoing != b.isOutgoing) return false;
  if (a.isOutgoing) return true;
  return a.senderName == b.senderName && a.senderPrefix == b.senderPrefix;
}

bool _joins(ChatMessage older, int olderMs, ChatMessage newer, int newerMs) {
  if (!_sameSender(older, newer)) return false;
  if (!sameLocalDay(olderMs, newerMs)) return false;
  return (newerMs - olderMs).abs() <= runGap.inMilliseconds;
}

/// [newestFirst] is the thread as stored (index 0 = newest, ordered by receive time). The result has the same order.
List<BubbleSlot> groupMessages(List<ChatMessage> newestFirst, {required bool showSenders}) {
  final times = [for (final m in newestFirst) messageTime(m)];
  final out = <BubbleSlot>[];
  for (var i = 0; i < newestFirst.length; i++) {
    final m = newestFirst[i];
    final t = times[i].ms;
    final hasOlder = i + 1 < newestFirst.length;
    final older = hasOlder ? newestFirst[i + 1] : null;
    final olderMs = hasOlder ? times[i + 1].ms : 0;
    final newer = i > 0 ? newestFirst[i - 1] : null;
    final newerMs = i > 0 ? times[i - 1].ms : 0;
    final joinsOlder = older != null && _joins(older, olderMs, m, t);
    final joinsNewer = newer != null && _joins(m, t, newer, newerMs);
    final day = older == null || !sameLocalDay(olderMs, t);
    final gap = older == null ? 0.0 : (older.isOutgoing != m.isOutgoing ? gapSideChange : (joinsOlder ? gapInRun : gapNewRun));
    out.add(BubbleSlot(
      message: m,
      timeMs: t,
      timeAdjusted: times[i].adjusted,
      joinsOlder: joinsOlder,
      joinsNewer: joinsNewer,
      dayAbove: day,
      showSender: showSenders && !m.isOutgoing && !joinsOlder && m.senderName != null,
      gapAbove: day ? 0 : gap,
    ));
  }
  return out;
}
