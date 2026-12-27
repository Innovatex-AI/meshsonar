// Shows the first-run intro once, then the app. Where the intro's buttons lead is decided here: a radio connected from
// the intro (or the demo) lands on Chats (build 83; the Map tab before). Build 83: the intro's last page is the notice of
// what is shared (opt-out, Andy, Oct 2026), so finishing the intro, or having finished it on an older build, counts as
// having seen it; there is no separate disclosure page or sheet any more.
import 'dart:async';

import 'package:flutter/material.dart';

import '../app.dart';
import '../connect_screen.dart';
import '../settings/account_card.dart' show FollowAccount, LinkAccountScreen;
import 'illustrations.dart';
import 'onboarding_screen.dart';
import 'setup_screen.dart';
import 'ui_prefs.dart';

class FirstRunGate extends StatefulWidget {
  /// Builds the app shell (it restores the last open tab itself).
  final Widget Function() builder;
  const FirstRunGate({super.key, required this.builder});
  @override
  State<FirstRunGate> createState() => _FirstRunGateState();
}

class _FirstRunGateState extends State<FirstRunGate> {
  Future<void> _finish(OnboardingExit exit) async {
    final s = AppScope.read(context);
    final prefs = uiPrefsFor(s);
    await prefs.markOnboardingSeen();
    await _noteShared();
    if (!mounted) return;
    switch (exit) {
      case OnboardingExit.connectRadio:
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!mounted) return;
          await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ConnectScreen()));
          if (!mounted || !s.connected) return;
          s.takeAntennaPrompt(); // the setup page has the antenna row: one page, not a page and then a sheet
          _toChats(); // Chats under the setup page, so closing it lands there
          await openSetup(context);
        });
      case OnboardingExit.simulator:
        final ok = await s.connectSimulator();
        if (ok && mounted) _toChats();
      case OnboardingExit.lookAround:
        _toTab(AppTab.drive);
        // No radio yet: the callsign and name can still be set; the radio part fills in once one connects.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(openSetup(context));
        });
      case OnboardingExit.linkAccount:
        if (!s.hasKey) unawaited(s.ensureKey());
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const LinkAccountScreen()));
        });
      case OnboardingExit.done:
        break;
    }
  }

  /// The sharing notice is on the intro's first page: mark it seen, so the opt-out switches alone decide what is shared.
  Future<void> _noteShared() async {
    final s = AppScope.read(context);
    final prefs = uiPrefsFor(s);
    if (prefs.telemetryDisclosed) return;
    await prefs.markTelemetryDisclosed();
    s.noteCollectionDisclosed();
  }

  /// The shell is built after the intro closes: select the Chats tab once it is there.
  void _toChats() => _toTab(AppTab.chat);

  void _toTab(AppTab tab) {
    void go(int triesLeft) {
      final shell = ShellController.active;
      if (shell != null) {
        shell.select(tab);
      } else if (triesLeft > 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) => go(triesLeft - 1));
      }
    }

    go(3);
  }

  @override
  Widget build(BuildContext context) {
    final prefs = uiPrefsFor(AppScope.of(context));
    return ListenableBuilder(
      listenable: prefs,
      builder: (context, _) {
        if (!prefs.loaded) return const ColoredBox(color: Brand.deep, child: SizedBox.expand());
        if (!prefs.onboardingSeen) return OnboardingScreen(onFinish: _finish);
        // A phone that finished the intro on an older build but never answered the old disclosure sheet.
        if (!prefs.telemetryDisclosed) WidgetsBinding.instance.addPostFrameCallback((_) => _noteShared());
        return FollowAccount(anywhere: true, child: widget.builder());
      },
    );
  }
}
