// Link previews in a thread (messaging plan r2, D11 and 4.8; MeshCore One "Link Content", re-implemented).
//
//   * Off by default (Settings > Messages > Show link previews). Off: nothing is fetched; links are plain links.
//   * On, and on for this kind of chat (direct messages / channels, both on by default once previews are on): the first
//     link of a message is fetched when its bubble comes on screen. On but off for this kind: a "Tap to load preview" pill;
//     tapping fetches that one link.
//   * Never in rooms; never for MeshSonar's own photo links (they are plain links).
//   * The card sits under the bubble on the same side: the picture (its own shape, or 16:9, 100 to 250 pt high), the title
//     in bold (2 lines), the domain (1 line); radius 12. Tap opens the browser; long-press opens the message sheet.
//   * Loading: a quiet placeholder of the same shape. Failure: nothing; the link stays in the text; not tried again until
//     the next app start.
//   * Storage: one saved preview per link in the chat database (title and the picture, downscaled), shared by every message
//     with that link.
// The fetch rules (https only, private addresses refused, limits) are in lib/core/link_preview_fetch.dart.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';

import '../../chat/models.dart';
import '../../chat/quick_replies.dart';
import '../../chat/store.dart';
import '../../core/link_preview_fetch.dart';
import '../design/app_symbols.dart';
import '../design/app_type.dart';
import '../design/tokens.dart';
import 'message_format.dart';

/// The words under the switch in Settings > Messages.
const String linkPreviewPrivacyText =
    'Previews are fetched over your phone\'s internet, not the mesh. The site sees your IP address. Uses mobile data.';

/// Widest a saved picture is kept, in pixels.
const int linkPreviewImageMaxPx = 600;

enum PreviewStage { tapToLoad, loading, ready }

class LinkPreviewData {
  final String url;
  final String finalUrl;
  final String title;
  final Uint8List? image;
  final int? imageW, imageH;
  const LinkPreviewData({required this.url, required this.finalUrl, required this.title, this.image, this.imageW, this.imageH});

  String get domain {
    final h = Uri.tryParse(finalUrl)?.host ?? Uri.tryParse(url)?.host ?? '';
    return h.startsWith('www.') ? h.substring(4) : h;
  }
}

/// What a bubble shows under it.
class PreviewSlot {
  final String url;
  final PreviewStage stage;
  final LinkPreviewData? data;
  const PreviewSlot(this.url, this.stage, [this.data]);
  String get signature => '${stage.name}|$url|${data?.title.length ?? 0}|${data?.image?.length ?? 0}';
}

/// The first link of [text] a preview may be made for (not a mention, not a MeshSonar photo link, not meshcore://).
String? firstPreviewLink(String text) {
  for (final p in splitMessage(text)) {
    if (p.kind == PartKind.url && previewableUri(p.text) != null) return p.text;
  }
  return null;
}

/// Downscales [bytes] to at most [linkPreviewImageMaxPx] wide and encodes it as PNG. Null when it is not a picture.
Future<({Uint8List bytes, int w, int h})?> downscalePreviewImage(Uint8List bytes) async {
  try {
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: null);
    final frame = await codec.getNextFrame();
    var img = frame.image;
    if (img.width > linkPreviewImageMaxPx) {
      final scaled = await ui.instantiateImageCodec(bytes, targetWidth: linkPreviewImageMaxPx);
      img.dispose();
      img = (await scaled.getNextFrame()).image;
    }
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    final w = img.width, h = img.height;
    img.dispose();
    if (data == null) return null;
    return (bytes: data.buffer.asUint8List(), w: w, h: h);
  } catch (_) {
    return null;
  }
}

class LinkPreviews extends ChangeNotifier {
  LinkPreviews();
  static final LinkPreviews instance = LinkPreviews();

  /// Tests give a fetcher over a fake client.
  LinkPreviewFetcher fetcher = LinkPreviewFetcher();

  /// Tests skip the picture step (no engine image codec in plain unit tests).
  Future<({Uint8List bytes, int w, int h})?> Function(Uint8List) shrink = downscalePreviewImage;

  final Map<String, LinkPreviewData> _ready = {};
  final Set<String> _loading = {};
  final Set<String> _failed = {};
  final Set<String> _asked = {};

  /// Requests made (tests assert nothing is fetched while previews are off).
  @visibleForTesting
  int requests = 0;

  @visibleForTesting
  void reset() {
    _ready.clear();
    _loading.clear();
    _failed.clear();
    _asked.clear();
    requests = 0;
    fetcher = LinkPreviewFetcher();
    shrink = downscalePreviewImage;
  }

  /// What [m]'s bubble shows under it, or null for nothing. Starts the fetch when previews are on for this chat.
  PreviewSlot? forMessage(ChatMessage m, {required ChatStore store}) {
    if (m.convKind == ConvKind.room) return null;
    if (!loadChatPref(store, ChatPref.linkPreviews)) return null;
    final url = firstPreviewLink(m.text);
    if (url == null) return null;
    if (_failed.contains(url)) return null;
    final ready = _ready[url] ?? _load(store, url);
    if (ready != null) return PreviewSlot(url, PreviewStage.ready, ready);
    if (_loading.contains(url)) return PreviewSlot(url, PreviewStage.loading);
    final auto = loadChatPref(store, m.convKind == ConvKind.dm ? ChatPref.linkPreviewsDm : ChatPref.linkPreviewsChannels);
    if (!auto && !_asked.contains(url)) return PreviewSlot(url, PreviewStage.tapToLoad);
    _start(store, url);
    return PreviewSlot(url, PreviewStage.loading);
  }

  /// "Tap to load preview".
  void tapToLoad(ChatStore store, String url) {
    _asked.add(url);
    _failed.remove(url);
    _start(store, url);
    notifyListeners();
  }

  LinkPreviewData? _load(ChatStore store, String url) {
    try {
      final r = store.db.raw.select('SELECT * FROM link_previews WHERE url = ?', [url]);
      if (r.isEmpty) return null;
      final row = r.first;
      final d = LinkPreviewData(
        url: url,
        finalUrl: row['final_url'] as String,
        title: row['title'] as String,
        image: row['image'] as Uint8List?,
        imageW: row['image_w'] as int?,
        imageH: row['image_h'] as int?,
      );
      _ready[url] = d;
      return d;
    } catch (_) {
      return null;
    }
  }

  void _start(ChatStore store, String url) {
    if (_loading.contains(url) || _ready.containsKey(url)) return;
    _loading.add(url);
    requests++;
    unawaited(_fetch(store, url));
  }

  Future<void> _fetch(ChatStore store, String url) async {
    try {
      final f = await fetcher.fetch(url);
      ({Uint8List bytes, int w, int h})? pic;
      if (f.image != null) pic = await shrink(f.image!);
      final d = LinkPreviewData(url: url, finalUrl: f.url.toString(), title: f.title, image: pic?.bytes, imageW: pic?.w, imageH: pic?.h);
      _ready[url] = d;
      try {
        if (!store.db.isClosed) {
          store.db.raw.execute('INSERT OR REPLACE INTO link_previews(url, final_url, title, image, image_w, image_h, fetched_ms) VALUES (?,?,?,?,?,?,?)',
              [url, d.finalUrl, d.title, d.image, d.imageW, d.imageH, DateTime.now().millisecondsSinceEpoch]);
        }
      } catch (_) {}
    } catch (_) {
      _failed.add(url); // not tried again until the next app start (or a tap)
    } finally {
      _loading.remove(url);
      notifyListeners();
    }
  }
}

/// The card, the loading placeholder or the tap-to-load pill under a bubble.
class LinkPreviewView extends StatelessWidget {
  final PreviewSlot preview;
  final bool mine;
  final void Function(String url) onOpen;
  final VoidCallback onLongPress;

  /// Tap to load: null = [LinkPreviews.instance] with the open chat store.
  final VoidCallback? onLoad;
  const LinkPreviewView({super.key, required this.preview, required this.mine, required this.onOpen, required this.onLongPress, this.onLoad});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    switch (preview.stage) {
      case PreviewStage.tapToLoad:
        return Semantics(
          button: true,
          label: 'Load the preview of ${preview.url}',
          excludeSemantics: true,
          child: GestureDetector(
            key: const Key('link-tap-to-load'),
            behavior: HitTestBehavior.opaque,
            onTap: onLoad,
            child: Container(
              constraints: BoxConstraints(minHeight: Hit.of(context)),
              alignment: Alignment.center,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(color: c.surfaceHigh, borderRadius: BorderRadius.circular(14), border: Border.all(color: c.outline.withValues(alpha: 0.5), width: 0.5)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  AppSymbolIcon(AppSymbols.globe, size: 14, color: c.textMuted, scaleWithText: false),
                  const SizedBox(width: 6),
                  Text('Tap to load preview', style: AppType.footnote.copyWith(color: c.textMuted)),
                ]),
              ),
            ),
          ),
        );
      case PreviewStage.loading:
        return ExcludeSemantics(
          child: Container(
            key: const Key('link-loading'),
            width: 260,
            height: 72,
            decoration: BoxDecoration(color: c.surfaceHigh.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(12)),
          ),
        );
      case PreviewStage.ready:
        final d = preview.data!;
        final img = d.image;
        double? picH;
        if (img != null) {
          final ratio = (d.imageW != null && d.imageH != null && d.imageW! > 0) ? d.imageH! / d.imageW! : 9 / 16;
          picH = (260 * ratio).clamp(100.0, 250.0);
        }
        return Semantics(
          link: true,
          label: '${d.title}, ${d.domain}',
          excludeSemantics: true,
          onTap: () => onOpen(d.url),
          child: GestureDetector(
            key: Key('link-card-${d.url}'),
            behavior: HitTestBehavior.opaque,
            onTap: () => onOpen(d.url),
            onLongPress: onLongPress,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Container(
                width: 260,
                color: c.surfaceHigh,
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (img != null) SizedBox(height: picH, child: Image.memory(img, fit: BoxFit.cover, gaplessPlayback: true)),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(d.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.subhead.copyWith(color: c.textPrimary, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(d.domain, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.footnote.copyWith(color: c.textMuted)),
                    ]),
                  ),
                ]),
              ),
            ),
          ),
        );
    }
  }
}
