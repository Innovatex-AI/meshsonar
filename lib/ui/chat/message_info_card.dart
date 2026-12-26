// How a message travelled, at a glance (chat + radio round, CR4): the card under a long-pressed bubble, the repeats list of
// the details sheet, and the path map. Names come from HopResolver (radio contacts, then the network roster); a prefix two
// known repeaters share is shown in the warning colour with "2 possible", like the official app's red prefix.
import '../map/map_preview.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show Material, MaterialType;
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../chat/hop_resolver.dart';
import '../../chat/message_info.dart';
import '../../chat/models.dart';
import '../../core/time_format.dart' as tf;
import '../design/app_type.dart';
import '../design/tokens.dart';
import '../theme.dart' show MeshSonarColors;
import '../map/look_marker.dart';
import '../map/still/path_layer.dart';
import '../map/still/path_map.dart';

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

/// Every heard copy as a list (details sheet): who relayed it, by which path, signal and when.
class RepeatsList extends StatelessWidget {
  final ChatMessage message;
  final List<RepeatView> repeats;
  final String self;
  const RepeatsList({super.key, required this.message, required this.repeats, this.self = 'You'});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final sent = message.isOutgoing;
    return Column(
      key: const Key('repeats-list'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < repeats.length; i++)
          Container(
            key: Key('repeat-$i'),
            width: double.infinity,
            margin: const EdgeInsets.only(top: Gap.xs),
            padding: const EdgeInsets.all(Gap.s),
            decoration: BoxDecoration(color: c.surfaceHigh, borderRadius: BorderRadius.circular(Corners.small)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                sent ? 'Relayed by ${repeats[i].relayedBy?.description ?? 'unknown'}' : 'Path ${i + 1}: ${repeats[i].hops} ${repeats[i].hops == 1 ? 'repeater' : 'repeaters'}',
                style: AppType.subhead.copyWith(color: c.textPrimary, fontWeight: FontWeight.w600),
              ),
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
          ),
      ],
    );
  }
}

/// The path of a message on a map: every hop with a known position, in order, joined by a line. Hops without a position are
/// listed under it. [mapBuilder] is the seam tests use (no tile downloads).
class MessagePathMapScreen extends StatelessWidget {
  final String title;
  final List<HopNode> nodes;

  /// Join the hops with a line (one route). False for the repeaters of a sent channel message: each relayed it on its own,
  /// so a line between them would draw a route that never existed.
  final bool connect;
  const MessagePathMapScreen({super.key, required this.title, required this.nodes, this.connect = true});

  static Widget Function(BuildContext context, List<HopNode> placed, bool connect)? mapBuilder;

  static Future<void> open(BuildContext context, {required String title, required List<HopNode> nodes, bool connect = true}) =>
      Navigator.of(context).push(CupertinoPageRoute<void>(builder: (_) => MessagePathMapScreen(title: title, nodes: nodes, connect: connect)));

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final placed = [for (final n in nodes) if (n.hasPosition && n.known) n];
    final missing = [for (final n in nodes) if (!(n.hasPosition && n.known)) n];
    return CupertinoPageScaffold(
      key: const Key('path-map-screen'),
      backgroundColor: c.bg,
      navigationBar: CupertinoNavigationBar(middle: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis)),
      // CupertinoPageScaffold has no Material text style; without this the labels get Flutter's debug underline.
      child: Material(
        type: MaterialType.transparency,
        child: SafeArea(
        child: Column(children: [
          // How much of the route the map can show, said once at the top.
          if (placed.isNotEmpty && missing.isNotEmpty)
            Padding(
              key: const Key('path-map-count'),
              padding: const EdgeInsets.fromLTRB(Gap.m, Gap.s, Gap.m, Gap.s),
              child: Text('${placed.length} of ${nodes.length} repeaters are on the map', style: AppType.subhead.copyWith(color: c.textPrimary)),
            ),
          Expanded(
            child: placed.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(Gap.xl),
                      child: Text('No map for this path: none of its repeaters has shared a position.',
                          key: const Key('path-map-none'), textAlign: TextAlign.center, style: AppType.body.copyWith(color: c.textMuted)),
                    ),
                  )
                : (mapBuilder ?? (c, p, k) => _defaultMap(c, p, k, all: nodes))(context, placed, connect),
          ),
          if (missing.isNotEmpty)
            Container(
              key: const Key('path-map-missing'),
              width: double.infinity,
              padding: const EdgeInsets.all(Gap.m),
              child: Text(
                'Not on the map: ${missing.map((n) => n.description).join(', ')}',
                // A long route must not push the map off a small phone.
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: AppType.footnote.copyWith(color: c.textMuted),
              ),
            ),
        ]),
        ),
      ),
    );
  }

  static Widget _defaultMap(BuildContext context, List<HopNode> placed, bool connect, {List<HopNode>? all}) {
    final m = MeshSonarColors.of(context);
    final pts = [for (final n in placed) LatLng(n.lat!, n.lon!)];
    // MAP slice 5: the ONE path layer (numbered, named, solid certain / dashed likely) when the definition carries it.
    final style = activePathStyle();
    if (style != null) return _pathMap(context, style, all ?? placed, connect);
    return Stack(children: [
      MapPreview(
        mapKey: const Key('path-map'),
        center: pts.length == 1 ? pts.single : null,
        zoom: 12,
        fit: pts.length == 1 ? null : CameraFit.coordinates(coordinates: pts, padding: const EdgeInsets.all(48)),
        interaction: MapPreviewInteraction.edit,
        coverage: kPreviewCoverage,
        overlays: [
          // Neutral, not amber (build 77 colour language: amber is for warnings only).
          if (connect && pts.length > 1) PolylineLayer(polylines: [Polyline(points: pts, strokeWidth: 3, color: m.repeater)]),
          // The person's repeater symbol at their Icon size (number badge on a route), the name under it in the map's name look.
          MarkerLayer(markers: [
            for (var i = 0; i < placed.length; i++)
              Marker(
                point: pts[i],
                width: 160,
                height: 2 * (lookSymbolBelow(lookNow().set, 'repeater', lookNow().k) + 3 + 26),
                child: Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
                  LookMarker(role: 'repeater', badge: connect ? i + 1 : null),
                  Align(alignment: Alignment.bottomCenter, child: SizedBox(height: 26, child: LookLabel(connect ? '${i + 1}. ${placed[i].label}' : placed[i].label))),
                ]),
              ),
          ]),
        ],
      ),
    ]);
  }

  /// A hop with a position and a unique name is certain; an ambiguous one (several nodes share the code) is likely. A hop with
  /// no position or no name keeps its number, is listed under the map, and breaks the line. [connect] false = the repeaters that
  /// relayed it, in no order: no line and no numbers.
  static Widget _pathMap(BuildContext context, MapPathStyle style, List<HopNode> nodes, bool connect) {
    final spec = PathSpec(chain: connect, numbered: connect, hops: [
      for (var i = 0; i < nodes.length; i++)
        PathHop(
          n: i + 1,
          name: nodes[i].label,
          lat: nodes[i].hasPosition && nodes[i].known ? nodes[i].lat : null,
          lon: nodes[i].hasPosition && nodes[i].known ? nodes[i].lon : null,
          certainty: nodes[i].ambiguous ? PathCertainty.likely : PathCertainty.certain,
        ),
    ]);
    return Column(children: [
      Expanded(
        child: StillPathMap(
          mapKey: const Key('path-map'),
          spec: spec,
          style: style,
          interaction: MapPreviewInteraction.edit,
          fallbackHeight: double.infinity,
          semanticLabel: 'Map of the path: ${spec.placed.length} of ${nodes.length} repeaters have a position.',
        ),
      ),
      // Repeaters that each relayed it on their own have no numbers and no line, so there is nothing for a key to explain.
      if (connect)
        Padding(
          padding: const EdgeInsets.all(Gap.m),
          child: PathKey(style: style, unplaced: spec.unplaced.length, total: spec.hops.length),
        ),
    ]);
  }
}
