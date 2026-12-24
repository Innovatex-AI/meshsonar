// What the app put on a radio for its own use and has to take off again: the repeater contact a repeater check needs on
// older firmware (repeater_probe.dart), and the wardrive channel a drive added (CompanionLink.ensureChannel).
//
// Written down BEFORE the radio is changed and forgotten only when the radio is clean again, so a crash, a flat battery or a
// lost link in between is put right at the next connect to that radio. No keys of any channel are stored: the channel's
// key follows from its name.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'companion_link.dart';
import 'crypto.dart' show fromHex, wellKnownChannelSecret;
import 'protocol.dart';

class RadioLeftovers {
  /// Null = memory only (tests, or a build without storage).
  final File? file;
  RadioLeftovers([this.file]) {
    try {
      final f = file;
      if (f == null || !f.existsSync()) return;
      final j = jsonDecode(f.readAsStringSync());
      if (j is! Map<String, dynamic>) return;
      for (final e in j.entries) {
        final v = e.value;
        if (v is! Map<String, dynamic>) continue;
        final channel = v['channel'];
        _of[e.key] = _Left(
          contacts: {for (final c in (v['contacts'] as List? ?? const [])) if (c is String) c},
          channel: channel is String ? channel : null,
        );
      }
    } catch (_) {
      // Unreadable: nothing to take off that we know of.
    }
  }

  final Map<String, _Left> _of = {};

  Set<String> contacts(String radio) => {...?_of[radio.toLowerCase()]?.contacts};

  /// The channel a drive added to [radio], by name.
  String? channel(String radio) => _of[radio.toLowerCase()]?.channel;

  bool any(String radio) => _of.containsKey(radio.toLowerCase());

  void contactAdding(String radio, String keyHex) => _edit(radio, (l) => l.contacts.add(keyHex.toLowerCase()));
  void contactGone(String radio, String keyHex) => _edit(radio, (l) => l.contacts.remove(keyHex.toLowerCase()));
  void channelAdding(String radio, String name) => _edit(radio, (l) => l.channel = name);

  /// Off the radio again, or the person wants to keep it.
  void channelDone(String radio) => _edit(radio, (l) => l.channel = null);

  /// The person joined the channel with [secret16] themselves: it stays.
  void keepChannel(String radio, Uint8List secret16) {
    final name = channel(radio);
    final s = name == null ? null : wellKnownChannelSecret(name);
    if (s != null && _same(s, secret16)) channelDone(radio);
  }

  void _edit(String radio, void Function(_Left) change) {
    final k = radio.toLowerCase();
    final l = _of.putIfAbsent(k, _Left.new);
    change(l);
    if (l.contacts.isEmpty && l.channel == null) _of.remove(k);
    final f = file;
    if (f == null) return;
    try {
      f.parent.createSync(recursive: true);
      final tmp = File('${f.path}.tmp')
        ..writeAsStringSync(jsonEncode({
          for (final e in _of.entries)
            e.key: {
              if (e.value.contacts.isNotEmpty) 'contacts': e.value.contacts.toList(),
              if (e.value.channel != null) 'channel': e.value.channel,
            },
        }), flush: true);
      tmp.renameSync(f.path);
    } catch (_) {
      // The list in memory still covers this run of the app.
    }
  }

  /// Takes off [link]'s radio what is written down for it. Anything the radio did not confirm stays written down.
  /// Returns true when the channel was removed. [channel] false: contacts only.
  Future<bool> takeOff(MeshCoreCompanionLink link, String radio, {bool channel = true}) async {
    for (final k in contacts(radio)) {
      if (!link.isConnected) return false;
      try {
        final have = await link.sendToolCommand(encodeGetContactByKey(fromHex(k)));
        // It has a name now: the radio heard it announce itself, or another app saved it. Then it is a contact like any other.
        final ours = have is ContactFrame && have.type == 2 && have.name.isEmpty;
        if (ours) {
          final r = await link.sendToolCommand(encodeRemoveContact(fromHex(k)));
          if (r is OkFrame || (r is ErrFrame && r.code == ErrCode.notFound)) contactGone(radio, k);
        } else if (have is ContactFrame || (have is ErrFrame && have.code == ErrCode.notFound)) {
          contactGone(radio, k);
        }
      } catch (_) {}
    }
    final name = this.channel(radio);
    if (!channel || name == null || !link.isConnected) return false;
    final secret = wellKnownChannelSecret(name);
    if (secret == null) {
      channelDone(radio);
      return false;
    }
    try {
      final slot = await link.removeChannelIf(name, secret);
      channelDone(radio);
      return slot != null;
    } catch (_) {
      return false;
    }
  }

  static bool _same(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

class _Left {
  final Set<String> contacts;
  String? channel;
  _Left({Set<String>? contacts, this.channel}) : contacts = contacts ?? {};
}
