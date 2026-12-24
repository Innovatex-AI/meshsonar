// Opens a web page in the system browser (url_launcher).
import 'package:geolocator/geolocator.dart' show Geolocator;
import 'package:url_launcher/url_launcher.dart';

/// True if a browser took the link.
Future<bool> openExternalUrl(Uri url) async {
  try {
    return await launchUrl(url, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}

/// Shows a web page in a browser page over the app. For our own site's links: handed to the system they would open this app
/// again.
Future<bool> openInAppBrowser(Uri url) async {
  try {
    return await launchUrl(url, mode: LaunchMode.inAppBrowserView);
  } catch (_) {
    return false;
  }
}

/// Opens this app's page in the phone's Settings app (where Bluetooth and Location permission are switched back on).
Future<bool> openAppSettingsPage() async {
  try {
    return await Geolocator.openAppSettings();
  } catch (_) {
    return false;
  }
}
