// Pick where a repeater is: a full-screen map that moves under a fixed pin, or typed coordinates. It only returns the point; nothing is
// sent or saved here. Layers and location are the buttons of every map (map/page_map_controls.dart), with zoom above them.
//
// Keys: 'location-picker', 'location-pin', 'location-zoom-in', 'location-zoom-out', 'location-lat',
// 'location-lon', 'location-use', 'location-cancel'.
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import '../../core/privacy_zones.dart' show wrapLon;
import '../app.dart' show AppScope;
import '../design/app_surfaces.dart' show showAppToast;
import '../design/app_symbols.dart';
import '../design/tokens.dart';
import '../map/map_preview.dart';
import '../map/overlays/map_controls.dart' show MapControlButton;
import '../map/region_center.dart';
import '../map/still/path_map.dart' show stillMapTiles;
import 'map_parts.dart' show mapPoint;

/// Opens the picker for [name] at [lat], [lon] (else where the phone was last, else the region). The point, or null when cancelled.
Future<LatLng?> pickLocation(BuildContext context, {double? lat, double? lon, required String name}) =>
    Navigator.of(context).push<LatLng>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => LocationPicker(name: name, lat: lat, lon: lon)));

final RegExp _pair = RegExp(r'^\s*(-?\d+(?:\.\d+)?)\s*[,\s]\s*(-?\d+(?:\.\d+)?)\s*$');

/// Two coordinates pasted together ("40.09, -83.01"), or null. "40,09" is one number with a decimal comma.
(double, double)? parsePair(String s) {
  if (!s.contains('.') && !s.trim().contains(' ')) return null;
  final m = _pair.firstMatch(s);
  return m == null ? null : (double.parse(m.group(1)!), double.parse(m.group(2)!));
}

class LocationPicker extends StatefulWidget {
  final String name;
  final double? lat, lon;
  final bool? tiles;
  const LocationPicker({super.key = const Key('location-picker'), required this.name, this.lat, this.lon, this.tiles});
  @override
  State<LocationPicker> createState() => _LocationPickerState();
}

class _LocationPickerState extends State<LocationPicker> {
  final MapController _map = MapController();
  final TextEditingController _lat = TextEditingController(), _lon = TextEditingController();
  final FocusNode _latFocus = FocusNode(), _lonFocus = FocusNode();
  late LatLng _point;
  late double _zoom;
  bool _started = false;
  String? _latError, _lonError;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final s = AppScope.maybeOf(context);
    final given = mapPoint(widget.lat, widget.lon);
    final phone = s?.phoneFix?.fix;
    final region = s == null ? null : viewedRegionCenter(s);
    final (at, zoom) = given != null
        ? (given, 16)
        : phone != null
            ? (LatLng(phone.lat, phone.lon), 15)
            : (region ?? continentalCenter, region == null ? continentalZoom : 10);
    _point = at;
    _zoom = zoom.toDouble();
    _write();
  }

  @override
  void dispose() {
    _map.dispose();
    _lat.dispose();
    _lon.dispose();
    _latFocus.dispose();
    _lonFocus.dispose();
    super.dispose();
  }

  void _write() {
    _lat.text = _point.latitude.toStringAsFixed(5);
    _lon.text = _point.longitude.toStringAsFixed(5);
    _latError = _lonError = null;
  }

  void _moved(MapCamera cam, bool byHand) {
    if (!byHand) return;
    if (_latFocus.hasFocus || _lonFocus.hasFocus) FocusManager.instance.primaryFocus?.unfocus();
    double r(double v) => double.parse(v.toStringAsFixed(5));
    setState(() {
      _point = LatLng(r(cam.center.latitude), r(wrapLon(cam.center.longitude)));
      _write();
    });
  }

  void _typed() {
    for (final c in [_lat, _lon]) {
      if (parsePair(c.text) case final both?) {
        _lat.text = '${both.$1}';
        _lon.text = '${both.$2}';
        break;
      }
    }
    double? read(TextEditingController c, double max) {
      final v = double.tryParse(c.text.trim().replaceAll(',', '.').replaceAll('\u2212', '-'));
      return v == null || !v.isFinite || v.abs() > max ? null : v;
    }

    final la = read(_lat, 90), lo = read(_lon, 180);
    setState(() {
      _latError = la == null ? '-90 to 90' : null;
      _lonError = lo == null ? '-180 to 180' : null;
      if (la == null || lo == null) return;
      _point = LatLng(la, lo);
      _map.move(_point, _map.camera.zoom);
    });
  }

  void _zoomBy(double by) => _map.move(_map.camera.center, (_map.camera.zoom + by).clamp(2, 18));

  /// The location button: the pin is where the phone is. An old position says its age until a newer one moves the map again.
  void _located(LatLng at) {
    setState(() {
      _point = at;
      _write();
    });
    if (AppScope.maybeOf(context)?.phoneFixNote case final note?) showAppToast(context, note);
  }

  @override
  Widget build(BuildContext context) {
    final map = Stack(children: [
      Positioned.fill(
        child: MapPreview(
          controller: _map,
          center: _point,
          zoom: _zoom,
          interaction: MapPreviewInteraction.edit,
          tiles: stillMapTiles(widget.tiles),
          onPositionChanged: _moved,
          locateZoom: 16,
          onLocated: _located,
          moreButtons: [
            MapControlButton(key: const Key('location-zoom-in'), icon: const AppSymbolIcon(AppSymbols.plus, scaleWithText: false), label: 'Zoom in', onPressed: () => _zoomBy(1)),
            MapControlButton(key: const Key('location-zoom-out'), icon: const AppSymbolIcon(AppSymbols.minus, scaleWithText: false), label: 'Zoom out', onPressed: () => _zoomBy(-1)),
          ],
        ),
      ),
      Positioned.fill(
        child: IgnorePointer(
          child: ExcludeSemantics(child: CustomPaint(key: const Key('location-pin'), painter: _PinPainter(Theme.of(context).colorScheme.primary, Theme.of(context).colorScheme.surface))),
        ),
      ),
    ]);
    return Scaffold(
      appBar: AppBar(automaticallyImplyLeading: false, title: Text(widget.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(builder: (context, box) {
          // A phone on its side: the fields sit beside the map.
          final beside = box.maxWidth > 560 && box.maxHeight < 420;
          final panel = SingleChildScrollView(padding: const EdgeInsets.all(Layout.screenMargin), child: _panel(context));
          return Flex(direction: beside ? Axis.horizontal : Axis.vertical, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: map),
            if (beside)
              SizedBox(width: 280, child: panel)
            else
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: box.maxHeight * 0.65),
                child: Center(heightFactor: 1, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: Layout.sheetMaxWidth), child: panel)),
              ),
          ]);
        }),
      ),
    );
  }

  Widget _panel(BuildContext context) {
    final big = MediaQuery.textScalerOf(context).scale(10) > 14;
    Widget field(String key, String label, TextEditingController c, FocusNode f, String? error) => TextField(
          key: Key(key),
          controller: c,
          focusNode: f,
          keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(labelText: label, errorText: error),
          onChanged: (_) => _typed(),
        );
    final lat = field('location-lat', 'Latitude', _lat, _latFocus, _latError);
    final lon = field('location-lon', 'Longitude', _lon, _lonFocus, _lonError);
    final use = FilledButton(
      key: const Key('location-use'),
      style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
      onPressed: _latError != null || _lonError != null ? null : () => Navigator.of(context).pop(_point),
      child: const Text('Use this location'),
    );
    final cancel = TextButton(
      key: const Key('location-cancel'),
      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
      onPressed: () => Navigator.of(context).pop(),
      child: const Text('Cancel'),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, spacing: Gap.m, children: [
      Text('Move the map until the pin is on the right spot.', style: Theme.of(context).textTheme.bodyMedium),
      if (big) ...[lat, lon] else Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: Gap.m, children: [Expanded(child: lat), Expanded(child: lon)]),
      if (big) ...[use, cancel] else Row(spacing: Gap.s, children: [cancel, Expanded(child: use)]),
    ]);
  }
}

/// The pin: its tip is the middle of the map.
class _PinPainter extends CustomPainter {
  final Color color, edge;
  const _PinPainter(this.color, this.edge);

  @override
  void paint(Canvas canvas, Size size) {
    final tip = size.center(Offset.zero);
    const r = 15.0;
    final head = tip - const Offset(0, 34);
    final path = Path()
      ..moveTo(tip.dx, tip.dy)
      ..quadraticBezierTo(tip.dx - 3, tip.dy - 11, head.dx - r * 0.82, head.dy + r * 0.57)
      ..arcToPoint(head + const Offset(r * 0.82, r * 0.57), radius: const Radius.circular(r), largeArc: true)
      ..quadraticBezierTo(tip.dx + 3, tip.dy - 11, tip.dx, tip.dy)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..strokeJoin = StrokeJoin.round
        ..color = edge,
    );
    canvas.drawPath(path, Paint()..color = color);
    canvas.drawCircle(head, 5, Paint()..color = edge);
  }

  @override
  bool shouldRepaint(_PinPainter o) => o.color != color || o.edge != edge;
}
