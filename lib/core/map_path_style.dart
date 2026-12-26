// THE path style (Map Definition v2 `symbols.path`, plan unified-map-engine section 4.3; the website's src/lib/map/path-style.ts):
// one numbered, named route on every map that shows one (a packet's route, a trace, the Path inspector, Discover, a chat message's
// path). The numbers in the definition are the only place a path's colour, width or dash is written. Reads null when the
// definition has no `symbols.path` block (the bundled copy, a version 1 answer), which leaves every caller on what build 73
// drew. Pure Dart: no Flutter imports.
import 'map_definition.dart';

/// A hop's position is known for certain (a unique match) or only likely. A hop with no position is not drawn at all.
enum PathCertainty { certain, likely }

/// The colours of one theme, ARGB ints.
class PathColours {
  final int line, disc, number, halo;
  const PathColours({required this.line, required this.disc, required this.number, required this.halo});
}

/// Several paths at once: six colors in this order, the rest thin and gray (the website's PATH_STYLE.multi). None is red, yellow or
/// green, which mean weak and strong signal on our maps.
class MultiPathStyle {
  final List<int> light, dark, lightNumbers, darkNumbers;
  final int lightOther, darkOther, lightStop, darkStop;
  final double otherWidthPx, stopRadiusPx, lastWidthPx, gapPx;

  /// From this many paths over one link on, they are one thick gray line, [sharedWidthPx] wide, that says how many.
  final int sharedFrom;
  final double sharedWidthPx;

  /// Dashed lines beside others: a faint solid line under them, and their dash and gap in line widths.
  final double underOpacity;
  final List<double> dash;
  const MultiPathStyle({
    this.light = const [0xFFC2410C, 0xFF2389E2, 0xFFE93684, 0xFF1B222B, 0xFF1450B4, 0xFF673C14],
    this.dark = const [0xFFFF7A00, 0xFF64B5FB, 0xFFFEB2C3, 0xFFFFFBEA, 0xFF2F7BF5, 0xFF986347],
    this.lightNumbers = const [0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF],
    this.darkNumbers = const [0xFF0D1117, 0xFF0D1117, 0xFF0D1117, 0xFF0D1117, 0xFFFFFFFF, 0xFFFFFFFF],
    this.lightOther = 0xFF8A8F98,
    this.darkOther = 0xFF7C8794,
    this.lightStop = 0xFF1B222B,
    this.darkStop = 0xFFF4F7F9,
    this.otherWidthPx = 1.5,
    this.stopRadiusPx = 4,
    this.lastWidthPx = 1.75,
    this.gapPx = 5,
    this.sharedFrom = 4,
    this.sharedWidthPx = 5,
    this.underOpacity = .55,
    this.dash = const [4, 1.5],
  });

  /// The definition's `symbols.path.multi`; anything missing or unreadable keeps the value above.
  factory MultiPathStyle.parse(Object? j) {
    const d = MultiPathStyle();
    if (j is! Map) return d;
    int? hex(Object? v) {
      try {
        return v is String ? parseHexColour(v) : null;
      } on FormatException {
        return null;
      }
    }

    Object? at(String k, String theme) => j[k] is Map ? (j[k] as Map)[theme] : null;
    List<int> list(String k, String theme, List<int> or) {
      final v = at(k, theme), out = [if (v is List) for (final e in v) ?hex(e)];
      return out.length == or.length ? out : or;
    }

    double px(String k, double or) => (j[k] as Object?) is num ? (j[k] as num).toDouble() : or;
    final dash = [if (j['dash'] is List) for (final e in j['dash'] as List) if (e is num && e > 0) e.toDouble()];
    return MultiPathStyle(
      light: list('colours', 'light', d.light),
      dark: list('colours', 'dark', d.dark),
      lightNumbers: list('numbers', 'light', d.lightNumbers),
      darkNumbers: list('numbers', 'dark', d.darkNumbers),
      lightOther: hex(at('other', 'light')) ?? d.lightOther,
      darkOther: hex(at('other', 'dark')) ?? d.darkOther,
      lightStop: hex(at('stop', 'light')) ?? d.lightStop,
      darkStop: hex(at('stop', 'dark')) ?? d.darkStop,
      otherWidthPx: px('otherWidthPx', d.otherWidthPx),
      stopRadiusPx: px('stopRadiusPx', d.stopRadiusPx),
      lastWidthPx: px('lastWidthPx', d.lastWidthPx),
      gapPx: px('gapPx', d.gapPx),
      sharedFrom: px('sharedFrom', d.sharedFrom.toDouble()).round(),
      sharedWidthPx: px('sharedWidthPx', d.sharedWidthPx),
      underOpacity: px('underOpacity', d.underOpacity).clamp(0, 1).toDouble(),
      dash: dash.length == 2 ? dash : d.dash,
    );
  }

  /// The line of color [slot]; -1 = gray.
  int line(int slot, {required bool dark}) => slot < 0 ? (dark ? darkOther : lightOther) : (dark ? this.dark : light)[slot];
  int number(int slot, {required bool dark}) => slot < 0 ? (dark ? 0xFF0D1117 : 0xFFFFFFFF) : (dark ? darkNumbers : lightNumbers)[slot];
  int stop({required bool dark}) => dark ? darkStop : lightStop;
}

class MapPathStyle {
  final int v;

  /// `multi`: several paths on one map.
  final MultiPathStyle multi;

  /// `certainty[].line` by id: `solid` or `dashed` (certain is solid and likely dashed in the live definition).
  final Map<PathCertainty, String> lineOf;

  /// `certainty[].label` by id (the legend wording).
  final Map<PathCertainty, String> certaintyLabel;
  final PathColours light, dark;
  final double widthPx;

  /// Dash and gap in multiples of the line width (the site's `line-dasharray` unit).
  final List<double> dash;
  final double discRadiusPx, numberPx;

  /// `{n} · {name}`.
  final String label;
  final String unplacedNote;
  final String observerLabel, observerSymbol;
  const MapPathStyle({
    required this.v,
    this.multi = const MultiPathStyle(),
    required this.lineOf,
    required this.certaintyLabel,
    required this.light,
    required this.dark,
    required this.widthPx,
    required this.dash,
    required this.discRadiusPx,
    required this.numberPx,
    required this.label,
    required this.unplacedNote,
    required this.observerLabel,
    required this.observerSymbol,
  });

  /// The style [def] carries, or null when it has no (usable) `symbols.path`.
  static MapPathStyle? of(MapDefinition def) {
    final sym = def.json['symbols'];
    final p = sym is Map ? sym['path'] : null;
    if (p is! Map) return null;
    try {
      final colours = p['colours'];
      if (colours is! Map) return null;
      PathColours theme(Object? t) {
        if (t is! Map) throw const FormatException('no theme colours');
        int c(String k) => parseHexColour(t[k] as String);
        return PathColours(line: c('line'), disc: c('disc'), number: c('number'), halo: c('halo'));
      }

      final line = <PathCertainty, String>{PathCertainty.certain: 'solid', PathCertainty.likely: 'dashed'};
      final labels = <PathCertainty, String>{};
      if (p['certainty'] is List) {
        for (final e in p['certainty'] as List) {
          if (e is! Map) continue;
          final id = switch (e['id']) {
            'certain' => PathCertainty.certain,
            'likely' => PathCertainty.likely,
            _ => null,
          };
          if (id == null) continue;
          if (e['line'] is String) line[id] = e['line'] as String;
          if (e['label'] is String) labels[id] = e['label'] as String;
        }
      }
      final dash = [for (final d in (p['dash'] as List? ?? const [2, 2])) if (d is num) d.toDouble()];
      final obs = p['observer'] is Map ? p['observer'] as Map : const {};
      return MapPathStyle(
        v: (p['v'] as num?)?.toInt() ?? 1,
        multi: MultiPathStyle.parse(p['multi']),
        lineOf: line,
        certaintyLabel: labels,
        light: theme(colours['light']),
        dark: theme(colours['dark']),
        widthPx: (p['widthPx'] as num?)?.toDouble() ?? 3.5,
        dash: dash.length >= 2 ? dash : const [2, 2],
        discRadiusPx: (p['discRadiusPx'] as num?)?.toDouble() ?? 9,
        numberPx: (p['numberPx'] as num?)?.toDouble() ?? 11,
        label: p['label'] is String ? p['label'] as String : '{n} · {name}',
        unplacedNote: p['unplacedNote'] is String ? p['unplacedNote'] as String : 'Hops with no known position are listed, never drawn, and the line stops there.',
        observerLabel: obs['label'] is String ? obs['label'] as String : 'Observer that heard it',
        observerSymbol: obs['symbol'] is String ? obs['symbol'] as String : 'observer',
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  PathColours colours({required bool dark}) => dark ? this.dark : light;

  /// True when [c] is drawn dashed.
  bool isDashed(PathCertainty c) => lineOf[c] == 'dashed';

  /// The label of hop [n]: "N · Name" (the name is the node's name, else its hash prefix).
  String labelFor(int n, String name) => label.replaceAll('{n}', '$n').replaceAll('{name}', name);
}
