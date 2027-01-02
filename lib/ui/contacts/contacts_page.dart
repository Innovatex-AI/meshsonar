// The frame of a page opened from Contacts: back, a title, and the content in one readable column.
import 'package:flutter/cupertino.dart' show CupertinoButton, CupertinoNavigationBar;
import 'package:flutter/material.dart';

import '../design/app_symbols.dart';
import '../design/app_type.dart';
import '../design/tokens.dart';

class ContactsPage extends StatelessWidget {
  final String title;
  final Widget child;
  final Widget? trailing;

  /// Stays at the bottom, above the home indicator.
  final Widget? footer;
  const ContactsPage({super.key, required this.title, required this.child, this.trailing, this.footer});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Scaffold(
      backgroundColor: c.bg,
      appBar: CupertinoNavigationBar(
        backgroundColor: c.bg,
        border: null,
        transitionBetweenRoutes: false,
        automaticallyImplyLeading: false,
        middle: Text(title, style: AppType.headline.copyWith(color: c.textPrimary)),
        leading: Semantics(
          button: true,
          label: 'Back',
          excludeSemantics: true,
          onTap: () => Navigator.of(context).maybePop(),
          child: CupertinoButton(
            key: const Key('page-back'),
            minimumSize: const Size(Hit.minAndroid, Hit.minAndroid),
            padding: const EdgeInsets.only(left: Gap.xs),
            onPressed: () => Navigator.of(context).maybePop(),
            child: AppSymbolIcon(AppSymbols.chevronLeft, size: 22, color: c.accent),
          ),
        ),
        trailing: trailing,
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: Layout.sheetMaxWidth + 80),
            child: Column(children: [
              Expanded(child: child),
              if (footer != null) Padding(padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, Layout.screenMargin, Gap.s), child: footer),
            ]),
          ),
        ),
      ),
    );
  }
}
