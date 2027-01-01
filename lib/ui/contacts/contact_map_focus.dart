// "Show on map" for a person or node: the main map opens at their place, with a mark named after them.
import 'package:flutter/widgets.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import '../design/app_surfaces.dart';
import '../map/layers/registry.dart' show kPlanLayerId;
import '../map/main_map_focus.dart';
import '../nodes/node_actions.dart' show shellControllerFor;

/// False when there is no place to show (said in a toast) or no map to show it on.
bool showPersonOnMap(BuildContext context, {required String publicKey, required String name, double? lat, double? lon}) {
  if (lat == null || lon == null || (lat == 0 && lon == 0)) {
    showAppToast(context, '$name does not share a position.');
    return false;
  }
  final shell = shellControllerFor(context);
  if (shell == null) return false;
  Navigator.maybeOf(context, rootNavigator: true)?.popUntil((r) => r.isFirst);
  final at = LatLng(lat, lon);
  MainMapFocus.request(at, 15, showLayers: const {kPlanLayerId}, targets: [MapFocusTarget(id: 'contact-$publicKey', at: at, label: name)]);
  shell.openDrive();
  return true;
}
