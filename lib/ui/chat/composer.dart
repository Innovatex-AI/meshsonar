// The composer, as MeshCore One's (messaging plan r2, 4.5): "+", a text field that grows from 1 to 5 lines, and Send.
//
//   * Nothing is ever cut. The counter appears within 20 bytes of the limit and reads used/limit ("135/150"); over the
//     limit it turns the danger colour and Send is off. A paste works the same way.
//   * Send stays in place, greyed, whenever the text cannot be sent: empty, over the limit, the radio not connected, or
//     within 1 second of the last send (plan Q1 A).
//   * With the radio off a new message is refused, nothing is stored, the text stays in the box and in the draft; one line
//     above the box says "Radio not connected." with Connect.
//   * "+" (people and channels, not rooms): Share location, Share contact, Share my info, Quick messages. Each puts text in
//     the box; nothing sends by itself. iOS: a pull-down menu; Android: a small bottom sheet.
//   * Typing "@" in a channel floats a list of recent names above the box; picking one inserts `@[Name] `.
//   * Return on the screen keyboard is a new line; Return on a hardware keyboard sends (Shift-Return: a new line). The box
//     never takes focus by itself when a chat opens.
//   * The draft is kept per chat: saved 0.5 s after typing stops, when the app goes to the background and when the chat
//     closes.
import 'dart:async';
import 'dart:convert';
import 'dart:ui' show ImageFilter;

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../app/chat_controller.dart';
import '../../app/meshtrack_wiring.dart' show MeshTrackWiring;
import '../../chat/mesh_links.dart' show MeshLinks;
import '../../chat/models.dart' show ContactType, ConvKey, ConvKind;
import '../../chat/quick_replies.dart';
import '../alerts/permission_prompt.dart';
import '../app.dart' show AppScope;
import '../design/app_haptics.dart';
import '../design/app_surfaces.dart';
import '../design/app_symbols.dart';
import '../design/app_type.dart';
import '../design/tokens.dart';
import '../drive/drive_controls.dart' show openConnect;
import '../meshtrack/meshtrack_binding.dart';
import '../meshtrack/meshtrack_copy.dart' show mtResultText;
import 'composer_plus.dart';
import 'quick_replies_sheet.dart';

/// The counter shows when this many bytes or fewer are left (MeshCore One ChatInputBar).
const int counterWithinBytes = 20;

/// Minimum time between two sends from the composer (MeshCore One, and the official app's 1 s).
const Duration sendCooldown = Duration(seconds: 1);

/// Text another part of the conversation asks the composer to put in front of what is typed (Reply's mention).
class ComposerInbox extends ChangeNotifier {
  String? _pending;

  /// Takes the waiting text, once.
  String? take() {
    final p = _pending;
    _pending = null;
    return p;
  }

  void insert(String text) {
    if (text.isEmpty) return;
    _pending = text;
    notifyListeners();
  }
}

/// The placeholder of the box for a conversation kind (MeshCore One's, in MeshSonar's words).
String composerPlaceholder(ConvKind kind, {bool publicChannel = false}) => switch (kind) {
      ConvKind.dm => 'Message',
      ConvKind.channel => publicChannel ? 'Public channel' : 'Private channel',
      ConvKind.room => 'Room post',
    };

/// Used and allowed bytes of [text] (trimmed, as it would be sent).
({int used, int max}) composerBytes(String text, int max) => (used: utf8.encode(text.trim()).length, max: max);

/// The counter text ("135/150"), or null while more than [counterWithinBytes] are left.
String? counterText(int used, int max) => max - used <= counterWithinBytes ? '$used/$max' : null;

class Composer extends StatefulWidget {
  final ChatController controller;
  final String convKey;
  final String hint;

  /// Recent senders of a channel, offered when the person types "@". Empty turns mentions off.
  final List<String> mentionNames;
  final VoidCallback? onSent;

  /// Set when the conversation is a channel that is no longer on the radio: the bar explains and offers this.
  final VoidCallback? onChannelInfoWhenOffRadio;

  /// "Connect" on the "Radio not connected." note. Null = the app's connect sheet.
  final void Function(BuildContext context)? onConnect;

  /// The radio is being connected or reconnected right now. Null = read from the app state; tests pass it.
  final bool? connecting;

  /// Text to put at the start of the message (Reply).
  final ComposerInbox? inbox;

  const Composer({
    super.key,
    required this.controller,
    required this.convKey,
    this.hint = 'Message',
    this.mentionNames = const [],
    this.onSent,
    this.onChannelInfoWhenOffRadio,
    this.onConnect,
    this.connecting,
    this.inbox,
  });

  @override
  State<Composer> createState() => _ComposerState();
}

class _ComposerState extends State<Composer> with WidgetsBindingObserver {
  late final TextEditingController _text;
  final FocusNode _focus = FocusNode();
  Timer? _debounce;
  Timer? _cooldown;
  String? _error;
  bool _drafts = true;

  ChatController get c => widget.controller;
  ConvKind get _kind => ConvKey.kindOf(widget.convKey) ?? ConvKind.dm;

  @override
  void initState() {
    super.initState();
    _drafts = loadChatPref(c.store, ChatPref.saveDrafts);
    _text = TextEditingController(text: _drafts ? (c.service.loadDraft(widget.convKey) ?? '') : '');
    _text.addListener(_onChanged);
    c.addListener(_onController);
    widget.inbox?.addListener(_onInbox);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // MeshCore One keeps the draft when the app goes to the background.
    if (state != AppLifecycleState.resumed) _saveDraft();
  }

  /// Reply: the mention goes first, once; whatever was typed stays after it.
  void _onInbox() {
    final t = widget.inbox?.take();
    if (t == null || !mounted) return;
    final rest = _text.text.startsWith(t) ? _text.text.substring(t.length) : _text.text;
    final v = '$t$rest';
    _text.value = TextEditingValue(text: v, selection: TextSelection.collapsed(offset: v.length));
    _focus.requestFocus();
  }

  @override
  void didUpdateWidget(Composer old) {
    super.didUpdateWidget(old);
    if (!identical(old.inbox, widget.inbox)) {
      old.inbox?.removeListener(_onInbox);
      widget.inbox?.addListener(_onInbox);
    }
  }

  void _onController() {
    if (mounted) setState(() {});
  }

  void _onChanged() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), _saveDraft);
    if (mounted) setState(() => _error = null);
  }

  void _saveDraft() {
    _debounce?.cancel();
    if (!mounted || !_drafts) return;
    c.service.saveDraft(widget.convKey, _text.text);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _debounce?.cancel();
    _cooldown?.cancel();
    c.removeListener(_onController);
    widget.inbox?.removeListener(_onInbox);
    try {
      // Straight to the store: no event while the widget tree is being torn down. Save drafts off: nothing is kept.
      if (_drafts) c.store.drafts.save(widget.convKey, _text.text, c.now().millisecondsSinceEpoch);
    } catch (_) {}
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  int get _max => c.service.maxTextBytes(widget.convKey);

  bool get _offAir => widget.onChannelInfoWhenOffRadio != null;

  bool _canSend(int used, int max) =>
      c.hasRadioIdentity && c.radioConnected && !_offAir && used > 0 && used <= max && _cooldown == null;

  void _send() {
    final b = composerBytes(_text.text, _max);
    if (!_canSend(b.used, b.max)) return;
    final res = c.send(widget.convKey, _text.text);
    if (res.ok) {
      AppHaptics.light();
      _text.clear();
      if (_drafts) c.service.saveDraft(widget.convKey, '');
      setState(() {
        _error = null;
        _cooldown = Timer(sendCooldown, () {
          if (mounted) setState(() => _cooldown = null);
        });
      });
      widget.onSent?.call();
      // First message sent: the right moment to explain alerts (once; never at launch).
      unawaited(offerAlertsAfterFirstAction(context));
    } else {
      // Refused (radio off, too long): nothing was stored and the text stays in the box.
      AppHaptics.error();
      setState(() => _error = res.error == radioNotConnectedText ? null : res.error);
    }
  }

  /// Puts [s] at the cursor (with a space before it when needed) and keeps the keyboard up.
  void _insert(String s) {
    final sel = _text.selection;
    final at = sel.isValid ? sel.start : _text.text.length;
    final end = sel.isValid ? sel.end : at;
    final before = _text.text.substring(0, at);
    final lead = before.isEmpty || before.endsWith(' ') || before.endsWith('\n') ? '' : ' ';
    final ins = '$lead$s';
    _text.value = TextEditingValue(text: _text.text.replaceRange(at, end, ins), selection: TextSelection.collapsed(offset: at + ins.length));
    _focus.requestFocus();
  }

  // ---------- "+"

  bool _canSharePosition(BuildContext context) => MeshTrackUi.of(context) != null;

  /// Share location: the position text (privacy zones and Exact / Approximate applied by the MeshTrack service) goes into
  /// the box, as MeshCore One's Share Location. Nothing is sent until Send.
  Future<void> _sharePosition() async {
    final mt = MeshTrackUi.read(context);
    if (mt == null) return;
    final phone = AppScope.maybeOf(context)?.phoneFix?.fix;
    var r = mt.service.positionMessageText(fix: phone == null ? null : MeshTrackWiring.mtFixOf(phone));
    final locate = mt.locate;
    if (r.result == MtResult.waitingForGps && locate != null) {
      showAppToast(context, 'Getting your position');
      final fix = await locate();
      if (!mounted) return;
      dismissAppToast();
      r = mt.service.positionMessageText(fix: fix);
    }
    final text = r.text;
    if (text == null) {
      showAppToast(context, mtResultText(r.result) ?? 'Your position could not be read. Try again in a moment.');
      return;
    }
    _insert(text);
  }

  Future<void> _plus(_Plus pick) async {
    final rid = c.radioId;
    switch (pick) {
      case _Plus.location:
        await _sharePosition();
      case _Plus.contact:
        if (rid == null) return;
        final list = shareableContacts(c.store.contacts.list(rid, includeBlocked: false));
        final who = await pickContactToShare(context, list);
        if (who == null || !mounted) return;
        _insert(MeshLinks.encodeContact(name: who.name, publicKey: who.publicKey, type: who.type));
      case _Plus.me:
        final me = (c.selfName ?? c.service.selfName())?.trim() ?? '';
        if (rid == null || me.isEmpty) return;
        _insert(MeshLinks.encodeContact(name: me, publicKey: rid, type: ContactType.companion));
      case _Plus.quick:
        final text = await pickQuickMessage(context, store: c.store);
        if (text != null && mounted) _insert(text);
    }
  }

  // ---------- mentions

  /// "@par" right before the cursor: the partial name, or null.
  String? get _mentionQuery {
    if (widget.mentionNames.isEmpty) return null;
    final sel = _text.selection;
    final at = sel.isValid ? sel.start : _text.text.length;
    final m = RegExp(r'(?:^|\s)@([^\s@\[\]]*)$').firstMatch(_text.text.substring(0, at));
    return m?.group(1);
  }

  void _pickMention(String name) {
    final sel = _text.selection;
    final at = sel.isValid ? sel.start : _text.text.length;
    final before = _text.text.substring(0, at);
    final i = before.lastIndexOf('@');
    if (i < 0) return;
    final ins = '@[$name] ';
    _text.value = TextEditingValue(text: _text.text.replaceRange(i, at, ins), selection: TextSelection.collapsed(offset: i + ins.length));
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final b = composerBytes(_text.text, _max);
    final over = b.used > b.max;
    final canSend = _canSend(b.used, b.max);
    final counter = counterText(b.used, b.max);
    final mention = _mentionQuery;
    final mentionHits = mention == null ? const <String>[] : [for (final n in widget.mentionNames) if (n.toLowerCase().startsWith(mention.toLowerCase())) n].take(20).toList();

    final app = AppScope.maybeOf(context);
    final trying = !c.radioConnected && (widget.connecting ?? ((app?.connecting ?? false) || (app?.reconnecting ?? false)));
    final String? note = _offAir
        ? 'This channel is not on your radio.'
        : (!c.hasRadioIdentity ? 'Connect your radio once to start chatting.' : (trying ? 'Reconnecting to your radio…' : (!c.radioConnected ? radioNotConnectedText : null)));

    final rid = c.radioId;
    final me = (c.selfName ?? c.service.selfName())?.trim() ?? '';
    final plusActions = <AppAction<_Plus>>[
      if (_canSharePosition(context)) const AppAction('Share location', _Plus.location, symbol: AppSymbols.location, key: Key('composer-share-location')),
      if (rid != null) const AppAction('Share contact', _Plus.contact, symbol: AppSymbols.personBadgePlus, key: Key('composer-share-contact')),
      if (rid != null && me.isNotEmpty) const AppAction('Share my info', _Plus.me, symbol: AppSymbols.person, key: Key('composer-my-info')),
      const AppAction('Quick messages', _Plus.quick, symbol: AppSymbols.message, key: Key('composer-quick')),
    ];
    final showPlus = _kind != ConvKind.room && !_offAir;

    final bar = Container(
      decoration: BoxDecoration(
        color: Blur.opaque(context) ? colors.surface : colors.surface.withValues(alpha: Blur.backgroundOpacity),
        border: Border(top: BorderSide(color: colors.outline.withValues(alpha: 0.35), width: 0.5)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Gap.s, Gap.xs, Gap.s, Gap.xs),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (note != null)
                Padding(
                  padding: const EdgeInsets.only(left: Gap.s, bottom: Gap.xs),
                  child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
                    Text(note, key: const Key('composer-offline'), style: AppType.footnote.copyWith(color: colors.textMuted)),
                    if (_offAir)
                      CupertinoButton(
                        key: const Key('composer-channel-info'),
                        padding: const EdgeInsets.symmetric(horizontal: Gap.s),
                        minimumSize: Size.square(Hit.of(context)),
                        onPressed: widget.onChannelInfoWhenOffRadio,
                        child: Text('Put it back', style: AppType.footnote.copyWith(color: colors.accent, fontWeight: FontWeight.w600)),
                      ),
                    if (!_offAir && c.hasRadioIdentity && !c.radioConnected && !trying)
                      CupertinoButton(
                        key: const Key('composer-connect'),
                        padding: const EdgeInsets.symmetric(horizontal: Gap.s),
                        minimumSize: Size.square(Hit.of(context)),
                        onPressed: () => (widget.onConnect ?? openConnect)(context),
                        child: Text('Connect', style: AppType.footnote.copyWith(color: colors.accent, fontWeight: FontWeight.w600)),
                      ),
                  ]),
                ),
              CallbackShortcuts(
                bindings: {
                  // A hardware keyboard: Return sends, Shift-Return is a new line (Cmd-Return sends too).
                  const SingleActivator(LogicalKeyboardKey.enter): _send,
                  const SingleActivator(LogicalKeyboardKey.numpadEnter): _send,
                  const SingleActivator(LogicalKeyboardKey.enter, meta: true): _send,
                },
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (showPlus)
                      AppMenuAnchor<_Plus>(
                        sheetKey: const Key('composer-plus-sheet'),
                        sheetOnAndroid: true,
                        actions: plusActions,
                        onSelected: (p) => unawaited(_plus(p)),
                        builder: (context, open) => _CircleButton(
                          key: const Key('composer-plus'),
                          symbol: AppSymbols.plus,
                          label: 'Add to message',
                          fill: colors.surfaceHigh,
                          ink: colors.textMuted,
                          onTap: open,
                        ),
                      ),
                    if (showPlus) const SizedBox(width: Gap.xs),
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: colors.surfaceHigh,
                          borderRadius: BorderRadius.circular(20),
                          border: over ? Border.all(color: colors.danger, width: 1) : null,
                        ),
                        // A full-size target (44 pt, 48 on Android); the pill looks like MeshCore One's.
                        constraints: BoxConstraints(minHeight: Hit.of(context)),
                        child: CupertinoTextField(
                          key: const Key('composer-field'),
                          controller: _text,
                          focusNode: _focus,
                          minLines: 1,
                          maxLines: 5,
                          enabled: !_offAir,
                          placeholder: widget.hint,
                          placeholderStyle: AppType.body.copyWith(color: colors.textMuted),
                          style: AppType.body.copyWith(color: colors.textPrimary),
                          cursorColor: colors.accent,
                          // Tall enough to be a full-size target itself (VoiceOver and TalkBack focus the field).
                          padding: EdgeInsets.symmetric(horizontal: 12, vertical: Hit.of(context) > 44 ? 13 : 11),
                          decoration: null,
                          textCapitalization: TextCapitalization.sentences,
                          keyboardType: TextInputType.multiline,
                          textInputAction: TextInputAction.newline,
                        ),
                      ),
                    ),
                    const SizedBox(width: Gap.xs),
                    Column(mainAxisSize: MainAxisSize.min, children: [
                      if (counter != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 2),
                          child: Text(counter,
                              key: const Key('composer-counter'),
                              style: AppType.caption.copyWith(color: over ? colors.danger : colors.textMuted, fontWeight: over ? FontWeight.w700 : null, fontFeatures: AppType.tabular)),
                        ),
                      _CircleButton(
                        key: const Key('composer-send'),
                        symbol: AppSymbols.arrowUp,
                        label: over ? 'Send. Too long by ${b.used - b.max} bytes' : (c.radioConnected ? 'Send' : 'Send. $radioNotConnectedText'),
                        fill: canSend ? colors.accent : colors.surfaceHigh,
                        ink: canSend ? colors.onAccent : colors.textMuted,
                        enabled: canSend,
                        onTap: _send,
                      ),
                    ]),
                  ],
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(left: Gap.s, top: 2),
                  child: Text(_error!, key: const Key('composer-error'), style: AppType.footnote.copyWith(color: colors.danger)),
                ),
            ],
          ),
        ),
      ),
    );

    final framed = Blur.opaque(context) ? bar : ClipRect(child: BackdropFilter(filter: ImageFilter.blur(sigmaX: Blur.sigma, sigmaY: Blur.sigma), child: bar));
    if (mentionHits.isEmpty) return framed;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _MentionList(names: mentionHits, onPick: _pickMention),
      framed,
    ]);
  }
}

enum _Plus { location, contact, me, quick }

/// Names offered while typing "@" (up to 20), floating above the box.
class _MentionList extends StatelessWidget {
  final List<String> names;
  final void Function(String name) onPick;
  const _MentionList({required this.names, required this.onPick});
  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Container(
      key: const Key('mention-list'),
      constraints: BoxConstraints(maxHeight: Hit.of(context) * 4),
      decoration: BoxDecoration(color: c.surface, border: Border(top: BorderSide(color: c.outline.withValues(alpha: 0.35), width: 0.5))),
      child: ListView(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        children: [
          for (final n in names)
            Semantics(
              button: true,
              label: 'Mention $n',
              excludeSemantics: true,
              child: GestureDetector(
                key: Key('mention-$n'),
                behavior: HitTestBehavior.opaque,
                onTap: () => onPick(n),
                child: Container(
                  constraints: BoxConstraints(minHeight: Hit.of(context)),
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin),
                  child: Text('@$n', style: AppType.body.copyWith(color: c.textPrimary)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A 36 pt round button inside a 44 pt tap target ("+" and Send).
class _CircleButton extends StatelessWidget {
  final AppSymbol symbol;
  final String label;
  final Color fill, ink;
  final bool enabled;
  final VoidCallback onTap;
  const _CircleButton({super.key, required this.symbol, required this.label, required this.fill, required this.ink, required this.onTap, this.enabled = true});
  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      onTap: enabled ? onTap : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? onTap : null,
        child: SizedBox(
          width: Hit.of(context),
          height: Hit.of(context),
          child: Center(
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
              alignment: Alignment.center,
              child: AppSymbolIcon(symbol, size: 18, color: ink, scaleWithText: false),
            ),
          ),
        ),
      ),
    );
  }
}
