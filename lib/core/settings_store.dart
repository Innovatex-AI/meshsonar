// Settings persisted as one JSON file, written atomically (temp file + rename). Missing or corrupt → defaults; there but
// unreadable (locked phone) → SettingsUnreadable, so the app never treats a locked file as a new install.
// Pure Dart: no Flutter imports.
import 'dart:convert';
import 'dart:io';

import 'api.dart';

class FileSettingsStore implements SettingsStore {
  final File file;
  Future<void> _last = Future<void>.value();

  FileSettingsStore(this.file);

  @override
  Future<Settings> load() async {
    if (!await file.exists()) return const Settings();
    final String text;
    try {
      text = await file.readAsString();
    } on FileSystemException catch (e) {
      // The file is there but cannot be read right now (iOS: a background launch before the phone was first unlocked).
      // That is NOT a new install: defaults here would make a second driver and then overwrite the real settings.
      throw SettingsUnreadable('$e');
    }
    try {
      final j = jsonDecode(text);
      if (j is! Map) return const Settings();
      return Settings.fromJson(j.cast<String, dynamic>());
    } catch (_) {
      return const Settings(); // damaged content: defaults, as before
    }
  }

  @override
  Future<void> save(Settings settings) {
    // Serialize saves so two quick saves can't race on the temp file.
    final next = _last.then((_) async {
      await file.parent.create(recursive: true);
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(jsonEncode(settings.toJson()), flush: true);
      await tmp.rename(file.path);
    });
    _last = next.then<void>((_) {}, onError: (_) {});
    return next;
  }
}
