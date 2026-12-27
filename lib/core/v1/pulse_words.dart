// "What changed" in plain words. The server's stored sentence speaks of transmissions, distinct paths and UTC hours; the
// numbers behind it come along as evidence, so the app says the same thing shorter and on the person's own clock. An
// event of a kind this file does not know, or without its numbers, keeps the server's words.
import '../../radio/path_tools.dart' show meshId;
import '../time_format.dart';
import 'network_api.dart' show PulseEvent;

/// What the end of [e] means: a repeater that went quiet was heard again.
String pulseEndWord(PulseEvent e) => e.kind == 'repeater_silent' ? 'Heard again' : 'Ended';

({String title, String detail}) pulseWords(PulseEvent e, {DateTime? now}) {
  final v = e.evidence;
  int? n(String k) => v[k] is num ? (v[k] as num).round() : null;
  DateTime? at(String k) => v[k] is String ? DateTime.tryParse(v[k] as String) : null;
  final hour = at('hour'), seen = n('observed'), usual = n('expected');
  switch (e.kind) {
    case 'repeater_silent':
      final last = at('lastHeardAt');
      if (last == null) break;
      final hours = n('heardHours7d');
      return (
        title: e.title,
        detail: 'Last heard ${timeOrShortDateTime(last, now: now)}.'
            '${hours == null ? '' : ' It was heard in $hours of the 168 hours before.'} Other nodes in the region are still heard.',
      );
    case 'traffic_spike' || 'traffic_drop':
      if (hour == null || seen == null || usual == null || usual <= 0) break;
      final spike = e.kind == 'traffic_spike';
      final x = seen / usual;
      // The kind of packet that rose, named at the end of the server's sentence.
      final mostly = RegExp(r', (mostly [a-z -]+)\.$').firstMatch(e.detail)?.group(1);
      return (
        title: spike ? 'Traffic ${x.toStringAsFixed(1)} times the usual' : 'Traffic down to ${(x * 100).round()}% of the usual',
        detail: 'In the hour from ${timeOrShortDateTime(hour, now: now)}: ${_group(seen)} heard, repeats included. '
            'Usual for that hour: ${_group(usual)}.${mostly == null ? '' : ' ${mostly[0].toUpperCase()}${mostly.substring(1)}.'}',
      );
    case 'observer_deaf':
      if (hour == null || seen == null || usual == null) break;
      final key = v['observer'];
      final name = e.subjects.isEmpty ? null : e.subjects.first.name?.trim();
      final who = name != null && name.isNotEmpty ? name : (key is String && key.isNotEmpty ? 'Observer ${meshId(key)}' : null);
      return (
        title: who == null ? e.title : e.title.replaceFirst(RegExp(r'^An observer\b'), who),
        detail: 'In the hour from ${timeOrShortDateTime(hour, now: now)} it heard ${_group(seen)} ${seen == 1 ? 'packet' : 'packets'}. '
            'Usual: ${_group(usual)}. The rest of the region was as usual.',
      );
  }
  return (title: e.title, detail: e.detail);
}

String _group(int n) => n.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');
