import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/units.dart';

// Units.about: round distances for prose, the same steps as the website's fmtAbout (src/lib/units.ts), so the app and
// the site say the same thing ("hexagons about 160 ft across", "rounded to about 0.6 mi").
void main() {
  test('imperial: feet under 400 m, then miles', () {
    expect(Units.imperial.about(3), '10 ft');
    expect(Units.imperial.about(50), '160 ft');
    expect(Units.imperial.about(150), '490 ft');
    expect(Units.imperial.about(200), '660 ft');
    expect(Units.imperial.about(1000), '0.6 mi');
    expect(Units.imperial.about(5000), '3 mi');
    expect(Units.imperial.about(40000), '25 mi');
    expect(Units.imperial.about(50000), '31 mi');
    expect(Units.imperial.about(500000), '310 mi');
  });
  test('metric: metres under 1 km, then km', () {
    expect(Units.metric.about(50), '50 m');
    expect(Units.metric.about(275), '275 m');
    expect(Units.metric.about(1000), '1 km');
    expect(Units.metric.about(5000), '5 km');
    expect(Units.metric.about(2500), '2.5 km');
    expect(Units.metric.about(500000), '500 km');
  });
  test('prose: fixed wording in the person\'s units', () {
    expect(Units.imperial.prose('your ~5 km area'), 'your ~3 mi area');
    expect(Units.imperial.prose('your ~2.4 km area'), 'your ~1.5 mi area');
    for (final both in const ['shown only to about 1.5 miles (2.4 km).', 'approximate (about 1.5 miles, 2.4 km) and']) {
      expect(Units.imperial.prose(both), both.startsWith('shown') ? 'shown only to about 1.5 mi.' : 'approximate (about 1.5 mi) and');
      expect(Units.metric.prose(both), both.startsWith('shown') ? 'shown only to about 2.4 km.' : 'approximate (about 2.4 km) and');
    }
    expect(Units.imperial.prose('rounded to about 1 km'), 'rounded to about 0.6 mi');
    expect(Units.imperial.prose('all within 15 to 40 km of each other'), 'all within 9.5 to 25 mi of each other');
    expect(Units.imperial.prose('every few metres count'), 'every few feet count');
    expect(Units.imperial.prose('a radius (2, 3 or 5 km) of any repeater'), 'a radius (1, 2 or 3 mi) of any repeater');
    expect(Units.metric.prose('scored at 20 and 33 ft'), 'scored at 6 and 10 m');
    expect(Units.metric.prose('a 30 ft mast within 25 miles'), 'a 9 m mast within 40 km');
    expect(Units.metric.prose('within a few miles'), 'within a few kilometres');
    expect(Units.metric.prose('your ~5 km area'), 'your ~5 km area');
    expect(Units.imperial.prose('115 dB at 915 MHz, 22 dBm, 10 ms, 5 min'), '115 dB at 915 MHz, 22 dBm, 10 ms, 5 min');
    expect(Units.imperial.prose('+12 km² of new coverage'), '+4.6 sq mi of new coverage');
    expect(Units.imperial.prose('faster than 160 km/h'), 'faster than 99 mph');
    expect(Units.imperial.prose('15 m canopy, 13.3 dB/km; a handheld at 1.5 m'), '49 ft canopy, 13.3 dB/km; a handheld at 5 ft');
  });
  test('usPlanWords: the server\'s US reach headline in metric', () {
    expect(Units.metric.usPlanWords('Yes. From 15 ft you should reach 1 repeater clearly.'), 'Yes. From 4.6 m you should reach 1 repeater clearly.');
    expect(Units.metric.usPlanWords('Not from 30 ft. Even 100 ft is not enough.'), 'Not from 9.1 m. Even 30 m is not enough.');
    expect(Units.metric.usPlanWords('No repeater within 25 miles of here.'), 'No repeater within 40 km of here.');
    expect(Units.imperial.usPlanWords('From 15 ft, within 25 miles'), 'From 15 ft, within 25 miles');
  });
}
