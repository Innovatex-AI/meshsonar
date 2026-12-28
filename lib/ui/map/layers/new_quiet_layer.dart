// The "New and quiet repeaters" layer (website: components/map/board-overlay.ts): new = filled green dot, quiet = red ring, every
// other repeater of the region a small grey dot. The name and the ID (first 2 bytes of the key) stand beside a dot in its color
// with a halo and no box; a name with no free place is left out, never cut and never under a card (the rule of
// repeater_name_labels.dart, whose placement it uses). A tap goes to the map's own resolver: the same repeater panel as elsewhere.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsProperties;
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/map_prefs.dart';
import '../../../core/time_format.dart' as tf;
import '../../../core/v1/region_board_api.dart';
import '../../design/map_tokens.dart';
import 'map_layer.dart' show MapHit, RepeaterHit;
import 'new_quiet_model.dart';
import 'repeater_map_source.dart' show RepeaterPoint, RepeaterPointSource, RosterRegion, kRosterLayerId;
import 'repeater_name_labels.dart' show LabelCandidate, LabelPainter, PlacedLabel, TextLru, drivingLabelBudget, labelBoundsFor, placeRepeaterLabels, rectInside;

enum BoardKind { fresh, quiet, other }

/// One dot, ready to draw.
class BoardDot {
  final BoardRow row;
  final BoardKind kind;
  final LatLng at;
  const BoardDot(this.row, this.kind, this.at);
}

/// Everything the layer draws for [choice], bottom to top: grey, quiet, new. A repeater that is both is new. A kind that is
/// switched off is left out, not drawn grey.
List<BoardDot> boardDots(NewQuietFeed feed, NewQuietChoice choice) {
  final fresh = feed.fresh(choice.days), quiet = feed.quiet(choice.days);
  final named = {for (final r in fresh) r.key, for (final r in quiet) r.key};
  LatLng? at(BoardRow r) => r.position == null ? null : LatLng(r.position!.lat, r.position!.lon);
  final freshKeys = {for (final r in fresh) r.key};
  return [
    for (final r in feed.board?.rows ?? const <BoardRow>[])
      if (!named.contains(r.key))
        if (at(r) case final p?) BoardDot(r, BoardKind.other, p),
    if (choice.quiet)
      for (final r in quiet.reversed)
        if (!(choice.fresh && freshKeys.contains(r.key)))
          if (at(r) case final p?) BoardDot(r, BoardKind.quiet, p),
    if (choice.fresh)
      for (final r in fresh.reversed)
        if (at(r) case final p?) BoardDot(r, BoardKind.fresh, p),
  ];
}

RepeaterPoint boardPoint(BoardRow r, RosterRegion region) => RepeaterPoint(
  layerId: kRosterLayerId,
  source: RepeaterPointSource.roster,
  key: r.key,
  name: r.label,
  isRoom: r.isRoom,
  lat: r.position!.lat,
  lon: r.position!.lon,
  band: 0,
  lastSeen: r.lastHeardAt,
  region: region,
);

class NewQuietLayer extends StatefulWidget {
  final NewQuietFeed feed;
  final NewQuietChoice choice;

  /// The map underneath is dark ([labelToneFor]).
  final bool darkMap;
  final String? selectedKey;

  /// A drive is running: fewer names.
  final bool fewer;
  final LatLng? puck;
  final EdgeInsets inset;

  /// Cards over the map: no name goes under one.
  final List<Rect> Function(Size size)? avoid;

  /// Another value when the cards have changed: the names are placed again.
  final Object? avoidVersion;
  final ValueChanged<MapHit> onHit;
  const NewQuietLayer({
    super.key,
    required this.feed,
    required this.choice,
    required this.darkMap,
    required this.onHit,
    this.selectedKey,
    this.fewer = false,
    this.puck,
    this.inset = EdgeInsets.zero,
    this.avoid,
    this.avoidVersion,
  });

  static const ValueKey<String> paintKey = ValueKey('new-quiet-paint');

  @override
  State<NewQuietLayer> createState() => _NewQuietLayerState();
}

class _NewQuietLayerState extends State<NewQuietLayer> {
  /// Names keep their place beside their dot until the map has moved enough to look for places again.
  static const double _zoomStep = 0.1, _moveStep = 24;
  Object? _version;
  double _zoom = -1, _rotation = 0;
  Size _size = Size.zero;
  LatLng? _refCenter;
  Offset _refScreen = Offset.zero;
  List<BoardDot> _dots = const [];
  Object? _dotsFor;
  Map<String, Rect> _names = const {}; // key -> box, from the dot

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.feed, MapPrefs.shared]),
    builder: (context, _) => _draw(context),
  );

  Widget _draw(BuildContext context) {
    final feed = widget.feed, region = feed.region;
    if (feed.board == null || region == null) return const SizedBox.shrink();
    final camera = MapCamera.of(context);
    final fresh = feed.fresh(widget.choice.days), quiet = feed.quiet(widget.choice.days);
    final dotsFor = Object.hash(identityHashCode(feed.board), identityHashCode(fresh), identityHashCode(quiet), widget.choice);
    if (_dotsFor != dotsFor) {
      _dotsFor = dotsFor;
      _dots = boardDots(feed, widget.choice);
    }
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.6);
    final fontSize = 13.0 * MapPrefs.shared.labelScale;
    final look = BoardLook(darkMap: widget.darkMap, fontSize: fontSize, scaler: scaler, iconScale: MapPrefs.shared.iconScale);
    // Screen points of a turned map too: names and dots stand upright, so the layer is not turned with the map.
    final size = camera.nonRotatedSize;
    final at = [for (final d in _dots) camera.latLngToScreenOffset(d.at)];

    final version = Object.hash(dotsFor, look, widget.inset, widget.fewer, widget.selectedKey, widget.puck, widget.avoidVersion);
    final keepIn = labelBoundsFor(size, widget.inset).inflate(0.5);
    final covered = widget.avoid?.call(size) ?? const <Rect>[];
    final need = version != _version ||
        size != _size ||
        (camera.zoom - _zoom).abs() > _zoomStep ||
        (camera.rotation - _rotation).abs() > 1 ||
        _refCenter == null ||
        (camera.latLngToScreenOffset(_refCenter!) - _refScreen).distance > _moveStep ||
        [for (final (i, d) in _dots.indexed) ?_names[d.row.key]?.shift(at[i])].any((r) => !rectInside(keepIn, r) || covered.any((c) => c.overlaps(r.deflate(0.5))));
    if (need) {
      _version = version;
      _size = size;
      _zoom = camera.zoom;
      _rotation = camera.rotation;
      _refCenter = camera.center;
      _refScreen = camera.latLngToScreenOffset(camera.center);
      _names = _place(at, look, size, camera, covered);
    }
    final painter = NewQuietPainter(dots: _dots, at: at, names: _names, look: look, selectedKey: widget.selectedKey, onPick: (d) => _pick(d, region));
    return GestureDetector(
      behavior: HitTestBehavior.deferToChild,
      onTapUp: (t) {
        final d = painter.pickAt(t.localPosition);
        if (d != null) _pick(d, region);
      },
      child: CustomPaint(key: NewQuietLayer.paintKey, painter: painter, size: size, isComplex: true),
    );
  }

  void _pick(BoardDot d, RosterRegion region) => widget.onHit(RepeaterHit(boardPoint(d.row, region)));

  Map<String, Rect> _place(List<Offset> at, BoardLook look, Size size, MapCamera camera, List<Rect> covered) {
    final screen = Offset.zero & size;
    final center = screen.center;
    final anchors = <String, Offset>{};
    final cands = <LabelCandidate>[];
    for (final (i, d) in _dots.indexed) {
      if (!screen.contains(at[i]) || covered.any((r) => r.contains(at[i]))) continue; // a dot under a panel has no name beside it
      final selected = d.row.key == widget.selectedKey;
      if (d.kind == BoardKind.other && !selected) continue; // a grey dot may lie under a name
      anchors[d.row.key] = at[i];
      cands.add(LabelCandidate(
        id: d.row.key,
        text: '${d.row.label}\n${d.row.id}',
        anchor: at[i],
        markerRadius: look.radius(d.kind) + 3,
        priority: selected ? 0 : (d.kind == BoardKind.fresh ? 1 : 2),
        distance: (at[i] - center).distance,
      ));
    }
    final placed = placeRepeaterLabels(
      candidates: cands,
      measure: look.measure,
      bounds: labelBoundsFor(size, widget.inset),
      obstacles: [
        ...covered,
        if (widget.puck case final p?) Rect.fromCircle(center: camera.latLngToScreenOffset(p), radius: 20),
      ],
      budget: widget.fewer ? drivingLabelBudget(40) : 60,
    );
    return {for (final PlacedLabel p in placed) p.candidate.id: p.rect.shift(-anchors[p.candidate.id]!)};
  }
}

/// Colors and text of the layer on one map.
@immutable
class BoardLook {
  final bool darkMap;
  final double fontSize, iconScale;
  final TextScaler scaler;
  const BoardLook({required this.darkMap, required this.fontSize, required this.scaler, this.iconScale = 1});

  Color color(BoardKind k) => switch (k) {
    BoardKind.fresh => MapTokens.boardNew(darkMap: darkMap),
    BoardKind.quiet => MapTokens.boardQuiet(darkMap: darkMap),
    BoardKind.other => MapTokens.boardOther(darkMap: darkMap),
  };
  Brightness get _map => darkMap ? Brightness.dark : Brightness.light;
  Color get halo => MapTokens.mapHalo(_map);
  Color get ink => MapTokens.mapInk(_map);
  double radius(BoardKind k) => (k == BoardKind.other ? 4 : 7) * iconScale;

  static const Offset pad = Offset(3, 1);
  static final TextLru _cache = TextLru();

  /// [text] is the name, a line break, the ID. With [outline] both lines are the halo.
  TextPainter lay(String text, {required Color name, bool outline = false}) {
    final key = '$text|${name.toARGB32()}|$outline|$darkMap|$fontSize|${scaler.scale(fontSize)}';
    return _cache.get(key, () {
      final cut = text.indexOf('\n');
      Paint stroke() => Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.5
        ..strokeJoin = StrokeJoin.round
        ..color = halo;
      TextStyle style(double size, FontWeight w, Color c, {String? family}) =>
          TextStyle(fontFamily: family, fontSize: size, fontWeight: w, height: 1.2, color: outline ? null : c, foreground: outline ? stroke() : null);
      return TextPainter(
        text: TextSpan(children: [
          TextSpan(text: text.substring(0, cut), style: style(fontSize, FontWeight.w600, name, family: LabelPainter.nameFamily)),
          TextSpan(text: text.substring(cut), style: style(fontSize * 0.88, FontWeight.w500, ink, family: 'IBMPlexMono')),
        ]),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();
    });
  }

  Size measure(String text) {
    final t = lay(text, name: ink);
    return Size(t.width + 2 * pad.dx, t.height + 2 * pad.dy);
  }

  @override
  bool operator ==(Object other) =>
      other is BoardLook && other.darkMap == darkMap && other.fontSize == fontSize && other.iconScale == iconScale && other.scaler == scaler;
  @override
  int get hashCode => Object.hash(darkMap, fontSize, iconScale, scaler);
}

/// Draws one dot of [kind] (the map, the legend and the lists share it).
void paintBoardDot(Canvas canvas, Offset c, BoardKind kind, BoardLook look, {bool glow = true, bool selected = false}) {
  final color = look.color(kind), r = look.radius(kind);
  if (kind == BoardKind.other) {
    canvas.drawCircle(c, r + 1, Paint()..color = look.halo);
    canvas.drawCircle(c, r, Paint()..color = color);
  } else {
    if (glow) {
      canvas.drawCircle(c, r + 4, Paint()
        ..color = color.withValues(alpha: 0.38)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5));
    }
    if (kind == BoardKind.fresh) {
      canvas.drawCircle(c, r, Paint()..color = look.halo);
      canvas.drawCircle(c, r - 1.5, Paint()..color = color);
    } else {
      canvas.drawCircle(c, r, Paint()..color = look.halo.withValues(alpha: 0.6));
      canvas.drawCircle(c, r, Paint()..color = color.withValues(alpha: 0.22));
      canvas.drawCircle(c, r - 1, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..color = color);
    }
  }
  if (selected) {
    canvas.drawCircle(c, r + 5, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = look.ink);
  }
}

class NewQuietPainter extends CustomPainter {
  final List<BoardDot> dots;
  final List<Offset> at;
  final Map<String, Rect> names;
  final BoardLook look;
  final String? selectedKey;
  final ValueChanged<BoardDot>? onPick;
  NewQuietPainter({required this.dots, required this.at, required this.names, required this.look, this.selectedKey, this.onPick});

  /// The names as drawn, on the screen (tests).
  List<(BoardDot, Rect)> get drawnNames => [
    for (final (i, d) in dots.indexed)
      if (names[d.row.key] case final r?) (d, r.shift(at[i])),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final view = (Offset.zero & size).inflate(20);
    for (final (i, d) in dots.indexed) {
      if (view.contains(at[i])) paintBoardDot(canvas, at[i], d.kind, look, selected: d.row.key == selectedKey);
    }
    for (final (d, r) in drawnNames) {
      final text = '${d.row.label}\n${d.row.id}', name = d.kind == BoardKind.other ? look.ink : look.color(d.kind);
      final o = r.topLeft + BoardLook.pad;
      look.lay(text, name: name, outline: true).paint(canvas, o);
      look.lay(text, name: name).paint(canvas, o);
    }
  }

  /// The dot under a finger (22 pt around it), else the name under it. New and quiet go before grey.
  BoardDot? pickAt(Offset p) {
    BoardDot? best;
    var near = double.infinity;
    for (final (i, d) in dots.indexed) {
      final far = (at[i] - p).distance;
      if (far > 22) continue;
      final weighed = far + (d.kind == BoardKind.other ? 12 : 0);
      if (weighed < near) {
        near = weighed;
        best = d;
      }
    }
    return best ?? drawnNames.where((n) => n.$2.contains(p)).firstOrNull?.$1;
  }

  @override
  bool? hitTest(Offset position) => pickAt(position) != null;

  @override
  SemanticsBuilderCallback get semanticsBuilder => (size) => [
    for (final (i, d) in dots.indexed)
      if (d.kind != BoardKind.other && (Offset.zero & size).contains(at[i]))
        CustomPainterSemantics(
          key: ValueKey('board-${d.row.key}'),
          rect: Rect.fromCircle(center: at[i], radius: math.max(22, look.radius(d.kind))),
          properties: SemanticsProperties(
            button: true,
            label: '${d.row.label}, ${d.kind == BoardKind.fresh ? 'new, first heard ${tf.calendarDay(d.row.firstHeardAt)}' : 'quiet, last heard ${tf.calendarDay(d.row.lastHeardAt)}'}',
            textDirection: TextDirection.ltr,
            onTap: onPick == null ? null : () => onPick!(d),
          ),
        ),
  ];

  @override
  bool shouldRepaint(NewQuietPainter old) => true;
  @override
  bool shouldRebuildSemantics(NewQuietPainter oldDelegate) => !identical(oldDelegate.dots, dots) || oldDelegate.names != names;
}

/// The mark of one kind beside a word: the legend, the Layers sheet.
class BoardKey extends StatelessWidget {
  final BoardKind kind;
  const BoardKey(this.kind, {super.key});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(size: const Size.square(16), painter: _KeyPainter(kind, Theme.of(context).brightness == Brightness.dark)),
  );
}

class _KeyPainter extends CustomPainter {
  final BoardKind kind;
  final bool dark;
  _KeyPainter(this.kind, this.dark);
  @override
  void paint(Canvas canvas, Size size) =>
      paintBoardDot(canvas, size.center(Offset.zero), kind, BoardLook(darkMap: dark, fontSize: 13, scaler: TextScaler.noScaling, iconScale: 0.86), glow: false);
  @override
  bool shouldRepaint(_KeyPainter o) => o.kind != kind || o.dark != dark;
}
