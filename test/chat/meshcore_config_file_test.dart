// MeshCore's own config file: the shape its app writes and reads. Every key and name here is made up.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/backup.dart';
import 'package:meshsonar/chat/meshcore_config_file.dart';
import 'package:meshsonar/radio/inbound.dart';
import 'package:meshsonar/radio/tools/device_settings.dart';
import 'package:meshsonar/radio/tools/radio_setup.dart';

import '../support/device_radio_fake.dart';

Map<String, dynamic> official() => {
      'name': 'Hilltop',
      'public_key': 'ab' * 32,
      'private_key': 'cd' * 64,
      'radio_settings': {'frequency': 910525, 'bandwidth': 62500, 'spreading_factor': 7, 'coding_rate': 5, 'tx_power': 20},
      'position_settings': {'latitude': '40.1234', 'longitude': '-83.0001'},
      'other_settings': {'manual_add_contacts': 1, 'advert_location_policy': 1, 'telemetry_mode_base': 2},
      'auto_add_settings': {
        'auto_add_chat': true,
        'auto_add_repeater': true,
        'auto_add_room_server': false,
        'auto_add_sensor': false,
        'overwrite_oldest': true,
        'auto_add_max_hops': 3,
      },
      'channels': [
        {'name': 'Public', 'secret': '11' * 16},
        {'name': '', 'secret': '00' * 16},
        {'name': 'Crew', 'secret': '22' * 16, 'region_scope_name': null, 'message_retention_duration_seconds': null},
      ],
      'contacts': [
        {'type': 1, 'name': 'Ann', 'custom_name': null, 'public_key': '01' * 32, 'flags': 1, 'latitude': '0.0', 'longitude': '0.0', 'last_advert': 14, 'last_modified': 1766000000, 'out_path_list': null},
        {'type': 2, 'name': 'Near', 'custom_name': null, 'public_key': '02' * 32, 'flags': 0, 'latitude': '40.1', 'longitude': '-83.2', 'last_advert': 1766000000, 'last_modified': 1766000000, 'out_path_list': ''},
        {'type': 2, 'name': 'Far', 'custom_name': null, 'public_key': '03' * 32, 'flags': 0, 'latitude': '40.1', 'longitude': '-83.2', 'last_advert': 3944000000, 'last_modified': 1766000000, 'out_path_list': 'a1b2,c3d4'},
      ],
      'region_transport_keys': [],
    };

Uint8List bytes(Object j) => Uint8List.fromList(utf8.encode(jsonEncode(j)));

void main() {
  DeviceSettingsTool toolOf(DeviceRadioFake r) => DeviceSettingsTool(r, backupIterations: 1000, backupUseIsolate: false, clock: () => DateTime(2026, 11, 2, 9, 5, 7));

  test('reads every part of the file', () {
    final d = MeshCoreConfigFile.decode(official());
    expect(d.radioName, 'Hilltop');
    expect(d.identityKey, List.filled(64, 0xcd));
    expect(d.skipped, 0);
    final s = d.settings!;
    expect(s.params!.label, '910.525 MHz, 62.5 kHz, SF7, CR5');
    expect((s.txDbm, s.lat, s.lon, s.manualAdd, s.advertLocPolicy, s.autoAdd, s.autoAddMaxHops), (20, 40.1234, -83.0001, 1, 1, 7, 3));
    expect([for (final c in d.channels) (c.index, c.name)], [(0, 'Public'), (2, 'Crew')]);
    final [ann, near, far] = d.contacts;
    expect((ann.pathKnown, ann.lat, ann.lastAdvert, ann.flags), (false, null, 14, 1));
    expect((near.outPathLen, near.outPath.length), (0, 0));
    expect((far.outPathLen, far.lastAdvert), (0x42, 3944000000));
    expect(far.outPath, [0xa1, 0xb2, 0xc3, 0xd4]);
  });

  test('what it writes has the same shape, and reads back the same', () {
    final want = official()..remove('region_transport_keys');
    (want['other_settings'] as Map).remove('telemetry_mode_base');
    for (final k in ['region_scope_name', 'message_retention_duration_seconds']) {
      ((want['channels'] as List)[2] as Map).remove(k);
    }
    expect(jsonDecode(utf8.decode(MeshCoreConfigFile.encode(MeshCoreConfigFile.decode(official())))), want);
  });

  test('without a key neither key is written', () {
    final d = MeshCoreConfigFile.decode(official())..wipe();
    final j = jsonDecode(utf8.decode(MeshCoreConfigFile.encode(d))) as Map<String, dynamic>;
    expect(j.keys, isNot(contains('private_key')));
    expect(j.keys, isNot(contains('public_key')));
  });

  test('sections left out, an empty key, another app\'s extra keys and damaged entries', () {
    final d = MeshCoreConfigFile.decode({
      'private_key': '',
      'radio_settings': {'frequency': 910525, 'bandwidth': 62500, 'spreading_factor': 99, 'coding_rate': 5},
      'other_settings': 'x',
      'contacts': [
        {'type': 2, 'name': 'Bad path', 'public_key': '04' * 32, 'out_path_list': 'a1b2,c3'},
        {'type': 2, 'name': 'No key'},
        7,
      ],
      'channels': [
        {'name': 'Short', 'secret': '11'},
        {'name': 'Good', 'secret': '33' * 16},
      ],
    });
    expect((d.hasIdentity, d.settings, d.skipped), (false, null, 3));
    expect(d.contacts.single.pathKnown, isFalse);
    expect((d.channels.single.index, d.channels.single.name), (1, 'Good'));
  });

  test('a damaged key is refused, and other files are not taken for this one', () {
    expect(() => MeshCoreConfigFile.decode({'private_key': 'zz' * 64}), throwsA(isA<BackupFormatException>()));
    final t = toolOf(DeviceRadioFake());
    for (final other in [bytes({'hello': 1}), bytes({'format': ChatBackup.format, 'contacts': []}), bytes([1]), Uint8List.fromList([1, 2, 3])]) {
      expect(t.openConfigFile(other), isNull);
    }
  });

  test('export from the radio: the key is asked for only when it is wanted', () async {
    final r = DeviceRadioFake()
      ..name = 'Hill/top'
      ..lat = 40.5
      ..lon = -83.5
      ..autoAddCfg = 6
      ..autoAddHops = 2
      ..channelList = [RadioChannel(1, 'Crew', Uint8List.fromList(List.filled(16, 3)))]
      ..contactList = [RadioContact(publicKeyHex: 'ab' * 32, type: 2, outPathLen: 2, outPath: Uint8List.fromList([1, 2]), name: 'Rep')];
    final t = toolOf(r);
    var out = await t.exportConfigFile(includeKey: false);
    expect(out.result.message, 'Ready: settings, 1 channel and 1 contact.');
    expect(out.name, 'Hilltop_meshcore_config_2026-11-02-090507.json');
    expect(r.sent.where((s) => s.frame[0] == 23), isEmpty, reason: 'CMD_EXPORT_PRIVATE_KEY');
    final j = jsonDecode(utf8.decode(out.file!)) as Map<String, dynamic>;
    expect(j['channels'], [{'name': '', 'secret': '00' * 16}, {'name': 'Crew', 'secret': '03' * 16}]);
    expect((j['contacts'] as List).single['out_path_list'], '01,02');
    expect(j['position_settings'], {'latitude': '40.5', 'longitude': '-83.5'});

    out = await t.exportConfigFile(includeKey: true);
    expect((out.identityIncluded, out.result.message), (true, 'Ready: settings, 1 channel, 1 contact and the identity key.'));
    expect(t.openConfigFile(out.file!)!.identityKey, r.key);

    r.keyExport = false;
    out = await t.exportConfigFile(includeKey: true);
    expect((out.file != null, out.identityIncluded), (true, false));
    expect(out.result.message, contains('does not allow exporting its identity key'));
  });

  test('restore writes the settings only when asked, and says which the radio refused', () async {
    final data = MeshCoreConfigFile.decode(official()..['radio_settings'] = {'frequency': 915000, 'bandwidth': 250000, 'spreading_factor': 10, 'coding_rate': 5, 'tx_power': 30});
    final r = DeviceRadioFake()
      ..telemetry = 5
      ..multiAcks = 1
      ..manualAdd = 4
      ..autoAddCfg = 0x20
      ..channelList = [for (var i = 0; i < 4; i++) RadioChannel(i, '', Uint8List(16))];
    final t = toolOf(r);
    await t.read();
    await t.restoreBackup(data);
    expect((r.name, r.freqKhz, r.autoAddCfg), ('INNO-OB-1', 910525, 0x20));

    final res = await t.restoreBackup(data, setup: RadioSetupTool(r));
    expect((r.name, r.freqKhz, r.bwHz, r.sf), ('Hilltop', 915000, 250000, 10));
    expect((r.lat, r.lon), (40.1234, -83.0001));
    expect((r.manualAdd, r.advertPolicy, r.telemetry, r.multiAcks), (5, 1, 5, 1), reason: 'the other flags stay');
    expect((r.autoAddCfg, r.autoAddHops), (0x27, 3));
    expect(r.txDbm, 14, reason: 'this radio stops at 22 dBm');
    expect(res.result.message, startsWith('Restored: settings except TX power, 2 channels, 3 contacts'));
    expect(r.importedKey, isNull, reason: 'the identity is its own choice');
  });

  test('the locked backup carries the settings too', () async {
    final t = toolOf(DeviceRadioFake()..name = 'Hilltop');
    final file = (await t.exportBackup('correct horse battery')).file!;
    expect(t.openConfigFile(file), isNull);
    expect(RadioBackup.isLocked(file), isTrue);
    expect((await t.openBackup(file, 'correct horse battery')).settings!.name, 'Hilltop');
  });
}
