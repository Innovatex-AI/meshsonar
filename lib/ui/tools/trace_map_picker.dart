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
import '../map/look_marker.dart';
import '../map/map_preview.dart';
import '../repeaters/map_parts.dart' show MapNameLabel, MapNameLabels, repeaterMapFit;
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

  static String _name(RadioContact c) => c.name.isEmpty ? unnamedLabel(c.publicKeyHex, 'Repeater') : c.name;

  static (String, double, double) _spot(RadioContact c) => (_name(c), c.lat!, c.lon!);
  late final List<RadioContact> _named = () {
    final said = <(String, double, double)>{};
    return [for (final c in widget.contacts) if (said.add(_spot(c))) c];
  }();

  int get _room => maxTraceHops - widget.already.length - _picked.length;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final pts = [for (final c in widget.contacts) LatLng(c.lat!, c.lon!)];
    int? hop(RadioContact c) => _picked.contains(c) ? widget.already.length + _picked.lastIndexOf(c) + 1 : null;
    final hint = Text(
      widget.contacts.isEmpty
          ? 'None of your repeaters has shared a position yet. Use Add a hop to pick from the list.'
          : widget.already.isEmpty
              ? 'Tap repeaters in the order the trace should go, nearest to you first.'
              : 'Tap the repeaters that come after ${widget.already.last}, in order.',
      style: t.textTheme.bodyMedium,
    );
    final map = widget.contacts.isEmpty
        ? const SizedBox.shrink()
        : MapPreview(
            center: pts.first,
            zoom: 11,
            fit: pts.length < 2 ? null : repeaterMapFit(context, pts, full: true),
            interaction: MapPreviewInteraction.edit,
            tiles: ToolMap.tilesEnabled,
            overlays: [
              PolylineLayer(polylines: [
                if (_picked.length > 1) Polyline(points: [for (final c in _picked) LatLng(c.lat!, c.lon!)], strokeWidth: 3, color: cs.primary),
              ]),
              MarkerLayer(markers: [
                for (final c in widget.contacts)
                  Marker(
                    point: LatLng(c.lat!, c.lon!),
                    width: LookTapTarget.box,
                    height: LookTapTarget.box,
                    child: LookTapTarget(
                      key: Key('trace-map-pin-${c.publicKeyHex.substring(0, 8)}'),
                      role: 'repeater',
                      label: '${_name(c)}${hop(c) == null ? '' : ', hop ${hop(c)}'}',
                      onTap: _room <= 0 ? null : () => setState(() => _picked.add(c)),
                      child: LookMarker(role: 'repeater', badge: hop(c), ring: hop(c) == null ? null : cs.primary),
                    ),
                  ),
              ]),
              // The picked ones get their names first; two contacts with one name in one place share it.
              MapNameLabels(labels: [
                for (final c in _named) MapNameLabel(id: c.publicKeyHex.substring(0, 8), name: _name(c), point: LatLng(c.lat!, c.lon!), priority: _picked.any((p) => _spot(p) == _spot(c)) ? 0 : 1),
              ]),
            ],
          );
    final panel = Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Text(
        widget.already.isEmpty && _picked.isEmpty
            ? 'No hops picked'
            : [...widget.already, for (final c in _picked) _name(c)].join(' › '),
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
    ]);
    return Scaffold(
      key: const Key('trace-map-screen'),
      appBar: AppBar(title: const Text('Trace path on the map')),
      body: LayoutBuilder(builder: (context, box) {
        // A phone on its side: the words and buttons sit beside the map.
        if (box.maxWidth > 560 && box.maxHeight < 420) {
          return SafeArea(
            top: false,
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: map),
              SizedBox(
                width: 260,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(Layout.screenMargin),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [hint, const SizedBox(height: Gap.l), panel]),
                ),
              ),
            ]),
          );
        }
        return Column(children: [
          Padding(padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin, vertical: Gap.s), child: hint),
          Expanded(child: map),
          SafeArea(top: false, child: Padding(padding: const EdgeInsets.all(Layout.screenMargin), child: panel)),
        ]);
      }),
    );
  }
}
