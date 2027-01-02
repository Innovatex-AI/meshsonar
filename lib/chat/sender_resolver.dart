// Who wrote a channel message? The message carries only a name, and a direct message needs the person's key. Looked up where
// it can be known, nearest first, and the first place that knows the name answers:
//   1. the radio's contacts          2. adverts this phone heard through the radio
//   3. the radio's own heard list    4. the MeshSonar website
// More than one radio with the name = the person picks. Pure Dart.
import 'models.dart';
import 'people.dart';
import 'store.dart';

enum SenderSource { contact, heard, radio, site }

class SenderMatch {
  final String publicKey;
  final String name;
  final SenderSource source;
  final ContactType type;
  final int? lastHeardMs;
  final int? hops;
  final double? lat, lon;
  const SenderMatch({required this.publicKey, required this.name, required this.source, this.type = ContactType.companion, this.lastHeardMs, this.hops, this.lat, this.lon});

  bool get isContact => source == SenderSource.contact;
  bool get hasPosition => lat != null && lon != null;
}

class SenderAnswer {
  final List<SenderMatch> matches;

  /// The website was needed and could not be asked.
  final bool siteFailed;
  const SenderAnswer(this.matches, {this.siteFailed = false});

  SenderMatch? get single => matches.length == 1 ? matches.first : null;
}

typedef SenderLookup = Future<List<SenderMatch>> Function(String name);

class SenderResolver {
  final ChatStore store;
  final String? Function() radioId;

  /// The radio's heard list by name; null = this radio has none.
  final Future<List<RadioHeard>> Function(String name)? radioHeard;

  /// The website; throws when it cannot be reached.
  final SenderLookup? site;
  const SenderResolver({required this.store, required this.radioId, this.radioHeard, this.site});

  /// What the phone knows by itself, at once.
  List<SenderMatch> known(String name) {
    final id = radioId();
    final want = name.trim();
    if (id == null || want.isEmpty) return const [];
    final contacts = _exact(want, [
      for (final c in store.contacts.list(id, type: ContactType.companion))
        SenderMatch(publicKey: c.publicKey, name: c.name, source: SenderSource.contact, lastHeardMs: c.heardAtMs, hops: c.pathHops, lat: c.lat, lon: c.lon)
    ]);
    if (contacts.isNotEmpty) return contacts;
    return _exact(want, [
      for (final a in store.adverts.byName(id, want))
        if (a.publicKey != id)
          SenderMatch(publicKey: a.publicKey, name: a.name, source: SenderSource.heard, type: a.type ?? ContactType.companion, lastHeardMs: a.lastTsMs, hops: a.pathLen, lat: a.lat, lon: a.lon)
    ]);
  }

  Future<SenderAnswer> resolve(String name) async {
    final want = name.trim();
    final here = known(want);
    if (here.isNotEmpty || want.isEmpty) return SenderAnswer(here);
    final own = radioId();
    final heard = radioHeard;
    if (heard != null) {
      try {
        final there = _exact(want, [
          for (final h in await heard(want))
            if (h.publicKey != own)
              SenderMatch(
                  publicKey: h.publicKey,
                  name: h.name,
                  source: SenderSource.radio,
                  type: h.type ?? ContactType.companion,
                  lastHeardMs: h.lastSecs == null ? null : h.lastSecs! * 1000,
                  hops: h.hops,
                  lat: h.lat,
                  lon: h.lon)
        ]);
        if (there.isNotEmpty) return SenderAnswer(there);
      } catch (_) {
        // the website may still know
      }
    }
    final ask = site;
    if (ask == null) return const SenderAnswer([]);
    try {
      return SenderAnswer(_exact(want, [
        for (final m in await ask(want))
          if (m.publicKey != own) m
      ]));
    } catch (_) {
      return const SenderAnswer([], siteFailed: true);
    }
  }

  /// People called exactly [want]; when nobody is, the same letters in another case. One row per key, newest first.
  static List<SenderMatch> _exact(String want, List<SenderMatch> all) {
    final people = [for (final m in all) if (m.type == ContactType.companion) m];
    var hit = [for (final m in people) if (m.name.trim() == want) m];
    if (hit.isEmpty) {
      final low = want.toLowerCase();
      hit = [for (final m in people) if (m.name.trim().toLowerCase() == low) m];
    }
    final seen = <String>{};
    return [for (final m in hit) if (seen.add(m.publicKey.toLowerCase())) m]..sort((a, b) => (b.lastHeardMs ?? 0).compareTo(a.lastHeardMs ?? 0));
  }
}
