// Which rooms are logged in, on which radio and which connection (messaging plan r2, 4.7; fixes F2c and F2d).
//
// As MeshCore One (RemoteNodeService): a room login belongs to one radio and one link. When the link drops or another radio
// connects, every room is logged out here; when the link to the same radio comes back, the rooms that were logged in are
// logged in again with the saved password ([relogin], set by the app wiring). A post that arrives from a room marks it
// logged in again (PersistenceStore+RoomReceive). While a room is on screen a keep-alive goes every 90 seconds; two
// misses in a row mark it logged out (KeepAliveRetryPolicy).
import 'package:flutter/foundation.dart';

import '../radio/claim_radio.dart' show RemoteLogin;

class RoomSessions extends ChangeNotifier {
  RoomSessions();

  /// The app's one instance.
  static final RoomSessions instance = RoomSessions();

  Object? _session;
  String? _radioId;

  /// Logged in on the current link, by room key (64 hex, lower case).
  final Map<String, RemoteLogin> _now = {};

  /// The last login of each room on each radio during this app run (radio id + room key), for logging in again after the
  /// link returns and for a post that arrives.
  final Map<String, RemoteLogin> _known = {};

  /// Logs [keys] in again on the radio that just came back; set by the app wiring. Returns nothing; each success calls
  /// [set].
  Future<void> Function(Object session, List<String> keys)? relogin;

  String _k(String key) => key.toLowerCase();
  String _rk(String key) => '${_radioId ?? ''}|${_k(key)}';

  /// The login of room [key] on the current link, or null when it is not logged in.
  RemoteLogin? of(String key) => _now[_k(key)];
  bool isLoggedIn(String key) => _now.containsKey(_k(key));

  /// Logged in and allowed to post (member or admin).
  bool canPost(String key) => _now[_k(key)]?.canPost ?? false;

  /// "Admin", "Member" or "Guest" when logged in; null otherwise (the thread's subtitle).
  String? level(String key) {
    final l = _now[_k(key)];
    if (l == null) return null;
    return l.isAdmin ? 'Admin' : (l.canPost ? 'Member' : 'Guest');
  }

  /// A login succeeded on the current link.
  void set(String key, RemoteLogin login) {
    _now[_k(key)] = login;
    _known[_rk(key)] = login;
    notifyListeners();
  }

  /// The room stopped answering (two keep-alive misses) or the person logged out.
  void loggedOut(String key) {
    if (_now.remove(_k(key)) != null) notifyListeners();
  }

  /// A post from room [key] arrived: it is logged in on this link (with its last known level, else as a guest).
  void postArrived(String key) {
    if (_now.containsKey(_k(key))) return;
    _now[_k(key)] = _known[_rk(key)] ?? const RemoteLogin(isAdmin: false);
    notifyListeners();
  }

  /// The radio link changed: [session] is the new link (null = none), [radioId] the radio it belongs to. Every room is
  /// logged out; when a link to a radio comes up, the rooms logged in on that radio earlier in this run are handed to
  /// [relogin]. Returns those keys.
  List<String> onSession(Object? session, String? radioId) {
    // No link: every room is logged out (also before the first link of this run).
    if (identical(session, _session) && radioId == _radioId && session != null) return const [];
    final hadAny = _now.isNotEmpty;
    _now.clear();
    _session = session;
    _radioId = radioId;
    final again = session == null || radioId == null
        ? const <String>[]
        : [for (final k in _known.keys) if (k.startsWith('$radioId|')) k.substring(radioId.length + 1)];
    if (hadAny) notifyListeners();
    final r = relogin;
    if (session != null && again.isNotEmpty && r != null) r(session, again);
    return again;
  }

  /// Forgets everything (tests, a chat wipe).
  @visibleForTesting
  void reset() {
    _now.clear();
    _known.clear();
    _session = null;
    _radioId = null;
    relogin = null;
    notifyListeners();
  }
}
