// One account on every device (lib/app/account_sync.dart): two phones and one pretend server that keeps the newest change, as ms_account_sync does.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meshsonar/app/account_sync.dart';
import 'package:meshsonar/core/account_sync_api.dart';
import 'package:meshsonar/core/v1/favourites_store.dart';

final k1 = 'a1' * 32, k2 = 'b2' * 32;

class Server {
  /// Driver key -> person.
  final Map<String, String> people = {};
  final Map<String, Map<String, Map<String, dynamic>>> rows = {};
  bool offline = false;
  int posts = 0;
  void Function()? during;

  http.Client get client => MockClient((r) async {
        if (offline) throw http.ClientException('offline');
        final person = people[r.headers['x-driver-key']]!;
        final mine = rows.putIfAbsent(person, () => {});
        if (r.method == 'POST') {
          posts++;
          for (final i in (jsonDecode(r.body)['items'] as List).cast<Map<String, dynamic>>()) {
            final id = '${i['kind']}:${i['id']}', old = mine[id];
            if (old == null || DateTime.parse(i['at'] as String).isAfter(DateTime.parse(old['at'] as String))) mine[id] = i;
          }
        }
        during?.call();
        during = null;
        return http.Response(
            jsonEncode({
              'person': person,
              'items': [for (final i in mine.values) if (i['removed'] != true) {...i, 'addedAt': i['at']}],
            }),
            200);
      });
}

class Phone {
  final Server server;
  String key;
  DateTime now = DateTime.utc(2026, 12, 27, 2);
  final Map<String, String> settings;
  bool enabled = true;
  late final NetworkFavouritesStore stars = NetworkFavouritesStore(clock: () => now);
  late final AccountSync sync;
  Phone(this.server, this.key, {File? file, this.settings = const {}}) {
    sync = AccountSync(
      file: file,
      stars: stars,
      baseUrl: () => Uri.parse('https://meshsonar.com'),
      driverKey: () => key,
      enabled: () => enabled,
      localSettings: () => applied ?? settings,
      applySettings: (m) async => applied = {...?applied, ...m},
      apiFactory: (b) => AccountSyncApi(b, client: server.client),
      clock: () => now,
      settle: const Duration(days: 1), // each test says when
    );
  }
  Map<String, String>? applied;
  Future<void> star(String id) => stars.toggleFavourite(FavouriteKind.node, id, name: 'Hill');
}

void main() {
  late Server server;
  late Phone a, b;
  setUp(() {
    server = Server()..people.addAll({'A': 'andy', 'B': 'andy'});
    a = Phone(server, 'A');
    b = Phone(server, 'B');
  });
  tearDown(() {
    a.sync.dispose();
    b.sync.dispose();
  });

  test('a star on one phone shows on the other, removed there it goes here too', () async {
    await a.star(k1);
    await a.sync.sync();
    await b.sync.sync();
    expect(b.stars.favouriteNodeKeys, {k1});
    expect(b.stars.favourites.single.name, 'Hill');
    b.now = b.now.add(const Duration(minutes: 5));
    await b.stars.removeFavourite(FavouriteKind.node, k1);
    await b.sync.sync();
    await a.sync.sync();
    expect(a.stars.favouriteNodeKeys, isEmpty);
    a.now = a.now.add(const Duration(minutes: 10));
    await a.star(k1); // and claimed or starred again on the first
    await a.sync.sync();
    await b.sync.sync();
    expect(b.stars.favouriteNodeKeys, {k1});
  });

  test('both phones had stars before: nothing is lost', () async {
    await a.star(k1);
    await b.star(k2);
    await a.sync.sync();
    await b.sync.sync();
    await a.sync.sync();
    expect(a.stars.favouriteNodeKeys, {k1, k2});
    expect(b.stars.favouriteNodeKeys, {k1, k2});
  });

  test('offline: the change stays, survives a restart and is sent later', () async {
    final dir = await Directory.systemTemp.createTemp('account_sync');
    addTearDown(() => dir.delete(recursive: true));
    final f = File('${dir.path}/account_sync.json');
    final p = Phone(server, 'A', file: f);
    await p.sync.sync();
    server.offline = true;
    await p.star(k1);
    await p.sync.sync();
    expect(p.sync.error, isNotNull);
    expect(p.stars.favouriteNodeKeys, {k1});
    await Future<void>.delayed(const Duration(milliseconds: 100));
    p.sync.dispose();
    server.offline = false;
    final q = Phone(server, 'A', file: f);
    await q.sync.sync();
    expect(q.sync.hasPending, isFalse);
    await b.sync.sync();
    expect(b.stars.favouriteNodeKeys, {k1});
    q.sync.dispose();
  });

  test('linking a phone: its own stars join the account', () async {
    server.people['B'] = 'nobody-yet';
    await a.star(k1);
    await a.sync.sync();
    await b.star(k2);
    await b.sync.sync();
    expect(b.stars.favouriteNodeKeys, {k2});
    server.people['B'] = 'andy';
    await b.sync.sync();
    expect(b.stars.favouriteNodeKeys, {k1, k2});
    await a.sync.sync();
    expect(a.stars.favouriteNodeKeys, {k1, k2});
  });

  test('a change made while the call runs is kept and sent next', () async {
    await a.star(k1);
    await a.sync.sync();
    server.during = () {
      a.now = a.now.add(const Duration(minutes: 1));
      a.star(k2);
    };
    await a.sync.sync();
    expect(a.stars.favouriteNodeKeys, {k1, k2});
    expect(a.sync.hasPending, isTrue);
    await a.sync.sync();
    await b.sync.sync();
    expect(b.stars.favouriteNodeKeys, {k1, k2});
  });

  test('choices: the account wins on a new phone, a later choice wins everywhere', () async {
    final c = Phone(server, 'A', settings: {settingUnits: 'metric'}), d = Phone(server, 'B', settings: {settingUnits: 'us', settingClock: '24'});
    await c.sync.sync();
    await d.sync.sync();
    expect(d.applied, {settingUnits: 'metric', settingClock: '24'});
    d.now = d.now.add(const Duration(minutes: 1));
    d.sync.recordSetting(settingUnits, 'us');
    await d.sync.sync();
    await c.sync.sync();
    expect(c.applied![settingUnits], 'us');
    d.sync.recordMute(k1, true);
    await d.sync.sync();
    await c.sync.sync();
    expect(c.sync.mutes, {k1});
    c.sync.dispose();
    d.sync.dispose();
  });

  test('no key or an older server: nothing is asked', () async {
    a.enabled = false;
    await a.star(k1);
    await a.sync.sync();
    expect(server.posts, 0);
    expect(a.stars.favouriteNodeKeys, {k1});
  });
}
