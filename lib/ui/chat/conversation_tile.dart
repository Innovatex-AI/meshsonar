// The Chats list row, as MeshCore One's ConversationRow (messaging plan r2, 4.1 rules 5 to 8):
//
//   * a 44 pt avatar, 12 pt gap, two lines;
//   * line 1: the name (headline, one line), the mute mark (bell-slash when muted, "@" for mentions only), the time
//     (today: the time; "Yesterday"; older: short month and day);
//   * line 2: the last message text (subhead, grey, one line; "No messages yet" when empty), then the red disc for a
//     failed send not seen yet, the "@" disc for an unread mention, and the unread count (orange when notifications are
//     All, grey when muted or mentions only);
//   * a room's second line is its login state: "Logged in" or "Tap to log in";
//   * no delivery words, no type badge, no pin mark; the divider is inset to the text (72 pt).
// Pure painting: [ConversationRow] (lib/chat/conversation_row.dart) decides what it shows.
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;

import '../../chat/conversation_row.dart';
import '../../core/time_format.dart' as tf;
import '../design/app_symbols.dart';
import '../design/app_type.dart';
import '../design/avatar_style.dart';
import '../design/tokens.dart';
import 'message_format.dart' show dayOf, timeLabel;

const double kAvatarSize = 44;
const double kRowMinHeight = 64;

/// Left inset of the hairline between rows (MeshCore One: 72).
const double kRowDividerInset = 72;

String _initials(ConversationRow r) {
  final name = r.title.replaceAll('#', '').trim();
  if (name.isEmpty) return '?';
  final words = name.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  String first(String w) => w.characters.first.toUpperCase();
  if (r.kind == RowKind.person && words.length > 1) return first(words.first) + first(words.last);
  return first(words.first);
}

/// The row's time (MeshCore One ConversationTimestamp): the time today, "Yesterday", else short month and day.
String rowStamp(BuildContext context, int? ms, {DateTime? now}) {
  if (ms == null) return '';
  final n = now ?? DateTime.now();
  final diff = dayOf(n.millisecondsSinceEpoch).difference(dayOf(ms)).inDays;
  if (diff <= 0) return timeLabel(context, ms);
  if (diff == 1) return 'Yesterday';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final w = tf.wallClock(DateTime.fromMillisecondsSinceEpoch(ms));
  return '${months[w.month - 1]} ${w.day}';
}

/// A conversation's avatar: a person's initials on their colour; a channel in orange with a globe (Public), "#" or a lock;
/// a room with a door (MeshCore One ContactAvatar, ChannelAvatar, RoomConversationRow).
class ConversationAvatar extends StatelessWidget {
  final ConversationRow row;
  final double size;
  const ConversationAvatar({super.key, required this.row, this.size = kAvatarSize});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final AppSymbol? symbol = switch (row.kind) {
      RowKind.publicChannel => AppSymbols.globe,
      RowKind.hashtagChannel => AppSymbols.numberSign,
      RowKind.privateChannel => AppSymbols.lockFill,
      RowKind.room => AppSymbols.door,
      RowKind.repeater => AppSymbols.antenna,
      RowKind.sensor => AppSymbols.thermometer,
      RowKind.system => AppSymbols.waveform,
      RowKind.person => null,
    };
    final style = avatarStyle(row.avatarSeed, c);
    final fill = row.isChannel ? c.bubbleOut : (symbol != null ? c.surfaceHigh : style.fill);
    final ink = row.isChannel ? c.bubbleOutText : (symbol != null ? c.accent : style.initials);
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
        child: symbol != null
            ? AppSymbolIcon(symbol, size: size * 0.48, color: ink, scaleWithText: false)
            : Text(
                _initials(row),
                maxLines: 1,
                textScaler: TextScaler.noScaling,
                style: TextStyle(color: ink, fontSize: size * 0.38, fontWeight: FontWeight.w600),
              ),
      ),
    );
  }
}

/// What line 2 says when a chat has no text yet.
String emptyPreview(ConversationRow r) {
  if (r.offRadio && !r.hasHistory) return 'Not on your radio right now';
  return 'No messages yet';
}

/// The screen-reader label of a row.
String rowSemantics(ConversationRow r, String stamp, {String? roomState, bool showPreview = true}) {
  final b = StringBuffer(r.title);
  if (r.isRoom) b.write(', room');
  if (r.unread > 0) b.write(', ${r.unread} unread');
  if (r.mentionUnread) b.write(', you were mentioned');
  if (r.failedUnseen) b.write(', a message failed');
  if (r.pinned) b.write(', pinned');
  if (r.muted) b.write(', muted');
  if (r.mentionsOnly) b.write(', mentions only');
  if (r.offRadio) b.write(', not on the radio');
  if (stamp.isNotEmpty) b.write(', $stamp');
  b.write('. ');
  if (roomState != null) {
    b.write(roomState);
  } else if (showPreview) {
    b.write(r.preview.isEmpty ? emptyPreview(r) : r.preview);
  }
  return b.toString();
}

class ConversationTile extends StatefulWidget {
  final ConversationRow row;
  final String stamp;
  final VoidCallback? onTap;
  final bool selected;

  /// Extra screen-reader actions (Read, Pin, Mute, Delete).
  final Map<CustomSemanticsAction, VoidCallback> actions;

  /// Settings > Messages > Show chat previews: off hides the last message text.
  final bool showPreview;

  /// A room's login state for line 2 ("Logged in" / "Tap to log in"); null for other chats.
  final bool? roomLoggedIn;
  const ConversationTile({
    super.key,
    required this.row,
    required this.stamp,
    this.onTap,
    this.selected = false,
    this.actions = const {},
    this.showPreview = true,
    this.roomLoggedIn,
  });

  @override
  State<ConversationTile> createState() => _ConversationTileState();
}

class _ConversationTileState extends State<ConversationTile> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final r = widget.row;
    final c = AppColors.of(context);
    final titleStyle = AppType.headline.copyWith(color: c.textPrimary);
    final subStyle = AppType.subhead.copyWith(color: c.textMuted);
    final stampStyle = AppType.subhead.copyWith(color: c.textMuted, fontFeatures: AppType.tabular);
    final stampBelow = MediaQuery.textScalerOf(context).scale(17) > 17 * 1.5;
    final room = r.isRoom && widget.roomLoggedIn != null;
    final roomState = room ? (widget.roomLoggedIn! ? 'Logged in' : 'Tap to log in') : null;

    final Widget line2;
    if (room) {
      line2 = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.roomLoggedIn!) ...[
            AppSymbolIcon(AppSymbols.checkmarkCircleFill, size: 14, color: c.ok, scaleWithText: false),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              roomState!,
              key: Key('room-state-${r.key}'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: subStyle.copyWith(color: widget.roomLoggedIn! ? c.ok : c.textMuted),
            ),
          ),
        ],
      );
    } else {
      final text = !widget.showPreview ? '' : (r.preview.isEmpty ? emptyPreview(r) : r.preview);
      line2 = Text(
        text,
        key: Key('preview-${r.key}'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: r.offRadio && r.preview.isEmpty ? subStyle.copyWith(color: c.warning) : subStyle,
      );
    }

    final marks = <Widget>[
      if (r.failedUnseen) _FailedDisc(key: Key('failed-disc-${r.key}')),
      if (r.mentionUnread) _MentionDisc(key: Key('mention-disc-${r.key}')),
      if (r.unread > 0) _UnreadCount(count: r.unread, loud: r.loudUnread),
    ];

    return Semantics(
      container: true,
      button: true,
      selected: widget.selected,
      label: rowSemantics(r, widget.stamp, roomState: roomState, showPreview: widget.showPreview),
      onTap: widget.onTap,
      customSemanticsActions: widget.actions,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onTapDown: (_) => setState(() => _down = true),
          onTapUp: (_) => setState(() => _down = false),
          onTapCancel: () => setState(() => _down = false),
          child: Container(
            color: widget.selected ? c.accent.withValues(alpha: 0.14) : (_down ? c.textMuted.withValues(alpha: 0.14) : Colors.transparent),
            constraints: const BoxConstraints(minHeight: kRowMinHeight),
            padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin, vertical: 10),
            child: Row(
              children: [
                ConversationAvatar(row: r),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          // The name and its marks take what is left; the time always sits at the right edge.
                          Expanded(
                            child: Row(
                              children: [
                                Flexible(
                                  child: Text(r.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: titleStyle),
                                ),
                                if (r.muted) ...[
                                  const SizedBox(width: 4),
                                  AppSymbolIcon(AppSymbols.bellSlash, key: Key('muted-${r.key}'), size: 13, color: c.textMuted, scaleWithText: false),
                                ] else if (r.mentionsOnly) ...[
                                  const SizedBox(width: 4),
                                  Text(
                                    '@',
                                    key: Key('mentions-only-${r.key}'),
                                    style: AppType.footnote.copyWith(color: c.textMuted, fontWeight: FontWeight.w700),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (!stampBelow) ...[const SizedBox(width: Gap.s), Text(widget.stamp, maxLines: 1, style: stampStyle)],
                        ],
                      ),
                      // Large text: the time goes under the name, as Messages does, instead of squeezing it.
                      if (stampBelow) Text(widget.stamp, maxLines: 1, overflow: TextOverflow.ellipsis, style: stampStyle),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Expanded(child: line2),
                          if (marks.isNotEmpty) ...[
                            const SizedBox(width: Gap.s),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [for (final m in marks) Padding(padding: const EdgeInsets.only(left: 4), child: m)],
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The red 18 pt disc with a retry arrow: the chat has a failed send not seen yet (MeshCore One FailedSendIndicator).
class _FailedDisc extends StatelessWidget {
  const _FailedDisc({super.key});
  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Container(
      width: 18,
      height: 18,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: c.danger, shape: BoxShape.circle),
      child: const AppSymbolIcon(AppSymbols.arrowClockwise, size: 11, color: Colors.white, scaleWithText: false),
    );
  }
}

/// The "@" disc: an unread message mentions you.
class _MentionDisc extends StatelessWidget {
  const _MentionDisc({super.key});
  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Container(
      width: 20,
      height: 20,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: c.accent, shape: BoxShape.circle),
      child: Text(
        '@',
        textScaler: TextScaler.noScaling,
        style: AppType.caption.copyWith(color: c.onAccent, fontWeight: FontWeight.w700),
      ),
    );
  }
}

/// The unread count capsule (no cap on the row, as MeshCore One): orange for All, grey when muted or mentions only.
class _UnreadCount extends StatelessWidget {
  final int count;
  final bool loud;
  const _UnreadCount({required this.count, required this.loud});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Container(
      key: const Key('unread-pill'),
      constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(color: loud ? c.bubbleOut : c.textMuted.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(10)),
      child: Text(
        '$count',
        maxLines: 1,
        textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5),
        style: AppType.num(13).copyWith(color: Colors.white),
      ),
    );
  }
}

/// Hairline between rows, inset to the text column.
class RowDivider extends StatelessWidget {
  const RowDivider({super.key});
  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: kRowDividerInset),
      child: SizedBox(height: 0.5, child: ColoredBox(color: c.outline.withValues(alpha: 0.35))),
    );
  }
}
