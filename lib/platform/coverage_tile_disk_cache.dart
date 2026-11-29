// The disk cache for coverage v2 tile bytes (core/coverage_v2.dart CoverageTileStore.disk): one file per tile in the app's
// cache folder (`<cache>/coverage_tiles/<key>.mvt`), keyed by server, layer, preset, version token and z/x/y, so a tile is
// fetched again only when its layer's version token changes (or the files are pruned). An empty file is a tile the server
// had nothing for (204). Size-capped at [FileCoverageTileCache.maxBytes] (100 MB): over it, the least recently used files go
// (a read touches the file) until [FileCoverageTileCache.pruneTo] of the cap is left. Everything is dart:io's async API, off
// the UI thread; every failure is a miss (the store then asks the network). The OS may also empty the folder (it is a cache).
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/coverage_v2.dart' show CoverageTileByteCache;

class FileCoverageTileCache implements CoverageTileByteCache {
  /// The folder under the app's cache directory.
  static const String folderName = 'coverage_tiles';

  /// The default cap: 100 MB (a z13 predicted tile is ~55 KB; a whole region at every zoom is a few thousand tiles).
  static const int defaultMaxBytes = 100 * 1024 * 1024;

  final Future<Directory> Function() _root;
  final int maxBytes;

  /// After a prune the files take at most this share of [maxBytes] (room for a while before the next prune).
  final double pruneTo;

  FileCoverageTileCache({Future<Directory> Function()? root, this.maxBytes = defaultMaxBytes, this.pruneTo = 0.8})
    : _root = root ?? getApplicationCacheDirectory;

  static FileCoverageTileCache? _shared;

  /// The app's one cache.
  static FileCoverageTileCache get shared => _shared ??= FileCoverageTileCache();

  Future<Directory>? _dir;
  Future<Directory> _folder() => _dir ??= () async {
    final d = Directory(p.join((await _root()).path, folderName));
    await d.create(recursive: true);
    return d;
  }();

  /// Bytes in the folder (counted once on the first write, then kept up to date).
  int? _size;
  Future<void>? _pruning;
  int _tmp = 0;

  /// Bytes the cache holds now, as far as it knows (tests).
  @visibleForTesting
  int? get debugSize => _size;

  static String _safe(String key) => key.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '-');
  File _file(Directory d, String key) => File(p.join(d.path, '${_safe(key)}.mvt'));

  @override
  Future<Uint8List?> read(String key) async {
    try {
      final f = _file(await _folder(), key);
      final bytes = await f.readAsBytes();
      // Recently used: kept by the next prune.
      unawaited(f.setLastModified(DateTime.now()).then((_) {}, onError: (Object _) {}));
      return bytes;
    } catch (_) {
      return null; // not saved, or unreadable
    }
  }

  @override
  Future<void> write(String key, Uint8List bytes) async {
    try {
      final d = await _folder();
      _size ??= await _count(d);
      final f = _file(d, key);
      // Written beside it, then renamed: a reader never sees half a tile.
      final tmp = File('${f.path}.${_tmp++}.tmp');
      await tmp.writeAsBytes(bytes, flush: false);
      await tmp.rename(f.path);
      _size = _size! + bytes.length;
      if (_size! > maxBytes) await (_pruning ??= _prune(d).whenComplete(() => _pruning = null));
    } catch (_) {
      // a full disk or a folder the OS just emptied: the tile is simply not kept
    }
  }

  Future<int> _count(Directory d) async {
    var n = 0;
    await for (final e in d.list(followLinks: false)) {
      if (e is File) {
        try {
          n += await e.length();
        } catch (_) {}
      }
    }
    return n;
  }

  /// Deletes the least recently used files until at most [pruneTo] x [maxBytes] is left (and temp files an hour old).
  Future<void> _prune(Directory d) async {
    final files = <(File, int, DateTime)>[];
    await for (final e in d.list(followLinks: false)) {
      if (e is! File) continue;
      try {
        final st = await e.stat();
        if (e.path.endsWith('.tmp')) {
          // another write's file in flight; one left over from a crash is deleted once it is an hour old
          if (DateTime.now().difference(st.modified) > const Duration(hours: 1)) await e.delete();
          continue;
        }
        files.add((e, st.size, st.modified));
      } catch (_) {}
    }
    files.sort((a, b) => a.$3.compareTo(b.$3)); // oldest first
    var total = files.fold<int>(0, (n, f) => n + f.$2);
    final target = (maxBytes * pruneTo).floor();
    for (final (f, size, _) in files) {
      if (total <= target) break;
      try {
        await f.delete();
        total -= size;
      } catch (_) {}
    }
    _size = total;
  }
}
