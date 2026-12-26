// The person's Map look on the small maps (path maps, the radio tools' maps, the Live map's packets, the Planner): one marker = the
// person's icon set symbol (node_symbol.dart LookSymbolPainter) at their Icon size, anchored like every other marker (a Beacon pin on
// its tip, a disc on its centre), with an optional number badge at the upper right of the head (a hop of a path) and an optional
// coloured ring (a packet type on the Live map). Names next to a marker use the same font, ink, halo and size as the map's repeater
// names (repeater_name_labels.dart). Nothing here picks a colour of its own: the symbol, the badge and the label read the Map
// Definition (`symbols.set`, `symbols.path`, `labels.spec`) and the person's choices (MapPrefs).
//
// The badge geometry is the website's (path-layer.ts, Dec 2026): centre = head centre + (0.78 headR k, -0.78 headR k), radius
// max(7, 0.55 headR k), where k is the marker's scale.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart' show MapCamera;

import '../../core/map_definition_v2.dart';
import '../../core/map_look.dart';
import '../../core/map_path_style.dart';
import '../../core/map_prefs.dart';
import 'active_map_definition.dart';
import 'icon_set_painter.dart';
import 'layers/repeater_name_labels.dart' show LabelPainter, RepeaterNameLabelsInk;
import 'node_symbol.dart';

/// The person's icon set and the marker scale (sprite x 0.85 x Icon size), read now.
({MapLookSpec spec, IconSetDef set, double k}) lookNow() {
  final spec = ActiveMapDefinition.current.mapLook;
  return (spec: spec, set: spec.set(MapPrefs.shared.look.iconSet), k: kMarkerSpriteScale * MapPrefs.shared.iconScale);
}

/// Where the head of [role]'s symbol is, from the marker's point (logical px): above the point for a Beacon pin, on it otherwise.
Offset lookHeadOffset(IconSetDef set, String role, double k) => Offset(0, -iconHeadLift(set, role) * k);

/// The drawn head radius of [role] at scale [k] (a dot role's dot radius).
double lookHeadRadius(IconSetDef set, String role, double k) => (MapLookSpec.dotRoles.contains(role) ? set.dotR : set.headR) * k;

/// The number badge of a hop: centre from the marker's point, and radius.
({Offset centre, double radius}) hopBadgeGeometry(IconSetDef set, String role, double k) {
  final head = lookHeadOffset(set, role, k);
  final hr = lookHeadRadius(set, role, k);
  return (centre: head + Offset(0.78 * hr, -0.78 * hr), radius: math.max(7.0, 0.55 * hr));
}

/// How far below the marker's point its symbol ends (a name under it starts there): 0 for a pin, the head radius for a disc.
double lookSymbolBelow(IconSetDef set, String role, double k) => iconHeadLift(set, role) > 0 ? 0 : lookHeadRadius(set, role, k);

/// The badge colours: the definition's path style (`symbols.path.colours` disc, number, halo), else the look's accent, on-accent
/// and rim (`symbols.set.look`).
({Color fill, Color number, Color halo}) hopBadgeColours({required bool dark}) {
  final def = ActiveMapDefinition.current;
  final p = MapPathStyle.of(def)?.colours(dark: dark);
  if (p != null) return (fill: Color(p.disc), number: Color(p.number), halo: Color(p.halo));
  final s = def.mapLook;
  return (fill: Color(s.accent.of(dark)), number: Color(s.onAccent.of(dark)), halo: Color(s.rim.of(dark)));
}

/// A hop number in its badge (also the list's number beside a path map, so the two read the same).
class HopBadge extends StatelessWidget {
  final int n;
  final double radius;
  final bool? dark;

  /// The number of a path among several wears that path's color.
  final ({Color fill, Color number})? ink;

  /// A ring instead of a filled disc: a stop on a path, where a filled one is the number of a path.
  final bool ring;
  const HopBadge(this.n, {super.key, this.radius = 9, this.dark, this.ink, this.ring = false});

  @override
  Widget build(BuildContext context) {
    final c = hopBadgeColours(dark: dark ?? Theme.of(context).brightness == Brightness.dark);
    final digits = '$n'.length;
    return Container(
      width: 2 * radius,
      height: 2 * radius,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: ring ? c.halo : ink?.fill ?? c.fill, shape: BoxShape.circle, border: Border.all(color: ring ? ink?.fill ?? c.fill : c.halo, width: ring ? 2 : 1.5)),
      child: Text(
        '$n',
        textScaler: TextScaler.noScaling,
        style: TextStyle(fontSize: radius * (digits > 1 ? 0.95 : 1.15), height: 1, fontWeight: FontWeight.w700, color: ring ? Theme.of(context).colorScheme.onSurface : ink?.number ?? c.number),
      ),
    );
  }
}

/// One marker in the person's icon set: [role]'s symbol with its point at the widget's centre, scaled by their Icon size, an
/// optional [badge] number at the upper right of the head and an optional [ring] around the head. Put it in a Marker with
/// Center (the box can be smaller than the symbol: it is drawn unclipped, as NodeSymbol is).
class LookMarker extends StatelessWidget {
  final String role;

  /// `fresh` (solid ring), `recent` (dashed) or `stale` (no ring, faded); see [lookFreshness].
  final String freshness;

  /// The colour-by fill (ARGB), or null = plain.
  final int? tint;
  final int? badge;

  /// A ring around the head (the Live map's packet type colour), or null.
  final Color? ring;
  final double opacity;
  final bool? dark;

  /// No accent color (an observer on a map of paths, where a color always means a path).
  final bool plain;
  const LookMarker({super.key, required this.role, this.freshness = 'fresh', this.tint, this.badge, this.ring, this.opacity = 1, this.dark, this.plain = false});

  @override
  Widget build(BuildContext context) {
    final isDark = dark ?? Theme.of(context).brightness == Brightness.dark;
    return ListenableBuilder(
      listenable: MapPrefs.shared,
      builder: (context, _) {
        final (:spec, :set, :k) = lookNow();
        final px = 2 * math.max(set.w, set.h) * k;
        final b = hopBadgeGeometry(set, role, k);
        // Laid out at the symbol's own size even inside a smaller Marker box (centred, unclipped), so the badge sits on the head.
        final box = SizedBox.square(
          dimension: px,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: LookSymbolPainter(
                    spec: spec,
                    set: set,
                    role: role,
                    fresh: lookFreshness(freshness),
                    dark: isDark,
                    tint: tint,
                    opacity: opacity,
                    markerScale: k,
                    plain: plain,
                  ),
                  foregroundPainter: ring == null
                      ? null
                      : _HeadRingPainter(colour: ring!.withValues(alpha: ring!.a * opacity), head: lookHeadOffset(set, role, k), radius: lookHeadRadius(set, role, k) + 3),
                ),
              ),
              if (badge != null)
                Positioned(
                  left: px / 2 + b.centre.dx - b.radius,
                  top: px / 2 + b.centre.dy - b.radius,
                  child: Opacity(opacity: opacity.clamp(0.0, 1.0), child: HopBadge(badge!, radius: b.radius, dark: isDark)),
                ),
            ],
          ),
        );
        return LayoutBuilder(
          builder: (context, c) => c.maxWidth < px || c.maxHeight < px
              ? OverflowBox(minWidth: px, maxWidth: px, minHeight: px, maxHeight: px, child: box)
              : box,
        );
      },
    );
  }
}

/// The definition's freshness ring and fade for [id] (`fresh`, `recent`, `stale`), as the icon set draws it.
IconFreshness lookFreshness(String id) {
  final set = ActiveMapDefinition.current.nodeSymbols;
  final f = set.fresh(id) ?? (set.freshness.isNotEmpty ? set.freshness.first : null);
  return (ring: f?.ring ?? 'solid', opacity: f?.opacity ?? 1);
}

class _HeadRingPainter extends CustomPainter {
  final Color colour;
  final Offset head;
  final double radius;
  _HeadRingPainter({required this.colour, required this.head, required this.radius});

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawCircle(
      size.center(Offset.zero) + head,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..color = colour,
    );
  }

  @override
  bool shouldRepaint(_HeadRingPainter o) => o.colour != colour || o.head != head || o.radius != radius;
}

/// A name in the person's name look (the map's repeater names: font, weight, caps, ink, halo or pill, and the size the map's
/// names have at this zoom times their Label size). [text] is shown as given (CAPS for the Caps style).
class LookLabel extends StatelessWidget {
  final String text;
  final bool? dark;
  const LookLabel(this.text, {super.key, this.dark});

  @override
  Widget build(BuildContext context) {
    final isDark = dark ?? Theme.of(context).brightness == Brightness.dark;
    return ListenableBuilder(
      listenable: MapPrefs.shared,
      builder: (context, _) {
        final def = ActiveMapDefinition.current;
        final spec = def.labelSpec;
        final look = MapPrefs.shared.look;
        LabelPainter.applyLook(def.mapLook, look, isDark);
        final zoom = MapCamera.maybeOf(context)?.zoom ?? 13;
        final size = spec.sizeAt(zoom) * MapPrefs.shared.labelScale;
        final ink = Color(RepeaterNameLabelsInk.ink(look, isDark));
        final halo = Color(spec.haloFor(isDark));
        final shown = look.labelStyle == 'caps' ? text.toUpperCase() : text;
        final base = LabelPainter.styleFor(size);
        final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.6);
        Text line(TextStyle s) => Text(shown, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, textScaler: scaler, style: s);
        if (look.labelStyle == 'pill') {
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(color: halo.withValues(alpha: spec.pillAlpha), borderRadius: BorderRadius.circular(spec.pillRadius)),
            child: line(base.copyWith(color: ink)),
          );
        }
        final stroke = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.min(spec.haloPx, 2.2)
          ..strokeJoin = StrokeJoin.round
          ..color = halo;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
          child: Stack(children: [ExcludeSemantics(child: line(base.copyWith(foreground: stroke))), line(base.copyWith(color: ink))]),
        );
      },
    );
  }
}

/// A map symbol that opens something: the whole symbol answers a tap (a pin's head stands above its point), at least 48 x 48.
/// Put it in a [Marker] of [box] x [box] centred on the point.
class LookTapTarget extends StatelessWidget {
  final String role, label;
  final VoidCallback? onTap;
  final Widget child;
  const LookTapTarget({super.key, required this.role, required this.label, required this.onTap, required this.child});

  /// Room for the tallest pin at the largest icon size.
  static const double box = 160;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: MapPrefs.shared,
        builder: (context, _) {
          final (spec: _, :set, :k) = lookNow();
          final top = lookHeadOffset(set, role, k).dy - lookHeadRadius(set, role, k), bottom = lookSymbolBelow(set, role, k) + 8;
          final height = math.max(48.0, bottom - top);
          return Stack(clipBehavior: Clip.none, children: [
            Center(child: IgnorePointer(child: ExcludeSemantics(child: child))),
            Positioned(
              left: box / 2 - 24,
              width: 48,
              top: math.max(0.0, box / 2 + (top + bottom - height) / 2),
              height: math.min(height, box),
              child: Semantics(button: true, label: label, child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap)),
            ),
          ]);
        },
      );
}
