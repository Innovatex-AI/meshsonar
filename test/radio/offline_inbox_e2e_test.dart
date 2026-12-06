// End to end: N messages arrive while no app is connected, then the app connects and syncs, with the ways it went wrong
// on Andy's V4 (2026-12-06): a Bluetooth drop in the middle of the sync, a reply to SYNC_NEXT_MESSAGE that comes after
// the app's 5 s timeout, switching links. Pass = every one of the N messages is saved by the app, in order, at most one
// repeat per drop (the chat store drops repeats), for both radio behaviours:
//  - MeshSonar firmware 2.1.1+ (MSInbox): a message is deleted only when the same link asks for the next one; a link
//    that drops gives it back;
//  - stock MeshCore companion: SYNC_NEXT_MESSAGE deletes it at once.
// The real MeshCoreCompanionLink and MessageSync run against [SimRadio]; only the radio is simulated.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/radio/companion_link.dart';
import 'package:meshsonar/radio/inbound.dart';
import 'package:meshsonar/radio/protocol.dart';
import 'package:meshsonar/radio/radio_api.dart';

/// The radio: its message store outlives each connection (each [connect] is a new Bluetooth link).
class SimRadio {
  final bool inbox; // true = MeshSonar 2.1.1 inbox, false = stock MeshCore
  SimRadio({required this.inbox});
  final List<Uint8List> queue = [];
  Uint8List? inFlight; // inbox only: handed out, not confirmed
  int syncs = 0;
  final Map<int, Duration> delaySync = {}; // the Nth SYNC_NEXT_MESSAGE (from 1) is answered late
  int? dropAfterSync; // the link drops right after answering this SYNC_NEXT_MESSAGE
  SimLink? link;

  SimLink connect() => link = SimLink(this);

  void linkLost() {
    final f = inFlight;
    if (inbox && f != null) queue.insert(0, f);
    inFlight = null;
  }

  Uint8List onSync() {
    syncs++;
    if (inbox) inFlight = null; // the app asked again: the last one arrived
    if (queue.isEmpty) return encodeNoMoreMessages();
    final f = queue.removeAt(0);
    if (inbox) inFlight = f;
    return f;
  }
}

class SimLink implements ByteTransport {
  final SimRadio r;
  final _in = StreamController<Uint8List>.broadcast();
  bool _up = true;
  final List<Timer> _timers = [];
  SimLink(this.r);

  @override
  Stream<Uint8List> get incoming => _in.stream;
  @override
  bool get isConnected => _up;

  void _emit(Uint8List f, [Duration after = Duration.zero]) {
    void go() {
      if (_up && !_in.isClosed) _in.add(f);
    }
    after == Duration.zero ? scheduleMicrotask(go) : _timers.add(Timer(after, go));
  }

  @override
  Future<void> disconnect() async {
    if (!_up) return;
    _up = false;
    for (final t in _timers) {
      t.cancel();
    }
    r.linkLost();
    await _in.close();
  }

  @override
  Future<void> send(Uint8List f) async {
    if (!_up) throw StateError('disconnected');
    switch (f[0]) {
      case Cmd.deviceQuery:
        _emit(encodeDeviceInfo(firmwareVerCode: 14, maxContactsHalf: 175, maxChannels: 40, buildDate: '6 Dec 2026', manufacturer: 'Heltec V4', firmwareVersion: 'v1.19.0'));
      case Cmd.appStart:
        _emit(encodeSelfInfo(txPowerDbm: 22, maxTxPowerDbm: 22, publicKey: Uint8List(32)..[0] = 0xE8, freqKhz: 910525, bwHz: 62500, sf: 7, cr: 5, name: 'V4'));
      case Cmd.setDeviceTime:
        _emit(encodeOk());
      case Cmd.syncNextMessage:
        final reply = r.onSync();
        final n = r.syncs;
        if (r.dropAfterSync == n) {
          r.dropAfterSync = null;
          // Bluetooth drops while the answer is still on its way: it never reaches the phone
          Timer(Duration.zero, () => disconnect());
          return;
        }
        _emit(reply, r.delaySync[n] ?? Duration.zero);
      default:
        _emit(encodeErr(ErrCode.unsupportedCmd));
    }
  }
}

final sender = List<int>.generate(32, (i) => 0x40 + i);

/// N messages, alternating direct and channel, as the radio queued them while nobody was connected.
void fill(SimRadio r, int n) {
  for (var i = 0; i < n; i++) {
    r.queue.add(i.isEven
        ? encodeContactText(sender, 'dm $i', txtType: txtTypePlain, timestamp: 1765000000 + i, pathLen: 0xFF, snrDb: 6)
        : encodeChannelMsg(0, 'Ann: ch $i', timestamp: 1765000000 + i, pathLen: 2, snrDb: 4));
  }
}

/// The app: a link per connection, the chat store as a persister that keeps each message once (as ChatService does by
/// its dedupe key) and remembers every save in order.
class App {
  final List<String> saved = []; // unique, in order
  int repeats = 0;
  Future<MeshCoreCompanionLink> connect(SimRadio r, {Duration timeout = const Duration(milliseconds: 300)}) async {
    final link = MeshCoreCompanionLink(r.connect(), timeout: timeout, messagePollInterval: const Duration(hours: 1), holdMessagesUntilSaved: true);
    await link.start();
    link.sync.persist = (InboundMessage m) async {
      final key = '${m.senderTimestamp}|${m.fullText}';
      if (saved.contains(key)) {
        repeats++;
      } else {
        saved.add(key);
      }
    };
    link.sync.messages.listen((_) {});
    return link;
  }
}

Future<void> settle(bool Function() done, {Duration max = const Duration(seconds: 10)}) async {
  final end = DateTime.now().add(max);
  while (!done() && DateTime.now().isBefore(end)) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

List<String> expected(int n) => [for (var i = 0; i < n; i++) i.isEven ? '${1765000000 + i}|dm $i' : '${1765000000 + i}|Ann: ch $i'];

void main() {
  const n = 60;

  for (final inbox in [true, false]) {
    final fw = inbox ? 'MeshSonar 2.1.1 inbox' : 'stock MeshCore';

    test('$fw: $n messages while disconnected, all $n after connect, in order', () async {
      final radio = SimRadio(inbox: inbox);
      fill(radio, n);
      final app = App();
      final link = await app.connect(radio);
      await settle(() => app.saved.length == n && !link.sync.draining);
      expect(app.saved, expected(n));
      expect(app.repeats, 0);
      expect(radio.queue, isEmpty);
      if (inbox) expect(radio.inFlight, isNull, reason: 'the final SYNC (no more) confirmed the last one');
      await radio.link!.disconnect();
    });

    test('$fw: a reply to SYNC_NEXT_MESSAGE that comes after the timeout is kept, not dropped', () async {
      final radio = SimRadio(inbox: inbox)..delaySync[10] = const Duration(milliseconds: 600);
      fill(radio, n);
      final app = App();
      final link = await app.connect(radio);
      await settle(() => app.saved.length == n && !link.sync.draining);
      expect(app.saved.toSet(), expected(n).toSet(), reason: 'before the fix message 10 was discarded as a stray');
      expect(link.sync.lateFrames, 1);
      expect(radio.queue, isEmpty);
      await radio.link!.disconnect();
    });
  }

  test('MeshSonar 2.1.1 inbox: Bluetooth drops mid-sync, twice; reconnect gets everything, the in-flight one again', () async {
    final radio = SimRadio(inbox: true)..dropAfterSync = 15;
    fill(radio, n);
    final app = App();
    await app.connect(radio);
    await settle(() => !radio.link!.isConnected);
    expect(app.saved.length, 14, reason: 'the 15th was on its way when the link dropped');
    expect(radio.queue.length, n - 14, reason: 'the radio took it back');

    radio.dropAfterSync = radio.syncs + 20; // and once more on the next connection
    await app.connect(radio);
    await settle(() => !radio.link!.isConnected);
    final link = await app.connect(radio);
    await settle(() => app.saved.length == n && !link.sync.draining);
    expect(app.saved, expected(n), reason: 'nothing lost, order kept');
    expect(radio.queue, isEmpty);
    await radio.link!.disconnect();
  });

  test('stock MeshCore: the same Bluetooth drop loses the message in flight (why the radio needed the inbox)', () async {
    final radio = SimRadio(inbox: false)..dropAfterSync = 15;
    fill(radio, n);
    final app = App();
    await app.connect(radio);
    await settle(() => !radio.link!.isConnected);
    final link = await app.connect(radio);
    await settle(() => !link.sync.draining && radio.queue.isEmpty);
    await settle(() => app.saved.length >= n - 1);
    expect(app.saved.length, n - 1);
    expect(app.saved.contains(expected(n)[14]), isFalse);
    await radio.link!.disconnect();
  });
}
