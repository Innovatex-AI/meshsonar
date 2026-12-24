// Android only: whether the phone may put MeshSonar to sleep in the background and drop the radio (battery optimization).
// Native side: "backgroundLimit" and "openBatterySettings" on channel app.meshsonar/alerts (MainActivity.kt). iPhone has no
// such setting, so there [limited] is always false.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Where the limit is lifted on this phone.
enum BackgroundLimitPage {
  /// Android 12 and newer: the app's own settings page, Battery, Unrestricted.
  app,

  /// Older Android: the list of apps in the battery optimization settings.
  list,
}

class BackgroundLimits extends ChangeNotifier {
  static const _channel = MethodChannel('app.meshsonar/alerts');
  BackgroundLimitPage? _page;

  /// Android limits the app in the background. False until known, and always on iPhone.
  bool get limited => _page != null;
  BackgroundLimitPage? get page => _page;

  static bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Asks the phone again (at start, and on coming back from its settings).
  Future<void> refresh() async {
    BackgroundLimitPage? p;
    if (_android) {
      try {
        p = switch (await _channel.invokeMethod<String>('backgroundLimit')) {
          'app' => BackgroundLimitPage.app,
          'list' => BackgroundLimitPage.list,
          _ => null,
        };
      } catch (_) {}
    }
    if (p == _page) return;
    _page = p;
    notifyListeners();
  }

  /// False when the phone has no such page.
  Future<bool> openSettings() async {
    if (!_android) return false;
    try {
      return await _channel.invokeMethod<bool>('openBatterySettings') ?? false;
    } catch (_) {
      return false;
    }
  }
}
