import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meshsonar/core/mqtt/radio_handoff.dart';
import 'package:meshsonar/core/msradio/radio_file_transfer.dart';
import 'package:meshsonar/radio/meshsonar_fw.dart';
import 'package:meshsonar/radio/radio_api.dart' show RxPacket;
import 'package:meshsonar/radio/radio_fx.dart';
import 'package:meshsonar/ui/msradio/ms_ble_transfer_screen.dart';
import 'package:meshsonar/ui/msradio/ms_radio_page.dart' show MsHandoffTile;
import 'package:meshsonar/ui/theme.dart';

import 'a_ms_radio_screens_test.dart' show Rig, pumpHome;

/// The smallest radio that takes an upload: ready, an FX_STATUS every 4 KB and at the end, done after FX_END.
class _Radio {
  final StreamController<Uint8List> pushes = StreamController.broadcast();
  final BytesBuilder got = BytesBuilder();
  int kind = 0, total = 0;
  void _st(int state) => pushes.add(encodeFxStatus(FxStatus(kind: kind, state: state, offsetAcked: got.length, total: total)));
  Future<void> write(Uint8List f) async {
    scheduleMicrotask(() {
      switch (f[0]) {
        case FxCmd.begin:
          final b = decodeFxBegin(f)!;
          kind = b.kind;
          total = b.totalSize;
          got.clear();
          _st(FxState.ready);
        case FxCmd.data:
          got.add(f.sublist(5));
          if (got.length % 4096 < 165 || got.length == total) _st(FxState.receiving);
        case FxCmd.end:
          _st(FxState.done);
      }
    });
  }
}

RadioBacklogPuller _puller(_Radio r) => RadioBacklogPuller(
      write: r.write,
      pushes: r.pushes.stream,
      live: const Stream<RxPacket>.empty(),
      uplink: MeshSonarRadioUplink(clock: DateTime.now),
      publicKeyHex: 'ab' * 32,
      radioName: () => 'Radio',
      iata: () => 'CMH',
      sign: () => null,
      clock: DateTime.now,
    );

void main() {
  testWidgets('the radio page offers Over Bluetooth and Over Wi-Fi', (tester) async {
    final rig = Rig();
    final r = _Radio();
    await pumpHome(tester, Scaffold(body: MsHandoffTile(puller: _puller(r), controller: rig.make())));
    expect(find.text('Over Bluetooth (uses this phone\'s internet)'), findsOneWidget);
    expect(find.text('Over Wi-Fi'), findsOneWidget);
  });

  testWidgets('Map pack: downloads the pack, checks its SHA-256, sends it over Bluetooth', (tester) async {
    final pack = Uint8List.fromList(List.generate(9000, (i) => i & 0xff));
    final sha = crypto.sha256.convert(pack).toString();
    final client = MockClient((req) async {
      final p = req.url.path;
      if (p == '/firmware/maps/index.txt') {
        return http.Response('cmh|Columbus, OH|39.96|-83.00|-83.8|39.4|-82.2|40.5|${pack.length}|$sha|cmh-20261108.msmp\n', 200);
      }
      if (p == '/firmware/maps/cmh-20261108.msmp') return http.Response.bytes(pack, 200);
      if (p == '/firmware/heltec-v4-touch/stable.json') {
        return http.Response('{"version":"0.2.0","url":"https://meshsonar.com/firmware/a.bin","size":10,"sha256":"$sha"}', 200);
      }
      return http.Response('', 404);
    });
    final r = _Radio();
    final fx = RadioFileTransfer(write: r.write, pushes: r.pushes.stream, statusTimeout: const Duration(seconds: 2));
    tester.view.physicalSize = const Size(393, 1400) * 3;
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: meshSonarTheme(Brightness.light),
      home: MsBleTransferScreen(
        puller: _puller(r),
        fw: const MeshSonarFw(msVersion: '0.1.0', coreVersion: 'v1.18.0', boardName: 'Heltec V4 TFT'),
        client: client,
        transfer: fx,
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('MeshSonar 0.2.0 · 10 bytes'), findsOneWidget);
    expect(find.text('Update to 0.2.0 over Bluetooth'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ms-ble-pack-cmh')));
    for (var i = 0; i < 200 && find.byKey(const Key('ms-ble-result')).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump();
    }
    expect(find.textContaining('Done. The radio has the Columbus, OH map pack.'), findsOneWidget);
    expect(r.got.toBytes(), pack);
    expect(r.kind, FxKind.mapPack);
  });

  // Firmware offer by version: radio older -> Update, same -> Send again, radio newer (0.3.0 vs stable 0.2.0) -> no send button.
  for (final c in [
    ('0.1.9', 'Update to 0.2.0 over Bluetooth', true),
    ('0.2.0', 'Send 0.2.0 again over Bluetooth', true),
    ('0.3.0', null, false),
    ('0.10.0', null, false),
  ]) {
    testWidgets('Firmware: radio ${c.$1}, stable 0.2.0', (tester) async {
      final client = MockClient((req) async {
        if (req.url.path == '/firmware/heltec-v4-touch/stable.json') {
          return http.Response('{"version":"0.2.0","url":"https://meshsonar.com/firmware/a.bin","size":10,"sha256":"${'a' * 64}"}', 200);
        }
        if (req.url.path == '/firmware/maps/index.txt') return http.Response('', 200);
        return http.Response('', 404);
      });
      final r = _Radio();
      final fx = RadioFileTransfer(write: r.write, pushes: r.pushes.stream, statusTimeout: const Duration(seconds: 2));
      tester.view.physicalSize = const Size(393, 1400) * 3;
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: meshSonarTheme(Brightness.light),
        home: MsBleTransferScreen(
          puller: _puller(r),
          fw: MeshSonarFw(msVersion: c.$1, coreVersion: 'v1.18.0', boardName: 'Heltec V4 TFT'),
          client: client,
          transfer: fx,
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('MeshSonar 0.2.0 · 10 bytes'), findsOneWidget);
      expect(find.byKey(const Key('ms-ble-fw-send')), c.$3 ? findsOneWidget : findsNothing);
      if (c.$2 != null) expect(find.text(c.$2!), findsOneWidget);
      expect(find.textContaining('again over Bluetooth'), c.$1 == '0.2.0' ? findsOneWidget : findsNothing);
      expect(find.text('This radio runs a newer version than the published one.'), c.$3 ? findsNothing : findsOneWidget);
      expect(find.text('The radio is up to date.'), c.$1 == '0.2.0' ? findsOneWidget : findsNothing);
    });
  }
}
