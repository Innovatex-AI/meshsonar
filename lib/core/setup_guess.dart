// First-use setup (Dec 14 2026, Andy: "make it easy ... set radio acct call etc so it's auto and intuitive"): what the app
// can fill in by itself from the radio, so the person only checks it. Pure Dart.

/// An amateur callsign inside a radio name ("Andy - KE4BFI", "KE4BFI-v4", "VE3ABC mobile"), upper case, or null.
/// ITU shapes: one or two prefix characters (letters, or a letter-digit / digit-letter pair), one digit, 1-4 letters.
String? callsignInName(String? name) {
  if (name == null) return null;
  final m = RegExp(r'(?<![A-Za-z0-9])((?:[A-Za-z]{1,2}|[A-Za-z][0-9]|[0-9][A-Za-z])[0-9][A-Za-z]{1,4})(?![A-Za-z0-9])').firstMatch(name);
  return m?.group(1)?.toUpperCase();
}

/// A radio name nobody chose: empty, or the firmware's own "MeshCore-1A2B3C" style placeholder.
bool isPlaceholderRadioName(String? name) {
  final t = name?.trim() ?? '';
  if (t.isEmpty) return true;
  return RegExp(r'^(meshcore|mesh ?core|companion|node)[-_ ]?[0-9a-f]{0,12}$', caseSensitive: false).hasMatch(t);
}

/// The public name to suggest for the map and leaderboard: the radio's own name when someone chose it (at most 40
/// characters, the server's limit), else null.
String? displayFromRadioName(String? name) {
  if (isPlaceholderRadioName(name)) return null;
  final t = name!.trim();
  return t.length <= 40 ? t : t.substring(0, 40).trimRight();
}

/// Whether an account still has no public name of its own: none set, or the server's generic "Driver N".
bool isGenericDriverName(String? display) {
  final t = display?.trim() ?? '';
  return t.isEmpty || RegExp(r'^Driver \d+$').hasMatch(t);
}
