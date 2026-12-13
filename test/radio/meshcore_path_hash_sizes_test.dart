// Pins MeshCore's path hash rule everywhere the app shows or sends one (MeshCore src/Packet.h getPathHashSize,
// src/Packet.cpp isValidPathLen, docs/packet_format.md, docs/faq.md 3.9): path hashes are 1, 2 or 3 bytes, code 3 is
// reserved, and nothing in the app may show, offer or send a 4-byte one. Traces carry 1 or 2 bytes, as the official app
// does (a 3-byte route is traced with 2 bytes, app 1.50.0). Same rule as the website (src/lib/meshcore/path-hash.ts).
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/radio/path_tools.dart';
import 'package:meshsonar/radio/repeater_settings.dart';
import 'package:meshsonar/radio/tools/tool_frames.dart';

const _key = '5f3a91c2d4e6f8a0b1c2d3e4f5a6b7c8d9e0f1a2b3c4d5e6f7a8b9c0d1e2f3a4';

void main() {
  test('path hash sizes are exactly 1, 2 and 3 bytes', () {
    expect(pathHashSizes, [1, 2, 3]);
    expect([for (final s in pathHashSizes) pathHashSizeLabel(s)], ['1 byte', '2 bytes', '3 bytes']);
  });

  test('every path-length byte the firmware accepts declares 1, 2 or 3 bytes; code 3 never passes', () {
    for (var b = 0; b < 255; b++) {
      if (isValidPathLen(b)) expect(pathHashSizes, contains(hashSizeOfPathLen(b)), reason: 'byte $b');
      if ((b >> 6) == 3) expect(isValidPathLen(b), isFalse, reason: 'byte $b uses the reserved size code');
    }
    expect(() => packPathLen(4, 1), throwsArgumentError);
  });

  test('a trace offers 1 or 2 bytes, and a 3-byte route is traced with 2', () {
    expect(traceHashSizes, [1, 2]);
    expect([for (final s in pathHashSizes) traceHashSizeFor(s)], [1, 2, 2]);
    expect(traceFlagsForHashSize(1), 0);
    expect(traceFlagsForHashSize(2), 1);
    expect(() => traceFlagsForHashSize(3), throwsArgumentError);
    expect(() => traceFlagsForHashSize(4), throwsArgumentError);
  });

  test('a node ID is the first 1, 2 or 3 bytes of its key, never 4', () {
    expect(meshId(_key, 1), '5F');
    expect(meshId(_key, 2), '5F3A');
    expect(meshId(_key, 3), '5F3A91');
    expect(meshId(_key), '5F3A91');
    expect(meshId(_key, 4), '5F3A91');
    expect(meshId('5f3a91c2'), '5F3A91', reason: 'an 8-hex prefix is shown as its 3-byte ID');
    expect(meshId('5f3a'), '5F3A', reason: 'a 2-byte path hash stays as heard');
    expect(meshId('5f3'), '5F', reason: 'whole bytes only');
    for (final k in [_key, '5f3a91c2', 'abcdef0123', 'ab']) {
      expect(meshId(k).length, lessThanOrEqualTo(6));
    }
    expect(unnamedLabel(_key, 'Observer'), 'Observer 5F3A91');
    expect(unnamedLabel(_key, 'Repeater', 2), 'Repeater 5F3A');
  });

  test('the repeater setting path.hash.mode reads in bytes and sends the mode number', () {
    final d = settingFor('path.hash.mode')!;
    expect(d.label, 'Path hash size');
    expect(d.choices, ['0', '1', '2']);
    expect([for (final c in d.choices) d.display(c)], ['1 byte', '2 bytes', '3 bytes']);
    expect(d.validate('3', const BoardLimits(22)), isNotNull, reason: 'mode 3 is reserved');
    expect(d.validate('2', const BoardLimits(22)), isNull);
    expect(d.command('2'), 'set path.hash.mode 2');
    expect(d.consequence('0', '2'), contains('3 bytes'));
    expect(d.consequence('0', '2'), isNot(contains('4 byte')));
  });
}
