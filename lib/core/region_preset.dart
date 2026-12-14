// Does the connected radio already use a region's suggested preset? Used by the border-crossing notice and the
// Region preset row. The app never writes RF parameters to the radio. Pure Dart.
import 'api.dart';
import 'model.dart';

/// True when [radio] matches [preset] (frequency within 5 kHz, bandwidth within 0.5 kHz, same SF and CR). A radio
/// reading that is unknown (null) never counts as a mismatch: we only ask when we can prove the difference.
bool presetMatchesRadio(RadioPreset preset, Radio radio) {
  if (radio.freqMhz != null && (radio.freqMhz! - preset.freqMhz).abs() > 0.005) return false;
  if (radio.bwKhz != null && (radio.bwKhz! - preset.bwKhz).abs() > 0.5) return false;
  if (radio.sf != null && radio.sf != preset.sf) return false;
  if (radio.cr != null && radio.cr != preset.cr) return false;
  return true;
}
