// My repeaters alerts (app 1.0): the switch, the quiet time, the repeaters muted one by one, and the sync with the server that
// watches them (lib/core/repeater_watch_api.dart). Kept in my_repeater_alerts.json next to the UI preferences.
//
// The server gets the whole list each time: every repeater shown in My repeaters (starred or claimed) except the muted ones,
// with the owner's name for the alert text. Turning alerts off deletes this phone's token and list on the server.
// iPhone: Apple push. Android: the phone fetches its alerts itself (lib/platform/push_channel.dart).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/repeater_watch_api.dart';
import '../platform/push_channel.dart';

typedef WatchEntry = ({String key, String? label});

class MyRepeaterAlerts extends ChangeNotifier {
  final File? file;
  final Uri Function() baseUrl;
  final String? Function() driverKey;
  final Future<PushToken?> Function() registerPush;
  final RepeaterWatchApi Function(Uri base) apiFactory;
  final bool Function() pushSupported;

  /// Android: this phone fetches its alerts itself. [watch] starts it (null stops it) once the server has the list.
  final bool Function() fetches;
  final Future<void> Function(Uri? url) watch;
  /// The phone's notification permission word ([PushChannel.status]): tells "refused" from "Apple did not answer".
  final Future<String> Function() pushStatus;

  /// Told of a mute or a quiet time chosen on this phone (not of [takeAccount]): both are kept on the account (lib/app/account_sync.dart).
  void Function(String key, bool muted)? onMuted;
  void Function(int min)? onQuietMin;

  /// Gets a driver key when the phone has none yet (AppState.ensureKey); true when there is one.
  final Future<bool> Function() ensureKey;

  MyRepeaterAlerts({
    this.file,
    required this.baseUrl,
    required this.driverKey,
    Future<PushToken?> Function()? registerPush,
    RepeaterWatchApi Function(Uri base)? apiFactory,
    bool Function()? pushSupported,
    bool Function()? fetches,
    Future<void> Function(Uri? url)? watch,
    Future<String> Function()? pushStatus,
    Future<bool> Function()? ensureKey,
  })  : registerPush = registerPush ?? PushChannel.instance.register,
        apiFactory = apiFactory ?? ((b) => RepeaterWatchApi(b)),
        pushSupported = pushSupported ?? (() => PushChannel.instance.supported),
        fetches = fetches ?? (() => PushChannel.instance.fetches),
        watch = watch ?? PushChannel.instance.watch,
        pushStatus = pushStatus ?? PushChannel.instance.status,
        ensureKey = ensureKey ?? (() async => true);

  bool _loaded = false;
  bool _enabled = false;
  int _quietMin = quietDefaultMin;
  final Set<String> _muted = {};
  List<WatchEntry> _list = const [];
  String? _token, _env;
  bool _busy = false;
  String? _error;
  DateTime? _syncedAt;
  Map<String, WatchedRepeater> _watched = const {};

  bool get enabled => _enabled;
  int get quietMin => _quietMin;
  bool get busy => _busy;
  String? get error => _error;
  DateTime? get syncedAt => _syncedAt;
  bool get supported => pushSupported();
  Set<String> get muted => Set.unmodifiable(_muted);
  bool isMuted(String key) => _muted.contains(key.toLowerCase());
  bool watches(String key) => _enabled && !isMuted(key);

  /// What the server last said about [key] on this phone (state, last heard, quiet time), when alerts are on.
  WatchedRepeater? watched(String key) => _watched[key.toLowerCase()];

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final f = file;
    if (f == null || !await f.exists()) return;
    try {
      final j = jsonDecode(await f.readAsString());
      if (j is! Map) return;
      _enabled = j['enabled'] == true;
      final q = j['quietMin'];
      if (q is int && quietChoicesMin.contains(q)) _quietMin = q;
      _muted
        ..clear()
        ..addAll([for (final m in (j['muted'] is List ? j['muted'] as List : const [])) if (m is String) m]);
      _list = [
        for (final e in (j['list'] is List ? j['list'] as List : const []))
          if (e is Map && e['key'] is String) (key: e['key'] as String, label: e['label'] is String ? e['label'] as String : null),
      ];
      _token = j['token'] is String ? j['token'] as String : null;
      _env = j['env'] is String ? j['env'] as String : null;
      notifyListeners();
    } catch (_) {/* a broken file starts over */}
  }

  int _saveSeq = 0;

  /// Each save lands whole: it is written beside the file, then renamed over it, so a read after a restart never sees a
  /// half-written file. When saves overlap, only the newest one is renamed in (an older one finishing late is dropped).
  Future<void> _save() => _write(++_saveSeq);

  Future<void> _write(int seq) async {
    final f = file;
    if (f == null) return;
    try {
      await f.parent.create(recursive: true);
      final tmp = File('${f.path}.$seq.tmp');
      await tmp.writeAsString(jsonEncode({
        'enabled': _enabled,
        'quietMin': _quietMin,
        'muted': [..._muted]..sort(),
        'list': [for (final e in _list) {'key': e.key, 'label': ?e.label}],
        'token': ?_token,
        'env': ?_env,
      }), flush: true);
      if (seq == _saveSeq) {
        await tmp.rename(f.path);
      } else {
        await tmp.delete();
      }
    } catch (_) {}
  }

  List<WatchEntry> get _sendList => [for (final e in _list) if (!_muted.contains(e.key)) e];

  /// The repeaters My repeaters shows now. Sends them when alerts are on and the list changed.
  Future<void> setList(List<WatchEntry> list) async {
    await load();
    final clean = <WatchEntry>[
      for (final e in {for (final x in list) x.key.toLowerCase(): x}.entries) (key: e.key, label: e.value.label),
    ]..sort((a, b) => a.key.compareTo(b.key));
    final same = clean.length == _list.length && [for (var i = 0; i < clean.length; i++) clean[i] == _list[i]].every((x) => x);
    _list = clean;
    if (!same) {
      await _save();
      if (_enabled) await sync();
    }
  }

  /// Adds one repeater to the list (from its page) without waiting for My repeaters to load.
  Future<void> addToList(WatchEntry e) async {
    await load();
    final k = e.key.toLowerCase();
    if (_list.any((x) => x.key == k)) return;
    await setList([..._list, (key: k, label: e.label)]);
  }

  /// Takes one repeater off the list, at once: with the last one gone My repeaters has nothing to load, so nothing else would tell the server.
  Future<void> removeFromList(String key) async {
    await load();
    final k = key.toLowerCase();
    if (_muted.remove(k)) onMuted?.call(k, false);
    if (_list.any((x) => x.key == k)) await setList([for (final x in _list) if (x.key != k) x]);
  }

  /// Turns alerts on (asks for permission and this phone's token, then sends the list) or off (the server forgets this phone).
  /// Returns false with [error] set when it could not.
  Future<bool> setEnabled(bool on) async {
    await load();
    if (on == _enabled && _error == null) return true;
    if (!on) {
      _enabled = false;
      _watched = const {};
      notifyListeners();
      await _save();
      await watch(null);
      final key = driverKey(), tok = _token;
      if (key != null && key.isNotEmpty && tok != null) {
        final api = apiFactory(baseUrl());
        try {
          await api.remove(driverKey: key, token: tok);
        } catch (_) {/* the server drops a phone that is gone anyway */} finally {
          api.close();
        }
      }
      return true;
    }
    _enabled = true;
    final ok = await sync();
    if (!ok) _enabled = false;
    notifyListeners();
    await _save();
    return ok;
  }

  Future<void> setQuietMin(int min) async {
    if (!quietChoicesMin.contains(min) || min == _quietMin) return;
    _quietMin = min;
    onQuietMin?.call(min);
    notifyListeners();
    await _save();
    if (_enabled) await sync();
  }

  /// The account's mutes and quiet time, chosen on any device.
  Future<void> takeAccount(Set<String> mutes, int? quietMin) async {
    await load();
    final quiet = quietMin != null && quietChoicesMin.contains(quietMin) ? quietMin : _quietMin;
    if (setEquals(mutes, _muted) && quiet == _quietMin) return;
    _muted
      ..clear()
      ..addAll(mutes);
    _quietMin = quiet;
    notifyListeners();
    await _save();
    if (_enabled) await sync();
  }

  /// Follows the account while My repeaters is closed: a repeater that is no longer starred or claimed ([keep]) leaves the list, one claimed on
  /// another device ([claimed]) joins it.
  Future<void> follow({required Set<String> keep, required List<WatchEntry> claimed}) async {
    await load();
    final have = {for (final e in _list) e.key};
    await setList([
      for (final e in _list) if (keep.contains(e.key)) e,
      for (final e in claimed) if (!have.contains(e.key.toLowerCase())) e,
    ]);
  }

  Future<void> setMuted(String key, bool muted) async {
    final k = key.toLowerCase();
    if (muted ? !_muted.add(k) : !_muted.remove(k)) return;
    onMuted?.call(k, muted);
    notifyListeners();
    await _save();
    if (_enabled) await sync();
  }

  /// Sends the list to the server (registering for push first when needed). True when the server has it.
  Future<bool> sync() async {
    if (!supported) {
      _error = 'Repeater alerts need the iPhone or Android app.';
      notifyListeners();
      return false;
    }
    await ensureKey();
    final key = driverKey();
    if (key == null || key.isEmpty) {
      _error = 'Alerts need this phone\'s MeshSonar key, and it could not get one. Check the connection and try again.';
      notifyListeners();
      return false;
    }
    _busy = true;
    _error = null;
    notifyListeners();
    final api = apiFactory(baseUrl());
    try {
      final t = await registerPush();
      if (t == null) {
        final st = await pushStatus();
        _error = st == 'authorized' || st == 'provisional'
            ? 'This phone could not register for alerts. Check the connection and try again.'
            : 'Notifications are off for MeshSonar. Turn them on in the phone\'s settings, then try again.';
        return false;
      }
      _token = t.token;
      _env = t.env;
      final a = await api.put(driverKey: key, token: t.token, env: t.env, android: fetches(), quietMin: _quietMin, enabled: true, repeaters: _sendList);
      _watched = {for (final r in a.repeaters) r.key: r};
      _syncedAt = DateTime.now().toUtc();
      await watch(api.endpoint);
      return true;
    } on RepeaterWatchException catch (e) {
      _error = e.message;
      return false;
    } catch (_) {
      _error = 'Could not reach MeshSonar. Try again in a moment.';
      return false;
    } finally {
      api.close();
      _busy = false;
      notifyListeners();
      unawaited(_save()); // queued behind any other save; screens never wait on the disk
    }
  }
}
