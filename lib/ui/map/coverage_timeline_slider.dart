// "Coverage growth" (the website's name): a panel under the map with the slider (scrub the network-coverage layer back to an "as of" day, play it forward, reset to
// live), opened from the Layers sheet or from the "Coverage as of <date>" chip drawn over the map while it looks back. State lives in CoverageTimelineController.
import 'package:flutter/material.dart';

import '../../core/coverage_timeline.dart';
import '../design/anchored_sheet.dart' show MapPanelHostController;
import '../design/app_surfaces.dart' show showAppSheet;
import '../design/map_panel.dart' show MapPanel;
import '../drive/drive_map_model.dart';
import '../theme.dart';
import 'coverage_timeline_controller.dart';
import 'parts/map_chips.dart' show MapChip;

class CoverageTimelineSlider extends StatefulWidget {
  final DriveMapModel model;
  const CoverageTimelineSlider({super.key, required this.model});

  @override
  State<CoverageTimelineSlider> createState() => _CoverageTimelineSliderState();
}

class _CoverageTimelineSliderState extends State<CoverageTimelineSlider> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.model.timeline.ensureLoaded();
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final model = widget.model;
    final tl = model.timeline;
    return Padding(
      key: const Key('coverage-timeline'),
      padding: const EdgeInsets.only(bottom: Gap.s),
      child: ListenableBuilder(
        listenable: Listenable.merge([tl, model.state]),
        builder: (context, _) {
          final sc = tl.scale;
          Widget note(String text, {Key? key}) => Text(text, key: key, style: t.textTheme.bodySmall);
          Widget body;
          if (tl.load == TimelineLoad.loading || tl.load == TimelineLoad.idle) {
            body = note('Loading the timeline…', key: const Key('timeline-loading'));
          } else if (tl.load == TimelineLoad.empty) {
            body = note('No growth history yet for ${model.state.viewingRegion?.name ?? 'this region'}', key: const Key('timeline-empty'));
          } else if (tl.load == TimelineLoad.single) {
            body = note('Only one day of data so far', key: const Key('timeline-single'));
          } else if (sc == null) {
            // Reserved for a real failure (no answer, an error status): never for a region that simply has little data.
            body = Row(children: [
              Expanded(child: note("Couldn't load the timeline. Check the connection.", key: const Key('timeline-unavailable'))),
              TextButton(key: const Key('timeline-retry'), onPressed: tl.ensureLoaded, child: const Text('Retry')),
            ]);
          } else {
            final i = tl.index;
            final live = tl.isLive;
            body = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    IconButton(
                      key: const Key('timeline-play'),
                      tooltip: tl.playing ? 'Pause' : 'Play coverage growth',
                      visualDensity: VisualDensity.compact,
                      icon: Icon(tl.playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                      onPressed: tl.playing ? tl.pause : tl.play,
                    ),
                    Expanded(
                      child: Slider(
                        key: const Key('timeline-slider'),
                        min: 0,
                        max: sc.liveIndex.toDouble(),
                        divisions: sc.liveIndex,
                        value: i.toDouble().clamp(0, sc.liveIndex.toDouble()),
                        label: live ? 'Live' : timelineDayLabel(sc.dayAt(i)),
                        onChanged: (v) {
                          tl.pause();
                          tl.scrubTo(v.round());
                        },
                      ),
                    ),
                    TextButton(
                      key: const Key('timeline-live'),
                      onPressed: live ? null : tl.reset,
                      child: const Text('Live'),
                    ),
                  ],
                ),
                Text(
                  live ? 'Live (first data ${timelineDayLabel(sc.first)})' : 'Showing coverage through ${timelineDayLabel(sc.dayAt(i))} (UTC)',
                  key: const Key('timeline-status'),
                  style: t.textTheme.bodySmall,
                ),
                if (!live) _stateNote(model, sc.dayAt(i), t),
              ],
            );
          }
          return body;
        },
      ),
    );
  }

  Widget _stateNote(DriveMapModel model, DateTime day, ThemeData t) {
    final s = model.state;
    String? text;
    Key key = const Key('timeline-note');
    if (s.networkCoverageLoading) {
      text = 'Loading coverage…';
      key = const Key('timeline-note-loading');
    } else if (s.networkCoverageFailed) {
      text = "Offline or the server didn't answer: the map may not match this date.";
      key = const Key('timeline-note-offline');
    } else if (model.networkCells.isEmpty) {
      text = 'No coverage measured before ${timelineDayLabel(day.add(const Duration(days: 1)))}.';
      key = const Key('timeline-note-empty');
    }
    return text == null ? const SizedBox.shrink() : Padding(padding: const EdgeInsets.only(top: 2), child: Text(text, key: key, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.error)));
  }
}

/// Opens [CoverageTimelineSlider] over the live map: in the map's panel slot ([host]), else as a non-modal sheet. Measured
/// coverage is what grows, so it is switched on.
void showCoverageGrowth(BuildContext context, DriveMapModel model, {MapPanelHostController? host}) {
  if (!model.layerState.isOn('measured')) model.setLayer('measured', true);
  final body = Padding(padding: const EdgeInsets.symmetric(horizontal: Gap.l), child: CoverageTimelineSlider(model: model));
  if (host != null) {
    host.show(
      id: kGrowthPanelId,
      builder: (ctx) => MapPanel(
        id: kGrowthPanelId,
        title: kGrowthTitle,
        leading: const Icon(Icons.history_rounded, size: 18),
        bottomSafe: false,
        onClose: () => host.close(kGrowthPanelId),
        child: body,
      ),
    );
    return;
  }
  showAppSheet<void>(
    context,
    detents: const [0.3],
    modal: false,
    builder: (ctx, c) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.s), child: Text(kGrowthTitle, style: Theme.of(ctx).textTheme.titleLarge)),
          body,
        ],
      ),
    ),
  );
}

/// The website's name for it.
const String kGrowthTitle = 'Coverage growth';
const String kGrowthPanelId = 'drive.growth';

/// "Coverage as of Oct 18, 2026" over the map while it looks back; a tap goes back to live. Nothing at live.
class CoverageAsOfBadge extends StatelessWidget {
  final DriveMapModel model;
  const CoverageAsOfBadge({super.key, required this.model});

  /// The badge shows now (the map leaves no gap for it otherwise).
  static bool shows(DriveMapModel m) => m.layerState.isOn('measured') && m.timeline.asOfLabel != null;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: model.timeline,
      builder: (context, _) => !shows(model)
          ? const SizedBox.shrink()
          : MapClearChip(key: const Key('coverage-as-of'), text: model.timeline.asOfLabel!, hint: 'Back to live', onClear: model.timeline.reset),
    );
  }
}

/// A state the person set that hides part of the map, in words on the map, with a cross that ends it.
class MapClearChip extends StatelessWidget {
  final String text, hint;
  final VoidCallback onClear;
  const MapClearChip({super.key, required this.text, required this.hint, required this.onClear});

  @override
  Widget build(BuildContext context) => MapChip(
    semanticsLabel: '$text. $hint',
    chevron: false,
    onTap: onClear,
    label: Row(mainAxisSize: MainAxisSize.min, children: [
      Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis)),
      const SizedBox(width: 6),
      const Icon(Icons.close_rounded, size: 15),
    ]),
  );
}
