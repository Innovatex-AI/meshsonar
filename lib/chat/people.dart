// PeopleStore: nicknames, notes and blocks. They belong to a key, not to a contact, so they survive a delete and work for
// somebody who was only heard. Pure Dart.
//
// Where they live:
//  * a radio with MeshSonar Firmware keeps them itself (GET/POST /people, lib/core/msradio/ms_api.dart); the phone holds a
//    copy. The radio's records win; what was written on this phone for that radio before it could keep them goes up once.
//  * any other MeshCore radio has no place for them: they stay on this phone, per radio.
//
// Merging is per field, against the value both sides last agreed on (base): only the radio changed it = the radio's value;
// only the phone changed it = the phone's goes up; both = the radio's.
import 'dart:async';
import 'dart:convert';

import 'db/people_repository.dart';
import 'models.dart' show ContactType;
import 'store.dart';

export 'db/people_repository.dart' show PersonRecord;

/// The radio has no people records (any radio without MeshSonar Firmware, or an older version of it).
class PeopleUnsupported implements Exception {
  const PeopleUnsupported();
}

/// A record as the radio holds it.
class RadioPerson {
  final String key12;
  final String nick;
  final String note;
  final bool blocked;
  const RadioPerson({required this.key12, this.nick = '', this.note = '', this.blocked = false});
}

/// A node on the radio's own heard list.
class RadioHeard {
  final String publicKey;
  final String name;
  final ContactType? type;
  final int? lastSecs;
  final int? hops;
  final double? lat, lon;
  final bool isContact;
  const RadioHeard({required this.publicKey, required this.name, this.type, this.lastSecs, this.hops, this.lat, this.lon, this.isContact = false});
}

/// The radio's side. Every call may throw: [PeopleUnsupported] when the radio has no such thing, anything else = try later.
abstract interface class PeopleRadio {
  Future<List<RadioPerson>> people();

  /// A field left out stays as it is, an empty one is cleared.
  Future<RadioPerson> savePerson(String key, {String? nick, String? note, bool? blocked});
  Future<List<RadioHeard>> heard({String? name});
}

/// Where the records of a radio are kept.
enum PeopleHome { unknown, radio, phone }

/// The longest nickname and note, in UTF-8 bytes, a radio keeps.
const int maxNickBytes = 31;
const int maxRadioNoteBytes = 80;

/// [s] cut to [max] UTF-8 bytes, never inside a character.
String clampUtf8(String s, int max) {
  if (utf8.encode(s).length <= max) return s;
  final out = StringBuffer();
  var n = 0;
  for (final r in s.runes) {
    final c = String.fromCharCode(r);
    n += utf8.encode(c).length;
    if (n > max) break;
    out.write(c);
  }
  return out.toString().trimRight();
}

class PeopleStore {
  final ChatStore store;

  /// The radio whose contacts are on screen (connected or last used).
  final String? Function() radioId;
  final void Function() onChanged;
  PeopleStore({required this.store, required this.radioId, required this.onChanged});

  PeopleRadio? _radio;
  String? _radioFor;
  Future<void> _tail = Future.value();

  static String _kHome(String id) => 'people.home:$id';

  /// Where the records of the radio on screen are kept. Remembered, so it is right while the radio is away.
  PeopleHome get home {
    final id = radioId();
    final v = id == null ? null : store.db.setting(_kHome(id));
    return switch (v) { 'radio' => PeopleHome.radio, 'phone' => PeopleHome.phone, _ => PeopleHome.unknown };
  }

  void _setHome(String id, PeopleHome h) {
    if (store.db.setting(_kHome(id)) != h.name) store.db.putSetting(_kHome(id), h.name);
  }

  // ------------------------------------------------------------------ reading

  PersonRecord? get(String key) {
    final id = radioId();
    return id == null ? null : store.people.get(id, key);
  }

  String? nickOf(String key) {
    final n = get(key)?.nick.trim();
    return n == null || n.isEmpty ? null : n;
  }

  /// Every nickname by the first 12 hex of the key.
  Map<String, String> nicknames() {
    final id = radioId();
    if (id == null) return const {};
    return _nicks ??= {for (final p in store.people.list(id)) if (p.nick.trim().isNotEmpty) p.key12: p.nick.trim()};
  }

  Map<String, String>? _nicks;

  bool isBlocked(String key) => get(key)?.blocked ?? false;

  List<PersonRecord> get blocked {
    final id = radioId();
    return id == null ? const [] : store.people.blocked(id);
  }

  Map<String, String>? _nickByName;
  Set<String>? _blockedNames;

  void invalidateNames() {
    _nicks = null;
    _nickByName = null;
    _blockedNames = null;
  }

  void _names() {
    final nicks = <String, String>{};
    final no = <String>{};
    final id = radioId();
    if (id != null) {
      for (final r in store.people.advertisedNames(id)) {
        if (!r.unique) continue; // two radios with one name: nobody can tell who wrote
        if (r.nick.trim().isNotEmpty) nicks[r.name] = r.nick.trim();
        if (r.blocked) no.add(r.name);
      }
    }
    _nickByName = nicks;
    _blockedNames = no;
  }

  /// What to show for somebody a channel message names: channel messages carry only the radio's name. The nickname when that
  /// name belongs to one known radio, else the name itself. Text that goes on air (a mention, a reply) keeps the name.
  String shownName(String name) {
    if (_nickByName == null) _names();
    return _nickByName![name] ?? name;
  }

  /// The channel sender [name] is a blocked person (and nobody else known has that name).
  bool isBlockedName(String name) {
    if (_blockedNames == null) _names();
    return _blockedNames!.contains(name);
  }

  // ------------------------------------------------------------------ writing

  /// Changes what is given, on the phone at once and then on a radio that keeps these records.
  void save(String key, {String? nick, String? note, bool? blocked}) {
    final id = radioId();
    if (id == null || key.length < 12) return;
    final was = store.people.get(id, key) ?? PersonRecord(radioId: id, key12: PeopleRepository.key12Of(key));
    store.people.save(was.withValues(nick: nick == null ? null : clampUtf8(nick.trim(), maxNickBytes), note: note?.trim(), blocked: blocked));
    _fire();
    final r = _radio;
    if (r != null && _radioFor == id && home != PeopleHome.phone) {
      unawaited(_queue(() => _push(r, id, was.key12)).catchError((Object _) {})); // stays different from its base: the next sync sends it
    }
  }

  void _fire() {
    invalidateNames();
    onChanged();
  }

  // ------------------------------------------------------------------ the radio

  /// A radio is up; [radio] null = it keeps no such records (any radio without MeshSonar Firmware).
  Future<void> attach(String id, PeopleRadio? radio) async {
    _radio = radio;
    _radioFor = id;
    invalidateNames();
    if (radio == null) {
      _setHome(id, PeopleHome.phone);
      return;
    }
    await sync();
  }

  void detach() {
    _radio = null;
    _radioFor = null;
  }

  Future<T> _queue<T>(Future<T> Function() job) {
    final done = _tail.then((_) => job());
    _tail = done.then((_) {}, onError: (_) {});
    return done;
  }

  /// Reads the radio's records and brings both sides together. Never throws; false when the radio did not answer.
  Future<bool> sync() {
    final r = _radio, id = _radioFor;
    if (r == null || id == null) return Future.value(false);
    return _queue(() async {
      try {
        final there = await r.people();
        if (!identical(_radio, r)) return false;
        _setHome(id, PeopleHome.radio);
        final changed = _merge(id, there);
        if (changed) _fire();
        for (final p in store.people.list(id)) {
          if (_open(p)) await _push(r, id, p.key12);
        }
        return true;
      } on PeopleUnsupported {
        _setHome(id, PeopleHome.phone);
        return true;
      } catch (_) {
        return false;
      }
    });
  }

  static String _note(PersonRecord p) => clampUtf8(p.note, maxRadioNoteBytes);
  static String _nick(PersonRecord p) => clampUtf8(p.nick, maxNickBytes);

  /// Something here the radio does not have yet.
  static bool _open(PersonRecord p) => _nick(p) != (p.baseNick ?? '') || _note(p) != (p.baseNote ?? '') || p.blocked != (p.baseBlocked ?? false);

  bool _merge(String id, List<RadioPerson> there) {
    final mine = {for (final p in store.people.list(id)) p.key12: p};
    final theirs = {for (final p in there) p.key12: p};
    var changed = false;
    // A radio that was wiped comes back empty: that is not the person clearing every nickname. Everything goes up again.
    final wiped = there.isEmpty && mine.values.where((p) => p.synced && !p.isEmpty).length >= 2;
    store.db.transaction(() {
      for (final t in there) {
        final p = mine[t.key12] ?? PersonRecord(radioId: id, key12: t.key12);
        final next = p
            .withValues(
              nick: _pick(p.nick, _nick(p), p.baseNick, t.nick),
              note: _pick(p.note, _note(p), p.baseNote, t.note),
              blocked: p.baseBlocked == null ? (t.blocked || p.blocked) : (t.blocked == p.baseBlocked ? p.blocked : t.blocked),
            )
            .withBase(nick: t.nick, note: t.note, blocked: t.blocked);
        changed = changed || next.nick != p.nick || next.note != p.note || next.blocked != p.blocked;
        store.people.save(next);
      }
      for (final p in mine.values) {
        if (!p.synced || theirs.containsKey(p.key12)) continue;
        if (wiped) {
          store.people.save(p.withoutBase());
          continue;
        }
        // Cleared on the radio; a field changed here since stays and goes up.
        final next = p
            .withValues(
              nick: _pick(p.nick, _nick(p), p.baseNick, ''),
              note: _pick(p.note, _note(p), p.baseNote, ''),
              blocked: p.baseBlocked == true ? false : p.blocked,
            )
            .withBase(nick: '', note: '', blocked: false);
        changed = changed || next.nick != p.nick || next.note != p.note || next.blocked != p.blocked;
        store.people.save(next);
      }
    });
    return changed;
  }

  /// [local] as written, [sent] = as a radio would keep it, [base] = last agreed, [radio] = the radio's now.
  static String _pick(String local, String sent, String? base, String radio) {
    if (base == null) return radio.isEmpty || radio == sent ? local : radio;
    return radio == base || radio == sent ? local : radio;
  }

  Future<void> _push(PeopleRadio r, String id, String key12) async {
    final p = store.people.get(id, key12);
    if (p == null || !_open(p)) return;
    final nick = _nick(p), note = _note(p);
    try {
      await r.savePerson(
        key12,
        nick: nick == (p.baseNick ?? '') ? null : nick,
        note: note == (p.baseNote ?? '') ? null : note,
        blocked: p.blocked == (p.baseBlocked ?? false) ? null : p.blocked,
      );
    } on PeopleUnsupported {
      _setHome(id, PeopleHome.phone);
      rethrow;
    }
    // Written again meanwhile: only the base moves, the newer text goes with its own push.
    final now = store.people.get(id, key12);
    if (now != null) store.people.save(now.withBase(nick: nick, note: note, blocked: p.blocked));
  }

  /// The radio's heard list; empty when it has none or does not answer.
  Future<List<RadioHeard>> radioHeard({String? name}) async {
    final r = _radio;
    if (r == null || home == PeopleHome.phone) return const [];
    try {
      return await r.heard(name: name);
    } catch (_) {
      return const [];
    }
  }
}
