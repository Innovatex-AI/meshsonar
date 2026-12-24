// What the app puts on a radio for its own use comes off again, also after a crash (lib/radio/radio_leftovers.dart).
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/radio/companion_link.dart';
import 'package:meshsonar/radio/crypto.dart';
import 'package:meshsonar/radio/protocol.dart';
import 'package:meshsonar/radio/radio_leftovers.dart';
import 'package:meshsonar/radio/repeater_probe.dart';
import 'package:meshsonar/radio/simulator.dart';

void main() {
  late Directory tmp;
  late SimulatedTransport radio;
  late MeshCoreCompanionLink link;
  late String me;
  final stranger = toHex(sha256([1, 2, 3]));

  File file() => File('${tmp.path}/left.json');
  Iterable<Uint8List> sent(int cmd) => radio.sentFrames.where((f) => f[0] == cmd);
  Future<bool> hasContact(String key) async => await link.sendToolCommand(encodeGetContactByKey(fromHex(key))) is ContactFrame;

  Future<void> open({int verCode = 9, int maxContacts = 100}) async {
    radio = SimulatedTransport(seed: 1, timeScale: 50, location: SimulatedLocationSource(speedMps: 0), maxContacts: maxContacts)
      ..firmwareVerCode = verCode;
    link = MeshCoreCompanionLink(radio, timeout: const Duration(seconds: 1));
    me = (await link.start()).publicKey;
  }

  setUp(() => tmp = Directory.systemTemp.createTempSync('ms_left_'));
  tearDown(() async {
    await link.close();
    tmp.deleteSync(recursive: true);
  });

  RepeaterProbe probe(RadioLeftovers l) => RepeaterProbe(link, leftovers: l, radio: me, timeout: const Duration(milliseconds: 50));

  test('older firmware: the temporary contact is added, removed and forgotten', () async {
    await open();
    final l = RadioLeftovers(file());
    await probe(l).ask(stranger, basic: false);
    expect(sent(Cmd.addUpdateContact), hasLength(1));
    expect(await hasContact(stranger), isFalse);
    expect(l.any(me), isFalse);
  });

  test('a full contact list is never touched', () async {
    await open(maxContacts: 100);
    final n = (await link.getContacts()).totalOnRadio;
    await link.close();
    await open(maxContacts: n.isEven ? n : n + 1); // the radio reports half its size
    if (n.isOdd) await link.sendToolCommand(encodeAddUpdateContact(sha256([9]), type: 1, name: 'x', outPathLen: 0));
    radio.sentFrames.clear();
    expect(await probe(RadioLeftovers(file())).ask(stranger), isNull);
    expect(sent(Cmd.addUpdateContact), isEmpty);
  });

  test('firmware code 13: no contact is added at all', () async {
    await open(verCode: 13);
    await probe(RadioLeftovers(file())).ask(stranger, basic: false);
    expect(sent(Cmd.addUpdateContact), isEmpty);
    expect(radio.sentFrames.last[0], 57, reason: 'the request itself went out');
  });

  test('a crash between adding and removing: the next connect removes the contact, and only the nameless one', () async {
    await open();
    final named = toHex(sha256([4]));
    RadioLeftovers(file())
      ..contactAdding(me, stranger)
      ..contactAdding(me, named);
    await link.sendToolCommand(encodeAddUpdateContact(fromHex(stranger), type: 2, name: '', outPathLen: 0));
    await link.sendToolCommand(encodeAddUpdateContact(fromHex(named), type: 2, name: 'Hilltop', outPathLen: 0));
    final next = RadioLeftovers(file()); // the app started again
    expect(next.contacts(me), {stranger, named});
    await next.takeOff(link, me);
    expect(await hasContact(stranger), isFalse);
    expect(await hasContact(named), isTrue);
    expect(RadioLeftovers(file()).any(me), isFalse);
  });

  test('no answer from the radio: it stays written down', () async {
    await open();
    final l = RadioLeftovers(file())
      ..contactAdding(me, stranger)
      ..channelAdding(me, '#wardriving');
    radio.responsive = false;
    await l.takeOff(link, me);
    final again = RadioLeftovers(file());
    expect(again.contacts(me), {stranger});
    expect(again.channel(me), '#wardriving');
  });

  test('another radio is not looked at', () async {
    await open();
    final l = RadioLeftovers(file())..channelAdding('ab' * 32, '#wardriving');
    await link.ensureChannel('#wardriving');
    expect(await l.takeOff(link, me), isFalse);
    expect((await link.listChannels()).map((c) => c.name), contains('#wardriving'));
  });

  test('the drive channel comes off; a renamed one, or one the person joined, stays', () async {
    await open();
    final l = RadioLeftovers(file())..channelAdding(me, '#wardriving');
    final slot = await link.ensureChannel('#wardriving');
    expect(await l.takeOff(link, me), isTrue);
    expect((await link.getChannel(slot))!.isEmpty, isTrue);
    expect(l.any(me), isFalse);

    final secret = wellKnownChannelSecret('#wardriving')!;
    l.channelAdding(me, '#wardriving');
    await link.setChannel(slot, 'My drives', secret);
    expect(await l.takeOff(link, me), isFalse);
    expect((await link.getChannel(slot))!.name, 'My drives');

    l.channelAdding(me, '#wardriving');
    l.keepChannel(me, Uint8List(16));
    expect(l.channel(me), '#wardriving', reason: 'some other channel');
    l.keepChannel(me, secret);
    expect(l.any(me), isFalse);
  });
}
