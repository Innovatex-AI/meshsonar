// Plain-language explanation shown BEFORE iOS's one-shot "Always" location prompt, and the preset line used by the
// Region preset row. The explanation comes first, the system prompt second. The explainer's words live in
// lib/ui/settings/data_sharing.dart (locationPoints), shared with Settings > Privacy & data sharing.
import 'package:flutter/material.dart';

import '../platform/always_location.dart';
import '../platform/open_url.dart' show openAppSettingsPage;
import 'design/app_surfaces.dart' show PageColumn, showAppToast;
import 'theme.dart' show Gap;
import 'settings/data_sharing.dart' show locationPoints;
import 'design/adaptive_tiles.dart';

const List<IconData> _pointIcons = [Icons.lock_outline, Icons.public, Icons.visibility_off_outlined, Icons.tune];

/// Shows the explainer (once) when iOS is at "While Using" and Always could still be granted.
Future<void> maybeAskAlwaysLocation(BuildContext context) async {
  if (await alwaysLocationState() != AlwaysLocationState.canUpgrade) return;
  if (await alwaysExplainerShown()) return;
  if (!context.mounted) return;
  await markAlwaysExplainerShown();
  if (!context.mounted) return;
  await Navigator.of(context).push<void>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => const AlwaysLocationScreen()));
}

/// The first sentence of [body] and the rest: the page shows the first under each heading and opens the rest on a tap.
@visibleForTesting
(String first, String rest) splitFirstSentence(String body) {
  final m = RegExp(r'[.!?](\s+)').firstMatch(body);
  if (m == null) return (body, '');
  return (body.substring(0, m.start + 1), body.substring(m.end));
}

class AlwaysLocationScreen extends StatelessWidget {
  /// Opened from Settings to read again: Done and "Open iOS Settings", no permission request (iOS only asks once anyway;
  /// a change is made in iOS Settings, as the last point says).
  final bool explainOnly;
  const AlwaysLocationScreen({super.key, this.explainOnly = false});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    // Each point is its heading and one sentence; a tap opens the rest (build 76: the page was four full paragraphs).
    Widget point(int n, IconData i, String head, String body) {
      final (first, rest) = splitFirstSentence(body);
      final icon = Icon(i, color: t.colorScheme.primary);
      final title = Text(head, style: t.textTheme.titleMedium);
      if (rest.isEmpty) return AppListTile(key: Key('always-location-point-$n'), contentPadding: EdgeInsets.zero, leading: icon, title: title, subtitle: Text(first));
      return ExpansionTile(
        key: Key('always-location-point-$n'),
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(left: 40, bottom: Gap.m),
        expandedAlignment: Alignment.centerLeft,
        shape: const Border(),
        collapsedShape: const Border(),
        leading: icon,
        title: title,
        subtitle: Text(first),
        children: [Text(rest, style: t.textTheme.bodyMedium)],
      );
    }

    final big = FilledButton.styleFrom(minimumSize: const Size.fromHeight(52));
    final plain = TextButton.styleFrom(minimumSize: const Size.fromHeight(48));
    return Scaffold(
      key: const Key('always-location-screen'),
      appBar: AppBar(title: const Text('Location while driving')),
      body: PageColumn(child: SafeArea(
        child: LayoutBuilder(builder: (context, box) {
          final points = <Widget>[
              Text(
                explainOnly ? 'How MeshSonar uses your location' : 'Keep recording when the screen is off',
                key: const Key('always-location-title'),
                style: t.textTheme.headlineSmall,
              ),
              const SizedBox(height: Gap.s),
              for (final (i, p) in locationPoints.indexed) point(i, _pointIcons[i % _pointIcons.length], p.head, p.body),
          ];
          // The buttons stay at the bottom of the screen, under the thumb, instead of at the end of the scrolling text; at large
          // text they would leave no room to read, so there they follow the text.
          final buttons = Padding(
            padding: const EdgeInsets.fromLTRB(20, Gap.s, 20, Gap.m),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (explainOnly) ...[
                FilledButton(
                  key: const Key('always-location-done'),
                  style: big,
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Done'),
                ),
                TextButton(
                  key: const Key('always-location-settings'),
                  style: plain,
                  onPressed: () async {
                    final android = t.platform == TargetPlatform.android;
                    final ok = await openAppSettingsPage();
                    if (!ok && context.mounted) {
                      showAppToast(context,
                          android ? 'Open Settings, then Apps, MeshSonar, Permissions, Location.' : 'Open the Settings app, then MeshSonar › Location.');
                    }
                  },
                  child: Text(t.platform == TargetPlatform.android ? 'Change it in Settings' : 'Change it in iOS Settings'),
                ),
              ] else ...[
                Text('Next, iOS asks. Choose "Change to Always Allow".',
                    key: const Key('always-location-next'), textAlign: TextAlign.center, style: t.textTheme.bodySmall),
                const SizedBox(height: Gap.s),
                FilledButton(
                  key: const Key('always-location-continue'),
                  style: big,
                  onPressed: () async {
                    await requestAlwaysLocation();
                    if (context.mounted) Navigator.of(context).pop();
                  },
                  child: const Text('Continue'),
                ),
                TextButton(
                  key: const Key('always-location-not-now'),
                  style: plain,
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Not now'),
                ),
              ],
            ]),
          );
          if (MediaQuery.textScalerOf(context).scale(16) > 16 * 2) {
            return ListView(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: points),
              ),
              buttons,
            ]);
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(20, 12, 20, 12), children: points)),
            buttons,
          ]);
        }),
      )),
    );
  }
}

/// "910.525 MHz · 62.5 kHz · SF7 · CR5"; parts the radio has not reported are left out ("Not reported yet" when none).
@visibleForTesting
String presetLine(double? freqMhz, double? bwKhz, int? sf, int? cr) {
  final parts = [
    if (freqMhz != null && freqMhz > 0) '${freqMhz.toStringAsFixed(3)} MHz',
    if (bwKhz != null && bwKhz > 0) '${bwKhz.toStringAsFixed(1)} kHz',
    if (sf != null) 'SF$sf',
    if (cr != null) 'CR$cr',
  ];
  return parts.isEmpty ? 'Not reported yet' : parts.join(' · ');
}

