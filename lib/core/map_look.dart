// The Map look a person picks (Andy, Dec 11 2026: "Beacon" default, "Chart" and "Pulse" as choices; the website's Style tab): the icon sets
// (Map Definition v2 `symbols.set.sets`, `glyphs`, `look`) and how names read (`labels.spec.look`). Pure Dart: the numbers and colours
// come from the definition the app has (schemaMinor 11, capability `symbols.sets`), else from the copy below (the site's answer of
// Dec 11 2026), so the app draws the same pins, hexagons and discs as meshsonar.com. The person's choice is [MapLookChoice] in map_prefs.
import 'dart:convert';

import 'map_definition.dart';

List<Map<String, dynamic>> _maps(Object? v) => [if (v is List) for (final e in v) if (e is Map) e.cast<String, dynamic>()];
Map<String, dynamic> _map(Object? v) => v is Map ? v.cast<String, dynamic>() : const {};
double _d(Object? v, double f) => v is num && v.isFinite ? v.toDouble() : f;
int _hex(Object? v, int f) {
  if (v is! String || !v.startsWith('#')) return f;
  final h = v.substring(1);
  final n = int.tryParse(h, radix: 16);
  if (n == null) return f;
  return h.length == 8 ? ((n & 0xFF) << 24) | (n >> 8) : 0xFF000000 | n;
}

/// A colour in the light and the dark theme (ARGB).
class ThemePair {
  final int light, dark;
  const ThemePair(this.light, this.dark);
  int of(bool isDark) => isDark ? dark : light;
  static ThemePair parse(Object? j, ThemePair f) {
    final m = _map(j);
    return ThemePair(_hex(m['light'], f.light), _hex(m['dark'], f.dark));
  }
}

/// One icon set. Sizes are the sprite in logical points before the marker scale; [anchorBottom] = a pin standing on its tip.
class IconSetDef {
  final String id, name, hint;
  final bool anchorBottom;
  final double w, h, headFromTip, headR, dotR;

  /// The name style and font that come with the set.
  final String labelStyle, labelFont;
  const IconSetDef({
    required this.id,
    required this.name,
    required this.hint,
    required this.anchorBottom,
    required this.w,
    required this.h,
    required this.headFromTip,
    required this.headR,
    required this.dotR,
    required this.labelStyle,
    required this.labelFont,
  });

  bool get isBeacon => id == 'beacon';
  bool get isChart => id == 'chart';
  bool get isPulse => id == 'pulse';
}

/// The role glyph paths of the sets (24 x 24, stroke or fill).
typedef GlyphOp = ({String d, bool fill});

/// One name option of `labels.spec.look` (style, font, ink, show).
class LookOption {
  final String id, name, hint;
  const LookOption(this.id, this.name, [this.hint = '']);
}

class LabelFontDef extends LookOption {
  /// The Flutter font family the app bundles for it (null = the system font).
  final String? family;
  final int weight;
  const LabelFontDef(super.id, super.name, this.family, this.weight);
}

class LabelInkDef extends LookOption {
  final ThemePair colour;
  const LabelInkDef(super.id, super.name, this.colour);
}

/// Everything the icon sets and the name looks need, from one definition.
class MapLookSpec {
  final List<IconSetDef> sets;
  final String defaultSet;
  final Map<String, List<GlyphOp>> glyphs;
  final ThemePair accent, onAccent, paper, rim, ink, plain;
  final List<LookOption> styles, show;
  final List<LabelFontDef> fonts;
  final List<LabelInkDef> inks;
  final ThemePair hash;
  final double hashScale;

  /// The `plan` role (a planned repeater site in the Planner): its fill, ring and glyph colours, from the definition's
  /// `symbols.plan.colours` (`disc`, `ring`, `icon`); without them the accent, the accent and the on-accent ink.
  final ThemePair? planDisc, planRing, planIcon;
  const MapLookSpec({
    required this.sets,
    required this.defaultSet,
    required this.glyphs,
    required this.accent,
    required this.onAccent,
    required this.paper,
    required this.rim,
    required this.ink,
    required this.plain,
    required this.styles,
    required this.show,
    required this.fonts,
    required this.inks,
    required this.hash,
    required this.hashScale,
    this.planDisc,
    this.planRing,
    this.planIcon,
  });

  ThemePair get planDiscOr => planDisc ?? accent;
  ThemePair get planRingOr => planRing ?? accent;
  ThemePair get planIconOr => planIcon ?? onAccent;

  /// This spec with the `plan` role's colours of [def] (`symbols.plan.colours`); a colour the definition lacks keeps the accent.
  MapLookSpec withPlanOf(MapDefinition def) {
    ThemePair pair(String key, ThemePair f) =>
        ThemePair(def.symbolColour('plan', key, dark: false, fallback: f.light), def.symbolColour('plan', key, dark: true, fallback: f.dark));
    return MapLookSpec(
      sets: sets,
      defaultSet: defaultSet,
      glyphs: glyphs,
      accent: accent,
      onAccent: onAccent,
      paper: paper,
      rim: rim,
      ink: ink,
      plain: plain,
      styles: styles,
      show: show,
      fonts: fonts,
      inks: inks,
      hash: hash,
      hashScale: hashScale,
      planDisc: pair('disc', accent),
      planRing: pair('ring', accent),
      planIcon: pair('icon', onAccent),
    );
  }

  /// The set [id], else the default set, else the first.
  IconSetDef set(String id) => sets.where((s) => s.id == id).firstOrNull ?? sets.where((s) => s.id == defaultSet).firstOrNull ?? sets.first;
  LabelFontDef font(String id) => fonts.where((f) => f.id == id).firstOrNull ?? fonts.first;
  LabelInkDef inkOf(String id) => inks.where((i) => i.id == id).firstOrNull ?? inks.first;
  List<GlyphOp> glyph(String role) => glyphs[role] ?? glyphs['unknown'] ?? const [];

  /// Roles drawn as a small dot in every set (people, sensors, phones, unknown).
  static const List<String> dotRoles = ['companion', 'sensor', 'unknown', 'phone'];

  /// Bundled font families (pubspec): IBM Plex Sans SemiBold and IBM Plex Mono Medium. "Standard" is the system font.
  static String? familyOf(String fontId) => switch (fontId) {
    'plex-sans' => 'IBMPlexSans',
    'plex-mono' => 'IBMPlexMono',
    _ => null,
  };

  static MapLookSpec? fromJson({required Map<String, dynamic> set, required Map<String, dynamic> labelLook}) {
    final sets = [
      for (final s in _maps(set['sets']))
        if (s['id'] is String)
          IconSetDef(
            id: s['id'] as String,
            name: american(s['name'] as String?) ?? s['id'] as String,
            hint: american(s['hint'] as String?) ?? '',
            anchorBottom: s['anchor'] == 'bottom',
            w: _d(s['w'], 35),
            h: _d(s['h'], 35),
            headFromTip: _d(s['headFromTip'], 0),
            headR: _d(s['headR'], 13.4),
            dotR: _d(s['dotR'], 7),
            labelStyle: _map(s['label'])['style'] as String? ?? 'pill',
            labelFont: _map(s['label'])['font'] as String? ?? 'plex-sans',
          ),
    ];
    if (sets.isEmpty) return null;
    final look = _map(set['look']);
    const grey = ThemePair(0xFF5B636D, 0xFFAEB8C4);
    final ll = labelLook;
    final hash = _map(ll['hash']);
    return MapLookSpec(
      sets: sets,
      defaultSet: set['defaultSet'] as String? ?? sets.first.id,
      glyphs: {
        for (final e in _map(set['glyphs']).entries)
          e.key: [for (final g in _maps(e.value)) if (g['d'] is String) (d: g['d'] as String, fill: g['mode'] == 'fill')],
      },
      accent: ThemePair.parse(look['accent'], const ThemePair(0xFFC2410C, 0xFFFF7A00)),
      onAccent: ThemePair.parse(look['onAccent'], const ThemePair(0xFFFFFFFF, 0xFF1A0B00)),
      paper: ThemePair.parse(look['paper'], const ThemePair(0xFFFFFFFF, 0xFF11161D)),
      rim: ThemePair.parse(look['rim'], const ThemePair(0xFFFFFFFF, 0xFFFFFFFF)),
      ink: ThemePair.parse(look['ink'], const ThemePair(0xFF1F2933, 0xFFE3E8EE)),
      plain: ThemePair.parse(look['plain'], grey),
      styles: [for (final s in _maps(ll['styles'])) LookOption(s['id'] as String? ?? '', american(s['name'] as String?) ?? '', american(s['hint'] as String?) ?? '')],
      show: [for (final s in _maps(ll['show'])) LookOption(s['id'] as String? ?? '', american(s['name'] as String?) ?? '')],
      fonts: [
        for (final f in _maps(ll['fonts']))
          LabelFontDef(f['id'] as String? ?? '', american(f['name'] as String?) ?? '', familyOf(f['id'] as String? ?? ''), (f['weight'] as num?)?.toInt() ?? 600),
      ],
      inks: [for (final i in _maps(ll['inks'])) LabelInkDef(i['id'] as String? ?? '', american(i['name'] as String?) ?? '', ThemePair(_hex(i['light'], 0xFF1B1F24), _hex(i['dark'], 0xFFF4F6F8)))],
      hash: ThemePair(_hex(hash['light'], 0xFFC2410C), _hex(hash['dark'], 0xFFFF7A00)),
      hashScale: _d(hash['scale'], 0.9),
    );
  }
}

/// The site's answer of Dec 11 2026 (`symbols.set` sets, defaultSet, glyphs, look and `labels.spec.look`), for a definition that has none.
const String kFallbackMapLookJson = r'''{"sets":[{"id":"beacon","name":"Beacon","hint":"Map pins. The tip is the exact spot; the outline is the status.","anchor":"bottom","w":35,"h":46,"headFromTip":30,"headR":14.6,"dotR":8.4,"label":{"style":"pill","font":"plex-sans"}},{"id":"chart","name":"Chart","hint":"Flight-chart symbols. Hexagon repeaters, square observers, quiet dots.","anchor":"center","w":35,"h":35,"headFromTip":0,"headR":13.4,"dotR":7.4,"label":{"style":"caps","font":"plex-mono"}},{"id":"pulse","name":"Pulse","hint":"Bold discs with a soft glow when heard today; Colour nodes by Status fills them with the status colour.","anchor":"center","w":42,"h":42,"headFromTip":0,"headR":13.4,"dotR":6.6,"label":{"style":"outline","font":"plex-sans"}}],"defaultSet":"beacon","glyphs":{"repeater":[{"d":"M9 19 12 10.6 15 19M10.1 16h3.8","mode":"stroke"},{"d":"M10.5 8.3a1.5 1.5 0 1 0 3 0a1.5 1.5 0 1 0 -3 0Z","mode":"fill"},{"d":"M9.24 10.61A3.6 3.6 0 0 1 9.24 5.99M14.76 5.99A3.6 3.6 0 0 1 14.76 10.61M6.76 11.97A6.4 6.4 0 0 1 6.76 4.63M17.24 4.63A6.4 6.4 0 0 1 17.24 11.97","mode":"stroke"}],"observer":[{"d":"M10.2 16.5a1.8 1.8 0 1 0 3.6 0a1.8 1.8 0 1 0 -3.6 0Z","mode":"fill"},{"d":"M8.63 13.67A4.4 4.4 0 0 1 15.37 13.67M6.18 11.62A7.6 7.6 0 0 1 17.82 11.62","mode":"stroke"}],"room":[{"d":"M7 8.5h10a1 1 0 0 1 1 1v4.5a1 1 0 0 1-1 1h-6l-2.5 2.3V15H7a1 1 0 0 1-1-1V9.5a1 1 0 0 1 1-1Z","mode":"stroke"}],"companion":[{"d":"M9.4 9.6a2.6 2.6 0 1 0 5.2 0a2.6 2.6 0 1 0 -5.2 0Z","mode":"fill"},{"d":"M7.4 17.4a4.6 3.2 0 0 1 9.2 0Z","mode":"fill"}],"sensor":[{"d":"M8.8 12a3.2 3.2 0 1 0 6.4 0a3.2 3.2 0 1 0 -6.4 0Z","mode":"stroke"},{"d":"M10.8 12a1.2 1.2 0 1 0 2.4 0a1.2 1.2 0 1 0 -2.4 0Z","mode":"fill"}],"unknown":[{"d":"M12 8.6 15.4 12 12 15.4 8.6 12Z","mode":"stroke"}],"phone":[{"d":"M9.6 6h4.8a1.1 1.1 0 0 1 1.1 1.1v9.8a1.1 1.1 0 0 1-1.1 1.1H9.6a1.1 1.1 0 0 1-1.1-1.1V7.1A1.1 1.1 0 0 1 9.6 6Z","mode":"stroke"},{"d":"M11.2 15.4a0.8 0.8 0 1 0 1.6 0a0.8 0.8 0 1 0 -1.6 0Z","mode":"fill"}]},"look":{"accent":{"light":"#C2410C","dark":"#FF7A00"},"onAccent":{"light":"#FFFFFF","dark":"#1A0B00"},"paper":{"light":"#FFFFFF","dark":"#11161D"},"rim":{"light":"#FFFFFF","dark":"#FFFFFF"},"ink":{"light":"#1F2933","dark":"#E3E8EE"},"plain":{"light":"#5B636D","dark":"#AEB8C4"},"shadow":"rgba(0,0,0,0.5)"},"labelLook":{"styles":[{"id":"pill","name":"Pill","hint":"The name on a dark rounded tag"},{"id":"outline","name":"Outline","hint":"The name with a dark outline, nothing behind it"},{"id":"caps","name":"Caps","hint":"Capitals with an outline, like a flight chart"}],"fonts":[{"id":"plex-sans","name":"Plex Sans","stack":["IBM Plex Sans SemiBold"],"css":"IBM Plex Sans","weight":600},{"id":"plex-mono","name":"Plex Mono","stack":["IBM Plex Mono Medium"],"css":"IBM Plex Mono","weight":500},{"id":"noto","name":"Standard","stack":["Noto Sans Medium"],"css":"Noto Sans","weight":500}],"fallbackFont":["Noto Sans Bold"],"hashFont":{"ours":["IBM Plex Mono Medium"],"fallback":["Noto Sans Bold"]},"inks":[{"id":"white","name":"White","light":"#1B1F24","dark":"#F4F6F8"},{"id":"grey","name":"Gray","light":"#4B5563","dark":"#C3CCD6"},{"id":"warm","name":"Warm","light":"#7C2D12","dark":"#FFD9B3"},{"id":"status","name":"Status","light":"#1B1F24","dark":"#F4F6F8"}],"hash":{"light":"#C2410C","dark":"#FF7A00","scale":0.9},"show":[{"id":"both","name":"Name and ID"},{"id":"name","name":"Name"},{"id":"hash","name":"Short ID"}],"sizes":[{"id":"small","name":"S","scale":0.85},{"id":"normal","name":"M","scale":1},{"id":"large","name":"L","scale":1.25},{"id":"xl","name":"XL","scale":1.5}],"defaults":{"set":"beacon","show":"both","ink":"white","icon":"normal","label":"normal"}}}''';

final MapLookSpec fallbackMapLook = () {
  final j = (jsonDecode(kFallbackMapLookJson) as Map).cast<String, dynamic>();
  return MapLookSpec.fromJson(set: j, labelLook: _map(j['labelLook']))!;
}();

final Expando<MapLookSpec> _looks = Expando();

extension MapLookOfDefinition on MapDefinition {
  /// The icon sets and name looks of this definition, else the bundled copy (an older definition has none).
  MapLookSpec get mapLook => _looks[this] ??= () {
    final s = symbol('set');
    final spec = labels['spec'];
    final ll = spec is Map ? _map(spec['look']) : const <String, dynamic>{};
    final parsed = s['sets'] is List && ll.isNotEmpty ? MapLookSpec.fromJson(set: s, labelLook: ll) : null;
    return (parsed ?? fallbackMapLook).withPlanOf(this);
  }();
}
