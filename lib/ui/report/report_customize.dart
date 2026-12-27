// Customize: what the report shows, what it is compared with, and which part of the drive it covers.
import 'package:flutter/material.dart' hide Ink;

import '../../core/report/report_choices.dart';
import '../../core/report/report_words.dart';
import '../design/app_surfaces.dart';
import '../design/app_widgets.dart' show AppSwitchTile;
import '../theme.dart';
import 'report_parts.dart';

typedef DrivePart = ({DateTime from, DateTime to});

/// [have]: the sections this drive has something for. [comparable]: how many earlier drives it can be compared with. A
/// change shows in the report behind at once.
Future<void> showReportCustomize(
  BuildContext context, {
  required ReportChoices choices,
  required ValueChanged<ReportChoices> onChoices,
  required Set<ReportSection> have,
  required int comparable,
  required DateTime start,
  required DateTime end,
  required DrivePart? part,
  required ValueChanged<DrivePart?> onPart,
  required ReportFmt f,
}) =>
    showAppSheet<void>(
      context,
      detents: const [0.92],
      builder: (_, controller) => _Customize(controller, choices, onChoices, have, comparable, start, end, part, onPart, f),
    );

class _Customize extends StatefulWidget {
  final ScrollController controller;
  final ReportChoices choices;
  final ValueChanged<ReportChoices> onChoices;
  final Set<ReportSection> have;
  final int comparable;
  final DateTime start, end;
  final DrivePart? part;
  final ValueChanged<DrivePart?> onPart;
  final ReportFmt f;
  const _Customize(this.controller, this.choices, this.onChoices, this.have, this.comparable, this.start, this.end, this.part, this.onPart, this.f);
  @override
  State<_Customize> createState() => _CustomizeState();
}

class _CustomizeState extends State<_Customize> {
  late ReportChoices _c = widget.choices;
  late final int _span = widget.end.difference(widget.start).inSeconds;
  late RangeValues _range = RangeValues(
    (widget.part?.from ?? widget.start).difference(widget.start).inSeconds.clamp(0, _span).toDouble(),
    (widget.part?.to ?? widget.end).difference(widget.start).inSeconds.clamp(0, _span).toDouble(),
  );

  void _choose(ReportChoices c) {
    setState(() => _c = c);
    widget.onChoices(c);
  }

  DateTime _at(double s) => s >= _span ? widget.end : widget.start.add(Duration(seconds: s.round()));

  @override
  Widget build(BuildContext context) {
    final n = widget.comparable;
    return ReportSheet(
      controller: widget.controller,
      title: 'Customize',
      children: [
        if (n > 0) ...[
          const ReportLabel('Compare with'),
          ReportSegments<Compare>(
            label: 'Compare with',
            value: n == 1 && _c.compare == Compare.last ? Compare.several : _c.compare,
            options: [if (n > 1) (Compare.several, 'Last $n drives'), (n > 1 ? Compare.last : Compare.several, 'Last drive'), (Compare.none, 'Nothing')],
            onChanged: (v) => _choose(_c.copyWith(compare: v)),
          ),
        ],
        const ReportLabel('Show'),
        for (final x in ReportSection.values)
          if (widget.have.contains(x)) AppSwitchTile(key: Key('report-show-${x.name}'), inset: 0, title: x.label, value: _c.shows(x), onChanged: (on) => _choose(_c.withSection(x, on))),
        if (_span >= 60) ...[
          const ReportLabel('Only this part of the drive'),
          RangeSlider(
            key: const Key('report-part'),
            values: _range,
            max: _span.toDouble(),
            semanticFormatterCallback: (v) => widget.f.time(_at(v)),
            onChanged: (v) {
              if (v.end - v.start >= 30) setState(() => _range = v);
            },
            onChangeEnd: (_) => widget.onPart(_range.start <= 0 && _range.end >= _span ? null : (from: _at(_range.start), to: _at(_range.end))),
          ),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Text(widget.f.time(_at(_range.start)), style: reportLead(context)),
            Text(widget.f.time(_at(_range.end)), style: reportLead(context)),
          ]),
        ],
      ],
    );
  }
}

/// A sheet of the report: its name at the left, Done at the right.
class ReportSheet extends StatelessWidget {
  final ScrollController controller;
  final String title;
  final List<Widget> children;
  const ReportSheet({super.key, required this.controller, required this.title, required this.children});
  @override
  Widget build(BuildContext context) => ListView(
        controller: controller,
        padding: EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.xl + MediaQuery.viewPaddingOf(context).bottom),
        children: [
          Row(children: [
            Expanded(child: Semantics(header: true, child: Text(title, style: Theme.of(context).textTheme.titleLarge))),
            TextButton(key: const Key('report-sheet-done'), onPressed: () => Navigator.of(context).pop(), child: const Text('Done')),
          ]),
          ...children,
        ],
      );
}

class ReportLabel extends StatelessWidget {
  final String text;
  const ReportLabel(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.only(top: Gap.l, bottom: Gap.s), child: Text(text, style: reportLead(context)));
}
