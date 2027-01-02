import 'package:sqlite3/sqlite3.dart';

import 'chat_database.dart';

/// What the person wrote about somebody: nickname, note, blocked. Keyed by the first 6 bytes of the key (12 hex), per radio.
class PersonRecord {
  final String radioId;
  final String key12;
  final String nick;
  final String note;
  final bool blocked;

  /// What the radio and the phone last agreed on; null = never exchanged with a radio.
  final String? baseNick;
  final String? baseNote;
  final bool? baseBlocked;
  const PersonRecord({
    required this.radioId,
    required this.key12,
    this.nick = '',
    this.note = '',
    this.blocked = false,
    this.baseNick,
    this.baseNote,
    this.baseBlocked,
  });

  bool get isEmpty => nick.isEmpty && note.isEmpty && !blocked;
  bool get synced => baseNick != null;

  PersonRecord withValues({String? nick, String? note, bool? blocked}) => PersonRecord(
      radioId: radioId,
      key12: key12,
      nick: nick ?? this.nick,
      note: note ?? this.note,
      blocked: blocked ?? this.blocked,
      baseNick: baseNick,
      baseNote: baseNote,
      baseBlocked: baseBlocked);

  PersonRecord withBase({required String nick, required String note, required bool blocked}) => PersonRecord(
      radioId: radioId, key12: key12, nick: this.nick, note: this.note, blocked: this.blocked, baseNick: nick, baseNote: note, baseBlocked: blocked);

  /// As one the radio has never heard of.
  PersonRecord withoutBase() => PersonRecord(radioId: radioId, key12: key12, nick: nick, note: note, blocked: blocked);
}

class PeopleRepository {
  final ChatDatabase db;
  PeopleRepository(this.db);

  static PersonRecord _row(Row r) => PersonRecord(
        radioId: r['radio_id'] as String,
        key12: r['key12'] as String,
        nick: r['nick'] as String,
        note: r['note'] as String,
        blocked: (r['blocked'] as int) != 0,
        baseNick: r['base_nick'] as String?,
        baseNote: r['base_note'] as String?,
        baseBlocked: r['base_blocked'] == null ? null : (r['base_blocked'] as int) != 0,
      );

  static String key12Of(String key) => key.toLowerCase().substring(0, 12);

  PersonRecord? get(String radioId, String key) {
    if (key.length < 12) return null;
    final r = db.raw.select('SELECT * FROM people WHERE radio_id = ? AND key12 = ?', [radioId, key12Of(key)]);
    return r.isEmpty ? null : _row(r.first);
  }

  List<PersonRecord> list(String radioId) =>
      db.raw.select('SELECT * FROM people WHERE radio_id = ? ORDER BY key12', [radioId]).map(_row).toList();

  List<PersonRecord> blocked(String radioId) =>
      db.raw.select('SELECT * FROM people WHERE radio_id = ? AND blocked = 1 ORDER BY key12', [radioId]).map(_row).toList();

  /// Writes the record and the copy on the contact (when there is one).
  void save(PersonRecord p) => db.transaction(() {
        db.raw.execute('''
INSERT INTO people(radio_id, key12, nick, note, blocked, base_nick, base_note, base_blocked) VALUES (?,?,?,?,?,?,?,?)
ON CONFLICT(radio_id, key12) DO UPDATE SET nick = excluded.nick, note = excluded.note, blocked = excluded.blocked,
  base_nick = excluded.base_nick, base_note = excluded.base_note, base_blocked = excluded.base_blocked
''', [p.radioId, p.key12, p.nick, p.note, p.blocked ? 1 : 0, p.baseNick, p.baseNote, p.baseBlocked == null ? null : (p.baseBlocked! ? 1 : 0)]);
        db.raw.execute("UPDATE contacts SET custom_name = nullif(?, ''), notes = ?, blocked = ? WHERE radio_id = ? AND substr(pubkey, 1, 12) = ?",
            [p.nick, p.note, p.blocked ? 1 : 0, p.radioId, p.key12]);
      });

  void delete(String radioId, String key12) => db.transaction(() {
        db.raw.execute("UPDATE contacts SET custom_name = NULL, notes = '', blocked = 0 WHERE radio_id = ? AND substr(pubkey, 1, 12) = ?", [radioId, key12]);
        db.raw.execute('DELETE FROM people WHERE radio_id = ? AND key12 = ?', [radioId, key12]);
      });

  /// The names people with a nickname or a block advertise under: [name] is theirs alone when no other key was heard under it.
  List<({String key12, String nick, bool blocked, String name, bool unique})> advertisedNames(String radioId) => [
        for (final r in db.raw.select('''
WITH known AS (
  SELECT pubkey, name FROM contacts WHERE radio_id = ?1 AND type = 1
  UNION SELECT pubkey, name FROM adverts_seen WHERE radio_id = ?1 AND coalesce(type, 1) = 1 AND name <> ''
)
SELECT p.key12, p.nick, p.blocked, k.name, (SELECT count(DISTINCT substr(o.pubkey, 1, 12)) FROM known o WHERE o.name = k.name) AS n
FROM people p JOIN known k ON substr(k.pubkey, 1, 12) = p.key12
WHERE p.radio_id = ?1 AND (p.nick <> '' OR p.blocked = 1)''', [radioId]))
          (key12: r['key12'] as String, nick: r['nick'] as String, blocked: (r['blocked'] as int) != 0, name: r['name'] as String, unique: (r['n'] as int) == 1)
      ];
}
