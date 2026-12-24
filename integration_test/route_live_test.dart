// Set route on a real radio over Wi-Fi: writes a two-repeater route to one contact through the app's own code, reads it back, resets it,
// and puts the old route back whatever happened. Sends no message and changes nothing else on the radio. Prints PASS or FAIL per check,
// never a key.
//
//   flutter test integration_test/route_live_test.dart -d <udid> --dart-define=RADIO_HOST=192.168.1.50
//
// ignore_for_file: avoid_print
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:meshsonar/app/app_state.dart';
import 'package:meshsonar/app/chat_wiring.dart';
import 'package:meshsonar/main.dart' as app;
import 'package:meshsonar/radio/companion_link.dart';
import 'package:meshsonar/radio/inbound.dart';
import 'package:meshsonar/radio/path_tools.dart';
import 'package:meshsonar/radio/radio_api.dart';
import 'package:meshsonar/ui/app.dart';

import 'chat_harness.dart';
import 'screens.dart';

const _host = String.fromEnvironment('RADIO_HOST');
const _port = int.fromEnvironment('RADIO_PORT', defaultValue: 5000);

/// Everything of a contact except its route.
bool _sameRest(RadioContact a, RadioContact b) =>
    a.publicKeyHex == b.publicKeyHex && a.type == b.type && a.flags == b.flags && a.name == b.name && a.lastAdvert == b.lastAdvert && a.lat == b.lat && a.lon == b.lon;

int _used(RadioContact c) => c.outPathLen < 0 || c.outPathLen == 0xFF ? 0 : (c.outPathLen & 0x3F) * ((c.outPathLen >> 6) + 1);

bool _sameRoute(RadioContact a, RadioContact b) => a.outPathLen == b.outPathLen && listEquals(a.outPath.take(_used(a)).toList(), b.outPath.take(_used(b)).toList());

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a route on a real radio', (t) async {
    if (_host.isEmpty) {
      print('NOTE no RADIO_HOST given, nothing to do');
      print('VERIFY_DONE');
      return;
    }
    await runHarness('route', () async {
      await app.main();
      if (await waitFor(t, find.text('Skip'), timeout: const Duration(seconds: 10))) {
        for (var i = 0; i < 4; i++) {
          await t.tap(find.byKey(const Key('onboarding-next')));
          await pumpFor(t, const Duration(milliseconds: 600));
        }
      }
      final keep = find.byKey(const Key('telemetry-keep'));
      if (await waitFor(t, keep, timeout: const Duration(seconds: 6))) {
        await t.tap(keep);
        await pumpFor(t, const Duration(seconds: 1));
      }
      final state = AppScope.of(t.element(find.byType(Scaffold).first));
      final device = RadioDevice(id: 'tcp:$_host:$_port', name: 'Radio at $_host');
      if (!await state.connect(device, RadioKind.bluetooth)) throw StateError('no connection: ${state.connectError}');
      await closeAntennaSheet(t);
      final link = state.radioSessions.link! as MeshCoreCompanionLink;
      final end = DateTime.now().add(const Duration(minutes: 3));
      while (!link.sync.caughtUp && DateTime.now().isBefore(end)) {
        await pumpFor(t, const Duration(milliseconds: 250));
      }
      final manager = ChatWiring.controller.value!.service.contacts;
      await manager.syncNow();

      final all = (await link.getContacts()).contacts;
      if (all.length < 3) throw StateError('needs 3 contacts on the radio, it has ${all.length}');
      final mode = state.radioSession?.companionDetails?.pathHashMode ?? 0;
      final size = mode < 0 || mode > 2 ? 1 : mode + 1;
      final target = all.firstWhere((c) => c.type == 1, orElse: () => all.first);
      final others = [...all.where((c) => c.type == 2), ...all.where((c) => c.type != 2)].where((c) => c.publicKeyHex != target.publicKeyHex);
      final route = PathRoute(size, [for (final c in others.take(2)) decodeHexPrefix(c.publicKeyHex, size)]);

      final before = (await link.getContactByKey(target.publicKeyHex))!;
      note('contact "${before.name}", route before: ${before.outPathLen == 0xFF ? 'unknown' : '${before.outPathLen & 0x3F} hops'}, $size-byte path hashes');
      var ok = true;
      void check(String what, bool good) {
        ok = ok && good;
        print('${good ? 'PASS' : 'FAIL'} $what');
      }

      try {
        final why = await manager.setRoute(target.publicKeyHex, route);
        final set = await link.getContactByKey(target.publicKeyHex);
        check('1a the radio holds the two-repeater route${why == null ? '' : ' ($why)'}',
            why == null && set != null && decodePath(set.outPathLen, set.outPath) == route);
        check('1b name, flags, last announce and position unchanged', set != null && _sameRest(before, set));
        final reset = await link.resetContactPath(target.publicKeyHex);
        final none = await link.getContactByKey(target.publicKeyHex);
        check('2 after Reset route the radio says unknown', reset && none != null && none.outPathLen == 0xFF);
      } finally {
        await link.addOrUpdateContact(before);
        final back = await link.getContactByKey(target.publicKeyHex);
        check('3 the old route is back, and the rest of the contact with it', back != null && _sameRoute(before, back) && _sameRest(before, back));
      }
      if (!ok) throw StateError('a check failed');
      note('all checks passed');
    }, limit: const Duration(minutes: 8));
  }, timeout: const Timeout(Duration(minutes: 10)));
}
