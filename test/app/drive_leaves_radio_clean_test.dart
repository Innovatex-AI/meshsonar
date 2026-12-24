// A drive leaves the radio as it found it: its own channel comes off and no region override stays behind.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/app_state.dart';
import 'package:meshsonar/app/services.dart';
import 'package:meshsonar/core/antenna_profile.dart';
import 'package:meshsonar/core/api.dart';
import 'package:meshsonar/radio/companion_link.dart';
import 'package:meshsonar/radio/crypto.dart';
import 'package:meshsonar/radio/simulator.dart';
import 'package:meshsonar/radio/wardrive_engine.dart';

import '../ui/fakes.dart';

void main() {
  late Directory tmp;
  late AppState state;
  var n = 0;
  MeshCoreCompanionLink link() => state.radioSessions.link! as MeshCoreCompanionLink;
  Future<List<String>> channels() async => [for (final c in await link().listChannels()) if (!c.isEmpty) c.name];
  Future<void> until(Future<bool> Function() ok) async {
    for (var i = 0; i < 400 && !await ok(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(await ok(), isTrue);
  }

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('ms_clean_');
    final store = FakeDriveStore();
    final simLoc = SimulatedLocationSource(seed: 1);
    state = AppState(AppServices(
      store: store,
      settingsStore: FakeSettingsStore(const Settings(intervalSec: 0)),
      cmatClientFactory: FakeCmatClient.new,
      syncServiceFactory: (_) => FakeSyncService(store),
      bluetoothScanner: FakeScanner(const []),
      simulatorScanner: SimulatedRadioScanner(location: simLoc, seed: 1),
      linkFactory: MeshCoreCompanionLink.new,
      location: FakeLocation(),
      simulatedLocation: simLoc,
      engineFactory: (link, loc) => DefaultWardriveEngine(link: link, location: loc),
      repeaterCache: MemoryRepeaterCache(),
      uiPrefsFile: File('${tmp.path}/ui_prefs.json'),
      exportDir: () async => tmp,
      shareFile: (_) async {},
      clock: DateTime.now,
      newId: () => 'clean-${++n}',
    ));
    await state.init();
    expect(await state.connectSimulator(), isTrue);
    await state.saveAntennaProfile(
        AntennaProfile(mount: AntennaMount.roofMagMount, gainDbi: 5.8, heightM: 1.8, updatedAt: DateTime.now().toUtc()));
  });
  tearDown(() async {
    await state.disconnect();
    tmp.deleteSync(recursive: true);
  });

  test('the channel a drive added is gone after the drive, and chat hears both', () async {
    final before = await channels();
    final heard = <String>[];
    state
      ..onDriveChannelAdded = ((_, slot, name, _) async => heard.add('added $name'))
      ..onDriveChannelRemoved = ((_) async => heard.add('removed'));
    final radio = state.selfInfo!.publicKey;
    await state.startDrive();
    expect(state.driving, isTrue, reason: state.pendingNotice);
    final name = state.settings.channel;
    expect(await channels(), contains(name));
    expect(state.leftovers.channel(radio), name);
    await state.stopDrive();
    await until(() async => !state.leftovers.any(radio));
    expect(await channels(), before);
    await until(() async => heard.length == 2);
    expect(heard, ['added $name', 'removed']);
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('a channel that was on the radio before the drive stays', () async {
    final name = state.settings.channel;
    await link().setChannel(5, name, wellKnownChannelSecret(name)!);
    await state.startDrive();
    await state.stopDrive();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(await channels(), contains(name));
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('left by a crash: taken off at the next connect', () async {
    final name = state.settings.channel, radio = state.selfInfo!.publicKey;
    state.leftovers.channelAdding(radio, name);
    await link().setChannel(5, name, wellKnownChannelSecret(name)!);
    expect(File('${tmp.path}/radio_leftovers.json').existsSync(), isTrue);
    // The simulator forgets its channels on a new link, so only the bookkeeping is checked here; the removal itself is in
    // test/radio/radio_leftovers_test.dart.
    await state.connectSimulator();
    await until(() async => !state.leftovers.any(radio));
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('drive stop clears the region override', () async {
    await state.startDrive();
    final l = link();
    l.scopeGuard.unknown();
    expect(l.scopeGuard.commandFor(null), isNotNull);
    await state.stopDrive();
    await until(() async => l.scopeGuard.commandFor(null) == null);
  }, timeout: const Timeout(Duration(seconds: 60)));
}
