import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

/// The names a font file gives itself (its 'name' table), by name number, for one platform (3 Windows, 1 Mac).
Map<int, String> fontNames(Uint8List bytes, int platform) {
  final d = ByteData.sublistView(bytes);
  for (var t = 0; t < d.getUint16(4); t++) {
    final at = 12 + t * 16;
    if (ascii.decode(bytes.sublist(at, at + 4)) != 'name') continue;
    final table = d.getUint32(at + 8), text = table + d.getUint16(table + 4), out = <int, String>{};
    for (var i = 0; i < d.getUint16(table + 2); i++) {
      final r = table + 6 + i * 12;
      if (d.getUint16(r) != platform) continue;
      final from = text + d.getUint16(r + 10), raw = bytes.sublist(from, from + d.getUint16(r + 8));
      out[d.getUint16(r + 6)] = platform == 3 ? String.fromCharCodes([for (var b = 0; b + 1 < raw.length; b += 2) raw[b] << 8 | raw[b + 1]]) : latin1.decode(raw);
    }
    return out;
  }
  return const {};
}

/// The App Store refuses a build when a font in it lacks one of its names (Apple's technote TN3214, "'name' table usability").
/// Cutting a font down to fewer characters drops most of them, which is how 1.0.35 (174) was refused.
void main() {
  final fonts = [
    for (final f in Directory('assets').listSync(recursive: true).whereType<File>())
      if (RegExp(r'\.(ttf|otf|ttc|otc|woff2?|pf[ab])$', caseSensitive: false).hasMatch(f.path)) f,
  ]..sort((a, b) => a.path.compareTo(b.path));

  test('the fonts are found', () => expect(fonts.length, greaterThanOrEqualTo(11)));

  for (final f in fonts) {
    test('${f.path} has every name the App Store asks for', () {
      expect(f.path, matches(RegExp(r'\.(ttf|otf)$')), reason: 'iPhones install no other font format');
      final names = fontNames(f.readAsBytesSync(), 3);
      for (final (id, what) in const [(1, 'family'), (2, 'style'), (3, 'unique'), (4, 'full'), (5, 'version'), (6, 'PostScript')]) {
        expect(names[id]?.trim() ?? '', isNotEmpty, reason: 'no $what name');
      }
      expect(names[6], matches(RegExp(r'^[!-~]{1,63}$')), reason: 'the PostScript name takes no spaces');
    });
  }

  test('no two fonts carry the same PostScript name', () {
    final seen = <String, String>{};
    for (final f in fonts) {
      final n = fontNames(f.readAsBytesSync(), 3)[6]!;
      expect(seen[n], isNull, reason: '$n: ${f.path}');
      seen[n] = f.path;
    }
  });
}
