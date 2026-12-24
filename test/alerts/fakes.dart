import 'package:meshsonar/platform/local_notifications.dart';

class FakeLocalNotifications implements LocalNotifications {
  NotificationPermission state;

  /// What the system prompt answers.
  NotificationPermission promptResult;
  final shown = <AlertNotification>[];
  final cancelled = <int>[];
  final badges = <int>[];
  int requests = 0;
  int initCalls = 0;
  bool settingsOpened = false;
  String? launch;
  String? launchReply;
  void Function(String payload)? onTap;
  void Function(String payload, String text)? onReply;
  void Function(String payload)? onRetry;
  void Function(String payload)? onMarkRead;

  FakeLocalNotifications({this.state = NotificationPermission.notDetermined, this.promptResult = NotificationPermission.granted});

  @override
  Future<void> init({required void Function(String payload) onTap, void Function(String payload, String text)? onReply, void Function(String payload)? onRetry, void Function(String payload)? onMarkRead}) async {
    initCalls++;
    this.onTap = onTap;
    this.onReply = onReply;
    this.onRetry = onRetry;
    this.onMarkRead = onMarkRead;
  }

  @override
  Future<({String payload, String? reply})?> launchDetails() async => launch == null ? null : (payload: launch!, reply: launchReply);

  /// Like the real plugin on iOS: it reports granted or "not determined", never "denied".
  @override
  Future<NotificationPermission> permission() async => state == NotificationPermission.granted ? state : (state == NotificationPermission.restricted ? state : NotificationPermission.notDetermined);

  @override
  Future<NotificationPermission> requestPermission() async {
    requests++;
    state = promptResult;
    return promptResult;
  }

  @override
  Future<void> show(AlertNotification n) async => shown.add(n);

  @override
  Future<void> cancelConversation(int id) async => cancelled.add(id);

  @override
  Future<void> cancelAll() async => shown.clear();

  @override
  Future<void> setBadge(int count) async => badges.add(count);

  @override
  Future<bool> openSystemSettings() async => settingsOpened = true;
}
