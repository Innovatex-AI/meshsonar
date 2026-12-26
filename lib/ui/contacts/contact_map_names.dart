// Names beside the pins on the Contacts map, placed as on every other map of repeaters ([MapNameLabels]): favourites first,
// then nearest the middle, never over a pin, another name or the edge. A name that does not fit waits for a closer zoom; the
// pin still opens it.
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../chat/models.dart';
import '../repeaters/map_parts.dart';

class ContactMapNames extends StatelessWidget {
  final List<Contact> contacts;
  const ContactMapNames({super.key, required this.contacts});

  /// The most names on screen at once.
  static const int _most = 40;

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    // A pin stands above its point, so one just under the bottom edge still shows.
    final near = (Offset.zero & camera.size).inflate(40);
    // Two contacts with one name in one place (a repeater that changed its key) share one name on the map.
    final said = <(String, double, double)>{};
    final shown = [
      for (final c in contacts)
        if (said.add((c.displayName, c.lat!, c.lon!)))
          if (camera.latLngToScreenOffset(LatLng(c.lat!, c.lon!)) case final at when near.contains(at)) (contact: c, away: (at - near.center).distance),
    ]..sort((a, b) => a.contact.favourite == b.contact.favourite ? a.away.compareTo(b.away) : (a.contact.favourite ? -1 : 1));
    return MapNameLabels(
      most: _most,
      labels: [
        for (final (i, s) in shown.indexed)
          MapNameLabel(id: s.contact.publicKey.substring(0, 8), name: s.contact.displayName, point: LatLng(s.contact.lat!, s.contact.lon!), priority: i),
      ],
    );
  }
}
