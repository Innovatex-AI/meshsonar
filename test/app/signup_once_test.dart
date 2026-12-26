// One phone is one driver (double sign-up fix, Dec 14 2026). Seen on the server: "Driver 102" and "Driver 77" made twice
// in the same second, and people with 2-3 drivers minutes apart. Every way a phone could sign up twice is pinned here.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/api.dart';
import 'package:meshsonar/core/driver_account.dart' show isDriverKeyShape;

import '../ui/fakes.dart';

Future<void> settle() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

const _signupRef = 'driver-signup.meshsonar.com';

void main() {
  test('the sign-up carries a key this phone made and saved BEFORE the request', () async {
    final h = Harness();
    h.settings.autoKeyOn = true;
    h.client.honourSignupKey = true;
    await h.state.init();
    await settle();
    expect(h.client.requestCalls, 1);
    final sent = h.client.requestKeys.single!;
    expect(isDriverKeyShape(sent), isTrue);
    expect(h.state.settings.driverKey, sent); // the server honoured it: the phone's key IS the driver key
    expect(h.settings.saved.signupKey, sent);
    expect(utf8.decode((await h.secretStore.read(_signupRef))!), sent); // the Keychain copy for a reinstall
  });

  test('a test device says so in its sign-up; a real phone sends nothing (site 0236 keeps test installs out of the counts)', () async {
    final lab = Harness()..testDeviceReason = () async => 'test-lab';
    lab.settings.autoKeyOn = true;
    await lab.state.init();
    await settle();
    expect(lab.client.lastRequest?['test'], 'test-lab');
    final real = Harness()..testDeviceReason = () async => null;
    real.settings.autoKeyOn = true;
    await real.state.init();
    await settle();
    expect(real.client.requestCalls, 1);
    expect(real.client.lastRequest?['test'], isNull);
  });

  test('a store build on a simulator or emulator never signs up on production by itself; asked for, it says what it is', () async {
    final h = Harness()..testDeviceReason = () async => 'simulator';
    h.settings.autoKeyOn = true;
    await h.state.init();
    await settle();
    expect(await h.state.ensureKey(), isFalse);
    expect(h.client.requestCalls, 0);
    expect(await h.state.requestKey(name: 'MeshSonar driver'), isTrue);
    expect(h.client.lastRequest?['test'], 'simulator');
  });

  test('a lost answer and a retry send the SAME key, so the server returns the same driver', () async {
    var allow = false;
    final h = Harness()..mayAutoCreateKey = (_) => allow;
    h.settings.autoKeyOn = true;
    await h.state.init();
    await settle();
    allow = true;
    h.client.requestError = const CmatException('timed out talking to meshsonar.com'); // the server made it, the answer was lost
    expect(await h.state.requestKey(name: 'MeshSonar driver'), isFalse);
    h.client.requestError = null;
    h.client.honourSignupKey = true;
    expect(await h.state.requestKey(name: 'MeshSonar driver'), isTrue);
    expect(h.client.requestKeys, hasLength(2));
    expect(h.client.requestKeys[0], h.client.requestKeys[1]);
  });

  test('the automatic sign-up and "Create my key" racing make one sign-up key, and the form adds its callsign after', () async {
    var allow = false;
    final h = Harness()..mayAutoCreateKey = (_) => allow;
    h.settings.autoKeyOn = true;
    h.client.honourSignupKey = true;
    await h.state.init();
    await settle();
    allow = true;
    await Future.wait([h.state.ensureKey(), h.state.requestKey(name: 'Pat', callsign: 'KE4BFI')]);
    await settle();
    expect(h.client.requestKeys.toSet(), hasLength(1));
    expect(h.state.hasKey, isTrue);
  });

  test('a reinstall that kept the Keychain signs up with the old key: same driver, no new one', () async {
    final h = Harness();
    h.settings.autoKeyOn = true;
    h.client.honourSignupKey = true;
    const kept = 'ms_KEPTkeyKEPTkeyKEPTkeyKEPTkeyKEPTkeyKEPTkey1';
    await h.secretStore.write(_signupRef, utf8.encode(kept));
    await h.state.init();
    await settle();
    expect(h.client.requestKeys.single, kept);
    expect(h.state.settings.driverKey, kept);
  });

  test('a settings file that is there but locked is not a new phone: no sign-up, nothing written over it', () async {
    final h = Harness();
    h.settings.autoKeyOn = true;
    h.settings.saved = const Settings(driverKey: 'ms_realkeyrealkeyrealkeyrealkeyrealkeyrealkey', keyStatus: DriverKeyStatus.approved);
    h.settings.loadError = const SettingsUnreadable('PathAccessException: locked');
    await h.state.init();
    await settle();
    expect(await h.state.ensureKey(), isFalse);
    expect(h.client.requestCalls, 0);
    await h.state.updateSettings(h.state.settings.copyWith(haptics: false));
    expect(h.settings.saved.driverKey, 'ms_realkeyrealkeyrealkeyrealkeyrealkeyrealkey'); // never overwritten with defaults
    // Unlocked: the real file is read and its key used; still no sign-up.
    h.settings.loadError = null;
    expect(await h.state.ensureKey(), isTrue);
    expect(h.client.requestCalls, 0);
    expect(h.state.settings.driverKey, 'ms_realkeyrealkeyrealkeyrealkeyrealkeyrealkey');
  });

  test('a settings screen copy made before the key arrived cannot drop the key when saved', () async {
    var allow = false;
    final h = Harness()..mayAutoCreateKey = (_) => allow;
    h.settings.autoKeyOn = true;
    h.client.honourSignupKey = true;
    await h.state.init();
    await settle();
    final stale = h.state.settings; // a screen built before the key
    allow = true;
    expect(await h.state.ensureKey(), isTrue);
    final key = h.state.settings.driverKey;
    await h.state.updateSettings(stale.copyWith(haptics: false));
    expect(h.state.settings.driverKey, key);
    expect(h.settings.saved.driverKey, key);
    expect(h.state.settings.haptics, isFalse);
  });

  test('removing the key forgets the sign-up key too: "Create my key" afterwards is a new sign-up', () async {
    final h = Harness();
    h.settings.autoKeyOn = true;
    h.client.honourSignupKey = true;
    await h.state.init();
    await settle();
    final first = h.client.requestKeys.single;
    await h.state.forgetKey();
    expect(h.state.settings.signupKey, isNull);
    expect(await h.secretStore.read(_signupRef), isNull);
    expect(await h.state.requestKey(name: 'Pat'), isTrue);
    expect(h.client.requestKeys.last, isNot(first));
  });

  test('an older server that ignores the key: its own key is kept, and becomes the one a reinstall sends', () async {
    final h = Harness();
    h.settings.autoKeyOn = true;
    h.client.requestResult = const KeyRequestResult(
        driverId: 'd1', key: 'ms_SERVERmadeSERVERmadeSERVERmadeSERVERmade12', status: DriverKeyStatus.approved, display: 'Driver 9');
    await h.state.init();
    await settle();
    expect(h.state.settings.driverKey, 'ms_SERVERmadeSERVERmadeSERVERmadeSERVERmade12');
    expect(utf8.decode((await h.secretStore.read(_signupRef))!), 'ms_SERVERmadeSERVERmadeSERVERmadeSERVERmade12');
  });

  test('a revoked sign-up key (409) is dropped, so the next try starts fresh instead of failing forever', () async {
    var allow = false;
    final h = Harness()..mayAutoCreateKey = (_) => allow;
    h.settings.autoKeyOn = true;
    await h.state.init();
    await settle();
    allow = true;
    h.client.requestError = const CmatException('driver key is revoked', status: 409, serverStatus: 'revoked');
    expect(await h.state.requestKey(name: 'MeshSonar driver'), isFalse);
    expect(h.state.settings.signupKey, isNull);
    h.client.requestError = null;
    h.client.honourSignupKey = true;
    expect(await h.state.requestKey(name: 'MeshSonar driver'), isTrue);
    expect(h.client.requestKeys.last, isNot(h.client.requestKeys.first));
  });
}
