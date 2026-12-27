// Keeps this phone and the account the same (Andy, Dec 26 2026: "if a user has 3 devices like me, they dont want to setup shit 3 times"): starred repeaters
// and observers, muted repeaters, and the units, clock and alert quiet time.
//
// The phone keeps its own copy (the stars file, the alerts file, Settings), so everything works offline and without an account. This class remembers
// what was changed here and not sent yet (account_sync.json), sends it, and puts the answer in place. The newest change wins, whichever device made it.
//
//   * First sync, or the key now belongs to another person (the phone was just linked): the whole list of this phone is sent once, so nothing it had is
//     lost. Choices go with a time of zero there: what the account already has wins.
//   * A change made while a call runs is laid over the answer and sent in the next round.
//   * Nothing is sent without a key and a server that has `accountSync`.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/account_sync_api.dart';
import '../core/v1/favourites_store.dart';

/// Ids of the choices kept on the account.
const String settingUnits = 'units', settingClock = 'clock', settingRefresh = 'refresh', settingAlertQuiet = 'alertQuietMin';

class AccountSync extends ChangeNotifier {
  final File? file;
  final NetworkFavouritesStore stars;
  final Uri Function() baseUrl;
  final String? Function() driverKey;
  final bool Function() enabled;
  final DateTime Function() clock;
  final AccountSyncApi Function(Uri base) apiFactory;

  /// The choices this phone has now, for the first sync: only the ones that are not the default.
  final Map<String, String> Function() localSettings;

  /// Puts a choice from the account in place on this phone.
  final Future<void> Function(Map<String, String> settings) applySettings;

  /// How long a change waits for the next one before it is sent.
  final Duration settle;

  AccountSync({
    this.file,
    required this.stars,
    required this.baseUrl,
    required this.driverKey,
    required this.enabled,
    required this.localSettings,
    required this.applySettings,
    AccountSyncApi Function(Uri base)? apiFactory,
    this.clock = DateTime.now,
    this.settle = const Duration(milliseconds: 800),
  }) : apiFactory = apiFactory ?? AccountSyncApi.new {
    stars.onChange = (f, on) => record(AccountChange(
        kind: f.kind == FavouriteKind.node ? AccountKind.node : AccountKind.observer, id: f.id, name: f.name, region: f.region, at: clock().toUtc(), removed: !on));
  }

  static final DateTime _zero = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

  String? _person;
  final Map<String, AccountChange> _pending = {};
  Set<String> _mutes = {};
  Map<String, String> _settings = {};
  bool _loaded = false;
  Future<void>? _loading, _running;
  bool _again = false, _disposed = false;
  Timer? _timer;
  DateTime? _syncedAt;
  String? _error;

  /// The last answer reached this phone at this time (this run of the app); null = not yet.
  DateTime? get syncedAt => _syncedAt;
  String? get error => _error;
  bool get hasPending => _pending.isNotEmpty;

  /// Known from the account at least once (kept over restarts).
  bool get known => _person != null;

  /// Repeaters muted on the account, and its quiet time in minutes; read by the alerts (lib/app/my_repeater_alerts.dart).
  Set<String> get mutes => Set.unmodifiable(_mutes);
  int? get alertQuietMin => int.tryParse(_settings[settingAlertQuiet] ?? '');

  Future<void> load() => _loading ??= _read();

  Future<void> _read() async {
    try {
      final f = file;
      if (f != null && await f.exists()) {
        final j = jsonDecode(await f.readAsString());
        if (j is Map) {
          _person = j['person'] is String ? j['person'] as String : null;
          for (final p in j['pending'] is List ? j['pending'] as List : const []) {
            final c = AccountChange.tryParse(p);
            if (c != null) _pending.putIfAbsent(c.key, () => c); // one recorded while the file was read is newer
          }
          _mutes = {for (final m in j['mutes'] is List ? j['mutes'] as List : const []) if (m is String) m, ..._mutes};
          _settings = {if (j['settings'] is Map) for (final e in (j['settings'] as Map).entries) '${e.key}': '${e.value}', ..._settings};
        }
      }
    } catch (_) {/* a broken file starts over: the next sync sends this phone's whole list */}
    _loaded = true;
  }

  int _saveSeq = 0;
  Future<void> _save() async {
    final f = file;
    if (f == null) return;
    final seq = ++_saveSeq;
    try {
      await f.parent.create(recursive: true);
      final tmp = File('${f.path}.$seq.tmp');
      await tmp.writeAsString(
          jsonEncode({
            'person': ?_person,
            'pending': [for (final c in _pending.values) c.toJson()],
            'mutes': [..._mutes]..sort(),
            'settings': _settings,
          }),
          flush: true);
      if (seq == _saveSeq) {
        await tmp.rename(f.path);
      } else {
        await tmp.delete();
      }
    } catch (_) {}
  }

  /// Notes a change made on this phone and sends it soon.
  void record(AccountChange c) {
    _pending[c.key] = c;
    _overlay(c);
    unawaited(load().then((_) => _save()));
    if (!enabled()) return; // sent with the first sync that can run
    _timer?.cancel();
    _timer = Timer(settle, () => unawaited(sync()));
  }

  /// What this phone had before anything was kept on the account; goes up with the first sync.
  void adopt({required Set<String> mutes, required Map<String, String> settings}) {
    _mutes = {..._mutes, ...mutes};
    _settings = {...settings, ..._settings};
  }

  void recordMute(String key, bool muted) => record(AccountChange(kind: AccountKind.mute, id: key.toLowerCase(), at: clock().toUtc(), removed: !muted));

  void recordSetting(String id, String value) => record(AccountChange(kind: AccountKind.setting, id: id, value: value, at: clock().toUtc()));

  void _overlay(AccountChange c) {
    if (c.kind == AccountKind.mute) _mutes = {for (final m in _mutes) if (m != c.id) m, if (!c.removed) c.id};
    if (c.kind == AccountKind.setting && c.value != null) _settings = {..._settings, c.id: c.value!};
  }

  List<AccountChange> _everything() {
    final all = <String, AccountChange>{};
    void put(AccountChange c) => all[c.key] = c;
    for (final f in stars.favourites) {
      put(AccountChange(kind: f.kind == FavouriteKind.node ? AccountKind.node : AccountKind.observer, id: f.id, name: f.name, region: f.region, at: f.addedAt));
    }
    for (final m in _mutes) {
      put(AccountChange(kind: AccountKind.mute, id: m, at: _zero));
    }
    for (final e in {..._settings, ...localSettings()}.entries) {
      put(AccountChange(kind: AccountKind.setting, id: e.key, value: e.value, at: _zero));
    }
    all.addAll(_pending);
    return all.values.toList();
  }

  /// Sends what is waiting and takes over the account's list. Never throws; the reason of a failure is in [error] and the changes stay.
  Future<void> sync() {
    if (_running != null) {
      _again = true;
      return _running!;
    }
    return _running = () async {
      do {
        _again = false;
        await _pass();
      } while (_again && !_disposed);
    }()
        .whenComplete(() => _running = null);
  }

  Future<void> _pass() async {
    await load();
    await stars.load();
    final key = driverKey();
    if (_disposed || !enabled() || key == null || key.isEmpty) return;
    _timer?.cancel();
    final api = apiFactory(baseUrl());
    try {
      var sent = _person == null ? _everything() : _pending.values.toList();
      var a = await _send(api, key, sent);
      if (_person != null && a.person != _person) {
        sent = _everything();
        a = await _send(api, key, sent);
      }
      if (_disposed || driverKey() != key) return;
      _person = a.person;
      for (final c in sent) {
        if (identical(_pending[c.key], c)) _pending.remove(c.key);
      }
      await _apply(a.items);
      _syncedAt = clock().toUtc();
      _error = null;
    } on AccountSyncException catch (e) {
      _error = e.message;
    } catch (e) {
      _error = '$e';
    } finally {
      api.close();
    }
    if (!_disposed) notifyListeners();
  }

  Future<AccountAnswer> _send(AccountSyncApi api, String key, List<AccountChange> changes) async {
    var a = await api.sync(key, changes.take(maxAccountChanges).toList());
    for (var i = maxAccountChanges; i < changes.length; i += maxAccountChanges) {
      a = await api.sync(key, changes.skip(i).take(maxAccountChanges).toList());
    }
    return a;
  }

  Future<void> _apply(List<AccountItem> items) async {
    final waiting = Map.of(_pending); // changed here while the call ran: they stay on top of the answer
    bool free(AccountKind k, String id) => !waiting.containsKey('${k.name}:$id');
    FavouriteKind star(AccountKind k) => k == AccountKind.node ? FavouriteKind.node : FavouriteKind.observer;
    await stars.replaceAll([
      for (final f in stars.favourites)
        if (!free(f.kind == FavouriteKind.node ? AccountKind.node : AccountKind.observer, f.id)) f,
      for (final i in items)
        if ((i.kind == AccountKind.node || i.kind == AccountKind.observer) && free(i.kind, i.id))
          FavouriteRef(kind: star(i.kind), id: i.id, name: i.name, region: i.region, addedAt: i.addedAt),
    ]);
    _mutes = {
      for (final i in items) if (i.kind == AccountKind.mute && free(i.kind, i.id)) i.id,
      for (final c in waiting.values) if (c.kind == AccountKind.mute && !c.removed) c.id,
    };
    final fromAccount = {for (final i in items) if (i.kind == AccountKind.setting && i.value != null && free(i.kind, i.id)) i.id: i.value!};
    _settings = {
      ...fromAccount,
      for (final c in waiting.values) if (c.kind == AccountKind.setting && c.value != null) c.id: c.value!,
    };
    await _save();
    await applySettings(fromAccount);
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }

  @visibleForTesting
  bool get loaded => _loaded;
}
