// The drive report's building blocks: the page, a card, the tiles, a color key, lists of facts and tables.
import 'dart:math' as math;

import 'package:flutter/material.dart' hide Ink;

import '../../core/report/report_scenes.dart' show KeyItem;
import '../../core/report/report_words.dart' show Fact, Tile;
import '../../core/report/shapes.dart' show Ink;
import '../design/app_haptics.dart';
import '../design/tokens.dart' show Hit;
import '../theme.dart';
import 'report_draw.dart';

const double _wide = 760;

/// A page of the report. [trailing] stands at the right of its bar.
class ReportPage extends StatelessWidget {
  final String title;
  final List<Widget> trailing;
  final List<Widget> children;
  const ReportPage({super.key, required this.title, this.trailing = const [], required this.children});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(title), centerTitle: false, actions: [...trailing, const SizedBox(width: Gap.xs)]),
        body: SafeArea(
          top: false,
          bottom: false,
          child: LayoutBuilder(builder: (context, box) {
            final side = math.max(Gap.m, (box.maxWidth - 1100) / 2);
            return ListView(
              key: const Key('report-list'),
              padding: EdgeInsets.fromLTRB(side, Gap.xs, side, Gap.xl + MediaQuery.viewPaddingOf(context).bottom),
              children: children,
            );
          }),
        ),
      );
}

/// Cards one under the other on a phone; two columns on a tablet, except those in [wide].
class ReportCards extends StatelessWidget {
  final List<Widget> children;
  const ReportCards({super.key, required this.children});

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        Widget stack(List<Widget> c) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: c);
        if (box.maxWidth < _wide) return stack(children);
        final rows = <Widget>[];
        var left = <Widget>[], right = <Widget>[];
        void flush() {
          if (left.isEmpty) return;
          rows.add(right.isEmpty
              ? left.single
              : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: stack(left)), const SizedBox(width: Gap.s), Expanded(child: stack(right))]));
          left = [];
          right = [];
        }

        for (final c in children) {
          if (c is ReportCard && c.wide) {
            flush();
            rows.add(c);
          } else {
            (left.length <= right.length ? left : right).add(c);
          }
        }
        flush();
        return stack(rows);
      });
}

class ReportCard extends StatelessWidget {
  final String title;
  final String? lead;
  final Widget? aside;
  final List<Widget> children;

  /// Across both columns of a tablet.
  final bool wide;
  const ReportCard({super.key, required this.title, this.lead, this.aside, this.wide = false, required this.children});

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final heading = Semantics(header: true, child: Text(title, style: reportTitle(context)));
    return Container(
      margin: const EdgeInsets.only(top: Gap.s),
      padding: const EdgeInsets.all(Gap.m),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(Corners.card), border: Border.all(color: c.outlineVariant)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (aside == null) heading else SizedBox(width: double.infinity, child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: Gap.s, runSpacing: Gap.xs, children: [heading, aside!])),
        if (lead != null && lead!.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2), child: Text(lead!, style: reportLead(context))),
        const SizedBox(height: Gap.s),
        ...children,
      ]),
    );
  }
}

TextStyle reportTitle(BuildContext context) => Theme.of(context).textTheme.titleSmall!.copyWith(fontSize: 15, fontWeight: FontWeight.w600);
TextStyle reportLead(BuildContext context) => Theme.of(context).textTheme.bodySmall!.copyWith(fontSize: 13, height: 1.35, color: Theme.of(context).colorScheme.onSurfaceVariant);
TextStyle reportNumber(BuildContext context, {double size = 13}) => TextStyle(fontFamily: kReportMono, fontWeight: FontWeight.w500, fontSize: size, color: Theme.of(context).colorScheme.onSurface);

class ReportNote extends StatelessWidget {
  final String text;
  const ReportNote(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.only(top: Gap.s), child: Text(text, style: reportLead(context)));
}

/// Orange words that do something.
class ReportLink extends StatelessWidget {
  final String text;
  final VoidCallback? onTap;

  /// A source or a credit: gray and small.
  final bool quiet;
  const ReportLink(this.text, {super.key, required this.onTap, this.quiet = false});
  @override
  Widget build(BuildContext context) => TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(padding: EdgeInsets.zero, alignment: Alignment.centerLeft, minimumSize: const Size(Hit.min, Hit.min), foregroundColor: quiet ? Theme.of(context).colorScheme.onSurfaceVariant : null, textStyle: TextStyle(fontSize: quiet ? 12 : 14, fontWeight: quiet ? FontWeight.w400 : FontWeight.w600)),
        child: Text(text),
      );
}

/// A choice between a few words, the picked one orange.
class ReportSegments<T> extends StatelessWidget {
  final String label;
  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;
  const ReportSegments({super.key, required this.label, required this.value, required this.options, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Semantics(
      label: label,
      container: true,
      explicitChildNodes: true,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Container(
          decoration: BoxDecoration(border: Border.all(color: c.outlineVariant), borderRadius: BorderRadius.circular(Corners.button)),
          clipBehavior: Clip.antiAlias,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            for (final (v, text) in options)
              Semantics(
                button: true,
                selected: v == value,
                child: InkWell(
                  onTap: () {
                    AppHaptics.selection();
                    onChanged(v);
                  },
                  child: Container(
                    color: v == value ? c.primary : null,
                    alignment: Alignment.center,
                    constraints: const BoxConstraints(minHeight: 36),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: Gap.xs),
                    child: Text(text, style: TextStyle(fontSize: 13, fontWeight: v == value ? FontWeight.w600 : FontWeight.w400, color: v == value ? c.onPrimary : c.onSurfaceVariant)),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// The headline numbers: two across on a phone, three or six where there is room.
class ReportTiles extends StatelessWidget {
  final List<Tile> tiles;
  const ReportTiles(this.tiles, {super.key});

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final large = MediaQuery.textScalerOf(context).scale(10) > 14;
        final n = large ? (box.maxWidth < _wide ? 1 : 2) : (box.maxWidth >= 900 ? math.min(6, tiles.length) : (box.maxWidth >= 560 && tiles.length != 4 ? 3 : 2));
        return Column(children: [
          for (var i = 0; i < tiles.length; i += n)
            Padding(
              padding: const EdgeInsets.only(top: Gap.s),
              child: IntrinsicHeight(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  for (var j = i; j < i + n; j++) ...[
                    if (j > i) const SizedBox(width: Gap.s),
                    Expanded(child: j < tiles.length ? _Tile(tiles[j]) : const SizedBox.shrink()),
                  ],
                ]),
              ),
            ),
        ]);
      });
}

class _Tile extends StatelessWidget {
  final Tile t;
  const _Tile(this.t);
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return MergeSemantics(
      child: Container(
        padding: const EdgeInsets.fromLTRB(Gap.m, 10, Gap.s, 10),
        decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(Corners.card), border: Border.all(color: c.outlineVariant)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t.label, style: reportTitle(context).copyWith(fontSize: 13)),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text.rich(TextSpan(children: [
              TextSpan(text: t.value, style: reportNumber(context, size: 24)),
              if (t.unit.isNotEmpty) TextSpan(text: ' ${t.unit}', style: reportNumber(context, size: 13).copyWith(color: c.onSurfaceVariant)),
            ])),
          ),
          const SizedBox(height: Gap.xs),
          for (final l in t.lines) Text(l, style: reportLead(context).copyWith(fontSize: 12)),
        ]),
      ),
    );
  }
}

class ReportKey extends StatelessWidget {
  final List<KeyItem> items;
  const ReportKey(this.items, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: Gap.s),
        child: Wrap(spacing: Gap.m, runSpacing: Gap.xs, children: [
          for (final i in items) Row(mainAxisSize: MainAxisSize.min, children: [InkDot(i.ink, ring: i.ring), const SizedBox(width: 5), Text(i.label, style: reportLead(context).copyWith(fontSize: 12))]),
        ]),
      );
}

class InkDot extends StatelessWidget {
  final Ink ink;
  final bool ring;
  const InkDot(this.ink, {super.key, this.ring = false});
  @override
  Widget build(BuildContext context) {
    final color = ReportInks.of(context)[ink];
    return Container(width: 8, height: 8, decoration: BoxDecoration(shape: BoxShape.circle, color: ring ? null : color, border: ring ? Border.all(color: color, width: 1.4) : null));
  }
}

/// Names on the left, what was measured on the right.
class ReportFacts extends StatelessWidget {
  final List<Fact> facts;
  const ReportFacts(this.facts, {super.key});
  @override
  Widget build(BuildContext context) {
    final line = Theme.of(context).colorScheme.outlineVariant;
    Widget column(Iterable<Fact> of, double width) => Column(children: [
          for (final (name, value) in of)
            MergeSemantics(
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 7),
                decoration: BoxDecoration(border: Border(bottom: BorderSide(color: line))),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: Text(name, style: reportLead(context))),
                  const SizedBox(width: Gap.m),
                  ConstrainedBox(constraints: BoxConstraints(maxWidth: width * 0.62), child: Text(value, textAlign: TextAlign.end, style: reportLead(context).copyWith(color: Theme.of(context).colorScheme.onSurface))),
                ]),
              ),
            ),
        ]);
    return LayoutBuilder(builder: (context, box) {
      if (box.maxWidth < _wide) return column(facts, box.maxWidth);
      final half = (facts.length / 2).ceil(), w = (box.maxWidth - Gap.xl) / 2;
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: column(facts.take(half), w)), const SizedBox(width: Gap.xl), Expanded(child: column(facts.skip(half), w))]);
    });
  }
}

/// One place in a table: the text, a quieter addition, a colored dot before it.
class ReportCell {
  final String text;
  final String? dim;
  final Ink? dot;
  const ReportCell(this.text, {this.dim, this.dot});
}

/// A table whose first column takes what the numbers leave. A row with [onTap] opens something.
class ReportTable extends StatelessWidget {
  final List<String> heads;

  /// How many columns from the left hold words.
  final int words;
  final List<(List<ReportCell>, VoidCallback?)> rows;

  /// The first column in gray: it names a figure, not a thing.
  final bool quiet;
  const ReportTable({super.key, required this.heads, required this.rows, this.words = 1, this.quiet = false});

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    Widget pad(Widget child, int i, {bool head = false}) => Padding(
          padding: EdgeInsets.only(top: head ? Gap.xs : 9, bottom: head ? 6 : 9, left: i == 0 ? 0 : 10),
          child: Align(alignment: i < words ? Alignment.centerLeft : Alignment.centerRight, widthFactor: i == 0 ? null : 1, child: child),
        );
    // Beyond this size the numbers would leave the names no room.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.35,
      child: Table(
        columnWidths: {0: const FlexColumnWidth(), for (var i = 1; i < heads.length; i++) i: const IntrinsicColumnWidth()},
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        border: TableBorder(horizontalInside: BorderSide(color: c.outlineVariant)),
        children: [
          TableRow(children: [for (final (i, h) in heads.indexed) pad(Text(h, style: reportLead(context).copyWith(fontSize: 12)), i, head: true)]),
          for (final (cells, onTap) in rows)
            TableRow(children: [
              for (final (i, x) in cells.indexed)
                TableRowInkWell(
                  onTap: onTap,
                  child: pad(
                    i < words
                        ? Text(_breakable(x.text), semanticsLabel: x.text, style: reportLead(context).copyWith(color: i == 0 && quiet ? null : c.onSurface))
                        : Row(mainAxisSize: MainAxisSize.min, children: [
                            if (x.dot != null) ...[InkDot(x.dot!), const SizedBox(width: 6)],
                            Text(x.text, style: reportNumber(context)),
                            if (x.dim != null) Text(' ${x.dim}', style: reportNumber(context, size: 12).copyWith(color: c.onSurfaceVariant)),
                          ]),
                    i,
                  ),
                ),
            ]),
        ],
      ),
    );
  }
}

/// A long repeater name breaks after a dot or a slash, not in the middle of a word.
String _breakable(String s) => s.replaceAllMapped(RegExp(r'[./](?=\S)'), (m) => '${m[0]}\u200B');

/// A long table that starts short. [rows] is only asked for the rows shown.
class LongTable extends StatefulWidget {
  final List<String> heads;
  final int words, first, length;
  final (List<ReportCell>, VoidCallback?) Function(int i) row;
  const LongTable({super.key, required this.heads, this.words = 1, required this.first, required this.length, required this.row});
  @override
  State<LongTable> createState() => _LongTableState();
}

class _LongTableState extends State<LongTable> {
  late int _n = widget.first;
  static const int _step = 200;

  @override
  Widget build(BuildContext context) {
    final n = math.min(_n, widget.length), rest = widget.length - n;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ReportTable(heads: widget.heads, words: widget.words, rows: [for (var i = 0; i < n; i++) widget.row(i)]),
      if (rest > 0) ReportLink(rest <= _step ? 'Show all ${widget.length}' : 'Show $_step more', onTap: () => setState(() => _n = n + math.min(rest, _step))),
    ]);
  }
}
