import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/units.dart';
import 'package:meshsonar/ui/plan/plan_modes.dart' show planNoteWords;

void main() {
  test('plan notes say dates the app way (round 2 N-U8), whatever else they say', () {
    expect(planNoteWords('heard 1567 times in packets our observers heard, last 2026-11-27', Units.metric),
        'heard 1567 times in packets our observers heard, last Nov 27, 2026');
    expect(planNoteWords('unobserved, estimate', Units.metric), 'unobserved, estimate');
  });

  test('a distance in a plan note is told in the reader\'s units', () {
    const note = 'calibrated on measured links (2026-10-14); no measured coverage within 2 km yet';
    expect(planNoteWords(note, Units.imperial), 'calibrated on measured links (Oct 14, 2026); no measured coverage within 1 mi yet');
    expect(planNoteWords(note, Units.metric), contains('within 2 km'));
  });
}
