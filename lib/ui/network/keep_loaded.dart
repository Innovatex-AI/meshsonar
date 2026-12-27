// A page that loads once and is pulled to refresh. The first load shows the page's own loading and error views; a later
// refresh leaves what is on screen alone until the new copy is here, and one that fails says so in a toast instead of
// replacing a good page with an error.
import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/widgets.dart';

import '../../core/v1/v1_client.dart' show V1Error;
import '../design/app_surfaces.dart' show showAppToast;

mixin KeepLoaded<W extends StatefulWidget, T> on State<W> {
  Future<T> fetchPage();

  T? _kept;

  /// When what is shown was read, for the page's UpdatedLine.
  DateTime? loadedAt;
  int _gen = 0;

  /// What the page's FutureBuilder reads.
  late Future<T> page = _first();

  Future<T> _first() async {
    final gen = _gen;
    final v = await fetchPage();
    if (gen == _gen) {
      _kept = v;
      loadedAt = DateTime.now();
    }
    return v;
  }

  /// Forgets what is shown and loads again (another region, another node).
  void restart() {
    _gen++;
    _kept = null;
    page = _first();
  }

  /// [quiet]: a failure is not shown (nobody asked for this refresh).
  Future<void> reload({bool quiet = false}) async {
    if (_kept == null) {
      final f = _first();
      setState(() {
        page = f;
      });
      try {
        await f;
      } catch (_) {
        // the page shows it
      }
      return;
    }
    final gen = _gen;
    try {
      final v = await fetchPage();
      if (!mounted || gen != _gen) return;
      setState(() {
        _kept = v;
        loadedAt = DateTime.now();
        page = SynchronousFuture(v);
      });
    } catch (e) {
      if (mounted && gen == _gen && !quiet) showAppToast(context, refreshFailedText(e));
    }
  }
}

/// A failed refresh in one line: "Could not refresh. No connection to the server."
String refreshFailedText(Object? e) => e is V1Error ? 'Could not refresh. ${e.message}' : 'Could not refresh. Try again in a moment.';
