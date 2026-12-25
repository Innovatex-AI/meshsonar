// What's here: the sheet for a long-press on bare map (the website's /map card, spot-card.tsx). The place, the repeaters nearest it
// (from the roster the map already has) with distance and direction, and the actions for that place (Meet here with a MeshTrack group).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../../../core/time_format.dart' as tf;
import '../../../core/units.dart';
import '../../../core/whats_here.dart';
import '../../design/adaptive_tiles.dart' show largeAccessibilityText, nameToWrap;
import '../../design/app_surfaces.dart';
import '../../design/tokens.dart' show Hit;
import '../../theme.dart';

/// One extra action of the sheet (a label, an icon and what it does; the sheet closes first).
class SpotAction {
  final String label;
  final IconData icon;
  final Key? key;
  final void Function() onTap;
  const SpotAction(this.label, this.icon, this.onTap, {this.key});
}

Future<void> showWhatsHereSheet(
  BuildContext context, {
  required double lat,
  required double lon,
  required List<NearRepeater> near,
  required Units units,
  required void Function(String key) onPickRepeater,
  List<SpotAction> actions = const [],
}) {
  return showAppSheet<void>(
    context,
    detents: const [0.55, 0.92],
    builder: (sheet, c) => SafeArea(
      child: WhatsHereSheet(
        lat: lat,
        lon: lon,
        near: near,
        units: units,
        scrollController: c,
        onPickRepeater: (k) {
          Navigator.of(sheet).pop();
          onPickRepeater(k);
        },
        actions: [
          for (final a in actions)
            SpotAction(a.label, a.icon, () {
              Navigator.of(sheet).pop();
              a.onTap();
            }, key: a.key),
        ],
      ),
    ),
  );
}

class WhatsHereSheet extends StatelessWidget {
  final double lat, lon;
  final List<NearRepeater> near;
  final Units units;
  final ScrollController scrollController;
  final void Function(String key) onPickRepeater;
  final List<SpotAction> actions;
  final DateTime Function() clock;
  const WhatsHereSheet({
    super.key,
    required this.lat,
    required this.lon,
    required this.near,
    required this.units,
    required this.scrollController,
    required this.onPickRepeater,
    this.actions = const [],
    this.clock = DateTime.now,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final mc = MeshSonarColors.of(context);
    final coords = '${lat.toStringAsFixed(5)}, ${lon.toStringAsFixed(5)}';
    final large = largeAccessibilityText(context); // the whole name, and the distance under it
    final first = near.isEmpty ? null : near.first;
    return AppSheetScaffold(
      key: const Key('whats-here-sheet'),
      controller: scrollController,
      title: "What's here",
      children: [
        Row(children: [
          Expanded(child: Text(coords, style: t.textTheme.bodyMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()], color: mc.textMuted))),
          IconButton(
            key: const Key('whats-here-copy'),
            tooltip: 'Copy the coordinates',
            icon: const Icon(Icons.copy_rounded, size: 18),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: coords));
              showAppToast(context, 'Coordinates copied');
            },
          ),
        ]),
        const SizedBox(height: Gap.s),
        Text(
          first == null ? 'No known repeater within ${units.distance(80000)} of here.' : 'Nearest repeater: ${first.repeater.name}, ${units.distance(first.metres)} ${first.direction}.',
          key: const Key('whats-here-lead'),
          style: t.textTheme.titleSmall,
        ),
        const SizedBox(height: Gap.s),
        for (final r in near)
          InkWell(
            key: Key('whats-here-row-${r.repeater.key}'),
            onTap: () => onPickRepeater(r.repeater.key),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: Hit.min),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: Gap.xs),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Text(nameToWrap(context, r.repeater.name), maxLines: large ? 3 : 1, overflow: TextOverflow.ellipsis, style: t.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
                      if (r.repeater.lastHeardAt != null)
                        Text('heard ${tf.relativeTime(r.repeater.lastHeardAt, now: clock())}', style: t.textTheme.bodySmall?.copyWith(color: mc.textMuted)),
                      if (large) Text('${units.distance(r.metres)} ${r.direction}', style: t.textTheme.bodyMedium),
                    ]),
                  ),
                  const SizedBox(width: Gap.m),
                  if (!large) Text('${units.distance(r.metres)} ${r.direction}', style: t.textTheme.bodyMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
                  Icon(Icons.chevron_right_rounded, color: mc.textMuted),
                ]),
              ),
            ),
          ),
        if (actions.isNotEmpty) const SizedBox(height: Gap.m),
        for (final a in actions)
          Padding(
            padding: const EdgeInsets.only(bottom: Gap.s),
            child: OutlinedButton.icon(key: a.key, onPressed: a.onTap, icon: Icon(a.icon, size: 18), label: Text(a.label)),
          ),
        const SizedBox(height: Gap.s),
        Text('Distances are straight lines.', style: t.textTheme.bodySmall?.copyWith(color: mc.textMuted)),
      ],
    );
  }
}
