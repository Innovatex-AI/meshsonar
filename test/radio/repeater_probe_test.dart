// The repeater checks a drive runs by itself must leave the driver's contact list exactly as it was.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/radio/companion_link.dart';
import 'package:meshsonar/radio/protocol.dart';
import 'package:meshsonar/radio/repeater_probe.dart';

class _Link implements MeshCoreCompanionLink {
  @override
  int? firmwareVerCode;
  Frame contact;
  int autoAdd;
  final sent = <int>[], removed = <String>[];
  int asked = 0;
  _Link(this.firmwareVerCode, {this.contact = const ErrFrame(ErrCode.notFound), this.autoAdd = 0});

  @override
  Future<Frame> sendToolCommand(Uint8List frame, {int priority = 0}) async {
    sent.add(frame[0]);
    return switch (frame[0]) {
      Cmd.getContactByKey => contact,
      Cmd.getAutoAddConfig => AutoAddConfigFrame(autoAdd, 0),
      _ => const OkFrame(),
    };
  }

  @override
  Future<Uint8List> anonRequest(String keyHex, List<int> request, {Duration? timeout}) async {
    asked++;
    throw StateError('no answer');
  }

  @override
  Future<bool> removeContact(String publicKeyHex) async {
    removed.add(publicKeyHex);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  final key = 'ab' * 32;
  ContactFrame contact({int type = 2, int hops = 0}) =>
      ContactFrame(publicKey: Uint8List.fromList(List.filled(32, 0xab)), type: type, flags: 0, outPathLen: hops, outPath: Uint8List(0), name: '', lastAdvert: 0);

  test('firmware 13 and up: asked directly, no contact added or removed', () async {
    final l = _Link(14);
    expect(await RepeaterProbe(l).ask(key), isNotNull);
    expect(l.asked, 2);
    expect(l.sent, [Cmd.getContactByKey]);
    expect(l.removed, isEmpty);
  });

  test('the radio\'s own temporary entry (type 0) is used, never removed', () async {
    final l = _Link(14, contact: contact(type: 0));
    expect(await RepeaterProbe(l).ask(key), isNotNull);
    expect(l.sent, [Cmd.getContactByKey]);
    expect(l.removed, isEmpty);
  });

  test('older firmware: a temporary contact, taken off again', () async {
    final l = _Link(9);
    expect(await RepeaterProbe(l).ask(key), isNotNull);
    expect(l.sent, [Cmd.getContactByKey, Cmd.getAutoAddConfig, Cmd.addUpdateContact]);
    expect(l.removed, [key]);
  });

  test('older firmware set to drop its oldest contact when full: nothing is added, nothing is asked', () async {
    final l = _Link(9, autoAdd: AutoAddFlags.overwriteOldest);
    expect(await RepeaterProbe(l).ask(key), isNull);
    expect(l.sent, [Cmd.getContactByKey, Cmd.getAutoAddConfig]);
    expect(l.asked, 0);
  });

  test('a saved contact with a longer or unknown route is skipped', () async {
    expect(await RepeaterProbe(_Link(14, contact: contact(hops: 0xFF))).ask(key), isNull);
  });
}
