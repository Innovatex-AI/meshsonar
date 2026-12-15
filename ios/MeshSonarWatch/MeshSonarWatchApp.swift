import SwiftUI
import WatchKit

/// MeshSonar on Apple Watch (version 1, linked to the phone). The iPhone keeps the radio connected; the watch shows the
/// chats, reads a thread, replies (dictation, Scribble, keyboard or a quick reply), shows the radio and drive status, starts
/// and stops a drive, pings, announces, and shows My repeaters and the Propagation Lab outlook, as CarPlay does.
/// A standalone mode, with the watch talking to the radio itself, comes later.
@main
struct MeshSonarWatchApp: App {
  @StateObject private var link = PhoneLink()

  var body: some Scene {
    WindowGroup {
      NavigationStack {
        ChatsView()
      }
      .environmentObject(link)
      .tint(Color("AccentColor"))
    }
  }
}

/// The chat list with the radio line on top.
struct ChatsView: View {
  @EnvironmentObject var link: PhoneLink

  var body: some View {
    List {
      Section {
        StatusRow(status: link.status, reachable: link.reachable)
      }
      Section("Radio") {
        DriveControls()
        NavigationLink { RepeatersView() } label: {
          Label("My repeaters", systemImage: "dot.radiowaves.up.forward")
        }
        NavigationLink { PropagationView() } label: {
          Label("Propagation", systemImage: "cloud.sun")
        }
      }
      if let e = link.lastError, link.chats.isEmpty {
        Text(e).font(.footnote).foregroundStyle(.secondary)
      } else if link.loaded && link.chats.isEmpty {
        Text(link.status.connected ? "No chats yet" : "Connect your radio in MeshSonar on your iPhone.")
          .font(.footnote).foregroundStyle(.secondary)
      }
      ForEach(link.chats) { chat in
        NavigationLink(value: chat) { ChatRow(chat: chat) }
      }
    }
    .navigationTitle("MeshSonar")
    .navigationDestination(for: WatchChat.self) { ThreadView(chat: $0) }
    .task { await link.refresh() }
    .refreshable { await link.refresh() }
  }
}

struct StatusRow: View {
  let status: WatchStatus
  let reachable: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack(spacing: 6) {
        Image(systemName: status.connected ? "antenna.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right.slash")
          .foregroundStyle(status.connected ? Color("AccentColor") : .secondary)
        Text(title).font(.headline).lineLimit(1)
      }
      if status.driving {
        Label("Driving: \(status.heard) of \(status.pings) pings heard", systemImage: "car")
          .font(.footnote).foregroundStyle(.secondary)
      } else if !reachable {
        Text("iPhone not in reach").font(.footnote).foregroundStyle(.secondary)
      }
    }
    .accessibilityElement(children: .combine)
  }

  private var title: String {
    if status.appOff { return "Open MeshSonar on iPhone" }
    if status.connected { return status.radio ?? "Radio connected" }
    return "No radio"
  }
}

/// Start or stop a drive, ping now and announce, the same buttons as the car's Radio tab. The phone answers with a few words.
struct DriveControls: View {
  @EnvironmentObject var link: PhoneLink
  @State private var busy: String?
  @State private var note: String?
  @State private var noteOk = true

  var body: some View {
    if link.status.driving {
      button("Stop drive", "stop.circle.fill", "drive_stop", role: .destructive)
      button("Ping now", "dot.radiowaves.left.and.right", "ping")
    } else {
      button("Start drive", "car.fill", "drive_start")
    }
    button("Announce", "megaphone.fill", "announce_near")
    if let n = note {
      Label(n, systemImage: noteOk ? "checkmark.circle" : "exclamationmark.triangle")
        .font(.footnote)
        .foregroundStyle(noteOk ? Color.secondary : Color.orange)
        .transition(.opacity)
    }
  }

  private func button(_ title: String, _ symbol: String, _ action: String, role: ButtonRole? = nil) -> some View {
    Button(role: role) {
      Task { await run(action) }
    } label: {
      HStack {
        Label(title, systemImage: symbol)
        Spacer(minLength: 2)
        if busy == action { ProgressView().frame(width: 18, height: 18) }
      }
    }
    .disabled(busy != nil || !link.reachable)
  }

  private func run(_ action: String) async {
    busy = action
    let r = await link.action(action)
    busy = nil
    withAnimation { note = r.message; noteOk = r.ok }
    WKInterfaceDevice.current().play(r.ok ? .success : .failure)
    try? await Task.sleep(nanoseconds: 6_000_000_000)
    if note == r.message { withAnimation { note = nil } }
  }
}

/// My repeaters, worst first, with the app's status words and when each was last heard.
struct RepeatersView: View {
  @EnvironmentObject var link: PhoneLink
  @State private var rows: [WatchRepeater]?
  @State private var failed = false

  var body: some View {
    List {
      if let rows {
        if rows.isEmpty {
          Text("No repeaters yet. Claim or add yours in MeshSonar on your iPhone, under My repeaters.")
            .font(.footnote).foregroundStyle(.secondary)
        } else {
          Section { Text(summary(rows)).font(.footnote).foregroundStyle(.secondary) }
          ForEach(rows) { r in
            HStack(spacing: 8) {
              Image(systemName: r.symbol).foregroundStyle(r.tone)
              VStack(alignment: .leading, spacing: 1) {
                Text(r.name).lineLimit(1)
                HStack(spacing: 3) {
                  Text(r.word)
                  if let d = r.lastHeard {
                    Text("·")
                    Text(d, style: .relative)
                  }
                }
                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
              }
            }
            .accessibilityElement(children: .combine)
          }
        }
      } else if failed {
        Text(link.lastError ?? "My repeaters could not load. Pull to try again.")
          .font(.footnote).foregroundStyle(.secondary)
      } else {
        ProgressView()
      }
    }
    .navigationTitle("My repeaters")
    .task { await load() }
    .refreshable { await load() }
  }

  private func load() async {
    let r = await link.repeaters()
    failed = r == nil
    if let r { rows = r }
  }

  private func summary(_ rows: [WatchRepeater]) -> String {
    let ok = rows.filter { $0.status == "ok" }.count
    if ok == rows.count { return rows.count == 1 ? "Your repeater is fine." : "All \(rows.count) fine." }
    return "\(ok) of \(rows.count) heard in the last 24 hours."
  }
}

/// The Propagation Lab outlook where the iPhone is: the sentence Siri says, with the full lab on the phone and the site.
struct PropagationView: View {
  @EnvironmentObject var link: PhoneLink
  @State private var text: String?
  @State private var ok = true

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 8) {
        Label("Propagation Lab", systemImage: "cloud.sun").font(.headline)
        if let text {
          Text(text).font(.body).foregroundStyle(ok ? .primary : .secondary)
          Text("Forecast, long links and the weather balloon: Tools > Propagation Lab on your iPhone.")
            .font(.caption2).foregroundStyle(.secondary)
        } else {
          ProgressView()
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .navigationTitle("Propagation")
    .task { await load() }
  }

  private func load() async {
    let r = await link.speak("conditions")
    ok = r.ok
    text = r.text.isEmpty ? "The outlook could not load. Open MeshSonar on your iPhone and try again." : r.text
  }
}

struct ChatRow: View {
  let chat: WatchChat

  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: chat.kindSymbol).foregroundStyle(.secondary).frame(width: 18)
      VStack(alignment: .leading, spacing: 1) {
        Text(chat.title).font(.body).fontWeight(chat.unread > 0 ? .semibold : .regular).lineLimit(1)
        if let ts = chat.lastTsMs {
          Text(Date(timeIntervalSince1970: TimeInterval(ts) / 1000), style: .relative)
            .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
      }
      Spacer(minLength: 2)
      if chat.unread > 0 {
        Text("\(chat.unread)")
          .font(.caption2.bold())
          .padding(.horizontal, 6).padding(.vertical, 2)
          .background(Capsule().fill(Color("AccentColor")))
          .foregroundStyle(.black)
          .accessibilityLabel("\(chat.unread) unread")
      }
    }
  }
}

/// One conversation: the last messages, newest at the bottom, and a reply.
struct ThreadView: View {
  @EnvironmentObject var link: PhoneLink
  let chat: WatchChat
  @State private var messages: [WatchMessage] = []
  @State private var loading = true
  @State private var note: String?
  @State private var draft = ""

  /// The phone's quick replies replace these as soon as it answers (the person may have edited them there).
  @State private var quickReplies = ["On my way", "OK", "Can't talk, driving", "Need help", "Arrived", "Call me"]

  var body: some View {
    ScrollViewReader { proxy in
      List {
        if loading && messages.isEmpty {
          ProgressView()
        } else if messages.isEmpty {
          Text("No messages yet").font(.footnote).foregroundStyle(.secondary)
        }
        ForEach(messages) { m in
          MessageRow(message: m, showSender: chat.kind != "dm", onRetry: m.canRetry ? { Task { await retry(m) } } : nil).id(m.id)
        }
        Section {
          TextFieldLink(prompt: Text("Reply")) {
            Label("Reply", systemImage: "mic")
          } onSubmit: { text in
            Task { await send(text) }
          }
          ForEach(quickReplies, id: \.self) { q in
            Button(q) { Task { await send(q) } }
          }
        }
        if let n = note {
          Text(n).font(.footnote).foregroundStyle(.secondary).id("note")
        }
      }
      .onChange(of: messages) { _, new in
        if let last = new.last { proxy.scrollTo(last.id, anchor: .bottom) }
      }
    }
    .navigationTitle(chat.title)
    .task {
      await load()
      if let q = await link.quickReplies() { quickReplies = q }
    }
    // A new message or a delivery state changed on the phone: show it without leaving the thread.
    .onChange(of: link.changedAt) { _, _ in Task { await load(quiet: true) } }
  }

  private func retry(_ m: WatchMessage) async {
    note = "Sending again…"
    if let err = await link.retry(m.id) {
      note = err
      return
    }
    note = nil
    await load(quiet: true)
  }

  private func load(quiet: Bool = false) async {
    if !quiet { loading = true }
    if let m = await link.messages(chat.key) {
      if m != messages { messages = m }
      if !quiet { note = nil }
    } else if !quiet {
      note = link.lastError
    }
    loading = false
    let unread = link.chats.first { $0.key == chat.key }?.unread ?? chat.unread
    if unread > 0 { link.markRead(chat.key) }
  }

  private func send(_ text: String) async {
    note = "Sending…"
    if let err = await link.send(text, to: chat.key) {
      note = err
      return
    }
    note = nil
    try? await Task.sleep(nanoseconds: 800_000_000)
    await load()
    await link.refresh()
  }
}

struct MessageRow: View {
  let message: WatchMessage
  let showSender: Bool
  /// Set on a failed message of mine: a Try again button under it.
  var onRetry: (() -> Void)? = nil

  var body: some View {
    VStack(alignment: message.out ? .trailing : .leading, spacing: 2) {
      if showSender && !message.out {
        Text(message.sender).font(.caption2).foregroundStyle(Color("AccentColor")).lineLimit(1)
      }
      Text(message.text)
        .font(.body)
        .padding(8)
        .background(
          RoundedRectangle(cornerRadius: 10)
            .fill(message.out ? Color("AccentColor").opacity(0.35) : Color.gray.opacity(0.25))
        )
      HStack(spacing: 4) {
        Text(message.date, style: .time)
        if let s = message.stateLabel { Text("· \(s)") }
      }
      .font(.caption2).foregroundStyle(message.state == "failed" ? Color.red : .secondary)
      if let why = message.why {
        Text(why).font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(message.out ? .trailing : .leading)
      }
      if let onRetry {
        Button("Send again", action: onRetry).font(.footnote.weight(.semibold)).tint(Color("AccentColor"))
      }
    }
    .frame(maxWidth: .infinity, alignment: message.out ? .trailing : .leading)
    .listRowBackground(Color.clear)
    .accessibilityElement(children: .combine)
  }
}
