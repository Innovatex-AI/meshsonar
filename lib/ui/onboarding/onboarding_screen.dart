// First-run intro: two short pages, skippable, shown once. The first says what the app does and, in one sentence, what a
// drive shares and where to turn that off (it is counted as disclosed however the intro is left, so it must be on the page
// everybody sees). The second connects the radio. The status bar is light on the dark intro in both themes.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/build_flags.dart';
import 'illustrations.dart';

/// What the person chose on the last pages, so the app can take them there.
/// lookAround: no radio yet; the app opens on the Map.
/// linkAccount: MeshSonar is on another device already; the app opens Link to my account.
enum OnboardingExit { done, connectRadio, simulator, lookAround, linkAccount }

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
  static const int _count = 2;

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
                      const _Page(
                        key: Key('onboarding-page-1'),
                        art: SonarIllustration(),
                        title: 'Your mesh, in one app',
                        body: 'Chat, contacts and tools for your MeshCore radio. No account needed.',
                        note: 'Drives you record go on the shared coverage map with their GPS track, and your radio helps the '
                            'live map. Turn either off in Settings › Sharing & privacy.',
                      ),
                      _Page(
                        key: const Key('onboarding-page-2'),
                        art: const RadioLinkIllustration(),
                        title: 'Connect your radio',
                        body: 'Turn it on and keep it close. If your phone asks for a PIN, it is on the radio\u2019s screen (no screen: 123456).',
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
                            key: const Key('onboarding-link'),
                            style: TextButton.styleFrom(foregroundColor: Colors.white, minimumSize: const Size.fromHeight(44)),
                            onPressed: () => _leave(OnboardingExit.linkAccount),
                            child: const Text('Already use MeshSonar? Link your account', textAlign: TextAlign.center),
                          ),
                          TextButton(
                            key: const Key('onboarding-look-around'),
                            style: TextButton.styleFrom(foregroundColor: Colors.white, minimumSize: const Size.fromHeight(44)),
                            onPressed: () => _leave(OnboardingExit.lookAround),
                            child: const Text('Look around without a radio'),
                          ),
                        ],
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
                        // The radio page has its own buttons: a third way on would only compete with them.
                        child: _page == _count - 1 && !widget.replay ? const SizedBox(height: 52) : FilledButton(
                        key: const Key('onboarding-next'),
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: Brand.deep,
                          minimumSize: const Size(140, 52),
                        ),
                        onPressed: _next,
                        child: FittedBox(fit: BoxFit.scaleDown, child: Text(_page == _count - 1 ? 'Done' : 'Next')),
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

class _Page extends StatelessWidget {
  final Widget art;
  final String title;
  final String body;
  final List<Widget> actions;

  /// A second, quieter paragraph.
  final String? note;
  const _Page({super.key, required this.art, required this.title, required this.body, this.actions = const [], this.note});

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
                  SizedBox(height: 210, child: ExcludeSemantics(child: Center(child: art))),
                  const SizedBox(height: 28),
                  Text(title,
                      textAlign: TextAlign.center,
                      style: t.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.3)),
                  const SizedBox(height: 14),
                  Text(body, textAlign: TextAlign.center, style: t.textTheme.bodyLarge?.copyWith(color: Colors.white.withValues(alpha: 0.82), height: 1.45)),
                  if (note != null) ...[
                    const SizedBox(height: 20),
                    Text(note!, textAlign: TextAlign.center, style: t.textTheme.bodyMedium?.copyWith(color: Colors.white.withValues(alpha: 0.7), height: 1.4)),
                  ],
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
