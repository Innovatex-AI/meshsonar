// The two things a person can change about how big a map draws (app-next-pass item 7, Andy Nov 22 2026: "user editable label and
// icon sizes on the maps ... nothing too elaborate"): Label size and Icon size, each Small / Normal / Large (0.85 / 1.0 / 1.25),
// one choice for every map, saved on the device. And Colour nodes by (Map Definition `variables.colourBy`). They sit in the
// Layers sheet; the Live map's panel shows the same rows. The choices live in [MapPrefs.shared]; every map listens to it.
import 'package:flutter/cupertino.dart' show CupertinoSlidingSegmentedControl;
import 'package:flutter/material.dart';

import '../../core/map_definition_v2.dart';
import '../../core/map_look.dart';
import '../../core/map_prefs.dart';
import '../design/tokens.dart' show Gap;
import 'active_map_definition.dart';
import 'icon_set_painter.dart';
import 'layers/layers_sheet.dart' show SheetFold;

/// The "Icon size" and "Text size" rows, together or one at a time.
class MapSizeControls extends StatelessWidget {
  final MapPrefs? prefs;
  final bool icon, text;
  const MapSizeControls({super.key, this.prefs, this.icon = true, this.text = true});

  @override
  Widget build(BuildContext context) {
    final p = prefs ?? MapPrefs.shared;
    final t = Theme.of(context);
    Widget row(String keyId, String title, MapSizeChoice value, void Function(MapSizeChoice) set) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.xs),
      child: Row(
        children: [
          Expanded(child: Text(title, style: t.textTheme.bodyLarge)),
          CupertinoSlidingSegmentedControl<MapSizeChoice>(
            key: Key('map-$keyId-size'),
            groupValue: value,
            children: {
              for (final c in MapSizeChoice.values)
                c: Semantics(
                  label: c.label,
                  excludeSemantics: true,
                  child: Padding(padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: 6), child: Text(c.short, key: Key('map-$keyId-size-${c.id}'))),
                ),
            },
            onValueChanged: (v) {
              if (v != null) set(v);
            },
          ),
        ],
      ),
    );
    return ListenableBuilder(
      listenable: p,
      builder: (context, _) => Column(
        key: Key(icon ? 'map-size-controls' : 'map-text-size-controls'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (icon) row('icon', 'Icon size', p.iconSize, (v) => p.iconSize = v),
          if (text) row('label', 'Text size', p.labelSize, (v) => p.labelSize = v),
        ],
      ),
    );
  }
}

/// "Colour nodes by": Nothing / Status / Short ID size / Role (options the server marks unavailable are left out).
/// Renders nothing when the definition in use has no `variables.colourBy`.
class ColourByControl extends StatelessWidget {
  final MapPrefs? prefs;
  const ColourByControl({super.key, this.prefs});

  @override
  Widget build(BuildContext context) {
    final def = ActiveMapDefinition.current.colourBy;
    if (def == null) return const SizedBox.shrink();
    final p = prefs ?? MapPrefs.shared;
    final t = Theme.of(context);
    return ListenableBuilder(
      listenable: p,
      builder: (context, _) {
        final current = p.colourBy != null && def.pickable.contains(p.colourBy) ? p.colourBy! : def.defaultId;
        return Padding(
          key: const Key('map-colour-by'),
          padding: const EdgeInsets.fromLTRB(Gap.l, Gap.xs, Gap.l, Gap.s),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Color repeaters by', style: t.textTheme.bodyLarge),
              const SizedBox(height: Gap.xs),
              Wrap(
                spacing: Gap.s,
                runSpacing: Gap.xs,
                children: [
                  for (final o in def.options)
                    if (o.available)
                      ChoiceChip(
                        key: Key('map-colour-by-${o.id}'),
                        label: Text(o.label),
                        selected: current == o.id,
                        onSelected: (_) => p.colourBy = o.id,
                      ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// The colour-by choice in force: the person's, else the definition's default (`none`).
String colourByNow([MapPrefs? prefs]) {
  final def = ActiveMapDefinition.current.colourBy;
  final c = (prefs ?? MapPrefs.shared).colourBy;
  if (def == null) return 'none';
  return c != null && def.pickable.contains(c) ? c : def.defaultId;
}

/// "Icons and names" (Map look, Andy Dec 11 2026; the website's Map > Layers > Style tab): the icon set as three cards (Beacon, Chart,
/// Pulse, each drawn live), then Icon size and Text size, what a name shows, its style, font and colour, and Reset. One choice for
/// every map, saved on the device, never on an account.
class MapLookControls extends StatelessWidget {
  final MapPrefs? prefs;
  const MapLookControls({super.key, this.prefs});

  @override
  Widget build(BuildContext context) {
    final p = prefs ?? MapPrefs.shared;
    final t = Theme.of(context);
    final spec = ActiveMapDefinition.current.mapLook;
    final dark = t.brightness == Brightness.dark;
    Widget chips(String keyId, String title, List<LookOption> options, String current, void Function(String) pick) => Padding(
      key: Key('map-look-$keyId'),
      padding: const EdgeInsets.fromLTRB(Gap.l, Gap.xs, Gap.l, Gap.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: t.textTheme.bodyLarge),
          const SizedBox(height: Gap.xs),
          Wrap(
            spacing: Gap.s,
            runSpacing: Gap.xs,
            children: [
              for (final o in options)
                ChoiceChip(key: Key('map-look-$keyId-${o.id}'), label: Text(o.name), selected: current == o.id, onSelected: (_) => pick(o.id)),
            ],
          ),
        ],
      ),
    );
    return ListenableBuilder(
      listenable: p,
      builder: (context, _) {
        final look = p.look;
        final current = spec.set(look.iconSet);
        return Column(
          key: const Key('map-look-controls'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.l, Gap.xs, Gap.l, Gap.s),
              child: Row(
                children: [
                  for (final (i, set) in spec.sets.indexed) ...[
                    if (i > 0) const SizedBox(width: Gap.s),
                    Expanded(
                      child: _IconSetCard(
                        key: Key('map-look-set-${set.id}'),
                        spec: spec,
                        set: set,
                        dark: dark,
                        selected: set.id == current.id,
                        onTap: () => p.pickIconSet(set.id, labelStyle: set.labelStyle, labelFont: set.labelFont),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (current.hint.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.xs),
                child: Text(current.hint, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
              ),
            // The website's order: icon size, what a name shows, text size, then how it looks.
            MapSizeControls(prefs: p, text: false),
            chips('show', 'Names show', spec.show.isEmpty ? const [LookOption('both', 'Name and ID'), LookOption('name', 'Name'), LookOption('hash', 'Short ID')] : [for (final o in spec.show) if (o.id != 'off') o], look.labelShow, (v) => p.look = look.copyWith(labelShow: v)),
            MapSizeControls(prefs: p, icon: false),
            SheetFold(
              toggleKey: const Key('map-look-names-toggle'),
              title: 'Name style, font and color',
              children: [
                chips('style', 'Name style', spec.styles, look.labelStyle, (v) => p.look = look.copyWith(labelStyle: v)),
                chips('font', 'Font', spec.fonts, look.labelFont, (v) => p.look = look.copyWith(labelFont: v)),
                chips('ink', 'Name color', spec.inks, look.labelInk, (v) => p.look = look.copyWith(labelInk: v)),
              ],
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Gap.s),
                child: TextButton(key: const Key('map-look-reset'), onPressed: p.resetLook, child: const Text('Reset icons and names')),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _IconSetCard extends StatelessWidget {
  final MapLookSpec spec;
  final IconSetDef set;
  final bool dark, selected;
  final VoidCallback onTap;
  const _IconSetCard({super.key, required this.spec, required this.set, required this.dark, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: '${set.name} icons',
      excludeSemantics: true,
      child: Material(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: selected ? cs.primary : cs.outlineVariant, width: selected ? 2 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: Gap.s),
            child: Column(
              children: [
                SizedBox(height: 52, child: CustomPaint(size: const Size(double.infinity, 52), painter: _SetPreviewPainter(spec, set, dark))),
                const SizedBox(height: Gap.xs),
                Text(set.name, style: t.textTheme.labelLarge?.copyWith(fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A repeater, an observer and a person in [set], side by side on their points (the card's preview).
class _SetPreviewPainter extends CustomPainter {
  final MapLookSpec spec;
  final IconSetDef set;
  final bool dark;
  _SetPreviewPainter(this.spec, this.set, this.dark);

  @override
  void paint(Canvas canvas, Size size) {
    const k = 0.72;
    final baseY = set.anchorBottom ? size.height - 4 : size.height / 2;
    final w = size.width;
    paintIconAt(canvas, Offset(w * 0.3, baseY), spec: spec, set: set, role: 'repeater', fresh: (ring: 'solid', opacity: 1), dark: dark, scale: k);
    paintIconAt(canvas, Offset(w * 0.7, baseY), spec: spec, set: set, role: 'observer', fresh: (ring: 'solid', opacity: 1), dark: dark, scale: k);
    paintIconAt(canvas, Offset(w * 0.5, size.height / 2 + 8), spec: spec, set: set, role: 'companion', fresh: (ring: 'solid', opacity: 1), dark: dark, scale: k);
  }

  @override
  bool shouldRepaint(_SetPreviewPainter o) => o.set != set || o.dark != dark || o.spec != spec;
}
