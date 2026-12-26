// Several paths on one map, or one of them alone (the website's components/map/path-layer.ts `paths`). All: every path in its own color with
// its number on the line, side by side where they share a link, each repeater a small plain dot. One: the same color, its repeaters as
// the person's symbols, numbered and named in order. A line stops at a repeater with no known position; a thin leg runs on to each
// observer that heard it. Rules: core/path_model.dart; colors and sizes: the Map Definition's `symbols.path`.
//
// Keys: 'paths-lines' (the drawing: [PathsPainter] holds what is drawn), 'path-pin-<n>', 'path-observer-<i>', 'paths-taps'.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Path;

import '../../../core/hop_words.dart';
import '../../../core/map_path_style.dart';
import '../../../core/map_prefs.dart';
import '../../../core/path_model.dart';
import '../../repeaters/map_parts.dart' show MapNameLabel, MapNameLabels;
import '../active_map_definition.dart';
import '../look_marker.dart';

/// What the person looks at: all paths or one, and the filter. One controller serves a page's map, its list and its full-screen map.
class PathsController extends ChangeNotifier {
  List<PathItem> _items;
  PathFilter _filter = const PathFilter();
  int? _picked;
  PathStop? _asked;

  /// Key of the repeater the page is about: its dot is marked.
  final String? self;

  /// True = a path with one placed repeater and no line is shown by its dot (a message's paths have no observers to run on to).
  final bool spots;
  PathsController(this._items, {this.self, this.spots = false}) {
    _work();
  }

  late List<PathItem> _shown;
  late Map<int, int> _slots;
  Set<int> _onMap = const {};

  void _work() {
    // Straight to the page's own repeater: no line, but a path like the others, and often the busiest one. Its number stands at the dot.
    _onMap = {for (final p in _items) if (p.legs().isNotEmpty || (p.placed.isNotEmpty && (spots || straight(p)))) p.n};
    final list = filterPaths(_items, _filter);
    // A path whose repeaters nobody can tell comes last, unless an order was asked for.
    bool lost(PathItem p) => !_onMap.contains(p.n) && pathWords(p.names).unclear;
    _shown = _filter.order != PathOrder.listed ? list : [for (final p in list) if (!lost(p)) p, for (final p in list) if (lost(p)) p];
    _slots = pathSlots([for (final p in _shown) if (_onMap.contains(p.n)) p.n]);
  }

  /// The page's own repeater heard the sender itself: no other repeater is on [p].
  bool straight(PathItem p) => self != null && p.hops.length == 1 && p.hops.single.key == self;

  List<PathItem> get items => _items;
  set items(List<PathItem> v) {
    _items = v;
    if (!v.any((p) => p.n == _picked)) _picked = null;
    _asked = null;
    _work();
    notifyListeners();
  }

  PathFilter get filter => _filter;
  set filter(PathFilter f) {
    _filter = f;
    _asked = null;
    _work();
    notifyListeners();
  }

  /// The paths the filter leaves, in the chosen order.
  List<PathItem> get shown => _shown;

  /// The colors of the paths shown together.
  Map<int, int> get slots => _slots;

  /// The one path drawn alone; null = all of them.
  PathItem? get one => _shown.length == 1 ? _shown.first : _shown.where((p) => p.n == _picked).firstOrNull;
  List<PathItem> get drawn => one == null ? _shown : [one!];

  /// The paths with something to draw; the others are only in the list.
  bool onMap(int n) => _onMap.contains(n);
  /// Something is there to look at: more than the page's own repeater by itself.
  bool get anyOnMap => _items.any((p) => _onMap.contains(p.n) && (spots || !straight(p)));

  /// The color a path wears now: a gray one takes the first color while it is shown alone.
  int slotOf(int n) => _slots[n] ?? (one?.n == n ? 0 : -1);

  /// Path [n] alone; null, or the one that is alone already = all paths.
  void pick(int? n) {
    _picked = n == _picked ? null : n;
    _asked = null;
    notifyListeners();
  }

  /// The repeater the person tapped on the map: the line under it says its name and its paths.
  PathStop? get asked => _asked;
  void ask(PathStop? s) {
    _asked = s == null || (_asked?.lat == s.lat && _asked?.lon == s.lon) ? null : s;
    notifyListeners();
  }

  /// The paths shown that go through [s].
  List<PathItem> pathsOver(PathStop s) => [for (final p in _shown) if (p.placed.any((h) => h.lat == s.lat && h.lon == s.lon)) p];

  List<LatLng> get framed => [for (final p in framedPoints(drawn, one == null ? _slots : {one!.n: 0})) LatLng(p.lat, p.lon)];
}

/// The definition's path style, or the app's own when it has none.
MultiPathStyle multiPathStyle() => MapPathStyle.of(ActiveMapDefinition.current)?.multi ?? const MultiPathStyle();

({Color fill, Color number}) pathInk(int slot, {required bool dark}) {
  final m = multiPathStyle();
  return (fill: Color(m.line(slot, dark: dark)), number: Color(m.number(slot, dark: dark)));
}

typedef _Stop = ({PathStop stop, bool lit, bool self});

/// [stop] = the place of a repeater on the one path shown: a ring, so it is never taken for the number of a path (a filled disc).
typedef PathChip = ({Offset at, String text, int slot, bool stop});

class PathsLayer extends StatelessWidget {
  final PathsController paths;

  /// False on a map whose taps belong to the page.
  final bool taps;

  /// Boxes the names keep off besides the lines (a page's own buttons).
  final List<Rect> keepOff;
  const PathsLayer({super.key, required this.paths, this.taps = true, this.keepOff = const []});

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: Listenable.merge([paths, MapPrefs.shared]), builder: (context, _) => _draw(context));

  static String _id(PathStop s) => s.key ?? '${s.lat},${s.lon}';
  static String _bare(String name) => name.startsWith('Likely ') ? name.substring(7) : name;

  Widget _draw(BuildContext context) {
    final cam = MapCamera.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final style = MapPathStyle.of(ActiveMapDefinition.current), m = style?.multi ?? const MultiPathStyle();
    final one = paths.one, several = one == null;
    Offset at(double lat, double lon) => cam.latLngToScreenOffset(LatLng(lat, lon));

    final legs = sideBySide([for (final p in paths.drawn) ...p.legs(paths.slotOf(p.n))], sharedFrom: m.sharedFrom);
    final stops = <(double, double), _Stop>{};
    for (final p in paths.drawn) {
      final lit = paths.slotOf(p.n) >= 0;
      for (final s in p.placed) {
        stops.update((s.lat!, s.lon!), (o) => (stop: o.stop, lit: o.lit || lit, self: o.self),
            ifAbsent: () => (stop: s, lit: lit, self: paths.self != null && s.key == paths.self));
      }
    }
    final observers = <(double, double), String>{
      for (final p in paths.drawn)
        if (p.legs().any((l) => l.last))
          for (final o in p.heardBy)
            if (o.placed) (o.lat!, o.lon!): o.name,
    };

    // The person's symbols, for the pins of one path and the observers.
    final look = lookNow();
    final head = lookHeadOffset(look.set, 'repeater', look.k), headR = lookHeadRadius(look.set, 'repeater', look.k);
    final below = lookSymbolBelow(look.set, 'repeater', look.k);
    final all = stops.values.toList(), spot = [for (final s in all) at(s.stop.lat!, s.stop.lon!)];
    final chips = <PathChip>[], counts = <PathChip>[];
    final pins = <int>[], numbers = <int, String>{}, own = <int, String>{};
    if (several) {
      final keep = [
        for (final o in spot) (x: o.dx, y: o.dy),
        for (final (lat, lon) in observers.keys)
          () {
            final o = at(lat, lon) + head;
            return (x: o.dx, y: o.dy);
          }(),
      ];
      Spot spotOf(double lat, double lon) {
        final o = at(lat, lon);
        return (x: o.dx, y: o.dy);
      }

      // A path with one repeater on the map and no line: its number stands beside the dot, where no line runs.
      for (final p in paths.drawn) {
        final slot = paths.slotOf(p.n);
        if (slot < 0 || p.placed.isEmpty || p.legs().isNotEmpty) continue;
        final s = p.placed.first, o = at(s.lat!, s.lon!), busy = <double>[
          for (final l in legs) ...[
            if (l.aLat == s.lat && l.aLon == s.lon) (at(l.bLat, l.bLon) - o).direction,
            if (l.bLat == s.lat && l.bLon == s.lon) (at(l.aLat, l.aLon) - o).direction,
          ],
          for (final c in chips) if ((c.at - o).distance < 30) (c.at - o).direction,
        ];
        double free(double a) => busy.fold(math.pi, (m, b) => math.min(m, math.pi - ((a - b).abs() % (2 * math.pi) - math.pi).abs()));
        final a = [for (var i = 0; i < 12; i++) -math.pi / 2 + i * math.pi / 6].reduce((x, y) => free(y) > free(x) + .01 ? y : x);
        chips.add((at: o + Offset(math.cos(a), math.sin(a)) * (s.key != null && s.key == paths.self ? 25 : 19), text: '${p.n}', slot: slot, stop: false));
      }
      keep.addAll([for (final c in chips) (x: c.at.dx, y: c.at.dy)]);
      for (final c in countSpots(legs, spotOf, keepOff: keep)) {
        counts.add((at: Offset(c.x, c.y), text: c.text, slot: kSharedSlot, stop: false));
      }
      for (final c in chipSpots(legs, spotOf, keepOff: keep, taken: [for (final c in chips) (x: c.at.dx, y: c.at.dy), for (final c in counts) (x: c.at.dx, y: c.at.dy)], gap: m.gapPx)) {
        chips.add((at: Offset(c.x, c.y), text: '${c.n}', slot: c.slot, stop: false));
      }
    } else {
      // Repeaters close together: their pins would cover each other, so only the number is drawn, on the spot; on nearly one spot they
      // share it ("2, 3").
      final lead = <int>[];
      final leadOf = <int, int>{};
      for (var i = 0; i < all.length; i++) {
        final l = lead.where((l) => (spot[l] - spot[i]).distance < 18).firstOrNull;
        if (l == null) lead.add(i);
        leadOf[i] = l ?? i;
      }
      String text(Iterable<int> js) =>
          '${hopNumbers([for (final j in js) for (final h in one.placed) if (h.lat == all[j].stop.lat && h.lon == all[j].stop.lon) h.n])}${js.any((j) => !all[j].stop.sure) ? '?' : ''}';
      for (var i = 0; i < all.length; i++) {
        final mine = [for (final MapEntry(key: j, value: l) in leadOf.entries) if (l == i) j];
        // A name says only its own repeater's numbers, also where the spot stands for several.
        own[i] = text([i]);
        if (mine.isEmpty) continue;
        final shown = numbers[i] = text(mine);
        final tight = mine.length > 1 || all.length > 1 && Iterable<int>.generate(all.length).any((j) => j != i && (spot[j].dx - spot[i].dx).abs() < 2.2 * headR && (spot[j].dy - spot[i].dy).abs() < headR - head.dy);
        if (tight && shown.isNotEmpty) {
          chips.add((at: spot[i], text: shown, slot: paths.slotOf(one.n), stop: true));
        } else {
          pins.add(i);
        }
      }
    }
    final painter = PathsPainter(
      legs: legs,
      a: [for (final l in legs) at(l.aLat, l.aLon)],
      b: [for (final l in legs) at(l.bLat, l.bLon)],
      dots: [
        if (several)
          for (final (i, s) in all.indexed) (at: spot[i], self: s.self),
      ],
      style: m,
      width: style?.widthPx ?? 3.5,
      dash: style?.dash ?? const [2, 2],
      halo: Color(style?.colours(dark: dark).halo ?? (dark ? 0xFF0D1117 : 0xFFFFFFFF)),
      dark: dark,
    );
    final names = observers.entries.toList(), said = {for (final s in all) _bare(s.stop.name)};
    return Stack(fit: StackFit.expand, children: [
      IgnorePointer(child: CustomPaint(key: const Key('paths-lines'), painter: painter, size: Size.infinite)),
      IgnorePointer(
        child: MarkerLayer(markers: [
          for (final (i, e) in names.indexed)
            Marker(point: LatLng(e.key.$1, e.key.$2), width: 44, height: 44, child: Center(child: LookMarker(key: Key('path-observer-$i'), role: style?.observerSymbol ?? 'observer', plain: true, dark: dark))),
          for (final i in pins)
            Marker(
              point: LatLng(all[i].stop.lat!, all[i].stop.lon!),
              width: 44,
              height: 44,
              child: Center(child: LookMarker(key: Key('path-pin-${all[i].stop.n}'), role: 'repeater', dark: dark)),
            ),
        ]),
      ),
      IgnorePointer(
        child: CustomPaint(
          key: const Key('paths-numbers'),
          size: Size.infinite,
          painter: PathChipsPainter([
            ...counts,
            ...chips,
            for (final i in pins)
              if (numbers[i]!.isNotEmpty) (at: spot[i] + hopBadgeGeometry(look.set, 'repeater', look.k).centre, text: numbers[i]!, slot: paths.slotOf(one!.n), stop: true),
          ], dark: dark, halo: painter.halo),
        ),
      ),
      if (taps)
        Stack(key: const Key('paths-taps'), children: [
          for (final (i, s) in all.indexed)
            Positioned.fromRect(
              rect: Rect.fromCircle(center: spot[i], radius: 20),
              child: ExcludeSemantics(
                child: GestureDetector(
                  key: Key('path-stop-${_id(s.stop)}'),
                  behavior: HitTestBehavior.opaque,
                  // Dots stand close together: the nearest one answers.
                  onTapUp: (d) {
                    final p = spot[i] + d.localPosition - const Offset(20, 20);
                    var best = i;
                    for (var j = 0; j < spot.length; j++) {
                      if ((spot[j] - p).distance < (spot[best] - p).distance) best = j;
                    }
                    paths.ask(all[best].stop);
                  },
                ),
              ),
            ),
          if (several)
            for (final c in chips)
              Positioned.fromRect(
                rect: Rect.fromCircle(center: c.at, radius: 16),
                child: ExcludeSemantics(
                  child: GestureDetector(key: Key('path-number-${c.text}'), behavior: HitTestBehavior.opaque, onTap: () => paths.pick(int.parse(c.text))),
                ),
              ),
        ]),
      MapNameLabels(
        labels: [
          for (final (i, s) in all.indexed)
            MapNameLabel(
              id: _id(s.stop),
              name: s.stop.n == 0 ? 'Sent by ${s.stop.name}' : several || (own[i] ?? '').isEmpty ? _bare(s.stop.name) : '${own[i]} · ${_bare(s.stop.name)}',
              point: LatLng(s.stop.lat!, s.stop.lon!),
              priority: s.self ? 0 : (several ? (s.lit ? 1 : 3) : 1),
              dot: several ? (s.self ? 12 : m.stopRadiusPx + 1) : (pins.contains(i) ? null : 10),
            ),
          // A repeater that is also the observer is named once.
          for (final (i, e) in names.indexed)
            if (!said.contains(e.value)) MapNameLabel(id: 'observer-$i', name: e.value, point: LatLng(e.key.$1, e.key.$2), priority: 2),
        ],
        keepOff: (_) => [
          ...keepOff,
          for (final c in chips) PathChipsPainter.boxOf(c).inflate(1.5),
          for (final c in counts) Rect.fromCenter(center: c.at, width: 56, height: 22),
          for (final i in pins)
            if (numbers[i]!.isNotEmpty) PathChipsPainter.boxOf((at: spot[i] + hopBadgeGeometry(look.set, 'repeater', look.k).centre, text: numbers[i]!, slot: 0, stop: true)).deflate(2),
          for (final (lat, lon) in observers.keys) Rect.fromLTRB(at(lat, lon).dx - headR, at(lat, lon).dy + head.dy - headR, at(lat, lon).dx + headR, at(lat, lon).dy + below),
          for (final (i, l) in legs.indexed)
            if (l.slot >= 0 && !l.last) ..._along(painter.a[i], painter.b[i]),
        ],
      ),
    ]);
  }

  /// Small boxes along a line, close enough that no name fits between them.
  static Iterable<Rect> _along(Offset a, Offset b) sync* {
    final n = math.min(60, (b - a).distance ~/ 12);
    for (var i = 1; i < n; i++) {
      yield Rect.fromCircle(center: Offset.lerp(a, b, i / n)!, radius: 3);
    }
  }
}

/// The lines and the dots.
class PathsPainter extends CustomPainter {
  final List<PathLeg> legs;
  final List<Offset> a, b;
  final List<({Offset at, bool self})> dots;
  final MultiPathStyle style;
  final double width;
  final List<double> dash;
  final Color halo;
  final bool dark;
  const PathsPainter({required this.legs, required this.a, required this.b, required this.dots, required this.style, required this.width, required this.dash, required this.halo, required this.dark});

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    final grays = legs.where((l) => l.slot == -1).length;
    void line(int i, Color c, double w) {
      final d = b[i] - a[i], len = d.distance;
      if (len == 0 || !len.isFinite) return;
      final side = Offset(-d.dy, d.dx) / len * legs[i].off * style.gapPx, p = a[i] + side, q = b[i] + side;
      final paint = Paint()
        ..color = c
        ..strokeWidth = w
        ..strokeCap = legs[i].dashed ? StrokeCap.butt : StrokeCap.round;
      if (!legs[i].dashed) return canvas.drawLine(p, q, paint);
      // A faint solid line under the dashes, and longer dashes: paths close together are followed by eye, not read as stripes.
      final among = dots.isNotEmpty && legs[i].slot >= 0, dash = among ? style.dash : this.dash;
      if (among) canvas.drawLine(p, q, Paint()..color = c.withValues(alpha: style.underOpacity)..strokeWidth = w);
      final on = dash.first * width, step = on + dash.last * width;
      // Far off the screen when zoomed in: the dashes start near it.
      final path = Path();
      // Each color starts its dashes elsewhere: side by side in step they would read as stripes across.
      for (var s = among ? -(legs[i].slot % 3) / 3 * step : 0.0; s < len && s < 20000; s += step) {
        if (s + on <= 0) continue;
        final x = Offset.lerp(p, q, math.max(0, s) / len)!, y = Offset.lerp(p, q, math.min(1, (s + on) / len))!;
        if (math.max(x.dx, y.dx) < -9 || math.max(x.dy, y.dy) < -9 || math.min(x.dx, y.dx) > size.width + 9 || math.min(x.dy, y.dy) > size.height + 9) continue;
        path
          ..moveTo(x.dx, x.dy)
          ..lineTo(y.dx, y.dy);
      }
      canvas.drawPath(path, paint..style = PaintingStyle.stroke);
    }

    final order = [
      for (var i = 0; i < legs.length; i++) if (legs[i].slot == -1) i,
      for (var i = 0; i < legs.length; i++) if (legs[i].slot == kSharedSlot) i,
      for (var i = 0; i < legs.length; i++) if (legs[i].slot >= 0 && legs[i].last) i,
      for (var i = 0; i < legs.length; i++) if (legs[i].slot >= 0 && !legs[i].last) i,
    ];
    for (final i in order) {
      if (legs[i].slot >= 0 && !legs[i].last && legs[i].sure) line(i, halo.withValues(alpha: .8), width + 2);
    }
    for (final i in order) {
      final l = legs[i], c = Color(style.line(l.slot, dark: dark));
      if (l.many.isNotEmpty) {
        line(i, c, l.last ? style.lastWidthPx * 1.5 : style.sharedWidthPx);
        continue;
      }
      line(i, l.slot < 0 ? c.withValues(alpha: grays > 8 ? .5 : .85) : c, l.slot < 0 ? style.otherWidthPx : (l.last ? style.lastWidthPx : width));
    }
    final dot = Color(style.stop(dark: dark));
    for (final d in [...dots]..sort((x, y) => x.self == y.self ? 0 : (x.self ? 1 : -1))) {
      if (d.self) {
        canvas.drawCircle(d.at, 12, Paint()..color = halo.withValues(alpha: .7));
        canvas.drawCircle(
          d.at,
          12,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = dot,
        );
      }
      final r = d.self ? 6.5 : style.stopRadiusPx;
      canvas.drawCircle(d.at, r + 1.25, Paint()..color = halo);
      canvas.drawCircle(d.at, r, Paint()..color = dot);
    }
  }

  @override
  bool shouldRepaint(PathsPainter o) => true;
}

class PathChipsPainter extends CustomPainter {
  final List<PathChip> chips;
  final bool dark;
  final Color halo;
  const PathChipsPainter(this.chips, {required this.dark, required this.halo});

  static TextPainter _text(PathChip c, Color? color) => TextPainter(
        text: TextSpan(text: c.text, style: TextStyle(fontFamily: 'IBMPlexSans', fontSize: 11, height: 1, fontWeight: FontWeight.w700, color: color)),
        textDirection: TextDirection.ltr,
      )..layout();
  static Rect _box(PathChip c, TextPainter tp) => Rect.fromCenter(center: c.at, width: math.max(20.0, tp.width + 11), height: 20);

  /// The room a number takes: wider when it stands for several stops.
  static Rect boxOf(PathChip c) {
    final tp = _text(c, null), box = _box(c, tp);
    tp.dispose();
    return box;
  }

  @override
  void paint(Canvas canvas, Size size) {
    for (final c in chips) {
      // How many paths a shared line stands for: plain, so it is never taken for a path's own number.
      final count = c.slot == kSharedSlot, ink = count ? (fill: halo, number: Color(multiPathStyle().stop(dark: dark))) : pathInk(c.slot, dark: dark);
      final tp = _text(c, c.stop ? Color(multiPathStyle().stop(dark: dark)) : ink.number);
      final box = RRect.fromRectAndRadius(_box(c, tp), const Radius.circular(10));
      canvas.drawRRect(box.inflate(1.5), Paint()..color = halo);
      if (c.stop) {
        canvas.drawRRect(box, Paint()..color = halo);
        canvas.drawRRect(
          box.deflate(1),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = ink.fill,
        );
      } else {
        canvas.drawRRect(box, Paint()..color = ink.fill);
      }
      tp.paint(canvas, c.at - Offset(tp.width / 2, tp.height / 2));
      tp.dispose();
    }
  }

  @override
  bool shouldRepaint(PathChipsPainter o) => true;
}
