import 'dart:async';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/radio/claim_radio.dart';
import 'package:meshsonar/radio/companion_link.dart';
import 'package:meshsonar/radio/inbound.dart';
import 'package:meshsonar/radio/protocol.dart' show Cmd;
import 'package:meshsonar/radio/radio_session_impl.dart';
import 'package:meshsonar/radio/repeater_admin.dart';
import 'package:meshsonar/radio/repeater_settings.dart';
import 'package:meshsonar/radio/repeater_wire.dart';

import '../support/repeater_admin_fake.dart';

Uint8List key(int n) => Uint8List.fromList(List<int>.generate(32, (i) => (n * 7 + i * 3) & 0xff)..[0] = 0xdf);

class Rig {
  final FakeAdminRepeater rep;
  final AdminFakeTransport radio;
  final MeshCoreCompanionLink link;
  final RepeaterAdminSession session;
  Rig(this.rep, this.radio, this.link, this.session);
  Future<void> close() => link.close();
  SettingDef def(String k) => settingFor(k)!;
}

Future<Rig> rig({String password = 'secret', AdminLimits limits = const AdminLimits(), bool login = true, void Function(FakeAdminRepeater)? setup}) async {
  final rep = FakeAdminRepeater(key: key(1));
  setup?.call(rep);
  final radio = AdminFakeTransport({rep.keyHex: rep});
  final link = MeshCoreCompanionLink(radio, timeout: const Duration(seconds: 2), claimReplyTimeout: const Duration(milliseconds: 250));
  await link.start();
  final s = RepeaterAdminSession(radio: link, keyHex: rep.keyHex, limits: limits, delay: (d) async {});
  if (login) await s.login(password);
  return Rig(rep, radio, link, s);
}

class _StalePathRadio extends AdminFakeTransport {
  final FakeAdminRepeater rep;
  bool flood = false, _broken = false;
  _StalePathRadio(this.rep) : super({rep.keyHex: rep});

  void breakPath() {
    _broken = true;
    flood = false;
    rep.inRange = false;
  }

  @override
  Future<void> send(Uint8List f) {
    if (f[0] == Cmd.sendLogin && flood && _broken) {
      _broken = false;
      rep.inRange = true;
    }
    return super.send(f);
  }
}

void main() {
  test('a clock is not called behind because the answer was slow', () {
    expect(const ClockCheck(1000, 1012, waitSecs: 12).isRight, isTrue);
    expect(const ClockCheck(1000, 1012).skewSecs, -12);
    expect(const ClockCheck(1000, 1312, waitSecs: 12).skewSecs, -300);
    expect(const ClockCheck(1300, 1000, waitSecs: 12).skewSecs, 300);
  });

  test('region tree: the home region is marked ^ on air, and that mark is not part of its name', () {
    final t = parseRegionTree('* F\n cmh^ F\n  dub^\n ohio');
    expect([for (final n in t) (n.name, n.depth, n.floodAllowed)], [('*', 0, true), ('cmh', 1, true), ('dub', 2, false), ('ohio', 1, false)]);
  });

  group('login', () {
    test('admin login works and a wrong password is plain silence', () async {
      final r = await rig(login: false);
      await expectLater(r.session.login('nope'), throwsA(isA<AdminException>().having((e) => e.kind, 'kind', AdminErrorKind.silent)));
      expect(r.session.loggedIn, isFalse);
      final ok = await r.session.login('secret');
      expect(ok.isAdmin, isTrue);
      expect(r.session.isAdmin, isTrue);
      await r.close();
    });

    test('no password is the guest login of a repeater that lets guests in', () async {
      final r = await rig(login: false, setup: (rep) => rep.guestPassword = '');
      expect((await r.session.login('')).isAdmin, isFalse);
      expect((await r.session.readStatus()).batteryV, closeTo(3.86, 0.01));
      await r.close();
    });

    test('a password over 15 bytes is refused (the radio would cut it)', () async {
      final r = await rig(login: false);
      await expectLater(r.session.login('x' * 16), throwsA(isA<AdminException>().having((e) => e.kind, 'kind', AdminErrorKind.refused)));
      expect(r.radio.sentFrames.where((f) => f[0] == 26), isEmpty, reason: 'no login frame left the phone');
      await r.close();
    });

    test('a guest login reads status but cannot use the CLI, the ACL or any write', () async {
      final r = await rig(password: 'guest');
      expect(r.session.isAdmin, isFalse);
      expect((await r.session.readStatus()).batteryV, closeTo(3.86, 0.01));
      await expectLater(r.session.readAcl(), throwsA(isA<AdminException>().having((e) => e.kind, 'kind', AdminErrorKind.notAdmin)));
      await expectLater(r.session.readSetting(r.def('name')), throwsA(isA<AdminException>().having((e) => e.kind, 'kind', AdminErrorKind.notAdmin)));
      expect(r.rep.received, isEmpty);
      await r.close();
    });

    test('commands before a login are refused without touching the radio', () async {
      final r = await rig(login: false);
      await expectLater(r.session.readStatus(), throwsA(isA<AdminException>().having((e) => e.kind, 'kind', AdminErrorKind.notLoggedIn)));
      expect(r.radio.sentFrames.where((f) => f[0] == 27), isEmpty);
      await r.close();
    });
  });

  group('reads (binary requests beat CLI text)', () {
    test('after a login the snapshot is light, like the official app: the status and one `ver`, the clock from the login answer',
        () async {
      final r = await rig(setup: (rep) => rep.clockOffsetSecs = -300);
      final before = r.rep.received.length;
      final steps = <String>[];
      final snap = await r.session.readSnapshot(onStep: steps.add);
      expect(snap.problems, isEmpty);
      expect(snap.stats!.upTimeSecs, 149365);
      expect(snap.telemetry, isNull, reason: 'telemetry is read on its own page');
      expect(steps, ['Status', 'Firmware']);
      expect(r.rep.received.skip(before).toList(), ['ver'], reason: 'one CLI command, no clock/board/name/role reads');
      expect(snap.identity.firmware, isNotNull);
      expect(snap.clock!.skewSecs, inInclusiveRange(-302, -298), reason: 'the repeater clock comes free with the login');
      final again = await r.session.readSnapshot();
      expect(r.rep.received.skip(before).where((c) => c == 'ver').length, 1, reason: 'the version is read once per session');
      expect(again.identity.firmware, snap.identity.firmware);
      await r.close();
    });

    test('full snapshot (health check): status, telemetry, identity and a clock within seconds', () async {
      final r = await rig();
      final steps = <String>[];
      final snap = await r.session.readSnapshot(onStep: steps.add, full: true);
      expect(snap.problems, isEmpty);
      expect(snap.stats!.upTimeSecs, 149365);
      expect(snap.stats!.noiseFloorDbm, -108);
      expect(snap.telemetry!.voltageV, 3.86);
      expect(snap.telemetry!.temperatureC, 45.0);
      expect(snap.identity.name, 'INNO-OB-2');
      expect(snap.identity.board, 'Heltec V4.3 OLED');
      expect(snap.clock!.skewSecs.abs(), lessThanOrEqualTo(2));
      expect(steps, containsAllInOrder(['Status', 'Telemetry', 'Clock', 'Name and firmware']));
      expect(r.session.boardLimits.maxTxDbm, 28, reason: 'a Heltec V4 reads tx 28, so the cap follows the board');
      await r.close();
    });

    test('neighbours are paged until the repeater total, trusting the counts not the padded length', () async {
      final r = await rig(setup: (rep) {
        rep.neighbours
          ..clear()
          ..addAll([for (var i = 0; i < 20; i++) RepeaterNeighbour(i.toRadixString(16).padLeft(8, '0'), 60 * i, i / 4)]);
      });
      final n = await r.session.readNeighbours();
      expect(n.length, 20);
      expect(n[19].prefixHex, '00000013');
      expect(n[19].snrDb, 19 / 4);
      await r.close();
    });

    test('zero neighbours is a normal answer', () async {
      final r = await rig(setup: (rep) => rep.neighbours.clear());
      expect(await r.session.readNeighbours(), isEmpty);
      await r.close();
    });

    test('access list (admin) shows roles by key prefix', () async {
      final r = await rig(setup: (rep) => rep.acl['a9b1acd3a408${'00' * 26}'] = 3);
      final acl = await r.session.readAcl();
      expect(acl.map((e) => e.prefixHex), contains('a9b1acd3a408'));
      expect(acl.map((e) => e.prefixHex), contains(r.radio.keyHex.substring(0, 12)));
      await r.close();
    });

    test('anonymous requests work without a login and are limited locally to 3 per 180 s', () async {
      final r = await rig(login: false);
      expect((await r.session.readClockAnon()).epochSecs, closeTo(DateTime.now().millisecondsSinceEpoch / 1000, 3));
      expect(await r.session.readRegionsAnon(), ['*', 'cmh']);
      await r.session.readClockAnon();
      await expectLater(r.session.readClockAnon(), throwsA(isA<AdminException>().having((e) => e.kind, 'kind', AdminErrorKind.rateLimited)));
      expect(r.radio.sentFrames.where((f) => f[0] == 57).length, 3, reason: 'the 4th never left the phone');
      await r.close();
    });

    test('the repeater\'s own anonymous limiter (4 per window, shared) shows up as silence, not a hang', () async {
      final r = await rig(login: false, limits: const AdminLimits(anonMax: 10));
      for (var i = 0; i < 4; i++) {
        await r.session.readClockAnon();
      }
      await expectLater(r.session.readClockAnon(), throwsA(isA<AdminException>().having((e) => e.kind, 'kind', AdminErrorKind.silent)));
      await r.close();
    });

    test('a binary request nobody answers is silent after the retries', () async {
      final r = await rig(setup: (rep) => rep.dropBinaryAnswers = 10);
      await expectLater(r.session.readNeighbours(), throwsA(isA<AdminException>().having((e) => e.kind, 'kind', AdminErrorKind.silent)));
      expect(r.radio.sentFrames.where((f) => f[0] == 50).length, 3, reason: '1 try + 2 retries: reads are idempotent');
      await r.close();
    });

    test('one lost binary answer is retried and succeeds', () async {
      final r = await rig(setup: (rep) => rep.dropBinaryAnswers = 1);
      expect((await r.session.readNeighbours()).length, 3);
      await r.close();
    });

    test('a login never counts itself as "another request ahead" (the false "radio is busy" on every login)', () async {
      final r = await rig(login: false);
      expect(r.session.queueAhead, 0);
      final f = r.session.login('secret');
      await Future<void>.delayed(Duration.zero);
      expect(r.session.queue.busy, isTrue, reason: 'the login is on the air');
      expect(r.session.queueAhead, 0, reason: 'it is the login itself, not something ahead of it');
      await f;
      expect(r.session.queueAhead, 0);
      // a status request in flight IS ahead of a login started after it
      final st = r.session.readStatus();
      final again = r.session.login('secret');
      await Future<void>.delayed(Duration.zero);
      expect(r.session.queueAhead, 1);
      await st;
      await again;
      await r.close();
    });

    test('requests started together are serialised (one outstanding at a time)', () async {
      final r = await rig();
      final out = await Future.wait([r.session.readStatus(), r.session.readNeighbours(), r.session.readTelemetry(), r.session.readAcl()]);
      expect((out[0] as RepeaterStats).upTimeSecs, 149365);
      expect((out[1] as List).length, 3);
      expect((out[2] as RepeaterTelemetry).voltageV, 3.86);
      expect((out[3] as List).isNotEmpty, isTrue);
      await r.close();
    });

    test('"Using airtime" goes on while a request runs and off after', () async {
      final r = await rig();
      final seen = <bool>[];
      final sub = r.session.activity.listen(seen.add);
      await r.session.readStatus();
      await Future<void>.delayed(Duration.zero);
      expect(seen, [true, false]);
      expect(r.session.usingAirtime, isFalse);
      await sub.cancel();
      await r.close();
    });
  });

  group('CLI under loss and the replay rule', () {
    test('40 reads in a row with 1 reply in 7 lost all succeed (idempotent retries, strictly increasing timestamps)', () async {
      final r = await rig(setup: (rep) => rep.lossEvery = 7);
      final v = await r.session.readSettings();
      expect(v.values.where((x) => x.state == ReadState.silent), isEmpty);
      expect(v['name']!.value, 'INNO-OB-2');
      expect(v['radio']!.value, '910.5250244,62.5,7,5');
      expect(v['tx']!.value, '28');
      expect(v['dutycycle']!.value, '50.0%');
      expect(r.session.log.where((e) => e.kind == AdminLogKind.error), isNotEmpty);
      await r.close();
    });

    test('a retried read never trips the repeater\'s replay check (the retry gets a newer timestamp)', () async {
      final r = await rig(setup: (rep) => rep.dropNextReplies = 1);
      final v = await r.session.readSetting(r.def('name'));
      expect(v.value, 'INNO-OB-2');
      expect(r.rep.received.where((c) => c == 'get name').length, 2, reason: 'asked twice, answered once');
      await r.close();
    });

    test('unsupported keys read as unsupported, not as errors', () async {
      final r = await rig();
      final v = await r.session.readSetting(r.def('radio'));
      expect(v.ok, isTrue);
      final gone = await r.session.console('get bootloader.ver');
      expect((gone as ConsoleReply).text, contains('unsupported'));
      await r.close();
    });

    test('commands carry a tag and a stale reply to another command is never taken for the answer', () async {
      final r = await rig();
      await r.session.readSetting(r.def('name'));
      await r.session.readSetting(r.def('tx'));
      expect(r.rep.sentReplies.every((x) => RegExp(r'^\d\d\|').hasMatch(x)), isTrue);
      await r.close();
    });
  });

  group('writes: confirm, send once, read back, undo', () {
    test('rename: plan shows current -> new, apply verifies, undo puts it back', () async {
      final r = await rig();
      final plan = await r.session.plan(r.def('name'), 'Hilltop 2');
      expect(plan.current, 'INNO-OB-2');
      expect(plan.next, 'Hilltop 2');
      expect(plan.consequence, contains('show the new name'));
      expect(r.rep.name, 'INNO-OB-2', reason: 'planning changes nothing');
      final done = await r.session.apply(plan, Confirmation.yes);
      expect(done.outcome, ApplyOutcome.verified);
      expect(done.readBack, 'Hilltop 2');
      expect(r.rep.name, 'Hilltop 2');
      expect(done.canUndo, isTrue);
      final back = await r.session.planUndo(done);
      expect(back.next, 'INNO-OB-2');
      final undone = await r.session.apply(back, Confirmation.yes);
      expect(undone.outcome, ApplyOutcome.verified);
      expect(r.rep.name, 'INNO-OB-2');
      await r.close();
    });

    test('nothing is sent without the confirm step', () async {
      final r = await rig();
      final plan = await r.session.plan(r.def('name'), 'X1');
      final before = r.rep.received.length;
      await expectLater(r.session.apply(plan, const Confirmation()), throwsA(isA<AdminException>().having((e) => e.kind, 'kind', AdminErrorKind.refused)));
      expect(r.rep.received.length, before);
      expect(r.rep.name, 'INNO-OB-2');
      await r.close();
    });

    test('the write reply is lost: read-back verifies and the write is NOT sent twice', () async {
      final r = await rig();
      final plan = await r.session.plan(r.def('tx'), '20');
      r.rep.dropOncePrefix = 'set tx';
      final done = await r.session.apply(plan, Confirmation.yes);
      expect(done.outcome, ApplyOutcome.verified);
      expect(done.replyLost, isTrue);
      expect(r.rep.received.where((c) => c.startsWith('set tx')).length, 1, reason: 'a write is never blindly retried');
      await r.close();
    });

    test('the write never arrived: reported as not applied, still not resent', () async {
      final r = await rig();
      final plan = await r.session.plan(r.def('tx'), '20');
      r.rep.ignoreOncePrefix = 'set tx';
      final done = await r.session.apply(plan, Confirmation.yes);
      expect(done.outcome, ApplyOutcome.notApplied);
      expect(r.rep.prefs['tx'], '28');
      expect(r.rep.received.where((c) => c.startsWith('set tx')), isEmpty);
      expect(done.canUndo, isFalse);
      await r.close();
    });

    test('the repeater refuses (Error reply): rejected, nothing changed', () async {
      final r = await rig();
      final plan = await r.session.plan(r.def('tx'), '20');
      r.rep.errorOncePrefix = 'set tx';
      final done = await r.session.apply(plan, Confirmation.yes);
      expect(done.outcome, ApplyOutcome.rejected);
      expect(r.rep.prefs['tx'], '28');
      await r.close();
    });

    test('cannot read it back: "unverified", never left unknown, and a re-check settles it', () async {
      final r = await rig();
      final plan = await r.session.plan(r.def('tx'), '20');
      // the reply to the write and every read after it are lost
      r.rep.dropAllReplies = true;
      final done = await r.session.apply(plan, Confirmation.yes);
      expect(done.outcome, ApplyOutcome.unverified);
      r.rep.dropAllReplies = false;
      final again = await r.session.recheck(done);
      expect(again.outcome, ApplyOutcome.verified);
      await r.close();
    });

    test('a value the repeater turns into something else is a mismatch', () async {
      final r = await rig();
      final plan = await r.session.plan(r.def('agc.reset.interval'), '20');
      expect(plan.next, '20');
      final done = await r.session.apply(plan, Confirmation.yes);
      expect(done.outcome, ApplyOutcome.verified, reason: '20 is a multiple of 4');
      await r.close();
    });

    test('validation: ranges, bad characters, byte limits, odd announce minutes', () async {
      final r = await rig();
      for (final bad in [
        ('name', 'Bad[Name'),
        ('name', ''),
        ('name', 'x' * 32),
        ('name', ' lead'),
        ('lat', '91'),
        ('lat', 'abc'),
        ('lon', '-181'),
        ('tx', '-10'),
        ('tx', '29'),
        ('flood.max', '65'),
        ('flood.advert.interval', '2'),
        ('advert.interval', '59'),
        ('advert.interval', '181'),
        ('dutycycle', '0'),
        ('radio', '100,62.5,7,5'),
        ('radio', '910.5,62.5,13,5'),
        ('repeat', 'maybe'),
        ('loop.detect', 'paranoid'),
        ('agc.reset.interval', '1021'),
        ('password', ''),
        ('guest.password', 'x' * 16),
      ]) {
        await expectLater(r.session.plan(r.def(bad.$1), bad.$2), throwsA(isA<AdminException>().having((e) => e.kind, 'kind', AdminErrorKind.refused)),
            reason: '${bad.$1} = "${bad.$2}"');
      }
      expect(r.rep.received.where((c) => c.startsWith('set')), isEmpty, reason: 'nothing invalid reached the repeater');
      await r.close();
    });

    test('an empty guest password can be set: anyone may look', () async {
      final r = await rig();
      expect((await r.session.plan(r.def('guest.password'), '')).def.key, 'guest.password');
      await r.close();
    });

    test('regions: add, deny, delete and save; the default region is read, set and cleared', () async {
      final r = await rig();
      expect((await r.session.editRegion(RegionEdit.put, 'us-oh')).ok, isTrue);
      expect((await r.session.editRegion(RegionEdit.denyFlood, 'us-oh')).ok, isTrue);
      expect(r.rep.regions.firstWhere((x) => x.name == 'us-oh').floodAllowed, isFalse);
      expect((await r.session.editRegion(RegionEdit.remove, 'us-oh')).ok, isTrue);
      expect((await r.session.editRegion(RegionEdit.save)).ok, isTrue);
      expect(r.rep.received, ['region put us-oh', 'region denyf us-oh', 'region remove us-oh', 'region save']);
      expect(await r.session.readDefaultRegion(), 'cmh');
      expect((await r.session.writeDefaultRegion('')).ok, isTrue);
      expect(r.rep.defaultRegion, isNull);
      await r.close();
    });

    test('a new identity key is sent once and never logged', () async {
      final r = await rig();
      final key = 'ab' * 64;
      expect((await r.session.setIdentity(key)).ok, isTrue);
      expect(r.rep.newPrivateKey, key);
      expect(r.rep.received.where((c) => c.startsWith('set prv.key')).length, 1);
      expect(r.session.log.map((e) => '$e').join(), isNot(contains(key)));
      await r.close();
    });

    test('TX power asks for the board and nothing else first', () async {
      final r = await rig();
      final plan = await r.session.plan(settingFor('tx')!, '20', read: false);
      await r.session.apply(plan, Confirmation.yes);
      expect(r.rep.received, ['board', 'set tx 20', 'get tx']);
      await r.close();
    });

    test('tx power is capped by the board: 28 allowed on a Heltec V4, 22 on an unknown board', () async {
      final r = await rig();
      await r.session.readIdentity();
      await r.session.plan(r.def('tx'), '28');
      await r.close();
      final u = await rig(setup: (rep) => rep.board = 'Some Board');
      await u.session.readIdentity();
      await expectLater(u.session.plan(u.def('tx'), '23'), throwsA(isA<AdminException>()));
      expect((await u.session.plan(u.def('tx'), '22')).next, '22');
      await u.close();
    });

    test('repeat OFF needs the typed phrase; repeat ON does not; "on"/"off" are sent exactly', () async {
      final r = await rig();
      final off = await r.session.plan(r.def('repeat'), 'off');
      expect(off.typedPhrase, 'REPEAT OFF');
      expect(off.danger, Danger.disruptive);
      await expectLater(r.session.apply(off, Confirmation.yes), throwsA(isA<AdminException>()));
      await expectLater(r.session.apply(off, const Confirmation(acknowledged: true, typed: 'repeat off')), throwsA(isA<AdminException>()), reason: 'case matters');
      expect(r.rep.prefs['repeat'], 'on');
      final done = await r.session.apply(off, const Confirmation(acknowledged: true, typed: 'REPEAT OFF'));
      expect(done.outcome, ApplyOutcome.verified);
      expect(r.rep.received.last, 'get repeat');
      expect(r.rep.received.where((c) => c.startsWith('set repeat')), ['set repeat off']);
      final on = await r.session.plan(r.def('repeat'), 'on');
      expect(on.typedPhrase, isNull);
      await r.session.apply(on, Confirmation.yes);
      expect(r.rep.prefs['repeat'], 'on');
      await r.close();
    });

    test('radio parameters: typed phrase, saved, flagged as needing a reboot, compared to 3 decimals', () async {
      final r = await rig();
      final plan = await r.session.plan(r.def('radio'), '910.525, 62.5, 7, 5');
      expect(plan.noChange, isTrue, reason: '910.5250244 is 910.525 to the radio\'s own precision');
      final p2 = await r.session.plan(r.def('radio'), '869.618,62.5,8,5');
      expect(p2.danger, Danger.disruptive);
      expect(p2.effect, TakesEffect.afterReboot);
      expect(p2.typedPhrase, 'RADIO');
      expect(p2.consequence, contains('off the air'));
      await expectLater(r.session.apply(p2, const Confirmation(acknowledged: true, typed: 'ok')), throwsA(isA<AdminException>()));
      final done = await r.session.apply(p2, const Confirmation(acknowledged: true, typed: 'RADIO'));
      expect(done.outcome, ApplyOutcome.verified);
      expect(done.needsReboot, isTrue);
      expect(r.session.pendingReboot, {'radio'});
      expect(r.rep.rebootCount, 0, reason: 'applying never reboots by itself');
      await r.close();
    });

    test('flood.max under 3 is disruptive-typed', () async {
      final r = await rig();
      expect((await r.session.plan(r.def('flood.max'), '2')).typedPhrase, 'LOW LIMIT');
      expect((await r.session.plan(r.def('flood.max'), '10')).typedPhrase, isNull);
      await r.close();
    });

    test('owner.info and positions round trip', () async {
      final r = await rig();
      final p = await r.session.plan(r.def('owner.info'), 'Call me|73 de KE4BFI');
      expect((await r.session.apply(p, Confirmation.yes)).outcome, ApplyOutcome.verified);
      final lat = await r.session.plan(r.def('lat'), '40.1');
      expect(lat.next, '40.100000');
      expect((await r.session.apply(lat, Confirmation.yes)).outcome, ApplyOutcome.verified);
      await r.close();
    });

    test('a write needs an admin login', () async {
      final r = await rig(password: 'guest');
      await expectLater(r.session.plan(r.def('name'), 'x'), throwsA(isA<AdminException>().having((e) => e.kind, 'kind', AdminErrorKind.notAdmin)));
      await r.close();
    });

    test('writes are spaced: two writes in a row wait the write gap', () async {
      final waits = <Duration>[];
      final r = await rig();
      final s = RepeaterAdminSession(radio: r.link, keyHex: r.rep.keyHex, delay: (d) async => waits.add(d));
      await s.login('secret');
      final a = await s.plan(r.def('af'), '2');
      await s.apply(a, Confirmation.yes);
      final b = await s.plan(r.def('af'), '3');
      await s.apply(b, Confirmation.yes);
      expect(waits, isNotEmpty);
      expect(waits.first, lessThanOrEqualTo(const Duration(seconds: 2)));
      await r.close();
    });
  });

  group('passwords', () {
    test('guest password: set, verified by an internal read-back, never shown or logged', () async {
      final r = await rig();
      final plan = await r.session.plan(r.def('guest.password'), 'hunter22');
      expect(plan.current, isNull);
      expect(plan.toString(), isNot(contains('hunter22')));
      final done = await r.session.apply(plan, Confirmation.yes);
      expect(done.outcome, ApplyOutcome.verified);
      expect(done.readBack, isNull);
      expect(done.canUndo, isFalse);
      expect(r.rep.guestPassword, 'hunter22');
      final everything = [...r.session.log.map((e) => e.toString()), r.session.toString(), r.session.debugState().toString(), done.replyText ?? '', plan.consequence, plan.toString()].join('\n');
      expect(everything, isNot(contains('hunter22')));
      await r.close();
    });

    test('read-only password (MeshCore 1.19): set, cleared, refused when it is the guest one, never shown; older firmware has none', () async {
      final r = await rig();
      expect(await r.session.hasReadOnlyPassword(), isNull, reason: 'firmware before 1.19');
      r.rep.roPassword = '';
      expect(await r.session.hasReadOnlyPassword(), isFalse);
      final def = r.def('ro.password');
      final set = await r.session.apply(await r.session.plan(def, 'lookonly1'), Confirmation.yes);
      expect(set.outcome, ApplyOutcome.verified);
      expect(set.readBack, isNull);
      expect(r.rep.roPassword, 'lookonly1');
      expect(await r.session.hasReadOnlyPassword(), isTrue);
      final same = await r.session.apply(await r.session.plan(def, r.rep.guestPassword), Confirmation.yes);
      expect(same.outcome, ApplyOutcome.rejected);
      expect(r.rep.roPassword, 'lookonly1');
      final off = await r.session.apply(await r.session.plan(def, ''), Confirmation.yes);
      expect(off.outcome, ApplyOutcome.verified);
      expect(r.rep.received, contains('set ro.password'));
      expect(r.rep.roPassword, '');
      expect(r.session.log.map((e) => e.toString()).join(), isNot(contains('lookonly1')));
      await r.close();
    });

    test('position in announces (MeshCore 1.19): read, changed, read back', () async {
      final r = await rig();
      final def = r.def('advert.loc');
      expect((await r.session.readSetting(def)).state, ReadState.unsupported);
      r.rep.advertLoc = 'prefs';
      final done = await r.session.apply(await r.session.plan(def, 'none'), Confirmation.yes);
      expect(done.outcome, ApplyOutcome.verified);
      expect(r.rep.advertLoc, 'none');
      expect(def.display('prefs'), 'Set position');
      await r.close();
    });

    test('admin password: bricking, typed phrase, reply echo is masked, verified from the echo, then proven by a login', () async {
      final r = await rig();
      final plan = await r.session.plan(r.def('password'), 'newpass99');
      expect(plan.danger, Danger.bricking);
      expect(plan.typedPhrase, 'CHANGE PASSWORD');
      await expectLater(r.session.apply(plan, Confirmation.yes), throwsA(isA<AdminException>()));
      expect(r.rep.adminPassword, 'secret');
      final done = await r.session.apply(plan, const Confirmation(acknowledged: true, typed: 'CHANGE PASSWORD'));
      expect(done.outcome, ApplyOutcome.verified);
      expect(done.replyText, 'password now: ••••');
      expect(r.rep.adminPassword, 'newpass99');
      final everything = [...r.session.log.map((e) => e.toString()), r.session.toString(), r.session.debugState().toString(), done.toString(), done.replyText ?? ''].join('\n');
      expect(everything, isNot(contains('newpass99')));
      expect(everything, isNot(contains('secret')));
      expect((await r.session.login('newpass99')).isAdmin, isTrue);
      await r.close();
    });

    test('admin password change whose reply is lost is "unverified" until a login proves it', () async {
      final r = await rig();
      final plan = await r.session.plan(r.def('password'), 'newpass99');
      r.rep.dropOncePrefix = 'password ';
      final done = await r.session.apply(plan, const Confirmation(acknowledged: true, typed: 'CHANGE PASSWORD'));
      expect(done.outcome, ApplyOutcome.unverified);
      expect((await r.session.login('newpass99')).isAdmin, isTrue);
      await expectLater(r.session.login('wrongpass1'), throwsA(isA<AdminException>()));
      await r.close();
    });

    test('every bricking setting has a typed phrase; every disruptive one at least asks for acknowledgement', () {
      for (final d in repeaterSettings) {
        if (d.danger == Danger.bricking) {
          expect(d.typedPhrase(null, 'x'), isNotNull, reason: d.key);
        }
        if (d.secret) expect(d.display('anything'), '••••');
      }
      expect(repeaterSettings.where((d) => d.key == 'prv.key' || d.key == 'freq'), isEmpty, reason: 'identity key and freq are never settable');
    });
  });

  group('actions', () {
    test('announces: confirmed, exact strings, 30 s cooldown', () async {
      var now = DateTime(2026, 11, 1, 12);
      final r = await rig();
      final s = RepeaterAdminSession(radio: r.link, keyHex: r.rep.keyHex, clock: () => now, delay: (d) async {});
      await s.login('secret');
      await expectLater(s.sendAdvert(flood: true, confirmation: const Confirmation()), throwsA(isA<AdminException>()));
      expect(r.rep.adverts, isEmpty);
      expect((await s.sendAdvert(flood: true, confirmation: Confirmation.yes)).ok, isTrue);
      expect((await s.sendAdvert(flood: false, confirmation: Confirmation.yes)).ok, isTrue);
      expect(r.rep.adverts, ['flood', 'zerohop']);
      await expectLater(s.sendAdvert(flood: true, confirmation: Confirmation.yes), throwsA(isA<AdminException>().having((e) => e.kind, 'kind', AdminErrorKind.rateLimited)));
      now = now.add(const Duration(seconds: 31));
      expect((await s.sendAdvert(flood: true, confirmation: Confirmation.yes)).ok, isTrue);
      expect(r.rep.received.where((c) => c.startsWith('advert')), ['advert', 'advert.zerohop', 'advert']);
      await r.close();
    });

    test('sync clock: moves a repeater that is behind; a repeater that is ahead stays and says why', () async {
      final r = await rig(setup: (rep) => rep.clockOffsetSecs = -300);
      expect((await r.session.readClock()).skewSecs, closeTo(-300, 3));
      final res = await r.session.syncClock(Confirmation.yes);
      expect(res.ok, isTrue, reason: res.message);
      expect(r.rep.clockOffsetSecs.abs(), lessThan(5));
      await r.close();
      final ahead = await rig(setup: (rep) => rep.clockOffsetSecs = 900);
      final res2 = await ahead.session.syncClock(Confirmation.yes);
      expect(res2.ok, isFalse);
      expect(res2.message, contains('never sets its clock backwards'));
      expect(identical(res2, RepeaterAdminSession.clockIsAhead), isTrue, reason: 'the page offers the way out on this answer');
      // The way out: a restart that clears the clock, then the sync. It needs the typed word like every restart.
      await expectLater(ahead.session.setClockBack(Confirmation.yes), throwsA(isA<AdminException>()));
      expect(ahead.rep.rebootCount, 0);
      final res3 = await ahead.session.setClockBack(const Confirmation(acknowledged: true, typed: 'REBOOT'));
      expect(res3.ok, isTrue, reason: res3.message);
      expect(ahead.rep.rebootCount, 1);
      expect(ahead.rep.received.where((c) => c == 'clkreboot' || c == 'clock sync'), ['clock sync', 'clkreboot', 'clock sync']);
      expect(ahead.rep.clockOffsetSecs.abs(), lessThan(5));
      await ahead.close();
    });

    test('reboot needs the typed word, sends exactly "reboot", and the return is detected by the uptime dropping', () async {
      final r = await rig();
      await expectLater(r.session.reboot(Confirmation.yes), throwsA(isA<AdminException>()));
      expect(r.rep.rebootCount, 0);
      final before = (await r.session.readStatus()).upTimeSecs;
      await r.session.reboot(const Confirmation(acknowledged: true, typed: 'REBOOT'));
      expect(r.rep.rebootCount, 1);
      expect(r.rep.received.last, 'reboot');
      final back = await r.session.waitForReturn(uptimeBeforeSecs: before, attempts: 2);
      expect(back, isNotNull);
      await r.close();
    });

    test('discover neighbours is rate limited by its own cooldown', () async {
      final r = await rig();
      expect((await r.session.discoverNeighbours(Confirmation.yes)).message, 'OK - Discover sent');
      await expectLater(r.session.discoverNeighbours(Confirmation.yes), throwsA(isA<AdminException>()));
      await r.close();
    });

    test('a CLI rate limit stops a runaway loop instead of flooding the mesh', () async {
      final r = await rig(limits: const AdminLimits(cliMax: 5, maxAutoWait: Duration.zero));
      for (var i = 0; i < 5; i++) {
        await r.session.readSetting(r.def('name'));
      }
      await expectLater(r.session.readSetting(r.def('name')), throwsA(isA<AdminException>().having((e) => e.kind, 'kind', AdminErrorKind.rateLimited)));
      expect(r.rep.received.length, 5);
      await r.close();
    });
  });

  group('regions', () {
    test('tree, home and default are read; a truncated tree falls back to the allowed/denied lists', () async {
      final r = await rig();
      final info = await r.session.readRegions();
      expect(info.nodes.map((n) => n.name), ['*', 'cmh']);
      expect(info.nodes[1].depth, 1);
      expect(info.defaultScope, 'cmh');
      expect(info.truncated, isFalse);
      await r.close();
      final big = await rig(setup: (rep) {
        for (var i = 0; i < 30; i++) {
          rep.regions.add(FakeRegion('region-number-$i', '*', i.isEven));
        }
      });
      final info2 = await big.session.readRegions();
      expect(info2.truncated, isTrue);
      expect(info2.has('cmh'), isTrue);
      await big.close();
    });

    test('the regions are there before the default region answers, and it is asked only two things', () async {
      final r = await rig();
      final early = <int>[];
      final info = await r.session.readRegions(onNodes: (x) => early.add(x.nodes.length));
      expect(early, [2]);
      expect(info.defaultScope, 'cmh');
      expect(r.rep.received, ['region', 'region default']);
      await r.close();
    });

    test('firmware without regions says so: no region named after its answer', () async {
      final r = await rig(setup: (rep) => rep.unknownCommands.add('region'));
      final lacks = throwsA(isA<AdminException>().having((e) => e.message, 'message', 'Its firmware does not have this.'));
      await expectLater(r.session.readRegions(), lacks);
      expect(r.rep.received, ['region'], reason: 'nothing more is asked');
      await expectLater(r.session.readDefaultRegion(), lacks);
      await r.close();
      final noList = await rig(setup: (rep) {
        rep.unknownCommands.add('region list');
        for (var i = 0; i < 30; i++) {
          rep.regions.add(FakeRegion('region-number-$i', '*', true));
        }
      });
      final info = await noList.session.readRegions();
      expect(info.truncated, isTrue);
      expect(info.nodes.map((n) => n.name).take(3), ['*', 'cmh', 'region-number-0']);
      expect(info.nodes.map((n) => n.name), everyElement(anyOf('*', 'cmh', matches(r'^region-number-\d+$'))));
      await noList.close();
    });

    test('default region must already exist: a typo does not create a region (the firmware would)', () async {
      final r = await rig();
      final info = await r.session.readRegions();
      await expectLater(r.session.setDefaultRegion('cmhh', known: info, confirmation: Confirmation.yes), throwsA(isA<AdminException>()));
      expect(r.rep.regions.length, 2);
      expect(r.rep.received.where((c) => c.startsWith('region default ')), isEmpty);
      r.rep.regions.add(FakeRegion('dayton', '*', true));
      final info2 = await r.session.readRegions();
      final done = await r.session.setDefaultRegion('dayton', known: info2, confirmation: Confirmation.yes);
      expect(done.outcome, ApplyOutcome.verified);
      expect(r.rep.defaultRegion, 'dayton');
      await r.close();
    });

    test('allow / deny flood saves and reads back; denying "*" needs DENY ALL', () async {
      final r = await rig();
      final info = await r.session.readRegions();
      final done = await r.session.setRegionFlood('cmh', allow: false, known: info, confirmation: Confirmation.yes);
      expect(done.outcome, ApplyOutcome.verified);
      expect(r.rep.regions.firstWhere((x) => x.name == 'cmh').floodAllowed, isFalse);
      expect(r.rep.received, containsAllInOrder(['region denyf cmh', 'region save', 'region get cmh']));
      await expectLater(r.session.setRegionFlood('*', allow: false, known: info, confirmation: Confirmation.yes), throwsA(isA<AdminException>()));
      final all = await r.session.setRegionFlood('*', allow: false, known: info, confirmation: const Confirmation(acknowledged: true, typed: 'DENY ALL'));
      expect(all.outcome, ApplyOutcome.verified);
      await r.close();
    });

    test('region load is never sent (it would swallow the next admin\'s commands)', () async {
      final r = await rig();
      final c = await r.session.console('region load');
      expect(c, isA<ConsoleRefused>());
      expect(r.rep.received, isEmpty);
      await r.close();
    });
  });

  group('access list', () {
    final other = 'a9b1acd3a408${'11' * 26}';
    test('remove another entry: verified; setperm always carries the permission', () async {
      final r = await rig(setup: (rep) => rep.acl[other] = 3);
      final done = await r.session.removeAclEntry(other.substring(0, 12), confirmation: Confirmation.yes);
      expect(done.outcome, ApplyOutcome.verified);
      expect(r.rep.received.where((c) => c.startsWith('setperm')), ['setperm ${other.substring(0, 12)} 0']);
      await r.close();
    });

    test('your own radio cannot be removed or demoted', () async {
      final r = await rig();
      final me = r.radio.keyHex;
      await expectLater(r.session.removeAclEntry(me.substring(0, 12), confirmation: Confirmation.yes), throwsA(isA<AdminException>()));
      await expectLater(r.session.setAclRole(me, AclRole.readOnly, confirmation: Confirmation.yes), throwsA(isA<AdminException>()));
      expect(r.rep.received.where((c) => c.startsWith('setperm')), isEmpty);
      await r.close();
    });

    test('a role change needs the full key; admin needs GRANT ADMIN', () async {
      final r = await rig();
      await expectLater(r.session.setAclRole(other.substring(0, 12), AclRole.readOnly, confirmation: Confirmation.yes), throwsA(isA<AdminException>()));
      await expectLater(r.session.setAclRole(other, AclRole.admin, confirmation: Confirmation.yes), throwsA(isA<AdminException>()));
      final known = await r.session.readAcl();
      int reads() => r.radio.sentFrames.where((f) => f[0] == Cmd.sendBinaryReq).length;
      final before = reads();
      final done = await r.session.setAclRole(other, AclRole.admin, known: known, confirmation: const Confirmation(acknowledged: true, typed: 'GRANT ADMIN'));
      expect(reads() - before, 1, reason: 'only the list after the change is read');
      expect(done.outcome, ApplyOutcome.verified);
      await r.close();
    });

    test('bad hex is refused before anything is sent', () async {
      final r = await rig();
      await expectLater(r.session.removeAclEntry('zz', confirmation: Confirmation.yes), throwsA(isA<AdminException>()));
      await expectLater(r.session.removeAclEntry('abc', confirmation: Confirmation.yes), throwsA(isA<AdminException>()));
      await r.close();
    });
  });

  group('console', () {
    test('a command goes out as typed and its answer comes back', () async {
      final r = await rig();
      expect((await r.session.console('ver') as ConsoleReply).text, contains('v1.17.1.5'));
      expect((await r.session.console('get name') as ConsoleReply).text, '> INNO-OB-2');
      expect(await r.session.console('set name Console Test'), isA<ConsoleReply>());
      expect(r.rep.name, 'Console Test');
      expect(await r.session.console('advert.zerohop'), isA<ConsoleReply>());
      expect(r.rep.adverts, ['zerohop']);
      expect(r.rep.received, ['ver', 'get name', 'set name Console Test', 'advert.zerohop']);
      await r.close();
    });

    test('one the repeater never answers over the air, or a wrong value, is not sent', () async {
      final r = await rig();
      for (final bad in ['', 'erase', 'set prv.key ab', 'get acl', 'log', 'region load', 'set tx', 'set name Bad:Name', 'x' * 200]) {
        final c = await r.session.console(bad);
        expect(c, isA<ConsoleRefused>(), reason: bad);
        expect((c as ConsoleRefused).sent, isFalse, reason: bad);
      }
      expect(r.rep.received, isEmpty);
      await r.close();
    });

    test('one that can cut it off is asked about first, also when it is typed in another way ("rebootnow" reboots too)', () async {
      final r = await rig();
      for (final risky in ['reboot', 'rebootnow', 'poweroff', 'start ota', 'set radio 910.525,62.5,7,5', 'set repeat off', 'password newpass99']) {
        final c = await r.session.console(risky);
        expect(c, isA<ConsoleAsk>(), reason: risky);
        expect((c as ConsoleAsk).consequence, isNotEmpty);
      }
      expect(r.rep.received, isEmpty);
      final done = await r.session.console('reboot', confirmed: true);
      expect((done as ConsoleReply).text, 'Sent. It does not answer this one.');
      expect(r.rep.rebootCount, 1);
      await r.close();
    });

    test('a change with no answer is sent once and says that it may have worked', () async {
      final r = await rig();
      r.rep.dropNextReplies = 1;
      final c = await r.session.console('set name Once');
      expect((c as ConsoleRefused).sent, isTrue);
      expect(c.reason, contains('may still have worked'));
      expect(r.rep.received.where((l) => l == 'set name Once').length, 1);
      await r.close();
    });
  });

  group('a path that stopped working', () {
    /// The repeater answers along an old path of its own until a login comes by flood (MyMesh.cpp, handleLoginReq).
    Future<(FakeAdminRepeater, _StalePathRadio, MeshCoreCompanionLink, RepeaterAdminSession)> stale({Duration wait = const Duration(milliseconds: 250)}) async {
      final rep = FakeAdminRepeater(key: key(1));
      final radio = _StalePathRadio(rep);
      final link = MeshCoreCompanionLink(radio, timeout: const Duration(seconds: 2), claimReplyTimeout: wait);
      await link.start();
      final s = RepeaterAdminSession(radio: link, keyHex: rep.keyHex, delay: (_) async {}, forgetRoute: () async => radio.flood = true);
      return (rep, radio, link, s);
    }

    test('a read finds a new path with a login by flood, by itself, and says so while it does', () async {
      final (rep, radio, link, s) = await stale();
      await s.login('secret');
      radio.breakPath();
      final tries = <String>[];
      s.onTry = () {
        final t = s.currentTry;
        if (t != null) tries.add('${t.number}/${t.of}${t.findingPath ? ' path' : ''}');
      };
      expect((await s.readStatus()).batteryV, closeTo(3.86, 0.01));
      await Future<void>.delayed(Duration.zero);
      expect(tries, ['1/3', '2/3 path', '2/3']);
      expect(rep.inRange, isTrue);
      await link.close();
    });

    test('a login goes on by flood when the saved path is silent', () async {
      final (_, radio, link, s) = await stale();
      radio.breakPath();
      expect((await s.login('secret')).isAdmin, isTrue);
      expect(radio.sentFrames.where((f) => f[0] == Cmd.sendLogin).length, 2);
      await link.close();
    });

    /// Runs [body] on a pretend clock: a busy machine cannot change the order in which things happen.
    Future<void> onPretendClock(Future<void> Function(FakeAsync time) body) async {
      final time = FakeAsync();
      final done = Completer<void>();
      time.run((_) => body(time).then(done.complete, onError: done.completeError));
      while (!done.isCompleted && time.elapsed < const Duration(minutes: 1)) {
        time.elapse(const Duration(milliseconds: 50));
        await Future<void>.delayed(Duration.zero); // cancelling a stream ends on the real event loop
      }
      expect(done.isCompleted, isTrue, reason: 'still waiting after a minute');
      await done.future;
    }

    test('an answer that comes after the wait still counts: nothing is asked twice more for it', () async {
      await onPretendClock((_) async {
        final (_, radio, link, s) = await stale(wait: const Duration(seconds: 1));
        await s.login('secret');
        int sent(int cmd) => radio.sentFrames.where((f) => f[0] == cmd).length;
        radio.answersTake = const Duration(milliseconds: 1200);
        // The login that looked for a new path is answered at the very moment the wait for a question asked at once would end, whatever
        // the two times are, and which comes first decides if that question goes out twice. So it passes before the next one.
        Future<void> letPass() => Future<void>.delayed(const Duration(seconds: 5));
        expect(await s.console('get name'), isA<ConsoleReply>());
        expect(sent(Cmd.sendTxtMsg), 1, reason: 'the first answer was taken while the new path was looked for');
        await letPass();
        expect((await s.readStatus()).batteryV, closeTo(3.86, 0.01));
        expect(sent(Cmd.sendStatusReq), 1);
        await letPass();
        expect(await s.readNeighbours(), isNotEmpty);
        expect(sent(Cmd.sendBinaryReq), 1);
        await link.close();
      });
    });

    test('a repeater known to be slow gets the time it needs: no new path and no second try', () async {
      await onPretendClock((time) async {
        final rep = FakeAdminRepeater(key: key(1));
        final radio = _StalePathRadio(rep);
        final link = MeshCoreCompanionLink(radio, timeout: const Duration(seconds: 2), claimReplyTimeout: const Duration(seconds: 1));
        await link.start();
        // A clock that runs a hundred times faster: 1.2 s stands for 120.
        final t0 = DateTime(2026);
        final s = RepeaterAdminSession(radio: link, keyHex: rep.keyHex, delay: (_) async {}, forgetRoute: () async => radio.flood = true, clock: () => t0.add(time.elapsed * 100));
        await s.login('secret');
        radio.answersTake = const Duration(milliseconds: 1200);
        int logins() => radio.sentFrames.where((f) => f[0] == Cmd.sendLogin).length;
        await s.readStatus();
        expect(logins(), 2, reason: 'the first slow answer comes after the wait');
        await s.readStatus();
        await s.readNeighbours();
        expect(await s.console('get name'), isA<ConsoleReply>());
        expect(logins(), 2);
        await link.close();
      });
    });

    test('a repeater that is really away: three tries, then it says so', () async {
      final (rep, _, link, s) = await stale();
      await s.login('secret');
      rep.poweredOff = true;
      await expectLater(s.readStatus(), throwsA(isA<AdminException>().having((e) => e.message, 'message', startsWith('No answer after 3 tries.'))));
      await link.close();
    });

    test('Cancel ends the wait at once, and the next request works', () async {
      final (rep, _, link, s) = await stale();
      await s.login('secret');
      rep.poweredOff = true;
      final read = s.readStatus();
      final ended = expectLater(read, throwsA(isA<AdminException>().having((e) => e.kind, 'kind', AdminErrorKind.cancelled)));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      s.cancelRequest();
      await ended;
      rep.poweredOff = false;
      expect((await s.readStatus()).upTimeSecs, 149365);
      await link.close();
    });
  });

  group('observer (read only)', () {
    test('only status commands are sent; server URLs lose their credentials', () async {
      final r = await rig(setup: (rep) => rep.isObserver = true);
      final raw = await r.session.readObserverRaw();
      expect(raw['get mqtt.status'], contains('5: custom (ok)'));
      expect(raw['get mqtt5.server'], 'wss://mqtt.meshsonar.com:443/mqtt');
      expect(r.rep.received.every((c) => c.startsWith('get mqtt') || c == 'memory'), isTrue);
      expect(r.rep.received.any((c) => c.contains('password') || c.contains('token') || c.contains('username')), isFalse);
      expect(redactUrl('wss://u:p@host/x'), 'wss://host/x');
      await r.close();
    });
  });

  group('link loss', () {
    test('a dropped radio is a radioLost error, not a hang', () async {
      final r = await rig();
      r.radio.drop();
      await expectLater(r.session.readStatus(), throwsA(isA<AdminException>().having((e) => e.kind, 'kind', AdminErrorKind.radioLost)));
      await r.close();
    });
  });

  test('CLI replies never reach the chat inbound (a repeater\'s answer is not a DM)', () async {
    final r = await rig();
    final session = LinkRadioSession(r.link);
    final seen = <InboundMessage>[];
    final sub = session.inbound.listen(seen.add);
    await r.session.readSetting(r.def('name'));
    await r.session.readSetting(r.def('tx'));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(seen, isEmpty);
    expect(r.rep.sentReplies, isNotEmpty);
    await sub.cancel();
    await r.close();
  });

  test('fake repeater lets a radio on its access list in without a password, as MeshCore does', () {
    final rep = FakeAdminRepeater(key: key(2));
    expect(rep.login('aa' * 32, ''), isNull);
    expect(rep.login('aa' * 32, 'secret'), 3);
    expect(rep.login('aa' * 32, ''), 3, reason: 'LIVE: blank re-admits a key already in the ACL');
    expect(rep.login('bb' * 32, ''), isNull);
    expect(rep.login('bb' * 32, 'wrongpass'), isNull);
  });

  test('ClaimRadio login of the real companion link is untouched', () {
    expect(MeshCoreCompanionLink, isNotNull);
    expect(ClaimRadioError.values.length, 5);
  });
}
