// Hidden senders in channels: a name the person chose to stop seeing. Channel frames carry the sender only as a name
// ("name: text"), so the block is by name, on every channel. A hidden sender's channel messages are dropped as they
// arrive (no chat row, no unread, no notification) through the channel text tap chain; what is already stored stays
// in the database but the conversation does not show it. Somebody blocked by key (PeopleStore) is hidden here too, as long as
// their name is theirs alone. Direct messages are blocked by key (Contact.blocked).
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'channel_text_tap.dart';
import 'store.dart';

class BlockedSenders extends ChangeNotifier implements ChannelTextTap {
  static const settingKey = 'blocked_senders';
  final ChatStore store;
  Set<String> _names = {};

  /// The name belongs to a person blocked by key (lib/chat/people.dart).
  final bool Function(String name)? alsoBlocked;

  BlockedSenders(this.store, {this.alsoBlocked}) {
    try {
      final raw = store.db.setting(settingKey);
      if (raw != null) _names = {for (final n in jsonDecode(raw) as List) if (n is String && n.isNotEmpty) n};
    } catch (_) {
      _names = {};
    }
  }

  Set<String> get names => Set.unmodifiable(_names);
  bool isBlocked(String? name) => name != null && (_names.contains(name) || (alsoBlocked?.call(name) ?? false));

  void setBlocked(String name, bool blocked) {
    final n = name.trim();
    if (n.isEmpty) return;
    final changed = blocked ? _names.add(n) : _names.remove(n);
    if (!changed) return;
    store.db.putSetting(settingKey, _names.isEmpty ? null : jsonEncode(_names.toList()..sort()));
    notifyListeners();
  }

  @override
  TapVerdict onChannelText(ChannelTextEvent e) => isBlocked(e.senderName) ? TapVerdict.consume : TapVerdict.pass;
}
