// Which time a message shows (messaging plan r2, D7 and 4.2 rules 5 to 8). Pure Dart.
//
// As MeshCore One (SyncCoordinator.correctTimestampIfNeeded): a received message shows the SENDER's time from the packet,
// unless that clock is clearly wrong: more than 5 minutes ahead of the moment the phone received it, or more than 6 months
// (180 days) behind it. Then the receive time is shown instead and the message is marked "adjusted" (a small clock icon
// beside the time; Details show the original send time). Your own messages always show the phone's time.
//
// Nothing is stored: both values are on every row (ts_sender, ts_local_ms), so the rule is applied when a row is drawn and
// works for messages received before this build. The order of the thread is unchanged: by receive time.
import 'models.dart';

/// A sender clock more than this far AHEAD of the receive time is wrong.
const Duration senderClockFutureTolerance = Duration(minutes: 5);

/// A sender clock more than this far BEHIND the receive time is wrong (MeshCore One: 6 x 30 days).
const Duration senderClockPastTolerance = Duration(days: 180);

/// The time a bubble shows, in unix milliseconds, and whether the sender's clock was replaced by the receive time.
typedef MessageTime = ({int ms, bool adjusted});

/// The rule itself on raw values: [senderSecs] the sender's timestamp (unix seconds), [receivedMs] when the phone got it.
MessageTime correctedSenderTime(int senderSecs, int receivedMs) {
  final sender = senderSecs * 1000;
  if (sender > receivedMs + senderClockFutureTolerance.inMilliseconds || sender < receivedMs - senderClockPastTolerance.inMilliseconds) {
    return (ms: receivedMs, adjusted: true);
  }
  return (ms: sender, adjusted: false);
}

/// The time [m] shows: the phone's own time for a message you sent; the sender's time (or the receive time when their clock
/// is clearly wrong) for one you received.
MessageTime messageTime(ChatMessage m) => m.isOutgoing ? (ms: m.tsLocalMs, adjusted: false) : correctedSenderTime(m.tsSender, m.tsLocalMs);

/// Just the milliseconds of [messageTime].
int messageTimeMs(ChatMessage m) => messageTime(m).ms;
