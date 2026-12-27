// Help (Settings > Help & about): What's wrong? (four questions and their tools), User guide, How it works, Show the
// intro again, Method, Map legend, Fix a problem, Report a problem, My reports, Privacy policy, Terms of service. Row
// keys keep their old `more-*` names. Build 77 (round 5 S7, S12): one name per thing ("Map legend" as in Settings, "Show
// the intro again" as in How it works; the Settings tour row is gone) and the terms beside the privacy policy.
import '../design/app_surfaces.dart' show PageColumn;
import 'package:flutter/material.dart';

import '../../core/server_url.dart' show discordInviteUrl, privacyPolicyUrl;
import '../app.dart';
import '../info/whats_wrong_screen.dart';
import '../drive/first_drive_guide.dart';
import '../onboarding/onboarding_screen.dart';
import '../onboarding/setup_screen.dart' show openSetup;
import '../report_problem_screen.dart' show openReportProblem;
import 'more_tab.dart' show MoreRow;
import '../design/adaptive_tiles.dart';

class MoreHelpScreen extends StatelessWidget {
  /// Opens a More page over this one (the More tab's Navigator).
  final void Function(MoreItem) onOpen;
  const MoreHelpScreen({super.key, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Help')),
      body: PageColumn(child: SafeArea(
        top: false,
        child: ListView(
          key: const Key('more-help-list'),
          children: [
            AppListTile(
              key: const Key('more-whats-wrong'),
              minVerticalPadding: Gap.s,
              leading: const Icon(Icons.support_outlined),
              title: const Text('What\'s wrong?'),
              subtitle: const Text('Messages, radio, repeater'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => WhatsWrongScreen(onOpen: onOpen))),
            ),
            // Dec 27 2026: the manual on the website; neither app takes /guide links, so it opens in the browser.
            AppListTile(
              key: const Key('more-user-guide'),
              minVerticalPadding: Gap.s,
              leading: const Icon(Icons.auto_stories_outlined),
              title: const Text('User guide'),
              subtitle: const Text('Every feature, with pictures'),
              trailing: const Icon(Icons.open_in_new, size: 18),
              onTap: () => s.openWebPage('/guide'),
            ),
            MoreRow(MoreItem.howItWorks, Icons.explore_outlined, 'How it works', 'What a ping is, and a tour of the tabs', onOpen: onOpen),
            AppListTile(
              key: const Key('more-first-drive'),
              minVerticalPadding: Gap.s,
              leading: const Icon(Icons.directions_car_outlined),
              title: const Text('Your first drive'),
              subtitle: const Text('Three short steps'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => showFirstDriveGuide(context, s),
            ),
            // Build 76: the intro again in one tap (it was two levels down, inside How it works).
            AppListTile(
              key: const Key('more-tour'),
              minVerticalPadding: Gap.s,
              leading: const Icon(Icons.slideshow_outlined),
              title: const Text('Show the intro again'),
              subtitle: const Text('Two short pages'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (c2) => OnboardingScreen(replay: true, onFinish: (_) => Navigator.of(c2).pop()),
              )),
            ),
            // Dec 14 2026: the first-use setup again (radio name, frequency preset, callsign, antenna, account).
            AppListTile(
              key: const Key('more-setup'),
              minVerticalPadding: Gap.s,
              leading: const Icon(Icons.tune),
              title: const Text('Set up'),
              subtitle: const Text('Radio name, frequency, callsign, antenna'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => openSetup(context),
            ),
            MoreRow(MoreItem.method, Icons.menu_book_outlined, 'Method', 'How the numbers are worked out', onOpen: onOpen),
            MoreRow(MoreItem.legend, Icons.palette_outlined, 'Map legend', 'What the colors and symbols mean', onOpen: onOpen),
            const Divider(height: Gap.l, indent: Gap.l, endIndent: Gap.l),
            AppListTile(
              key: const Key('more-fix-a-problem'),
              minVerticalPadding: Gap.s,
              leading: const Icon(Icons.build_outlined),
              title: const Text('Fix a problem'),
              subtitle: const Text('Step by step, in your browser'),
              trailing: const Icon(Icons.open_in_new, size: 18),
              onTap: () => s.openWebPage('/guide/fix-a-problem'),
            ),
            AppListTile(
              key: const Key('more-report'),
              minVerticalPadding: Gap.s,
              leading: const Icon(Icons.flag_outlined),
              title: const Text('Report a problem'),
              subtitle: const Text('Tell us what went wrong'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => openReportProblem(context),
            ),
            MoreRow(MoreItem.myReports, Icons.report_gmailerrorred_outlined, 'My reports', 'What you sent, and its status', onOpen: onOpen),
            AppListTile(
              key: const Key('more-discord'),
              minVerticalPadding: Gap.s,
              leading: const Icon(Icons.forum_outlined),
              title: const Text('Discord'),
              subtitle: const Text('Talk with drivers and operators'),
              trailing: const Icon(Icons.open_in_new, size: 18),
              onTap: () => s.services.openUrl(Uri.parse(discordInviteUrl)),
            ),
            const Divider(height: Gap.l, indent: Gap.l, endIndent: Gap.l),
            AppListTile(
              key: const Key('more-privacy-policy'),
              minVerticalPadding: Gap.s,
              leading: const Icon(Icons.policy_outlined),
              title: const Text('Privacy policy'),
              subtitle: const Text('Opens in your browser'),
              trailing: const Icon(Icons.open_in_new, size: 18),
              onTap: () => s.services.openUrl(Uri.parse(privacyPolicyUrl)),
            ),
            AppListTile(
              key: const Key('more-terms'),
              minVerticalPadding: Gap.s,
              leading: const Icon(Icons.description_outlined),
              title: const Text('Terms of service'),
              subtitle: const Text('Opens in your browser'),
              trailing: const Icon(Icons.open_in_new, size: 18),
              onTap: () => s.openWebPage('/terms'),
            ),
            const SizedBox(height: Gap.xl),
          ],
        ),
      )),
    );
  }
}
