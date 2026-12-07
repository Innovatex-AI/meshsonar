import SwiftUI

/// MeshSonar on Apple Watch (version 1, linked to the phone). The iPhone keeps the radio connected; the watch shows the
/// chats, reads a thread, replies (dictation, Scribble, keyboard or a quick reply) and shows the radio and drive status.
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
    .navigationTitle("Chats")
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

  private let quickReplies = ["OK", "On my way", "Copy that", "Yes", "No", "Thanks", "👍"]

  var body: some View {
    ScrollViewReader { proxy in
      List {
        if loading && messages.isEmpty {
          ProgressView()
        } else if messages.isEmpty {
          Text("No messages yet").font(.footnote).foregroundStyle(.secondary)
        }
        ForEach(messages) { m in
          MessageRow(message: m, showSender: chat.kind != "dm").id(m.id)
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
    .task { await load() }
  }

  private func load() async {
    loading = true
    if let m = await link.messages(chat.key) {
      messages = m
      note = nil
    } else {
      note = link.lastError
    }
    loading = false
    if chat.unread > 0 { link.markRead(chat.key) }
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
      .font(.caption2).foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, alignment: message.out ? .trailing : .leading)
    .listRowBackground(Color.clear)
    .accessibilityElement(children: .combine)
  }
}
