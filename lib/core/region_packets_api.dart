// Read-only client for the website's per-region packet feed (`region-packets`, public GET, region host only).
// Pure Dart. Contract: meshcore-insights `src/lib/region/types.ts` (PacketRow / PacketPage / Sourced).
// The live view is polled (not SSE): the server caches this read for 15 s, so polling every 10 s is cheap.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'etag_client.dart';

/// Server data-availability state (`Sourced.state`).
enum SourcedState { ready, partial, pending, unavailable, stale }

class PacketsStatus {
  final SourcedState state;
  final String? reason;
  const PacketsStatus(this.state, this.reason);

  factory PacketsStatus.fromJson(Object? j) {
    if (j is! Map) return const PacketsStatus(SourcedState.ready, null);
    final s = SourcedState.values.where((e) => e.name == j['state']).firstOrNull ?? SourcedState.unavailable;
    return PacketsStatus(s, j['reason'] is String ? j['reason'] as String : null);
  }
}

class PacketRow {
  final String hash;
  final int type;
  final int route;
  final DateTime firstAt;
  final int observers;
  final int minHops;
  final double? bestSnrDb;
  final String? originName;

  /// Bytes per hop hash. The list endpoint does not send it today; read when a server version adds `hashSize`.
  final int? hashSize;
  const PacketRow({
    required this.hash,
    required this.type,
    required this.route,
    required this.firstAt,
    required this.observers,
    required this.minHops,
    this.bestSnrDb,
    this.originName,
    this.hashSize,
  });

  /// Null when the row is unusable (no hash or time); the caller skips it.
  static PacketRow? tryParse(Object? j) {
    if (j is! Map) return null;
    final hash = j['hash'];
    final at = j['firstAt'] is String ? DateTime.tryParse(j['firstAt'] as String) : null;
    if (hash is! String || hash.isEmpty || at == null) return null;
    int i(Object? v, int d) => v is num ? v.toInt() : d;
    return PacketRow(
      hash: hash,
      type: i(j['type'], -1),
      route: i(j['route'], -1),
      firstAt: at.toUtc(),
      observers: i(j['observers'], 0),
      minHops: i(j['minHops'], 0),
      bestSnrDb: j['bestSnrDb'] is num ? (j['bestSnrDb'] as num).toDouble() : null,
      originName: j['originName'] is String && (j['originName'] as String).isNotEmpty ? j['originName'] as String : null,
      hashSize: j['hashSize'] is num ? (j['hashSize'] as num).toInt() : null,
    );
  }
}

class PacketPage {
  final PacketsStatus status;
  final List<PacketRow> rows;
  final String? nextCursor;

  /// Set when this is the copy stored on the phone, served because the network failed: when it was fetched.
  final DateTime? offlineAsOf;
  const PacketPage({required this.status, required this.rows, this.nextCursor, this.offlineAsOf});

  factory PacketPage.fromJson(Map<String, dynamic> j, {DateTime? offlineAsOf}) {
    final rows = <PacketRow>[];
    final raw = j['rows'];
    if (raw is List) {
      for (final r in raw) {
        final p = PacketRow.tryParse(r);
        if (p != null) rows.add(p);
      }
    }
    return PacketPage(
      status: PacketsStatus.fromJson(j['status']),
      rows: rows,
      nextCursor: j['nextCursor'] is String ? j['nextCursor'] as String : null,
      offlineAsOf: offlineAsOf,
    );
  }
}

/// A failed read. [busy] = the server (or its rate limit) asked us to back off: keep what is on screen and retry.
class PacketsException implements Exception {
  final String message;
  final int? status;
  final bool busy;

  /// True when the server could not be reached at all (no connection, DNS, TLS, timeout), not an error answer.
  final bool offline;
  const PacketsException(this.message, {this.status, this.busy = false, this.offline = false});
  @override
  String toString() => message;
}

abstract class RegionPacketsApi {
  /// [route]: 0 transport flood, 1 flood, 2 direct, 3 transport direct; null = any. [type]: 0-15 or null.
  Future<PacketPage> packets({int limit = 50, int? route, int? type, String? cursor});
}

class HttpRegionPacketsApi implements RegionPacketsApi {
  final Uri baseUrl;
  final http.Client _http;
  final Duration timeout;
  HttpRegionPacketsApi(this.baseUrl, {http.Client? client, this.timeout = const Duration(seconds: 20)})
      : _http = client ?? newRegionWireClient();

  Uri endpoint(Map<String, String> query) {
    var path = baseUrl.path;
    while (path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    return baseUrl.replace(path: '$path/api/cmh/region-packets', queryParameters: query.isEmpty ? null : query, fragment: null);
  }

  @override
  Future<PacketPage> packets({int limit = 50, int? route, int? type, String? cursor}) async {
    final q = <String, String>{
      'limit': '${limit.clamp(1, 200)}',
      if (route != null) 'route': '$route',
      if (type != null) 'type': '$type',
      'cursor': ?cursor,
    };
    http.Response res;
    try {
      res = await _http.get(endpoint(q), headers: {'accept': 'application/json'}).timeout(timeout);
    } on TimeoutException {
      throw PacketsException('The server took too long to answer.', offline: true);
    } on SocketException {
      throw const PacketsException('No connection to the server.', offline: true);
    } on http.ClientException {
      throw const PacketsException('No connection to the server.', offline: true);
    } on HandshakeException {
      throw const PacketsException('The secure connection to the server failed.', offline: true);
    }
    Object? body;
    try {
      body = res.body.isEmpty ? null : jsonDecode(res.body);
    } catch (_) {
      body = null;
    }
    if (res.statusCode != 200) {
      final err = body is Map && body['error'] is String ? body['error'] as String : null;
      final busy = res.statusCode == 429 || res.statusCode == 503 || res.statusCode == 502 || res.statusCode == 504;
      throw PacketsException(err ?? 'The server answered with an error (${res.statusCode}).', status: res.statusCode, busy: busy);
    }
    if (body is! Map) throw PacketsException('The server sent something unreadable.', status: res.statusCode);
    return PacketPage.fromJson(body.cast<String, dynamic>(), offlineAsOf: offlineAsOfOf(res));
  }
}
