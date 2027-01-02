// Nicknames, notes and blocks: kept by a radio of ours (its records win), on the phone for any other radio, uploaded once.
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/people_radio.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/chat/people.dart';
import 'package:meshsonar/chat/store.dart';
import 'package:meshsonar/core/msradio/msradio.dart';

import 'support.dart';

const k1 = '0102030405060000000000000000000000000000000000000000000000000001';
const k2 = '0202030405060000000000000000000000000000000000000000000000000002';
const s1 = '010203040506', s2 = '020203040506';

class FakePeopleRadio implements PeopleRadio {
  final Map<String, RadioPerson> table = {};
  final saves = <(String, String?, String?, bool?)>[];
  bool unsupported = false, fails = false;
  void _check() {
    if (unsupported) throw const PeopleUnsupported();
    if (fails) throw StateError('no answer');
  }

  @override
  Future<List<RadioPerson>> people() async {
    _check();
    return table.values.toList();
  }

  @override
  Future<RadioPerson> savePerson(String key, {String? nick, String? note, bool? blocked}) async {
    _check();
    saves.add((key, nick, note, blocked));
    final was = table[key] ?? RadioPerson(key12: key);
    return table[key] = RadioPerson(key12: key, nick: nick ?? was.nick, note: note ?? was.note, blocked: blocked ?? was.blocked);
  }

  @override
  Future<List<RadioHeard>> heard({String? name}) async => const [];
}

void main() {
  late ChatStore store;
  late PeopleStore people;
  late FakePeopleRadio radio;
  setUp(() {
    store = ChatStore.inMemory();
    people = PeopleStore(store: store, radioId: () => radioA, onChanged: () {});
    radio = FakePeopleRadio();
  });
  tearDown(() => store.close());

  test('a radio without the records: everything stays on this phone', () async {
    radio.unsupported = true;
    await people.attach(radioA, radio);
    expect(people.home, PeopleHome.phone);
    people.save(k1, nick: 'Dad', blocked: true);
    await pumpEventQueue();
    expect((people.nickOf(k1), people.isBlocked(k1)), ('Dad', true));
    expect(radio.saves, isEmpty);
    people.detach();
    await people.attach(radioA, null);
    expect(people.home, PeopleHome.phone);
    expect(people.nicknames(), {s1: 'Dad'});
  });

  test('made on the phone first: goes up once; the radio\'s own records win', () async {
    people
      ..save(k1, nick: 'Dad', note: 'Blue truck')
      ..save(k2, nick: 'Phone name');
    radio.table[s2] = const RadioPerson(key12: s2, nick: 'Radio name');
    await people.attach(radioA, radio);
    expect(people.home, PeopleHome.radio);
    expect(people.nickOf(k2), 'Radio name');
    expect(radio.saves, [(s1, 'Dad', 'Blue truck', null)]);
    await people.sync();
    expect(radio.saves, hasLength(1), reason: 'once');
  });

  test('changed on the radio: taken over; changed here with the radio away: sent on the next connect', () async {
    await people.attach(radioA, radio);
    people.save(k1, nick: 'Dad');
    await people.sync();
    expect(radio.table[s1]?.nick, 'Dad');
    radio.table[s1] = const RadioPerson(key12: s1, nick: 'Father');
    await people.sync();
    expect(people.nickOf(k1), 'Father');
    people.detach();
    people.save(k1, note: 'Blue truck');
    await people.attach(radioA, radio);
    expect((radio.table[s1]?.nick, radio.table[s1]?.note), ('Father', 'Blue truck'));
  });

  test('cleared on the radio: cleared here; a radio that lost everything gets it all back', () async {
    await people.attach(radioA, radio);
    people
      ..save(k1, nick: 'Dad')
      ..save(k2, nick: 'Mum');
    await people.sync();
    radio.table.remove(s1);
    await people.sync();
    expect(people.nickOf(k1), isNull);
    people.save(k1, nick: 'Dad');
    await people.sync();
    radio.table.clear();
    await people.sync();
    expect((people.nickOf(k1), people.nickOf(k2)), ('Dad', 'Mum'));
    expect((radio.table[s1]?.nick, radio.table[s2]?.nick), ('Dad', 'Mum'));
  });

  test('no answer is not "unsupported": nothing is lost and the next try sends it', () async {
    await people.attach(radioA, radio);
    radio.fails = true;
    people.save(k1, nick: 'Dad');
    await pumpEventQueue();
    expect(people.nickOf(k1), 'Dad');
    expect(await people.sync(), isFalse);
    expect(people.home, PeopleHome.radio);
    radio.fails = false;
    await people.sync();
    expect(radio.table[s1]?.nick, 'Dad');
  });

  test('a channel name shows the nickname only when one known radio has that name', () {
    store.contacts.upsert(Contact(radioId: radioA, publicKey: k1, type: ContactType.companion, name: 'Ann'));
    people.save(k1, nick: 'Sis', blocked: true);
    expect((people.shownName('Ann'), people.isBlockedName('Ann')), ('Sis', true));
    store.contacts.upsert(Contact(radioId: radioA, publicKey: k2, type: ContactType.companion, name: 'Ann'));
    people.invalidateNames();
    expect((people.shownName('Ann'), people.isBlockedName('Ann')), ('Ann', false));
  });

  test('a long note stays whole on the phone, the radio gets its 80 bytes', () async {
    await people.attach(radioA, radio);
    final long = 'n' * 200;
    people.save(k1, note: long);
    await people.sync();
    expect(radio.table[s1]?.note, hasLength(80));
    await people.sync();
    expect(people.get(k1)?.note, long);
  });

  test('a deleted contact keeps its nickname', () {
    store.contacts.upsert(Contact(radioId: radioA, publicKey: k1, type: ContactType.companion, name: 'Ann'));
    people.save(k1, nick: 'Sis');
    store.contacts.delete(radioA, k1);
    expect(people.nickOf(k1), 'Sis');
  });

  group('over Bluetooth, the radio\'s own API', () {
    MsPeopleRadio link(FakeMsRadio r) {
      final api = MsRadioApi(baseUrl: MsBtClient.base, client: r.bluetoothClient());
      return MsPeopleRadio(api: () => api, refused: () => false);
    }

    test('records and the heard list, page by page', () async {
      final r = FakeMsRadio()..latency = Duration.zero;
      for (var i = 0; i < 11; i++) {
        r.people!['${i.toRadixString(16).padLeft(2, '0')}0203040506'] = (nick: 'N$i', note: '', blocked: i == 3);
        r.heard!.add({'key': i.toRadixString(16).padLeft(2, '0') * 32, 'name': 'Node $i', 'type': 1, 'last': 1000 + i, 'hops': i, 'lat': 0.0, 'lon': 0.0, 'contact': false});
      }
      final p = link(r);
      final all = await p.people();
      expect(all, hasLength(11));
      expect([for (final x in all) if (x.blocked) x.nick], ['N3']);
      expect(await p.heard(), hasLength(11));
      final one = (await p.heard(name: 'node 7')).single;
      expect((one.name, one.hops, one.lastSecs, one.type), ('Node 7', 7, 1007, ContactType.companion));
      final saved = await p.savePerson(s1, nick: 'Dad & "Mum" ☕', note: '');
      expect((saved.nick, saved.note), ('Dad & "Mum" ☕', ''));
      await p.savePerson(s1, blocked: true);
      expect(r.people![s1], (nick: 'Dad & "Mum" ☕', note: '', blocked: true));
    });

    test('an older version of our firmware (404): unsupported', () async {
      final r = FakeMsRadio()
        ..latency = Duration.zero
        ..people = null
        ..heard = null;
      await expectLater(link(r).people(), throwsA(isA<PeopleUnsupported>()));
      await expectLater(link(r).heard(), throwsA(isA<PeopleUnsupported>()));
    });
  });
}
