import Foundation
import AppKit
import ImageIO
import GotifyCore

@MainActor final class AppModel: ObservableObject {
    static let shared = AppModel()
    @Published var serverURL = UserDefaults.standard.string(forKey: "serverURL") ?? ""
    @Published var token = ""
    @Published var messages: [Message] = []
    @Published var applications: [Application] = []
    @Published var state = "Disconnected"
    @Published var testResult: String?
    @Published var lastError: String?
    @Published var error: String? { didSet { if let error { lastError = error } } }
    @Published var limit = 100
    @Published var reconnectAttempts = 0
    @Published var backoff: TimeInterval = 0
    @Published var lastConnection: Date?
    @Published var mainVisible = true
    var lastActivity: Date?
    var lastMessage: Date?
    var lastMessageID: Int64?
    let artwork: ApplicationArtwork
    @Published var selectedMessageID: Int64?
    @Published var navigationNotice: String?
    @Published var pauseUntil = UserDefaults.standard.double(forKey: "pauseUntil")
    @Published var inbox = UserDefaults.standard.data(forKey: "inbox").flatMap {
        try? JSONDecoder().decode(Inbox.self, from: $0)
    } ?? Inbox() {
        didSet {
            if let data = try? JSONEncoder().encode(inbox) { UserDefaults.standard.set(data, forKey: "inbox") }
        }
    }
    let notifications = Notifications()
    let previews = PreviewCache()
    @Published private(set) var tokenAvailable = false
    var showMainWindow: (() -> Void)?

    private var api: GotifyAPI?
    private let credentials = CredentialSession(store: TokenStore(service: Bundle.main.bundleIdentifier ?? "net.gotify.desktop.swift.dev"))
    private let sync: MessageSync
    private let change: ServerChange
    private let applicationCache: ApplicationCache
    private var metadataVersion: UInt64 = 0
    private var loadTask: Task<Void, Never>?
    private let connection = Connection()
    private var connectionID: UUID { connection.generation }
    private var connecting = false

    private var wakeObserver: NSObjectProtocol?
    private var pauseExpiryTask: Task<Void, Never>?
    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "net.gotify.desktop.swift.dev", isDirectory: true)
        sync = MessageSync(cache: CacheFile(url: dir.appendingPathComponent("messages.json")))
        change = ServerChange(directory: dir)
        applicationCache = ApplicationCache(url: dir.appendingPathComponent("applications.json"))
        artwork = ApplicationArtwork(directory: dir.appendingPathComponent("icons", isDirectory: true))
        let savedLimit = UserDefaults.standard.integer(forKey: "cacheLimit")
        limit = savedLimit == 0 ? 100 : min(max(savedLimit, 1), 2000)
        schedulePauseExpiry()
        notifications.onSelect = { [weak self] id in
            guard let self else { return }
            self.inbox.unread.remove(id)
            self.selectedMessageID = nil
            DispatchQueue.main.async { self.selectedMessageID = id }
            self.navigationNotice = self.messages.contains(where: { $0.id == id }) ? nil : "This message is no longer in the local list."
            self.showMainWindow?()
        }
        #if GOTIFY_STRESS
        if Bundle.main.bundleIdentifier?.hasPrefix("net.gotify.desktop.stress.") == true {
            Task { await self.runStress() }
        }
        #endif
        sync.publish = { [weak self] messages, arriving in
            guard let self else { return }
            self.messages = messages
            var next = self.inbox
            if next.indicators { next.unread.formUnion(arriving) }
            next.reconcile(messages)
            if next != self.inbox { self.inbox = next }
        }
        sync.failed = { [weak self] in self?.error = "Could not save the message cache." }
        loadTask = Task {
            do {
                try change.recover(defaults: .standard)
                if UserDefaults.standard.data(forKey: "inbox") == nil { inbox = Inbox() }
            } catch { self.error = "Could not isolate the previous server cache."; return }
            do { applications = try await applicationCache.read(); artwork.update(applications, client: nil) }
            catch { self.error = "Could not read cached application metadata." }
            do { try await sync.restore(limit: limit) }
            catch { self.error = "Could not read the message cache." }
            if !serverURL.isEmpty {
                let startupID = connectionID
                Task { await startSavedConnection(expected: startupID) }
            }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.schedulePauseExpiry(); self?.forceReconnect() }
        }
    }

    private func updateApplications(_ value: [Application], expectedConnection: UUID? = nil) async {
        guard expectedConnection == nil || expectedConnection == connectionID else { return }
        metadataVersion &+= 1
        let version = metadataVersion
        applications = value
        artwork.update(value, client: api)
        do { try await applicationCache.write(value, version: version) }
        catch { self.error = "Could not save application metadata." }
    }

    func testConnection() {
        let desiredURL = serverURL
        let enteredToken = token
        testResult = "Testing connection…"
        Task {
            do {
                let saved = enteredToken.isEmpty ? try await credentials.load() : nil
                let selectedToken = enteredToken.isEmpty ? saved?.token ?? "" : enteredToken
                guard !enteredToken.isEmpty || saved?.matches(serverURL: desiredURL) == true else { throw UIError.missingToken }
                guard !selectedToken.isEmpty else { throw UIError.missingToken }
                let candidate = try GotifyAPI(baseURL: desiredURL, token: selectedToken)
                _ = try await candidate.applications()
                testResult = "Connection succeeded."
            } catch { testResult = "Connection failed: \(error.localizedDescription)" }
        }
    }

    func connect() {
        guard !connecting else { return }
        connecting = true
        let desiredURL = serverURL
        let enteredToken = token
        Task {
            await loadTask?.value
            defer { connecting = false }
            do {
                let saved = enteredToken.isEmpty ? try await credentials.load() : await credentials.cached
                let selectedToken = enteredToken.isEmpty ? saved?.token ?? "" : enteredToken
                guard !enteredToken.isEmpty || saved?.matches(serverURL: desiredURL) == true else { throw UIError.missingToken }
                guard !selectedToken.isEmpty else { throw UIError.missingToken }
                let client = try GotifyAPI(baseURL: desiredURL, token: selectedToken)
                _ = try await client.applications()
                let changed = UserDefaults.standard.string(forKey: "serverURL") != desiredURL || (!enteredToken.isEmpty && enteredToken != saved?.token)
                if changed { try change.begin() }
                do {
                    try await credentials.save(SavedCredential(serverURL: desiredURL, token: selectedToken))
                } catch {
                    if changed { try? change.finish() }
                    throw error
                }
                stopConnection()
                if changed {
                    api = nil
                    inbox.rules.removeAll()
                    inbox.unread.removeAll()
                    await sync.reset()
                    await updateApplications([])
                    tokenAvailable = false
                    previews.clear()
                    try await artwork.clear()
                    try change.recover(defaults: .standard)
                    UserDefaults.standard.set(try JSONEncoder().encode(inbox), forKey: "inbox")
                }
                UserDefaults.standard.set(desiredURL, forKey: "serverURL")
                token = ""
                api = client
                previews.configure(selectedToken)
                tokenAvailable = true
                error = nil
                startConnection(client)
            } catch {
                self.error = "Connection failed: \(error.localizedDescription)"
            }
        }
    }

    private func startSavedConnection(expected: UUID) async {
        do {
            guard let saved = try await credentials.load(), !serverURL.isEmpty else { throw UIError.missingToken }
            guard connectionID == expected, !connecting else { return }
            guard saved.matches(serverURL: serverURL) else { throw UIError.invalidSavedCredential }
            let client = try GotifyAPI(baseURL: serverURL, token: saved.token)
            api = client
            previews.configure(saved.token)
            tokenAvailable = true
            startConnection(client)
        } catch {
            if connectionID == expected, !connecting { self.error = "Saved connection settings are unavailable. Enter the client token again and save the connection." }
        }
    }

    private func stopConnection() {
        connection.stop()
        state = "Disconnected"
    }

    func forceReconnect() {
        guard let api else { return }
        stopConnection()
        startConnection(api)
    }

    private func startConnection(_ client: GotifyAPI) {
        connection.start { [weak self] id in await self?.connectionLoop(client, id: id) }
    }

    private func connectionLoop(_ client: GotifyAPI, id: UUID) async {
        while !Task.isCancelled && connectionID == id {
            state = "Connecting"
            do {
                let apps = try await client.applications()
                guard connectionID == id else { return }
                await updateApplications(apps, expectedConnection: id)
                guard connectionID == id else { return }
                let ws = try await connection.open(client, id: id)
                guard connectionID == id else { return }
                state = "Connected"
                #if !GOTIFY_STRESS
                Task { await notifications.checkPermission(request: true) }
                #endif
                error = nil
                lastConnection = Date()
                lastActivity = Date()
                connection.connected()
                reconnectAttempts = 0
                backoff = 0
                let heartbeat = Task { await connection.heartbeat(ws, id: id) { self.lastActivity = Date() } }
                let refresh = Task {
                    while !Task.isCancelled {
                        await self.refresh(client, id: id)
                        do { try await Task.sleep(nanoseconds: 300_000_000_000) } catch { return }
                    }
                }
                defer { heartbeat.cancel(); refresh.cancel(); ws.cancel(with: .goingAway, reason: nil) }
                while !Task.isCancelled && connectionID == id {
                    let frame = try await ws.receive()
                    lastActivity = Date()
                    let data: Data
                    switch frame {
                    case .data(let value): data = value
                    case .string(let value): data = Data(value.utf8)
                    @unknown default: continue
                    }
                    let message = try JSONDecoder().decode(Message.self, from: data)
                    let isNewStreamEvent = await sync.receive(message) { connectionID == id }
                    guard connectionID == id else { return }
                    lastMessage = Date()
                    lastMessageID = message.id
                    if !applications.contains(where: { $0.id == message.appid }) {
                        if let updated = try? await client.applications(), connectionID == id { await updateApplications(updated, expectedConnection: id) }
                    }
                    guard connectionID == id else { return }
                    if isNewStreamEvent {
                        notifications.deliver(message, application: applicationName(message.appid), icon: artwork.image(message.appid), inbox: inbox)
                    }
                }
            } catch {
                guard !Task.isCancelled && connectionID == id else { return }
                connection.closeSocket()
                if let problem = error as? GotifyError, problem == .unauthorized {
                    state = "Disconnected"
                    self.error = "The server rejected the client token. Update the connection settings."
                    return
                }
                self.error = "Connection interrupted: \(error.localizedDescription)"
                do {
                    try await connection.retry { attempt, delay in
                        reconnectAttempts = attempt
                        backoff = delay
                        state = "Backoff"
                    }
                } catch { return }
            }
        }
    }

    private func refresh(_ client: GotifyAPI, id: UUID) async {
        do {
            try await sync.refresh(fetch: { try await client.recentMessages(limit: limit) }, current: { connectionID == id })
            guard connectionID == id, !Task.isCancelled else { return }
            if let updated = try? await client.applications(), connectionID == id, !Task.isCancelled {
                await updateApplications(updated, expectedConnection: id)
                guard connectionID == id, !Task.isCancelled else { return }
            }
        } catch {
            guard connectionID == id, !Task.isCancelled else { return }
            self.error = "Could not refresh messages: \(error.localizedDescription)"
        }
    }

    func delete(_ message: Message) {
        guard let api else { error = "Connect to the server before deleting a message."; return }
        let id = connectionID
        Task {
            do {
                try await sync.delete(message.id) {
                    guard connectionID == id else { throw CancellationError() }
                    try await api.deleteMessage(id: message.id)
                }
            } catch {
                if connectionID == id { self.error = "Could not delete the message: \(error.localizedDescription)" }
            }
        }
    }

    func flushMessages() async { await sync.flush() }

    func setCacheLimit(_ value: Int) {
        limit = min(max(value, 1), 2000)
        Task { await sync.resize(limit); if let api { await refresh(api, id: connectionID) } }
    }

    func setPause(_ value: Double) {
        pauseUntil = value
        UserDefaults.standard.set(value, forKey: "pauseUntil")
        schedulePauseExpiry()
    }

    private func schedulePauseExpiry() {
        pauseExpiryTask?.cancel()
        guard pauseUntil > 0, pauseUntil.isFinite else { return }
        let remaining = pauseUntil - Date().timeIntervalSince1970
        if remaining <= 0 { pauseUntil = 0; UserDefaults.standard.set(0, forKey: "pauseUntil"); return }
        let expected = pauseUntil
        pauseExpiryTask = Task {
            do { try await Task.sleep(nanoseconds: UInt64(min(remaining, 315_360_000) * 1_000_000_000)) } catch { return }
            guard pauseUntil == expected else { return }
            schedulePauseExpiry()
        }
    }

    var diagnosticURL: String {
        guard var parts = URLComponents(string: serverURL) else { return "Invalid URL" }
        parts.user = nil; parts.password = nil; parts.query = nil; parts.fragment = nil
        return parts.string ?? "Invalid URL"
    }

    var pauseDescription: String {
        if pauseUntil < 0 { return "Notifications paused indefinitely" }
        if pauseUntil > Date().timeIntervalSince1970 { return "Notifications paused until " + Date(timeIntervalSince1970: pauseUntil).formatted(date: .omitted, time: .shortened) }
        return "Notifications active"
    }

    func applicationName(_ id: Int64) -> String {
        guard let app = applications.first(where: { $0.id == id }), !app.name.isEmpty else { return "Application \(id)" }
        return app.name
    }
}

#if GOTIFY_STRESS
extension AppModel {
    private func runStress() async {
        let env = ProcessInfo.processInfo.environment
        guard let url = env["STRESS_URL"], url.hasPrefix("http://127.0.0.1:"),
              let key = env["STRESS_CLIENT"], let marker = env["STRESS_MARKER"] else { return }
        func signal(_ value: String) {
            try? value.write(toFile: marker, atomically: true, encoding: .utf8)
        }
        await loadTask?.value
        setPause(-1)
        serverURL = url
        limit = 2000
        await sync.resize(limit)
        guard let client = try? GotifyAPI(baseURL: url, token: key) else { return }
        api = client
        startConnection(client)
        func waitFor(_ ready: () -> Bool) async -> Bool {
            for _ in 0..<1200 {
                if ready() { return true }
                try? await Task.sleep(for: .milliseconds(100))
            }
            signal("timeout-\(state)-\(messages.count)")
            return false
        }
        guard await waitFor({ state == "Connected" && messages.count == 2000 }) else { return }
        AppDelegate.instance?.hideForStress()
        signal("ready")
        for round in 1...3 {
            let latest = Int64(2000 + round * 200)
            guard await waitFor({ lastMessageID == latest && messages.first?.id == latest }) else { return }
            guard Set(messages.map(\.id)) == Set((latest - 1999)...latest) else { signal("timeout-invalid-cache"); return }
            for _ in 0..<5 {
                AppDelegate.instance?.showQuickView()
                try? await Task.sleep(for: .milliseconds(350))
                AppDelegate.instance?.showWindow()
                try? await Task.sleep(for: .milliseconds(350))
                AppDelegate.instance?.hideForStress()
                forceReconnect()
                guard await waitFor({ state == "Connected" }) else { return }
            }
            try? await Task.sleep(for: .seconds(2))
            signal("round-\(round)-\(messages.count)")
        }
    }
}
#endif
