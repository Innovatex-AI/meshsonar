// Copy that contradicts the automatic driver key or the removal of the Simulator must not come back in a string a
// person can read. Reads every string literal in lib/ui and lib/app/messages.dart.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _meshTrackDir = 'lib/ui/meshtrack';

final RegExp literal = RegExp(r"'((?:[^'\\\n]|\\.)*)'|" r'"((?:[^"\\\n]|\\.)*)"');
final RegExp _plainBanned = RegExp(r'\b(paths?|hops?|hash(es)?|flood(s|ed|ing)?|adverts?|slots?)\b', caseSensitive: false);
final RegExp _meshTrackBanned =
    RegExp(r'\b(paths?|hops?|hash(es)?|flood(s|ed|ing)?|adverts?|slots?|beacon(s|ed|ing)?)\b', caseSensitive: false);

/// The protocol words a person must not read on the screen at [path]: the plain-words list, plus "beacon" on MeshTrack's.
RegExp bannedFor(String path) => path.startsWith(_meshTrackDir) ? _meshTrackBanned : _plainBanned;

void main() {
  test('no stale approval / request-a-key / Lovable wording in user-facing strings', () {
    final banned = RegExp(
      r"approval|admin approves|an admin needs|Request a (new )?(driver )?key|Request one|request a new key|Lovable|THIRD_PARTY_NOTICES|server admin",
      caseSensitive: false,
    );
    final files = [
      ...Directory('lib/ui').listSync(recursive: true).whereType<File>(),
      File('lib/app/messages.dart'),
      File('lib/app/app_state.dart'),
    ].where((f) => f.path.endsWith('.dart'));
    final hits = <String>[];
    for (final f in files) {
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final l = lines[i].trimLeft();
        if (l.startsWith('//')) continue;
        if (!l.contains("'") && !l.contains('"')) continue;
        if (banned.hasMatch(l)) hits.add('${f.path}:${i + 1}: $l');
      }
    }
    expect(hits, isEmpty, reason: hits.join('\n'));
  });

  // Chat plan 2.1: protocol words appear only in Details sheets, Advanced rows and the Console. A line that is one of those
  // says so with a trailing `// copy-ok: why` comment; everything else in the primary Chat screens must use the plain words.
  test('Chat primary screens use plain words: no Path, hops, hash, flood, Advert or "slot N"', () {

    final files = <File>[
      ...Directory('lib/ui/chat').listSync().whereType<File>(),
      ...Directory('lib/ui/contacts').listSync().whereType<File>(),
      // MeshTrack (MT-6 builds it; checked as soon as the folder exists).
      if (Directory(_meshTrackDir).existsSync()) ...Directory(_meshTrackDir).listSync(recursive: true).whereType<File>(),
      File('lib/ui/shell/chat_tab.dart'),
      File('lib/ui/tools/ping_result_sheet.dart'),
      File('lib/ui/radios/repeater_admin/login_sheet.dart'),
      File('lib/ui/radios/repeater_admin/repeater_dashboard_screen.dart'),
      File('lib/ui/radios/repeater_admin/dashboard_widgets.dart'),
      File('lib/chat/chat_copy.dart'),
      File('lib/chat/delivery_text.dart'),
      File('lib/chat/message_info.dart'),
    ].where((f) => f.path.endsWith('.dart') && f.existsSync());
    final hits = <String>[];
    for (final f in files) {
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final l = lines[i].replaceAll(RegExp(r'\$\{[^}]*\}'), ' ');
        final t = lines[i].trimLeft();
        if (t.startsWith('//') || t.startsWith('import ') || t.startsWith('export ') || lines[i].contains('copy-ok') || lines[i].contains('Key(')) continue;
        for (final m in literal.allMatches(l)) {
          var text = m.group(1) ?? m.group(2) ?? '';
          text = text.replaceAll(RegExp(r'\$\{[^}]*\}'), ' ').replaceAll(RegExp(r'\$[A-Za-z_]\w*'), ' ');
          if (text.startsWith('package:') || text.startsWith('dart:')) continue;
          // Keys, symbol names and identifiers are not copy: only strings with a space or a capital/sentence shape count.
          if (!text.contains(' ') && text.toLowerCase() == text) continue;
          if (bannedFor(f.path).hasMatch(text)) hits.add('${f.path}:${i + 1}: $text');
        }
      }
    }
    expect(hits, isEmpty, reason: 'Use the plain word (Route, repeaters, Announce myself, searching; MeshTrack: share, position) or mark the line `// copy-ok: Details/Advanced`:\n${hits.join('\n')}');
  });

  test('MeshTrack screens also never say "beacon" (internal word only, plan section 7); other screens are not affected', () {
    expect(bannedFor('$_meshTrackDir/group_sheet.dart').hasMatch('Beacon sent'), isTrue);
    expect(bannedFor('$_meshTrackDir/group_sheet.dart').hasMatch('beacons'), isTrue);
    expect(bannedFor('$_meshTrackDir/group_sheet.dart').hasMatch('Send my position'), isFalse);
    expect(bannedFor('lib/ui/chat/channel_detail_screen.dart').hasMatch('Beacon sent'), isFalse);
    expect(bannedFor('lib/ui/chat/channel_detail_screen.dart').hasMatch('3 hops'), isTrue);
  });

  test('empty searches say the same thing everywhere (chat_copy)', () {
    final dirs = [Directory('lib/ui/chat'), Directory('lib/ui/contacts')];
    final hits = <String>[];
    for (final d in dirs) {
      for (final f in d.listSync().whereType<File>().where((f) => f.path.endsWith('.dart'))) {
        final src = f.readAsStringSync();
        if (src.contains("'Nothing found'") || src.contains("'No matches for")) hits.add(f.path);
      }
    }
    expect(hits, isEmpty, reason: 'Use noMatchesTitle() from chat/chat_copy.dart:\n${hits.join('\n')}');
  });

  // Messaging plan r2, slice 4 (D10): one word for sending a failed message again, "Send again", everywhere a person reads
  // it: the thread, the menu, Details, notifications, CarPlay and Android Auto. "Try again", "Resend", "Retry" and
  // "Retry all" must not come back as a label in chat strings ("…then try again." in an error sentence is fine).
  test('chat says "Send again", never Try again / Resend / Retry as a label', () {
    final banned = RegExp(r'^(try again|retry( all)?|resend( all)?)$|\bresend', caseSensitive: false);
    final files = <File>[
      ...Directory('lib/ui/chat').listSync().whereType<File>(),
      ...Directory('lib/chat').listSync().whereType<File>(),
      File('lib/ui/contacts/message_details.dart'),
      File('lib/alerts/alert_coordinator.dart'),
      File('lib/platform/car_messaging.dart'),
    ].where((f) => f.path.endsWith('.dart') && f.existsSync());
    final hits = <String>[];
    for (final f in files) {
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final l = lines[i].trimLeft();
        // A `case 'retry':` is the watch's message op name, never read by a person.
        if (l.startsWith('//') || l.startsWith('case ')) continue;
        for (final m in literal.allMatches(l)) {
          final text = m.group(1) ?? m.group(2) ?? '';
          if (banned.hasMatch(text)) hits.add('${f.path}:${i + 1}: $text');
        }
      }
    }
    expect(hits, isEmpty, reason: hits.join('\n'));
  });
}
