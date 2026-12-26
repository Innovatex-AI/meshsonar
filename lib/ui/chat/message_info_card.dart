// How a message travelled, at a glance (chat + radio round, CR4): the card under a long-pressed bubble, the repeats list of
// the details sheet, and the map of its paths (map/still/paths_view.dart). Names come from HopResolver (radio contacts, then the network roster); a prefix two
// known repeaters share is shown in the warning colour with "2 possible", like the official app's red prefix.
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show Material, MaterialType;

import '../../chat/hop_resolver.dart';
import '../../chat/message_info.dart';
import '../../chat/models.dart';
import '../../core/time_format.dart' as tf;
import '../design/app_symbols.dart';
import '../design/app_type.dart';
import '../design/tokens.dart';
import '../map/still/paths_view.dart';

/// A time with seconds through the one app time formatter (the phone's time by default, UTC when the setting says so;
/// 12 or 24 hour as the phone is set). Build 76 hard-coded 24-hour local time here (round 3 C-V3).
String _clock(int ms) => tf.timeOfDay(DateTime.fromMillisecondsSinceEpoch(ms), seconds: true);

String _secs(int ms) {
  if (ms < 950) return '$ms ms';
  final s = ms / 1000;
  return s < 10 ? '${s.toStringAsFixed(1)} s' : '${s.round()} s';
}

/// Times of a message in one line: "Sent 09:41:02 · Delivered (2.3 s)" / "Received 09:41:05 · their clock 09:40:58".
String messageTimesLine(ChatMessage m) {
  if (m.isOutgoing) {
    final parts = ['Sent ${_clock(m.tsLocalMs)}'];
    if (m.state == MessageState.acked) parts.add(m.ackMs == null ? 'Delivered' : 'Delivered (round trip ${_secs(m.ackMs!)})');
    return parts.join(' · ');
  }
  return 'Received ${_clock(m.tsLocalMs)} · their clock ${_clock(m.tsSender * 1000)}';
}

/// The chain "You › Ridge › Hill › Maya" with ambiguous or unknown hops marked. [ends] are the first and last labels.
///
/// With [onHop], a hop that [canOpen] says has a page (a named repeater) is a button that opens it (round 3 C-U8): its
/// name is in the link colour and it has a full-size touch target. Without it the chain is read-only, as before.
/// Colours (build 77): a hop's border is the neutral repeater colour; amber is only the "2 possible" warning.
class HopChain extends StatelessWidget {
  final String first;
  final List<HopNode> nodes;
  final String last;
  final void Function(HopNode node)? onHop;
  final bool Function(HopNode node)? canOpen;
  const HopChain({super.key, required this.first, required this.nodes, required this.last, this.onHop, this.canOpen});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    Widget chip(String text, {bool hop = false, bool warn = false, bool unknown = false, bool link = false}) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: c.surfaceHigh,
            borderRadius: BorderRadius.circular(Corners.chip),
            border: Border.all(color: warn ? c.warning : (hop ? c.repeater : c.outline.withValues(alpha: 0.4))),
          ),
          child: Text(text, style: AppType.footnote.copyWith(color: warn ? c.warning : (unknown ? c.textMuted : (link ? c.accent : c.textPrimary)), fontWeight: link ? FontWeight.w600 : null)),
        );
    Widget hopChip(int i, HopNode n) {
      final text = n.label;
      final open = onHop != null && (canOpen?.call(n) ?? (n.known && !n.ambiguous));
      if (!open) return ExcludeSemantics(child: chip(text, hop: true, warn: n.ambiguous, unknown: !n.known));
      return Semantics(
        button: true,
        label: '${n.label}. Opens this repeater',
        excludeSemantics: true,
        onTap: () => onHop!(n),
        child: GestureDetector(
          key: Key('hop-open-$i'),
          behavior: HitTestBehavior.opaque,
          onTap: () => onHop!(n),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: Hit.of(context), minWidth: Hit.of(context)),
            child: Center(widthFactor: 1, child: chip(text, hop: true, link: true)),
          ),
        ),
      );
    }

    final spoken = [first, for (final n in nodes) n.description, last].join(', then ');
    final arrow = ExcludeSemantics(child: Text('›', style: AppType.footnote.copyWith(color: c.textMuted)));
    return Semantics(
      label: 'Path: $spoken',
      container: true,
      explicitChildNodes: onHop != null,
      child: Wrap(
        key: const Key('hop-chain'),
        spacing: 4,
        runSpacing: onHop == null ? 4 : 0,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          ExcludeSemantics(child: chip(first)),
          for (var i = 0; i < nodes.length; i++) ...[arrow, hopChip(i, nodes[i])],
          arrow,
          ExcludeSemantics(child: chip(last)),
        ],
      ),
    );
  }
}

/// The card shown under a long-pressed bubble (CR4): route, numbers, repeats, times. Read-only; the actions sit below it in
/// the context menu.
class MessageInfoCard extends StatelessWidget {
  final ChatMessage message;
  final MessageInfo info;
  final List<RepeatView> repeats;

  /// The other side's name (DM contact or channel sender) and your own label for the chain ends.
  final String peer;
  final String self;
  const MessageInfoCard({super.key, required this.message, required this.info, this.repeats = const [], required this.peer, this.self = 'You'});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final m = message;
    final isChannel = m.convKind == ConvKind.channel;
    final lines = <Widget>[];
    void line(String text, {Key? key, Color? color}) => lines.add(Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(text, key: key, style: AppType.footnote.copyWith(color: color ?? c.textPrimary)),
        ));

    // Route chain: for a received message sender › hops › you; for a sent DM you › hops › them.
    if (info.nodes.isNotEmpty) {
      lines.add(m.isOutgoing ? HopChain(first: self, nodes: info.nodes, last: peer) : HopChain(first: peer, nodes: info.nodes, last: self));
    }
    final numbers = <String>[
      info.routeWord,
      if (info.signalText != null) info.signalText!,
      if (!m.isOutgoing && m.airMs != null) 'on air ${_secs(m.airMs!)}',
    ];
    line(numbers.join(' · '), key: const Key('card-route'));
    if (m.isOutgoing && !isChannel && info.nodes.isNotEmpty && !info.routeIsActual) {
      line('Saved path; this message was sent before paths were recorded.', color: c.textMuted);
    }
    if (isChannel && m.isOutgoing) {
      line(
        repeats.isEmpty ? 'No repeater heard it yet' : 'Relayed by ${relayedBySummary(repeats)}',
        key: const Key('card-repeats'),
        color: repeats.isEmpty ? c.textMuted : null,
      );
    } else if (isChannel && repeats.length > 1) {
      line('Arrived by ${repeats.length} paths', key: const Key('card-arrivals'));
    }
    line(messageTimesLine(m), key: const Key('card-times'), color: c.textMuted);

    return Container(
      key: const Key('message-info-card'),
      constraints: const BoxConstraints(maxWidth: 340),
      padding: const EdgeInsets.all(Gap.m),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(Corners.card)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: lines),
    );
  }
}

/// The different paths a message took, each once, numbered as they came in. Copies over the same repeaters are one path.
class MessagePaths {
  final List<PathItem> items;

  /// The path number of each copy, in the order of the copies.
  final List<int> of;

  /// What the list says about each path, by number.
  final Map<int, String> detail;
  const MessagePaths(this.items, this.of, this.detail);

  static PathItem _item(int n, List<HopNode> nodes, int count) => PathItem(
        n: n,
        id: nodes.map((h) => h.hash).join('>'),
        count: count,
        hops: [
          for (final (i, h) in nodes.indexed)
            PathStop(
              n: i + 1,
              key: h.hash,
              name: h.label,
              // Only a repeater known by name has a place on the map; one that shares its ID with others is likely.
              lat: h.hasPosition && h.known ? h.lat : null,
              lon: h.hasPosition && h.known ? h.lon : null,
              sure: !h.ambiguous,
            ),
        ],
      );

  /// One path: the route of a direct message, or of a channel message with one copy.
  factory MessagePaths.single(List<HopNode> nodes, {String? signal}) =>
      MessagePaths([_item(1, nodes, 1)], const [1], {1: [hopsText(nodes.length), ?signal].join(' · ')});

  factory MessagePaths.copies(List<RepeatView> copies) {
    final by = <String, List<int>>{};
    for (final (i, v) in copies.indexed) {
      (by[v.path.map((h) => h.hash).join('>')] ??= []).add(i);
    }
    final of = List.filled(copies.length, 0), items = <PathItem>[], detail = <int, String>{};
    for (final (k, copyOf) in by.values.indexed) {
      final n = k + 1, first = copies[copyOf.first];
      for (final i in copyOf) {
        of[i] = n;
      }
      items.add(_item(n, first.path, copyOf.length));
      detail[n] = [
        hopsText(first.path.isEmpty ? first.hops : first.path.length),
        if (copyOf.length > 1) '${copyOf.length} times',
        ?first.signal,
        if (first.afterMs != null) '+${_secs(first.afterMs!)}',
      ].join(' · ');
    }
    return MessagePaths(items, of, detail);
  }

  bool get canMap => items.any((p) => p.placed.isNotEmpty);
}

/// Every heard copy as a list (details sheet): who relayed it, by which path, signal and when. With several paths each copy has its path's
/// number in the color it has on the map, and a tap opens the map with that path alone.
class RepeatsList extends StatelessWidget {
  final ChatMessage message;
  final List<RepeatView> repeats;
  final String self;
  final MessagePaths? paths;
  final void Function(int n)? onPath;
  const RepeatsList({super.key, required this.message, required this.repeats, this.self = 'You', this.paths, this.onPath});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final sent = message.isOutgoing;
    final all = paths ?? MessagePaths.copies(repeats), several = all.items.length > 1;
    final look = PathsController(all.items, spots: true);
    Widget copy(int i) {
      final n = all.of[i], open = several && onPath != null && look.onMap(n);
      final box = Container(
        key: Key('repeat-$i'),
        width: double.infinity,
        margin: const EdgeInsets.only(top: Gap.xs),
        padding: const EdgeInsets.all(Gap.s),
        decoration: BoxDecoration(color: c.surfaceHigh, borderRadius: BorderRadius.circular(Corners.small)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            if (several) ...[PathDot(n, slot: look.slotOf(n)), const SizedBox(width: Gap.xs + 2)],
            Expanded(
              child: Text(
                sent ? 'Relayed by ${repeats[i].relayedBy?.description ?? 'unknown'}' : 'Path $n: ${repeats[i].hops} ${repeats[i].hops == 1 ? 'repeater' : 'repeaters'}',
                style: AppType.subhead.copyWith(color: c.textPrimary, fontWeight: FontWeight.w600),
              ),
            ),
            if (open) AppSymbolIcon(AppSymbols.map, size: 16, color: c.accent),
          ]),
          const SizedBox(height: 4),
          if (repeats[i].path.isNotEmpty)
            HopChain(
              first: sent ? self : (message.senderName ?? 'Sender'),
              nodes: repeats[i].path,
              last: sent ? 'your radio' : self,
            ),
          const SizedBox(height: 4),
          Text(
            [
              if (repeats[i].signal != null) repeats[i].signal!,
              if (repeats[i].afterMs != null) '+${_secs(repeats[i].afterMs!)}',
              _clock(repeats[i].repeat.heardMs),
            ].join(' · '),
            style: AppType.footnote.copyWith(color: c.textMuted),
          ),
        ]),
      );
      return !open ? box : Semantics(button: true, hint: 'Shows path $n on the map', child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => onPath!(n), child: box));
    }

    return Column(
      key: const Key('repeats-list'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [for (var i = 0; i < repeats.length; i++) copy(i)],
    );
  }
}

/// The paths of a message on a map: all of them, each in its own color, or one alone; under it the same paths by name. [mapBuilder] is
/// the seam tests use (no map).
class MessagePathMapScreen extends StatefulWidget {
  final String title;
  final MessagePaths paths;

  /// The path shown alone at the start; null = all.
  final int? picked;
  const MessagePathMapScreen({super.key, required this.title, required this.paths, this.picked});

  static Widget Function(BuildContext context, PathsController paths)? mapBuilder;

  static Future<void> open(BuildContext context, {required String title, required MessagePaths paths, int? picked}) =>
      Navigator.of(context).push(CupertinoPageRoute<void>(builder: (_) => MessagePathMapScreen(title: title, paths: paths, picked: picked)));

  @override
  State<MessagePathMapScreen> createState() => _MessagePathMapScreenState();
}

class _MessagePathMapScreenState extends State<MessagePathMapScreen> {
  late final PathsController _paths = PathsController(widget.paths.items, spots: true)..pick(widget.picked);

  @override
  void dispose() {
    _paths.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return CupertinoPageScaffold(
      key: const Key('path-map-screen'),
      backgroundColor: c.bg,
      navigationBar: CupertinoNavigationBar(middle: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
      // CupertinoPageScaffold has no Material text style; without this the labels get Flutter's debug underline.
      child: Material(
        type: MaterialType.transparency,
        child: SafeArea(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_paths.items.length > 1 && _paths.anyOnMap)
              Padding(padding: const EdgeInsets.fromLTRB(Gap.m, Gap.xs, Gap.m, Gap.s), child: PathPicker(paths: _paths)),
            Expanded(
              child: ListenableBuilder(
                listenable: _paths,
                builder: (context, _) => _paths.drawn.every((p) => p.placed.isEmpty)
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(Gap.xl),
                          child: Text('No map for this path: none of its repeaters has shared a position.',
                              key: const Key('path-map-none'), textAlign: TextAlign.center, style: AppType.body.copyWith(color: c.textMuted)),
                        ),
                      )
                    : (MessagePathMapScreen.mapBuilder?.call(context, _paths) ?? PathsMap(mapKey: const Key('path-map'), paths: _paths, label: widget.title, full: true)),
              ),
            ),
            PathsFoot(children: [
              PathCaption(paths: _paths, onlyAsked: true),
              if (_paths.anyOnMap) PathsKey(paths: _paths),
              const SizedBox(height: Gap.xs),
              for (final (i, p) in _paths.items.indexed)
                ListenableBuilder(listenable: _paths, builder: (context, _) => PathRow(key: Key('path-row-$i'), paths: _paths, p: p, detail: widget.paths.detail[p.n] ?? hopsText(p.hops.length))),
            ]),
          ]),
        ),
      ),
    );
  }
}
