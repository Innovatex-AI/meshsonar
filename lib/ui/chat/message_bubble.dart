// One message bubble, as MeshCore One draws it (messaging plan r2, 4.2 and 4.3), in MeshSonar's colours:
//
//   * radius 16 on every corner, no tail; text padding 10 across, 8 up and down;
//   * the bubble may grow until 40 pt is left free on the far side, inside 12 pt screen margins (560 pt cap for iPad);
//   * outgoing: signal orange with white text; incoming: the graphite surface; failed: the danger colour at 80%;
//   * every bubble carries its time in a small footer inside it: the sender's time (lib/chat/message_time.dart), with a
//     clock icon when the sender's clock was clearly wrong and the receive time is shown instead;
//   * own messages: the status icon beside the time (spinner, "n/m" on a later try, tick, or the retry arrow on a red
//     bubble), and on a channel the repeat chip with the number of repeaters heard;
//   * incoming in channels and rooms: the sender's name above the first bubble of a run and a 28 pt avatar beside the
//     last one; optional hop-count and hash-size chips (Settings > Messages, off by default);
//   * reactions that arrived: up to 3 pills under the bubble, then "+n"; tapping one does nothing;
//   * links, the coordinate buttons and the retry arrow take taps; a long-press opens the message sheet (the conversation
//     screen owns it); in channels and rooms a tap on somebody else's bubble, name or avatar does too ([onSender]).
//
// Performance: [MessageBubble.signature] names everything the bubble paints. The conversation keeps the last widget per
// message and hands the SAME instance back while the signature is unchanged, so a status change on one message rebuilds
// that bubble only.
import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:latlong2/latlong.dart' show LatLng;

import '../../chat/bubble_grouping.dart';
import '../../chat/delivery_state.dart';
import '../../chat/mesh_links.dart' show meshLinkLabel, withMeshLinkNames;
import '../../chat/models.dart';
import '../../chat/reactions.dart' show ReactionCount;
import '../../core/meshtrack/mt_wire.dart' show mtReadable;
import '../design/app_haptics.dart';
import '../design/app_symbols.dart';
import '../design/app_type.dart';
import '../design/avatar_style.dart';
import '../design/tokens.dart';
import '../map/layers/registry.dart' show kPlanLayerId;
import '../map/main_map_focus.dart';
import '../nodes/node_actions.dart' show sendToPlanner, shellControllerFor;
import '../shell/shell_controller.dart' show PlanNodeSeed, PlanRequest;
import 'message_format.dart';

/// Incoming avatar beside the last bubble of a run (channels and rooms).
const double kBubbleAvatar = 28;

/// Corner radius of every bubble.
const double kBubbleRadius = 16;

/// Space kept free on the far side of a bubble, and the screen margin.
const double kBubbleFarGap = 40;
const double kBubbleMargin = 12;

// ---------------------------------------------------------------------------------------------------- coordinates (J3)

/// A place a message names: decimal "lat, lon" (at least three decimals each, so "3.5, 4.2" is not one) or a `geo:` URI.
@immutable
class MessageCoordinate {
  final double lat, lon;
  const MessageCoordinate(this.lat, this.lon);

  LatLng get at => LatLng(lat, lon);

  @override
  bool operator ==(Object other) => other is MessageCoordinate && other.lat == lat && other.lon == lon;
  @override
  int get hashCode => Object.hash(lat, lon);
  @override
  String toString() => 'MessageCoordinate($lat, $lon)';
}

final RegExp _geoUri = RegExp(r'geo:(-?\d{1,2}(?:\.\d+)?),(-?\d{1,3}(?:\.\d+)?)', caseSensitive: false);
final RegExp _decimalPair = RegExp(r'(?<![\w.])(-?\d{1,2}\.\d{3,10})\s*[,;]\s*(-?\d{1,3}\.\d{3,10})(?!\.?\d)');

/// The first usable coordinate in [text], or null. Conservative: both numbers in range (lat within 90, lon within 180), not
/// (0, 0) or next to it (an unset position), and none at all when the text carries the "hidden position" mark (U+1F6AB, as
/// a node name does): the person asked for that place not to be shared, so it is never turned into a button.
MessageCoordinate? messageCoordinate(String text) {
  if (text.isEmpty || text.contains('\u{1F6AB}')) return null;
  final found = <(int, MessageCoordinate)>[];
  for (final m in _geoUri.allMatches(text)) {
    final c = _valid(double.tryParse(m.group(1)!), double.tryParse(m.group(2)!));
    if (c != null) found.add((m.start, c));
  }
  for (final m in _decimalPair.allMatches(text)) {
    final c = _valid(double.tryParse(m.group(1)!), double.tryParse(m.group(2)!));
    if (c != null) found.add((m.start, c));
  }
  if (found.isEmpty) return null;
  found.sort((a, b) => a.$1.compareTo(b.$1));
  return found.first.$2;
}

MessageCoordinate? _valid(double? lat, double? lon) {
  if (lat == null || lon == null || !lat.isFinite || !lon.isFinite) return null;
  if (lat.abs() > 90 || lon.abs() > 180) return null;
  if (lat.abs() < 0.001 && lon.abs() < 0.001) return null;
  return MessageCoordinate(lat, lon);
}

/// "Open in Planner": the Plan tab with a pin at [c] (PlanRequest.point).
bool openCoordinateInPlanner(BuildContext context, MessageCoordinate c) =>
    sendToPlanner(context, PlanRequest.point(PlanNodeSeed(name: 'From chat', lat: c.lat, lon: c.lon, source: 'chat')));

/// "Open on map": the Drive tab's map looking at [c] with a target drawn there on the plan layer (Navigate from its sheet).
bool openCoordinateOnMap(BuildContext context, MessageCoordinate c) {
  final shell = shellControllerFor(context);
  if (shell == null) return false;
  Navigator.maybeOf(context, rootNavigator: true)?.popUntil((r) => r.isFirst);
  MainMapFocus.request(c.at, 15, showLayers: const {kPlanLayerId}, targets: [MapFocusTarget(id: 'chat-${c.lat},${c.lon}', at: c.at, label: 'From chat')]);
  shell.openDrive();
  return true;
}

/// The two buttons under a bubble whose text holds a coordinate. Keys: `coord-planner-<id>`, `coord-map-<id>`.
class _CoordinateChips extends StatelessWidget {
  final String messageId;
  final MessageCoordinate coordinate;
  final Color color;
  const _CoordinateChips({required this.messageId, required this.coordinate, required this.color});

  @override
  Widget build(BuildContext context) {
    Widget chip(Key key, AppSymbol symbol, String label, VoidCallback onTap) => Semantics(
          button: true,
          label: label,
          excludeSemantics: true,
          child: GestureDetector(
            key: key,
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: Hit.of(context)),
              child: Container(
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(border: Border.all(color: color.withValues(alpha: 0.6)), borderRadius: BorderRadius.circular(18)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  AppSymbolIcon(symbol, size: 16, color: color),
                  const SizedBox(width: 6),
                  Flexible(child: Text(label, style: AppType.footnote.copyWith(color: color, fontWeight: FontWeight.w600))),
                ]),
              ),
            ),
          ),
        );
    return Wrap(spacing: 8, runSpacing: 6, children: [
      chip(Key('coord-planner-$messageId'), AppSymbols.map, 'Open in Planner', () => openCoordinateInPlanner(context, coordinate)),
      chip(Key('coord-map-$messageId'), AppSymbols.location, 'Open on map', () => openCoordinateOnMap(context, coordinate)),
    ]);
  }
}

// ---------------------------------------------------------------------------------------------------- optional chips

/// The hop-count chip on an incoming channel or room message (Settings > Messages > Show hops, off by default, as
/// MeshCore One's path chip): "Direct" or "2 hops". Null for a direct message, your own, or when the radio did not say.
String? hopsChipText(ChatMessage m) {
  if (m.isOutgoing || m.convKind == ConvKind.dm) return null;
  final h = m.pathLen;
  if (h == null) return null;
  if (h == 0) return 'Direct';
  return h == 1 ? '1 hop' : '$h hops'; // copy-ok: opt-in Show hops chip (Settings > Chat options), as in MeshCore One
}

/// The path hash size chip ("2-byte"), when the message came through repeaters and the size is a MeshCore size (1 to 3).
String? hashSizeChipText(ChatMessage m) {
  if (m.isOutgoing || m.convKind == ConvKind.dm) return null;
  final h = m.pathLen, size = m.hashSize;
  if (h == null || h == 0 || size == null || size < 1 || size > 3) return null;
  return '$size-byte';
}

// ---------------------------------------------------------------------------------------------------- the bubble

class MessageBubble extends StatefulWidget {
  /// Counts `build` calls of bubbles (the performance test reads and resets it). Not used in production paths.
  static int debugBuilds = 0;

  final BubbleSlot slot;

  /// Own messages only: the status icon (null for a received message).
  final BubbleStatus? status;
  final String? selfName;

  /// The name to show for the sender (a nickname); null = the name in the message.
  final String? senderShown;

  /// A tap on the bubble, the sender's name or the avatar.
  final void Function(String id)? onSender;

  /// Channels and rooms: sender names and avatars on incoming runs.
  final bool avatars;

  /// The two optional chips of Settings > Messages.
  final bool showHops;
  final bool showHashSize;

  final bool highlighted;

  /// The day line above, when [BubbleSlot.dayAbove] (the full date).
  final String dayText;

  final void Function(String url)? onUrl;
  final void Function(String link)? onMeshLink;

  /// Long-press: the message sheet.
  final void Function(String id)? onLongPress;

  /// The retry arrow of a failed bubble.
  final void Function(String id)? onRetry;

  /// Details (a VoiceOver action; the sheet has it too).
  final void Function(String id)? onDetails;

  /// Emoji reactions others sent (lib/chat/reactions.dart), first-seen order.
  final List<ReactionCount> reactions;

  /// Drawn under the bubble on the same side (the link preview card).
  final Widget? below;

  /// A change of [below] that must redraw the bubble (the preview's state).
  final String belowSignature;

  const MessageBubble({
    super.key,
    required this.slot,
    this.status,
    this.selfName,
    this.senderShown,
    this.onSender,
    this.avatars = false,
    this.showHops = false,
    this.showHashSize = false,
    this.highlighted = false,
    this.dayText = '',
    this.onUrl,
    this.onMeshLink,
    this.onLongPress,
    this.onRetry,
    this.onDetails,
    this.reactions = const [],
    this.below,
    this.belowSignature = '',
  });

  /// A lone bubble (the System traffic list): no grouping, no footer status, no sheet.
  MessageBubble.single({super.key, required ChatMessage message, bool showSender = false})
      : slot = BubbleSlot(message: message, timeMs: message.tsLocalMs, joinsOlder: false, joinsNewer: false, showSender: showSender),
        status = null,
        selfName = null,
        senderShown = null,
        onSender = null,
        avatars = showSender,
        showHops = false,
        showHashSize = false,
        highlighted = false,
        dayText = '',
        onUrl = null,
        onMeshLink = null,
        onLongPress = null,
        onRetry = null,
        onDetails = null,
        reactions = const [],
        below = null,
        belowSignature = '';

  ChatMessage get message => slot.message;

  /// Everything that changes what this bubble paints.
  String get signature {
    final m = slot.message;
    final s = status;
    return [
      m.id, m.state.name, m.attempt, m.repeatsHeard, m.text.length, m.pathLen, m.hashSize, //
      slot.timeMs, slot.timeAdjusted, slot.joinsOlder, slot.joinsNewer, slot.dayAbove, slot.showSender, slot.gapAbove, //
      s?.icon.name, s?.tryNow, s?.tryCount, s?.repeats, s?.delivered, //
      avatars, showHops, showHashSize, highlighted, dayText, selfName, senderShown, onSender != null, onRetry != null, belowSignature, //
      for (final r in reactions) '${r.emoji}${r.count}',
    ].join('|');
  }

  @override
  State<MessageBubble> createState() => _MessageBubbleState();
}

class _MessageBubbleState extends State<MessageBubble> {
  final List<TapGestureRecognizer> _taps = [];

  @override
  void dispose() {
    for (final t in _taps) {
      t.dispose();
    }
    super.dispose();
  }

  List<InlineSpan> _spans(String text, Color link, Color mention, Color mentionMe) {
    for (final t in _taps) {
      t.dispose();
    }
    _taps.clear();
    final out = <InlineSpan>[];
    for (final p in splitMessage(text)) {
      switch (p.kind) {
        case PartKind.text:
          out.add(TextSpan(text: p.text));
        case PartKind.url:
        case PartKind.photo: // plan r2 D4: a received photo link is a plain link
        case PartKind.photoPrivate:
        case PartKind.meshLink:
          final r = TapGestureRecognizer()
            ..onTap = () {
              if (p.kind != PartKind.meshLink) {
                widget.onUrl?.call(p.text);
              } else {
                widget.onMeshLink?.call(p.text);
              }
            };
          _taps.add(r);
          out.add(TextSpan(text: p.kind == PartKind.meshLink ? meshLinkLabel(p.text) : p.text, style: TextStyle(color: link, decoration: TextDecoration.underline, decorationColor: link), recognizer: r));
        case PartKind.mention:
          final me = mentionsMe(p.text, widget.selfName);
          out.add(TextSpan(text: mentionLabel(p.text), style: TextStyle(fontWeight: FontWeight.w700, color: me ? mentionMe : mention)));
      }
    }
    return out;
  }

  String _spoken(String time) {
    final m = widget.message;
    final who = m.isOutgoing ? 'You' : (widget.senderShown ?? m.senderName ?? 'Message');
    final body = mtReadable(m.text) ?? withMeshLinkNames(m.text);
    final sb = StringBuffer('$who, $body, $time');
    if (widget.slot.timeAdjusted) sb.write(', time adjusted');
    final s = widget.status;
    if (s != null) sb.write(', ${s.word}');
    if (widget.reactions.isNotEmpty) sb.write(', reactions ${widget.reactions.map((r) => r.count > 1 ? '${r.emoji} ${r.count}' : r.emoji).join(' ')}');
    return sb.toString();
  }

  @override
  Widget build(BuildContext context) {
    MessageBubble.debugBuilds++;
    final w = widget;
    final s = w.slot;
    final m = s.message;
    final c = AppColors.of(context);
    final mine = m.isOutgoing;
    final failed = w.status?.failed ?? false;
    final bg = failed ? c.danger.withValues(alpha: 0.8) : (mine ? c.bubbleOut : c.surfaceHigh);
    final fg = (mine || failed) ? c.bubbleOutText : c.textPrimary;
    final footColor = (mine || failed) ? c.bubbleOutText.withValues(alpha: 0.85) : c.textMuted;
    final base = AppType.body.copyWith(color: fg);
    final time = timeLabel(context, s.timeMs);
    final showAvatar = w.avatars && !mine;
    final screen = MediaQuery.sizeOf(context).width;
    final maxW = (screen - kBubbleMargin * 2 - kBubbleFarGap - (showAvatar ? kBubbleAvatar + 6 : 0)).clamp(120.0, 560.0);
    final style = avatarStyle(m.senderPrefix ?? m.senderName ?? 'x', c);

    final readable = mtReadable(m.text);
    final linkInk = (mine || failed) ? c.bubbleOutText : c.accent;
    final Widget text = readable != null
        ? Text(readable, key: ValueKey('mt-readable-${m.id}'), style: base.copyWith(fontStyle: FontStyle.italic))
        : Text.rich(TextSpan(style: base, children: _spans(m.text, linkInk, linkInk, (mine || failed) ? c.bubbleOutText : c.warning)));

    final coord = messageCoordinate(m.text);
    final footer = _Footer(
      messageId: m.id,
      time: time,
      adjusted: s.timeAdjusted,
      status: w.status,
      color: footColor,
      hops: w.showHops ? hopsChipText(m) : null,
      hashSize: w.showHashSize ? hashSizeChipText(m) : null,
      onRetry: failed && w.onRetry != null ? () => w.onRetry!(m.id) : null,
    );

    final bubble = Container(
      key: Key('bubble-${m.id}'),
      constraints: BoxConstraints(maxWidth: maxW),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: w.highlighted ? Color.alphaBlend(c.accent.withValues(alpha: 0.35), bg) : bg,
        // Increase Contrast: a hairline edge on every bubble (the fill alone may be too close to the page colour).
        border: (MediaQuery.maybeHighContrastOf(context) ?? false) ? Border.all(color: c.textMuted, width: 1) : null,
        borderRadius: BorderRadius.circular(kBubbleRadius),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          text,
          if (coord != null)
            Padding(padding: const EdgeInsets.only(top: 8), child: _CoordinateChips(messageId: m.id, coordinate: coord, color: linkInk)),
          const SizedBox(height: 2),
          Align(alignment: Alignment.centerRight, widthFactor: 1, child: footer),
        ],
      ),
    );

    final onSender = w.onSender == null ? null : () => w.onSender!(m.id);
    final who = w.senderShown ?? m.senderName;
    final pressable = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onSender,
      onLongPress: w.onLongPress == null
          ? null
          : () {
              AppHaptics.light();
              w.onLongPress!(m.id);
            },
      child: bubble,
    );

    final links = [for (final p in splitMessage(m.text)) if (p.kind != PartKind.text && p.kind != PartKind.mention) p.text];
    final actions = <CustomSemanticsAction, VoidCallback>{
      if (w.onLongPress != null) const CustomSemanticsAction(label: 'Message actions'): () => w.onLongPress!(m.id),
      if (w.onDetails != null) const CustomSemanticsAction(label: 'Details'): () => w.onDetails!(m.id),
      if (failed && w.onRetry != null) const CustomSemanticsAction(label: StatusWords.sendAgain): () => w.onRetry!(m.id),
      if (coord != null) const CustomSemanticsAction(label: 'Open in Planner'): () => openCoordinateInPlanner(context, coord),
      if (coord != null) const CustomSemanticsAction(label: 'Open on map'): () => openCoordinateOnMap(context, coord),
    };
    final semantic = Semantics(
      container: true,
      label: _spoken(time),
      customSemanticsActions: actions,
      child: Stack(children: [
        ExcludeSemantics(child: pressable),
        for (final l in links)
          Positioned.fill(
            child: Semantics(
              container: true,
              link: true,
              label: 'Link, ${withMeshLinkNames(l)}',
              onTap: () => l.toLowerCase().startsWith('meshcore://') ? w.onMeshLink?.call(l) : w.onUrl?.call(l),
              child: const SizedBox.expand(),
            ),
          ),
      ]),
    );

    final senderLabel = (s.showSender && who != null)
        ? GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true, // the bubble under it says the name and has the same actions
            onTap: onSender,
            child: Padding(
              padding: const EdgeInsets.only(left: 4, top: 4, right: Gap.l, bottom: 2),
              child: Text(who, key: Key('sender-${m.id}'), maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: AppType.footnote.copyWith(color: style.name, fontWeight: FontWeight.w600)),
            ),
          )
        : null;

    final column = Column(
      crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        ?senderLabel,
        semantic,
        if (w.reactions.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 3), child: ReactionPills(id: m.id, reactions: w.reactions)),
        if (w.below != null) Padding(padding: const EdgeInsets.only(top: 2), child: ConstrainedBox(constraints: BoxConstraints(maxWidth: maxW), child: w.below!)),
      ],
    );

    final row = Row(
      mainAxisAlignment: mine ? MainAxisAlignment.end : MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (showAvatar) ...[
          SizedBox(
            width: kBubbleAvatar,
            height: kBubbleAvatar,
            child: s.lastOfRun
                ? ExcludeSemantics(
                    child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onSender, child: _Initials(key: Key('avatar-${m.id}'), name: who ?? '?', fill: style.fill, ink: style.initials)))
                : null,
          ),
          const SizedBox(width: 6),
        ],
        Flexible(child: column),
      ],
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(kBubbleMargin, s.dayAbove ? 0 : s.gapAbove, kBubbleMargin, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (s.dayAbove && w.dayText.isNotEmpty) DayLine(text: w.dayText),
          row,
        ],
      ),
    );
  }
}

/// The footer inside a bubble: optional chips, the time, the adjusted icon, and for an own message the status.
class _Footer extends StatelessWidget {
  final String messageId;
  final String time;
  final bool adjusted;
  final BubbleStatus? status;
  final Color color;
  final String? hops;
  final String? hashSize;
  final VoidCallback? onRetry;
  const _Footer({required this.messageId, required this.time, required this.adjusted, required this.status, required this.color, this.hops, this.hashSize, this.onRetry});

  @override
  Widget build(BuildContext context) {
    final small = AppType.caption.copyWith(color: color);
    final st = status;
    return ExcludeSemantics(
      excluding: onRetry == null,
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 4,
        runSpacing: 2,
        children: [
          if (hops != null) _MiniChip(key: Key('chip-hops-$messageId'), text: hops!, color: color),
          if (hashSize != null) _MiniChip(key: Key('chip-hash-$messageId'), text: hashSize!, color: color),
          Text(time, key: Key('time-$messageId'), style: small),
          if (adjusted) AppSymbolIcon(AppSymbols.clockAdjusted, key: Key('adjusted-$messageId'), size: 12, color: color, scaleWithText: false),
          if (st != null && st.repeats > 0)
            Row(key: Key('repeats-$messageId'), mainAxisSize: MainAxisSize.min, children: [
              AppSymbolIcon(AppSymbols.repeatArrows, size: 12, color: color, scaleWithText: false),
              const SizedBox(width: 2),
              Text('${st.repeats}', style: small),
            ]),
          if (st != null) _statusIcon(context, st, small),
        ],
      ),
    );
  }

  Widget _statusIcon(BuildContext context, BubbleStatus st, TextStyle small) {
    switch (st.icon) {
      case StatusIcon.spinner:
        return Row(key: Key('status-$messageId'), mainAxisSize: MainAxisSize.min, children: [
          if (st.tryLabel != null) ...[Text(st.tryLabel!, key: Key('tries-$messageId'), style: small.copyWith(fontFeatures: AppType.tabular)), const SizedBox(width: 3)],
          SizedBox(width: 12, height: 12, child: CupertinoActivityIndicator(radius: 5, color: color)),
        ]);
      case StatusIcon.tick:
        return AppSymbolIcon(st.delivered ? AppSymbols.checkmarkCircleFill : AppSymbols.checkmark,
            key: Key('status-$messageId'), size: 12, color: color, scaleWithText: false);
      case StatusIcon.failed:
        final retry = onRetry;
        final icon = AppSymbolIcon(AppSymbols.arrowClockwise, size: 14, color: color, scaleWithText: false);
        if (retry == null) return KeyedSubtree(key: Key('status-$messageId'), child: icon);
        // The arrow is small; its tap area is not (44 pt, reaching outside the footer).
        return Semantics(
          button: true,
          label: StatusWords.sendAgain,
          excludeSemantics: true,
          onTap: retry,
          child: GestureDetector(
            key: Key('retry-$messageId'),
            behavior: HitTestBehavior.translucent,
            onTap: retry,
            // A full-size target (44 pt, 48 on Android): the failed bubble's footer is that tall.
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: Hit.of(context), minHeight: Hit.of(context)),
              child: Center(widthFactor: 1, heightFactor: 1, child: KeyedSubtree(key: Key('status-$messageId'), child: icon)),
            ),
          ),
        );
    }
  }
}

class _MiniChip extends StatelessWidget {
  final String text;
  final Color color;
  const _MiniChip({super.key, required this.text, required this.color});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        decoration: BoxDecoration(border: Border.all(color: color.withValues(alpha: 0.5), width: 0.5), borderRadius: BorderRadius.circular(6)),
        child: Text(text, style: AppType.caption.copyWith(color: color)),
      );
}

/// The centred line with the full date where the shown day changes (MeshCore One MessageDayDividerView).
class DayLine extends StatelessWidget {
  final String text;
  const DayLine({super.key, required this.text});
  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Semantics(
      header: true,
      label: text,
      excludeSemantics: true,
      child: Container(
        key: const Key('day-line'),
        padding: const EdgeInsets.only(top: 12, bottom: 8),
        alignment: Alignment.center,
        child: Text(text, textAlign: TextAlign.center, style: AppType.caption.copyWith(color: c.textMuted, fontWeight: FontWeight.w600)),
      ),
    );
  }
}

class _Initials extends StatelessWidget {
  final String name;
  final Color fill, ink;
  const _Initials({super.key, required this.name, required this.fill, required this.ink});
  @override
  Widget build(BuildContext context) {
    final t = name.trim();
    final ch = t.isEmpty ? '?' : t.characters.first.toUpperCase();
    return Container(
      decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: Text(ch, style: AppType.footnote.copyWith(fontWeight: FontWeight.w600, color: ink)),
    );
  }
}

/// Reactions under a bubble: up to 3 pills (emoji, and the count when over 1), then "+n" (MeshCore One
/// ReactionBadgesView). Display only: tapping does nothing (messaging plan r2, D3).
class ReactionPills extends StatelessWidget {
  final String id;
  final List<ReactionCount> reactions;
  const ReactionPills({super.key, required this.id, required this.reactions});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final shown = reactions.take(3).toList();
    final more = reactions.length - shown.length;
    Widget pill(Key key, String text) => Container(
          key: key,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(color: c.surfaceHigh, borderRadius: BorderRadius.circular(12), border: Border.all(color: c.outline.withValues(alpha: 0.5), width: 0.5)),
          child: Text(text, style: AppType.footnote.copyWith(color: c.textPrimary)),
        );
    return ExcludeSemantics(
      child: Wrap(spacing: 4, runSpacing: 4, children: [
        for (final r in shown) pill(Key('reaction-$id-${r.emoji}'), r.count > 1 ? '${r.emoji} ${r.count}' : r.emoji),
        if (more > 0) pill(Key('reaction-more-$id'), '+$more'),
      ]),
    );
  }
}
