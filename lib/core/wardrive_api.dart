// Wardriving plan v2 on the server (meshcore-insights migrations 0210 and 0212; docs/PLATFORM_CONTRACT.md "Wardriving region rules").
//   GET  /api/cmh/wardrive-rules         public: every active region's rules (flood budget, scope, freshness, forced mode, hash size)
//   POST /api/cmh/wardrive-checkin       x-driver-key: {lat, lon, mode, sending} -> region, rules, activeDrivers, floodIntervalSec
//   POST /api/cmh/repeater-checks-due    x-driver-key: {keys} -> {regions: [keys], basic: [keys]} this phone should ask now
//   POST /api/cmh/repeater-checks        x-driver-key: {results, lat, lon} -> {stored}
//   GET  /api/cmh/repeater-regions?key=  public: the regions a repeater last told a driver it serves (RepeaterRegions)
// Capabilities `wardriveRules` and `repeaterChecks`. Pure Dart + http.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// The quietest mode a region can force: listen (nothing transmitted) or discovery (zero-hop checks only, no floods).
enum ForcedMode { listen, discovery }

/// The driver's mode (plan v2 section 4): Listen only, Standard (default), Survey (floods also on mapped roads, still capped).
enum DriveMode { listen, standard, survey }

/// One driver's automatic flood gap during a drive, or null when floods are off: the driver's own switch, then the region's rules
/// (budget 0 or a forced quiet mode), then the slower of the region's per-driver interval ([checkin], the server's answer when
/// fresh, else [rules]) and the driver's own "Flood every", 30 s to 2 min (Andy 2026-12-20).
({Duration? gap, String why}) driverFloodGap({required bool floodsOn, required int floodEverySec, required WardriveRules rules, Duration? checkin}) {
  if (!floodsOn) return (gap: null, why: 'Floods are off in Settings > Driving');
  if (rules.floodsOff) return (gap: null, why: 'This region has floods off');
  final region = checkin ?? rules.floodInterval()!;
  final own = Duration(seconds: floodEverySec < WardriveRules.minFloodInterval.inSeconds ? WardriveRules.minFloodInterval.inSeconds : floodEverySec);
  return (gap: region > own ? region : own, why: '');
}

class WardriveRules {
  final int floodBudgetPerHour;
  final String? floodScope;
  final int freshnessDays;
  final ForcedMode? forcedMode;
  final int? pathHashBytes;
  const WardriveRules({this.floodBudgetPerHour = maxBudgetPerHour, this.floodScope, this.freshnessDays = defaultFreshnessDays, this.forcedMode, this.pathHashBytes});

  /// Two floods a minute for each driver at most (Andy 2026-12-20, was one a minute since 12-18). Also the default.
  static const int maxBudgetPerHour = 120;

  /// No automatic flood where the map has a result from the last 3 days (Andy 2026-12-20: "repeaters and coverage change"; was 14).
  static const int defaultFreshnessDays = 3;

  /// The shortest gap between one driver's automatic floods: 30 s (two a minute).
  static const Duration minFloodInterval = Duration(seconds: 30);

  /// What applies where a region set nothing (and before the server answered).
  static const defaults = WardriveRules();

  static WardriveRules fromJson(Object? o) {
    if (o is! Map) return defaults;
    int? i(Object? v) => v is num && v == v.roundToDouble() ? v.toInt() : null;
    final b = i(o['floodBudgetPerHour']);
    final f = i(o['freshnessDays']);
    final s = o['floodScope'];
    final h = i(o['pathHashBytes']);
    return WardriveRules(
      floodBudgetPerHour: b != null && b >= 0 ? (b > maxBudgetPerHour ? maxBudgetPerHour : b) : maxBudgetPerHour,
      floodScope: s is String && RegExp(r'^[a-z0-9][a-z0-9-]{0,29}$').hasMatch(s) ? s : null,
      freshnessDays: f != null && f >= 1 && f <= 60 ? f : defaultFreshnessDays,
      forcedMode: switch (o['forcedMode']) { 'listen' => ForcedMode.listen, 'discovery' => ForcedMode.discovery, _ => null },
      pathHashBytes: h == 1 || h == 2 || h == 3 ? h : null,
    );
  }

  /// No floods at all here: the budget is 0 or a quiet mode is forced.
  bool get floodsOff => floodBudgetPerHour == 0 || forcedMode != null;

  /// One driver's automatic flood interval: the region's budget is per driver (Andy 2026-12-18), so other drivers nearby do not
  /// stretch it; never under 30 s (two a minute). Null = no floods here. [drivers] is kept for older callers and ignored.
  Duration? floodInterval([int drivers = 1]) {
    if (floodsOff) return null;
    final s = (3600 / floodBudgetPerHour).ceil();
    return Duration(seconds: s < minFloodInterval.inSeconds ? minFloodInterval.inSeconds : s);
  }

  @override
  bool operator ==(Object other) =>
      other is WardriveRules &&
      other.floodBudgetPerHour == floodBudgetPerHour &&
      other.floodScope == floodScope &&
      other.freshnessDays == freshnessDays &&
      other.forcedMode == forcedMode &&
      other.pathHashBytes == pathHashBytes;
  @override
  int get hashCode => Object.hash(floodBudgetPerHour, floodScope, freshnessDays, forcedMode, pathHashBytes);
}

class CheckinAnswer {
  final String? region;
  final WardriveRules rules;
  final int activeDrivers;
  final Duration? floodInterval;
  final Duration validFor;
  const CheckinAnswer({this.region, required this.rules, required this.activeDrivers, this.floodInterval, required this.validFor});

  static CheckinAnswer? tryParse(Object? o) {
    if (o is! Map) return null;
    final a = o['activeDrivers'], f = o['floodIntervalSec'], v = o['validForSec'];
    if (a is! num) return null;
    return CheckinAnswer(
      region: o['region'] is String ? o['region'] as String : null,
      rules: WardriveRules.fromJson(o['rules']),
      activeDrivers: a.toInt(),
      floodInterval: f is num && f >= WardriveRules.minFloodInterval.inSeconds ? Duration(seconds: f.toInt()) : null,
      validFor: Duration(seconds: v is num && v > 0 ? v.toInt() : 120),
    );
  }
}

/// One battery / temperature answer of a repeater (`capabilities.repeaterReadings`, site 0238). [battery] = "liion" | "lifepo4" once its owner picked one.
class RepeaterReading {
  final String key;
  final DateTime at;
  final int? batteryMv;
  final double? tempC;
  final String? battery;
  const RepeaterReading(this.key, this.at, {this.batteryMv, this.tempC, this.battery});
  Map<String, Object?> toJson() => {'key': key, 'at': at.toUtc().toIso8601String(), 'batteryMv': ?batteryMv, 'tempC': ?tempC, 'battery': ?battery};
  static RepeaterReading? tryParse(Object? o) {
    if (o is! Map) return null;
    final at = DateTime.tryParse('${o['at']}'), mv = o['batteryMv'], t = o['tempC'];
    if (o['key'] is! String || at == null) return null;
    return RepeaterReading(o['key'] as String, at.toUtc(),
        batteryMv: mv is int ? mv : null, tempC: t is num ? t.toDouble() : null, battery: o['battery'] is String ? o['battery'] as String : null);
  }
}

/// One answer of a repeater to MeshCore's anonymous "regions" or "basic" request.
class RepeaterCheckResult {
  final String key;
  final String kind; // 'regions' | 'basic'
  final bool ok;
  final List<String>? regions;
  final int? clockSkewS;
  final bool? repeatOff;
  const RepeaterCheckResult.regions(this.key, {required this.ok, this.regions}) : kind = 'regions', clockSkewS = null, repeatOff = null;
  const RepeaterCheckResult.basic(this.key, {required this.ok, this.clockSkewS, this.repeatOff}) : kind = 'basic', regions = null;
  Map<String, Object?> toJson() => {
        'key': key,
        'kind': kind,
        'ok': ok,
        if (ok && kind == 'regions') 'regions': regions ?? const [],
        if (ok && kind == 'basic') 'clockSkewS': clockSkewS ?? 0,
        if (ok && kind == 'basic') 'repeatOff': repeatOff ?? false,
      };
}

/// `GET /api/cmh/repeater-regions?key=` (public): the last answer a repeater gave a driver's app to MeshCore's anonymous
/// "regions" request. [regions] is null when no app asked it yet; a list of only "*" (the wildcard) means it carries no
/// region scope ([noRegion]).
class RepeaterRegions {
  final String key;
  final String? name;
  final List<String>? regions;
  final DateTime? regionsAt;
  final bool? regionsOk;
  final bool noRegion;
  const RepeaterRegions({required this.key, this.name, this.regions, this.regionsAt, this.regionsOk, this.noRegion = false});

  static RepeaterRegions? tryParse(Object? o) {
    if (o is! Map || o['key'] is! String) return null;
    final r = o['regions'];
    final at = o['regionsAt'];
    final ok = o['regionsOk'];
    final regions = r is List ? [for (final x in r) if (x is String && x.trim().isNotEmpty) x.trim()] : null;
    return RepeaterRegions(
      key: o['key'] as String,
      name: o['name'] is String ? o['name'] as String : null,
      regions: regions,
      regionsAt: at is String ? DateTime.tryParse(at) : null,
      regionsOk: ok is bool ? ok : null,
      noRegion: o['noRegion'] == true || (regions != null && regions.isNotEmpty && regions.every((x) => x == '*')),
    );
  }

  /// The region names it serves, without the wildcard "*".
  List<String> get named => [for (final r in regions ?? const <String>[]) if (r != '*') r];
}

class WardriveApiException implements Exception {
  final String message;
  final int? status;
  const WardriveApiException(this.message, {this.status});
  @override
  String toString() => message;
}

class WardriveApi {
  final Uri baseUrl;
  final http.Client _http;
  final Duration timeout;
  WardriveApi(this.baseUrl, {http.Client? client, this.timeout = const Duration(seconds: 15)}) : _http = client ?? http.Client();

  Uri _url(String fn, [Map<String, String>? query]) {
    var path = baseUrl.path;
    while (path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    final u = baseUrl.replace(path: '$path/api/cmh/$fn', query: null, fragment: null);
    return query == null || query.isEmpty ? u : u.replace(queryParameters: query);
  }

  Future<Object?> _call(String method, String fn, {String? driverKey, Object? body, Map<String, String>? query}) async {
    final req = http.Request(method, _url(fn, query))..headers['accept'] = 'application/json';
    if (driverKey != null) req.headers['x-driver-key'] = driverKey;
    if (body != null) {
      req.headers['content-type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    http.Response res;
    try {
      res = await _http.send(req).then(http.Response.fromStream).timeout(timeout);
    } on TimeoutException {
      throw const WardriveApiException('timed out');
    } on SocketException {
      throw const WardriveApiException('no connection');
    } on http.ClientException {
      throw const WardriveApiException('no connection');
    }
    Object? j;
    try {
      j = jsonDecode(res.body);
    } catch (_) {}
    if (res.statusCode != 200) {
      throw WardriveApiException(j is Map && j['error'] is String ? j['error'] as String : 'HTTP ${res.statusCode}', status: res.statusCode);
    }
    return j;
  }

  /// Every active region's rules, by slug.
  Future<Map<String, WardriveRules>> rules() async {
    final j = await _call('GET', 'wardrive-rules');
    final out = <String, WardriveRules>{};
    if (j is Map && j['regions'] is List) {
      for (final r in j['regions'] as List) {
        if (r is Map && r['slug'] is String) out[r['slug'] as String] = WardriveRules.fromJson(r['rules']);
      }
    }
    return out;
  }

  Future<CheckinAnswer> checkin(String driverKey, {required double lat, required double lon, required DriveMode mode, required bool sending}) async {
    final j = await _call('POST', 'wardrive-checkin', driverKey: driverKey, body: {'lat': lat, 'lon': lon, 'mode': mode.name, 'sending': sending});
    final a = CheckinAnswer.tryParse(j);
    if (a == null) throw const WardriveApiException('unreadable answer');
    return a;
  }

  /// Which of [keys] this phone should ask now, per question (claimed for it for 30 minutes).
  Future<({List<String> regions, List<String> basic})> checksDue(String driverKey, List<String> keys) async {
    final j = await _call('POST', 'repeater-checks-due', driverKey: driverKey, body: {'keys': keys});
    List<String> l(Object? v) => v is List ? [for (final x in v) if (x is String) x] : const [];
    return j is Map ? (regions: l(j['regions']), basic: l(j['basic'])) : (regions: const <String>[], basic: const <String>[]);
  }

  Future<void> reportChecks(String driverKey, List<RepeaterCheckResult> results, {double? lat, double? lon}) async {
    if (results.isEmpty) return;
    await _call('POST', 'repeater-checks', driverKey: driverKey, body: {'results': [for (final r in results) r.toJson()], 'lat': ?lat, 'lon': ?lon});
  }

  /// Repeater batteries and temperatures the person read over the radio (lib/app/repeater_readings.dart).
  Future<void> reportReadings(String driverKey, List<RepeaterReading> readings) =>
      _call('POST', 'repeater-readings', driverKey: driverKey, body: {'readings': [for (final r in readings) r.toJson()]});

  /// What [repeaterKey] (64 hex) last answered a driver's app about its regions. Public: no driver key is sent.
  Future<RepeaterRegions> repeaterRegions(String repeaterKey) async {
    final j = await _call('GET', 'repeater-regions', query: {'key': repeaterKey.trim().toLowerCase()});
    final r = RepeaterRegions.tryParse(j);
    if (r == null) throw const WardriveApiException('unreadable answer');
    return r;
  }
}
