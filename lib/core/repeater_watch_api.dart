// My repeaters alerts (app 1.0): the phone's watched repeaters and its push token on the server, which watches them from every
// feed and pushes when one goes quiet or comes back. Pure Dart.
//
// Wire contract (server: meshcore-insights migration 0194, src/server/platform/repeater-watch.server.ts, rules in
// src/lib/platform/repeater-watch.ts, docs/PLATFORM_CONTRACT.md "Repeater watch"; capability `repeaterWatch`):
//   PUT    /api/cmh/repeater-watch {token, platform?, env, quietMin, enabled, repeaters:[{key, label}]} -> {device, repeaters:[WatchedRepeater]}
//   DELETE /api/cmh/repeater-watch {token} -> {removed}
//   POST   /api/cmh/repeater-watch {token, after} -> {alerts} (Android, from RepeaterAlerts.kt, no key)
// PUT and DELETE with `x-driver-key`. The list is the whole list every time (at most 50).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// "Tell me when it has been quiet for…" choices, in minutes (server QUIET_CHOICES_MIN). 6 h is the default.
const List<int> quietChoicesMin = [60, 120, 360, 720, 1440];
const int quietDefaultMin = 360;
const int maxWatchedRepeaters = 50;

String quietChoiceLabel(int min) => switch (min) {
      60 => '1 hour',
      120 => '2 hours',
      360 => '6 hours',
      720 => '12 hours',
      1440 => '24 hours',
      _ => min % 60 == 0 ? '${min ~/ 60} hours' : '$min minutes',
    };

/// The alert state the server keeps for one repeater on this phone.
enum WatchState { unknown, ok, quiet }

WatchState parseWatchState(Object? v) => switch (v) {
      'ok' => WatchState.ok,
      'quiet' => WatchState.quiet,
      _ => WatchState.unknown,
    };

class WatchedRepeater {
  final String key;
  final String? label, netName;
  final WatchState state;
  final DateTime? stateSince, lastHeardAt;

  /// Minutes of silence before this repeater counts as quiet: the person's choice, raised for a repeater usually heard rarely.
  final int? quietAfterMin;
  final int? hoursHeard7d;
  const WatchedRepeater({
    required this.key,
    this.label,
    this.netName,
    this.state = WatchState.unknown,
    this.stateSince,
    this.lastHeardAt,
    this.quietAfterMin,
    this.hoursHeard7d,
  });

  static WatchedRepeater? tryParse(Object? o) {
    if (o is! Map) return null;
    final key = o['key'];
    if (key is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(key)) return null;
    DateTime? at(Object? v) => v is String ? DateTime.tryParse(v)?.toUtc() : null;
    int? n(Object? v) => v is num ? v.round() : null;
    return WatchedRepeater(
      key: key,
      label: o['label'] is String ? o['label'] as String : null,
      netName: o['netName'] is String ? o['netName'] as String : null,
      state: parseWatchState(o['state']),
      stateSince: at(o['stateSince']),
      lastHeardAt: at(o['lastHeardAt']),
      quietAfterMin: n(o['quietAfterMin']),
      hoursHeard7d: n(o['hoursHeard7d']),
    );
  }
}

class WatchAnswer {
  final int quietMin;
  final bool enabled;
  final List<WatchedRepeater> repeaters;
  const WatchAnswer({required this.quietMin, required this.enabled, required this.repeaters});
}

class RepeaterWatchException implements Exception {
  final String message;
  final int? status;
  const RepeaterWatchException(this.message, {this.status});
  @override
  String toString() => message;
}

class RepeaterWatchApi {
  final Uri baseUrl;
  final http.Client _http;
  final Duration timeout;
  RepeaterWatchApi(this.baseUrl, {http.Client? client, this.timeout = const Duration(seconds: 20)}) : _http = client ?? http.Client();

  Uri get endpoint {
    var path = baseUrl.path;
    while (path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    return baseUrl.replace(path: '$path/api/cmh/repeater-watch', query: null, fragment: null);
  }

  Future<Map<String, dynamic>> _send(String method, String driverKey, Object body) async {
    final req = http.Request(method, endpoint)
      ..headers['accept'] = 'application/json'
      ..headers['content-type'] = 'application/json'
      ..headers['x-driver-key'] = driverKey
      ..body = jsonEncode(body);
    http.Response res;
    try {
      res = await _http.send(req).then(http.Response.fromStream).timeout(timeout);
    } on TimeoutException {
      throw RepeaterWatchException('Timed out talking to ${baseUrl.host}.');
    } on SocketException {
      throw const RepeaterWatchException('No connection to the internet.');
    } on http.ClientException {
      throw const RepeaterWatchException('No connection to the internet.');
    }
    Object? j;
    try {
      j = jsonDecode(res.body);
    } catch (_) {}
    if (res.statusCode != 200) {
      final msg = j is Map && j['error'] is String ? j['error'] as String : 'The server could not answer. Try again in a moment.';
      throw RepeaterWatchException(res.statusCode == 404 ? 'This server does not have repeater alerts yet.' : msg, status: res.statusCode);
    }
    if (j is! Map<String, dynamic>) throw const RepeaterWatchException('The server sent an unreadable answer.');
    return j;
  }

  /// Sends the phone's whole list. [env] is "sandbox" for debug builds on iPhone, else "production". [android]: this phone fetches
  /// its alerts itself.
  Future<WatchAnswer> put({
    required String driverKey,
    required String token,
    required String env,
    bool android = false,
    required int quietMin,
    required bool enabled,
    required List<({String key, String? label})> repeaters,
  }) async {
    final j = await _send('PUT', driverKey, {
      'token': token,
      if (android) 'platform': 'android',
      'env': env,
      'quietMin': quietMin,
      'enabled': enabled,
      'repeaters': [
        for (final r in repeaters.take(maxWatchedRepeaters)) {'key': r.key, if (r.label != null && r.label!.trim().isNotEmpty) 'label': r.label!.trim()},
      ],
    });
    final d = j['device'] is Map ? j['device'] as Map : const {};
    return WatchAnswer(
      quietMin: d['quietMin'] is num ? (d['quietMin'] as num).round() : quietMin,
      enabled: d['enabled'] is bool ? d['enabled'] as bool : enabled,
      repeaters: [for (final r in (j['repeaters'] is List ? j['repeaters'] as List : const [])) ?WatchedRepeater.tryParse(r)],
    );
  }

  /// Alerts off on this phone: the server forgets its token and list.
  Future<bool> remove({required String driverKey, required String token}) async =>
      (await _send('DELETE', driverKey, {'token': token}))['removed'] == true;

  void close() => _http.close();
}
