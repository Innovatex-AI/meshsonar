// The screens Siri can open ("Open conditions in MeshSonar"): the name in the meshsonar://open/<name> link, and where it
// goes. ios/Runner/DriveIntents.swift lists the same names (MeshSonarScreen); keep the two in step.
import 'shell_controller.dart';

/// Name → an [AppTab], a [MoreItem] (its tab is chosen by ShellController.openMore), or 'radio' (the radio page).
const Map<String, Object> siriScreens = {
  'chats': AppTab.chat,
  'contacts': AppTab.contacts,
  'map': AppTab.drive,
  'tools': AppTab.tools,
  'settings': AppTab.more,
  'planner': AppTab.plan,
  'network': AppTab.network,
  'radio': 'radio',
  'radiosettings': MoreItem.radioSettings,
  'repeaters': MoreItem.repeaters,
  'conditions': MoreItem.conditions,
  'drives': MoreItem.drives,
  'trace': MoreItem.trace,
  'discover': MoreItem.discover,
  'adverts': MoreItem.adverts,
  'rxlog': MoreItem.rxLog,
  'noisefloor': MoreItem.noiseFloor,
  'telemetry': MoreItem.telemetry,
  'observers': MoreItem.observers,
  'leaderboard': MoreItem.leaderboard,
  'notifications': MoreItem.notifications,
  'help': MoreItem.help,
};
