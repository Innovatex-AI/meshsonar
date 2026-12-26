// The map's filters, the Filters tab of the Layers sheet: Measured in, Drives from, Pings, Heard by, My pings only. It reads and writes DriveMapModel. Feature ideas
// only from the wider wardriving world: the design, wording and code are MeshSonar's own. (The Drive footer's tool column, its
// base-map cycler and the leaderboard sheet went with the old Drive layout in build 70; Leaderboard lives in More.)
//
// Keys: 'map-filters' (+ 'cov-since-*', 'cov-source-*', 'filter-heard-*', 'filter-repeater', 'filter-own', 'filter-reset', 'filter-counts').
import 'package:flutter/material.dart';

import '../../core/model.dart' show DrivePing, PingKind;
import '../../core/analyze_model.dart' show formatInt;
import '../../core/map_filter.dart';
import '../app.dart';
import '../drive/drive_map_model.dart';
import '../design/adaptive_tiles.dart';
import 'coverage_layer_controls.dart' show CoverageOptionsBody, FilterChipsRow;

class MapFilters extends StatelessWidget {
  final DriveMapModel model;
  const MapFilters({super.key, required this.model});

  static const _heardLabels = {HeardFilter.any: 'All', HeardFilter.heard: 'Heard', HeardFilter.notHeard: 'Not heard'};

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        final f = model.filter;
        // Repeaters this drive heard, plus the one already picked (so it can always be cleared or seen).
        final options = <String, String>{
          for (final h in model.heard) h.id: h.label,
          if (f.repeater != null) f.repeater!: model.labelFor(f.repeater!),
        };
        // Pings only: the drive's list also holds the packets it overheard.
        int sent(List<DrivePing> l) => l.where((p) => p.kind == PingKind.tx).length;
        final total = sent(model.pings), shown = sent(model.visiblePings);
        final cellsTotal = model.networkCells.length, cellsShown = model.visibleNetworkCells.length;
        final active = model.activeFilterCount;
        final counts = [
          if (total > 0) shown == total ? '${formatInt(total)} of your pings' : '${formatInt(shown)} of your ${formatInt(total)} pings',
          // No "of N": the server answers per time window, so N would change with the filter.
          if (cellsTotal > 0) '${formatInt(cellsShown)} coverage ${cellsShown == 1 ? 'cell' : 'cells'}',
        ].join(', ');
        return Column(
          key: const Key('map-filters'),
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(children: [
              Expanded(
                child: Text(
                  counts.isEmpty ? (active == 0 ? '' : 'Nothing on the map matches these filters.') : 'Showing $counts.',
                  key: const Key('filter-counts'),
                  style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant),
                ),
              ),
              TextButton(key: const Key('filter-reset'), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: active == 0 ? null : model.clearFilters, child: const Text('Clear filters')),
            ]),
            CoverageOptionsBody(model: model),
            FilterChipsRow(
              title: 'Pings',
              keyPrefix: 'filter-heard',
              options: [for (final h in HeardFilter.values) (h.name, _heardLabels[h]!)],
              selected: f.heard.name,
              onPick: (id) => model.filter = f.copyWith(heard: HeardFilter.values.byName(id)),
            ),
            // Only once there is a repeater to pick: an empty list was a dead control.
            if (options.isNotEmpty) ...[
              const SizedBox(height: Gap.m),
              Text('Heard by', style: t.textTheme.labelLarge),
              const SizedBox(height: Gap.xs),
              DropdownButtonFormField<String?>(
                key: const Key('filter-repeater'),
                initialValue: f.repeater,
                isExpanded: true,
                decoration: const InputDecoration(border: OutlineInputBorder(), isDense: true),
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('Any repeater')),
                  for (final e in options.entries) DropdownMenuItem<String?>(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => model.filter = v == null ? f.copyWith(clearRepeater: true) : f.copyWith(repeater: v),
              ),
              if (f.repeater != null)
                Padding(
                  padding: const EdgeInsets.only(top: Gap.xs),
                  child: Text('Coverage is hidden while a repeater is picked.', style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                ),
            ],
            const SizedBox(height: Gap.s),
            AppSwitchListTile(
              key: const Key('filter-own'),
              contentPadding: EdgeInsets.zero,
              title: const Text('My pings only'),
              value: f.ownOnly,
              onChanged: (v) => model.filter = f.copyWith(ownOnly: v),
            ),
          ],
        );
      },
    );
  }
}
