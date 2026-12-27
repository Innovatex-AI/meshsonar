// The one place that turns SI numbers (metres, m/s, hPa, °C) into text for the screen, in metric or imperial.
// Storage and the wire stay SI forever (docs/MESHSONAR_DRIVE_FORMAT.md: antenna.height_m, speed in m/s); conversion
// happens only at the edge, in display and in text input. Spec: app-website-parity-and-region-spec section D.
// Pure Dart: no Flutter imports.

import 'dart:math' as math;

enum UnitSystem { metric, imperial }

/// What the person picked in Settings. [auto] follows the phone's region (US, Liberia and Myanmar use imperial).
enum UnitsPreference {
  auto,
  metric,
  imperial;

  static UnitsPreference parse(Object? v) => UnitsPreference.values.firstWhere((e) => e.name == v, orElse: () => UnitsPreference.auto);
}

/// Minutes between two reads of an open page: the website's choices (src/lib/display-prefs.ts REFRESH_VALUES).
const List<int> refreshChoices = [1, 2, 5, 10, 15, 30, 60];
String refreshWord(int m) => m == 60 ? '1 hour' : '$m min';

/// Clock: follow the phone (default), or always 12-hour or 24-hour (the site's Display > Clock: auto / 12 / 24).
enum ClockPreference {
  auto,
  h12,
  h24;

  static ClockPreference parse(Object? v) => ClockPreference.values.firstWhere((e) => e.name == v, orElse: () => ClockPreference.auto);

  /// True for a 24-hour clock, given what the phone is set to.
  bool use24(bool phone24) => switch (this) { ClockPreference.auto => phone24, ClockPreference.h12 => false, ClockPreference.h24 => true };
}

/// Theme: follow the phone (default), or always light or dark (the site's Display > Theme).
enum ThemePreference {
  auto,
  light,
  dark;

  static ThemePreference parse(Object? v) => ThemePreference.values.firstWhere((e) => e.name == v, orElse: () => ThemePreference.auto);
}

/// Countries whose road signs and everyday speech are imperial.
const Set<String> imperialCountries = {'US', 'LR', 'MM'};

/// The system for a device country code (e.g. "US" from the locale "en_US"); metric when unknown.
UnitSystem unitSystemForCountry(String? countryCode) =>
    imperialCountries.contains(countryCode?.toUpperCase()) ? UnitSystem.imperial : UnitSystem.metric;

/// Country code from a locale name such as `en_US`, `en-US`, `fr_CA.UTF-8`, `zh_Hans_CN`; null when there is none.
String? countryFromLocaleName(String? locale) {
  if (locale == null) return null;
  final parts = locale.split('.').first.split(RegExp(r'[_\-]'));
  for (final p in parts.skip(1)) {
    if (p.length == 2 && p == p.toUpperCase() && RegExp(r'^[A-Z]{2}$').hasMatch(p)) return p;
  }
  return null;
}

const double metresPerMile = 1609.344;
const double metresPerFoot = 0.3048;
const double kmhPerMps = 3.6;
const double mphPerMps = 2.236936;

/// Feet on the wire (the Plan tools' antenna heights) to metres, and back. Shown to people only through [Units.height].
/// 0, 1, 2, 3 and 5 miles.
const List<double> mileMarksM = [0, metresPerMile, 2 * metresPerMile, 3 * metresPerMile, 5 * metresPerMile];

double feetToMetres(num ft) => ft * metresPerFoot;
double metresToFeet(num m) => m / metresPerFoot;

/// Millimetres in an inch (rain depth in imperial).
const double mmPerInch = 25.4;

/// Inches of mercury per hectopascal (1 inHg = 33.8638866667 hPa, at 0 °C).
const double inHgPerHpa = 1 / 33.8638866667;

/// Millimetres of mercury per hectopascal (1 mmHg = 1.33322387415 hPa).
const double mmHgPerHpa = 1 / 1.33322387415;

/// A per-quantity override of the Units setting (Settings > Units & display > "More unit choices"). [follow] = use
/// the Units setting (Auto / Metric / Imperial); the default for every quantity.
enum UnitChoice {
  follow,
  metric,
  imperial;

  static UnitChoice parse(Object? v) => UnitChoice.values.firstWhere((e) => e.name == v, orElse: () => UnitChoice.follow);
}

/// The air-pressure unit a reading is shown in.
enum PressureUnit { hPa, inHg, mmHg }

/// The pressure override: [follow] = hPa for metric, inHg for imperial; or one fixed unit.
enum PressureChoice {
  follow,
  hPa,
  inHg,
  mmHg;

  static PressureChoice parse(Object? v) =>
      PressureChoice.values.firstWhere((e) => e.name == v, orElse: () => PressureChoice.follow);
}

/// Per-quantity unit overrides. Stored in settings.json as `unit_overrides`, an object holding only the quantities
/// that do not follow the Units setting (`{"speed": "imperial", "pressure": "mmHg"}`); missing keys, unknown keys
/// and unknown values all mean "follow", so old and newer files load.
class UnitOverrides {
  /// Distances and short lengths (km/mi, m/ft): drive distance, GPS accuracy, "move N more".
  final UnitChoice distance;
  final UnitChoice speed;

  /// Heights and altitudes (antenna height, GPS altitude): m or ft.
  final UnitChoice height;
  final UnitChoice temperature;
  final PressureChoice pressure;

  const UnitOverrides({
    this.distance = UnitChoice.follow,
    this.speed = UnitChoice.follow,
    this.height = UnitChoice.follow,
    this.temperature = UnitChoice.follow,
    this.pressure = PressureChoice.follow,
  });

  /// True when every quantity follows the Units setting.
  bool get isEmpty =>
      distance == UnitChoice.follow &&
      speed == UnitChoice.follow &&
      height == UnitChoice.follow &&
      temperature == UnitChoice.follow &&
      pressure == PressureChoice.follow;

  UnitOverrides copyWith({UnitChoice? distance, UnitChoice? speed, UnitChoice? height, UnitChoice? temperature, PressureChoice? pressure}) =>
      UnitOverrides(
        distance: distance ?? this.distance,
        speed: speed ?? this.speed,
        height: height ?? this.height,
        temperature: temperature ?? this.temperature,
        pressure: pressure ?? this.pressure,
      );

  Map<String, String> toJson() => {
        if (distance != UnitChoice.follow) 'distance': distance.name,
        if (speed != UnitChoice.follow) 'speed': speed.name,
        if (height != UnitChoice.follow) 'height': height.name,
        if (temperature != UnitChoice.follow) 'temperature': temperature.name,
        if (pressure != PressureChoice.follow) 'pressure': pressure.name,
      };

  /// Anything that is not a JSON object (missing, null, a string) is "no overrides".
  factory UnitOverrides.fromJson(Object? raw) {
    if (raw is! Map) return const UnitOverrides();
    return UnitOverrides(
      distance: UnitChoice.parse(raw['distance']),
      speed: UnitChoice.parse(raw['speed']),
      height: UnitChoice.parse(raw['height']),
      temperature: UnitChoice.parse(raw['temperature']),
      pressure: PressureChoice.parse(raw['pressure']),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is UnitOverrides &&
      other.distance == distance &&
      other.speed == speed &&
      other.height == height &&
      other.temperature == temperature &&
      other.pressure == pressure;

  @override
  int get hashCode => Object.hash(distance, speed, height, temperature, pressure);
}

/// "a", "a and b", "a, b and c".
String joinAnd(List<String> parts) => parts.length <= 1
    ? parts.join()
    : '${parts.sublist(0, parts.length - 1).join(', ')} and ${parts.last}';

class Units {
  /// The Units setting resolved (Auto already turned into metric or imperial). Quantities without an override use it.
  final UnitSystem system;

  /// Per-quantity overrides; empty by default, so `Units(UnitSystem.imperial)` is all-imperial as before.
  final UnitOverrides overrides;
  const Units(this.system, [this.overrides = const UnitOverrides()]);

  static const Units metric = Units(UnitSystem.metric);
  static const Units imperial = Units(UnitSystem.imperial);

  /// Resolves a [UnitsPreference] against the device's [localeName] (e.g. `Platform.localeName`), then applies the
  /// per-quantity [overrides].
  factory Units.resolve(UnitsPreference pref, {String? localeName, UnitOverrides overrides = const UnitOverrides()}) =>
      Units(
          switch (pref) {
            UnitsPreference.metric => UnitSystem.metric,
            UnitsPreference.imperial => UnitSystem.imperial,
            UnitsPreference.auto => unitSystemForCountry(countryFromLocaleName(localeName)),
          },
          overrides);

  UnitSystem _pick(UnitChoice c) => switch (c) {
        UnitChoice.follow => system,
        UnitChoice.metric => UnitSystem.metric,
        UnitChoice.imperial => UnitSystem.imperial,
      };

  /// True when distances show in miles and feet, the headline quantity (with no overrides: the Units setting).
  /// Existing call sites use it for distance wording ("Miles driven", range-ring labels). The Units setting itself is
  /// [system]; "Units: ..." labels use [description].
  bool get isImperial => distanceImperial;

  bool get _baseImperial => system == UnitSystem.imperial;

  /// Distances and short lengths in miles / feet.
  bool get distanceImperial => _pick(overrides.distance) == UnitSystem.imperial;
  bool get speedImperial => _pick(overrides.speed) == UnitSystem.imperial;

  /// Heights and altitudes in feet.
  bool get heightImperial => _pick(overrides.height) == UnitSystem.imperial;
  bool get temperatureImperial => _pick(overrides.temperature) == UnitSystem.imperial;

  /// The unit air pressure is shown in.
  PressureUnit get pressureUnitKind => switch (overrides.pressure) {
        PressureChoice.follow => _baseImperial ? PressureUnit.inHg : PressureUnit.hPa,
        PressureChoice.hPa => PressureUnit.hPa,
        PressureChoice.inHg => PressureUnit.inHg,
        PressureChoice.mmHg => PressureUnit.mmHg,
      };

  /// Short distances (GPS accuracy, "move N more"): m or ft.
  String get lengthUnit => distanceImperial ? 'ft' : 'm';
  String get speedUnit => speedImperial ? 'mph' : 'km/h';
  String get longDistanceUnit => distanceImperial ? 'mi' : 'km';

  /// Heights and altitudes: m or ft.
  String get heightUnit => heightImperial ? 'ft' : 'm';

  /// Metres per [longDistanceUnit] (1000 or a mile), for charts that plot distances as plain numbers.
  double get metresPerLongUnit => distanceImperial ? metresPerMile : 1000;

  /// The quantities shown differently from the Units setting, as "speed in mph" phrases; empty when none.
  List<String> get exceptions => [
        if (distanceImperial != _baseImperial) 'distance in $longDistanceUnit',
        if (speedImperial != _baseImperial) 'speed in $speedUnit',
        if (heightImperial != _baseImperial) 'height in $heightUnit',
        if (temperatureImperial != _baseImperial) 'temperature in $temperatureUnit',
        if (pressureUnitKind != (_baseImperial ? PressureUnit.inHg : PressureUnit.hPa)) 'pressure in $pressureUnit',
      ];

  /// True when at least one quantity is shown in a different system than the Units setting.
  bool get isMixed => exceptions.isNotEmpty;

  /// "metric", "imperial", or "metric, with speed in mph and temperature in °F" for reports and exports.
  String get description {
    final base = _baseImperial ? 'imperial' : 'metric';
    final ex = exceptions;
    if (ex.isEmpty) return base;
    return '$base, with ${joinAnd(ex)}';
  }

  static String _trim(double v, int dp) {
    final s = v.toStringAsFixed(dp);
    return dp == 0 || !s.contains('.') ? s : s.replaceFirst(RegExp(r'\.?0+$'), '');
  }

  /// A distance: metric under 1 km in whole metres, then km (1 decimal below 10 km, none above). Imperial under
  /// 0.1 mi (528 ft) in feet rounded to 10, then miles (1 decimal below 10 mi). [approx] rounds metres to 10 for
  /// map labels and moves to km from 950 m.
  String distance(double metres, {bool approx = false}) {
    final m = metres.isFinite ? metres.abs() : 0.0;
    if (distanceImperial) {
      if (m < metresPerMile / 10) {
        final ft = (m / metresPerFoot / 10).round() * 10;
        if (ft < 530) return '$ft ft';
      }
      final mi = m / metresPerMile;
      return mi < 10 ? '${mi.toStringAsFixed(1)} mi' : '${mi.round()} mi';
    }
    if (approx) {
      if (m < 950) return '${(m / 10).round() * 10} m';
    } else if (m.round() < 1000) {
      return '${m.round()} m';
    }
    final km = m / 1000;
    final km1 = (km * 10).round() / 10; // round half up on the tenth (0.95 -> 1.0, not 0.9)
    return km < 9.95 ? '${km1.toStringAsFixed(1)} km' : '${km.round()} km';
  }

  /// A large total (lifetime distance driven) as whole km or miles, digits grouped by [group] ("12,345 km").
  String total(double metres, String Function(int) group) {
    final m = metres.isFinite ? metres : 0.0;
    return distanceImperial ? '${group((m / metresPerMile).round())} mi' : '${group((m / 1000).round())} km';
  }

  /// A speed given in metres per second, whole numbers.
  String speed(double mps) {
    final v = mps.isFinite ? mps : 0.0;
    return speedImperial ? '${(v * mphPerMps).round()} mph' : '${(v * kmhPerMps).round()} km/h';
  }

  /// A speed as a plain number in the speed unit ([speedUnit]: km/h or mph), for chart axes.
  /// The other way: metres per second of [v] km/h or mph, as set.
  double speedToMps(num v) => v * (speedImperial ? metresPerMile : 1000) / 3600;
  double speedValue(double mps) => speedImperial ? mps * mphPerMps : mps * kmhPerMps;

  /// Rain / melted-snow depth follows the distance choice: millimetres, or inches.
  String get precipitationUnit => distanceImperial ? 'in' : 'mm';

  /// Depth stored in millimetres as a plain number in [precipitationUnit].
  double precipitationValue(double mm) => distanceImperial ? mm / mmPerInch : mm;

  /// Precipitation over an hour or a drive, stored in mm: "0 mm", "0.4 mm" (1 decimal, trimmed) or "0.02 in" (2 decimals).
  String precipitation(double mm) {
    final v = mm.isFinite && mm > 0 ? mm : 0.0;
    return distanceImperial ? '${(v / mmPerInch).toStringAsFixed(2)} in' : '${_trim(v, 1)} mm';
  }

  /// A short length such as GPS accuracy or "move N more": whole metres or whole feet, never switching to km/mi.
  String shortLength(double metres) {
    final m = metres.isFinite ? metres : 0.0;
    return distanceImperial ? '${_group((m / metresPerFoot).round())} ft' : '${_group(m.round())} m';
  }

  /// A fixed limit named in a message that is made without knowing the person's units: "25 miles or 40 km".
  static String milesOrKm(int km) => '${(km * 1000 / metresPerMile).round()} miles or $km km';

  /// A round distance for prose ("hexagons about 160 ft across", "rounded to about 0.6 mi"), the website's fmtAbout
  /// (src/lib/units.ts) step for step: imperial feet (2 significant figures) under 400 m, then miles (one decimal under
  /// 1 mi, halves under 10, 2 significant figures above); metric whole metres under 1 km, then km (one decimal under 10,
  /// 2 significant figures above).
  /// Not for measurements: those use [distance].
  String about(double metres) {
    final m = metres.isFinite ? metres.abs() : 0.0;
    if (distanceImperial) {
      if (m < 400) return '${_group(_nice2(m / metresPerFoot))} ft';
      final mi = m / metresPerMile;
      if (mi < 1) return '${_trim(mi, 1)} mi';
      if (mi < 10) return '${_trim((mi * 2).round() / 2, 1)} mi';
      return '${_group(_nice2(mi))} mi';
    }
    if (m < 1000) return '${_group(m.round())} m';
    final km = m / 1000;
    return km < 10 ? '${_trim(km, 1)} km' : '${_group(_nice2(km))} km';
  }

  /// Fixed prose written with metric or US units ("the ~5 km area", "a 30 ft mast", "12 km²", "160 km/h") in this
  /// system, the website's unitsText (src/lib/units.ts): each length becomes [about], areas [area], speeds [speed]; a
  /// range with the unit once ("15 to 40 km") keeps it once. Not for model names such as "3 km grid" or for gradients ("N/km").
  String prose(String input) {
    // the website's words give both ("about 1.5 miles (2.4 km)"): one of them is enough here
    var text = input.replaceAllMapped(RegExp(r'\d[\d.]*\s?(?:miles?|mi)(?: \(|, )(\d[\d.]*\s?km)(\)?)'), (m) => m[0]!.contains('(') ? m[1]! : '${m[1]!}${m[2]!}');
    double n(String s) => double.parse(s.replaceAll(',', ''));
    const nr = r'(\d[\d,]*(?:\.\d+)?)';
    String range(String t, RegExp re, double Function(double, String) toM) => t.replaceAllMapped(re, (m) {
          final x = about(toM(n(m[1]!), m[4]!)), y = about(toM(n(m[3]!), m[4]!));
          final xs = x.split(' '), ys = y.split(' ');
          return xs[1] == ys[1] ? '${xs[0]}${m[2]}$y' : '$x${m[2]}$y';
        });
    // a list with the unit once ("2, 3 or 5 km"): every number, the unit once when they share it
    String list(String t, String unitRe, double Function(double, String) toM) =>
        t.replaceAllMapped(RegExp('(\\d[\\d.]*(?:,\\s?\\d[\\d.]*)*,?\\s(?:or|and)\\s\\d[\\d.]*)\\s?($unitRe)(?![\\w/²-])'), (m) {
          final seps = RegExp(r',\s?|\s(?:or|and)\s').allMatches(m[1]!).map((x) => x[0]!).toList();
          final nums = m[1]!.split(RegExp(r',\s?|\s(?:or|and)\s'));
          final conv = [for (final x in nums) about(toM(n(x), m[2]!))];
          final same = conv.every((x) => x.split(' ')[1] == conv.first.split(' ')[1]);
          final b = StringBuffer();
          for (var i = 0; i < conv.length; i++) {
            b.write(same && i < conv.length - 1 ? conv[i].split(' ')[0] : conv[i]);
            if (i < seps.length) b.write(seps[i]);
          }
          return b.toString();
        });
    if (distanceImperial) {
      text = list(text, 'km|m', (v, w) => w == 'km' ? v * 1000 : v);
      final t = range(text, RegExp('$nr(\\s?(?:to|–|-)\\s?)$nr\\s?(km|m)(?![\\w/²-])'), (v, w) => w == 'km' ? v * 1000 : v);
      return t
          .replaceAllMapped(RegExp('$nr\\s?km/h\\b'), (m) => speed(n(m[1]!) / kmhPerMps))
          .replaceAllMapped(RegExp('$nr\\s?km(?:²|2)(?![\\w/])'), (m) => area(n(m[1]!)))
          .replaceAllMapped(RegExp('$nr\\s?(km|m)(?![\\w/²-])'), (m) => about(m[2] == 'km' ? n(m[1]!) * 1000 : n(m[1]!)))
          .replaceAll(RegExp(r'\bfew (kilometres|km)\b'), 'few miles')
          .replaceAll(RegExp(r'\bfew (metres|meters)\b'), 'few feet');
    }
    double toM(double v, String w) => w == 'ft' || w == 'feet' ? v * metresPerFoot : v * metresPerMile;
    text = list(text, 'ft|feet|mi|miles?', toM);
    final t = range(text, RegExp('$nr(\\s?(?:to|–|-)\\s?)$nr\\s?(ft|feet|mi|miles?)(?![\\w-])'), toM);
    return t
        .replaceAllMapped(RegExp('$nr\\s?mph\\b'), (m) => speed(n(m[1]!) / mphPerMps))
        .replaceAllMapped(RegExp('$nr\\s?sq mi\\b'), (m) => area(n(m[1]!) * metresPerMile * metresPerMile / 1e6))
        .replaceAllMapped(RegExp('$nr\\s?(ft|feet|mi|miles?)(?![\\w-])'), (m) => about(toM(n(m[1]!), m[2]!)))
        .replaceAll(RegExp(r'\bfew miles\b'), 'few kilometres')
        .replaceAll(RegExp(r'\bfew feet\b'), 'few metres');
  }

  /// Planner wording the server writes in US units ("From 30 ft you should reach ...", "within 25 miles", the website's
  /// US reach headline in src/lib/plan/reach.ts) in this system: heights as metres with one decimal under 10 m (the
  /// website's metric headline), miles as [about].
  String usPlanWords(String text) {
    var out = text;
    if (!heightImperial) {
      out = out.replaceAllMapped(RegExp(r'(\d+) ft\b'), (m) {
        final metres = int.parse(m[1]!) * metresPerFoot;
        return metres < 10 ? '${_trim(metres, 1)} m' : '${metres.round()} m';
      });
    }
    if (!distanceImperial) out = out.replaceAllMapped(RegExp(r'(\d+) miles\b'), (m) => about(int.parse(m[1]!) * metresPerMile));
    return out;
  }

  static int _nice2(double v) {
    if (v < 10) return v.round();
    final p = math.pow(10, (math.log(v) / math.ln10).floor() - 1).toDouble();
    return ((v / p).round() * p).round();
  }

  static String _group(int v) => v.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');

  /// An area given in square kilometres, in this system: "16.4 sq mi" or "42.5 km²" (one decimal).
  String area(double km2) => distanceImperial
      ? '${(km2 * 1e6 / (metresPerMile * metresPerMile)).toStringAsFixed(1)} sq mi'
      : '${km2.toStringAsFixed(1)} km²';

  /// A height rounded for prose, with thousands separators: to 10 ft, or 10 m (a balloon's duct "from 390 to 1,020 ft").
  String heightRounded(double metres) => '${_heightRoundedNumber(metres)} ${heightImperial ? 'ft' : 'm'}';

  /// Two rounded heights as a range with the unit once, as the site words it: "390 to 1,020 ft" or "120 to 310 m".
  String heightRangeRounded(double fromMetres, double toMetres) =>
      '${_heightRoundedNumber(fromMetres)} to ${heightRounded(toMetres)}';

  String _heightRoundedNumber(double metres) {
    final v = ((heightImperial ? metres / metresPerFoot : metres) / 10).round() * 10;
    final s = v.abs().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
    return '${v < 0 ? '-' : ''}$s';
  }

  /// Antenna height / elevation: metres (up to 2 decimals, trimmed) or whole feet.
  String height(double metres) =>
      heightImperial ? '${_group((metres / metresPerFoot).round())} ft' : '${_trim(metres, 2)} m';

  /// The height as the plain number a text field shows in this system.
  String heightNumber(double metres) => heightImperial ? '${(metres / metresPerFoot).round()}' : _trim(metres, 2);

  /// Parses typed text to metres: `6ft`, `6 ft`, `1.8m`, `1,8`, or a bare number in this system's unit. Null when it
  /// is not a number.
  double? parseHeightToM(String text) {
    final t = text.trim().toLowerCase().replaceAll(',', '.');
    final m = RegExp(r'^(-?\d+(?:\.\d+)?|-?\.\d+)\s*(ft|feet|foot|m|meters|metres|meter|metre)?$').firstMatch(t);
    if (m == null) return null;
    final v = double.tryParse(m.group(1)!);
    if (v == null || !v.isFinite) return null;
    final unit = m.group(2);
    final feet = unit == null ? heightImperial : unit.startsWith('f');
    return feet ? v * metresPerFoot : v;
  }

  String get pressureUnit => pressureUnitKind.name;
  String get temperatureUnit => temperatureImperial ? '°F' : '°C';

  /// Air pressure, stored in hPa: "987.4 hPa" (1 decimal), "29.16 inHg" (2 decimals) or "741 mmHg" (whole).
  String pressure(double hPa) {
    final v = hPa.isFinite ? hPa : 0.0;
    return switch (pressureUnitKind) {
      PressureUnit.hPa => '${v.toStringAsFixed(1)} hPa',
      PressureUnit.inHg => '${(v * inHgPerHpa).toStringAsFixed(2)} inHg',
      PressureUnit.mmHg => '${(v * mmHgPerHpa).round()} mmHg',
    };
  }

  /// A pressure DIFFERENCE (no sign), stored in hPa: "1.3 hPa", "0.04 inHg" or "1.0 mmHg".
  String pressureDelta(double hPa) {
    final v = hPa.isFinite ? hPa.abs() : 0.0;
    return switch (pressureUnitKind) {
      PressureUnit.hPa => '${v.toStringAsFixed(1)} hPa',
      PressureUnit.inHg => '${(v * inHgPerHpa).toStringAsFixed(2)} inHg',
      PressureUnit.mmHg => '${(v * mmHgPerHpa).toStringAsFixed(1)} mmHg',
    };
  }

  /// The pressure as a plain number in the pressure unit ([pressureUnit]: hPa, inHg or mmHg), for chart axes.
  double pressureValue(double hPa) => switch (pressureUnitKind) {
        PressureUnit.hPa => hPa,
        PressureUnit.inHg => hPa * inHgPerHpa,
        PressureUnit.mmHg => hPa * mmHgPerHpa,
      };

  /// A height as a plain number in the height unit (metres or feet), for chart axes; [heightUnit] names it.
  double heightValue(double metres) => heightImperial ? metres / metresPerFoot : metres;

  /// A temperature as a plain number in the temperature unit (°C or °F), for chart axes.
  double temperatureValue(double celsius) => temperatureImperial ? celsius * 9 / 5 + 32 : celsius;

  /// A temperature, stored in °C: whole degrees, "11 °C" or "52 °F".
  String temperature(double celsius) {
    final c = celsius.isFinite ? celsius : 0.0;
    final n = (temperatureImperial ? c * 9 / 5 + 32 : c).round(); // an int: never "-0"
    return '$n ${temperatureImperial ? '°F' : '°C'}';
  }


  /// The min-distance slider's stops, in whole metres: metric as-is, imperial as the nearest metre to round feet.
  List<int> minDistanceStops(List<int> metricStops) => distanceImperial
      ? const [50, 100, 150, 250, 300, 400, 500, 650, 800, 1000, 1300, 1600].map((ft) => (ft * metresPerFoot).round()).toList()
      : metricStops;

  /// Label for a stored distance in metres on the slider ("328 ft" or "100 m").
  String sliderDistance(int metres) {
    if (!distanceImperial) return '$metres m';
    final ft = metres / metresPerFoot;
    final snapped = ft < 1000 ? (ft / 10).round() * 10 : (ft / 100).round() * 100;
    return '${_group(snapped)} ft';
  }

  /// The slider's label for a stored minimum distance: the label of the stop the slider sits on, so a chip that quotes the
  /// setting ("Ping 30 s / 300 ft") always agrees with the slider (a stored 100 m sits on the 300 ft stop).
  String minDistanceLabel(int metres, List<int> metricStops) {
    final stops = minDistanceStops(metricStops);
    var best = 0;
    for (var i = 1; i < stops.length; i++) {
      if ((stops[i] - metres).abs() < (stops[best] - metres).abs()) best = i;
    }
    return sliderDistance(stops[best]);
  }
}

/// "45.0 °C" or "113.0 °F" (one decimal), the single place a temperature is converted.
String formatTemperatureC(double celsius, {required bool imperial}) =>
    imperial ? '${(celsius * 9 / 5 + 32).toStringAsFixed(1)} \u00B0F' : '${celsius.toStringAsFixed(1)} \u00B0C';
