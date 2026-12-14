import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/antenna_profile.dart';
import 'package:meshsonar/core/plan/my_radio_defaults.dart';

void main() {
  final at = DateTime.utc(2026, 12, 13);
  test('the saved antenna and the radio power become the spot defaults', () {
    final d = myRadioDefaults(AntennaProfile(mount: AntennaMount.roofMagMount, gainDbi: 5.8, heightM: 1.5, updatedAt: at), 22);
    expect(d, (heightM: 1.5, gainDbi: 5.8, txDbm: 22.0));
  });
  test('"Don\'t know" and no radio leave the plan defaults alone', () {
    expect(myRadioDefaults(AntennaProfile.unknown(updatedAt: at), null), (heightM: null, gainDbi: null, txDbm: null));
    expect(myRadioDefaults(null, 20), (heightM: null, gainDbi: null, txDbm: 20.0));
  });
}
