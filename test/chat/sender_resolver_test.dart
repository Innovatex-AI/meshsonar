// Who wrote a channel message: the order of the places asked, several people with one name, nobody, and the website away.
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/chat/people.dart';
import 'package:meshsonar/chat/sender_resolver.dart';
import 'package:meshsonar/chat/store.dart';

import 'support.dart';

String key(int n) => n.toRadixString(16).padLeft(2, '0') * 32;

void main() {
  late ChatStore store;
  final asked = <String>[];
  setUp(() {
    store = ChatStore.inMemory();
    asked.clear();
  });
  tearDown(() => store.close());

  void contact(int n, String name, {ContactType type = ContactType.companion, int? heard}) =>
      store.contacts.upsert(Contact(radioId: radioA, publicKey: key(n), type: type, name: name, lastHeardMs: heard));
  void advert(int n, String name, {ContactType type = ContactType.companion, int at = 1000, String? k}) =>
      store.adverts.noteHeard(AdvertSeen(radioId: radioA, publicKey: k ?? key(n), type: type, name: name, firstTsMs: at, lastTsMs: at));

  SenderResolver make({List<RadioHeard> radio = const [], List<SenderMatch> site = const [], bool siteFails = false, bool radioFails = false}) => SenderResolver(
        store: store,
        radioId: () => radioA,
        radioHeard: (n) async {
          asked.add('radio');
          if (radioFails) throw StateError('no answer');
          return radio;
        },
        site: (n) async {
          asked.add('site');
          if (siteFails) throw StateError('offline');
          return site;
        },
      );
  SenderMatch onSite(int n, String name, {int? at}) => SenderMatch(publicKey: key(n), name: name, source: SenderSource.site, lastHeardMs: at);

  test('a contact first, and nothing else is asked', () async {
    contact(1, 'Ann');
    advert(2, 'Ann');
    final a = await make(radio: [RadioHeard(publicKey: key(3), name: 'Ann')], site: [onSite(4, 'Ann')]).resolve('Ann');
    expect(a.single?.publicKey, key(1));
    expect(a.single?.isContact, isTrue);
    expect(asked, isEmpty);
  });

  test('then adverts, then the radio\'s heard list, then the website', () async {
    advert(2, 'Ann');
    expect((await make().resolve('Ann')).single?.source, SenderSource.heard);
    expect(asked, isEmpty);
    final r = await make(radio: [RadioHeard(publicKey: key(3), name: 'Bo', lastSecs: 5, hops: 2)], site: [onSite(4, 'Bo')]).resolve('Bo');
    expect((r.single?.source, r.single?.publicKey, r.single?.lastHeardMs, r.single?.hops), (SenderSource.radio, key(3), 5000, 2));
    expect(asked, ['radio']);
    asked.clear();
    final s = await make(site: [onSite(4, 'Cy'), onSite(5, 'Cyrus')]).resolve('Cy');
    expect(s.single?.publicKey, key(4), reason: 'the website finds parts of names: only the exact one counts');
    expect(asked, ['radio', 'site']);
  });

  test('several people with the name: all of them, the newest first, each key once', () async {
    final a = await make(site: [onSite(1, 'Ann', at: 10), onSite(2, 'Ann', at: 30), onSite(1, 'Ann', at: 10), onSite(3, 'Ann')]).resolve('Ann');
    expect(a.single, isNull);
    expect([for (final m in a.matches) m.publicKey], [key(2), key(1), key(3)]);
  });

  test('the same name in another case only when nobody has it exactly', () async {
    contact(1, 'ann');
    contact(2, 'Ann');
    expect((await make().resolve('Ann')).single?.publicKey, key(2));
    expect((await make().resolve('ANN')).matches, hasLength(2));
  });

  test('a repeater with the name and our own radio never answer', () async {
    contact(1, 'Ann', type: ContactType.repeater);
    advert(0, 'Ann', k: radioA);
    final a = await make(radio: [const RadioHeard(publicKey: radioA, name: 'Ann')], site: [const SenderMatch(publicKey: radioA, name: 'Ann', source: SenderSource.site)]).resolve('Ann');
    expect(a.matches, isEmpty);
    expect(a.siteFailed, isFalse);
  });

  test('a radio that does not answer: the website is still asked; no website is said, not thrown', () async {
    expect((await make(radioFails: true, site: [onSite(4, 'Ann')]).resolve('Ann')).single?.publicKey, key(4));
    final a = await make(siteFails: true).resolve('Ann');
    expect(a.matches, isEmpty);
    expect(a.siteFailed, isTrue);
  });
}
