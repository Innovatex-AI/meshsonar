// MeshSonar notes in wardriving pings (Andy, Dec 7 2026): now and then a ping carries a short line about MeshSonar after
// its tag, so people on the channel learn where the coverage map is. Tasteful, not spam:
//
//  * the first ping of a drive carries a start note, the last one an end note (drives of 10 minutes or more);
//  * during a drive, one note every 12 to 18 minutes (random, so it never reads like a timer);
//  * a note that is due waits for a ping that a repeater heard: after a dead stretch, the ping right after the first heard
//    one carries it, so the note actually gets out instead of going into the void;
//  * no note repeats within a drive, and the order is shuffled per drive;
//  * the city and the link come from the drive's own region (the region the phone's GPS is inside, from the region index):
//    "Columbus" and cmh.meshsonar.com. When the region is not known, or its name is not a plain place name, only the notes
//    without a city are used and the link is meshsonar.com. A wrong city would look worse than no city.
//
// The ping text stays "MS:" + tag at the start, so echo matching (the whole text, wardrive_engine.dart), the drive upload
// (by tag) and observers are unchanged. A note adds one space and the line.
//
// MeshCore standard: a channel message is "<sender name>: <text>" and the radio cuts it at MAX_TEXT_LEN = 160 bytes
// (src/helpers/BaseChatMesh.h, sendGroupMessage). A node name is at most 31 bytes, so a note line is at most
// [PingNotes.maxLineBytes]; a longer one (long city + long link) is skipped, never cut mid-link.
import 'dart:convert' show utf8;
import 'dart:math' as math;

enum PingNoteKind { start, mid, end }

class PingNote {
  final PingNoteKind kind;

  /// The line, with `{city}` and `{url}` placeholders.
  final String template;
  const PingNote(this.kind, this.template);

  bool get needsCity => template.contains('{city}');

  String render({String? city, required String url}) =>
      template.replaceAll('{city}', city ?? '').replaceAll('{url}', url);
}

/// The 20 notes Andy approved on Dec 7 2026 (3 start, 3 end, 14 during a drive).
const List<PingNote> pingNoteCatalogue = [
  PingNote(PingNoteKind.start, 'Mapping the {city} mesh with MeshSonar. See the map: {url}'),
  PingNote(PingNoteKind.start, 'Out mapping {city} coverage. Live map: {url}'),
  PingNote(PingNoteKind.start, 'Coverage drive starting. Who hears this? {url}'),
  PingNote(PingNoteKind.end, 'Drive done. Your repeaters are on the {city} map: {url}'),
  PingNote(PingNoteKind.end, 'Thanks, {city} repeaters! See what you covered: {url}'),
  PingNote(PingNoteKind.end, 'Coverage drive wrapped. Results soon at {url}'),
  PingNote(PingNoteKind.mid, 'Try MeshSonar: drive and map your mesh. Free, iPhone and Android. {url}'),
  PingNote(PingNoteKind.mid, 'Where does your repeater reach? MeshSonar maps it: {url}'),
  PingNote(PingNoteKind.mid, 'MeshSonar needs observers in {city}. Run one: {url}'),
  PingNote(PingNoteKind.mid, 'Repeater on a hill? Plan links with MeshSonar: {url}'),
  PingNote(PingNoteKind.mid, 'Map your mesh while you drive. MeshSonar is free: {url}'),
  PingNote(PingNoteKind.mid, '{city} coverage map, built by drivers like you: {url}'),
  PingNote(PingNoteKind.mid, 'Help fill in the {city} map: drive with MeshSonar. {url}'),
  PingNote(PingNoteKind.mid, 'Is your node heard? Check the {city} mesh map: {url}'),
  PingNote(PingNoteKind.mid, 'Propagation for {city} right now: {url}/propagation'),
  PingNote(PingNoteKind.mid, 'Turn a spare radio into an observer. How: {url}'),
  PingNote(PingNoteKind.mid, 'MeshSonar: chats, contacts and coverage for MeshCore. {url}'),
  PingNote(PingNoteKind.mid, 'New to MeshCore in {city}? Start here: {url}'),
  PingNote(PingNoteKind.mid, 'Every ping is a data point. Add yours: {url}'),
  PingNote(PingNoteKind.mid, 'Planning a repeater? Use real drive data: {url}'),
];

/// Where a drive is, for a note: the city word and the link. Both null when the region is not known.
class PingNotePlace {
  final String? city;
  final String url;
  const PingNotePlace({this.city, this.url = defaultUrl});

  static const String defaultUrl = 'meshsonar.com';

  /// The longest place name a note takes; a longer one falls back to the notes without a city (nothing is cut).
  static const int maxCity = 22;

  /// From a region of the region index: [name] like "Columbus, US" or "Columbus" and [siteUrl] like
  /// "https://cmh.meshsonar.com". The city is the part before the first comma ("Connecticut Statewide" reads as
  /// "Connecticut"), used only when it reads as a plain place name of at most [maxCity] characters; the link is the
  /// site's host.
  factory PingNotePlace.fromRegion({required String name, required String siteUrl, String? slug}) {
    var first = name.split(',').first.trim();
    if (first.endsWith(' Statewide')) first = first.substring(0, first.length - ' Statewide'.length).trim();
    // Letters of any script (Almería, Düsseldorf), spaces, . ' - & / (Gulfport/Biloxi); no shouting caps names.
    final placeLike = RegExp(r"^\p{L}[\p{L} .'\-&/]*[\p{L}.]$", unicode: true).hasMatch(first) &&
        first.length <= maxCity &&
        first != first.toUpperCase();
    var host = Uri.tryParse(siteUrl)?.host ?? '';
    if (!host.endsWith('meshsonar.com')) host = slug == null || slug.isEmpty ? defaultUrl : '$slug.meshsonar.com';
    return PingNotePlace(city: placeLike ? first : null, url: host.isEmpty ? defaultUrl : host);
  }
}

/// Decides which ping of a drive carries a note. One per drive: create it at the drive's start.
class PingNotes {
  final DateTime Function() _clock;
  final math.Random _random;

  /// Where the drive is now (read at each note, so a drive that crosses into the next region names the new one).
  final PingNotePlace Function() place;

  /// Off in Settings: no notes at all.
  final bool Function() enabled;

  /// MeshCore MAX_TEXT_LEN (160) - the longest name and ": " (33) - "MS:" + the 10-character tag + a space (14).
  static const int maxLineBytes = 160 - 33 - 14;

  static const Duration minGap = Duration(minutes: 12);
  static const Duration maxGap = Duration(minutes: 18);

  /// A drive shorter than this gets no end note.
  static const Duration minDriveForEnd = Duration(minutes: 10);

  /// How long a due note waits for a heard ping before it gives up until the next window.
  static const Duration maxHold = Duration(minutes: 10);

  late final DateTime _started;
  DateTime? _lastNote;
  late Duration _gap;
  bool _startSent = false;
  bool _lastHeard = false;
  int _pings = 0;
  final Set<String> _used = {};
  late final List<PingNote> _order;

  PingNotes({required this.place, required this.enabled, DateTime Function()? clock, math.Random? random})
      : _clock = clock ?? DateTime.now,
        _random = random ?? math.Random() {
    _started = _clock();
    _gap = _nextGap();
    _order = [...pingNoteCatalogue]..shuffle(_random);
  }

  Duration _nextGap() => minGap + Duration(seconds: _random.nextInt((maxGap - minGap).inSeconds + 1));

  /// The note picked for the ping about to go out, applied by [noteSent] once that ping is on the air. A ping the
  /// airtime budget skips never calls [noteSent], so its note stays due for the next one.
  ({String line, String template, PingNoteKind kind})? _pending;

  /// The note line for the ping about to go out, or null for a plain ping. Call once per ping; then [noteSent] when the
  /// ping went out, and [recordResult] with what was heard.
  String? noteForNextPing() {
    _pending = null;
    if (!enabled()) return null;
    final now = _clock();
    if (!_startSent && _pings == 0) {
      final line = _pick(PingNoteKind.start);
      if (line != null) return line;
    }
    final last = _lastNote ?? _started;
    final due = last.add(_gap);
    if (now.isBefore(due)) return null;
    if (now.isAfter(due.add(maxHold))) {
      // Nothing was heard for a long while: this window passes, the next one starts now.
      _lastNote = now;
      _gap = _nextGap();
      return null;
    }
    // Due: wait until the last ping was heard by a repeater, so the note goes out where someone hears it.
    if (_pings > 0 && !_lastHeard) return null;
    return _pick(PingNoteKind.mid);
  }

  /// The ping carrying the last picked note went on the air: the note counts as used and the next window starts.
  void noteSent() {
    final p = _pending;
    if (p == null) return;
    _pending = null;
    _used.add(p.template);
    if (p.kind == PingNoteKind.start) _startSent = true;
    if (p.kind != PingNoteKind.end) {
      _lastNote = _clock();
      _gap = _nextGap();
    }
  }

  /// After each ping: [heardBy] = how many repeaters heard it.
  void recordResult({required int heardBy}) {
    _pings++;
    _lastHeard = heardBy > 0;
  }

  /// The end note for the drive's last ping, or null (short drive, notes off, or nothing left).
  String? endNote() {
    _pending = null;
    if (!enabled()) return null;
    if (_clock().difference(_started) < minDriveForEnd) return null;
    return _pick(PingNoteKind.end);
  }

  String? _pick(PingNoteKind kind) {
    final p = place();
    for (final n in _order) {
      if (n.kind != kind || _used.contains(n.template)) continue;
      if (n.needsCity && p.city == null) continue;
      final line = n.render(city: p.city, url: p.url);
      if (utf8.encode(line).length > maxLineBytes) continue;
      _pending = (line: line, template: n.template, kind: kind);
      return line;
    }
    return null;
  }
}
