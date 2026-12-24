// "How it works" and "Method" as readable native pages: the website's /how-it-works and the generic /method (hub-pages.tsx
// HowPage and HubMethodPage), so nothing about how MeshSonar measures needs the browser. Text only, no data, works offline.
// A region's own analysis method (calibration, downloads) is data and lives in the Region tab's Analysis panels. The coverage
// text follows coverage v2 (Nov 8 2026): one fixed H3 res-11 cell, mean SNR of the answered pings, five bands, No reply,
// Predicted (lib/core/coverage_v2.dart, meshsonar-infra docs/planning/coverage-redesign-plan-2026-11-08.md).
import 'package:flutter/material.dart';

import '../../core/units.dart';
import '../app.dart' show AppScope;
import '../theme.dart';

class _Section {
  final String title;
  final List<Object> parts; // String paragraph, List<String> bullets, List<(String, String)> numbered "bold. rest"

  /// Reference text: only the title shows until it is tapped (build 76). [open] starts it opened.
  final bool fold, open;
  const _Section(this.title, this.parts, {this.fold = false, this.open = false});
}

List<(String, String)> howStepsFor(Units u) => <(String, String)>[
  (
    'Drive.',
    'Pair MeshSonar with your MeshCore radio and tap Start drive on the Map tab. Once you have moved at least ${u.distance(15)}, it takes '
        'turns 15 seconds apart: a zero-hop check of the repeaters in direct range, then, where the map has no result from the last 3 days, '
        'a short flood on #wardriving that listens for 10 seconds.',
  ),
  (
    'Repeaters answer.',
    'Each repeater that answers or repeats is written down with how strongly it was heard (SNR). A flood nobody repeated is kept too: that is how a dead spot shows. '
        'A check nobody answered is followed by a flood: repeaters answer only 4 checks every 2 minutes, so a miss is not yet a dead spot.',
  ),
  (
    'Floods only where they add something.',
    'A flood is repeated by every repeater it reaches, so it costs the whole mesh airtime. On roads mapped in the last 3 days the app only sends zero-hop '
        'checks: only repeaters in direct range answer and nothing is passed on. Settings › Driving turns floods off; Advanced ping settings there sets how often.',
  ),
  (
    'The region\'s map fills in.',
    'Uploaded pings land in hexagons about ${u.distance(50, approx: true)} across on the map of the region they were sent from, colored by the average signal of the pings heard there.',
  ),
];

List<_Section> _howSectionsFor(Units u) => <_Section>[
  _Section('A drive, step by step', [howStepsFor(u)]),
  _Section('Observers listen all day', [
    'An observer is a MeshCore radio that stays on and reports every packet it hears. MeshSonar takes packets from its own observers, from phones running '
        'this app (what they overhear on a drive) and from other communities\' public MeshCore maps. One packet heard by eight listeners counts once, with eight witnesses.',
    'An observer counts the moment its first valid packet arrives: no sign-up and no waiting. Tools › Set up a repeater observer shows how.',
  ], fold: true),
  _Section('One map everywhere', [
    'The map in this app, on meshsonar.com and on the MeshSonar V4 uses the same icons, names and colors. Set them once in Map › Layers › Appearance.',
    <String>[
      'Links by SNR › Backbone only keeps the busiest links, the ones that carry half of everything heard.',
      'Long-press the map for What\'s here: the nearest repeaters and how far they are.',
    ],
  ], fold: true),
  _Section('Check your repeaters', [
    'Tools › My repeaters gives each repeater a check-up: Healthy, Needs a look, Down or Not heard yet, with one line on why and what to do about the worst problem. '
        'The website and the V4 show the same check-up in the same words.',
    'On the website, Analytics › Yours › My Messages answers "Did my message get out?" for the channel messages you sent.',
  ], fold: true),
  _Section('Plan', [
    'Tools › Planner draws a link over real terrain and predicts the signal at each end. Tools › Propagation Lab says whether tonight carries farther than normal air, '
        'from NOAA\'s hourly weather model, checked against weather balloons.',
  ], fold: true),
  _Section('Regions', [
    'A region is an area with a fixed name and border. Every ping is filed by where it was sent, not where you uploaded it, so a drive '
        'that crosses a border counts in both regions. Each region has its own site with its own map, drives and leaderboard; one sign-in works on all of them. '
        'Neighboring regions can form a group that shows a combined map.',
    'In the app, Tools › Network explorer shows the region you are viewing; tap the region name at the top to change it.',
  ], fold: true),
  _Section('Go deeper', [
    <String>[
      'Method (Settings › Help & about › Help › Method): every threshold behind the map, the check-up and the forecasts.',
      'meshsonar.com/how-we-ping: the airtime limit and the formula.',
    ],
  ], fold: true),
];

List<_Section> _methodSectionsFor(Units u) => <_Section>[
  _Section('What counts as heard', [
    'A ping is heard when at least one repeater repeated it straight back to the radio that sent it. Only repeaters that answered directly (one hop) count for the '
        'map. A zero-hop check that a repeater answered counts the same way, as a one-hop echo from each repeater that answered. A flood nobody repeated '
        'is kept: it is how a dead zone shows. A zero-hop check nobody answered is uploaded as "no answer" and shows as a dead zone only once misses come '
        'from two drives with nothing heard there.',
    <String>[
      'A check and a flood take turns 15 s apart; Check every and Flood every 30 s (30 s to 2 min), minimum distance ${u.distance(15)}, listen window 10 s (4 to 20).',
      'Floods: only where the map has no result from the last 3 days or after a check nobody answered, at most one every 30 s (you can set less, or off). Zero-hop checks: at most one every 30 s.',
      'Pings stay under 2% of the time in any 10 minutes; a ping that does not fit is skipped, never sent late.',
    ],
  ], fold: true, open: true),
  _Section('Hexagons', [
    'Public maps do not show pings. They show hexagons about ${u.distance(50, approx: true)} across (H3 resolution 11), the same size at every zoom; zoomed out, bigger summary '
        'hexagons say how much of their area was driven. Pings from the last 365 days count.',
    'A hexagon\'s color is the average signal (SNR) of its heard pings, by the margin over the weakest signal LoRa can decode at the region\'s radio setting '
        '(-7.5 dB at SF7, 2.5 dB lower per step): Edge (below it), Weak (0 to 5 dB over), Fair (5 to 10), Good (10 to 15), Excellent (15 or more). '
        'Pings nobody answered do not pull the average down: a hexagon where nothing was answered is No reply. Fewer than 3 pings: drawn faint.',
  ], fold: true),
  _Section('Predicted coverage', [
    'Between driven hexagons the map can show an estimate from the measured hexagons within ${u.distance(1000)}, at least two of them, nearer ones counting more. It is drawn '
        'hatched and fades with distance. It is a guess from real drives, never a measurement: drive there to replace it.',
  ], fold: true),
  _Section('Repeater check-up', [
    'Seven days of packets, one verdict: Down when a finding is bad, Needs a look when one is worth fixing, Healthy otherwise, Not heard yet when nobody heard it.',
    <String>[
      'Down: not heard for longer than the offline limit (48 hours for a repeater unless the region sets another).',
      'Quieter than usual: silent for 1.5 times its longest gap of the week, and at least 3 hours.',
      'Not relaying, weak signal (below 0 dB and 5 dB under the region\'s typical repeater), weak links (all below -7 dB), often missing (heard in under 50% of hours).',
      'A 1-byte ID shared with another repeater, a clock off by an hour or more.',
    ],
  ], fold: true),
  _Section('Did my message get out?', [
    'For each of your channel messages: how many MeshSonar listeners heard it and through how many repeaters, next to a typical message in your region '
        '(the newest 2,000, compared only once there are 30). Not repeated means no repeater passed it on; Barely heard means one listener heard it.',
  ], fold: true),
  _Section('What it cannot say', [
    <String>[
      'A hexagon with no pings is unmeasured, not dead. Coverage depends on the phone\'s antenna and radio, so one drive is one sample.',
      'GPS error and the 10-second listen window can put a ping one hexagon over.',
      'The mesh only shows what at least one listener heard. Corners with no observer look quieter than they are.',
    ],
  ], fold: true),
  _Section('Privacy rules applied before anything is public', [
    <String>[
      'The first and last ${u.distance(500)} of every drive are trimmed (the driver can choose more), and pings inside a driver\'s privacy zones are removed.',
      'Drive times are rounded down to the hour; no raw tracks are published.',
      'Drives under review, hidden by their owner or from a banned driver are left out.',
      'A callsign is shown only for drivers who joined the leaderboard and are not anonymous.',
      'A ping\'s text is MS: and 10 random characters. It carries no position, name or key.',
    ],
  ], fold: true),
  _Section('Claiming a radio', [
    'Claim means manage, never required to feed data. Repeaters, observers and drivers count whether or not anyone has claimed them. An owner who proves control of a '
        'radio can set the name shown for it, hide its position and add notes. Claiming a repeater uses its admin password, which never leaves your phone and radio, and a claim never changes what is '
        'collected or counted.',
  ], fold: true),
  _Section('Open data and code', [
    'Every rule here, with its numbers, is also on meshsonar.com/method. The upload format and the public API are documented on the website, and the app and the site are open source.',
  ], fold: true),
];

class _InfoPage extends StatelessWidget {
  final String title, lead;
  final List<_Section> sections;
  final List<Widget> footer;
  final String keyPrefix;
  const _InfoPage({required this.title, required this.lead, required this.sections, required this.keyPrefix, this.footer = const []});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final m = MeshSonarColors.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        top: false,
        child: ListView(
          key: Key('$keyPrefix-list'),
          padding: const EdgeInsets.all(Gap.l),
          children: [
            Text(lead, style: t.textTheme.bodyLarge?.copyWith(color: m.textMuted)),
            const SizedBox(height: Gap.s),
            for (final (i, s) in sections.indexed)
              if (s.fold)
                ExpansionTile(
                  key: Key('$keyPrefix-section-$i'),
                  initiallyExpanded: s.open,
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: const EdgeInsets.only(bottom: Gap.s),
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  expandedAlignment: Alignment.centerLeft,
                  shape: const Border(),
                  collapsedShape: const Border(),
                  title: Text(s.title, style: t.textTheme.titleMedium),
                  children: [for (final p in s.parts) _part(context, p)],
                )
              else
                Padding(
                  padding: const EdgeInsets.only(top: Gap.s, bottom: Gap.s),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Semantics(header: true, child: Text(s.title, style: t.textTheme.titleMedium)),
                    const SizedBox(height: Gap.s),
                    for (final p in s.parts) _part(context, p),
                  ]),
                ),
            ...footer,
            const SizedBox(height: Gap.xl),
          ],
        ),
      ),
    );
  }

  Widget _part(BuildContext context, Object p) {
    final t = Theme.of(context);
    if (p is String) return Padding(padding: const EdgeInsets.only(bottom: Gap.s), child: Text(p, style: t.textTheme.bodyMedium));
    if (p is List<String>) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final b in p)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('•  '), Expanded(child: Text(b, style: t.textTheme.bodyMedium))]),
          ),
      ]);
    }
    if (p is List<(String, String)>) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final (i, s) in p.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: Gap.m),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              // The number keeps its size at large text: at 2x it used to spill out of its circle.
              CircleAvatar(radius: 14, child: Text('${i + 1}', textScaler: TextScaler.noScaling, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700))),
              const SizedBox(width: Gap.s),
              Expanded(
                child: Text.rich(TextSpan(children: [
                  TextSpan(text: '${s.$1} ', style: const TextStyle(fontWeight: FontWeight.w700)),
                  TextSpan(text: s.$2),
                ]), style: t.textTheme.bodyMedium),
              ),
            ]),
          ),
      ]);
    }
    return const SizedBox.shrink();
  }
}

class HowItWorksScreen extends StatelessWidget {
  /// Replays the first-run tour of the tabs (null = no button).
  final VoidCallback? onReplayTour;
  const HowItWorksScreen({super.key, this.onReplayTour});

  @override
  Widget build(BuildContext context) => _InfoPage(
        title: 'How it works',
        keyPrefix: 'howitworks',
        lead: 'Phones that drive, observers that listen all day, and the public MeshCore maps other communities run: everything MeshSonar shows is built from those three.',
        sections: _howSectionsFor(AppScope.unitsOf(context)),
        footer: [
          // The next page is one tap away (it was a line of text saying "More > Help > Method").
          Padding(
            padding: const EdgeInsets.only(top: Gap.l),
            child: Builder(
              builder: (context) => FilledButton.tonalIcon(
                key: const Key('howitworks-method'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const MethodScreen())),
                icon: const Icon(Icons.science_outlined),
                label: const Text('Method: how the figures are made'),
              ),
            ),
          ),
          if (onReplayTour != null)
            Padding(
              padding: const EdgeInsets.only(top: Gap.s),
              child: OutlinedButton.icon(
                key: const Key('howitworks-tour'),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: onReplayTour,
                icon: const Icon(Icons.explore_outlined),
                label: const Text('Show the intro again'),
              ),
            ),
        ],
      );
}

class MethodScreen extends StatelessWidget {
  const MethodScreen({super.key});

  @override
  Widget build(BuildContext context) => _InfoPage(
        title: 'Method',
        keyPrefix: 'method',
        lead: 'Every rule that turns pings and packets into the map, the check-up and the forecasts, with its numbers. Tap a heading to read it.',
        sections: _methodSectionsFor(AppScope.unitsOf(context)),
      );
}
