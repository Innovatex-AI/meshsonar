// Android: "Keep your radio connected". Battery optimization can put MeshSonar to sleep in the background and drop the radio.
// One notice, closed for good with its X: a card on the Connect screen and a line above the tab bar (alerts_status_strip.dart).
// Shown only while the limit is on and a real radio is connected, or auto-connect has one to look for. Never on iPhone
// (BackgroundLimits.limited is always false there).
import 'package:flutter/material.dart';

import '../../alerts/alerts_runtime.dart';
import '../../app/app_state.dart';
import '../../platform/background_limits.dart';
import '../app.dart' show AppScope;
import '../design/app_surfaces.dart';
import '../theme.dart';

const String backgroundLimitTitle = 'Keep your radio connected';

/// What to press on the page the button opens.
String backgroundLimitText(BackgroundLimitPage? page) => switch (page) {
      BackgroundLimitPage.list => 'Android may close MeshSonar in the background. Choose All apps > MeshSonar > Don’t optimize.',
      _ => 'Android may close MeshSonar in the background. Tap Battery, then Unrestricted.',
    };

bool _applies(AlertsRuntime rt) => rt.limits.limited && !rt.prefs.limitNoticeClosed;

/// The line above the tab bar: only with a real radio connected, and not during a drive.
bool showsBackgroundLimitStrip(AlertsRuntime? rt, AppState? s) =>
    rt != null && s != null && _applies(rt) && s.connected && !s.driving && s.radioKind == RadioKind.bluetooth;

Future<void> openBackgroundLimitSettings(BuildContext context, AlertsRuntime rt) async {
  final ok = await rt.limits.openSettings();
  if (!ok && context.mounted) {
    showAppToast(context, 'Open Android Settings > Apps > MeshSonar > Battery.', kind: AppToastKind.error);
  }
}

/// From the strip, which has no room for the steps: the steps, then the settings page.
Future<void> explainBackgroundLimit(BuildContext context, AlertsRuntime rt) async {
  final ok = await showAppAlert(
    context,
    title: backgroundLimitTitle,
    message: backgroundLimitText(rt.limits.page),
    confirmLabel: 'Open settings',
    dialogKey: const Key('background-limit-dialog'),
    confirmKey: const Key('background-limit-open'),
  );
  if (ok == true && context.mounted) await openBackgroundLimitSettings(context, rt);
}

/// The card on the Connect screen.
class BackgroundLimitCard extends StatelessWidget {
  const BackgroundLimitCard({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return ValueListenableBuilder<AlertsRuntime?>(
      valueListenable: AlertsHost.runtime,
      builder: (context, rt, _) {
        if (rt == null) return const SizedBox.shrink();
        return ListenableBuilder(
          listenable: Listenable.merge([rt.limits, rt.prefs, rt.savedRadios]),
          builder: (context, _) {
            final wanted = (s.connected && s.radioKind == RadioKind.bluetooth) || (rt.prefs.autoConnect.onForeground && !rt.savedRadios.isEmpty);
            if (!_applies(rt) || !wanted) return const SizedBox.shrink();
            final t = Theme.of(context);
            return Card(
              key: const Key('background-limit-card'),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(Gap.l, Gap.xs, Gap.xs, Gap.m),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: Text(backgroundLimitTitle, style: t.textTheme.titleMedium)),
                    IconButton(
                      key: const Key('background-limit-close'),
                      tooltip: 'Dismiss',
                      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                      icon: const Icon(Icons.close, size: 20),
                      onPressed: rt.prefs.closeLimitNotice,
                    ),
                  ]),
                  Padding(
                    padding: const EdgeInsets.only(right: Gap.m),
                    child: Text(backgroundLimitText(rt.limits.page), style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                  ),
                  const SizedBox(height: Gap.s),
                  FilledButton.tonal(
                    key: const Key('background-limit-settings'),
                    style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                    onPressed: () => openBackgroundLimitSettings(context, rt),
                    child: const Text('Open settings'),
                  ),
                ]),
              ),
            );
          },
        );
      },
    );
  }
}
