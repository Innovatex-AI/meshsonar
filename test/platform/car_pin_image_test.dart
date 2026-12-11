// CarPlay pins in the person's Map look (lib/platform/car_pin_image.dart): every set and name style draws a PNG of a sane size,
// rows keep gaps as they are, and CAR_PIN_SHOTS=<dir> writes a contact sheet of every combination for a visual check.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/map_look.dart';
import 'package:meshsonar/core/map_prefs.dart';
import 'package:meshsonar/platform/car_pin_image.dart';

Future<void> _plex() async {
  for (final (family, file) in [('IBMPlexSans', 'assets/fonts/IBMPlexSans-SemiBold.ttf'), ('IBMPlexMono', 'assets/fonts/IBMPlexMono-Medium.ttf')]) {
    final f = File(file);
    if (!f.existsSync()) continue;
    await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())))).load();
  }
}

Future<ui.Image> _decode(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  return (await codec.getNextFrame()).image;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('status maps to the definition tints', () {
    expect(carPinTintId('ok'), 'active');
    expect(carPinTintId('heard'), 'active');
    expect(carPinTintId('weak'), 'degraded');
    expect(carPinTintId('quiet'), 'silent');
    expect(carPinTintId('none'), isNull);
  });

  test('layout: the symbol point is the pin tip for Beacon, the centre for the others; the name sits under it', () {
    final spec = fallbackMapLook;
    for (final s in spec.sets) {
      final l = carPinLayout(set: s, scale: 1.3, label: const Size(60, 18), gap: 3);
      expect(l.label.top, greaterThanOrEqualTo(4 + s.h * 1.3));
      expect(l.size.width, greaterThanOrEqualTo(60));
      expect(l.point.dx, l.size.width / 2);
      if (s.anchorBottom) expect(l.point.dy, closeTo(4 + s.h * 1.3, 0.001));
    }
  });

  testWidgets('every set and name style draws a pin no wider than the car allows', (t) async {
    await t.runAsync(() async {
      await _plex();
      for (final set in ['beacon', 'chart', 'pulse']) {
        for (final style in ['pill', 'outline', 'caps']) {
          final png = await carPinPng(
            key: 'a1b2c3', name: 'Columbus North Tower', status: 'ok', mine: set == 'chart', room: false, heardLastPing: style == 'pill',
            snr: style == 'pill' ? -7.2 : null, look: MapLookChoice(iconSet: set, labelStyle: style), iconScale: 1, labelScale: 1,
          );
          expect(png, isNotNull, reason: '$set/$style');
          final img = await _decode(png!);
          expect(img.width / kCarPinRatio, lessThanOrEqualTo(kCarPinMaxWidth + 1), reason: '$set/$style');
          expect(img.height / kCarPinRatio, inInclusiveRange(30, 110), reason: '$set/$style');
        }
      }
    });
  });

  testWidgets('gap rows pass through; repeater rows get an icon', (t) async {
    await t.runAsync(() async {
      final rows = await withCarPinIcons([
        {'key': 'gap-1-2', 'gap': true, 'name': 'Silent spot'},
        {'key': 'ffee00', 'name': 'Hilltop', 'status': 'none', 'mine': false, 'room': false, 'lastPing': false},
      ]);
      expect(rows[0].containsKey('icon'), isFalse);
      expect(rows[1]['icon'], isA<Uint8List>());
      expect(rows[1]['iconScale'], kCarPinRatio);
    });
  });

  final out = Platform.environment['CAR_PIN_SHOTS'];
  testWidgets('contact sheet', skip: out == null, (t) async {
    await t.runAsync(() async {
      await _plex();
      Directory(out!).createSync(recursive: true);
      var i = 0;
      for (final dark in [true, false]) {
        for (final set in ['beacon', 'chart', 'pulse']) {
          for (final (status, last, snr, mine) in [('ok', false, null, false), ('heard', true, -7.0, false), ('weak', false, null, true), ('quiet', false, null, false), ('none', false, null, false)]) {
            for (final (style, show, ink) in [('pill', 'both', 'white'), ('outline', 'name', 'warm'), ('caps', 'both', 'status')]) {
              final png = await carPinPng(
                key: 'a1b2c3', name: 'Columbus North', status: status, mine: mine, room: false, heardLastPing: last, snr: snr, dark: dark,
                look: MapLookChoice(iconSet: set, labelStyle: style, labelShow: show, labelInk: ink), iconScale: 1, labelScale: 1,
              );
              File('$out/${(i++).toString().padLeft(3, '0')}-${dark ? 'dark' : 'light'}-$set-$status-$style.png').writeAsBytesSync(png!);
            }
          }
        }
      }
    });
  });
}
