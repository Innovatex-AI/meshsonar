// RadioBatteryWatch: decides when the CONNECTED radio's own battery deserves one "Radio battery low" notice.
//
//  * Low = 20 % or less by the app's estimate (the radio's Battery type setting picks the curve), on two readings in a row:
//    the voltage dips while the radio transmits.
//  * Once per discharge: a radio that was announced stays quiet until it is back at 40 % or more, also after the app or the
//    radio restarts ([notified] is kept in AlertPrefs).
//  * Silent when the voltage says nothing about a battery (0, or below what a cell can run a radio on: no battery, USB power)
//    and while it is rising (charging).
import '../radio/tools/device_settings.dart' show BatteryChemistry, activeBatteryChemistry, estimateBatteryPercent;

class RadioBatteryWatch {
  static const int lowPercent = 20;
  static const int rearmPercent = 40;

  /// A rise between two readings that means it is charging.
  static const int risingMv = 30;

  /// Public keys (lower case) of the radios already announced in this discharge.
  final List<String> Function() notified;
  final Future<void> Function(List<String> keys) setNotified;
  final Future<void> Function(String name, int percent, int mv) alert;
  RadioBatteryWatch({required this.notified, required this.setNotified, required this.alert});

  String? _pendingKey;
  int _pendingMv = 0;

  static bool plausible(int mv) => mv >= (activeBatteryChemistry == BatteryChemistry.lifepo4 ? 2400 : 2900);

  /// One battery reading. True: it looks low for the first time, so read again in a minute to be sure.
  bool reading({required String radioKey, required String name, required int mv}) {
    if (!plausible(mv)) {
      _pendingKey = null;
      return false;
    }
    final percent = estimateBatteryPercent(mv);
    final said = notified();
    if (percent > lowPercent) {
      _pendingKey = null;
      if (percent >= rearmPercent && said.contains(radioKey)) setNotified([for (final k in said) if (k != radioKey) k]);
      return false;
    }
    if (said.contains(radioKey)) return false;
    if (_pendingKey != radioKey || mv >= _pendingMv + risingMv) {
      final first = _pendingKey != radioKey;
      _pendingKey = radioKey;
      _pendingMv = mv;
      return first; // still low but rising: it is charging, the next regular reading decides
    }
    _pendingKey = null;
    setNotified([...said, radioKey]);
    alert(name, percent, mv);
    return false;
  }

  void disconnected() => _pendingKey = null;
}
