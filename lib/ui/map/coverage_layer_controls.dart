// The coverage filters (the website's): a "Measured in" window and "Drives from". They are the first rows of the map's one Filters
// sheet (map_tools.dart); all state is on [DriveMapModel]. The coverage-growth slider has its own panel (coverage_timeline_slider.dart).
//
// With coverage v2 any of these filters switches the measured layer from the tiles to the `metric=mean` cells for that query,
// and hides the predicted layer (an estimate for today).
import 'package:flutter/material.dart';

import '../../core/coverage_query.dart';
import '../../core/network_coverage.dart';
import '../drive/drive_map_model.dart';
import '../theme.dart';
import 'active_map_definition.dart';

/// The old (pre-v2) best-SNR legend steps, strongest first (same thresholds as [levelFor]).
List<(CoverageLevel, String)> coverageLegend() => const [
  (CoverageLevel.strong, '+5 dB or better'),
  (CoverageLevel.good, '0 to +5'),
  (CoverageLevel.fair, '-5 to 0'),
  (CoverageLevel.weak, 'below -5'),
  (CoverageLevel.unknown, 'heard, signal unknown'),
  (CoverageLevel.none, 'mapped, nothing heard'),
];

/// Time and Drives from, the first two rows of the Filters sheet (option names from the Map Definition's `filters`, the website's).
class CoverageOptionsBody extends StatelessWidget {
  final DriveMapModel model;
  const CoverageOptionsBody({super.key, required this.model});

  @override
  Widget build(BuildContext context) {
    final q = model.coverageQuery;
    final def = ActiveMapDefinition.current;
    final time = def.filter('time'), source = def.filter('source');
    if (!time.available) return const SizedBox.shrink();
    return Column(
      key: const Key('coverage-layer-controls'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FilterChipsRow(
          title: 'Measured in',
          keyPrefix: 'cov-since',
          options: [for (final o in time.options) if (CoverageSince.ofDefinitionId(o.id) != null) (o.id, o.label)],
          selected: q.since.definitionId,
          onPick: (id) => model.setTimeWindow(CoverageSince.ofDefinitionId(id)!),
        ),
        FilterChipsRow(
          title: 'Drives from',
          keyPrefix: 'cov-source',
          options: [for (final o in source.options) if (CoverageSource.values.any((v) => v.wire == o.id)) (o.id, o.label)],
          selected: q.source.wire,
          onPick: (id) => model.coverageQuery = q.copyWith(source: CoverageSource.values.firstWhere((v) => v.wire == id)),
        ),
      ],
    );
  }
}

/// One filter: its name and its choices as chips.
class FilterChipsRow extends StatelessWidget {
  final String title, keyPrefix, selected;
  final List<(String, String)> options;
  final ValueChanged<String> onPick;
  const FilterChipsRow({super.key, required this.title, required this.keyPrefix, required this.options, required this.selected, required this.onPick});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: Gap.m),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: Theme.of(context).textTheme.labelLarge),
      const SizedBox(height: Gap.xs),
      Wrap(spacing: Gap.s, runSpacing: Gap.xs, children: [
        for (final (id, label) in options)
          ChoiceChip(key: Key('$keyPrefix-$id'), showCheckmark: false, label: Text(label), selected: id == selected, onSelected: (_) => onPick(id)),
      ]),
    ]),
  );
}
