// The map's inspector for a tapped cell, ping or repeater: the transient MapPanel `drive.inspect` (design/map_panel.dart),
// sitting directly above the map's persistent panel. It opens COLLAPSED to its header (what was tapped and what the link
// lines found) so the map stays the focus, and the person opens it for the figures. Fit and Close live in its header.
// It stays as the person left it until they close it or tap something else: the car moving never locks it (build 76).
import 'package:flutter/material.dart';

import '../../core/analyze_model.dart' show formatInt;
import '../../core/map_links.dart';
import '../../core/repeater_reach.dart';
import '../design/map_panel.dart';
import '../theme.dart';
import 'cell_sheet.dart' show lastSeenText;
import 'map_layers.dart' show formatSnrShort;

class MapInfoPanel extends StatelessWidget {
  final String title;

  /// One line under the title: the link result, "Finding links…", or the failure.
  final String summary;

  /// The open panel's first line, in full; null = [summary], empty = none ([body] says it).
  final String? line;
  final bool busy;
  final Widget body;
  final VoidCallback? onFit;
  final VoidCallback onClose;

  /// A small marker next to the title (the "Owned by you" chip), shown even while the panel is collapsed.
  final Widget? badge;

  /// False when the panel sits on top of another panel that already clears the tab bar and the home indicator.
  final bool bottomSafe;

  /// The controller of the panel's one scroll view (the summary, the Fit button and [body] scroll together).
  final ScrollController? scrollController;
  const MapInfoPanel({
    super.key,
    required this.title,
    required this.summary,
    this.line,
    required this.busy,
    required this.body,
    required this.onClose,
    this.onFit,
    this.badge,
    this.bottomSafe = true,
    this.scrollController,
  });

  /// The links on the map, and the panel folded to its header: open, it covered them.
  void _fit(BuildContext context) {
    MapPanel.collapse(context);
    onFit?.call();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final dim = t.textTheme.labelMedium?.copyWith(color: t.colorScheme.onSurfaceVariant);
    return MapPanel(
      id: kInspectPanelId,
      title: title,
      badge: badge,
      leading: busy
          ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
          : Icon(Icons.share_location_rounded, size: 18, color: MeshSonarColors.of(context).linkLine),
      status: Text(summary, key: const Key('info-panel-summary')),
      action: onFit == null
          ? null
          : Builder(
              builder: (context) => IconButton(
                key: const Key('link-fit'),
                tooltip: 'Show all links',
                constraints: const BoxConstraints(minWidth: kMapPanelRow, minHeight: kMapPanelRow),
                icon: const Icon(Icons.fit_screen_rounded, size: 20),
                onPressed: () => _fit(context),
              ),
            ),
      onClose: onClose,
      initialState: MapPanelState.collapsed,
      bottomSafe: bottomSafe,
      headerKey: const Key('info-panel-header'),
      bodyKey: const Key('info-panel-body'),
      closeKey: const Key('link-clear'),
      // One scroll view for everything under the header (build 77): at the largest text sizes the summary, the Fit button
      // and the figures are taller than the room above the Drive dock, and a fixed part above a scrolling body overflowed
      // (AX3, iPhone 18 Pro: 224 px). [body] must not scroll itself; at normal sizes it all fits and nothing moves.
      child: SingleChildScrollView(
        controller: scrollController,
        child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The header's one line in full.
          if (line != '') Padding(padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.xs), child: line == null ? Text(summary, style: dim) : Text(line!, key: const Key('info-panel-line'), style: t.textTheme.titleMedium)),
          // The one thing to do here as a full-width 48 pt button (build 76; it was only the small icon in the header).
          if (onFit != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.l, Gap.xs, Gap.l, Gap.s),
              child: Builder(
                builder: (context) => FilledButton.tonalIcon(
                  key: const Key('link-fit-button'),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  onPressed: () => _fit(context),
                  icon: const Icon(Icons.fit_screen_rounded, size: 20),
                  label: const Text('Show all links on the map'),
                ),
              ),
            ),
          body,
        ],
        ),
      ),
    );
  }
}

/// The inspector body for a tapped repeater: what every driver's data says about it, then its own details. Does not scroll
/// itself ([MapInfoPanel] scrolls it).
class RepeaterInspectorBody extends StatelessWidget {
  /// Null while the reach figures are not asked for or still loading: only the repeater's own details show.
  final ReachTotals? totals;
  final bool showReach;
  final int cells;
  final String Function(double km) distance;
  final Widget details;
  const RepeaterInspectorBody({super.key, required this.showReach, required this.totals, required this.cells, required this.distance, required this.details});

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showReach) RepeaterReachStats(totals: totals, cells: cells, distance: distance),
          details,
        ],
      );
}

/// The transient panel id of the map inspector.
const String kInspectPanelId = 'drive.inspect';

/// What every driver's public data says about one repeater (repeater-reach totals), as plain rows.
class RepeaterReachStats extends StatelessWidget {
  final ReachTotals? totals;
  final int cells;
  final String Function(double km) distance;
  const RepeaterReachStats({super.key, required this.totals, required this.cells, required this.distance});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final tot = totals;
    Widget row(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(child: Text(label, style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant))),
          Text(value, style: t.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
        ],
      ),
    );
    if (tot == null || tot.heardPings == 0) {
      return Padding(
        key: const Key('reach-stats'),
        padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, Gap.s),
        child: Text(
          'No MeshSonar drive has heard this repeater yet.',
          style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant),
        ),
      );
    }
    return Padding(
      key: const Key('reach-stats'),
      padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, Gap.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Heard by MeshSonar drivers', style: t.textTheme.titleSmall),
          row('Cells', formatInt(cells)),
          row('Pings heard', formatInt(tot.heardPings)),
          // Two plain rows (build 76; "Drives / drivers  3 / 2" took a second read).
          row('Drives', formatInt(tot.drives)),
          row('Drivers', formatInt(tot.drivers)),
          row('Best SNR', tot.bestSnr == null ? '-' : '${formatSnrShort(tot.bestSnr!)} dB'),
          row('Median SNR', tot.medianSnr == null ? '-' : '${formatSnrShort(tot.medianSnr!)} dB'),
          if (tot.farthestKm != null) row('Farthest heard', distance(tot.farthestKm!)),
          if (tot.lastHeardAt != null) row('Last ping heard', lastSeenText(tot.lastHeardAt!.toIso8601String())),
        ],
      ),
    );
  }
}

/// The repeaters heard in a cell, most pings first, each with its SNR (the text twin of the lines on the map).
class CellRepeaterList extends StatelessWidget {
  final List<LinkEnd> ends;
  const CellRepeaterList({super.key, required this.ends});

  @override
  Widget build(BuildContext context) {
    if (ends.isEmpty) return const SizedBox.shrink();
    final t = Theme.of(context);
    return Padding(
      key: const Key('cell-repeater-list'),
      padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, Gap.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Repeaters heard here', style: t.textTheme.titleSmall),
          for (final e in ends)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Expanded(child: Text(e.name ?? e.id, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  Text('${e.pings} ping${e.pings == 1 ? '' : 's'}', style: t.textTheme.bodySmall),
                  const SizedBox(width: Gap.s),
                  SizedBox(
                    width: 64,
                    child: Text(
                      linkSnrLabel(e.snr) ?? '-',
                      textAlign: TextAlign.end,
                      style: t.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
