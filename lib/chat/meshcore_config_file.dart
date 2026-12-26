// A radio's settings, channels and contacts as the plain JSON file MeshCore's own app writes and reads ("Export config" /
// "Import config"), so a backup made here opens there and the reverse.
//
// The format has no version field and every section is optional. What is not obvious in it:
//  * `public_key` and `private_key` go together or not at all; some files carry an empty `private_key`.
//  * `frequency` is in kHz, `bandwidth` in Hz, `coding_rate` is the 5 of 4/5.
//  * Latitudes and longitudes are strings.
//  * A channel has no index: its place in the list is its slot, and an empty slot is an empty name with 32 zeros.
//  * `out_path_list` is one hash per hop, "a1b2,c3d4"; null = no path known, "" = heard directly.
//  * Keys this app does not know are ignored.
//
// The file is not encrypted. The identity key is in it only when the caller put one in [RadioBackupData.identityKey].
import 'dart:convert';
import 'dart:typed_data';

import '../radio/inbound.dart' show RadioChannel, RadioContact;
import '../radio/path_tools.dart';
import '../radio/protocol.dart' show AutoAddFlags;
import '../radio/tools/radio_setup.dart' show RadioConfig, RadioParams;
import 'backup.dart';

/// What a radio holds besides its key, channels and contacts. Each part is null when the file does not have it.
class RadioSettingsBackup {
  final String? name;
  final RadioParams? params;
  final int? txDbm;
  final double? lat, lon;

  /// 1 = the person adds contacts, 0 = the radio adds them.
  final int? manualAdd;

  /// 0 = adverts carry no position.
  final int? advertLocPolicy;

  /// [AutoAddFlags] and the hop limit (0 = no limit).
  final int? autoAdd;
  final int? autoAddMaxHops;
  const RadioSettingsBackup({this.name, this.params, this.txDbm, this.lat, this.lon, this.manualAdd, this.advertLocPolicy, this.autoAdd, this.autoAddMaxHops});

  factory RadioSettingsBackup.of(RadioConfig c, {int? autoAdd, int? autoAddMaxHops}) => RadioSettingsBackup(
        name: c.name,
        params: c.params,
        txDbm: c.txDbm,
        lat: c.lat,
        lon: c.lon,
        manualAdd: c.manualAdd ? 1 : 0,
        advertLocPolicy: c.advertLocPolicy,
        autoAdd: autoAdd,
        autoAddMaxHops: autoAddMaxHops,
      );

  bool get hasPosition => lat != null && lon != null;
  bool get isEmpty =>
      name == null && params == null && txDbm == null && !hasPosition && manualAdd == null && advertLocPolicy == null && autoAdd == null;

  /// The sections of the file this holds.
  Map<String, dynamic> toJson() {
    final p = params, a = autoAdd;
    return {
      if (name != null) 'name': name,
      if (p != null || txDbm != null)
        'radio_settings': {
          if (p != null) ...{'frequency': p.freqKhz, 'bandwidth': p.bwHz, 'spreading_factor': p.sf, 'coding_rate': p.cr},
          if (txDbm != null) 'tx_power': txDbm,
        },
      if (hasPosition) 'position_settings': {'latitude': '$lat', 'longitude': '$lon'},
      if (manualAdd != null || advertLocPolicy != null)
        'other_settings': {
          if (manualAdd != null) 'manual_add_contacts': manualAdd,
          if (advertLocPolicy != null) 'advert_location_policy': advertLocPolicy,
        },
      if (a != null)
        'auto_add_settings': {
          'auto_add_chat': a & AutoAddFlags.chat != 0,
          'auto_add_repeater': a & AutoAddFlags.repeater != 0,
          'auto_add_room_server': a & AutoAddFlags.room != 0,
          'auto_add_sensor': a & AutoAddFlags.sensor != 0,
          'overwrite_oldest': a & AutoAddFlags.overwriteOldest != 0,
          'auto_add_max_hops': autoAddMaxHops ?? 0,
        },
    };
  }

  /// Reads the sections; a value of the wrong type or out of range is left out, never guessed.
  factory RadioSettingsBackup.fromJson(Map<String, dynamic> j) {
    final radio = _map(j['radio_settings']);
    final f = _int(radio['frequency']), bw = _int(radio['bandwidth']), sf = _int(radio['spreading_factor']), cr = _int(radio['coding_rate']);
    final params = f != null && bw != null && sf != null && cr != null ? RadioParams(f, bw, sf, cr) : null;
    final tx = _int(radio['tx_power']);
    final at = _position(_map(j['position_settings']));
    final other = _map(j['other_settings']);
    final manual = _int(other['manual_add_contacts']), policy = _int(other['advert_location_policy']);
    final auto = _map(j['auto_add_settings']);
    int flag(String key, int bit) => auto[key] == true ? bit : 0;
    final hops = _int(auto['auto_add_max_hops']);
    final name = j['name'];
    return RadioSettingsBackup(
      name: name is String && name.trim().isNotEmpty ? name.trim() : null,
      params: params != null && params.problems().isEmpty ? params : null,
      txDbm: tx != null && tx >= -9 && tx <= 40 ? tx : null,
      lat: at?.$1,
      lon: at?.$2,
      manualAdd: manual == null ? null : manual & 1,
      advertLocPolicy: policy != null && policy >= 0 && policy <= 2 ? policy : null,
      autoAdd: auto.isEmpty
          ? null
          : flag('auto_add_chat', AutoAddFlags.chat) |
              flag('auto_add_repeater', AutoAddFlags.repeater) |
              flag('auto_add_room_server', AutoAddFlags.room) |
              flag('auto_add_sensor', AutoAddFlags.sensor) |
              flag('overwrite_oldest', AutoAddFlags.overwriteOldest),
      autoAddMaxHops: hops != null && hops >= 0 && hops <= 64 ? hops : null,
    );
  }
}

abstract final class MeshCoreConfigFile {
  static const int _maxBytes = 16 * 1024 * 1024;
  static const _sections = ['public_key', 'private_key', 'radio_settings', 'position_settings', 'other_settings', 'auto_add_settings', 'channels', 'contacts'];

  /// "Hilltop_meshcore_config_2026-12-26-215959.json", the name MeshCore's own app gives the file.
  static String fileName(String radioName, DateTime at) {
    String two(int n) => n.toString().padLeft(2, '0');
    final safe = radioName.replaceAll(RegExp(r'[\x00-\x1f\\/:*?"<>|]'), '').trim();
    return '${safe.isEmpty ? 'radio' : safe}_meshcore_config_${at.year}-${two(at.month)}-${two(at.day)}-${two(at.hour)}${two(at.minute)}${two(at.second)}.json';
  }

  /// Whether [json] is this kind of file.
  static bool looksLike(Map<String, dynamic> json) => json['format'] == null && _sections.any(json.containsKey);

  static Uint8List encode(RadioBackupData d) {
    final key = d.identityKey;
    if (key != null && key.length != 64) throw ArgumentError('an identity key is 64 bytes');
    final slots = {for (final c in d.channels) if (!c.isEmpty) c.index: c};
    final last = slots.keys.fold(-1, (a, b) => a > b ? a : b);
    final settings = d.settings?.toJson() ?? {if (d.radioName.isNotEmpty) 'name': d.radioName};
    return Uint8List.fromList(utf8.encode(const JsonEncoder.withIndent('  ').convert({
      if (settings['name'] != null) 'name': settings['name'],
      if (key != null) ...{'public_key': d.publicKeyHex, 'private_key': _hex(key)},
      for (final e in settings.entries)
        if (e.key != 'name') e.key: e.value,
      'channels': [
        for (var i = 0; i <= last; i++) {'name': slots[i]?.name ?? '', 'secret': _hex(slots[i]?.secret ?? Uint8List(16))},
      ],
      'contacts': [
        for (final c in d.contacts)
          {
            'type': c.type,
            'name': c.name,
            'custom_name': null,
            'public_key': c.publicKeyHex,
            'flags': c.flags,
            'latitude': '${c.lat ?? 0.0}',
            'longitude': '${c.lon ?? 0.0}',
            'last_advert': c.lastAdvert,
            'last_modified': c.lastMod,
            'out_path_list': decodePath(c.outPathLen, c.outPath)?.hexHops.join(','),
          },
      ],
    })));
  }

  /// The file as a radio backup. Throws [BackupFormatException] when it is not such a file or its key is damaged; a damaged
  /// channel or contact is left out and counted.
  static RadioBackupData decode(Map<String, dynamic> j) {
    if (!looksLike(j)) throw const BackupFormatException('there are no radio settings in it');
    var skipped = 0;
    final pub = _keyHex(j['public_key'], 64);
    final priv = j['private_key'];
    Uint8List? key;
    if (priv != null && priv != '') {
      final h = _keyHex(priv, 128);
      if (h == null) throw const BackupFormatException('the identity key in it is damaged');
      key = _unhex(h);
    }
    final channels = <RadioChannel>[];
    final chj = j['channels'];
    if (chj is List) {
      for (final (i, e) in chj.take(RadioBackup.maxChannels).indexed) {
        final m = _map(e);
        final secret = _keyHex(m['secret'], 32), name = m['name'];
        if (secret == null || name is! String) {
          skipped++;
          continue;
        }
        final c = RadioChannel(i, name.length > 31 ? name.substring(0, 31) : name, _unhex(secret));
        if (!c.isEmpty) channels.add(c);
      }
    }
    final contacts = <RadioContact>[];
    final cj = j['contacts'];
    if (cj is List) {
      for (final e in cj.take(RadioBackup.maxContacts)) {
        final m = _map(e);
        final k = _keyHex(m['public_key'], 64), type = _int(m['type']), name = m['name'];
        if (k == null || type == null || type < 0 || type > 4 || name is! String) {
          skipped++;
          continue;
        }
        final path = _path(m);
        final at = _position(m);
        contacts.add(RadioContact(
          publicKeyHex: k,
          type: type,
          flags: (_int(m['flags']) ?? 0) & 0xFF,
          outPathLen: path?.pathLenByte ?? pathUnknownByte,
          outPath: path?.bytes ?? Uint8List(0),
          name: name.length > 64 ? name.substring(0, 64) : name,
          lastAdvert: _seconds(m['last_advert']),
          lat: at?.$1,
          lon: at?.$2,
          lastMod: _seconds(m['last_modified']),
        ));
      }
    }
    final settings = RadioSettingsBackup.fromJson(j);
    return RadioBackupData(
      radioName: settings.name ?? '',
      publicKeyHex: pub ?? '',
      createdMs: 0,
      identityKey: key,
      contacts: contacts,
      channels: channels,
      settings: settings.isEmpty ? null : settings,
      skipped: skipped,
    );
  }

  /// The JSON object in [file], or null when it holds none.
  static Map<String, dynamic>? read(Uint8List file) {
    if (file.length > _maxBytes) return null;
    try {
      final j = jsonDecode(utf8.decode(file));
      return j is Map<String, dynamic> ? j : null;
    } on FormatException {
      return null;
    }
  }

  /// A path that cannot be read is no path: the next message floods and the radio learns it again.
  static PathRoute? _path(Map<String, dynamic> m) {
    final v = m['out_path_list'];
    if (v is! String) return null;
    if (v.isEmpty) return PathRoute(1, const []);
    final hops = v.toLowerCase().split(',');
    if (hops.any((h) => h.length != hops.first.length || !RegExp(r'^([0-9a-f]{2}){1,3}$').hasMatch(h))) return null;
    if (hops.length > maxHopsFor(hops.first.length ~/ 2)) return null;
    return PathRoute.fromHex(hops);
  }
}

Map<String, dynamic> _map(Object? v) => v is Map<String, dynamic> ? v : const {};

int? _int(Object? v) => switch (v) { final int i => i, true => 1, false => 0, _ => null };

/// Times come from other radios' clocks, so any 32-bit value is kept as it is.
int _seconds(Object? v) => v is int && v >= 0 && v <= 0xFFFFFFFF ? v : 0;

double? _degrees(Object? v, double max) {
  final d = switch (v) { final String s => double.tryParse(s), final num n => n.toDouble(), _ => null };
  return d == null || !d.isFinite || d.abs() > max ? null : d;
}

/// Null for 0, 0: that is how MeshCore writes "no position".
(double, double)? _position(Map<String, dynamic> m) {
  final lat = _degrees(m['latitude'], 90), lon = _degrees(m['longitude'], 180);
  return lat == null || lon == null || (lat == 0 && lon == 0) ? null : (lat, lon);
}

String? _keyHex(Object? v, int chars) => v is String && v.length == chars && RegExp(r'^[0-9a-fA-F]+$').hasMatch(v) ? v.toLowerCase() : null;

String _hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

Uint8List _unhex(String h) => Uint8List.fromList([for (var i = 0; i < h.length; i += 2) int.parse(h.substring(i, i + 2), radix: 16)]);
