// Builder B: Owner link against the fake radio, and every B screen at large text.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/ui/app.dart';
import 'package:meshsonar/ui/msradio/ms_b_firmware_screen.dart';
import 'package:meshsonar/ui/msradio/ms_b_map_pack_screen.dart';
import 'package:meshsonar/ui/msradio/ms_b_owner_screen.dart';
import 'package:meshsonar/ui/msradio/ms_b_screen_sounds_screen.dart';
import 'package:meshsonar/ui/msradio/ms_sections.dart';

import '../fakes.dart' show Harness;
import 'ms_b_test_kit.dart';

const String _other = '5f0a11b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e';

void main() {
  group('Owner link', () {
    forBothThemes((b) {
      testWidgets('renders the fixture state and the explanation (${b.name})', (t) async {
        msBPhone(t);
        final rig = await MsBRig.paired(t);
        await msBPump(t, MsBOwnerScreen(c: rig.c, radioProofOffered: true, knownRadios: const []), b: b);
        expect(find.byKey(const Key('msb-owner')), findsOneWidget);
        expect(find.text('Not linked'), findsOneWidget);
        expect(find.byKey(const Key('msb-owner-explain')), findsOneWidget);
        expect(find.textContaining('Tools › My observers'), findsOneWidget);
        await msBEnd(t, rig);
      });
    });

    testWidgets('hidden, with no request, when the server does not offer radio proof', (t) async {
      msBPhone(t);
      final rig = await MsBRig.paired(t);
      await msBPump(t, MsBOwnerScreen(c: rig.c, radioProofOffered: false));
      expect(find.byKey(const Key('msb-owner-hidden')), findsOneWidget);
      expect(find.byKey(const Key('msb-owner')), findsNothing);
      expect(rig.r.requests, isEmpty);
      await msBEnd(t, rig);
    });

    testWidgets('reads the capability from the app: off by default (no site config)', (t) async {
      msBPhone(t);
      final rig = await MsBRig.paired(t);
      final h = Harness();
      expect(h.state.radioProofOffered, isFalse);
      await msBPump(t, AppScope(state: h.state, child: msSectionScreen(MsSection.owner, rig.c)!));
      expect(find.byKey(const Key('msb-owner-hidden')), findsOneWidget);
      expect(rig.r.requests, isEmpty);
      await msBEnd(t, rig);
    });

    testWidgets('Link lists the person\'s radios without this radio, sends POST /owner; Remove link asks and clears', (t) async {
      msBPhone(t);
      final rig = await MsBRig.paired(t);
      await msBPump(
          t,
          MsBOwnerScreen(c: rig.c, radioProofOffered: true, knownRadios: [
            MsBKnownRadio(key: rig.r.keyHex, label: 'This radio'),
            const MsBKnownRadio(key: _other, label: 'KE4BFI Base', detail: 'Key 5f0a11b2'),
          ]));
      await msBTap(t, find.byKey(const Key('msb-owner-link')));
      expect(find.byKey(const Key('msb-owner-pick')), findsOneWidget);
      expect(find.text('This radio'), findsNothing);
      await msBTap(t, find.text('KE4BFI Base'));
      expect(rig.api, contains('POST /owner'));
      expect(rig.bodies.last, 'key=$_other&name=KE4BFI+Base');
      expect(rig.r.ownerKey, _other);
      expect(find.text('Linked to KE4BFI Base'), findsOneWidget);
      await msBTap(t, find.byKey(const Key('msb-owner-clear')));
      expect(find.byKey(const Key('msb-confirm-owner-clear')), findsOneWidget);
      await msBTap(t, find.byKey(const Key('msb-confirm-owner-clear-ok')));
      expect(rig.api, contains('POST /owner/clear'));
      expect(rig.r.ownerKey, isNull);
      expect(find.text('Not linked'), findsOneWidget);
      await msBEnd(t, rig);
    });

    testWidgets('no known radios: says how to prove one', (t) async {
      msBPhone(t);
      final rig = await MsBRig.paired(t);
      await msBPump(t, MsBOwnerScreen(c: rig.c, radioProofOffered: true, knownRadios: const []));
      await msBTap(t, find.byKey(const Key('msb-owner-link')));
      expect(find.byKey(const Key('msb-owner-none')), findsOneWidget);
      await msBEnd(t, rig);
    });

    testWidgets('the radio\'s refusal text is shown', (t) async {
      msBPhone(t);
      final rig = await MsBRig.paired(t);
      rig.overrides['POST /api/app/v1/owner'] = (400, '{"error":"That key cannot be the owner.","status":400}');
      await msBPump(t, MsBOwnerScreen(c: rig.c, radioProofOffered: true, knownRadios: const [MsBKnownRadio(key: _other, label: 'Base')]));
      await msBTap(t, find.byKey(const Key('msb-owner-link')));
      await msBTap(t, find.text('Base'));
      expect(find.text('That key cannot be the owner.'), findsOneWidget);
      await msBEnd(t, rig);
    });
  });

  group('large text (2.0) and narrow phone: no overflow', () {
    final screens = <String, Widget Function(MsBRig rig)>{
      'map pack': (r) => MsBMapPackScreen(c: r.c),
      'firmware': (r) => MsBFirmwareScreen(c: r.c),
      'screen and sounds': (r) => MsBScreenSoundsScreen(c: r.c),
      'owner': (r) => MsBOwnerScreen(c: r.c, radioProofOffered: true, knownRadios: const []),
    };
    for (final e in screens.entries) {
      for (final b in Brightness.values) {
        testWidgets('${e.key} (${b.name})', (t) async {
          msBPhone(t, width: 320, height: 6000);
          final rig = await MsBRig.paired(t);
          await msBPump(t, e.value(rig), b: b, textScale: 2.0);
          expect(t.takeException(), isNull);
          await msBEnd(t, rig);
        });
      }
    }

    testWidgets('iPad width', (t) async {
      msBPhone(t, width: 1024, height: 3000);
      final rig = await MsBRig.paired(t);
      await msBPump(t, MsBScreenSoundsScreen(c: rig.c), textScale: 1.5);
      expect(t.takeException(), isNull);
      await msBEnd(t, rig);
    });
  });
}
