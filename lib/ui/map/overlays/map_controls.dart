// MapControlColumn (Drive plan 5.5): the thumb-zone column on the right edge. 48 pt round buttons on an opaque surface with a 1 px
// outline, 12 pt gaps, FIXED SLOTS measured from the bottom: Recenter / heading at the bottom, Layers above it, Compass above that.
// A hidden button keeps its space (fade, no reflow), so Layers never moves under the thumb. Nothing is FittedBox-scaled here; the
// host only scales the whole column on a pane too short to hold it (phone landscape, handled by WP3c).
import 'package:flutter/material.dart';

import '../../design/tokens.dart';

const double kControlButton = 48;
const double kControlGap = 12;

/// Where the single Recenter / heading button is: not following (tap = follow, north-up), following north-up (tap = heading-up),
/// following heading-up (tap = north-up). Apple Maps' three-state location button.
/// [showWhole] (build 77, Round 5 D-13): a map of one past drive (no live position): the button frames the whole drive again,
/// "Show whole drive", instead of jumping to the last ping and following it.
/// [locate] / [locateFollowing] (Dec 13 2026): no drive running, so no heading to turn by: every tap shows where the phone is
/// now (a fresh fix). Filled while the map is following the phone, outlined when it is not.
enum RecenterMode { notFollowing, followingNorthUp, followingHeadingUp, showWhole, locate, locateFollowing }

class MapControlButton extends StatelessWidget {
  final Widget icon;
  final String label;
  final VoidCallback? onPressed;
  final bool visible;
  const MapControlButton({super.key, required this.icon, required this.label, required this.onPressed, this.visible = true});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.fromTheme(Theme.of(context));
    return AnimatedOpacity(
      opacity: visible ? 1 : 0,
      duration: const Duration(milliseconds: 150),
      child: IgnorePointer(
        ignoring: !visible,
        child: Semantics(
          button: true,
          label: label,
          excludeSemantics: true,
          onTap: visible ? onPressed : null,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onPressed,
            child: Container(
              width: kControlButton,
              height: kControlButton,
              decoration: BoxDecoration(color: c.surface, shape: BoxShape.circle, border: Border.all(color: c.outline)),
              child: Center(child: IconTheme(data: IconThemeData(color: c.textPrimary, size: 24), child: icon)),
            ),
          ),
        ),
      ),
    );
  }
}

class MapControlColumn extends StatelessWidget {
  /// Layers is always present.
  final VoidCallback onLayers;

  /// The compass slot: shown only while the bearing is not north-up (and the map is rotatable).
  final bool compassVisible;
  final double compassRotation;
  final VoidCallback onCompass;

  /// The recenter slot: shown when a position exists.
  final bool recenterVisible;
  final RecenterMode recenterMode;
  final VoidCallback onRecenter;

  /// A fresh fix is being waited for: a spinner rings the location button.
  final bool locating;

  /// The map's press-and-hold actions as a visible button (Round 1 N8: "Meet here" was long-press only). Null = no button.
  final VoidCallback? onMore;
  const MapControlColumn({
    super.key,
    required this.onLayers,
    required this.compassVisible,
    required this.compassRotation,
    required this.onCompass,
    required this.recenterVisible,
    required this.recenterMode,
    required this.onRecenter,
    this.locating = false,
    this.onMore,
  });

  static String recenterLabel(RecenterMode m) => switch (m) {
        RecenterMode.notFollowing => 'Follow my location',
        RecenterMode.followingNorthUp => 'Following, north up. Tap for heading up',
        RecenterMode.followingHeadingUp => 'Following, heading up. Tap for north up',
        RecenterMode.showWhole => 'Show whole drive',
        RecenterMode.locate || RecenterMode.locateFollowing => 'Show my location',
      };

  @override
  Widget build(BuildContext context) {
    final c = AppColors.fromTheme(Theme.of(context));
    // Follows the system text size to 1.6x only through labels; the glyphs are fixed, so the slots never move.
    return Column(
      key: const Key('map-control-column'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        MapControlButton(
          key: const Key('map-compass'),
          visible: compassVisible,
          label: 'Compass. Turn map north up',
          onPressed: onCompass,
          icon: Transform.rotate(angle: compassRotation * 3.141592653589793 / 180, child: Icon(Icons.navigation_rounded, color: c.danger)),
        ),
        const SizedBox(height: kControlGap),
        // "…" sits to the left of Layers, in the same row, so it never makes the column taller (build 113: on a 375x667 phone
        // with the Drive panel Open, a fifth slot on top reached the status capsule).
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (onMore != null) ...[
              MapControlButton(key: const Key('map-more'), label: "Map actions: What's here, Meet here", onPressed: onMore, icon: const Icon(Icons.more_horiz_rounded)),
              const SizedBox(width: kControlGap),
            ],
            MapLayersButton(onPressed: onLayers),
          ],
        ),
        const SizedBox(height: kControlGap),
        MapLocationButton(mode: recenterMode, visible: recenterVisible, locating: locating, onPressed: onRecenter),
      ],
    );
  }
}

/// The two buttons every other full map has ([PageMapControls]): the main map's Layers, and its location button under it.
class MapLayerLocationButtons extends StatelessWidget {
  final VoidCallback onLayers, onLocate;
  final bool locating;
  const MapLayerLocationButtons({super.key, required this.onLayers, required this.onLocate, this.locating = false});

  @override
  Widget build(BuildContext context) => Column(
    key: const Key('map-control-column'),
    mainAxisSize: MainAxisSize.min,
    children: [
      MapLayersButton(onPressed: onLayers),
      const SizedBox(height: kControlGap),
      MapLocationButton(mode: RecenterMode.locate, locating: locating, onPressed: onLocate),
    ],
  );
}

class MapLayersButton extends StatelessWidget {
  final VoidCallback onPressed;
  const MapLayersButton({super.key, required this.onPressed});

  @override
  Widget build(BuildContext context) =>
      MapControlButton(key: const Key('drive-map-layers'), label: 'Map layers', onPressed: onPressed, icon: const Icon(Icons.layers_rounded));
}

class MapLocationButton extends StatelessWidget {
  final RecenterMode mode;
  final bool visible, locating;
  final VoidCallback onPressed;
  const MapLocationButton({super.key, required this.mode, this.visible = true, this.locating = false, required this.onPressed});

  @override
  Widget build(BuildContext context) => MapControlButton(
    key: const Key('map-recenter'),
    visible: visible,
    label: locating ? 'Finding your location' : MapControlColumn.recenterLabel(mode),
    onPressed: onPressed,
    icon: Stack(alignment: Alignment.center, children: [
      Icon(switch (mode) {
        RecenterMode.notFollowing || RecenterMode.locate => Icons.near_me_outlined,
        RecenterMode.followingNorthUp || RecenterMode.locateFollowing => Icons.near_me,
        RecenterMode.followingHeadingUp => Icons.navigation_rounded,
        RecenterMode.showWhole => Icons.fit_screen_rounded,
      }),
      if (locating)
        SizedBox(
          key: const Key('map-locating'),
          width: kControlButton - 8,
          height: kControlButton - 8,
          child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.fromTheme(Theme.of(context)).accent),
        ),
    ]),
  );
}
