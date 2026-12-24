// The MeshSonarWidgets extension: the drive Live Activity (Lock Screen, Dynamic Island) and the home-screen widget.
import ActivityKit
import SwiftUI
import WidgetKit

@main
struct MeshSonarWidgetBundle: WidgetBundle {
  var body: some Widget {
    QuickActionsWidget()
    DriveLiveActivity()
  }
}

// The app's own colours (lib/ui/theme.dart, dark): signal orange on graphite.
private let orange = Color(red: 1.0, green: 0.478, blue: 0.0)
private let onOrange = Color(red: 0.102, green: 0.043, blue: 0.0)
private let graphite = Color(red: 0.039, green: 0.055, blue: 0.075)
private let raised = Color(red: 0.110, green: 0.137, blue: 0.176)

// MARK: - Live Activity

struct DriveLiveActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: DriveActivityAttributes.self) { context in
      LockScreenDriveView(state: context.state, startedAt: context.attributes.startedAt, stale: context.isStale)
        .activityBackgroundTint(graphite.opacity(0.85))
        .activitySystemActionForegroundColor(.white)
        .widgetURL(URL(string: "meshsonar://drive"))
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          Label("\(context.state.heard)/\(context.state.pings)", systemImage: "dot.radiowaves.left.and.right")
            .font(.headline).foregroundStyle(orange)
        }
        DynamicIslandExpandedRegion(.trailing) {
          if !context.isStale {
            Text(context.attributes.startedAt, style: .timer).font(.headline).monospacedDigit().multilineTextAlignment(.trailing)
          }
        }
        DynamicIslandExpandedRegion(.bottom) {
          HStack {
            Text("\(context.state.repeaters) \(context.state.repeaters == 1 ? "repeater" : "repeaters")")
            Spacer()
            Text(context.state.distance)
          }
          .font(.subheadline)
          Text(context.isStale ? staleLine : context.state.status).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
        }
      } compactLeading: {
        Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(dotColor(context.state.lastHeard))
      } compactTrailing: {
        Text("\(context.state.heard)/\(context.state.pings)").monospacedDigit()
      } minimal: {
        Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(dotColor(context.state.lastHeard))
      }
      .widgetURL(URL(string: "meshsonar://drive"))
    }
  }
}

/// Shown when the app stopped sending numbers (closed, or stopped by iOS): the drive may no longer be recording.
private let staleLine = "No recent update. Open MeshSonar."

private func dotColor(_ heard: Bool?) -> Color {
  switch heard {
  case .some(true): return .green
  case .some(false): return .gray
  case .none: return .white
  }
}

struct LockScreenDriveView: View {
  let state: DriveActivityAttributes.ContentState
  let startedAt: Date
  let stale: Bool
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Label("MeshSonar drive", systemImage: "car.fill").font(.headline).foregroundStyle(.white)
        Spacer()
        if !stale {
          Text(startedAt, style: .timer).font(.headline).monospacedDigit().multilineTextAlignment(.trailing).foregroundStyle(.white)
        }
      }
      HStack(spacing: 16) {
        stat("\(state.heard)/\(state.pings)", "heard")
        stat("\(state.repeaters)", state.repeaters == 1 ? "repeater" : "repeaters")
        stat(state.distance, "driven")
      }
      Text(stale ? staleLine : state.status).font(.footnote).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
    }
    .padding()
  }

  private func stat(_ value: String, _ label: String) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(value).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(orange)
      Text(label).font(.caption).foregroundStyle(.white.opacity(0.7))
    }
  }
}

// MARK: - Home-screen widget: Start drive, and Chats beside it on the medium size (no app data, so no App Group is needed).

struct QuickActionsEntry: TimelineEntry { let date: Date }

struct QuickActionsProvider: TimelineProvider {
  func placeholder(in context: Context) -> QuickActionsEntry { QuickActionsEntry(date: Date()) }
  func getSnapshot(in context: Context, completion: @escaping (QuickActionsEntry) -> Void) { completion(QuickActionsEntry(date: Date())) }
  func getTimeline(in context: Context, completion: @escaping (Timeline<QuickActionsEntry>) -> Void) {
    completion(Timeline(entries: [QuickActionsEntry(date: Date())], policy: .never))
  }
}

struct QuickActionsWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "MeshSonarQuickActions", provider: QuickActionsProvider()) { _ in
      QuickActionsView()
        .containerBackground(for: .widget) { graphite }
    }
    .configurationDisplayName("MeshSonar")
    .description("Start a drive in one tap. The medium size also opens your chats.")
    .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular])
  }
}

struct QuickActionsView: View {
  @Environment(\.widgetFamily) var family
  var body: some View {
    switch family {
    case .accessoryCircular:
      ZStack {
        AccessoryWidgetBackground()
        Image(systemName: "car.fill")
      }
      .widgetURL(URL(string: "meshsonar://drive/start"))
    case .systemMedium:
      HStack(spacing: 12) {
        button("Start drive", "car.fill", "meshsonar://drive/start", main: true)
        button("Chats", "bubble.left.and.bubble.right.fill", "meshsonar://chats", main: false)
      }
    default:
      // The small size takes one tap for the whole widget: iOS ignores Links in it.
      VStack(spacing: 8) {
        Image(systemName: "car.fill").font(.title)
        Text("Start drive").font(.headline).lineLimit(1).minimumScaleFactor(0.8)
      }
      .foregroundStyle(onOrange)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(orange, in: RoundedRectangle(cornerRadius: 12))
      .widgetURL(URL(string: "meshsonar://drive/start"))
    }
  }

  private func button(_ title: String, _ symbol: String, _ url: String, main: Bool) -> some View {
    Link(destination: URL(string: url)!) {
      HStack {
        Image(systemName: symbol)
        Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
        Spacer(minLength: 0)
      }
      .foregroundStyle(main ? onOrange : .white)
      .padding(10)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(main ? orange : raised, in: RoundedRectangle(cornerRadius: 12))
    }
  }
}
