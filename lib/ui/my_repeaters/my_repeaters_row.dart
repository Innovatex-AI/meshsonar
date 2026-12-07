// The "My repeaters" row at the top of Contacts (app 1.0): one tap to the owner's repeaters. Shown only when the person starred
// or claimed a radio; same look as the "New nodes nearby" row under it.
import 'package:flutter/material.dart';

import '../design/app_symbols.dart';
import '../design/app_type.dart';
import '../design/tokens.dart';
import '../network/network_context.dart';
import 'my_repeaters_common.dart';
import 'my_repeaters_screen.dart';

class MyRepeatersRow extends StatelessWidget {
  const MyRepeatersRow({super.key});

  @override
  Widget build(BuildContext context) => FavouritesListener(builder: (context, _) {
        final n = myNodesOf(context).keys.length;
        if (n == 0) return const SizedBox.shrink();
        final col = AppColors.of(context);
        final alerts = myRepeaterAlertsOf(context);
        return ListenableBuilder(
          listenable: alerts,
          builder: (context, _) {
            final sub = alerts.enabled ? 'Alerts on' : 'Status, traffic and alerts';
            void open() => MyRepeatersScreen.open(context);
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin, vertical: Gap.xs),
              child: Semantics(
                button: true,
                label: 'My repeaters. $sub',
                excludeSemantics: true,
                onTap: open,
                child: GestureDetector(
                  key: const Key('contacts-my-repeaters'),
                  behavior: HitTestBehavior.opaque,
                  onTap: open,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: Hit.min),
                    padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: Gap.s),
                    decoration: BoxDecoration(color: col.surface, borderRadius: BorderRadius.circular(Corners.card)),
                    child: Row(children: [
                      Icon(alerts.enabled ? Icons.notifications_active_outlined : Icons.cell_tower, size: 20, color: col.accent),
                      const SizedBox(width: Gap.s),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                          Text('My repeaters', maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.body.copyWith(color: col.textPrimary)),
                          Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.footnote.copyWith(color: col.textMuted)),
                        ]),
                      ),
                      const SizedBox(width: 2),
                      AppSymbolIcon(AppSymbols.chevronRight, size: 14, color: col.textMuted),
                    ]),
                  ),
                ),
              ),
            );
          },
        );
      });
}
