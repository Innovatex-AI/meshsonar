// The owner's status checks (lib/app/repeater_checks.dart): one status request per repeater, no login when the repeater knows this radio, a
// flood only by hand, never a contact added, and a once-a-day check that keeps to its rules.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/repeater_checks.dart';
import 'package:meshsonar/radio/companion_link.dart';
import 'package:meshsonar/radio/inbound.dart';
import 'package:meshsonar/radio/protocol.dart' show Cmd;
import 'package:meshsonar/radio/remote_request_queue.dart';
import 'package:meshsonar/radio/repeater_admin.dart';

import '../support/repeater_admin_fake.dart';

Uint8List key(int n) => Uint8List.fromList(List<int>.generate(32, (i) => (n * 7 + i * 3) & 0xff)..[0] = 0xd0 + n);

class _Radio implements CheckRadio {
  final MeshCoreCompanionLink link;
  final List<RadioContact> list;
  final Map<String, String> passwords = {};
  bool faceId = false;
  final queue = RemoteRequestQueue();
  _Radio(this.link, this.list);
  @override
  // A radio forgets the route at the reset, until an answer teaches it one again.
  Future<List<RadioContact>> contacts() async => [
        for (final c in list)
          resets.length > restores.length && resets.last == c.publicKeyHex && !learns ? c.withRoute(0xFF, Uint8List(0)) : c,
      ];
  @override
  RepeaterAdminSession session(RadioContact c) => RepeaterAdminSession(radio: link, keyHex: c.publicKeyHex, queue: queue, readRetries: 0);
  @override
  Future<String?> password(String k, {required bool ask}) async => faceId && !ask ? null : passwords[k];
  final resets = <String>[], restores = <String>[];
  bool learns = false;
  @override
  Future<void> resetRoute(String k) async => resets.add(k);
  @override
  Future<void> restoreRoute(RadioContact before) async {
    if (!learns) restores.add(before.publicKeyHex);
  }
}

void main() {
  late FakeAdminRepeater near, far, lost;
  late AdminFakeTransport air;
  late MeshCoreCompanionLink link;
  late _Radio radio;
  late DateTime now;
  var idle = true, connected = true;
  final batteries = <String, double>{}, temps = <String, double>{};
  final waits = <Duration>[];

  RadioContact contact(FakeAdminRepeater r, int hops) => RadioContact(publicKeyHex: r.keyHex, type: 2, name: r.name, outPathLen: hops, outPath: Uint8List(0));

  setUp(() async {
    near = FakeAdminRepeater(key: key(1), name: 'Near');
    far = FakeAdminRepeater(key: key(2), name: 'Far');
    lost = FakeAdminRepeater(key: key(3), name: 'Lost');
    air = AdminFakeTransport({for (final r in [near, far, lost]) r.keyHex: r});
    link = MeshCoreCompanionLink(air, timeout: const Duration(seconds: 2), claimReplyTimeout: const Duration(milliseconds: 60));
    await link.start();
    radio = _Radio(link, [contact(near, 0), contact(far, 2), contact(lost, 0xFF)]);
    for (final r in [near, far, lost]) {
      air.contacts.add(r.keyHex);
      r.acl[air.keyHex] = 3; // an earlier admin login from this radio
      r.sessions.add(air.keyHex);
    }
    now = DateTime.utc(2026, 12, 24, 12);
    idle = connected = true;
    batteries.clear();
    temps.clear();
    waits.clear();
  });
  tearDown(() => link.close());

  RepeaterChecks make({File? file, Set<String>? owned}) => RepeaterChecks(
        radio: () => connected ? radio : null,
        owned: () => owned ?? {near.keyHex, far.keyHex, lost.keyHex},
        idle: () => idle,
        onReading: (k, at, v, t) {
          if (v != null) batteries[k] = v;
          if (t != null) temps[k] = t;
        },
        clock: () => now,
        delay: (d) async => waits.add(d),
        file: file,
      );
  int sent(int cmd) => air.sentFrames.where((f) => f[0] == cmd).length;

  test('Check all: one status request each, near, far and with no saved route; no login, no contact written', () async {
    final c = make(owned: {near.keyHex, far.keyHex, lost.keyHex, 'ee' * 32});
    c.noteReading(lost.keyHex, now.subtract(const Duration(days: 2)), 3.9, null); // it knows this radio
    await c.checkAll();
    expect([c.lastOf(near.keyHex)!.outcome, c.lastOf(far.keyHex)!.outcome, c.lastOf(lost.keyHex)!.outcome],
        [CheckOutcome.answered, CheckOutcome.answered, CheckOutcome.answered]);
    expect(c.lastOf('ee' * 32)!.outcome, CheckOutcome.notContact);
    expect(c.lastOf(near.keyHex)!.volts, closeTo(3.86, 0.001));
    expect(c.lastOf(near.keyHex)!.uptimeSecs, 149365);
    expect(sent(Cmd.sendStatusReq), 3);
    expect(sent(Cmd.sendLogin), 0);
    expect(sent(Cmd.addUpdateContact), 0);
    expect(radio.resets, isEmpty, reason: 'an answered route is left alone');
    expect(batteries.keys.toSet(), {near.keyHex, far.keyHex, lost.keyHex});
    expect(waits, [RepeaterChecks.gap, RepeaterChecks.gap], reason: 'a pause between two repeaters');
    expect(c.running, isFalse);
  });

  test('the temperature comes from one telemetry request after the status, saved with it; silence there costs only the temperature', () async {
    final dir = Directory.systemTemp.createTempSync('checks');
    addTearDown(() => dir.deleteSync(recursive: true));
    final f = File('${dir.path}/c.json');
    final c = make(file: f, owned: {near.keyHex});
    await c.checkAll();
    expect(sent(Cmd.sendTelemetryReq), 1);
    expect(temps[near.keyHex], closeTo(near.tempC, 0.06));
    expect(make(file: f).lastOf(near.keyHex)!.tempC, closeTo(near.tempC, 0.06));
    temps.clear();
    air.dropTelemetry = true;
    await c.checkAll();
    expect(sent(Cmd.sendTelemetryReq), 2, reason: 'asked once, not again');
    expect((c.lastOf(near.keyHex)!.outcome, c.lastOf(near.keyHex)!.volts != null, c.lastOf(near.keyHex)!.tempC), (CheckOutcome.answered, true, null));
    expect(temps, isEmpty);
  });

  test('silent with the password on the phone: one login, one more request; without it: sign in once', () async {
    near.acl.clear();
    near.sessions.clear();
    far.acl.clear();
    far.sessions.clear();
    radio.passwords[near.keyHex] = 'secret';
    final c = make(owned: {near.keyHex, far.keyHex});
    await c.checkAll();
    expect(c.lastOf(near.keyHex)!.outcome, CheckOutcome.answered);
    expect(sent(Cmd.sendLogin), 1);
    expect(c.lastOf(far.keyHex)!.outcome, CheckOutcome.signIn);
  });

  test('once a day: off until turned on, saved routes at any distance, never a flood, not again within 24 hours', () async {
    final c = make();
    await c.runDaily();
    expect(air.sentFrames.where((f) => f[0] == Cmd.sendStatusReq), isEmpty);
    await c.setDaily(true);
    expect(sent(Cmd.sendStatusReq), 2);
    expect(c.lastOf(near.keyHex)!.outcome, CheckOutcome.answered);
    expect(c.lastOf(far.keyHex)!.outcome, CheckOutcome.answered);
    expect(c.lastOf(lost.keyHex), isNull);
    expect(radio.resets, isEmpty);
    expect(waits.first.inSeconds, inInclusiveRange(5, 120));
    now = now.add(const Duration(hours: 23));
    await c.runDaily();
    expect(sent(Cmd.sendStatusReq), 2);
    now = now.add(const Duration(hours: 2));
    await c.runDaily();
    expect(sent(Cmd.sendStatusReq), 4);
    c.dispose();
  });

  test('once a day keeps quiet during a drive, without a radio, and after a reading the person made', () async {
    final c = make(owned: {near.keyHex});
    idle = false;
    await c.setDaily(true);
    idle = true;
    connected = false;
    await c.runDaily();
    connected = true;
    c.noteReading(near.keyHex, now, 3.9, 11.5);
    await c.runDaily();
    expect(sent(Cmd.sendStatusReq), 0);
    expect((c.lastOf(near.keyHex)!.volts, c.lastOf(near.keyHex)!.tempC), (3.9, 11.5));
    c.dispose();
  });

  test('once a day never prompts for Face ID, and stops after three silent days until a check by hand is answered', () async {
    final c = make(owned: {near.keyHex});
    await c.checkAll();
    near.inRange = false;
    radio
      ..faceId = true
      ..passwords[near.keyHex] = 'secret';
    await c.setDaily(true);
    for (var d = 0; d < 6; d++) {
      now = now.add(const Duration(hours: 25));
      await c.runDaily();
    }
    expect(sent(Cmd.sendStatusReq), 1 + RepeaterChecks.maxMisses);
    expect(sent(Cmd.sendLogin), 0);
    expect(c.gaveUp(near.keyHex), isTrue);
    near.inRange = true;
    await c.checkAll();
    expect(c.gaveUp(near.keyHex), isFalse);
    c.dispose();
  });

  test('silent along its route: one flood request, and the old route goes back when nothing was learned', () async {
    final c = make(owned: {far.keyHex});
    await c.checkAll();
    far.inRange = false;
    await c.checkAll();
    expect(sent(Cmd.sendStatusReq), 3, reason: 'one along the route, one flood');
    expect(radio.resets, [far.keyHex]);
    expect(radio.restores, [far.keyHex]);
    expect(c.lastOf(far.keyHex)!.outcome, CheckOutcome.noAnswer);
  });

  test('Find route asks one repeater once, claimed or not, and says what came of it', () async {
    radio.learns = true;
    final c = make(owned: {});
    expect(await c.learnRoute(far.keyHex), CheckOutcome.answered);
    expect(radio.resets, [far.keyHex]);
    expect(radio.restores, isEmpty);
    expect(c.lastOf(far.keyHex), isNull, reason: 'not one of theirs: no row');
    expect(sent(Cmd.sendTelemetryReq), 0, reason: 'finding a route reads nothing more');
    expect(await c.learnRoute('ee' * 32), CheckOutcome.notContact);
    expect(sent(Cmd.sendStatusReq), 1);
  });

  test('Stop ends after the repeater being asked', () async {
    final c = make(owned: {near.keyHex, far.keyHex});
    c.addListener(() {
      if (c.checking != null) c.stop();
    });
    await c.checkAll();
    expect(sent(Cmd.sendStatusReq), 1);
  });

  test('the switch and the last checks survive a restart; a damaged file does not break anything', () async {
    final dir = Directory.systemTemp.createTempSync('checks');
    addTearDown(() => dir.deleteSync(recursive: true));
    final f = File('${dir.path}/c.json');
    final a = make(file: f, owned: {near.keyHex});
    await a.setDaily(true);
    a.dispose();
    final b = make(file: f);
    expect(b.daily, isTrue);
    expect(b.lastOf(near.keyHex)!.volts, closeTo(3.86, 0.001));
    f.writeAsStringSync('{oops');
    expect(make(file: f).daily, isFalse);
  });
}
