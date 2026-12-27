// Units migration (spec app-website-parity D.2): every distance, speed, height, temperature and pressure the person
// sees goes through lib/core/units.dart so Settings > Units (Auto/Metric/Imperial, plus the per-quantity choices)
// changes it. No code in lib/ui or lib/app may glue a raw unit onto a number inside a string: `'${x} m'`, `'$n km'`,
// `'... mph'`, `'... ft'`, `'... mi'`, `'$t °C'`, `'$p hPa'`; and no code outside units.dart may convert units itself
// (miles, feet, mph, °F, inHg, mmHg factors).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Lines (substrings) allowed to carry a raw unit, with the reason.
const List<String> allowedLines = [
  // Metric branch of the unit-aware antenna help text (the imperial branch sits beside it).
  'Roughly: about 1 m in a hand',
  'Enter 0 to 300 meters',
  'about 3 ft in a hand',
  // Metric branch of the range-ring switch label (the imperial text sits beside it).
  '1 km and 2 km around you',
  // Time ("5m ago"), not distance.
  'm ago',
  r'~/ 60}m',
  r'~ 60}m',
  // Elapsed time ("1m05s" since a ping), not distance.
  r"return '${m}m",
  // A clock time ("today 14:05") and a countdown in seconds ("Hides in 20 s"): time, not distance. The pattern reads
  // `$hm` as `$h` + m and `$_left` as `$_le` + ft.
  r"return 'today $hm';",
  r"return 'yesterday $hm';",
  r'in $_left s. Keep it private.',
  // The fixed ~220 m size of a grid cell, a fact about the map grid rather than a measurement.
  '(≈220 m, the same grid',
  // The fixed ~5 km size of the weather grid cell (0.05 degrees) the server looks up, a fact about the source.
  'about 5 km',
  'a 5 km cell',
  'Server address moved',
  // The phone observer's location grid: an H3 resolution-7 cell is about 2.4 km across, and "Approximate (~2.4 km)" is the
  // label the contract fixes (meshsonar-infra phone-observer-contract-v2 section 6); the planner's approximate point
  // is rounded to the 0.01 degree grid, about 1 km. Facts about the grids, not measurements.
  '~2.4 km',
  '2.4 km across',
  'about 1 km',
  "'2.4 km',",
  // The Plan tools' antenna heights are feet on the wire (the website's score-link/coverage take feet and metres) and in the
  // sliders; the factor is Units' own constant, shown to the person only through Units.height.
  "import '../units.dart' show metresPerFoot;",
  'const double ftM = metresPerFoot;',
  // MeshTrack's wire format carries speed as whole km/h (`MT1 @<code> s<kmh>`, meshtrack plan section 3) and the smart
  // rate is specified in km/h; these are protocol values, never shown (the Group sheet formats speed through Units).
  'final kmh = ((fix.speedMps ?? 0) * 3.6).round();',
  'var v = speedKmh ?? (f.speedMps != null && f.speedMps! >= 0 ? f.speedMps! * 3.6 : null);',
  'final kmh = dt <= 0 ? double.infinity : d / dt * 3.6;',
  'if (s != null && s.isFinite && s >= 0) return s * 3.6;',
  'return distanceM(p.lat, p.lon, f.lat, f.lon) / dt * 3.6;',
  // A font size worked out from the width of one bar on the repeater page: about 3.6 characters fit, not a speed.
  'ink.small.copyWith(fontSize: math.min(ink.small.fontSize!, w / 3.6))',
];

final _raw = RegExp(r'(\}|\$\w+|\d) ?(km/h|kph|km|mph|mi|ft|m|hPa|mbar|inHg|mmHg|°C|°F|° ?C|° ?F)(?![\w:])');

/// Unit conversion done by hand: the constants and factors that belong to lib/core/units.dart only.
final _conversion = RegExp(r'metresPerMile|metresPerFoot|mphPerMps|kmhPerMps|inHgPerHpa|mmHgPerHpa|\b1609(\.\d+)?\b|'
    r'\b0\.3048\b|\b3\.28\d*\b|\b2\.236\d*\b|\b0\.6213\d*\b|\* ?3\.6\b|/ ?3\.6\b|\b9 ?/ ?5\b|\b5 ?/ ?9\b|\b33\.86\d*\b|'
    r'\b0\.02953\d*\b|\b1\.3332\d*\b|\b0\.75006\d*\b');

void main() {
  test('no raw distance/speed/height units outside lib/core/units.dart', () {
    final hits = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      final path = f.path.replaceAll('\\', '/');
      if (!path.endsWith('.dart')) continue;
      if (!path.startsWith('lib/ui/') && !path.startsWith('lib/app/')) continue;
      for (final line in f.readAsLinesSync()) {
        final t = line.trim();
        if (t.startsWith('//')) continue;
        if (!t.contains("'") && !t.contains('"')) continue;
        final code = t.replaceFirst(RegExp(r'\s//.*$'), '');
        if (_raw.hasMatch(code) && !allowedLines.any(code.contains)) hits.add('$path: $t');
      }
    }
    expect(hits, isEmpty, reason: 'format via Units (lib/core/units.dart) instead:\n${hits.join('\n')}');
  });

  test('no unit conversion outside lib/core/units.dart', () {
    final hits = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      final path = f.path.replaceAll('\\', '/');
      if (!path.endsWith('.dart') || path == 'lib/core/units.dart') continue;
      for (final line in f.readAsLinesSync()) {
        final t = line.trim();
        if (t.startsWith('//')) continue;
        final code = t.replaceFirst(RegExp(r'\s//.*$'), '');
        if (_conversion.hasMatch(code) && !allowedLines.any(code.contains)) hits.add('$path: $t');
      }
    }
    expect(hits, isEmpty, reason: 'convert via Units (lib/core/units.dart) instead:\n${hits.join('\n')}');
  });

  test('the patterns catch what they are meant to', () {
    for (final bad in [r"'${t.round()} °C'", r"'$p hPa'", r"'${x} mph'", r"'12 km'", r"'${v} inHg'", r"'$f °F'"]) {
      expect(_raw.hasMatch(bad), isTrue, reason: bad);
    }
    for (final ok in [r"'5m ago'", r"'${u.speed(v)}'", r"'Celsius (°C)'", r"'km and m'"]) {
      expect(_raw.hasMatch(ok) && !allowedLines.any(ok.contains), isFalse, reason: ok);
    }
    for (final bad in ['m / 1609.344', 'v * 3.6', 'c * 9 / 5 + 32', 'h * 3.28084', 'x * metresPerFoot']) {
      expect(_conversion.hasMatch(bad), isTrue, reason: bad);
    }
    expect(_conversion.hasMatch('zoom 13.6'), isFalse);
  });
}
