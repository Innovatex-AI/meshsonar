// First-run intro: four short pages, skippable, shown once. Build 76: the radio page is second (one tap to Connect),
// every page is two short sentences, and the tabs page is a list. The status bar is light on the dark intro in both
// themes. Build 83 (overhaul pass 1): the "What MeshSonar collects" page with its switches is gone; the last page says in
// one sentence what a drive shares and where to turn it off (Settings > Sharing & privacy keeps every switch).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/build_flags.dart';
import '../shell/shell_controller.dart' show AppTab;
import 'illustrations.dart';

/// What the person chose on the last pages, so the app can take them there.
/// lookAround: no radio yet; the app opens on the Map.
enum OnboardingExit { done, connectRadio, simulator, lookAround }

class OnboardingScreen extends StatefulWidget {
  final ValueChanged<OnboardingExit> onFinish;

  /// Reopened from Help: skip/finish just closes it, and the connect and simulator buttons are left out.
  final bool replay;
  const OnboardingScreen({super.key, required this.onFinish, this.replay = false});
  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _pages = PageController();
  int _page = 0;
  static const int _count = 4;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _next() {
    if (_page == _count - 1) {
      widget.onFinish(OnboardingExit.done);
    } else {
      _pages.nextPage(duration: const Duration(milliseconds: 320), curve: Curves.easeOutCubic);
    }
  }

  /// Connect radio, Try a demo and Skip: straight out.
  void _leave(OnboardingExit exit) => widget.onFinish(exit);

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    final theme = base.copyWith(
      colorScheme: base.colorScheme.copyWith(primary: Brand.glow, onPrimary: Brand.deep),
      textTheme: base.textTheme.apply(bodyColor: Colors.white, displayColor: Colors.white),
    );
    // Light clock and status icons on the dark teal, also in the light theme (round 5 O3).
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Theme(
      data: theme,
      child: Scaffold(
        key: const Key('onboarding'),
        backgroundColor: Brand.deep,
        body: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Brand.teal, Brand.deep],
            ),
          ),
          child: SafeArea(
            child: Column(
              children: [
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                          key: const Key('onboarding-skip'),
                          onPressed: () => _leave(OnboardingExit.done),
                          style: TextButton.styleFrom(foregroundColor: Colors.white70, minimumSize: const Size(64, 48)),
                          child: const Text('Skip', style: TextStyle(fontSize: 16)),
                        ),
                ),
                Expanded(
                  child: PageView(
                    controller: _pages,
                    onPageChanged: (i) => setState(() => _page = i),
                    children: [
                      _Page(
                        key: const Key('onboarding-page-1'),
                        art: const SonarIllustration(),
                        title: 'Your mesh, in one app',
                        body: 'Chat, contacts and radio tools for your MeshCore radio. Drive with it, and MeshSonar maps '
                            'where your mesh reaches.',
                      ),
                      // Second, not third (build 76): one tap from the first page to a connected radio.
                      _Page(
                        key: const Key('onboarding-page-2'),
                        art: const RadioLinkIllustration(),
                        title: 'Connect your radio',
                        body: widget.replay
                            ? 'MeshSonar talks to your radio over Bluetooth. Connect it from the Chats or Map tab.'
                            : 'Turn your radio on and keep it close. Your phone asks to use Bluetooth: tap Allow. If the radio '
                                'asks for a PIN, it shows on its screen (no screen: 123456). Wi-Fi radios connect from the same page.',
                        actions: widget.replay
                            ? const []
                            : [
                          FilledButton.icon(
                            key: const Key('onboarding-connect'),
                            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                            onPressed: () => _leave(OnboardingExit.connectRadio),
                            icon: const Icon(Icons.bluetooth_searching),
                            label: const Text('Connect radio'),
                          ),
                          if (simulatorAvailable)
                          OutlinedButton.icon(
                            key: const Key('onboarding-simulator'),
                            style: OutlinedButton.styleFrom(
                                minimumSize: const Size.fromHeight(48),
                                foregroundColor: Colors.white, side: const BorderSide(color: Colors.white38)),
                            onPressed: () => _leave(OnboardingExit.simulator),
                            icon: const Icon(Icons.science),
                            label: const Text('No radio? Try a demo'),
                          ),
                          TextButton(
                            key: const Key('onboarding-look-around'),
                            style: TextButton.styleFrom(foregroundColor: Colors.white, minimumSize: const Size.fromHeight(44)),
                            onPressed: () => _leave(OnboardingExit.lookAround),
                            child: const Text('Look around without a radio'),
                          ),
                        ],
                      ),
                      const _Page(
                        key: Key('onboarding-page-tabs'),
                        art: SizedBox.shrink(),
                        artHeight: 0,
                        title: 'Find your way around',
                        body: '',
                        below: _TabsList(),
                      ),
                      const _Page(
                        key: Key('onboarding-page-3'),
                        art: KeyCloudIllustration(),
                        title: 'Nothing to sign up for',
                        body: 'No account, no password. Drives you record upload to the shared coverage map with their GPS '
                            'track, and your radio helps the live map. Turn either off in Settings > Sharing & privacy.',
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
                  child: Row(
                    children: [
                      for (var i = 0; i < _count; i++)
                        Semantics(
                          label: 'Page ${i + 1} of $_count${i == _page ? ', current' : ''}',
                          child: AnimatedContainer(
                          duration: const Duration(milliseconds: 250),
                          margin: const EdgeInsets.only(right: 8),
                          width: i == _page ? 26 : 9,
                          height: 9,
                          decoration: BoxDecoration(
                            color: i == _page ? Brand.glow : Colors.white24,
                            borderRadius: BorderRadius.circular(5),
                          ),
                        )),
                      // The button takes the room the dots leave: at large text on a narrow phone its label shrinks to
                      // fit, it never overflows the row.
                      Expanded(
                        child: Align(
                        alignment: Alignment.centerRight,
                        child: FilledButton(
                        key: const Key('onboarding-next'),
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: Brand.deep,
                          minimumSize: const Size(140, 52),
                        ),
                        onPressed: _next,
                        // "Next" on page 2 too (it said "Later", which read as leaving; Skip is there for that).
                        child: FittedBox(fit: BoxFit.scaleDown, child: Text(_page == _count - 1 ? 'Get started' : 'Next')),
                      ))),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
    );
  }
}

/// What each tab on the bar is for: its icon, its name and one short line (build 76: a list that reads at a glance,
/// in place of an icon strip over a centred paragraph).
class _TabsList extends StatelessWidget {
  const _TabsList();

  static String _what(AppTab t) => switch (t) {
        AppTab.chat => 'Messages and channels through your radio',
        AppTab.contacts => 'People, repeaters and rooms',
        AppTab.drive => 'Coverage, and recording a drive',
        AppTab.tools => 'Drives, the planner, radio tools',
        AppTab.more => 'Your radio and the app',
        AppTab.network || AppTab.plan => '',
      };

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final t in AppTab.barTabs)
            MergeSemantics(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Row(children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(color: Colors.white12, borderRadius: BorderRadius.circular(14)),
                    child: IconTheme(data: const IconThemeData(color: Brand.glow, size: 24), child: t.iconWidget(selected: true)),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(t.label, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
                      Text(_what(t), style: TextStyle(color: Colors.white.withValues(alpha: 0.82), fontSize: 15)),
                    ]),
                  ),
                ]),
              ),
            ),
        ],
      );
}

class _Page extends StatelessWidget {
  final Widget art;
  final String title;
  final String body;
  final List<Widget> actions;

  /// Shown under the title in place of a paragraph (the tab list).
  final Widget? below;
  final double artHeight;
  const _Page({super.key, required this.art, required this.title, required this.body, this.actions = const [], this.below, this.artHeight = 210});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (artHeight > 0) ...[
                    SizedBox(height: artHeight, child: ExcludeSemantics(child: Center(child: art))),
                    const SizedBox(height: 28),
                  ],
                  Text(title,
                      textAlign: TextAlign.center,
                      style: t.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.3)),
                  const SizedBox(height: 14),
                  if (body.isNotEmpty)
                    Text(body,
                        textAlign: TextAlign.center,
                        style: t.textTheme.bodyLarge?.copyWith(color: Colors.white.withValues(alpha: 0.82), height: 1.45)),
                  ?below,
                  if (actions.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    // Full width (to 360): a thumb reaches them at either edge.
                    for (final a in actions)
                      Padding(padding: const EdgeInsets.only(bottom: 10), child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 360), child: SizedBox(width: double.infinity, child: a))),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
