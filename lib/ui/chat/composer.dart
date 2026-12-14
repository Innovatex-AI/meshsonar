// The compose bar (chat plan 4.3): a pill that grows to five lines, a send button whose ring fills with the bytes used (the
// number appears inside it at 20 or fewer left), a + menu (Quick Messages, photo, position, contact and channel links, a spot on the map; composer_plus.dart), the quick-messages chip strip, an @mention strip, a one-line "Trimmed to fit"
// caption after an over-long paste and the offline hint. Reply puts the sender's @mention in front (MeshCore style).
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/cupertino.dart';
import 'package:flutter/semantics.dart' show SemanticsService;
import 'package:flutter/services.dart';

import '../../app/chat_controller.dart';
import '../../app/photo_controller.dart';
import '../../chat/photo_kind.dart';
import '../../core/photo_api.dart';
import '../../platform/photo_picker.dart' show PhotoPickSource, PhotoPrepareException, PreparedPhoto;
import '../../chat/mesh_links.dart' show MeshLinks;
import '../../chat/models.dart' show ChannelKind, ContactType, ConvKey, ConvKind;
import 'package:latlong2/latlong.dart' show LatLng;
import '../../chat/quick_replies.dart';
import '../design/app_surfaces.dart';
import '../../chat/send_budget.dart';
import '../alerts/permission_prompt.dart';
import '../app.dart' show AppScope;
import '../../app/meshtrack_wiring.dart' show MeshTrackWiring;
import '../drive/drive_controls.dart' show openConnect;
import '../meshtrack/meshtrack_binding.dart';
import '../meshtrack/meshtrack_copy.dart' show mtResultText;
import '../design/app_haptics.dart';
import '../design/app_symbols.dart';
import '../design/app_type.dart';
import '../design/tokens.dart';
import 'composer_plus.dart';
import 'photo_widgets.dart' show showPhotoNeedsKey;
import 'quick_replies_sheet.dart';

/// Keeps the field inside the packet: typing past the limit is refused (warning haptic), a paste is cut at a character
/// boundary and reported through [onTrimmed].
class ByteLimitFormatter extends TextInputFormatter {
  final int Function() maxBytes;
  final void Function(bool paste) onTrimmed;
  ByteLimitFormatter({required this.maxBytes, required this.onTrimmed});

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final max = maxBytes();
    if (utf8.encode(newValue.text).length <= max) return newValue;
    final grew = newValue.text.length - oldValue.text.length;
    final cut = trimToBytes(newValue.text, max);
    onTrimmed(grew > 2);
    final end = math.min(newValue.selection.end < 0 ? cut.length : newValue.selection.end, cut.length);
    return TextEditingValue(text: cut, selection: TextSelection.collapsed(offset: end));
  }

}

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

class Composer extends StatefulWidget {
  final ChatController controller;
  final String convKey;
  final String hint;

  /// Recent senders of a channel, offered when the person types "@". Empty turns the mention strip off.
  final List<String> mentionNames;
  final VoidCallback? onSent;

  /// Set when the conversation is a channel that is no longer on the radio: the bar explains and offers this.
  final VoidCallback? onChannelInfoWhenOffRadio;

  /// Photo messages: the photo button, the upload strip and the link insertion. Null = no photo button.
  final PhotoController? photos;

  /// "Connect" on the "Radio not connected" note (C-U6). Null = the app's connect sheet.
  final void Function(BuildContext context)? onConnect;

  /// The radio is being connected or reconnected right now (the note then says so and has no button). Null = read from
  /// the app state; tests pass it.
  final bool? connecting;

  /// The other person's name, for the "Share my position" confirmation (D4).
  final String? peerName;

  /// Text to put at the start of the message (Reply).
  final ComposerInbox? inbox;

  const Composer(
      {super.key,
      required this.controller,
      required this.convKey,
      this.hint = 'Message',
      this.mentionNames = const [],
      this.onSent,
      this.onChannelInfoWhenOffRadio,
      this.photos,
      this.onConnect,
      this.connecting,
      this.peerName,
      this.inbox});

  @override
  State<Composer> createState() => _ComposerState();
}

class _ComposerState extends State<Composer> {
  late final TextEditingController _text;
  final FocusNode _focus = FocusNode();
  Timer? _debounce;
  Timer? _trimTimer;
  String? _error;
  bool _chips = false;
  bool _trimmed = false;
  BudgetLevel _level = BudgetLevel.quiet;
  List<String> _replies = const [];
  _PhotoJob? _job;
  PhotoController? _photosBound;

  ChatController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _drafts = loadChatPref(c.store, ChatPref.saveDrafts);
    _text = TextEditingController(text: _drafts ? (c.service.loadDraft(widget.convKey) ?? '') : '');
    _text.addListener(_onChanged);
    c.addListener(_onController);
    _replies = loadQuickReplies(c.store);
    _level = ByteBudget.of(_text.text, c.service.maxTextBytes(widget.convKey)).level;
    _bindPhotos();
    widget.inbox?.addListener(_onInbox);
    // Settings > Messages > Auto focus composer (official app): open with the keyboard up.
    if (loadChatPref(c.store, ChatPref.autoFocusComposer)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
    }
  }

  /// Settings > Messages > Save drafts (official app). Read once per open chat.
  bool _drafts = true;

  /// Reply: the mention goes first, once; whatever was typed stays after it.
  void _onInbox() {
    final t = widget.inbox?.take();
    if (t == null || !mounted) return;
    final rest = _text.text.startsWith(t) ? _text.text.substring(t.length) : _text.text;
    final v = '$t$rest';
    _text.value = TextEditingValue(text: v, selection: TextSelection.collapsed(offset: v.length));
    _focus.requestFocus();
  }

  void _bindPhotos() {
    if (identical(_photosBound, widget.photos)) return;
    _photosBound?.removeListener(_onController);
    _photosBound = widget.photos?..addListener(_onController);
    unawaited(_photosBound?.refreshConfig());
  }

  @override
  void didUpdateWidget(Composer old) {
    super.didUpdateWidget(old);
    if (!identical(old.inbox, widget.inbox)) {
      old.inbox?.removeListener(_onInbox);
      widget.inbox?.addListener(_onInbox);
    }
    _bindPhotos();
  }

  void _onController() {
    if (mounted) setState(() {});
  }

  void _onChanged() {
    _error = null;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), _saveDraft);
    final b = ByteBudget.of(_text.text, c.service.maxTextBytes(widget.convKey));
    final msg = b.announcementFor(_level);
    if (msg != null && mounted) SemanticsService.sendAnnouncement(View.of(context), msg, Directionality.of(context));
    _level = b.level;
    // A photo link that did not fit goes in by itself once enough text was cut.
    final j = _job;
    if (j != null && j.stage == _PhotoStage.waitingForRoom && _linkFits(j.result!.url)) _insertLink(j.result!.url);
    setState(() {});
  }

  void _saveDraft() {
    _debounce?.cancel();
    if (!mounted || !_drafts) return;
    c.service.saveDraft(widget.convKey, _text.text);
  }

  @override
  void dispose() {
    // Flush the draft: leaving the screen must not lose what was typed.
    _debounce?.cancel();
    _trimTimer?.cancel();
    c.removeListener(_onController);
    widget.inbox?.removeListener(_onInbox);
    _photosBound?.removeListener(_onController);
    _job?.cancel.cancel();
    try {
      // Straight to the store: no event while the widget tree is being torn down. Save drafts off: nothing is kept.
      if (_drafts) c.store.drafts.save(widget.convKey, _text.text, c.now().millisecondsSinceEpoch);
    } catch (_) {}
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onTrimmed(bool paste) {
    AppHaptics.warning();
    if (!paste) return;
    _trimTimer?.cancel();
    // Formatters run inside the framework's edit handling: show the caption on the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _trimmed = true);
      _trimTimer = Timer(const Duration(seconds: 5), () {
        if (mounted) setState(() => _trimmed = false);
      });
    });
  }

  /// A direct message (person or room): long-press Send offers direct or flood for this one message.
  bool get _direct => ConvKey.kindOf(widget.convKey) != ConvKind.channel;

  /// Long-press Send on a direct message, as in the official app: direct (the normal send: your radio uses the route it
  /// has) or flood (one reset of the route, then the normal send, so your radio sends it to everyone nearby and learns a
  /// new route from the reply). Nothing else is different about the message.
  Future<void> _chooseRoute() async {
    AppHaptics.selection();
    final flood = await showAppActionSheet<bool>(
      context,
      sheetKey: const Key('send-route-sheet'),
      title: 'How should this message go?',
      message: 'The known route uses the way your radio already reaches them. Everyone nearby clears that route first, so the '
          'message goes to everyone in range and your radio learns a new way to them. It uses more airtime.',
      actions: const [
        AppAction('By the known route', false, isDefault: true, key: Key('send-normal')),
        AppAction('To everyone nearby', true, key: Key('send-flood')),
      ],
    );
    if (flood != null && mounted) _send(forceFlood: flood);
  }

  /// D4: "Share my position" is offered in a direct message with a person, when MeshTrack (which holds the privacy zones
  /// and the Exact / Approximate setting) is in this build.
  bool _canSharePosition(BuildContext context) => MeshTrackUi.of(context) != null;

  /// D4: one tap, one confirmation that says who gets it and how fine it is, then an ordinary message with the place in
  /// it. The privacy zones and the Exact / Approximate setting are applied by the MeshTrack service
  /// ([MeshTrackService.positionMessageText]); nothing is sent from inside a zone.
  Future<void> _sharePosition() async {
    final mt = MeshTrackUi.read(context);
    if (mt == null) return;
    AppHaptics.selection();
    final app = AppScope.maybeOf(context);
    final phone = app?.phoneFix?.fix;
    final r = mt.service.positionMessageText(fix: phone == null ? null : MeshTrackWiring.mtFixOf(phone));
    final text = r.text;
    if (text == null) {
      showAppToast(context, mtResultText(r.result) ?? 'Your position could not be read. Try again in a moment.');
      return;
    }
    final exact = mt.service.positionMode == MtPositionMode.exact;
    final who = widget.peerName;
    final go = await showAppActionSheet<bool>(
      context,
      sheetKey: const Key('share-position-sheet'),
      title: who == null ? 'Share my position?' : 'Share my position with $who?',
      message: '${ConvKey.kindOf(widget.convKey) == ConvKind.dm ? '' : 'Everyone here can read it. '}${exact ? 'Sends where you are now, to about ${mt.units.distance(3)}.' : 'Sends where you are now, to about ${mt.units.distance(275, approx: true)} (Approximate).'} '
          'It goes as one message; it does not keep updating. Exact or Approximate is set in Settings, under MeshTrack.',
      actions: const [AppAction('Share my position', true, isDefault: true, symbol: AppSymbols.location, key: Key('share-position-confirm'))],
    );
    if (go != true || !mounted) return;
    final res = c.send(widget.convKey, text);
    if (res.ok) {
      AppHaptics.light();
      setState(() => _error = null);
      widget.onSent?.call();
    } else {
      setState(() => _error = res.error);
    }
  }

  /// The + menu, in the official MeshCore app's order. Each item only shows when it can work here.
  Future<void> _plus({required bool showPhoto, required bool canShare}) async {
    AppHaptics.selection();
    final rid = c.radioId;
    final me = (c.selfName ?? c.service.selfName())?.trim() ?? '';
    final pick = await showAppActionSheet<_Plus>(
      context,
      sheetKey: const Key('composer-plus-sheet'),
      actions: [
        if (rid != null && me.isNotEmpty) const AppAction('My Contact Info', _Plus.me, symbol: AppSymbols.person, key: Key('composer-my-contact')),
        if (canShare) const AppAction('My Current Position', _Plus.position, symbol: AppSymbols.location, key: Key('composer-position')),
        if (rid != null) const AppAction('Share Channel', _Plus.channel, symbol: AppSymbols.numberSign, key: Key('composer-share-channel')),
        if (rid != null) const AppAction('Share Contact', _Plus.contact, symbol: AppSymbols.personBadgePlus, key: Key('composer-share-contact')),
        const AppAction('Share Location from Map', _Plus.mapSpot, symbol: AppSymbols.map, key: Key('composer-share-map')),
        if (showPhoto) const AppAction('Photo', _Plus.photo, symbol: AppSymbols.camera, key: Key('composer-photo')),
        AppAction(_chips ? 'Hide Quick Messages' : 'Quick Messages', _Plus.quick, symbol: AppSymbols.message, key: const Key('composer-quick')),
      ],
    );
    if (pick == null || !mounted) return;
    switch (pick) {
      case _Plus.quick:
        setState(() => _chips = !_chips);
      case _Plus.photo:
        await _photoTapped();
      case _Plus.position:
        await _sharePosition();
      case _Plus.me:
        _putShare(MeshLinks.encodeContact(name: me, publicKey: rid!, type: ContactType.companion));
      case _Plus.contact:
        final list = shareableContacts(c.store.contacts.list(rid!, includeBlocked: false));
        final who = await pickContactToShare(context, list);
        if (who == null || !mounted) return;
        _putShare(MeshLinks.encodeContact(name: who.name, publicKey: who.publicKey, type: who.type));
      case _Plus.channel:
        final all = [for (final ch in c.store.channels.list(rid!, includeSystem: false)) if (ch.secretRef != null) ch];
        if (all.isEmpty) {
          showAppToast(context, 'No channel to share yet.');
          return;
        }
        final ch = await pickChannelToShare(context, all);
        if (ch == null || !mounted) return;
        final secret = await c.store.channels.secretOf(ch);
        if (!mounted) return;
        if (secret == null) {
          showAppToast(context, 'The secret of ${ch.name} is not on this phone, so it cannot be shared.');
          return;
        }
        _putShare(MeshLinks.encodeChannel(name: ch.name, secret: secret, regionScope: ch.kind == ChannelKind.public ? null : ch.regionScope));
      case _Plus.mapSpot:
        final fix = AppScope.maybeOf(context)?.phoneFix?.fix;
        final spot = await pickMapSpot(context, start: fix == null ? null : LatLng(fix.lat, fix.lon));
        if (spot == null || !mounted) return;
        _putShare(mapSpotText(spot));
    }
  }

  /// Adds [text] at the end of the message when it fits in one packet; otherwise says how much is too long.
  void _putShare(String text) {
    if (!_linkFits(text)) {
      final over = _bytesToCut(text);
      final alone = utf8.encode(text).length > _max;
      showAppToast(context, alone ? 'That is too long for one message here.' : 'Shorten the message by $over characters first, then try again.');
      return;
    }
    // Not _insertLink: that also clears a photo upload, and a link added while a photo goes up must leave it alone.
    final t = _withLink(text);
    _text.value = TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
    _focus.requestFocus();
    setState(() {});
  }

  void _send({bool forceFlood = false}) {
    final res = c.send(widget.convKey, _text.text, forceFlood: forceFlood);
    if (res.ok) {
      AppHaptics.light();
      _text.clear();
      setState(() => _error = null);
      widget.onSent?.call();
      // First message sent: the right moment to explain alerts (once; never at launch).
      unawaited(offerAlertsAfterFirstAction(context));
    } else {
      setState(() => _error = res.error);
    }
  }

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

  // ---------- photos ----------

  int get _max => c.service.maxTextBytes(widget.convKey);

  String _withLink(String url) {
    final t = _text.text.trimRight();
    return t.isEmpty ? url : '$t $url';
  }

  bool _linkFits(String url) => utf8.encode(_withLink(url).trim()).length <= _max;

  /// Bytes to cut from the text before [url] fits.
  int _bytesToCut(String url) => utf8.encode(_withLink(url).trim()).length - _max;

  void _insertLink(String url) {
    final t = _withLink(url);
    _job = null;
    _text.value = TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
  }

  /// Private (end-to-end encrypted) or plain link for this conversation (lib/chat/photo_kind.dart): decided by the
  /// conversation, never by the person.
  bool get _privatePhoto => c.service.photoKind(widget.convKey) == PhotoKind.private;

  Future<void> _photoTapped() async {
    final p = widget.photos;
    if (p == null) return;
    AppHaptics.selection();
    final private = _privatePhoto;
    if (p.buttonFor(private ? PhotoKind.private : PhotoKind.plain) == PhotoButton.hidden) return;
    if (p.button == PhotoButton.needsKey) {
      await showPhotoNeedsKey(context);
      return;
    }
    if (_job != null && _job!.stage == _PhotoStage.uploading) return;
    final src = await showAppActionSheet<PhotoPickSource>(
      context,
      sheetKey: const Key('photo-source-sheet'),
      title: 'Send a photo',
      message: private
          ? 'Location is removed and the photo is encrypted on this phone. Only people who get the message can open it. '
              'Deleted after 30 days.'
          : 'Location is removed on this phone. The photo is stored on the MeshSonar server and the message carries a link to it.',
      actions: const [
        AppAction('Take Photo', PhotoPickSource.camera, symbol: AppSymbols.camera, key: Key('photo-camera')),
        AppAction('Choose from Library', PhotoPickSource.library, symbol: AppSymbols.photo, key: Key('photo-library')),
      ],
    );
    if (src == null || !mounted) return;
    PreparedPhoto? photo, thumb;
    setState(() => _job = _PhotoJob(_PhotoStage.preparing));
    try {
      photo = await p.picker.pick(src, maxEdgePx: p.config.maxEdgePx);
    } on PhotoPrepareException catch (e) {
      if (mounted) setState(() => _job = _PhotoJob(_PhotoStage.failed, error: e.message));
      return;
    } catch (_) {
      if (mounted) setState(() => _job = _PhotoJob(_PhotoStage.failed, error: 'Could not read that photo.'));
      return;
    }
    if (!mounted) return;
    if (photo == null) {
      setState(() => _job = null);
      return;
    }
    if (private) {
      try {
        thumb = await p.picker.thumbnail(photo);
      } on PhotoPrepareException catch (e) {
        if (mounted) setState(() => _job = _PhotoJob(_PhotoStage.failed, photo: photo, error: e.message, retryable: false));
        return;
      } catch (_) {
        if (mounted) setState(() => _job = _PhotoJob(_PhotoStage.failed, photo: photo, error: 'Could not read that photo.', retryable: false));
        return;
      }
    }
    await _upload(photo, thumb: thumb);
  }

  /// [thumb] is set for a private conversation: the photo then goes up encrypted and the link carries the key; a private
  /// conversation never gets a plain link.
  Future<void> _upload(PreparedPhoto photo, {PreparedPhoto? thumb}) async {
    final p = widget.photos;
    if (p == null) return;
    final private = _privatePhoto;
    final job = _PhotoJob(_PhotoStage.uploading, photo: photo, thumb: thumb);
    setState(() => _job = job);
    void progress(int sent, int total) {
      if (!mounted || !identical(_job, job)) return;
      setState(() => job.progress = total <= 0 ? 0 : sent / total);
    }

    try {
      final PhotoUploadResult r;
      if (private) {
        final t = thumb ?? await p.picker.thumbnail(photo);
        job.thumb = t;
        r = await p.uploadPrivate(photo, t, cancel: job.cancel, onProgress: progress);
      } else {
        r = await p.upload(photo.bytes, cancel: job.cancel, onProgress: progress);
      }
      if (!mounted || !identical(_job, job)) return;
      if (_linkFits(r.url)) {
        _insertLink(r.url);
        AppHaptics.light();
      } else {
        AppHaptics.warning();
        setState(() => _job = _PhotoJob(_PhotoStage.waitingForRoom, photo: photo, result: r));
      }
    } on PhotoPrepareException catch (e) {
      if (!mounted || !identical(_job, job)) return;
      setState(() => _job = _PhotoJob(_PhotoStage.failed, photo: photo, thumb: job.thumb, error: e.message, retryable: false));
    } on PhotoError catch (e) {
      if (!mounted || !identical(_job, job)) return;
      setState(() => _job = e.kind == PhotoErrorKind.cancelled ? null : _PhotoJob(_PhotoStage.failed, photo: photo, thumb: job.thumb, error: e.message, retryable: e.kind != PhotoErrorKind.tooLarge && e.kind != PhotoErrorKind.notImage));
    } catch (_) {
      if (!mounted || !identical(_job, job)) return;
      setState(() => _job = _PhotoJob(_PhotoStage.failed, photo: photo, error: const PhotoError(PhotoErrorKind.server).message));
    }
  }

  void _dropPhoto() {
    _job?.cancel.cancel();
    setState(() => _job = null);
  }

  Widget _photoStrip(AppColors colors) {
    final j = _job!;
    final bytes = j.photo?.bytes;
    final String text;
    Color tone = colors.textMuted;
    switch (j.stage) {
      case _PhotoStage.preparing:
        text = 'Preparing photo';
      case _PhotoStage.uploading:
        // progress counts bytes the network took; at 1 the body is out and the server's answer is awaited.
        text = j.progress >= 1 ? 'Processing…' : 'Uploading photo ${(j.progress * 100).round()}%';
      case _PhotoStage.waitingForRoom:
        final n = _bytesToCut(j.result!.url);
        text = 'Photo ready. Shorten your message by $n ${n == 1 ? 'byte' : 'bytes'} to add it.';
        tone = colors.warning;
      case _PhotoStage.failed:
        text = j.error ?? 'Could not send the photo.';
        tone = colors.danger;
    }
    Widget btn(Key key, String label, VoidCallback onTap) => CupertinoButton(
          key: key,
          padding: const EdgeInsets.symmetric(horizontal: Gap.s),
          minimumSize: Size.square(Hit.of(context)),
          onPressed: onTap,
          child: Text(label, style: AppType.footnote.copyWith(color: colors.accent, fontWeight: FontWeight.w600)),
        );
    return Padding(
      key: const Key('composer-photo-strip'),
      padding: const EdgeInsets.only(left: Gap.s, bottom: Gap.xs),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            width: 40,
            height: 40,
            child: bytes == null
                ? ColoredBox(color: colors.surfaceHigh, child: const Center(child: CupertinoActivityIndicator()))
                : Image.memory(bytes, fit: BoxFit.cover, cacheWidth: 120, gaplessPlayback: true),
          ),
        ),
        const SizedBox(width: Gap.s),
        Expanded(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(text, key: const Key('composer-photo-status'), style: AppType.footnote.copyWith(color: tone)),
            if (j.stage == _PhotoStage.uploading)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Container(
                  key: const Key('composer-photo-progress'),
                  height: 3,
                  decoration: BoxDecoration(color: colors.outline.withValues(alpha: 0.3), borderRadius: BorderRadius.circular(2)),
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: j.progress.clamp(0.0, 1.0),
                    child: Container(decoration: BoxDecoration(color: colors.accent, borderRadius: BorderRadius.circular(2))),
                  ),
                ),
              ),
          ]),
        ),
        if (j.stage == _PhotoStage.uploading) btn(const Key('composer-photo-cancel'), 'Cancel', _dropPhoto),
        if (j.stage == _PhotoStage.failed && j.retryable && j.photo != null) btn(const Key('composer-photo-retry'), 'Retry', () => _upload(j.photo!, thumb: j.thumb)),
        if (j.stage == _PhotoStage.failed || j.stage == _PhotoStage.waitingForRoom) btn(const Key('composer-photo-remove'), 'Remove', _dropPhoto),
      ]),
    );
  }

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

  Future<void> _editReplies() async {
    await showQuickRepliesSheet(context, store: c.store);
    if (mounted) setState(() => _replies = loadQuickReplies(c.store));
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final max = c.service.maxTextBytes(widget.convKey);
    final b = ByteBudget.of(_text.text, max);
    final offAir = widget.onChannelInfoWhenOffRadio != null;
    final canSend = c.hasRadioIdentity && !offAir && b.used > 0 && !b.over;
    final showPhoto = !offAir && (widget.photos?.buttonFor(_privatePhoto ? PhotoKind.private : PhotoKind.plain) ?? PhotoButton.hidden) != PhotoButton.hidden;
    final mention = _mentionQuery;
    final mentionHits = mention == null ? const <String>[] : [for (final n in widget.mentionNames) if (n.toLowerCase().startsWith(mention.toLowerCase())) n].take(8).toList();

    // The strip slot: mention names while typing "@", else the quick replies when switched on. One line, 44 pt chips.
    // D4: "Share my position" is a round button beside the field; at the largest text sizes, where the row has no room for
    // another button, it is the first chip of the quick replies instead.
    final canShare = !offAir && _canSharePosition(context);
    final roomy = MediaQuery.textScalerOf(context).scale(17) <= 17 * 1.5;
    Widget? strip;
    if (mention != null && mentionHits.isNotEmpty) {
      strip = _Strip(key: const Key('mention-strip'), children: [
        for (final n in mentionHits) _Chip(key: Key('mention-$n'), label: n, onTap: () => _pickMention(n)),
      ]);
    } else if (_chips) {
      strip = _Strip(key: const Key('quick-strip'), children: [
        for (final r in _replies) _Chip(key: Key('quick-$r'), label: r, onTap: () => _insert(r)),
        _Chip(key: const Key('quick-edit'), label: 'Edit', muted: true, onTap: _editReplies),
      ]);
    }

    // C-U6: the note says when the radio is being reconnected, and otherwise has a Connect button (before, the only way
    // to connect from a thread was to leave it).
    final app = AppScope.maybeOf(context);
    final trying = !c.radioConnected && (widget.connecting ?? ((app?.connecting ?? false) || (app?.reconnecting ?? false)));
    final offline = !offAir && !c.radioConnected;
    final note = offAir
        ? 'This channel is not on your radio.'
        : (trying
            ? 'Reconnecting to your radio…'
            : (!c.hasRadioIdentity
                ? 'Connect your radio once to start chatting.'
                // At the largest text sizes the short wording keeps the composer from filling the screen (as the Chat tab's
                // banner does); the Connect button beside it says the rest.
                : (!c.radioConnected ? (roomy ? 'Radio not connected. Sends when it connects.' : 'Radio not connected.') : null)));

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
              if (_trimmed)
                Padding(
                  padding: const EdgeInsets.only(left: Gap.m, bottom: Gap.xs),
                  child: Text('Too long for one message: the end was cut off', key: const Key('composer-trimmed'), style: AppType.footnote.copyWith(color: colors.warning)),
                ),
              ?strip,
              if (_job != null) _photoStrip(colors),
              if (note != null)
                Padding(
                  padding: const EdgeInsets.only(left: Gap.m, bottom: Gap.xs),
                  // A Wrap, not a Row: at the largest text sizes the button moves under the note instead of squeezing it
                  // into a one-word-wide column that filled the screen (SE, AX5).
                  child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
                    Text(note, key: const Key('composer-offline'), style: AppType.footnote.copyWith(color: colors.textMuted)),
                    if (offAir)
                      CupertinoButton(
                        key: const Key('composer-channel-info'),
                        padding: const EdgeInsets.symmetric(horizontal: Gap.s),
                        minimumSize: Size.square(Hit.of(context)),
                        onPressed: widget.onChannelInfoWhenOffRadio,
                        child: Text('Put it back', style: AppType.footnote.copyWith(color: colors.accent, fontWeight: FontWeight.w600)),
                      ),
                    if (offline && !trying)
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
                  const SingleActivator(LogicalKeyboardKey.enter, meta: true): () => canSend ? _send() : null,
                  // "Return sends" (More > Chat): a plain Return from a hardware keyboard sends; Shift-Return stays a new line.
                  if (loadReturnSends(c.store)) const SingleActivator(LogicalKeyboardKey.enter): () => canSend ? _send() : null,
                },
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    _RoundButton(
                      key: const Key('composer-plus'),
                      symbol: AppSymbols.plus,
                      label: 'Add to message',
                      selected: _chips,
                      onTap: () => _plus(showPhoto: showPhoto, canShare: canShare),
                    ),
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(color: colors.surfaceHigh, borderRadius: BorderRadius.circular(22)),
                        constraints: BoxConstraints(minHeight: Hit.of(context)),
                        child: CupertinoTextField(
                          key: const Key('composer-field'),
                          controller: _text,
                          focusNode: _focus,
                          minLines: 1,
                          maxLines: 5,
                          enabled: !offAir,
                          placeholder: widget.hint,
                          placeholderStyle: AppType.body.copyWith(color: colors.textMuted),
                          style: AppType.body.copyWith(color: colors.textPrimary),
                          cursorColor: colors.accent,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                          decoration: null,
                          textCapitalization: TextCapitalization.sentences,
                          keyboardType: TextInputType.multiline,
                          inputFormatters: [ByteLimitFormatter(maxBytes: () => c.service.maxTextBytes(widget.convKey), onTrimmed: _onTrimmed)],
                        ),
                      ),
                    ),
                    _SendButton(budget: b, enabled: canSend, offline: !c.radioConnected, onTap: _send, onLongPress: _direct ? _chooseRoute : null),
                  ],
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(left: Gap.m, top: 2),
                  child: Text(_error!, key: const Key('composer-error'), style: AppType.footnote.copyWith(color: colors.danger)),
                ),
            ],
          ),
        ),
      ),
    );

    if (Blur.opaque(context)) return bar;
    return ClipRect(child: BackdropFilter(filter: ImageFilter.blur(sigmaX: Blur.sigma, sigmaY: Blur.sigma), child: bar));
  }
}

enum _Plus { quick, photo, position, me, contact, channel, mapSpot }

enum _PhotoStage { preparing, uploading, waitingForRoom, failed }

/// The photo being sent from this composer: what it is doing and what the person can do about it.
class _PhotoJob {
  final _PhotoStage stage;
  final PreparedPhoto? photo;

  /// The small copy of a private photo, kept so a retry does not redo it.
  PreparedPhoto? thumb;
  final PhotoUploadResult? result;
  final String? error;
  final bool retryable;
  final PhotoCancel cancel = PhotoCancel();
  double progress = 0;
  _PhotoJob(this.stage, {this.photo, this.thumb, this.result, this.error, this.retryable = true});
}

class _Strip extends StatelessWidget {
  final List<Widget> children;
  const _Strip({super.key, required this.children});
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: Hit.of(context),
      child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: Gap.xs), children: children),
    );
  }
}

class _Chip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final bool muted;
  const _Chip({super.key, required this.label, required this.onTap, this.muted = false});
  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(right: Gap.s),
      child: Center(
        child: CupertinoButton(
          padding: EdgeInsets.zero,
          minimumSize: Size.square(Hit.of(context)),
          onPressed: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(color: c.surfaceHigh, borderRadius: BorderRadius.circular(Corners.chip + 4)),
            child: Text(label, style: AppType.subhead.copyWith(color: muted ? c.textMuted : c.textPrimary)),
          ),
        ),
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  final AppSymbol symbol;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _RoundButton({super.key, required this.symbol, required this.label, required this.onTap, this.selected = false});
  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Semantics(
      button: true,
      label: label,
      selected: selected,
      excludeSemantics: true,
      onTap: onTap,
      child: CupertinoButton(
        padding: EdgeInsets.zero,
        minimumSize: Size.square(Hit.of(context)),
        onPressed: onTap,
        child: AppSymbolIcon(symbol, size: 24, color: selected ? c.accent : c.textMuted),
      ),
    );
  }
}

/// 32 pt send button inside a 44 pt target. The ring around it fills with the bytes used; at 20 or fewer left the number
/// replaces the arrow (tabular, 11 pt floor); orange at 10 or fewer, red at 0.
class _SendButton extends StatelessWidget {
  final ByteBudget budget;
  final bool enabled;
  final bool offline;
  final VoidCallback onTap;

  /// Direct messages only: choose direct or flood (CR2).
  final VoidCallback? onLongPress;
  const _SendButton({required this.budget, required this.enabled, required this.offline, required this.onTap, this.onLongPress});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final level = budget.level;
    final ringColor = switch (level) {
      BudgetLevel.full => c.danger,
      BudgetLevel.warning => c.warning,
      _ => c.accent,
    };
    final fill = enabled ? c.accent : c.surfaceHigh;
    final ink = enabled ? c.onAccent : c.textMuted;
    final Widget inner = budget.showNumber
        ? Text('${budget.left < 0 ? 0 : budget.left}', key: const Key('composer-left'), style: AppType.num(12, weight: FontWeight.w700).copyWith(color: ink))
        : AppSymbolIcon(offline ? AppSymbols.clock : AppSymbols.arrowUpCircleFill, size: 18, color: ink, scaleWithText: false);
    final label = budget.full ? 'Send. No room left' : (budget.showNumber ? 'Send. Room for ${budget.left} more' : (offline ? 'Send when the radio connects' : 'Send'));
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      onTap: enabled ? onTap : null,
      child: GestureDetector(
        key: const Key('composer-send'),
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? onTap : null,
        onLongPress: enabled ? onLongPress : null,
        child: SizedBox(
          width: Hit.of(context),
          height: Hit.of(context),
          child: Center(
            child: CustomPaint(
              painter: _RingPainter(fraction: budget.showRing ? budget.fraction : 0, color: ringColor, track: c.outline.withValues(alpha: 0.25)),
              child: Container(
                key: const Key('composer-ring'),
                width: 36,
                height: 36,
                alignment: Alignment.center,
                child: Container(width: 30, height: 30, decoration: BoxDecoration(color: fill, shape: BoxShape.circle), alignment: Alignment.center, child: inner),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double fraction;
  final Color color, track;
  _RingPainter({required this.fraction, required this.color, required this.track});

  @override
  void paint(Canvas canvas, Size size) {
    if (fraction <= 0) return;
    final rect = Offset.zero & size;
    final r = rect.deflate(1.5);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(r, 0, math.pi * 2, false, p..color = track);
    canvas.drawArc(r, -math.pi / 2, math.pi * 2 * fraction, false, p..color = color);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.fraction != fraction || old.color != color || old.track != track;
}
