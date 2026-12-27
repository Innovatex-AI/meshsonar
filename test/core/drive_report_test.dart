// The drive report's model, words, charts, PDF and spreadsheet, and above all what a shared report must not give away.
// The website's twin is src/components/me/drive-report/report.test.ts (meshcore-insights): the same drive, the same numbers.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:h3_ffi/h3_ffi.dart';
import 'package:meshsonar/core/drive_stats.dart' show DriveStats;
import 'package:meshsonar/core/drive_analysis.dart';
import 'package:meshsonar/core/driver_account.dart';
import 'package:meshsonar/core/heard.dart';
import 'package:meshsonar/core/model.dart';
import 'package:meshsonar/core/privacy_zones.dart';
import 'package:meshsonar/core/report/report_charts.dart';
import 'package:meshsonar/core/report/report_choices.dart';
import 'package:meshsonar/core/report/report_model.dart';
import 'package:meshsonar/core/report/report_pdf_pages.dart';
import 'package:meshsonar/core/report/report_pdf_writer.dart';
import 'package:meshsonar/core/report/report_picture.dart';
import 'package:meshsonar/core/report/report_scenes.dart';
import 'package:meshsonar/core/report/report_source.dart';
import 'package:meshsonar/core/report/report_spreadsheet.dart';
import 'package:meshsonar/core/report/report_words.dart';
import 'package:meshsonar/core/report/shapes.dart';
import 'package:meshsonar/core/units.dart';

import '../support/h3_paths.dart';

const north = 'aa11bb22cc33', hill = 'cc33dd44ee55';
const fmt = ReportFmt(Units.imperial);

DateTime at(int i, [DateTime? day]) => (day ?? DateTime.utc(2026, 12, 20, 20)).add(Duration(seconds: 30 * i));

/// 40 pings going north, about 111 m apart: flood, check, flood, check. Every third has no reply.
List<DrivePing> drive([DateTime? day]) => [
      for (var i = 0; i < 40; i++)
        DrivePing(
          id: 'p$i',
          ts: at(i, day),
          lat: 40 + i * 0.001,
          lon: -83 - i * 0.00001,
          gpsAccuracyM: 4,
          speedMps: 10,
          noiseFloorDbm: -115,
          wireTag: i.isEven ? 't$i' : null,
          noAnswer: i.isOdd && i % 3 == 2,
          echoes: [if (i % 3 != 2) Echo(repeater: north, snrDb: 5, rssiDbm: -90, delayMs: i.isEven ? 700 : null)],
          neighbor: i.isOdd && i % 3 != 2 ? const Neighbor(repeater: north, localSnrDb: 5, localRssiDbm: -90, remoteSnrDb: 8) : null,
        ),
    ];

final lookup = RepeaterLookup([
  (RepeaterSource.cmat, const [RepeaterRef(key: north, name: '=North', lat: 40.02, lon: -83.02), RepeaterRef(key: hill, name: 'Hill', lat: 40.1, lon: -83)]),
]);
final routes = DriveRoutes.tryParse({
  'status': 'ready',
  'listeners': [
    {'name': 'Your phone', 'own': 'phone'},
    {'name': 'Watcher'},
  ],
  'hops': {
    'aa11': {'name': '=North', 'key': north, 'lat': 40.02, 'lon': -83.02},
    'cc33': {'name': 'Hill', 'key': hill, 'lat': 40.1, 'lon': -83},
  },
  'floods': [
    {
      'ping': 'p0',
      'observers': [
        [1, 2],
      ],
      'routes': [
        {'hops': ['aa11', 'cc33'], 'by': [1]},
        {'hops': ['aa11'], 'by': [0]},
      ],
    },
    {'ping': 'p2', 'observers': [], 'routes': []},
    {
      'ping': 'p20',
      'observers': [],
      'routes': [
        {'hops': ['aa11'], 'by': [0]},
      ],
    },
  ],
});
ReportData data(List<DrivePing> pings) => ReportData(
      startedAt: at(0),
      pings: pings,
      altM: {for (final (i, p) in pings.indexed) p.id: 200.0 + i},
      lookup: lookup,
      newCells: 3,
      routes: routes,
      earlier: const [(answered: 10, pings: 20, unansweredChecks: 5), (answered: 30, pings: 30, unansweredChecks: 0)],
    );

Future<Drawing> flatStill(Scene s, double w, double h, {double pad = 24, double nameSize = 11.5, double marks = 1}) async =>
    Drawing(w, h, s.bounds == null ? const [] : sceneShapes(s, projectionOf(stillView(s.bounds!, w, h, pad: pad, maxZoom: s.maxZoom)), w, h, light: true, nameSize: nameSize, marks: marks));

ReportPdfWriter writer() {
  ByteData font(String n) => ByteData.sublistView(File('assets/fonts/pdf/ibm-plex-$n.ttf').readAsBytesSync());
  return ReportPdfWriter(sans: font('sans-400'), bold: font('sans-600'), mono: font('mono-500'));
}

List<String> words(List<Drawing> pages) => [for (final p in pages) for (final s in p.shapes) if (s is TextShape) s.s];

H3? _load() {
  for (final path in h3LibPaths) {
    if (!File(path).existsSync()) continue;
    try {
      return const H3FfiFactory().byPath(path);
    } catch (_) {}
  }
  return null;
}

void main() {
  final h3 = _load(), skip = h3 == null ? 'libh3 not found (Mac: brew install h3; Linux: apt install libh3-1)' : false;
  ReportModel build(ReportData d, {List<bool>? hidden, DateTime? from, DateTime? to, Units units = Units.imperial}) => ReportModel.build(d, h3: h3, units: units, hidden: hidden, from: from, to: to);
  PdfInput input(ReportData d, ReportModel m, {ReportChoices choices = const ReportChoices(), ReportFmt f = fmt}) =>
      PdfInput(d: d, m: m, f: f, choices: choices, title: 'Drive report', still: flatStill, text: writer());

  group('the report', () {
    final d = data(drive()), m = build(d);
    test('counts floods and nearby checks, answered or not', () {
      expect(m.analysis.all, const Answered(27, 40));
      expect([for (final t in m.types) (t.kind, t.sent, t.readings)], [(ReadingKind.flood, 20, 13), (ReadingKind.check, 20, 14), (ReadingKind.overheard, 0, 0)]);
      expect([for (final r in m.named) (r.label, r.replies, r.stats.itHeardYou)], [('=North', 27, 8.0)]);
      final r = m.routes!;
      expect([r.reached, r.repeated, r.none, r.different, r.mostInARow, r.repeaters, r.reachedSilently], [1, 1, 1, 2, 2, 2, 0]);
      expect(r.links, [(from: '=North', to: 'Hill', n: 1)]);
    });
    test('compares only with drives that kept their unanswered checks', () {
      expect(compareText(m, d, Compare.several), 'Last drive 40%');
      expect(compareText(m, d, Compare.none), isNull);
      expect(reportTiles(m, d, fmt, Compare.several).last.lines[1], '3 new map cells');
    });
    test('draws a repeater over the time it was heard, ten minutes at least and never past the drive', () {
      final r = m.named.first;
      ReportRepeater some(int a, int b) => ReportRepeater(stats: r.stats, label: r.label, known: true, position: r.position, readings: r.readings.sublist(a, b), hexes: r.hexes, hiddenReadings: 0, relayedReplies: 0);
      final (from, to) = heardSpan(some(8, 10), m);
      expect(to.difference(from), const Duration(minutes: 10));
      expect(heardSpan(some(0, 2), m).$1, m.start);
    });
    test('keeps long repeater names whole in a narrow card', () {
      const name = 'OH.FRA.WORTHINGTON.PARK';
      final d = tallyBars(264, const [(label: name, n: 3)], 5);
      expect([for (final s in d.shapes) if (s is TextShape) s.s], contains(name));
    });
    test('covers only the part of the drive that was picked', () {
      final part = build(d, from: at(10), to: at(19));
      expect((part.sent.length, part.points.first.alongM), (10, 0));
    });
    test('a distance close by is in feet or meters, never 0.0', () {
      const metric = ReportFmt(Units.metric);
      expect((fmt.distTile(24), metric.distTile(24)), ((value: '80', unit: 'ft'), (value: '25', unit: 'm')));
      expect((fmt.distTile(2414), fmt.distTile(null)), ((value: '1.5', unit: 'mi'), (value: none, unit: '')));
      // one ping beside a repeater: its page, the drive's tiles and the ping types
      final near = data([for (final p in drive().take(1)) p]), m = build(near);
      expect(m.analysis.distanceM, 0);
      final tile = reportTiles(m, near, fmt, Compare.none).firstWhere((t) => t.label == 'Distance');
      expect((tile.value, tile.unit), ('0', 'ft'));
    });
    test('an old drive kept only answered checks: every share counts floods only, and says so', () async {
      final o = data([for (final p in drive(DateTime.utc(2026, 12, 10, 20))) if (!p.noAnswer) p]), old = build(o);
      expect(old.checksIncomplete, isTrue);
      expect(old.analysis.all, const Answered(13, 20));
      final st = DriveStats.of(DriveSession(id: 'o', startedAt: o.startedAt), o.pings);
      expect((st.heard, st.txPings, st.distanceM), (13, 20, old.analysis.distanceM), reason: 'the drives list says the same');
      expect(old.analysis.byBand.reduce((a, b) => a + b), 20);
      expect(old.analysis.bySpeed.fold(0, (a, b) => a + b.sent), 20);
      expect([for (final c in typeRows(old.types, fmt)[1].cells) c.text], ['13', '–', '–']);
      expect(compareText(old, o, Compare.several), isNull);
      expect(words(await reportPdf(input(o, old))).join(' '), contains(incompleteText.substring(0, 60)));
      // the same rows from after the app kept them all are simply a drive where every check was answered
      expect(build(data([for (final p in drive()) if (!p.noAnswer) p])).checksIncomplete, isFalse);
    });
    test('draws an empty drive, and one without a single reply', () async {
      final silent = [for (final p in drive()) DrivePing(id: p.id, ts: p.ts, lat: p.lat, lon: p.lon, speedMps: p.speedMps, wireTag: p.wireTag, noAnswer: p.wireTag == null)];
      for (final rows in [const <DrivePing>[], silent]) {
        final d = data(rows), x = build(d, units: Units.metric);
        expect(x.named, isEmpty);
        final pages = await reportPdf(input(d, x, f: const ReportFmt(Units.metric), choices: const ReportChoices(off: {}, repeaters: RepeaterPages.pages)));
        expect(words(pages).join(' '), isNot(matches('NaN|null|Infinity')));
      }
    });
    test('a repeater\'s card, page and list give the same signal; a card of overheard packets says so', () {
      final r = m.named.first, card = repeaterCard(r, fmt).snr, page = repeaterTiles(r, fmt).firstWhere((x) => x.label == 'Signal').value;
      expect(card, '$page dB');
      expect(page, snrText(r.stats.medianReplySnr));
    });
    test('the hexagons are the website\'s, and a repeater\'s map draws a line to each', () {
      final r = m.named.single, s = repeaterScene(m, r);
      expect(r.hexes.length, greaterThan(5));
      expect(s.lines.where((l) => l.over).length, r.hexes.length);
      expect(s.areas.length, r.hexes.length);
      expect(m.hexagonsHeard, r.hexes.length);
    }, skip: skip);
  });

  group('a shared report', () {
    final rows = drive(), d = data(rows), hidden = hiddenPlaces(d.pings, trimM: 500), m = build(d, hidden: hidden);
    final secret = [for (final x in m.points) if (x.hidden) x];
    test('hides the first and last 500 m, and still counts them', () {
      expect(secret.length, greaterThanOrEqualTo(8));
      expect(m.points.first.hidden && m.points.last.hidden, isTrue);
      expect(m.analysis.all, const Answered(27, 40));
    });
    test('has no hidden place on any map', () {
      final scenes = [driveScene(m, MapMode.signal, fmt).scene, reachScene(m, m.routes!), for (final r in m.mapped) repeaterScene(m, r, big: true)];
      final places = [for (final s in scenes) ...[for (final x in s.dots) x.at, for (final l in s.lines) ...l.pts]];
      expect(places.length, greaterThan(20));
      for (final x in secret) {
        expect(places.any((p) => p.lat == x.p.lat && p.lon == x.p.lon), isFalse);
      }
      final first = m.routes!.floods.firstWhere((x) => x.id == 'p0');
      expect((first.hidden, first.farthest), (true, null));
    });
    test('has no reading, distance or elevation from a hidden place', () {
      final times = {for (final x in secret) x.t};
      expect([for (final r in m.repeaters) ...r.readings].any((r) => times.contains(r.t)), isFalse);
      expect(m.named.single.stats.farthestM!, lessThan(build(d).named.single.stats.farthestM!));
      expect(alongTheDrive(700, m, fmt).at.every((x) => !x.p.hidden), isTrue);
    });
    test('leaves the hidden rows of the spreadsheet empty but for the time and the ping', () {
      final lines = reportCsv(m, d, fmt).trim().split('\r\n').skip(1).toList();
      expect(lines, hasLength(40));
      final cut = lines.where((l) => l.endsWith(',Yes')).toList();
      expect(cut, hasLength(secret.length));
      for (final l in cut) {
        expect(l.split(',').sublist(3, 16), everyElement(isEmpty));
      }
      for (final x in secret) {
        expect(lines.any((l) => l.split(',')[3] == '${double.parse(x.p.lat.toStringAsFixed(6))}'), isFalse);
      }
      expect(lines[10], contains("'=North")); // never a formula
      expect([csvCell('a,"b"'), csvCell(-83.1), csvCell(null)], ['"a,""b"""', '-83.1', '']);
    });
    test('cuts privacy zones even when the ends are shown', () {
      final z = build(d, hidden: hiddenPlaces(d.pings, zones: const [PrivacyZone(lat: 40.02, lon: -83, radiusM: 300)]));
      expect(z.points.first.hidden, isFalse);
      expect(z.points.firstWhere((x) => x.p.id == 'p20').hidden, isTrue);
    });
    test('a drive shorter than the hidden part has a picture and a PDF without a map', () async {
      final s = data(rows.take(4).toList()), x = build(s, hidden: hiddenPlaces(s.pings, trimM: 500));
      expect(x.points.every((p) => p.hidden), isTrue);
      expect(driveScene(x, MapMode.signal, fmt).scene.bounds, isNull);
      expect((await reportPicture(x, s, fmt, 'Drive report', flatStill)).shapes.length, greaterThan(10));
      expect(words(await reportPdf(input(s, x))), isNot(contains('Along the drive')));
    });
  });

  group('the PDF', () {
    test('is a whole file with a page for every page', () async {
      final d = data(drive()), w = writer(), i = PdfInput(d: d, m: build(d), f: fmt, choices: const ReportChoices(), title: 'Drive (report)', still: flatStill, text: w);
      final pages = await reportPdf(i), bytes = await w.write(pages, inks: paperInks(List.filled(7, 0xFF888888)), title: i.title);
      final raw = latin1.decode(bytes);
      expect(raw, startsWith('%PDF-1.'));
      expect(RegExp(r'/Type ?/Page\b(?!s)').allMatches(raw), hasLength(pages.length));
    });
    test('gives each repeater one page', () async {
      final d = data(drive()), m = build(d);
      Future<int> size(RepeaterPages r) async => (await reportPdf(input(d, m, choices: ReportChoices(repeaters: r)))).length;
      expect(await size(RepeaterPages.pages) - await size(RepeaterPages.list), m.mapped.length);
    }, skip: skip);
    test('leaves out what its fonts cannot draw', () {
      final w = writer();
      expect(w.printable('🎸HENDRIX  REPEATER'), 'HENDRIX REPEATER');
      expect(w.printable('🏠'), '?');
      expect(w.width('Hill', 10), greaterThan(10));
    });
  });

  test('a shared report starts with its ends hidden, whatever was picked last time', () {
    final c = ReportChoices.decode(const ReportChoices(hideEnds: false, repeaters: RepeaterPages.list, off: {ReportSection.map}).encode());
    expect((c.compare, c.repeaters, c.hideEnds), (Compare.several, RepeaterPages.list, true));
    expect(c.off, {ReportSection.map});
    expect(ReportChoices.decode('nonsense').off, {ReportSection.pings});
  });

  test('the server\'s answer gives the names, places and figures', () {
    final s = ServerDriveDetail.tryParse({
      'drive': {'id': 'x', 'startedAt': at(0).toIso8601String()},
      'pings': [
        {
          'id': 'a', 'at': at(0).toIso8601String(), 'lat': 40.0, 'lon': -83.0, 'heard': true, 'kind': 'tx', 'flood': true, 'altM': 200, //
          'echoes': [
            {'repeaterId': 'aa11', 'name': 'North', 'key': north, 'snr': 5, 'rssi': -90, 'delayMs': 700},
            {'repeaterId': 'bb', 'snr': 3, 'ambiguous': true, 'either': ['One', 'Two']},
            {'repeaterId': 'dd', 'snr': 1, 'ambiguous': true},
          ],
        },
        {
          'id': 'b', 'at': at(1).toIso8601String(), 'lat': 40.001, 'lon': -83.0, 'heard': true, 'kind': 'tx', //
          'echoes': [
            {'repeaterId': north, 'name': 'North', 'key': north, 'snr': 6},
          ],
          'bothWays': {'repeaterId': north, 'localSnr': 6, 'remoteSnr': 9},
        },
        {'id': 'c', 'at': at(2).toIso8601String(), 'lat': 40.002, 'lon': -83.0, 'heard': false, 'kind': 'noans', 'echoes': []},
      ],
      'details': {
        'app': '1.0.29',
        'radio': {'sf': 7, 'freq_mhz': 910.525},
        'antenna': {'type': 'internal'},
        'companion': {'name': 'Car', 'model': null, 'firmware': 'v1.19.0-a292187'},
        'earlier': [
          {'answered': 10, 'pings': 20, 'unansweredChecks': 5},
        ],
        'newCells': 2,
        'repeaters': [
          {'key': north, 'lat': 40.02, 'lon': -83.02},
        ],
        'samples': [],
        'weather': [
          {'at': at(0).toIso8601String(), 'temperatureC': 8},
        ],
      },
    })!;
    final d = reportDataOf(lookup: RepeaterLookup.empty, server: s), m = build(d);
    expect((m.analysis.floods, m.analysis.checks), (const Answered(1, 1), const Answered(1, 2)));
    expect([for (final r in m.repeaters) (r.label, r.replies, r.position != null)], unorderedEquals([('North', 2, true), ('One or Two', 1, false), ('Unknown repeater', 1, false)]));
    expect(m.unnamed, 2);
    expect(driveFacts(d, m, fmt), containsAll([('Weather', '46 °F'), ('Firmware', 'v1.19.0'), ('Settings', '910.525 MHz, SF7'), ('Radio', 'Car')]));
    expect(compareText(m, d, Compare.several), 'Last drive 40%');
  });
}
