// Opens a web page in the system browser (url_launcher).
import 'dart:io' show Platform;

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:geolocator/geolocator.dart' show Geolocator;
import 'package:url_launcher/url_launcher.dart';

import '../core/network_request.dart' show networkApexHost;

const MethodChannel _links = MethodChannel('app.meshsonar/links');

/// The app on a Mac: the iPad app on Apple silicon, or the desktop build.
Future<bool> runsOnMac() async {
  if (Platform.isMacOS) return true;
  if (!Platform.isIOS) return false;
  try {
    return (await DeviceInfoPlugin().iosInfo).isiOSAppOnMac;
  } catch (_) {
    return false;
  }
}

/// True if a browser took the link.
Future<bool> openExternalUrl(Uri url) async {
  // Android gives our own site's links back to this app unless the browser is named (MainActivity.kt).
  if (Platform.isAndroid && (url.host == networkApexHost || url.host.endsWith('.$networkApexHost'))) {
    try {
      if (await _links.invokeMethod<bool>('openInBrowser', '$url') == true) return true;
    } catch (_) {}
  }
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
