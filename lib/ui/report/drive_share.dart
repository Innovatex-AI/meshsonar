// Share a drive: the picture for a text, the PDF and the spreadsheet, made on the phone. The start and end of the drive are
// left out unless the person shows them, and privacy zones always. The drive's own file, for uploading it again, has the
// exact track and stands apart at the bottom.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart' hide Ink;
import 'package:flutter/services.dart' show rootBundle;

import '../../core/drive_analysis.dart' show hiddenPlaces;
import '../../core/report/report_choices.dart';
import '../../core/report/report_model.dart';
import '../../core/report/report_pdf_pages.dart';
import '../../core/report/report_pdf_writer.dart';
import '../../core/report/report_picture.dart';
import '../../core/report/report_scenes.dart' show MapMode, driveScene;
import '../../core/report/report_spreadsheet.dart';
import '../../core/report/shapes.dart' show Drawing;
import '../../core/time_format.dart' as tf;
import '../app.dart' show AppScope;
import '../design/app_surfaces.dart';
import '../design/app_widgets.dart' show AppSwitchTile;
import '../map/coverage_map.dart' show CoverageMap;
import '../onboarding/ui_prefs.dart' show uiPrefsFor;
import '../theme.dart';
import 'drive_report_screen.dart' show loadReportView;
import 'report_customize.dart' show ReportLabel, ReportSheet;
import 'report_draw.dart';
import 'report_maps.dart';
import 'report_parts.dart';
import 'report_view.dart';

/// Meters left out at each end of a shared drive; more when the person's own setting is more.
const double kHideEndsM = 500;

/// The model of what is shared. Throws when the privacy zones could not be read: then nothing may leave the phone.
Future<ReportModel> sharedModel(ReportView v, {required bool hideEnds}) async {
  final zones = v.app.privacyZones, gate = await zones.ensureLoaded();
  if (!gate.loaded) throw StateError('The privacy zones could not be read.');
  final hidden = hiddenPlaces(v.d.pings, trimM: hideEnds ? math.max(kHideEndsM, zones.trimM.toDouble()) : 0, zones: zones.zones);
  return ReportModel.build(v.d, h3: CoverageMap.hexEngine, units: v.f.units, hidden: hidden, from: v.from, to: v.to);
}

enum ReportFile {
  picture('Picture, for texts'),
  pdf('PDF, the full report'),
  sheet('Spreadsheet, every ping');

  final String label;
  const ReportFile(this.label);
}

String _day(DateTime t) {
  final w = tf.wallClock(t);
  return '${w.year}-${'${w.month}'.padLeft(2, '0')}-${'${w.day}'.padLeft(2, '0')}';
}

/// Makes one of the files. [r]: the PDF of that repeater only.
Future<File> makeReportFile(ReportView v, ReportModel m, ReportFile kind, {required ReportInks Function() pictureInks, required List<int> signal, ReportRepeater? r}) async {
  final dir = await v.app.services.exportDir(), day = _day(m.start);
  File named(String n) => File('${dir.path}/$n');
  switch (kind) {
    case ReportFile.sheet:
      return named('drive-$day.csv').writeAsString(reportCsv(m, v.d, v.f), flush: true);
    case ReportFile.picture:
      final image = await drawingImage(await reportPicture(m, v.d, v.f, v.title, stillsFor(dark: true)), pictureInks());
      try {
        final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        return await named('drive-$day.png').writeAsBytes(png.buffer.asUint8List(), flush: true);
      } finally {
        image.dispose();
      }
    case ReportFile.pdf:
      final fonts = await Future.wait([for (final n in const ['sans-400', 'sans-600', 'mono-500']) rootBundle.load('assets/fonts/pdf/ibm-plex-$n.ttf')]);
      final writer = ReportPdfWriter(sans: fonts[0], bold: fonts[1], mono: fonts[2]);
      final input = PdfInput(d: v.d, m: m, f: v.f, choices: v.choices, title: v.title, still: stillsFor(dark: false, forPdf: true), text: writer);
      final pages = r == null ? await reportPdf(input) : await oneRepeaterPdf(r, input);
      final Uint8List bytes = await writer.write(pages, inks: paperInks(signal), title: r == null ? '${v.title}, ${v.f.dateYear(m.start)}' : r.label);
      final safe = r == null ? 'drive-report' : r.label.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
      return named('${safe.isEmpty ? 'repeater' : safe}-$day.pdf').writeAsBytes(bytes, flush: true);
  }
}

/// The Share sheet of an open report.
Future<void> showReportShare(BuildContext context, ReportView v, {ValueChanged<ReportChoices>? onChoices}) =>
    showAppSheet<void>(context, detents: const [0.92], builder: (_, c) => _Share(controller: c, view: Future.value(v), onChoices: onChoices));

/// The same, for one repeater.
Future<void> shareRepeaterReport(BuildContext context, ReportView v, ReportRepeater r) =>
    showAppSheet<void>(context, detents: const [0.5, 0.92], builder: (_, c) => _Share(controller: c, view: Future.value(v), repeater: r.id));

/// The same from the list of drives and the drive's own page, where the report is not open.
Future<void> showDriveShareSheet(BuildContext context, String sessionId) {
  final s = AppScope.read(context);
  return showAppSheet<void>(context, detents: const [0.92], builder: (_, c) => _Share(controller: c, view: loadReportView(s, sessionId)));
}

class _Share extends StatefulWidget {
  final ScrollController controller;
  final Future<ReportView> view;
  final String? repeater;
  final ValueChanged<ReportChoices>? onChoices;
  const _Share({required this.controller, required this.view, this.repeater, this.onChoices});
  @override
  State<_Share> createState() => _ShareState();
}

class _ShareState extends State<_Share> {
  ReportView? _v;
  ReportModel? _m;
  Drawing? _preview;
  late ReportChoices _c;
  ReportFile? _busy;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    widget.view.then((v) {
      if (!mounted) return;
      _v = v;
      _c = v.choices.copyWith(hideEnds: true);
      unawaited(_build());
    }, onError: (Object _) {
      if (mounted) setState(() => _failed = true);
    });
  }

  ReportView get _view => ReportView(app: _v!.app, sessionId: _v!.sessionId, title: _v!.title, d: _v!.d, m: _v!.m, f: _v!.f, choices: _c, onPhone: _v!.onPhone, from: _v!.from, to: _v!.to);

  Future<void> _build() async {
    final hide = _c.hideEnds;
    setState(() {
      _m = null;
      _preview = null;
      _failed = false;
    });
    try {
      final m = await sharedModel(_view, hideEnds: hide);
      if (!mounted || hide != _c.hideEnds) return;
      setState(() => _m = m);
      if (widget.repeater != null) return;
      final d = await reportPicture(m, _v!.d, _v!.f, _v!.title, stillsFor(dark: true));
      if (mounted && hide == _c.hideEnds) setState(() => _preview = d);
    } catch (e) {
      _v!.app.diagnostics.add('Sharing a drive report: $e');
      if (mounted) setState(() => _failed = true);
    }
  }

  void _choose(ReportChoices c) {
    final again = c.hideEnds != _c.hideEnds;
    setState(() => _c = c);
    final keep = widget.onChoices;
    keep == null ? unawaited(uiPrefsFor(_v!.app).setDriveReport(c.encode())) : keep(c);
    if (again) unawaited(_build());
  }

  Future<void> _send(ReportFile kind) async {
    final m = _m, v = _view, palette = MeshSonarColors.of(context).palette, id = widget.repeater;
    if (m == null || _busy != null) return;
    setState(() {
      _busy = kind;
      _failed = false;
    });
    try {
      final r = id == null ? null : m.repeaters.where((x) => x.id == id).firstOrNull;
      final file = await makeReportFile(v, m, kind, pictureInks: () => ReportInks.picture(palette), signal: paperSignal(palette), r: r);
      await v.app.services.shareFile(file);
    } catch (e) {
      v.app.diagnostics.add('Sharing a drive report as ${kind.name}: $e');
      if (mounted) setState(() => _failed = true);
    }
    if (mounted) setState(() => _busy = null);
  }

  @override
  Widget build(BuildContext context) {
    final v = _v, m = _m, one = widget.repeater != null, d = _preview;
    if (v == null) {
      return ReportSheet(controller: widget.controller, title: 'Share', children: [
        if (_failed) const ReportNote('This drive could not be read.') else const Padding(padding: EdgeInsets.all(Gap.xl), child: Center(child: CircularProgressIndicator())),
      ]);
    }
    final empty = v.m.points.isEmpty;
    final noPlace = m != null && !empty && driveScene(m, MapMode.signal, v.f).scene.bounds == null;
    return ReportSheet(controller: widget.controller, title: 'Share', children: [
      if (!one && !empty) _preview0(d),
      if (empty) const ReportNote('Nothing was recorded on this drive.'),
      if (!empty) ...[
        const ReportLabel('Send as'),
        for (final (i, k) in (one ? const [ReportFile.pdf] : ReportFile.values).indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: Gap.s),
            child: _button(k, one ? 'PDF of this repeater' : k.label, first: i == 0, on: m != null && _busy == null),
          ),
        if (_failed) Semantics(liveRegion: true, child: const ReportNote('That did not work. Check your connection and try again.')),
        if (!one) ...[
          const ReportLabel('Repeaters in the PDF'),
          ReportSegments<RepeaterPages>(
            label: 'Repeaters in the PDF',
            value: _c.repeaters,
            options: [for (final p in RepeaterPages.values) (p, p.label)],
            onChanged: (p) => _choose(_c.copyWith(repeaters: p)),
          ),
        ],
        const SizedBox(height: Gap.s),
        AppSwitchTile(key: const Key('report-hide-ends'), inset: 0, title: 'Hide start and end of the drive', value: _c.hideEnds, onChanged: _busy != null ? null : (on) => _choose(_c.copyWith(hideEnds: on))),
        ReportNote('${noPlace ? 'This whole drive is within the hidden part, so it is shared without a map. ' : ''}Privacy zones are always cut out. Both apply to ${one ? 'the PDF' : 'the picture, the PDF and the spreadsheet'}.'),
      ],
      if (!one && v.onPhone) ...[
        const SizedBox(height: Gap.l),
        ReportLink('Drive file, for uploading it again', key: const Key('share-drive-file'), onTap: () => unawaited(v.app.exportAndShare(v.sessionId))),
        Text('It has your exact track, also at hidden places.', style: reportLead(context)),
      ],
    ]);
  }

  Widget _button(ReportFile k, String label, {required bool first, required bool on}) {
    final key = Key('report-send-${k.name}'), text = Text(_busy == k ? 'Making it' : label), go = on ? () => unawaited(_send(k)) : null;
    const size = Size.fromHeight(48);
    return first
        ? FilledButton(key: key, style: FilledButton.styleFrom(minimumSize: size, alignment: Alignment.centerLeft), onPressed: go, child: text)
        : OutlinedButton(key: key, style: OutlinedButton.styleFrom(minimumSize: size, alignment: Alignment.centerLeft), onPressed: go, child: text);
  }

  Widget _preview0(Drawing? d) {
    final c = Theme.of(context).colorScheme, inks = ReportInks.picture(MeshSonarColors.of(context).palette);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: DecoratedBox(
          decoration: BoxDecoration(border: Border.all(color: c.outlineVariant), borderRadius: BorderRadius.circular(Corners.card)),
          child: d == null
              ? AspectRatio(aspectRatio: 0.72, child: Center(child: Text(_failed ? '' : 'Drawing the picture', style: reportLead(context))))
              : Semantics(
                  key: const Key('report-preview'),
                  label: 'The picture that is sent',
                  image: true,
                  child: AspectRatio(aspectRatio: d.w / d.h, child: FittedBox(child: CustomPaint(size: Size(d.w, d.h), painter: ShapePainter(d, inks)))),
                ),
        ),
      ),
    );
  }
}
