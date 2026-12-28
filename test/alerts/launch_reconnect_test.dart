import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/alerts/alert_prefs.dart';
import 'package:meshsonar/alerts/ble_lifecycle_log.dart';
import 'package:meshsonar/alerts/launch_reconnect.dart';
import 'package:meshsonar/alerts/saved_radios_store.dart';
import 'package:meshsonar/core/app_foreground.dart';
import 'package:meshsonar/radio/radio_api.dart';

class Rig {
  Rig({SavedRadiosStore? store}) : store = store ?? SavedRadiosStore(initial: const [SavedRadio(id: 'uuid-1', name: 'Radio One')]);
  final SavedRadiosStore store;
  AutoConnectMode mode = AutoConnectMode.always;
  final waits = <Duration>[];
  final tried = <String>[];
  final results = <bool>[];
  bool connected = false;
  bool blocked = false;
  final log = BleLifecycleLog(clock: () => DateTime(2026, 11, 1, 12));
  late final LaunchReconnect lr = LaunchReconnect(
    store: store,
    connect: (RadioDevice d) async {
      tried.add(d.id);
      final ok = results.isEmpty ? false : results.removeAt(0);
      if (ok) connected = true;
      return ok;
    },
    isConnected: () => connected,
    blocked: () => blocked,
    mode: () => mode,
    log: log,
    wait: (d) async => waits.add(d),
  );
}

void main() {
  test('connects to the remembered radio on the first try, after the one second wait', () async {
    final r = Rig()..results.add(true);
    final states = <LaunchReconnectState>[];
    r.lr.addListener(() => states.add(r.lr.state));
    await r.lr.run();
    expect(r.tried, ['uuid-1']);
    expect(r.waits.single, const Duration(seconds: 1));
    expect(r.lr.state, LaunchReconnectState.connected);
    expect(states, containsAllInOrder([LaunchReconnectState.waiting, LaunchReconnectState.connecting, LaunchReconnectState.connected]));
  });

  test('status text names the radio while trying, and says what to check when it gave up', () async {
    final r = Rig();
    final texts = <String?>[];
    r.lr.addListener(() => texts.add(r.lr.statusText));
    await r.lr.run();
    expect(texts, contains('Reconnecting to Radio One…'));
    expect(r.lr.state, LaunchReconnectState.gaveUp);
    expect(r.lr.statusText, contains('Could not reach Radio One'));
    expect(r.tried, hasLength(8));
    expect(r.waits.map((d) => d.inSeconds), [1, 3, 6, 10, 15, 20, 30, 30], reason: 'about two minutes in all');
  });

  test('succeeds on a later try', () async {
    final r = Rig()..results.addAll([false, false, true]);
    await r.lr.run();
    expect(r.tried, hasLength(3));
    expect(r.lr.state, LaunchReconnectState.connected);
  });

  test('nothing saved -> does nothing', () async {
    final r = Rig();
    await r.store.forget('uuid-1');
    await r.lr.run();
    expect(r.tried, isEmpty);
    expect(r.lr.state, LaunchReconnectState.idle);
  });

  test('radio released on purpose (auto-connect held) -> no automatic reconnect; the radio stays saved', () async {
    final r = Rig();
    await r.store.holdAutoConnect();
    await r.lr.run(reason: 'foreground');
    await r.lr.run();
    expect(r.tried, isEmpty);
    expect(r.store.radios, hasLength(1));
    expect(r.log.entries.map((e) => e.detail), contains('skip (launch): released on purpose'));
  });

  test('a nickname is what the status line says', () async {
    final r = Rig();
    await r.store.setNickname('uuid-1', 'Truck');
    final texts = <String?>[];
    r.lr.addListener(() => texts.add(r.lr.statusText));
    await r.lr.run();
    expect(texts, contains('Reconnecting to Truck…'));
  });

  test('at launch: connects to the starred radio, not merely the most recent one', () async {
    final at = DateTime(2026, 11, 1, 12);
    final r = Rig(
        store: SavedRadiosStore(initial: [
      SavedRadio(id: 'uuid-1', name: 'Radio One', lastConnected: at),
      SavedRadio(id: 'uuid-2', name: 'Radio Two', lastConnected: at.add(const Duration(hours: 1))),
    ], starredId: 'uuid-1', starPinned: true))
      ..results.add(true);
    await r.lr.run();
    expect(r.tried, ['uuid-1']);
  });

  group('Auto-connect modes', () {
    test('Always: launch connects; foreground connects after a drop', () async {
      final r = Rig()..results.addAll([true, true]);
      await r.lr.run(reason: 'launch');
      expect(r.tried, ['uuid-1']);
      r.connected = false;
      await r.lr.onForeground();
      expect(r.tried, ['uuid-1', 'uuid-1']);
    });

    test('Off: neither launch nor foreground connects, and nothing is shown', () async {
      final r = Rig()..mode = AutoConnectMode.off;
      r.results.add(true);
      final states = <LaunchReconnectState>[];
      r.lr.addListener(() => states.add(r.lr.state));
      await r.lr.run(reason: 'launch');
      await r.lr.onForeground();
      expect(r.tried, isEmpty);
      expect(states, isEmpty);
      expect(r.lr.statusText, isNull);
      expect(r.log.entries.map((e) => e.detail), contains('skip (launch): auto-connect Off'));
    });

    test('Off: the Reconnect button still works (the person asked)', () async {
      final r = Rig()..mode = AutoConnectMode.off;
      r.results.add(true);
      await r.lr.run(reason: 'button');
      expect(r.tried, ['uuid-1']);
      expect(r.lr.state, LaunchReconnectState.connected);
    });

    test('a press after a disconnect on purpose connects again, and auto-connect has the radio back', () async {
      for (final reason in ['button', 'carplay']) {
        final r = Rig();
        await r.store.holdAutoConnect();
        await r.lr.run(reason: 'foreground');
        expect(r.tried, isEmpty);
        r.results.add(true);
        await r.lr.run(reason: reason);
        expect(r.tried, ['uuid-1'], reason: reason);
        expect(r.store.autoConnectHeld, isFalse);
      }
    });

    group('Connect in the car', () {
      test('released on purpose: connects', () async {
        final r = Rig();
        r.lr.cancel();
        await r.store.holdAutoConnect();
        r.results.add(true);
        expect(await r.lr.askedFor(), AskedConnect.connected);
        expect(r.tried, ['uuid-1']);
      });

      test('no saved radio says so, without a try', () async {
        final r = Rig();
        await r.store.forget('uuid-1');
        expect(await r.lr.askedFor(), AskedConnect.noRadio);
        expect(r.tried, isEmpty);
      });

      test('answers after the first try that fails; the tries go on', () async {
        final r = Rig()..results.addAll([false, true]);
        expect(await r.lr.askedFor(), AskedConnect.noAnswer);
        await pumpEventQueue();
        expect(r.tried, hasLength(2));
        expect(r.connected, isTrue);
      });

      test('a loop in a long wait tries at once', () {
        fakeAsync((a) {
          final tried = <String>[];
          var connected = false;
          final lr = LaunchReconnect(
            store: SavedRadiosStore(initial: const [SavedRadio(id: 'uuid-1', name: 'Radio One')]),
            connect: (d) async {
              tried.add(d.id);
              return connected = tried.length == 5;
            },
            isConnected: () => connected,
            holdInBackground: false,
          );
          unawaited(lr.run());
          a.elapse(const Duration(seconds: 22)); // tries at 1, 4, 10 and 20 s; the next one is due at 35 s
          expect(tried, hasLength(4));
          AskedConnect? got;
          unawaited(lr.askedFor().then((v) => got = v));
          a.elapse(const Duration(milliseconds: 100));
          expect(tried, hasLength(5));
          expect(got, AskedConnect.connected);
        });
      });

      test('a try that stays open answers within 15 s and is not cut short', () {
        fakeAsync((a) {
          final open = Completer<bool>();
          var connected = false, tries = 0;
          final lr = LaunchReconnect(
            store: SavedRadiosStore(initial: const [SavedRadio(id: 'uuid-1', name: 'Radio One')]),
            connect: (d) {
              tries++;
              return open.future;
            },
            isConnected: () => connected,
            holdInBackground: false,
          );
          unawaited(lr.run());
          a.elapse(const Duration(seconds: 60));
          AskedConnect? got;
          unawaited(lr.askedFor().then((v) => got = v));
          a.elapse(const Duration(seconds: 14));
          expect(got, isNull);
          a.elapse(const Duration(seconds: 2));
          expect(got, AskedConnect.stillTrying);
          expect(tries, 1);
          connected = true;
          open.complete(true);
          a.flushMicrotasks();
          expect(lr.state, LaunchReconnectState.connected);
        });
      });
    });

    test('switching to Off clears "Could not reach" and stops a running loop', () async {
      final r = Rig();
      await r.lr.run();
      expect(r.lr.state, LaunchReconnectState.gaveUp);
      r.mode = AutoConnectMode.off;
      r.lr.modeChanged();
      expect(r.lr.state, LaunchReconnectState.idle);
      expect(r.lr.statusText, isNull);

      final b = Rig();
      var waits = 0;
      late LaunchReconnect lr;
      lr = LaunchReconnect(
        store: b.store,
        connect: (d) async => false,
        isConnected: () => false,
        mode: () => b.mode,
        wait: (d) async {
          if (++waits == 2) {
            b.mode = AutoConnectMode.off;
            lr.modeChanged();
          }
        },
      );
      await lr.run();
      expect(waits, 2);
      expect(lr.state, LaunchReconnectState.idle);
    });

    test('switching to On leaves a running loop alone', () async {
      final r = Rig();
      await r.lr.run();
      r.mode = AutoConnectMode.always;
      r.lr.modeChanged();
      expect(r.lr.state, LaunchReconnectState.gaveUp);
    });
  });

  group('build 77 (round 5 R1): "Could not reach" goes once a radio is connected, and can be dismissed', () {
    test('a radio connected by hand after the loop gave up clears the state', () async {
      final r = Rig();
      await r.lr.run();
      expect(r.lr.state, LaunchReconnectState.gaveUp);
      expect(r.lr.statusText, isNotNull);
      r.lr.radioConnected();
      expect(r.lr.state, LaunchReconnectState.idle);
      expect(r.lr.statusText, isNull);
      expect(r.log.entries.map((e) => e.detail), contains('cleared: a radio is connected'));
    });

    test('radioConnected while idle or trying changes nothing', () async {
      final r = Rig();
      r.lr.radioConnected();
      expect(r.lr.state, LaunchReconnectState.idle);
    });

    test('Dismiss clears the line; the Reconnect button still works after it', () async {
      final r = Rig();
      await r.lr.run();
      expect(r.lr.state, LaunchReconnectState.gaveUp);
      r.lr.dismiss();
      expect(r.lr.state, LaunchReconnectState.idle);
      expect(r.lr.statusText, isNull);
      r.results.add(true);
      await r.lr.run(reason: 'button');
      expect(r.lr.state, LaunchReconnectState.connected);
    });
  });

  test('already connected, or blocked (driving / manual connect running) -> does not try', () async {
    final a = Rig()..connected = true;
    await a.lr.run();
    expect(a.tried, isEmpty);
    final b = Rig()..blocked = true;
    await b.lr.run();
    expect(b.tried, isEmpty);
  });

  test('someone connects while it waits -> it stops without a second connect', () async {
    final r = Rig();
    final lr = LaunchReconnect(
      store: r.store,
      connect: (d) async {
        r.tried.add(d.id);
        return true;
      },
      isConnected: () => r.connected,
      wait: (d) async => r.connected = true, // the person connected by hand during the wait
    );
    await lr.run();
    expect(r.tried, isEmpty);
    expect(lr.state, LaunchReconnectState.connected);
  });

  test('cancel (the person disconnected) stops the loop', () async {
    final r = Rig();
    late LaunchReconnect lr;
    var waits = 0;
    lr = LaunchReconnect(
      store: r.store,
      connect: (d) async => false,
      isConnected: () => false,
      wait: (d) async {
        if (++waits == 2) lr.cancel();
      },
    );
    await lr.run();
    expect(waits, 2);
    expect(lr.state, LaunchReconnectState.idle);
  });

  test('a throwing connect counts as a failed try', () async {
    final r = Rig();
    final lr = LaunchReconnect(
      store: r.store,
      connect: (d) async => throw StateError('boom'),
      isConnected: () => false,
      wait: (d) async {},
      maxAttempts: 2,
    );
    await lr.run();
    expect(lr.state, LaunchReconnectState.gaveUp);
  });

  test('coming back to the front retries after it had given up; concurrent runs join', () async {
    final r = Rig();
    await r.lr.run();
    expect(r.lr.state, LaunchReconnectState.gaveUp);
    r.results.add(true);
    await r.lr.onForeground();
    expect(r.lr.state, LaunchReconnectState.connected);
    // connected: foreground does nothing
    final before = r.tried.length;
    await r.lr.onForeground();
    expect(r.tried.length, before);
  });

  test('build 90: a drop while the app runs reconnects by itself (Always); not when Off or released on purpose', () async {
    final r = Rig()..results.add(true);
    await r.lr.onDropped();
    expect(r.tried, ['uuid-1']);
    expect(r.lr.state, LaunchReconnectState.connected);

    final off = Rig()
      ..mode = AutoConnectMode.off
      ..results.add(true);
    await off.lr.onDropped();
    expect(off.tried, isEmpty);

    final held = Rig()..results.add(true);
    await held.store.holdAutoConnect();
    await held.lr.onDropped();
    expect(held.tried, isEmpty, reason: 'the person disconnected on purpose');

    final cancelled = Rig()..results.add(true);
    cancelled.lr.cancel(); // the person pressed Disconnect; the store's hold is still being written
    await cancelled.lr.onDropped();
    expect(cancelled.tried, isEmpty, reason: 'a Disconnect is never undone by the drop it causes');
    cancelled.lr.radioConnected(); // connected again by hand: later drops reconnect again
    cancelled.connected = false;
    await cancelled.lr.onDropped();
    expect(cancelled.tried, ['uuid-1']);

    final busy = Rig()
      ..blocked = true
      ..results.add(true);
    await busy.lr.onDropped();
    expect(busy.tried, isEmpty, reason: "a drive's own reconnect loop or a manual connect is running");
  });

  test('a radio picked by hand that drops comes back itself, not the starred one; a new start of the app goes to the starred one', () async {
    final r = Rig();
    await r.store.pinStar('uuid-1');
    await r.store.recordConnect(id: 'uuid-2', name: 'Radio Two');
    expect(r.store.starredId, 'uuid-1', reason: 'the choice of the person stays');
    r.results.add(true);
    await r.lr.onDropped();
    expect(r.tried, ['uuid-2']);
    // the same saved list after a restart
    final again = SavedRadiosStore(initial: r.store.radios, starredId: 'uuid-1', starPinned: true);
    expect(again.autoConnectTarget?.id, 'uuid-1');
    // forgotten meanwhile: back to the starred one
    await r.store.forget('uuid-2');
    expect(r.store.autoConnectTarget?.id, 'uuid-1');
  });

  test('the attempts are written to the lifecycle log', () async {
    final r = Rig()..results.add(true);
    await r.lr.run();
    expect(r.log.entries.map((e) => e.detail), containsAll(['start (launch) radio="Radio One"', 'try 1', 'connected after 1 try']));
  });


  group('2026-12-20: after the quick tries it keeps trying, so a radio that comes back later is read again', () {
    test('gave up after two minutes, the radio answers 3 minutes later: connected without the person doing anything', () {
      fakeAsync((fa) {
        final r = Rig();
        r.lr.run();
        fa.flushMicrotasks();
        expect(r.lr.state, LaunchReconnectState.gaveUp);
        expect(r.lr.watching, isTrue);
        expect(r.tried, hasLength(8));
        fa.elapse(const Duration(seconds: 60));
        expect(r.tried, hasLength(9), reason: 'one slow try a minute');
        fa.elapse(const Duration(seconds: 60));
        expect(r.tried, hasLength(10));
        r.results.add(true); // the radio is back in range
        fa.elapse(const Duration(seconds: 60));
        expect(r.tried, hasLength(11));
        expect(r.lr.state, LaunchReconnectState.connected);
        expect(r.lr.watching, isFalse);
        expect(r.log.entries.map((e) => e.detail), containsAll(['keeps trying every 60 s', 'connected: the radio is back']));
        fa.elapse(const Duration(minutes: 5));
        expect(r.tried, hasLength(11), reason: 'no tries once connected');
      });
    });

    test('Dismiss hides the line but the slow tries go on', () {
      fakeAsync((fa) {
        final r = Rig();
        r.lr.run();
        fa.flushMicrotasks();
        r.lr.dismiss();
        expect(r.lr.statusText, isNull);
        r.results.add(true);
        fa.elapse(const Duration(seconds: 60));
        expect(r.lr.state, LaunchReconnectState.connected);
      });
    });

    test('stops for: the person disconnecting, auto-connect Off, a radio connected another way; skips while blocked', () {
      fakeAsync((fa) {
        final a = Rig();
        a.lr.run();
        fa.flushMicrotasks();
        a.lr.cancel();
        fa.elapse(const Duration(minutes: 5));
        expect(a.tried, hasLength(8));
        expect(a.lr.watching, isFalse);

        final b = Rig();
        b.lr.run();
        fa.flushMicrotasks();
        b.mode = AutoConnectMode.off;
        b.lr.modeChanged();
        fa.elapse(const Duration(minutes: 5));
        expect(b.tried, hasLength(8));

        final c = Rig();
        c.lr.run();
        fa.flushMicrotasks();
        c.connected = true;
        c.lr.radioConnected();
        fa.elapse(const Duration(minutes: 5));
        expect(c.tried, hasLength(8));

        final d = Rig();
        d.lr.run();
        fa.flushMicrotasks();
        d.blocked = true; // a drive's own reconnect is running
        fa.elapse(const Duration(minutes: 3));
        expect(d.tried, hasLength(8));
        d.blocked = false;
        fa.elapse(const Duration(seconds: 60));
        expect(d.tried, hasLength(9));
        d.lr.cancel();
      });
    });

    test('auto-connect Off: the Reconnect button gives up after its tries and does not keep trying', () {
      fakeAsync((fa) {
        final r = Rig()..mode = AutoConnectMode.off;
        r.lr.run(reason: 'button');
        fa.flushMicrotasks();
        expect(r.lr.state, LaunchReconnectState.gaveUp);
        expect(r.lr.watching, isFalse);
        fa.elapse(const Duration(minutes: 5));
        expect(r.tried, hasLength(8));
      });
    });
  });

  group('lifecycle log survives a restart', () {
    test('lines written before the "kill" are read back after it', () async {
      final dir = await Directory.systemTemp.createTemp('blelog');
      addTearDown(() => dir.delete(recursive: true));
      final f = File('${dir.path}/ble.log');
      final a = BleLifecycleLog(file: f, clock: () => DateTime.utc(2026, 11, 1, 9, 30, 5));
      a.add('lifecycle', 'paused');
      a.setForeground(false);
      a.add('inbound', 'message persisted');
      final b = BleLifecycleLog(file: f, clock: () => DateTime.utc(2026, 11, 1, 9, 40));
      await b.load();
      b.add('launch', 'process started');
      expect(b.entries.map((e) => e.kind), ['lifecycle', 'inbound', 'launch']);
      expect(b.entries[1].foreground, isFalse);
      expect(b.entries[0].line, '2026-11-01 09:30:05 fg lifecycle paused');
      expect(b.export(header: 'H').split('\n').first, 'H');
    });
  });

  group('prefs', () {
    test('defaults: on, sound on, text hidden, quiet hours off; survive a restart', () async {
      final dir = await Directory.systemTemp.createTemp('alertprefs');
      addTearDown(() => dir.delete(recursive: true));
      final f = File('${dir.path}/p.json');
      final a = AlertPrefs(f);
      expect(a.enabled && a.sound && !a.showText && !a.quiet.enabled && !a.asked && !a.iosWakeKeeper, isTrue);
      await a.setShowText(true);
      await a.setQuiet(const QuietHours(enabled: true, startMinute: 60, endMinute: 120));
      await a.markAsked();
      await a.setIosWakeKeeper(true);
      expect(a.autoConnect, AutoConnectMode.always, reason: 'default: the behaviour before the setting existed');
      await a.setAutoConnect(AutoConnectMode.off);
      final b = AlertPrefs(f);
      await b.load();
      expect(b.showText && b.asked && b.iosWakeKeeper, isTrue);
      expect(b.autoConnect, AutoConnectMode.off);
      expect(b.quiet.enabled, isTrue);
      expect(b.quiet.startMinute, 60);
    });

    test('build 77: a file saved with "At launch only" reads as On; iPhone ignores the saved sound and quiet hours', () async {
      final dir = await Directory.systemTemp.createTemp('alertprefs');
      addTearDown(() => dir.delete(recursive: true));
      final f = File('${dir.path}/p.json')
        ..writeAsStringSync('{"autoConnect":"launch","sound":false,"quiet":{"enabled":true,"start":60,"end":120}}');
      final android = AlertPrefs(f, false);
      await android.load();
      expect(android.autoConnect, AutoConnectMode.always);
      expect(android.sound, isFalse);
      expect(android.quiet.enabled, isTrue);
      final iphone = AlertPrefs(f, true);
      await iphone.load();
      expect(iphone.systemSoundAndQuiet, isTrue);
      expect(iphone.sound, isTrue, reason: 'the phone\'s own per-app Sounds decide');
      expect(iphone.quiet.enabled, isFalse, reason: 'Focus decides');
      await iphone.setShowText(true);
      final again = AlertPrefs(f, false);
      await again.load();
      expect(again.sound, isFalse, reason: 'the saved values are kept for Android');
      expect(again.quiet.enabled, isTrue);
    });

    test('a damaged file falls back to defaults', () async {
      final dir = await Directory.systemTemp.createTemp('alertprefs');
      addTearDown(() => dir.delete(recursive: true));
      final f = File('${dir.path}/p.json')..writeAsStringSync('{not json');
      final a = AlertPrefs(f);
      await a.load();
      expect(a.enabled, isTrue);
      expect(a.showText, isFalse);
    });

    test('quiet hours window maths, same-day and across midnight', () {
      const day = QuietHours(enabled: true, startMinute: 13 * 60, endMinute: 15 * 60);
      expect(day.contains(DateTime(2026, 1, 1, 14)), isTrue);
      expect(day.contains(DateTime(2026, 1, 1, 15)), isFalse);
      expect(const QuietHours(startMinute: 0, endMinute: 1439).contains(DateTime(2026, 1, 1, 5)), isFalse, reason: 'disabled');
    });

    test('an unknown auto-connect value falls back to Always', () {
      expect(AutoConnectMode.fromId('bogus'), AutoConnectMode.always);
      expect(AutoConnectMode.fromId('off'), AutoConnectMode.off);
      expect(AutoConnectMode.fromId('launch'), AutoConnectMode.always, reason: 'build 76 "At launch only" reads as On (one switch since build 77)');
    });
  });

  test('iPhone: leaving the app makes a try at once; coming back while it is open does not end the slow tries', () {
    fakeAsync((t) {
      AppForeground.debugReset();
      final open = <Completer<bool>>[];
      final lr = LaunchReconnect(
        store: SavedRadiosStore(initial: const [SavedRadio(id: 'uuid-1', name: 'Radio One')]),
        connect: (d) {
          open.add(Completer<bool>());
          return open.last.future;
        },
        isConnected: () => false,
        wait: (_) async {},
        maxAttempts: 1,
        holdInBackground: true,
      );
      lr.run();
      t.flushMicrotasks();
      open.single.complete(false);
      t.flushMicrotasks();
      expect(lr.watching, isTrue);
      AppForeground.set(false);
      t.flushMicrotasks();
      expect(open, hasLength(2), reason: 'not after the rest of the minute, when iOS has stopped the app');
      t.elapse(const Duration(hours: 1));
      expect(open, hasLength(2), reason: 'one open try is enough');
      AppForeground.set(true);
      lr.onForeground();
      t.flushMicrotasks();
      expect(lr.watching, isTrue);
      expect(open, hasLength(2));
      open.last.complete(true);
      t.flushMicrotasks();
      expect(lr.state, LaunchReconnectState.connected);
      expect(lr.watching, isFalse);
      lr.dispose();
      AppForeground.debugReset();
    });
  });

  group('a restart ordered from the app', () {
    test('auto-connect Off: the radio comes back by itself, once', () async {
      final r = Rig()..results.addAll([false, true]);
      r.mode = AutoConnectMode.off;
      r.lr.radioConnected();
      r.lr.radioRestarts();
      await r.lr.onDropped();
      expect(r.tried, hasLength(2));
      expect(r.lr.state, LaunchReconnectState.connected);

      // The next drop is a drop: Off means Off again.
      r.connected = false;
      await r.lr.onDropped();
      expect(r.tried, hasLength(2));
    });

    test('Off: the other listener asking first does not lose it', () async {
      final r = Rig()..results.add(true);
      r.mode = AutoConnectMode.off;
      r.lr.radioRestarts();
      await Future.wait([r.lr.run(reason: 'foreground'), r.lr.onDropped()]);
      expect(r.tried, hasLength(1));
      expect(r.connected, isTrue);
    });

    test('the person disconnects meanwhile, or the time is over: nothing', () async {
      final r = Rig()..mode = AutoConnectMode.off;
      r.lr.radioRestarts();
      r.lr.cancel();
      await r.lr.onDropped();
      r.lr.radioConnected();
      r.lr.radioRestarts(within: Duration.zero);
      await r.lr.onDropped();
      expect(r.tried, isEmpty);
    });
  });
}
