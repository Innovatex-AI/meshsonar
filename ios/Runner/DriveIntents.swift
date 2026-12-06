// Siri and Shortcuts: "Start a drive in MeshSonar", "Stop the drive in MeshSonar", "Open MeshSonar chats". Each opens the
// app with a meshsonar:// link that the Dart side handles like any other incoming link (lib/app/app_state.dart offerLink),
// so a phrase, the home-screen widget and a link all take the same path.
import AppIntents
import UIKit

@available(iOS 16.0, *)
private func openLink(_ s: String) async {
  guard let url = URL(string: s) else { return }
  await MainActor.run { UIApplication.shared.open(url) }
}

@available(iOS 16.0, *)
struct StartDriveIntent: AppIntent {
  static var title: LocalizedStringResource = "Start drive"
  static var description = IntentDescription("Starts a coverage drive with your connected radio.")
  static var openAppWhenRun = true
  func perform() async throws -> some IntentResult {
    await openLink("meshsonar://drive/start")
    return .result()
  }
}

@available(iOS 16.0, *)
struct StopDriveIntent: AppIntent {
  static var title: LocalizedStringResource = "Stop drive"
  static var description = IntentDescription("Stops and saves the drive in progress.")
  static var openAppWhenRun = true
  func perform() async throws -> some IntentResult {
    await openLink("meshsonar://drive/stop")
    return .result()
  }
}

@available(iOS 16.0, *)
struct OpenChatsIntent: AppIntent {
  static var title: LocalizedStringResource = "Open chats"
  static var openAppWhenRun = true
  func perform() async throws -> some IntentResult {
    await openLink("meshsonar://chats")
    return .result()
  }
}

@available(iOS 16.0, *)
struct MeshSonarShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(intent: StartDriveIntent(), phrases: ["Start a drive in \(.applicationName)", "Start \(.applicationName) drive"],
                shortTitle: "Start drive", systemImageName: "car.fill")
    AppShortcut(intent: StopDriveIntent(), phrases: ["Stop the drive in \(.applicationName)", "Stop \(.applicationName) drive"],
                shortTitle: "Stop drive", systemImageName: "stop.circle")
    AppShortcut(intent: OpenChatsIntent(), phrases: ["Open \(.applicationName) chats"],
                shortTitle: "Chats", systemImageName: "bubble.left.and.bubble.right")
  }
}
