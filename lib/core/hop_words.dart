// How a hop of a route is written everywhere in the app: the repeater's NAME, never its hash (Andy, 2026-12-24). The website has the same
// words (src/lib/meshcore/hop-words.ts). A hash is only the first 1 to 3 bytes of a key, so several repeaters can fit it, and the words say
// how sure the name is: "Scooter", "Likely Scooter", "Scooter or Ridge", "Scooter, Ridge or 3 more", "Unknown repeater". Pure Dart.

const unknownHop = 'Unknown repeater';

/// "A or B", "A, B or 3 more". [total] also counts the ones not listed.
String eitherOf(Iterable<String> names, [int? total]) {
  final list = names.toSet().toList();
  final n = total == null || total < list.length ? list.length : total;
  if (list.isEmpty) return unknownHop;
  if (n == 1) return list.first;
  if (list.length == 1) return '${list.first} or ${n - 1} more';
  return n > 2 ? '${list[0]}, ${list[1]} or ${n - 2} more' : '${list[0]} or ${list[1]}';
}

/// What a hop is called: [name] when one repeater was picked ([sure] false = "Likely"), else the ones it could be.
String hopWords({String? name, bool sure = true, Iterable<String> candidates = const [], int? total}) {
  if (name != null && name.trim().isNotEmpty) return sure ? name.trim() : 'Likely ${name.trim()}';
  final list = candidates.toSet().toList();
  if (list.length == 1 && (total ?? 1) <= 1) return 'Likely ${list.first}';
  return eitherOf(list, total);
}

/// How many repeaters a hop's words stand for: 12 for "A, B or 10 more", 1 for a name.
int hopMatches(String words) {
  final m = RegExp(r'^(.+) or (\d+) more$').firstMatch(words);
  return m == null ? 1 : int.parse(m[2]!) + (m[1]!.contains(', ') ? 2 : 1);
}

/// A path's hops in words, with what holds for all of them taken out to be said once: [likely] when every named hop is only likely,
/// [unclear] when no hop is one repeater. One uncertain hop among sure ones keeps its own "Likely".
({List<String> names, bool likely, bool unclear}) pathWords(List<String> hops) {
  final one = [for (final h in hops) if (hopMatches(h) == 1 && h != unknownHop) h];
  final likely = one.isNotEmpty && one.every((h) => h.startsWith('Likely '));
  return (
    names: [for (final h in hops) likely && h.startsWith('Likely ') ? h.substring(7) : h],
    likely: likely,
    unclear: hops.isNotEmpty && hops.every((h) => hopMatches(h) > 1),
  );
}
