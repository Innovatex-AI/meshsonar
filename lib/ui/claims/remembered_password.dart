// The admin password this phone remembers for a repeater (the person chose "Remember on this phone" at its admin login), so claiming
// that repeater needs no typing. It stays in the phone's secure store and goes only to the radio, like a typed one.
import 'package:flutter/widgets.dart';

import '../../app/app_state.dart';
import '../radios/admin_launcher.dart' show adminVault;
import '../radios/rooms/room_bar.dart' show radioIdOf;

/// The remembered admin password of the repeater with [keyHex] for the connected radio, or null.
Future<String?> rememberedAdminPassword(AppState s, String keyHex) async {
  final self = s.radioSession?.selfPublicKey;
  if (self == null) return null;
  final v = adminVault()..radioId = radioIdOf(self);
  return v.recall(keyHex);
}

/// Fills a claim's password field with the remembered password, once a repeater, and empties it again for another repeater.
/// What the person types is never replaced.
class RememberedPassword {
  final TextEditingController field;
  RememberedPassword(this.field);
  String? _askedFor, _filled;

  /// The field holds the remembered password, not a typed one.
  bool get inUse => _filled != null && field.text == _filled;

  /// The password was used (or the person starts over): the field may be filled again for the same repeater.
  void again() => _askedFor = _filled = null;

  /// Shown under the field.
  String get helper => inUse ? 'Remembered on this phone. It never leaves this phone and your radio.' : 'Not saved. It never leaves this phone and your radio.';

  Future<void> follow(AppState s, String? keyHex, VoidCallback changed) async {
    final key = keyHex?.toLowerCase();
    if (key == _askedFor) return;
    if (inUse) field.clear();
    _filled = null;
    if (key == null || s.radioSession?.selfPublicKey == null) {
      _askedFor = null;
      return;
    }
    _askedFor = key;
    final pw = await rememberedAdminPassword(s, key);
    if (pw == null || pw.isEmpty || _askedFor != key || field.text.isNotEmpty) return;
    _filled = pw;
    field.text = pw;
    changed();
  }
}
