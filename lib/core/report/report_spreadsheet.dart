// The spreadsheet: one row per repeater heard for every ping and overheard packet, and one row for a ping nobody
// answered. At a hidden place the row keeps its time and what was sent, and has no position, elevation, speed, distance,
// repeater or signal: those would say where it was. The website writes the same file
// (src/components/me/drive-report/spreadsheet.ts, meshcore-insights). Pure Dart.
import '../heard.dart';
import 'report_model.dart';
import 'report_words.dart';

/// A cell. A spreadsheet runs one that starts with one of these signs as a formula, so a text gets a quote before it.
String csvCell(Object? v) {
  if (v == null) return '';
  final s = v is String && RegExp(r'^[=+\-@\t\r]').hasMatch(v) ? "'$v" : '$v';
  return RegExp(r'[",\n\r]').hasMatch(s) ? '"${s.replaceAll('"', '""')}"' : s;
}

num? _short(double? v, [int places = 2]) {
  if (v == null || !v.isFinite) return null;
  final r = double.parse(v.toStringAsFixed(places));
  return r == r.roundToDouble() ? r.toInt() : r;
}

String reportCsv(ReportModel m, ReportData d, ReportFmt f) {
  final head = [
    'Time', 'Type', 'Answered', 'Latitude', 'Longitude', 'Elevation (${f.heightUnit})', 'Speed (${f.speedUnit})', 'Noise floor (dBm)', 'Repeater', 'Repeater key', 'Hops', 'SNR (dB)', 'RSSI (dBm)', //
    'It heard you (dB)', 'Reply time (ms)', 'Distance (${f.unit})', 'Hidden place',
  ];
  final rows = <List<Object?>>[head];
  final canon = canonicalHeardIds(heardIdsOf([for (final x in m.points) x.p]), d.lookup);
  String idOf(String raw) => canon[raw.toLowerCase()] ?? raw.toLowerCase();
  for (final x in m.points) {
    final p = x.p;
    // a nearby check's answer is listed as an echo and as the neighbor: one row
    final seen = <String>{for (final e in p.echoes) idOf(e.repeater)};
    final heard = [...p.echoes, for (final e in heardAt(p).skip(p.echoes.length)) if (!seen.contains(idOf(e.repeater))) e];
    final start = <Object?>[
      p.ts.toUtc().toIso8601String(),
      switch (x.kind) { ReadingKind.flood => 'Flood', ReadingKind.check => 'Nearby check', ReadingKind.overheard => 'Overheard' },
      x.kind == ReadingKind.overheard ? null : (heard.isEmpty ? 'No' : 'Yes'),
    ];
    if (x.hidden) {
      rows.add([...start, ...List<Object?>.filled(13, null), 'Yes']);
      continue;
    }
    final here = [...start, _short(p.lat, 6), _short(p.lon, 6), x.altM == null ? null : f.height(x.altM!).round(), p.speedMps == null ? null : f.speed(p.speedMps!).round(), _short(p.noiseFloorDbm)];
    if (heard.isEmpty) rows.add([...here, ...List<Object?>.filled(9, null)]);
    for (final e in heard) {
      final id = idOf(e.repeater), r = m.repeaters.where((r) => r.id == id).firstOrNull, match = d.lookup.resolve(id), n = p.neighbor;
      final away = (e.hops ?? 1) <= 1 ? match.distanceFrom(p.lat, p.lon) : null;
      rows.add([
        ...here,
        r?.label ?? 'Unknown repeater',
        match.ref?.key,
        e.hops ?? 1,
        _short(e.snrDb),
        _short(e.rssiDbm),
        n != null && idOf(n.repeater) == id ? _short(n.remoteSnrDb) : null,
        e.delayMs,
        away == null ? null : f.toUnit(away).toStringAsFixed(2),
        null,
      ]);
    }
  }
  return '\ufeff${[for (final r in rows) r.map(csvCell).join(',')].join('\r\n')}\r\n';
}
