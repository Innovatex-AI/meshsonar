// CMD_HAS_CONNECTION (28): asks the companion radio whether it still holds a live login to a node, so the login sheet can be
// skipped ("Resumed session"). The frame is [28][32-byte node key]; the radio answers OK when a connection exists and
// ERR_NOT_FOUND when not (MyMesh.cpp CMD_HAS_CONNECTION). Kept out of protocol.dart / companion_link.dart (Chat WP12 owns them);
// the link method that sends it is wired later, so until then [AdminSessions] resume relies on this app run's own memory and
// the hardware check is on Andy's real-radio list (HANDOFF section 105).
import 'dart:typed_data';

import 'claim_radio.dart' show RemoteLogin;
import 'protocol.dart' show ErrCode, ErrFrame, Frame, OkFrame;

const int cmdHasConnection = 28;

Uint8List encodeHasConnection(List<int> pubKey32) {
  assert(pubKey32.length == 32);
  return Uint8List.fromList([cmdHasConnection, ...pubKey32]);
}

/// True = still connected; false = the radio does not hold a login; null = the answer could not be read.
bool? hasConnectionFromFrame(Frame f) {
  if (f is OkFrame) return true;
  if (f is ErrFrame && f.code == ErrCode.notFound) return false;
  return null;
}

/// Logins this app run made and did not log out of, by node key (64 hex), so reopening the node skips the sheet while the
/// radio still holds the connection. Holds no password.
class AdminSessions {
  static final Map<String, RemoteLogin> _live = {};

  /// The password each login was made with, in memory only: a path that stopped working is found again with a second login.
  static final Map<String, String> _passwords = {};
  static String? passwordOf(String keyHex) => _passwords[keyHex.toLowerCase()];
  static RemoteLogin? of(String keyHex) => _live[keyHex.toLowerCase()];

  /// When each login was answered, and through which radio (its public key). A claim uses a login that is still fresh.
  static final Map<String, ({DateTime at, String radioKey})> _made = {};

  /// The admin login made with [password] through the radio [radioKey] in the last hour and not logged out of, or null.
  static ({RemoteLogin login, DateTime at})? freshAdmin(String keyHex, {required String password, required String radioKey, required DateTime now}) {
    final k = keyHex.toLowerCase(), l = _live[k], m = _made[k];
    if (l == null || m == null || !l.isAdmin || m.radioKey != radioKey.toLowerCase() || _passwords[k] != password) return null;
    final age = now.difference(m.at);
    return age.isNegative || age > const Duration(hours: 1) ? null : (login: l, at: m.at);
  }

  static void set(String keyHex, RemoteLogin l, {String? password, DateTime? at, String? radioKey}) {
    _live[keyHex.toLowerCase()] = l;
    if (at != null && radioKey != null) {
      _made[keyHex.toLowerCase()] = (at: at, radioKey: radioKey.toLowerCase());
    } else {
      _made.remove(keyHex.toLowerCase());
    }
    if (password != null) _passwords[keyHex.toLowerCase()] = password;
  }

  static void drop(String keyHex) {
    _live.remove(keyHex.toLowerCase());
    _passwords.remove(keyHex.toLowerCase());
    _made.remove(keyHex.toLowerCase());
  }

  static void clear() {
    _live.clear();
    _passwords.clear();
    _made.clear();
  }
}
