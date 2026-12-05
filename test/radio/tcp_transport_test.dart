import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/radio/radio_api.dart';
import 'package:meshsonar/radio/tcp_transport.dart';

void main() {
  group('TcpRadioAddress', () {
    test('parses host, host:port and ids', () {
      expect(TcpRadioAddress.parse('192.168.1.40')!.id, 'tcp:192.168.1.40:5000');
      expect(TcpRadioAddress.parse(' 10.0.0.2:4403 ')!.port, 4403);
      expect(TcpRadioAddress.parse('tcp:radio.local:5000')!.host, 'radio.local');
      expect(TcpRadioAddress.parse('radio.local')!.label, 'radio.local');
      expect(TcpRadioAddress.parse('10.0.0.2:4403')!.label, '10.0.0.2:4403');
    });
    test('refuses junk', () {
      for (final bad in ['', ' ', 'a b', 'host:0', 'host:70000', 'host:x', ':5000', 'http://x']) {
        expect(TcpRadioAddress.parse(bad), isNull, reason: bad);
      }
    });
  });

  test('encodes < + little-endian length', () {
    final f = encodeTcpFrame(Uint8List.fromList(List.filled(300, 7)));
    expect(f.sublist(0, 3), [0x3C, 300 & 0xFF, 300 >> 8]);
    expect(f.length, 303);
  });

  group('TcpFrameDecoder', () {
    test('splits frames across and within chunks, skipping a banner', () {
      final d = TcpFrameDecoder();
      final out = <Uint8List>[];
      out.addAll(d.add([...'boot\r\n'.codeUnits, 0x3E, 2, 0, 1]));
      expect(out, isEmpty);
      out.addAll(d.add([2, 0x3E, 1, 0, 9, 0x3E]));
      expect(out.map((f) => f.toList()), [
        [1, 2],
        [9]
      ]);
      out.addAll(d.add([3, 0, 4, 5, 6]));
      expect(out.last.toList(), [4, 5, 6]);
    });
    test('resyncs past an impossible length', () {
      final d = TcpFrameDecoder();
      expect(d.add([0x3E, 0xFF, 0xFF, 0x3E, 1, 0, 42]).single.toList(), [42]);
    });
  });

  test('a real socket round trip: frames out wrapped, frames in unwrapped', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final got = Completer<List<int>>();
    server.listen((c) {
      c.listen((data) {
        if (!got.isCompleted) got.complete(data);
        c.add([0x3E, 3, 0, 5, 0, 1]);
      });
    });
    final t = await TcpTransport.connect(TcpRadioAddress('127.0.0.1', server.port));
    final first = t.incoming.first;
    await t.send(Uint8List.fromList([22, 3]));
    expect(await got.future, [0x3C, 2, 0, 22, 3]);
    expect((await first).toList(), [5, 0, 1]);
    expect(t.isConnected, isTrue);
    await t.disconnect();
    expect(t.isConnected, isFalse);
    await server.close();
  });

  test('scanner routes tcp ids to Wi-Fi and the rest to Bluetooth', () async {
    final bt = _FakeScanner();
    TcpRadioAddress? asked;
    final s = TcpAwareRadioScanner(bt, tcpConnect: (a) async {
      asked = a;
      return bt.transport;
    });
    await s.connect(const RadioDevice(id: 'tcp:10.0.0.9:5000', name: '10.0.0.9'));
    expect(asked!.host, '10.0.0.9');
    expect(bt.connects, 0);
    await s.connect(const RadioDevice(id: 'AA-BB', name: 'r'));
    expect(bt.connects, 1);
  });
}

class _FakeScanner implements RadioScanner {
  int connects = 0;
  final transport = _NullTransport();
  @override
  Future<ByteTransport> connect(RadioDevice device) async {
    connects++;
    return transport;
  }

  @override
  Stream<List<RadioDevice>> scan({Duration timeout = const Duration(seconds: 8)}) => const Stream.empty();
}

class _NullTransport implements ByteTransport {
  @override
  Future<void> disconnect() async {}
  @override
  Stream<Uint8List> get incoming => const Stream.empty();
  @override
  bool get isConnected => true;
  @override
  Future<void> send(Uint8List frame) async {}
}
