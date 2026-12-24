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
