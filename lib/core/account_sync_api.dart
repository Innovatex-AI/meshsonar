// One account on every device: stars, muted repeaters and a few choices that belong to the person, not to this phone. Pure Dart.
//
// Wire contract (server: meshcore-insights migration 0300, src/lib/platform/account-sync.ts; capability `accountSync`), with `x-driver-key`:
//   GET  /api/cmh/account-sync                     -> {person, items: [{kind, id, name, region, value, addedAt}]}
//   POST /api/cmh/account-sync {items: [change]}   -> the same, after storing the changes. The newest change wins, whichever device made it.
// Radio things (contacts, channels, messages, a radio's settings, admin passwords) are never sent here.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// The kinds the app reads and writes. The website also keeps `region` and `channel` stars; the app leaves those as they are.
enum AccountKind { node, observer, mute, setting }

class AccountItem {
  final AccountKind kind;

  /// Node and mute: the 64-hex key. Observer: its id. Setting: `units`, `clock`, `refresh` or `alertQuietMin`.
  final String id;
  final String? name, region, value;
  final DateTime addedAt;
  const AccountItem({required this.kind, required this.id, this.name, this.region, this.value, required this.addedAt});

  static AccountItem? tryParse(Object? j) {
    if (j is! Map || j['id'] is! String) return null;
    final kind = AccountKind.values.where((k) => k.name == j['kind']).firstOrNull;
    if (kind == null) return null;
    String? s(Object? v) => v is String && v.isNotEmpty ? v : null;
    return AccountItem(
      kind: kind,
      id: j['id'] as String,
      name: s(j['name']),
      region: s(j['region']),
      value: s(j['value']),
      addedAt: DateTime.tryParse('${j['addedAt']}')?.toUtc() ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }
}

/// One change made on this phone, with the time it was made.
class AccountChange {
  final AccountKind kind;
  final String id;
  final String? name, region, value;
  final DateTime at;
  final bool removed;
  const AccountChange({required this.kind, required this.id, this.name, this.region, this.value, required this.at, this.removed = false});

  String get key => '${kind.name}:$id';

  Map<String, dynamic> toJson() => {
        'kind': kind.name,
        'id': id,
        'name': ?name,
        'region': ?region,
        'value': ?value,
        'at': at.toUtc().toIso8601String(),
        if (removed) 'removed': true,
      };

  static AccountChange? tryParse(Object? j) {
    final i = AccountItem.tryParse(j);
    final at = j is Map ? DateTime.tryParse('${j['at']}')?.toUtc() : null;
    if (i == null || at == null) return null;
    return AccountChange(kind: i.kind, id: i.id, name: i.name, region: i.region, value: i.value, at: at, removed: (j as Map)['removed'] == true);
  }
}

class AccountAnswer {
  /// The person this phone's key belongs to. Another one than before = the phone was linked to an account.
  final String person;
  final List<AccountItem> items;
  const AccountAnswer({required this.person, required this.items});
}

class AccountSyncException implements Exception {
  final String message;
  final int? status;
  const AccountSyncException(this.message, {this.status});
  @override
  String toString() => message;
}

/// The server takes at most this many changes in one call.
const int maxAccountChanges = 500;

class AccountSyncApi {
  final Uri baseUrl;
  final http.Client _http;
  final Duration timeout;
  AccountSyncApi(this.baseUrl, {http.Client? client, this.timeout = const Duration(seconds: 20)}) : _http = client ?? http.Client();

  Uri get endpoint {
    var path = baseUrl.path;
    while (path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    return baseUrl.replace(path: '$path/api/cmh/account-sync', query: null, fragment: null);
  }

  /// Sends [changes] (none = only reads) and returns the whole current list.
  Future<AccountAnswer> sync(String driverKey, List<AccountChange> changes) async {
    final req = http.Request(changes.isEmpty ? 'GET' : 'POST', endpoint)
      ..headers['accept'] = 'application/json'
      ..headers['x-driver-key'] = driverKey;
    if (changes.isNotEmpty) {
      req.headers['content-type'] = 'application/json';
      req.body = jsonEncode({'items': [for (final c in changes.take(maxAccountChanges)) c.toJson()]});
    }
    http.Response res;
    try {
      res = await _http.send(req).then(http.Response.fromStream).timeout(timeout);
    } on TimeoutException {
      throw AccountSyncException('Timed out talking to ${baseUrl.host}.');
    } on SocketException {
      throw const AccountSyncException('No connection to the internet.');
    } on http.ClientException {
      throw const AccountSyncException('No connection to the internet.');
    }
    Object? j;
    try {
      j = jsonDecode(utf8.decode(res.bodyBytes));
    } catch (_) {}
    if (res.statusCode != 200) {
      throw AccountSyncException(j is Map && j['error'] is String ? j['error'] as String : 'The server could not answer.', status: res.statusCode);
    }
    if (j is! Map || j['person'] is! String || j['items'] is! List) throw const AccountSyncException('The server sent an unreadable answer.');
    return AccountAnswer(person: j['person'] as String, items: [for (final i in j['items'] as List) ?AccountItem.tryParse(i)]);
  }

  void close() => _http.close();
}
