// The names of the observers and nodes the app has read since it started, by their id. A filter or a link holds only the id;
// this is how its chip can say the name. Filled where the server's answers are parsed, kept in memory only.
class SeenNames {
  SeenNames._();
  static const _max = 5000;
  static final Map<String, String> _names = {};

  static void put(String id, String? name) {
    final n = name?.trim() ?? '';
    if (n.isEmpty || n == id) return;
    if (_names.length >= _max && !_names.containsKey(id)) _names.remove(_names.keys.first);
    _names[id] = n;
  }

  static String? of(String id) => _names[id];

  static void clear() => _names.clear();
}
