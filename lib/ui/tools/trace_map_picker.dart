// Trace path using the map (the official app's second way to build a trace): the repeaters your radio knows with a
// position, on the map; tap them in order to build the path, then Use this path. Repeaters without a position stay in
// the list picker ("Add a hop").
//
// Keys: 'trace-map-screen', 'trace-map-pin-<first 8 hex>', 'trace-map-undo', 'trace-map-done', 'trace-map-count'.
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../radio/inbound.dart';
import '../../radio/tools/tool_frames.dart' show maxTraceHops;
import '../design/tokens.dart';
import '../map/map_preview.dart';
import 'tool_kit.dart';
import '../../radio/path_tools.dart' show unnamedLabel;

/// The repeaters of [contacts] that can be placed on a map.
List<RadioContact> traceMapCandidates(List<RadioContact> contacts) =>
    [for (final c in contacts) if (c.lat != null && c.lon != null && !(c.lat == 0 && c.lon == 0)) c];

/// Opens the map; returns the picked repeaters in order, or null when cancelled. [already]: the names of the hops the path has; the picked ones come after them.
Future<List<RadioContact>?> pickTraceOnMap(BuildContext context, List<RadioContact> contacts, {List<String> already = const []}) =>
    Navigator.of(context).push<List<RadioContact>>(MaterialPageRoute(builder: (_) => TraceMapPicker(contacts: traceMapCandidates(contacts), already: already)));

class TraceMapPicker extends StatefulWidget {
  final List<RadioContact> contacts;
  final List<String> already;
  const TraceMapPicker({super.key, required this.contacts, this.already = const []});
  @override
  State<TraceMapPicker> createState() => _TraceMapPickerState();
}

class _TraceMapPickerState extends State<TraceMapPicker> {
  final List<RadioContact> _picked = [];

  int get _room => maxTraceHops - widget.already.length - _picked.length;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final pts = [for (final c in widget.contacts) LatLng(c.lat!, c.lon!)];
    final fit = pts.length < 2 ? null : CameraFit.bounds(bounds: LatLngBounds.fromPoints(pts), padding: const EdgeInsets.all(48), maxZoom: 14);
    return Scaffold(
      key: const Key('trace-map-screen'),
      appBar: AppBar(title: const Text('Trace path on the map')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, Layout.screenMargin, Gap.s),
          child: Text(
            widget.contacts.isEmpty
                ? 'None of your repeaters has shared a position yet. Use Add a hop to pick from the list.'
                : widget.already.isEmpty
                    ? 'Tap repeaters in the order the trace should go, nearest to you first.'
                    : 'Tap the repeaters that come after ${widget.already.last}, in order.',
            style: t.textTheme.bodyMedium,
          ),
        ),
        Expanded(
          child: widget.contacts.isEmpty
              ? const SizedBox.shrink()
              : MapPreview(
                  center: pts.first,
                  zoom: 11,
                  fit: fit,
                  interaction: MapPreviewInteraction.edit,
                  tiles: ToolMap.tilesEnabled,
                  overlays: [
                    PolylineLayer(polylines: [
                      if (_picked.length > 1) Polyline(points: [for (final c in _picked) LatLng(c.lat!, c.lon!)], strokeWidth: 3, color: cs.primary),
                    ]),
                    _PinNames(widget.contacts),
                    MarkerLayer(markers: [
                      for (final c in widget.contacts)
                        Marker(
                          point: LatLng(c.lat!, c.lon!),
                          width: 44,
                          height: 44,
                          child: Semantics(
                            button: true,
                            label: '${c.name.isEmpty ? 'Repeater' : c.name}${_picked.contains(c) ? ', hop ${widget.already.length + _picked.lastIndexOf(c) + 1}' : ''}',
                            child: GestureDetector(
                              key: Key('trace-map-pin-${c.publicKeyHex.substring(0, 8)}'),
                              behavior: HitTestBehavior.opaque,
                              onTap: _room <= 0 ? null : () => setState(() => _picked.add(c)),
                              child: Center(
                                child: Container(
                                  width: 28,
                                  height: 28,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: _picked.contains(c) ? cs.primary : cs.surface,
                                    border: Border.all(color: cs.primary, width: 2),
                                  ),
                                  child: Text(
                                    _picked.contains(c) ? '${widget.already.length + _picked.lastIndexOf(c) + 1}' : '',
                                    style: TextStyle(color: cs.onPrimary, fontWeight: FontWeight.w700, fontSize: 13),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ]),
                  ],
                ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(Layout.screenMargin),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              Text(
                widget.already.isEmpty && _picked.isEmpty
                    ? 'No hops picked'
                    : [...widget.already, for (final c in _picked) c.name.isEmpty ? unnamedLabel(c.publicKeyHex, 'Repeater') : c.name].join(' › '),
                key: const Key('trace-map-count'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: Gap.s),
              Wrap(alignment: WrapAlignment.end, spacing: Gap.s, runSpacing: Gap.xs, children: [
                TextButton(key: const Key('trace-map-undo'), onPressed: _picked.isEmpty ? null : () => setState(_picked.removeLast), child: const Text('Undo')),
                FilledButton(
                  key: const Key('trace-map-done'),
                  onPressed: _picked.isEmpty ? null : () => Navigator.of(context).pop(List.of(_picked)),
                  child: const Text('Use this path'),
                ),
              ]),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// The repeaters' names under their pins, as many as fit without touching; zooming in shows the rest.
class _PinNames extends StatelessWidget {
  final List<RadioContact> contacts;
  const _PinNames(this.contacts);

  @override
  Widget build(BuildContext context) {
    final cam = MapCamera.of(context);
    final cs = Theme.of(context).colorScheme;
    final style = TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cs.onSurface, shadows: [for (final o in const [Offset(1, 1), Offset(-1, 1), Offset(1, -1), Offset(-1, -1)]) Shadow(color: cs.surface, offset: o, blurRadius: 1)]);
    final pins = [for (final c in contacts) (c, cam.latLngToScreenOffset(LatLng(c.lat!, c.lon!)))];
    final taken = [for (final (_, o) in pins) Rect.fromCircle(center: o, radius: 14)];
    final names = <Widget>[];
    for (final (c, at) in pins) {
      if (c.name.isEmpty || !(Offset.zero & cam.nonRotatedSize).inflate(40).contains(at)) continue;
      final tp = TextPainter(text: TextSpan(text: c.name, style: style), textDirection: TextDirection.ltr, textScaler: MediaQuery.textScalerOf(context), maxLines: 1, ellipsis: '…')..layout(maxWidth: MediaQuery.textScalerOf(context).scale(140));
      final box = Rect.fromLTWH(at.dx - tp.width / 2, at.dy + 16, tp.width, tp.height);
      tp.dispose();
      if (taken.any(box.overlaps)) continue;
      taken.add(box);
      names.add(Positioned.fromRect(rect: box.inflate(1), child: ExcludeSemantics(child: Text(c.name, key: Key('trace-map-name-${c.publicKeyHex.substring(0, 8)}'), style: style, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center))));
    }
    return IgnorePointer(child: Stack(children: names));
  }
}
