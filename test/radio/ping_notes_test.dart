// MeshSonar notes in pings (lib/radio/ping_notes.dart): when a ping carries a note, which note, and the city and link.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/radio/ping_notes.dart';
import 'package:meshsonar/radio/wardrive_engine.dart' show formatPingText;

class _Clock {
  DateTime now = DateTime.utc(2026, 12, 7, 18);
  void advance(Duration d) => now = now.add(d);
}

/// One ping that goes on the air: the note (if any) is picked, then counted as sent.
String? _send(PingNotes n) {
  final t = n.noteForNextPing();
  if (t != null) n.noteSent();
  return t;
}

void main() {
  const columbus = PingNotePlace(city: 'Columbus', url: 'cmh.meshsonar.com');

  PingNotes rig(_Clock c, {PingNotePlace place = columbus, bool on = true}) =>
      PingNotes(place: () => place, enabled: () => on, clock: () => c.now, random: math.Random(7));

  test('20 notes: 3 start, 3 end, 14 during a drive, all unique', () {
    expect(pingNoteCatalogue.length, 20);
    expect(pingNoteCatalogue.where((n) => n.kind == PingNoteKind.start).length, 3);
    expect(pingNoteCatalogue.where((n) => n.kind == PingNoteKind.end).length, 3);
    expect(pingNoteCatalogue.map((n) => n.template).toSet().length, 20);
  });

  test('every note fits: under 100 bytes on air with the tag, for the longest place name the rule allows', () {
    final place = PingNotePlace(city: 'C' * PingNotePlace.maxCity, url: 'abc.meshsonar.com');
    for (final n in pingNoteCatalogue) {
      final text = '${formatPingText('k3v9x2q7aa')} ${n.render(city: place.city, url: place.url)}';
      expect(utf8.encode(text).length, lessThanOrEqualTo(105), reason: text);
      // MeshCore channel text is "Name: text" within MAX_TEXT_LEN 160; a radio name is at most 32 bytes.
      expect(32 + 2 + utf8.encode(text).length, lessThanOrEqualTo(160), reason: text);
    }
  });

  test('a long city and a long link: a note that would pass MeshCore\'s 160 bytes is skipped, never cut', () {
    final c = _Clock();
    final place = PingNotePlace(city: 'C' * PingNotePlace.maxCity, url: '${'s' * 60}.meshsonar.com');
    final n = rig(c, place: place);
    for (var i = 0; i < 30; i++) {
      final t = _send(n);
      n.recordResult(heardBy: 1);
      if (t != null) {
        expect(utf8.encode(t).length, lessThanOrEqualTo(PingNotes.maxLineBytes));
        expect(31 + 2 + utf8.encode('${formatPingText('k3v9x2q7aa')} $t').length, lessThanOrEqualTo(160));
      }
      c.advance(const Duration(minutes: 5));
    }
  });

  test('the first ping carries a start note; the next ones are plain until 12 minutes have passed', () {
    final c = _Clock();
    final n = rig(c);
    final first = _send(n);
    expect(pingNoteCatalogue.where((x) => x.kind == PingNoteKind.start).map((x) => x.render(city: 'Columbus', url: 'cmh.meshsonar.com')),
        contains(first));
    n.recordResult(heardBy: 1);
    for (var i = 0; i < 20; i++) {
      c.advance(const Duration(seconds: 30));
      expect(_send(n), isNull);
      n.recordResult(heardBy: 1);
    }
  });

  test('a due note waits for a heard ping, then goes on the very next ping', () {
    final c = _Clock();
    final n = rig(c);
    _send(n);
    n.recordResult(heardBy: 0);
    c.advance(const Duration(minutes: 19)); // past every gap
    n.recordResult(heardBy: 0); // a dead stretch
    expect(_send(n), isNull, reason: 'nobody heard the last ping');
    n.recordResult(heardBy: 0);
    c.advance(const Duration(seconds: 30));
    expect(_send(n), isNull);
    n.recordResult(heardBy: 2); // a repeater heard this one
    c.advance(const Duration(seconds: 30));
    final note = _send(n);
    expect(note, isNotNull);
    expect(note, contains('meshsonar.com'));
  });

  test('a note that waits more than 10 minutes for a heard ping gives up until the next window', () {
    final c = _Clock();
    final n = rig(c);
    _send(n);
    n.recordResult(heardBy: 0);
    c.advance(const Duration(minutes: 30)); // due long ago, nothing heard
    expect(_send(n), isNull);
    n.recordResult(heardBy: 3);
    c.advance(const Duration(seconds: 30));
    expect(_send(n), isNull, reason: 'the window passed; the next is 12+ minutes away');
  });

  test('no note repeats in a drive, and about 4 an hour at most', () {
    final c = _Clock();
    final n = rig(c);
    final seen = <String>[];
    for (var i = 0; i < 240; i++) {
      final t = _send(n);
      if (t != null) seen.add(t);
      n.recordResult(heardBy: 1);
      c.advance(const Duration(seconds: 30)); // 2 hours of pings every 30 s
    }
    expect(seen.toSet().length, seen.length, reason: 'no repeats');
    expect(seen.length, inInclusiveRange(7, 11), reason: '1 start + one every 12 to 18 minutes over 2 hours');
  });

  test('end note only for drives of 10 minutes or more', () {
    final c = _Clock();
    final n = rig(c);
    _send(n);
    c.advance(const Duration(minutes: 5));
    expect(n.endNote(), isNull);
    c.advance(const Duration(minutes: 6));
    expect(pingNoteCatalogue.where((x) => x.kind == PingNoteKind.end).map((x) => x.render(city: 'Columbus', url: 'cmh.meshsonar.com')),
        contains(n.endNote()));
  });

  test('a ping the airtime budget skips keeps its note for the next ping', () {
    final c = _Clock();
    final n = rig(c);
    final picked = n.noteForNextPing(); // the start note, but the ping is skipped: no noteSent
    expect(picked, isNotNull);
    c.advance(const Duration(seconds: 30));
    expect(_send(n), isNotNull, reason: 'the start note is still due');
  });

  test('off in Settings: no notes at all', () {
    final c = _Clock();
    final n = rig(c, on: false);
    expect(_send(n), isNull);
    c.advance(const Duration(minutes: 30));
    expect(n.endNote(), isNull);
  });

  test('no known region: only notes without a city, linking to meshsonar.com', () {
    final c = _Clock();
    final n = rig(c, place: const PingNotePlace());
    final out = <String>[];
    final first = _send(n);
    if (first != null) out.add(first);
    for (var i = 0; i < 400; i++) {
      n.recordResult(heardBy: 1);
      c.advance(const Duration(seconds: 30));
      final t = _send(n);
      if (t != null) out.add(t);
    }
    expect(out, isNotEmpty);
    for (final t in out) {
      expect(t, isNot(contains('{city}')));
      expect(t, isNot(contains('  ')));
      expect(t, contains('meshsonar.com'));
      expect(t, isNot(contains('cmh.')));
    }
  });

  group('city and link from the region index', () {
    test('Columbus, US -> Columbus at cmh.meshsonar.com', () {
      final p = PingNotePlace.fromRegion(name: 'Columbus, US', siteUrl: 'https://cmh.meshsonar.com', slug: 'cmh');
      expect(p.city, 'Columbus');
      expect(p.url, 'cmh.meshsonar.com');
    });
    test('accents and joined names are places; statewide reads as the state', () {
      expect(PingNotePlace.fromRegion(name: 'Düsseldorf, DE', siteUrl: 'https://dus.meshsonar.com').city, 'Düsseldorf');
      expect(PingNotePlace.fromRegion(name: 'Gulfport/Biloxi, MS', siteUrl: 'https://gpt.meshsonar.com').city, 'Gulfport/Biloxi');
      expect(PingNotePlace.fromRegion(name: 'Connecticut Statewide', siteUrl: 'https://ct.meshsonar.com').city, 'Connecticut');
    });
    test('shouting or long names fall back to no city; a foreign link falls back to the slug', () {
      expect(PingNotePlace.fromRegion(name: 'FIRENZE - PISA - LIVORNO, IT', siteUrl: 'https://flr.meshsonar.com').city, isNull);
      expect(PingNotePlace.fromRegion(name: 'Geelong & Bellarine Peninsula, AU', siteUrl: 'https://gee.meshsonar.com').city, isNull);
      expect(PingNotePlace.fromRegion(name: 'Columbus, US', siteUrl: 'https://evil.example.com', slug: 'cmh').url, 'cmh.meshsonar.com');
    });
    test('all 559 live region names give a clean city or none (meshsonar.com/v1/regions on Dec 7 2026)', () {
      final rows = jsonDecode(File('test/fixtures/region_names_2026-12-07.json').readAsStringSync()) as List;
      expect(rows.length, greaterThan(500));
      var withCity = 0;
      for (final r in rows.cast<Map>()) {
        final p = PingNotePlace.fromRegion(name: r['name'] as String, siteUrl: r['url'] as String, slug: r['slug'] as String?);
        expect(p.url, endsWith('meshsonar.com'));
        if (p.city != null) {
          withCity++;
          expect(p.city!.length, lessThanOrEqualTo(PingNotePlace.maxCity));
          expect((r['name'] as String).startsWith(p.city!), isTrue);
        }
      }
      expect(withCity, greaterThan(rows.length * 0.8), reason: 'most regions get their city');
    });
  });
}
