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

// The app's dark palette (lib/ui/theme.dart): signal orange on graphite.
private let accent = Color(red: 1.0, green: 0.478, blue: 0.0)
private let graphite = Color(red: 0.039, green: 0.055, blue: 0.075)
private let graphiteRaised = Color(red: 0.110, green: 0.137, blue: 0.176)

// MARK: - Live Activity

struct DriveLiveActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: DriveActivityAttributes.self) { context in
      LockScreenDriveView(state: context.state, startedAt: context.attributes.startedAt)
        .activityBackgroundTint(Color.black.opacity(0.75))
        .activitySystemActionForegroundColor(.white)
        .widgetURL(URL(string: "meshsonar://drive"))
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          Label("\(context.state.heard)/\(context.state.pings)", systemImage: "dot.radiowaves.left.and.right")
            .font(.headline).foregroundStyle(accent)
        }
        DynamicIslandExpandedRegion(.trailing) {
          Text(context.attributes.startedAt, style: .timer).font(.headline).monospacedDigit().multilineTextAlignment(.trailing)
        }
        DynamicIslandExpandedRegion(.bottom) {
          HStack {
            Text("\(context.state.repeaters) repeaters")
            Spacer()
            Text(context.state.distance)
          }
          .font(.subheadline)
          Text(context.state.status).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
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

private func dotColor(_ heard: Bool?) -> Color {
  switch heard {
  case .some(true): return accent
  case .some(false): return .gray
  case .none: return .white
  }
}

struct LockScreenDriveView: View {
  let state: DriveActivityAttributes.ContentState
  let startedAt: Date
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Label("MeshSonar drive", systemImage: "car.fill").font(.headline).foregroundStyle(.white)
        Spacer()
        Text(startedAt, style: .timer).font(.headline).monospacedDigit().foregroundStyle(.white)
      }
      HStack(spacing: 16) {
        stat("\(state.heard)/\(state.pings)", "heard")
        stat("\(state.repeaters)", "repeaters")
        stat(state.distance, "driven")
      }
      Text(state.status).font(.footnote).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
    }
    .padding()
  }

  private func stat(_ value: String, _ label: String) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(value).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(accent)
      Text(label).font(.caption).foregroundStyle(.white.opacity(0.7))
    }
  }
}

// MARK: - Home-screen widget: two big buttons, Start drive and Chats (no app data, so no App Group is needed).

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
    .description("Start a drive or open your chats in one tap.")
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
        button("Chats", "bubble.left.and.bubble.right.fill", "meshsonar://chats")
      }
    default:
      VStack(spacing: 10) {
        button("Start drive", "car.fill", "meshsonar://drive/start", main: true)
        button("Chats", "bubble.left.and.bubble.right.fill", "meshsonar://chats")
      }
    }
  }

  private func button(_ title: String, _ symbol: String, _ url: String, main: Bool = false) -> some View {
    Link(destination: URL(string: url)!) {
      HStack {
        Image(systemName: symbol)
        Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
        Spacer(minLength: 0)
      }
      .foregroundStyle(main ? graphite : .white)
      .padding(10)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(main ? accent : graphiteRaised, in: RoundedRectangle(cornerRadius: 12))
    }
  }
}
