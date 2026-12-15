// Delivery status of an own message, as MeshCore One draws it (messaging plan r2, D10 and 4.3). Pure Dart.
//
// Icons only, inside the bubble footer beside the time; the words below are the ONE vocabulary, read by VoiceOver and
// TalkBack and used in Details, the watch and notifications:
//
//   state                          direct message / room       channel
//   waiting or sending             spinner, "Sending"          spinner, "Sending"
//   sent, no confirmation yet      spinner, "Sending"          tick, "Sent" (the end state of a channel message)
//   a later try                    spinner + "n/m",            n/a
//                                  "Retrying n of m"
//   confirmed                      tick, "Delivered"           n/a (channels have no receipts)
//   failed                         red bubble + retry icon,    red bubble + retry icon, "Failed"
//                                  "Failed"
//   heard by repeaters             n/a                         repeat chip with the count, "Heard by n repeaters"
//
// "n/m": n is the try now running, m is every try the message gets (4 + 4 reads "2/8" on the second try).
// "Send again" is the one name for the action wherever a word is needed.
import 'models.dart';

enum StatusIcon { spinner, tick, failed }

/// The words (one table for the whole app).
abstract final class StatusWords {
  static const String sending = 'Sending';
  static const String sent = 'Sent';
  static const String delivered = 'Delivered';
  static const String failed = 'Failed';
  static const String sendAgain = 'Send again';
  static const String cancelSending = 'Cancel sending';
  static String retrying(int n, int m) => 'Retrying $n of $m';
  static String heardBy(int n) => n == 1 ? 'Heard by 1 repeater' : 'Heard by $n repeaters';
}

class BubbleStatus {
  final StatusIcon icon;

  /// The try now running and every try allowed, shown as "n/m" beside the spinner from the second try on. Null otherwise.
  final int? tryNow;
  final int? tryCount;

  /// Channel only: how many repeaters were heard relaying it (0 = no chip).
  final int repeats;

  /// A direct message or room post their radio confirmed (the tick means Delivered, not Sent).
  final bool delivered;

  const BubbleStatus(this.icon, {this.tryNow, this.tryCount, this.repeats = 0, this.delivered = false});

  bool get failed => icon == StatusIcon.failed;
  bool get inProgress => icon == StatusIcon.spinner;

  /// "2/8", or null when no try count is shown.
  String? get tryLabel => tryNow == null || tryCount == null ? null : '$tryNow/$tryCount';

  /// The words for VoiceOver / TalkBack, Details, the watch and notifications.
  String get word => switch (icon) {
        StatusIcon.spinner => tryLabel != null ? StatusWords.retrying(tryNow!, tryCount!) : StatusWords.sending,
        StatusIcon.tick => delivered ? StatusWords.delivered : (repeats > 0 ? '${StatusWords.sent}. ${StatusWords.heardBy(repeats)}' : StatusWords.sent),
        StatusIcon.failed => StatusWords.failed,
      };

  @override
  bool operator ==(Object other) =>
      other is BubbleStatus && other.icon == icon && other.tryNow == tryNow && other.tryCount == tryCount && other.repeats == repeats && other.delivered == delivered;

  @override
  int get hashCode => Object.hash(icon, tryNow, tryCount, repeats, delivered);

  @override
  String toString() => 'BubbleStatus($word)';
}

/// The status of own message [m]. [tryCount] is how many tries it gets (OutboxEntry.maxAttempts; null when unknown, then no
/// "n/m" is shown). Null for a received message.
BubbleStatus? bubbleStatus(ChatMessage m, {int? tryCount}) {
  if (!m.isOutgoing) return null;
  final channel = m.convKind == ConvKind.channel;
  switch (m.state) {
    case MessageState.queued:
    case MessageState.sending:
    case MessageState.sent:
    case MessageState.retrying:
      if (channel) {
        if (m.state == MessageState.sent) return BubbleStatus(StatusIcon.tick, repeats: m.repeatsHeard);
        return const BubbleStatus(StatusIcon.spinner);
      }
      // The try now running: a retrying message is between tries, so the next one is attempt + 1.
      final now = m.state == MessageState.retrying ? m.attempt + 1 : m.attempt;
      if (tryCount != null && now >= 2) return BubbleStatus(StatusIcon.spinner, tryNow: now > tryCount ? tryCount : now, tryCount: tryCount);
      return const BubbleStatus(StatusIcon.spinner);
    case MessageState.heard:
      if (channel) return BubbleStatus(StatusIcon.tick, repeats: m.repeatsHeard);
      return const BubbleStatus(StatusIcon.spinner);
    case MessageState.acked:
      if (channel) return BubbleStatus(StatusIcon.tick, repeats: m.repeatsHeard);
      return const BubbleStatus(StatusIcon.tick, delivered: true);
    case MessageState.likelyDelivered:
      // Removed in build 77; an old backup row is shown as what was proved.
      if (channel) return BubbleStatus(StatusIcon.tick, repeats: m.repeatsHeard);
      return const BubbleStatus(StatusIcon.failed);
    case MessageState.failed:
      return const BubbleStatus(StatusIcon.failed);
    case MessageState.received:
      return null;
  }
}

/// The one word for [m]'s status (Details, the watch, notifications). Empty for a received message.
String statusWord(ChatMessage m, {int? tryCount}) => bubbleStatus(m, tryCount: tryCount)?.word ?? '';
