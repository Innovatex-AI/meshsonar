import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/radio/inbound.dart';
import 'package:meshsonar/radio/protocol.dart';
import 'package:meshsonar/radio/companion_link.dart';
import 'package:meshsonar/radio/tools/discover_regions_tool.dart';
import 'package:meshsonar/radio/tools/discover_tool.dart';

import '../support/tools_rig.dart';

String k(int i) => i.toRadixString(16).padLeft(2, '0') * 32;
RadioContact rep(int i, String name, {int path = 0, int heard = 0}) =>
    RadioContact(publicKeyHex: k(i), type: AdvType.repeater, outPath: Uint8List(0), outPathLen: path, name: name, lastAdvert: heard);

Uint8List answer(int tag, String regions) {
  final b = BytesBuilder()
    ..add([Push.binaryResponse, 0])
    ..add(Uint8List(4)..buffer.asByteData().setUint32(0, tag, Endian.little))
    ..add(Uint8List(4))
    ..add(regions.codeUnits);
  return b.toBytes();
}

void main() {
  test('only repeaters heard directly, newest first, at most 8', () {
    final l = DiscoverRegionsTool.candidates([
      rep(1, 'Far', path: 2),
      rep(2, 'Old', heard: 10),
      rep(3, 'New', heard: 20),
      RadioContact(publicKeyHex: k(4), type: AdvType.chat, outPath: Uint8List(0), outPathLen: 0, name: 'Ann'),
      for (var i = 10; i < 20; i++) rep(i, 'R$i'),
    ]);
    expect(l.first.name, 'New');
    expect(l.any((c) => c.name == 'Far' || c.name == 'Ann'), isFalse);
    expect(l, hasLength(DiscoverRegionsTool.maxAsked));
  });

  test('asks each repeater with the anonymous regions request and groups the answers', () async {
    final radio = FakeToolsRadio();
    radio.contactList = [rep(1, 'Hill', heard: 2), rep(2, 'Tower', heard: 1), rep(3, 'Quiet', heard: 0)];
    var tag = 100;
    final sent = <Uint8List>[];
    radio.onSend = (f) {
      sent.add(f);
      final t = ++tag;
      final who = f[1];
      scheduleMicrotask(() {
        if (who == 1) radio.push(answer(t, '*,cmh'));
        if (who == 2) radio.push(answer(t, 'cmh,cmh-north'));
      });
      return SentFrame(flood: false, tag: t, estTimeoutMs: 10);
    };
    final told = <RegionAnswer>[];
    final tool = DiscoverRegionsTool(radio, onAnswer: told.add);
    await tool.run();
    expect([for (final a in told) (a.keyHex, a.regions?.join(','))], [(k(1), '*,cmh'), (k(2), 'cmh,cmh-north'), (k(3), null)],
        reason: 'every answer, and the silence after a question that went out, is handed on');
    expect(sent.every((f) => f[0] == Cmd.sendAnonReq), isTrue);
    expect(sent, hasLength(3));
    expect(tool.byRegion, {'cmh': ['Hill', 'Tower'], 'cmh-north': ['Tower']});
    expect(tool.answers.last.regions, isNull, reason: 'Quiet did not answer');
    tool.dispose();
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('a question the radio refused is not handed on as a "no answer"; a failing listener does not stop the tool', () async {
    final radio = FakeToolsRadio();
    radio.contactList = [rep(1, 'Hill', heard: 2), rep(2, 'Tower', heard: 1)];
    var tag = 200;
    radio.onSend = (f) {
      if (f[1] == 1) return ErrFrame(1);
      final t = ++tag;
      scheduleMicrotask(() => radio.push(answer(t, '*')));
      return SentFrame(flood: false, tag: t, estTimeoutMs: 10);
    };
    final told = <String>[];
    final tool = DiscoverRegionsTool(radio, onAnswer: (a) {
      told.add(a.keyHex);
      throw StateError('upload broke');
    });
    await tool.run();
    expect(told, [k(2)]);
    expect(tool.answers.first.sent, isFalse);
    expect(tool.state, RegionsState.done);
    tool.dispose();
  });

  test('finds the repeaters in range first; a contact with no path is asked direct and gets its unknown path back', () async {
    final radio = FakeToolsRadio();
    // The radio has never had a path to Hill (the state every contact starts in); 09 is not a contact at all.
    radio.contactList = [rep(1, 'Hill', path: 0xFF), rep(2, 'Far', path: 0xFF)];
    final log = <String>[];
    radio.onSend = (f) {
      if (f[0] == Cmd.sendControlData) {
        final tag = f.sublist(3, 7);
        for (final who in [1, 9]) {
          scheduleMicrotask(() => radio.control(ControlPacket(
              DateTime(2026), 5, -90, 0, Uint8List.fromList([0x92, 20, ...tag, ...List.filled(32, who)]))));
        }
        log.add('find');
        return const OkFrame();
      }
      if (f[0] == Cmd.resetPath) {
        log.add('reset ${f[1]}');
        return const OkFrame();
      }
      log.add('ask ${f[1]}');
      scheduleMicrotask(() => radio.push(answer(7, 'cmh')));
      return const SentFrame(flood: false, tag: 7, estTimeoutMs: 10);
    };
    final tool = DiscoverRegionsTool(radio, discover: DiscoverTool(radio, testArbiter()));
    // The search listens for 8 s of real time.
    await tool.run();
    expect(log.first, 'find');
    expect(log.where((l) => l.startsWith('ask')).toSet(), {'ask 1', 'ask 9'});
    expect(log.indexOf('reset 1'), log.indexOf('ask 1') + 1, reason: 'the stored path goes back to unknown right after the question');
    expect(log, isNot(contains('reset 9')));
    expect(radio.added.single.outPathLen, 0);
    expect(radio.added.single.publicKeyHex, k(1));
    expect(tool.byRegion['cmh'], hasLength(2));
    tool.dispose();
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('leaving the screen half way stops the questions and does not throw', () async {
    final radio = FakeToolsRadio();
    radio.contactList = [rep(1, 'Hill'), rep(2, 'Tower')];
    late DiscoverRegionsTool tool;
    radio.onSend = (f) {
      scheduleMicrotask(() {
        tool.dispose();
        radio.push(answer(7, 'cmh'));
      });
      return const SentFrame(flood: false, tag: 7, estTimeoutMs: 10);
    };
    tool = DiscoverRegionsTool(radio);
    await tool.run();
    expect(radio.sent, hasLength(1));
  });
}
