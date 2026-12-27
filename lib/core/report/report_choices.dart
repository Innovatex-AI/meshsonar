// What the person picked under Customize and Share. Kept on this phone, so the next drive opens the same way. Pure Dart.
import 'dart:convert';

import 'report_words.dart' show Compare;

enum ReportSection {
  map('Map'),
  along('Along the drive'),
  signal('Signal'),
  both('Both ways'),
  distance('Distance and speed'),
  types('Ping types'),
  routes('Routes'),
  maps('Repeater maps'),
  list('Repeater list'),
  facts('Radio, phone and weather'),
  pings('List of every ping');

  final String label;
  const ReportSection(this.label);
}

/// How the repeaters go into the PDF.
enum RepeaterPages {
  maps('A map each'),
  pages('A page each'),
  list('List only');

  final String label;
  const RepeaterPages(this.label);
}

class ReportChoices {
  final Compare compare;
  final Set<ReportSection> off;
  final RepeaterPages repeaters;
  final bool hideEnds;
  const ReportChoices({this.compare = Compare.several, this.off = const {ReportSection.pings}, this.repeaters = RepeaterPages.maps, this.hideEnds = true});

  bool shows(ReportSection s) => !off.contains(s);
  ReportChoices withSection(ReportSection s, bool on) => copyWith(off: on ? ({...off}..remove(s)) : {...off, s});
  ReportChoices copyWith({Compare? compare, Set<ReportSection>? off, RepeaterPages? repeaters, bool? hideEnds}) =>
      ReportChoices(compare: compare ?? this.compare, off: off ?? this.off, repeaters: repeaters ?? this.repeaters, hideEnds: hideEnds ?? this.hideEnds);

  /// [hideEnds] is left out on purpose: a shared file never starts out with the way home in it.
  String encode() => jsonEncode({'compare': compare.name, 'off': [for (final s in off) s.name], 'repeaters': repeaters.name});
  static ReportChoices decode(String? text) {
    const std = ReportChoices();
    try {
      final j = text == null ? null : jsonDecode(text);
      if (j is! Map) return std;
      return ReportChoices(
        compare: Compare.values.asNameMap()[j['compare']] ?? std.compare,
        off: j['off'] is List ? {for (final s in ReportSection.values) if ((j['off'] as List).contains(s.name)) s} : std.off,
        repeaters: RepeaterPages.values.asNameMap()[j['repeaters']] ?? std.repeaters,
      );
    } catch (_) {
      return std;
    }
  }
}
