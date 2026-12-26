// Names beside the pins on the Contacts map, placed by the same rules as the repeater names on the main map: nearest the middle
// first, never over a pin, another name or the edge. A name that does not fit waits for a closer zoom; the pin still opens it.
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../chat/models.dart';
import '../map/page_map_controls.dart' show MapControlsRoom;
import '../map/layers/repeater_name_labels.dart';

class ContactMapNames extends StatelessWidget {
  final List<Contact> contacts;
  const ContactMapNames({super.key, required this.contacts});

  /// Half the pin's drawing.
  static const double _pinRadius = 13;

  /// The most names on screen at once.
  static const int _budget = 40;

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    final t = Theme.of(context);
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.6);
    final halo = t.colorScheme.surface;
    final style = (t.textTheme.labelSmall ?? const TextStyle()).copyWith(
      fontWeight: FontWeight.w600,
      color: t.colorScheme.onSurface,
      shadows: [for (final o in const [Offset(1, 1), Offset(-1, -1), Offset(1, -1), Offset(-1, 1)]) Shadow(color: halo, blurRadius: 2, offset: o)],
    );
    Size measure(String text) {
      final p = TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr, textScaler: scaler, maxLines: 1, ellipsis: '…')
        ..layout(maxWidth: kLabelMaxWidth);
      final s = Size(p.width.ceilToDouble() + 2, p.height.ceilToDouble());
      p.dispose();
      return s;
    }

    final screen = Offset.zero & camera.size;
    final middle = screen.center;
    // Two contacts with one name in one place (a repeater that changed its key) share one name on the map.
    final said = <(String, double, double)>{};
    final placed = placeRepeaterLabels(
      candidates: [
        for (final c in contacts)
          if (said.add((c.displayName, c.lat!, c.lon!)))
            if (camera.latLngToScreenOffset(LatLng(c.lat!, c.lon!)) case final at when screen.inflate(_pinRadius).contains(at))
              LabelCandidate(
              id: c.publicKey,
              text: c.displayName,
              anchor: at,
              markerRadius: _pinRadius,
              priority: c.favourite ? LabelPriority.heard : LabelPriority.rest,
              distance: (at - middle).distance,
            ),
      ],
      measure: measure,
      bounds: labelBoundsFor(camera.size, EdgeInsets.zero),
      obstacles: [?MapControlsRoom.of(context, camera.size)],
      budget: _budget,
    );
    return IgnorePointer(
      child: ExcludeSemantics(
        child: Stack(children: [
          for (final p in placed)
            Positioned.fromRect(
              rect: p.rect,
              child: Text(p.candidate.text, key: ValueKey('contacts-map-name-${p.candidate.id.substring(0, 8)}'), style: style, textScaler: scaler, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
        ]),
      ),
    );
  }
}
