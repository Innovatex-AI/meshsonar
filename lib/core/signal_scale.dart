// One scale for every page that puts a word or a color on an SNR: the coverage map's bands (lib/core/coverage_v2.dart), the margin over
// what the spreading factor can decode. The website's copy is src/lib/signal-word.ts.
import 'coverage_v2.dart';

/// The spreading factor the viewed region uses ([AppState] sets it from the coverage meta's preset).
int signalSf = 7;

enum SignalTone { good, fair, weak }

/// The band of a measured SNR: 1 Edge to 5 Excellent.
int signalBand(double snr, {int? sf}) => coverageBandOf(snrMean: snr, nOk: 1, nSnr: 1, sf: sf ?? signalSf);

/// "Edge", "Weak", "Fair", "Good" or "Excellent".
String signalWord(double snr, {int? sf}) => kDefaultCoverageBands[signalBand(snr, sf: sf)].label;

/// "Good (3.5 dB)": the word first, the number after it. "—" when not measured.
String signalWords(double? snr) => snr == null ? '—' : '${signalWord(snr)} (${snr.toStringAsFixed(1)} dB)';

/// Three colors for the five words: Edge and Weak share one, Good and Excellent share one.
SignalTone signalTone(double snr, {int? sf}) => switch (signalBand(snr, sf: sf)) { >= 4 => SignalTone.good, 3 => SignalTone.fair, _ => SignalTone.weak };
