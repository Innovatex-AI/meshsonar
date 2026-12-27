// Tap a repeater on a clustered map layer (global network list or the region roster): a bottom sheet with its name,
// type, full key (copyable), last advert / last heard, distance from you (Units setting), the roster's own figures
// when the key is in the viewed region's roster, the data source, then the node actions (Plan from here, Add to plan,
// Link to…, Ping, Open repeater page when the region is known, Claim, Administer: ui/nodes/node_actions.dart).
// Several repeaters on one spot (one tower) open a list first. Design: stream-1-maps.md 4.6.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/heard.dart' show haversineM;
import '../../../core/region_repeaters_api.dart' show RepeaterActivity;
import '../../../core/repeater_points.dart' show advertText;
import '../../../core/units.dart' show Units;
import '../../app.dart' show AppScope;
import '../../theme.dart';
import '../layers/repeater_cluster_layer.dart' show networkBandColors, rosterBandColors;
import '../layers/repeater_map_source.dart';
import '../map_layers.dart' show formatSnrShort;
import '../../nodes/node_actions.dart' show NodeActionBar;
import '../../network/nodes/repeater_facts_view.dart' show RepeaterFactsLoader, batteryWords, neighbourWords, rankText, sharePercent;
import '../../nodes/node_ref.dart';
import '../../region/region_common.dart' show groupInt;
import '../../repeater_regions_line.dart';
import '../../design/app_surfaces.dart';
import '../../design/adaptive_tiles.dart';

/// What the sheet needs from the host besides the point.
class RepeaterSheetContext {
  /// The phone's position, or null without a fix.
  final LatLng? position;

  /// Opens the region repeater page (the host passes `openNetworkNode`); null = no link.
  final void Function(BuildContext context, RepeaterPoint point)? openRegionPage;

  final DateTime Function() clock;

  /// Units to format with; null = the Settings units ([AppScope.unitsOf]).
  final Units? units;
  const RepeaterSheetContext({this.position, this.openRegionPage, this.clock = DateTime.now, this.units});
}

Future<void> showRepeaterSheet(BuildContext context, RepeaterPoint point, {RepeaterSheetContext ctx = const RepeaterSheetContext()}) {
  return showAppSheet<void>(
    context,
    detents: const [0.75, 0.92],
    builder: (_, c) => SafeArea(child: RepeaterSheet(point: point, ctx: ctx, scrollController: c)),
  );
}

/// Several repeaters drawn on the same spot: pick one.
Future<void> showRepeaterListSheet(BuildContext context, List<RepeaterPoint> points, {RepeaterSheetContext ctx = const RepeaterSheetContext()}) {
  return showAppSheet<void>(
    context,
    detents: const [0.5, 0.92],
    builder: (sheet, c) => SafeArea(
      child: RepeaterListSheet(
        points: points,
        onPick: (p) {
          Navigator.of(sheet).pop();
          showRepeaterSheet(context, p, ctx: ctx);
        },
      ),
    ),
  );
}

/// The point as the one node object (its actions: ui/nodes/node_actions.dart).
NodeRef nodeRefOfPoint(RepeaterPoint p) => NodeRef(
      key: p.key,
      name: p.name,
      kind: p.isRoom ? NodeKind.room : NodeKind.repeater,
      lat: p.lat,
      lon: p.lon,
      source: p.source == RepeaterPointSource.global ? NodeSource.network : NodeSource.roster,
    );

String roleText(bool isRoom) => isRoom ? 'Room server' : 'Repeater';

String rosterStatusText(RepeaterActivity a) => switch (a) {
  RepeaterActivity.active => 'Active',
  RepeaterActivity.quiet => 'Quiet',
  RepeaterActivity.fresh => 'New',
  RepeaterActivity.stale => 'Not heard lately',
};

/// The source line under the figures.
String sourceText(RepeaterPoint p) => switch (p.source) {
  RepeaterPointSource.global => p.attribution ?? 'Data: MeshCore Map (map.meshcore.io)',
  RepeaterPointSource.roster => 'MeshSonar region roster${p.region == null ? '' : ' (${p.region!.name})'}',
};

Color _dotColor(BuildContext context, RepeaterPoint p) {
  final c = p.source == RepeaterPointSource.global ? networkBandColors(context) : rosterBandColors(context);
  return c[p.band < c.length ? p.band : c.length - 1];
}

class RepeaterSheet extends StatelessWidget {
  final RepeaterPoint point;
  final RepeaterSheetContext ctx;

  /// False when the sheet is embedded in the map's info panel (there is no route of its own to pop).
  final bool dismissOnOpen;

  /// The sheet's scroll controller, so dragging the content hands off to the sheet.
  final ScrollController? scrollController;

  /// False inside a parent that scrolls (the map inspector): the sheet is a plain column and does not scroll itself.
  final bool scrollable;
  const RepeaterSheet({super.key, required this.point, this.ctx = const RepeaterSheetContext(), this.dismissOnOpen = true, this.scrollController, this.scrollable = true});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final units = ctx.units ?? AppScope.unitsOf(context);
    final now = ctx.clock();
    final p = point;
    final r = p.roster;
    Widget stat(String label, String value, {Key? key}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(label, style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant)),
          ),
          const SizedBox(width: Gap.s),
          Expanded(
            child: Text(
              value,
              key: key,
              textAlign: TextAlign.end,
              style: t.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
    final pos = ctx.position;
    final distance = pos == null ? null : haversineM(pos.latitude, pos.longitude, p.lat, p.lon);
    final seenVerb = p.source == RepeaterPointSource.global ? 'Last advert' : 'Last heard';
    final open = ctx.openRegionPage;
    final content = Padding(
        key: const Key('repeater-sheet'),
        padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.m),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    color: p.isRoom ? null : _dotColor(context, p),
                    shape: BoxShape.circle,
                    border: p.isRoom ? Border.all(color: _dotColor(context, p), width: 3) : null,
                  ),
                ),
                const SizedBox(width: Gap.s),
                Expanded(
                  child: Text(p.name, key: const Key('repeater-sheet-name'), style: t.textTheme.titleLarge, maxLines: 2, overflow: TextOverflow.ellipsis),
                ),
              ],
            ),
            const SizedBox(height: Gap.xs),
            Text(roleText(p.isRoom), key: const Key('repeater-sheet-role'), style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant)),
            // What you can do with it comes right under its name (build 76; it was below every figure, off screen on an SE).
            NodeActionBar(
              node: nodeRefOfPoint(p),
              onOpenPage: open != null && p.region != null
                  ? () {
                      if (dismissOnOpen) Navigator.of(context).pop();
                      open(context, p);
                    }
                  : null,
            ),
            if (!p.isRoom && p.key.length == 64) RepeaterRegionsLine(repeaterKey: p.key),
            const SizedBox(height: Gap.s),
            _KeyRow(keyHex: p.key),
            const SizedBox(height: Gap.xs),
            // The same figures as on its own page, asked for when the card opens.
            RepeaterFactsLoader(
              nodeKey: p.key,
              builder: (context, f) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (f?.lastHeardAt != null && (p.lastSeen == null || f!.lastHeardAt!.isAfter(p.lastSeen!)))
                  stat('Last heard', seenText(f!.lastHeardAt, now), key: const Key('repeater-sheet-seen'))
                else
                  stat(seenVerb, seenText(p.lastSeen, now), key: const Key('repeater-sheet-seen')),
                if (f != null) ...[
                  stat('Battery', batteryWords(f, now: now), key: const Key('repeater-sheet-battery')),
                  stat('Passed on, 24 h', f.trafficShared ? 'Not counted, its Short ID is shared' : f.relayed24h == null ? 'Not known' : groupInt(f.relayed24h!), key: const Key('repeater-sheet-traffic')),
                  if (f.regionShare24h != null)
                    stat('Share of region', ['${sharePercent(f.regionShare24h!)}%', if (rankText(f).isNotEmpty) rankText(f)].join(', '), key: const Key('repeater-sheet-share')),
                  stat('Neighbors', [?neighbourWords(f, now: now).$1, if (neighbourWords(f, now: now).$2.isNotEmpty) neighbourWords(f, now: now).$2].join(', '), key: const Key('repeater-sheet-neighbours')),
                ],
              ]),
            ),
            stat(
              'Distance from you',
              distance == null ? 'No GPS fix' : units.distance(distance),
              key: const Key('repeater-sheet-distance'),
            ),
            if (r != null) ...[
              stat('Status', rosterStatusText(r.status), key: const Key('repeater-sheet-status')),
              if (r.snrMeanDb != null) stat('Average SNR (24 h)', '${formatSnrShort(r.snrMeanDb!)} dB'),
              if (r.adverts24h != null) stat('Adverts (24 h)', '${r.adverts24h}'),
              stat('Short ID', r.hashPrefix.toUpperCase() + (r.ambiguous ? ' (shared)' : '')),
            ],
            const SizedBox(height: Gap.s),
            Text(sourceText(p), key: const Key('repeater-sheet-source'), style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
          ],
        ),
    );
    return scrollable ? SingleChildScrollView(controller: scrollController, child: content) : content;
  }
}

/// "3 h ago (2026-10-24)" (the website's advert wording without the verb), or "Not reported".
String seenText(DateTime? t, DateTime now) => t == null ? 'Not reported' : advertText(t, now, verb: '').trim();

class _KeyRow extends StatelessWidget {
  final String keyHex;
  const _KeyRow({required this.keyHex});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final mono = t.textTheme.bodySmall?.copyWith(fontFamily: 'monospace', fontFamilyFallback: const ['Menlo', 'Courier']);
    final head = keyHex.length >= 8 ? keyHex.substring(0, 8) : keyHex;
    final tail = keyHex.length >= 8 ? keyHex.substring(8) : '';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Text.rich(
            key: const Key('repeater-sheet-key'),
            TextSpan(
              style: mono,
              children: [
                TextSpan(text: head, style: const TextStyle(fontWeight: FontWeight.w800)),
                TextSpan(text: tail),
              ],
            ),
          ),
        ),
        IconButton(
          key: const Key('repeater-sheet-copy'),
          tooltip: 'Copy key',
          icon: const Icon(Icons.copy, size: 20),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: keyHex));
            if (!context.mounted) return;
            showAppToast(context, 'Key copied', kind: AppToastKind.success);
          },
        ),
      ],
    );
  }
}

class RepeaterListSheet extends StatelessWidget {
  final List<RepeaterPoint> points;
  final ValueChanged<RepeaterPoint> onPick;
  const RepeaterListSheet({super.key, required this.points, required this.onPick});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Column(
      key: const Key('repeater-list-sheet'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.s),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${points.length} repeaters at this spot', style: t.textTheme.titleLarge),
            Text('Tap one for its details.', style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
          ]),
        ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final p in points)
                AppListTile(
                  key: ValueKey('repeater-list-${p.key}'),
                  leading: Icon(p.isRoom ? Icons.meeting_room_outlined : Icons.cell_tower, color: _dotColor(context, p)),
                  minTileHeight: 56,
                  title: Text(p.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                  // A row that opens something shows a chevron (build 76).
                  trailing: const Icon(Icons.chevron_right_rounded),
                  subtitle: Text('${roleText(p.isRoom)} · ${p.key.substring(0, p.key.length >= 8 ? 8 : p.key.length)}'),
                  onTap: () => onPick(p),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
