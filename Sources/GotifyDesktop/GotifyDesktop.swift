import SwiftUI
import AppKit
import ServiceManagement
import GotifyCore

struct ConnectionIndicator: View {
    @Environment(\.theme) private var theme
    let state: String
    private var color: Color {
        switch state {
        case "Connected": return theme.connected
        case "Connecting", "Backoff": return theme.warning
        default: return .secondary
        }
    }
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(state).font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 9).padding(.vertical, 6)
        .background(color.opacity(0.10), in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

struct MessageList: View {
    @ObservedObject var model: AppModel
    var filter: Int64? = nil
    var compact = false
    var unreadFolder = false
    @Environment(\.theme) private var theme
    @State private var query = ""
    @State private var onlyUnread = false
    @FocusState private var searching: Bool

    var body: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let names = model.applications.reduce(into: [Int64: String]()) { if !$1.name.isEmpty { $0[$1.id] = $1.name } }
        let filtered = model.inbox.matching(model.messages, application: filter, unreadOnly: onlyUnread || unreadFolder, query: term, names: names)
        HStack(spacing: 10) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search messages and apps", text: $query).textFieldStyle(.plain).focused($searching)
                if !query.isEmpty {
                    Text("\(filtered.count)").foregroundStyle(.secondary).monospacedDigit()
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).help("Clear search")
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7).background(.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 9))
            if model.inbox.indicators {
                if !unreadFolder { Toggle("Unread", isOn: $onlyUnread).toggleStyle(.button) }
                Button {
                    model.inbox.markRead(filtered)
                } label: { Image(systemName: "checkmark.circle") }
                .help("Mark all matching messages as read").accessibilityLabel("Mark all matching messages as read")
            }
        }
        .padding(.horizontal, compact ? 12 : 20).padding(.vertical, 10)
        .onChange(of: model.selectedMessageID) { _, _ in query = ""; onlyUnread = false }
        .background {
            Button("Find") { searching = true }.keyboardShortcut("f").hidden()
        }
        Divider()
        if let error = model.error {
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .font(.callout).lineLimit(3).help(error)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10).background(.orange.opacity(0.12))
        }
        ScrollViewReader { proxy in
            Group {
                if !compact && !model.mainVisible { Color.clear }
                else if filtered.isEmpty && (!term.isEmpty || onlyUnread || unreadFolder) {
                    ContentUnavailableView(term.isEmpty ? "All caught up" : "No matching messages", systemImage: term.isEmpty ? "checkmark.circle" : "magnifyingglass")
                } else if filtered.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "tray.and.arrow.down.fill")
                            .font(.system(size: compact ? 28 : 35, weight: .medium))
                            .foregroundStyle(theme.accent.opacity(0.75))
                            .frame(width: 70, height: 70)
                            .background(theme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 22))
                        Text(model.serverURL.isEmpty ? "Your inbox is ready" : "Nothing here yet")
                            .font(.system(size: compact ? 15 : 18, weight: .semibold))
                        Text(model.serverURL.isEmpty ? "Connect your Gotify server in Settings to see your messages." : "New messages will appear here as they arrive.")
                            .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            .frame(maxWidth: 290)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(24)
                } else {
                    List(filtered) { message in
                        MessageCard(model: model, message: message, compact: compact)
                            .id(message.id)
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets())
                    }
                    .listStyle(.plain).scrollContentBackground(.hidden)
                    .overlay(alignment: .bottomTrailing) {
                        if let first = filtered.first, filtered.count > 10 {
                            Button { withAnimation { proxy.scrollTo(first.id, anchor: .top) } } label: {
                                Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold))
                                    .padding(10).background(.regularMaterial, in: Circle())
                            }.buttonStyle(.plain).help("Return to top").padding(18)
                        }
                    }
                }
            }
            .background(theme.paper)
            .onAppear {
                if let id = model.selectedMessageID { DispatchQueue.main.async { proxy.scrollTo(id, anchor: .center) } }
            }
            .onChange(of: model.mainVisible) { _, visible in
                if visible, !compact, let id = model.selectedMessageID {
                    DispatchQueue.main.async { proxy.scrollTo(id, anchor: .center) }
                }
            }
            .onChange(of: model.selectedMessageID) { _, id in
                if let id { DispatchQueue.main.async { proxy.scrollTo(id, anchor: .center) } }
            }
        }
    }
}

struct MessageCard: View {
    @ObservedObject var model: AppModel
    let message: Message
    let compact: Bool
    @Environment(\.theme) private var theme

    @State private var expanded = false
    @State private var hovering = false

    var body: some View {
        let date = parseDate(message.date)
        let content = MessageImage.extract(from: message.message)
        let long = content.body.utf8.count > (compact ? 150 : 340) || content.body.split(separator: "\n", omittingEmptySubsequences: false).count > (compact ? 3 : 5)
        let priority = message.priority ?? 0
        let selected = model.selectedMessageID == message.id
        let unread = model.inbox.indicators && model.inbox.unread.contains(message.id)
        HStack(alignment: .top, spacing: 12) {
            ApplicationIcon(model: model, id: message.appid)
                .frame(width: 34, height: 34)
                .background(theme.source.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(model.applicationName(message.appid))
                        .font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        .foregroundStyle(theme.source)
                    PriorityBadge(priority: priority)
                    if model.inbox.indicators {
                        Button {
                            if unread { model.inbox.unread.remove(message.id) }
                            else { model.inbox.unread.insert(message.id) }
                        } label: {
                            Image(systemName: unread ? "circle.fill" : "circle").font(.system(size: 10))
                                .foregroundStyle(unread ? theme.accent : Color.secondary).frame(width: 18, height: 18)
                        }.buttonStyle(.plain).help(unread ? "Mark as read" : "Mark as unread")
                            .accessibilityLabel(unread ? "Mark as read" : "Mark as unread")
                    }
                    Spacer(minLength: 0)
                    if let date {
                        Text(date, format: .relative(presentation: .numeric, unitsStyle: .abbreviated))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Button(role: .destructive) { model.delete(message) } label: {
                        Image(systemName: "trash").frame(width: 18, height: 18)
                    }.buttonStyle(.plain).foregroundStyle(.secondary).opacity(hovering ? 1 : 0.55)
                        .help("Delete message").accessibilityLabel("Delete message")
                }
                Text(message.title?.isEmpty == false ? message.title! : "Untitled")
                    .font(.system(size: compact ? 14 : 16, weight: .semibold)).foregroundStyle(theme.ink)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Text(markdown(content.body)).font(.system(size: compact ? 12 : 13))
                    .lineSpacing(2).foregroundStyle(theme.ink)
                    .lineLimit(long && !expanded ? (compact ? 3 : 5) : nil)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    .environment(\.openURL, OpenURLAction { url in
                        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return .discarded }
                        return .systemAction(url)
                    })
                ForEach(content.images) { image in
                    InlineMessageImage(model: model, cache: model.previews, source: image, compact: compact)
                }
                PreviewView(model: model, message: message)
                HStack {
                    Text(date?.formatted(date: .abbreviated, time: .shortened) ?? "Date unavailable")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if long {
                        Button(expanded ? "Show less" : "Show more") { expanded.toggle() }
                            .buttonStyle(.link).font(.caption.bold())
                    }
                }.padding(.top, 2)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, compact ? 12 : 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .background(selected ? theme.selection : hovering ? theme.hover : Color.clear)
        .overlay(alignment: .bottom) { Divider().padding(.leading, 62) }
        .simultaneousGesture(TapGesture().onEnded {
            if unread { model.inbox.unread.remove(message.id) }
        })
        .onHover { hovering = $0 }
    }

    private func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
    private func parseDate(_ value: String?) -> Date? {
        guard let value else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }
}

private enum NavigationItem: Hashable {
    case inbox, unread, application(Int64), settings, diagnostics
}

struct MainView: View {
    @ObservedObject var model: AppModel
    @Environment(\.theme) private var theme
    @State private var selection: NavigationItem? = .inbox
    private var title: String {
        switch selection {
        case .application(let id): return model.applicationName(id)
        case .unread: return "Unread"
        case .settings: return "Settings"
        case .diagnostics: return "Diagnostics"
        default: return "All messages"
        }
    }
    private var subtitle: String {
        switch selection {
        case .unread: return "\(model.inbox.unread.count) unread"
        case .settings: return ""
        case .diagnostics: return "Connection health and activity."
        case .application(let id):
            let count = model.messages.filter { $0.appid == id }.count
            return "\(count) \(count == 1 ? "message" : "messages") from this application"
        default: return "\(model.messages.count) messages  ·  \(Set(model.messages.map(\.appid)).count) active applications"
        }
    }
    var body: some View {
        let counts = model.messages.reduce(into: [Int64: Int]()) { $0[$1.appid, default: 0] += 1 }
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Image(nsImage: NSImage(named: "Gotify") ?? NSApp.applicationIconImage)
                        .resizable().scaledToFit().frame(width: 40, height: 36)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Gotify").font(.system(size: 15, weight: .bold))
                        Text("Inbox").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }.padding(.horizontal, 17).padding(.top, 18).padding(.bottom, 14)
                List(selection: $selection) {
                    Section {
                        sidebarRow("All messages", symbol: "tray.full.fill", count: model.messages.count).tag(NavigationItem.inbox)
                        if model.inbox.indicators { sidebarRow("Unread", symbol: "circle.fill", count: model.inbox.unread.count).tag(NavigationItem.unread) }
                    }
                    Section("Applications") {
                        ForEach(model.applications) { app in
                            HStack(spacing: 9) {
                                ApplicationIcon(model: model, id: app.id).frame(width: 19, height: 19)
                                Text(app.name.isEmpty ? "Application \(app.id)" : app.name).lineLimit(1)
                                Spacer()
                                if let count = counts[app.id] { Text("\(count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                            }.tag(NavigationItem.application(app.id))
                        }
                    }
                }.listStyle(.sidebar).scrollContentBackground(.hidden)

            }
            .background(theme.sidebar)
            .navigationSplitViewColumnWidth(min: 190, ideal: 225, max: 280)
        } detail: {
            VStack(alignment: .leading, spacing: 0) {
                InboxBanner(title: title, subtitle: subtitle, state: model.state)
                switch selection {
                case .unread: MessageList(model: model, unreadFolder: true)
                case .settings: SettingsView(model: model) { selection = .diagnostics }
                case .diagnostics:
                    Button { selection = .settings } label: { Label("Back to Settings", systemImage: "chevron.left") }
                        .buttonStyle(.link).padding(.horizontal, 20)
                    DiagnosticsView(model: model)
                case .application(let id): MessageList(model: model, filter: id)
                default:
                    VStack(spacing: 0) {
                        if let notice = model.navigationNotice { Text(notice).font(.caption).foregroundStyle(.secondary).padding(8) }
                        MessageList(model: model)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.paper)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { selection = .settings } label: {
                    Label("Settings", systemImage: "gearshape").labelStyle(.titleAndIcon)
                }.help("Settings").keyboardShortcut(",", modifiers: .command)
            }
            ToolbarItem {
                Menu {
                    Button("Pause for 15 Minutes") { model.setPause(Date().addingTimeInterval(900).timeIntervalSince1970) }
                    Button("Pause for One Hour") { model.setPause(Date().addingTimeInterval(3600).timeIntervalSince1970) }
                    Button("Pause Indefinitely") { model.setPause(-1) }
                    Button("Resume Notifications") { model.setPause(0) }
                } label: { Label(model.pauseDescription, systemImage: model.pauseUntil == 0 ? "bell" : "bell.slash") }
            }
        }
        .frame(minWidth: 720, minHeight: 500)
        .background(WindowAccessor(model: model))
        .onChange(of: model.selectedMessageID) { _, _ in selection = .inbox }
        .onChange(of: model.inbox.indicators) { _, enabled in if !enabled && selection == .unread { selection = .inbox } }
    }
    private func sidebarRow(_ title: String, symbol: String, count: Int? = nil) -> some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).foregroundStyle(theme.accent).frame(width: 19)
            Text(title)
            Spacer()
            if let count { Text("\(count)").font(.caption).foregroundStyle(.secondary) }
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    let showDiagnostics: () -> Void
    @AppStorage("minimumPriority") private var minimumPriority = 0
    @AppStorage("showPriority") private var showPriority = false
    @AppStorage("openOnNotification") private var openOnNotification = true
    @AppStorage("quietEnabled") private var quietEnabled = false
    @AppStorage("quietStart") private var quietStart = 22
    @AppStorage("quietEnd") private var quietEnd = 7
    @AppStorage("cacheLimit") private var cacheLimit = 100
    @AppStorage("startMinimized") private var startMinimized = true
    @Environment(\.theme) private var theme
    @AppStorage("linkPreviews") private var linkPreviews = true
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var launchError: String?

    var body: some View {
        Form {
            Section("Appearance") { ThemePicker() }
            Section("Server") {
                Button(action: showDiagnostics) {
                    Label("Diagnostics", systemImage: "waveform.path.ecg")
                }.buttonStyle(.link)
                TextField("Server URL", text: $model.serverURL)
                SecureField("Client token (leave blank to keep saved token)", text: $model.token)
                HStack { Button("Test Connection") { model.testConnection() }; Button("Save and Connect") { model.connect() }; Text(model.state) }
                if let result = model.testResult { Text(result).textSelection(.enabled) }
                if let error = model.error { Text(error).foregroundStyle(theme.danger).textSelection(.enabled) }
            }
            Section("Notifications") {
                NotificationPermissionRow(notifications: model.notifications)
                Stepper("Minimum priority: \(minimumPriority)", value: $minimumPriority, in: 0...10)
                Toggle("Show priority in notification titles", isOn: $showPriority)
                Toggle("Open message when notification is clicked", isOn: $openOnNotification)
                Toggle("Quiet hours", isOn: $quietEnabled)
                if quietEnabled {
                    Stepper("Start hour: \(quietStart)", value: $quietStart, in: 0...23)
                    Stepper("End hour: \(quietEnd)", value: $quietEnd, in: 0...23)
                }
            }
            ApplicationRules(model: model)
            Section("Priority badge colors") { PriorityThresholdEditor() }
            Section("General") {
                Toggle("Show unread indicators and menu-bar count", isOn: $model.inbox.indicators)
                    .onChange(of: model.inbox.indicators) { _, enabled in
                        if !enabled { model.inbox.unread.removeAll() }
                    }
                Toggle("Show link previews for visible messages", isOn: $linkPreviews)
                Stepper("Message cache: \(cacheLimit)", value: $cacheLimit, in: 1...2000)
                    .onChange(of: cacheLimit) { _, value in model.setCacheLimit(value) }
                Toggle("Start minimized to menu bar", isOn: $startMinimized)
                Toggle("Launch at login", isOn: $launchAtLogin).onChange(of: launchAtLogin) { _, value in
                    do { if value { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; launchError = nil }
                    catch { launchError = "Could not change login item: \(error.localizedDescription)"; launchAtLogin = SMAppService.mainApp.status == .enabled }
                }
                if let launchError { Text(launchError).foregroundStyle(theme.danger) }

            }
        }.formStyle(.grouped).scrollContentBackground(.hidden).background(theme.paper)
    }
}

struct DiagnosticsView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Form {
            LabeledContent("Server", value: model.diagnosticURL)
            LabeledContent("Connection", value: model.state)
            LabeledContent("Cached messages", value: "\(model.messages.count)")
            LabeledContent("Last connected", value: model.lastConnection?.formatted() ?? "Never")
            TimelineView(.periodic(from: .now, by: 1)) { context in
                VStack(spacing: 8) {
                    LabeledContent("Last stream activity", value: model.lastActivity?.formatted() ?? "Never")
                    LabeledContent("Stream idle", value: model.lastActivity.map { "\(max(0, Int(context.date.timeIntervalSince($0)))) seconds" } ?? "Unknown")
                    LabeledContent("Last message", value: model.lastMessage?.formatted() ?? "Never")
                    LabeledContent("Last message ID", value: model.lastMessageID.map(String.init) ?? "None")
                }
            }
            LabeledContent("Reconnect attempts", value: "\(model.reconnectAttempts)")
            LabeledContent("Backoff", value: String(format: "%.1f seconds", model.backoff))
            LabeledContent("Last error", value: model.lastError ?? "None")
            Button("Force Reconnect") { model.forceReconnect() }
        }.formStyle(.grouped).scrollContentBackground(.hidden).textSelection(.enabled)
    }
}

@main struct GotifyDesktopApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared
    var body: some Scene {
        Window("Gotify", id: "main") {
            MainView(model: model).modifier(Themed())
        }
        .commands {
            CommandGroup(after: .windowArrangement) {
                Button("Show Quick View") { AppDelegate.instance?.showQuickView() }
                    .keyboardShortcut("1", modifiers: [.command, .shift])
            }
        }
    }
}

struct ApplicationIcon: View {
    @ObservedObject private var artwork: ApplicationArtwork
    let id: Int64
    init(model: AppModel, id: Int64) { self.artwork = model.artwork; self.id = id }
    var body: some View {
        Group {
            if let image = artwork.image(id) { Image(nsImage: image).resizable().scaledToFit() }
            else { Image(systemName: "app.badge").resizable().scaledToFit().foregroundStyle(.secondary) }
        }.frame(width: 24, height: 24)
        .task(id: artwork.requestID(id)) { await artwork.load(id) }
    }
}
