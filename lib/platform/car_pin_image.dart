// CarPlay map pins in the person's Map look (Andy, Dec 11 2026: one ecosystem, the new icons and names everywhere). The car's map
// (CPPointOfInterest) takes a bitmap per pin, so the app draws it here with the same painters as its own map and the website: the
// icon set's symbol (Beacon pin, Chart hexagon, Pulse disc) in the status colour, the name under it in the chosen style (hash +
// name, pill or outline, Plex or the system font, the chosen colour) and, after a ping, the signal. PNG at 3x for the platform channel.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/map_definition_v2.dart';
import '../core/map_look.dart';
import '../core/map_prefs.dart';
import '../ui/map/active_map_definition.dart';
import '../ui/map/icon_set_painter.dart';
import '../ui/map/layers/repeater_name_labels.dart';
import '../ui/map/node_symbol.dart' show nodeTintArgb;

/// The car pin's pixel ratio (CarPlay screens are 2x or 3x; a 3x bitmap stays sharp on both).
const double kCarPinRatio = 3;

/// Widest a car pin gets (points): the name is cut with an ellipsis past it.
const double kCarPinMaxWidth = 124;

/// The Map Definition status tint of a car pin status (`ok|heard|weak|quiet|none`); none = the set's plain outline.
String? carPinTintId(String? status) => switch (status) {
  'ok' || 'heard' => 'active',
  'weak' => 'degraded',
  'quiet' => 'silent',
  _ => null,
};

/// The ring colour (ARGB) of a coverage gap on the car screen, from the Map Definition's look (`symbols.set.look`): a silent spot
/// (driven, nobody answered) in the accent, a spot nobody drove in the plain grey. CarPlay draws the ring (CarPlaySceneDelegate
/// gapImage); the colours come from here so the car follows the definition like the phone's maps.
int carGapRingArgb({required bool silent, required bool dark}) {
  final look = ActiveMapDefinition.current.mapLook;
  return (silent ? look.accent : look.plain).of(dark);
}

/// [row] (a gap: `kind` or `status` is `silent` or `unmapped`) with its `ring` colour for the car.
Map<String, Object?> withCarGapRing(Map<String, Object?> row, {required bool dark}) =>
    {...row, 'ring': carGapRingArgb(silent: row['kind'] == 'silent' || row['status'] == 'silent', dark: dark)};

final Map<String, Uint8List> _cache = {};

/// One pin as PNG bytes, or null when it cannot be drawn (no engine yet). [dark] = the car's appearance.
Future<Uint8List?> carPinPng({
  required String key,
  required String name,
  required String? status,
  required bool mine,
  required bool room,
  required bool heardLastPing,
  double? snr,
  bool dark = true,
  MapLookChoice? look,
  double? iconScale,
  double? labelScale,
}) async {
  final choice = look ?? MapPrefs.shared.look;
  final iScale = iconScale ?? MapPrefs.shared.iconScale;
  final lScale = labelScale ?? MapPrefs.shared.labelScale;
  final snrText = snr == null ? null : '${snr < 0 ? '−' : ''}${snr.abs().toStringAsFixed(0)} dB';
  final id = [key, name, status, mine, room, heardLastPing, snrText, dark, choice.toJson().values.join('.'), iScale, lScale].join('|');
  final hit = _cache[id];
  if (hit != null) return hit;
  try {
    final bytes = await _draw(
      key: key, name: name, status: status, mine: mine, room: room, heardLastPing: heardLastPing, snrText: snrText,
      dark: dark, look: choice, iconScale: iScale, labelScale: lScale,
    );
    if (bytes == null) return null;
    if (_cache.length > 160) _cache.remove(_cache.keys.first);
    _cache[id] = bytes;
    return bytes;
  } catch (_) {
    return null;
  }
}

/// The layout of a car pin (points), pure so a test can check it: symbol box, label rect, whole size.
({Size size, Offset point, Rect label}) carPinLayout({required IconSetDef set, required double scale, required Size label, required double gap}) {
  final symW = set.w * scale, symH = set.h * scale;
  final w = [symW + 8, label.width, 40.0].reduce((a, b) => a > b ? a : b).ceilToDouble();
  final top = 4.0;
  final point = set.anchorBottom ? Offset(w / 2, top + symH) : Offset(w / 2, top + symH / 2);
  final labelTop = top + symH + gap;
  final rect = Rect.fromLTWH((w - label.width) / 2, labelTop, label.width, label.height);
  return (size: Size(w, (labelTop + label.height + 2).ceilToDouble()), point: point, label: rect);
}

Future<Uint8List?> _draw({
  required String key,
  required String name,
  required String? status,
  required bool mine,
  required bool room,
  required bool heardLastPing,
  required String? snrText,
  required bool dark,
  required MapLookChoice look,
  required double iconScale,
  required double labelScale,
}) async {
  final defn = ActiveMapDefinition.current;
  final spec = defn.mapLook;
  final set = spec.set(look.iconSet);
  final labels = defn.labelSpec;
  // The car is read at a glance from arm's length: the symbol a third bigger than the phone's map, the name at 13 pt.
  final symScale = 1.3 * iconScale;
  final role = room ? 'room' : 'repeater';
  final tint = nodeTintArgb('status', carPinTintId(status), dark: dark);
  final fresh = (ring: heardLastPing || status == 'ok' || status == 'heard' ? 'solid' : 'none', opacity: 1.0);

  LabelPainter.applyLook(spec, look, dark);
  final fontSize = 13.0 * labelScale;
  final style = LabelPainter.styleFor(fontSize);
  final text = RepeaterNameLabelsInk.text(key, name, look);
  final ink = Color(RepeaterNameLabelsInk.ink(look, dark));
  final halo = Color(labels.haloFor(dark));
  final pill = look.labelStyle == 'pill';
  final padX = pill ? 6.0 : 3.0, padY = pill ? 2.0 : 1.0;
  final tp = LabelPainter.measureText(text, style, TextScaler.noScaling, fontSize, color: ink, maxWidth: kCarPinMaxWidth - padX * 2);
  // After a ping: the signal on its own line in the heard green, in Plex Mono figures so the numbers don't jump.
  final snrStyle = TextStyle(fontFamily: 'IBMPlexMono', fontSize: 12 * labelScale, fontWeight: FontWeight.w500, height: 1.15);
  TextPainter? sp;
  if (snrText != null) {
    sp = TextPainter(text: TextSpan(text: snrText, style: snrStyle.copyWith(color: Color(dark ? 0xFF3DDC84 : 0xFF17834A))), textDirection: TextDirection.ltr, maxLines: 1)..layout();
  }
  final textW = sp == null ? tp.width : (tp.width > sp.width ? tp.width : sp.width);
  final labelSize = Size(textW + padX * 2, tp.height + (sp?.height ?? 0) + padY * 2);
  final lay = carPinLayout(set: set, scale: symScale, label: labelSize, gap: 3);

  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  canvas.scale(kCarPinRatio);
  // Heard the last ping: a green glow behind the head, as the drive map shows it.
  final headLift = iconHeadLift(set, role) * symScale;
  final head = lay.point - Offset(0, headLift);
  final headR = set.headR * symScale;
  if (heardLastPing) {
    canvas.drawCircle(head, headR + 6, Paint()..color = const Color(0xFF3DDC84).withValues(alpha: 0.35));
  }
  paintIconAt(canvas, lay.point, spec: spec, set: set, role: role, fresh: fresh, dark: dark, tint: tint, scale: symScale);
  // The person's own repeater: a second ring in the map's ink (white on dark, graphite on light), clear of every status colour.
  if (mine) {
    canvas.drawCircle(
      head,
      headR + (set.isChart ? 5.5 : 3.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Color(spec.ink.of(dark)),
    );
  }
  final r = lay.label;
  final at = r.topLeft + Offset((r.width - tp.width) / 2, padY);
  if (pill) {
    canvas.drawRRect(RRect.fromRectAndRadius(r, Radius.circular(labels.pillRadius)), Paint()..color = halo.withValues(alpha: labels.pillAlpha));
  } else {
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = labels.haloPx < 2.2 ? labels.haloPx : 2.2
      ..strokeJoin = StrokeJoin.round
      ..color = halo;
    LabelPainter.measureText(text, style, TextScaler.noScaling, fontSize, foreground: stroke, maxWidth: kCarPinMaxWidth - padX * 2).paint(canvas, at);
    if (sp != null) {
      final ss = TextPainter(text: TextSpan(text: snrText, style: snrStyle.copyWith(foreground: stroke)), textDirection: TextDirection.ltr, maxLines: 1)..layout();
      ss.paint(canvas, Offset(r.left + (r.width - ss.width) / 2, at.dy + tp.height));
    }
  }
  tp.paint(canvas, at);
  sp?.paint(canvas, Offset(r.left + (r.width - sp.width) / 2, at.dy + tp.height));
  final pic = rec.endRecording();
  final img = await pic.toImage((lay.size.width * kCarPinRatio).ceil(), (lay.size.height * kCarPinRatio).ceil());
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  pic.dispose();
  return data?.buffer.asUint8List();
}

/// [rows] of the car's map with each repeater pin's bitmap under `icon` (coverage gaps keep the car's own rings).
Future<List<Map<String, Object?>>> withCarPinIcons(List<Map<String, Object?>> rows, {bool dark = true}) async {
  final out = <Map<String, Object?>>[];
  for (final r in rows) {
    if (r['gap'] == true) {
      out.add(withCarGapRing(r, dark: dark));
      continue;
    }
    if (r['key'] is! String) {
      out.add(r);
      continue;
    }
    final png = await carPinPng(
      key: r['key']! as String,
      name: (r['name'] as String?) ?? '',
      status: r['lastPing'] == true ? 'heard' : r['status'] as String?,
      mine: r['mine'] == true,
      room: r['room'] == true,
      heardLastPing: r['lastPing'] == true,
      snr: (r['snr'] as num?)?.toDouble(),
      dark: dark,
    );
    out.add(png == null ? r : {...r, 'icon': png, 'iconScale': kCarPinRatio});
  }
  return out;
}
