// The planner's "My location" spot starts from the connected radio, not from generic numbers (app overhaul, build 117):
// its antenna height and gain from the antenna saved for that radio (Settings > Radio, under TX power), and its TX power
// from what the radio reports. Anything not known stays null, so the plan's own defaults apply.
// Pure Dart: no Flutter imports.
import '../antenna_profile.dart';

typedef MyRadioDefaults = ({double? heightM, double? gainDbi, double? txDbm});

MyRadioDefaults myRadioDefaults(AntennaProfile? antenna, double? radioTxDbm) {
  final a = antenna == null || antenna.isUnknown ? null : antenna;
  return (heightM: a?.heightM, gainDbi: a?.gainDbi, txDbm: radioTxDbm);
}
