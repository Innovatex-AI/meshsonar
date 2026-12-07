// The radio button in the top bar of every tab (Andy, Dec 6 2026: "connecting a radio is hard and cumbersome ... the pill
// needs to be basically everywhere ... no radio, the app is useless"). Like the official MeshCore apps, the radio is one tap
// away on every screen: the button always says where the link stands and opens the radio page (saved radios, nearby radios,
// Wi-Fi, the connected radio's card with Disconnect and Radio settings).
//
//   state          shows
//   notConnected   orange "Connect" (the one call to action the app needs)
//   connecting     spinner + "Connecting"
//   reconnecting   spinner + "Reconnecting"
//   connected      green dot + the radio's name (cut to fit)
//   simulator      green dot + "Simulator"
// The wording and colours come from RadioLinkStatus, the one mapping every radio surface reads.
import 'package:flutter/cupertino.dart' show CupertinoButton;
import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../app.dart';
import '../connect_screen.dart';
import '../design/tokens.dart';
import '../drive/radio_link_status.dart';

/// Opens the radio page. Every "Connect radio" in the app goes here.
Future<void> openRadio(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ConnectScreen()));

class RadioBarButton extends StatelessWidget {
  /// Icon only (44 pt), for a bar that already carries actions (Chats, Contacts): the state shows as the icon's colour
  /// and a dot, and the words go to VoiceOver.
  final bool compact;
  const RadioBarButton({super.key = const Key('radio-bar-button'), this.compact = false});

  /// The connected radio's name as the bar shows it: at most this many characters, then an ellipsis.
  static const int maxName = 14;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return ListenableBuilder(
      listenable: RadioLinkStatus.listenable(s),
      builder: (context, _) => _build(context, s),
    );
  }

  Widget _build(BuildContext context, AppState s) {
    final c = AppColors.of(context);
    final link = RadioLinkStatus.of(s);
    final String text;
    final String semantics;
    Widget lead;
    Color ink;
    switch (link.link) {
      case RadioLink.notConnected:
        text = 'Connect';
        semantics = 'No radio connected. Connect a radio';
        ink = c.accent;
        lead = Icon(Icons.bluetooth_rounded, size: 18, color: ink);
      case RadioLink.connecting:
      case RadioLink.reconnecting:
        text = link.link == RadioLink.connecting ? 'Connecting' : 'Reconnecting';
        semantics = '${link.statusLabel} ${RadioLinkStatus.detailOf(s) ?? ''}. Radio';
        ink = c.warning;
        lead = SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: ink));
      case RadioLink.connected:
      case RadioLink.simulator:
        final name = link.link == RadioLink.simulator ? 'Simulator' : (s.selfInfo?.name ?? s.device?.name ?? 'Radio');
        text = name.length > maxName ? '${name.substring(0, maxName - 1)}…' : name;
        semantics = 'Radio connected: $name. Radio settings';
        ink = c.textPrimary;
        lead = Container(width: 9, height: 9, decoration: BoxDecoration(color: c.ok, shape: BoxShape.circle));
    }
    if (compact) {
      final Widget icon = link.working
          ? lead
          : Stack(clipBehavior: Clip.none, children: [
              Icon(link.connected ? Icons.bluetooth_connected_rounded : Icons.bluetooth_rounded,
                  size: 24, color: link.connected ? c.textPrimary : c.accent),
              if (link.connected)
                Positioned(right: -2, bottom: -1, child: Container(width: 9, height: 9, decoration: BoxDecoration(color: c.ok, shape: BoxShape.circle))),
            ]);
      return Semantics(
        button: true,
        label: semantics,
        excludeSemantics: true,
        onTap: () => openRadio(context),
        child: Tooltip(
          message: link.connected ? text : 'Connect a radio',
          child: CupertinoButton(
            padding: EdgeInsets.zero,
            minimumSize: const Size(Hit.min, Hit.min),
            onPressed: () => openRadio(context),
            child: icon,
          ),
        ),
      );
    }
    return Semantics(
      button: true,
      label: semantics,
      excludeSemantics: true,
      onTap: () => openRadio(context),
      child: MediaQuery.withNoTextScaling(
        child: CupertinoButton(
          padding: const EdgeInsets.symmetric(horizontal: Gap.s),
          minimumSize: const Size(Hit.min, Hit.min),
          onPressed: () => openRadio(context),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: link.link == RadioLink.notConnected ? c.accent : c.outline),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              lead,
              const SizedBox(width: 6),
              Text(text, maxLines: 1, style: TextStyle(color: ink, fontSize: 14, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      ),
    );
  }
}
