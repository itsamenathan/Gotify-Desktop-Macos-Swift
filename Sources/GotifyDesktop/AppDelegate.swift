import AppKit
import SwiftUI
import Combine
import GotifyCore

enum UIError: LocalizedError {
    case missingToken
    case invalidSavedCredential
    var errorDescription: String? {
        switch self {
        case .missingToken: return "Enter a Gotify client token."
        case .invalidSavedCredential: return "Saved connection settings are inconsistent. Enter the client token again."
        }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate {
    static weak var instance: AppDelegate?
    private var status: NSStatusItem?
    private let popover = NSPopover()
    private weak var mainWindow: NSWindow?
    private var stateObserver: AnyCancellable?
    private var visibility = WindowVisibility()
    private var model: AppModel { .shared }

    private static func statusIcon(_ state: String, hasCount: Bool = false) -> NSImage? {
        let name = "tray-" + state.lowercased()
        let image = Bundle.main.url(forResource: name, withExtension: "png").flatMap { NSImage(contentsOf: $0) }
            ?? NSImage(systemSymbolName: "envelope", accessibilityDescription: "Gotify")
        image?.size = NSSize(width: 20, height: 20)
        // Reduce AppKit's outer margins while preserving the full 20-point artwork.
        // Keep the trailing edge intact when a count follows the icon.
        image?.alignmentRect = NSRect(x: 4, y: 0, width: hasCount ? 16 : 12, height: 20)
        image?.accessibilityDescription = "Gotify: \(state)"
        return image
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.instance = self
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status = item
        item.isVisible = true
        item.button?.imagePosition = .imageOnly
        item.button?.toolTip = "Gotify • Click for messages, right-click for options"
        item.button?.image = Self.statusIcon("Disconnected")
        item.button?.target = self
        item.button?.action = #selector(statusClicked(_:))
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        popover.behavior = .transient
        popover.delegate = self
        stateObserver = model.$state.combineLatest(model.$inbox).receive(on: DispatchQueue.main).sink { [weak self] state, inbox in
            let count = inbox.indicators ? inbox.unread.count : 0
            self?.status?.button?.imagePosition = count > 0 ? .imageLeading : .imageOnly
            self?.status?.button?.title = count > 0 ? String(count) : ""
            self?.status?.button?.image = Self.statusIcon(state, hasCount: count > 0)
            self?.status?.button?.toolTip = "Gotify • \(state) • Click for messages, right-click for options"
        }
        model.showMainWindow = { [weak self] in self?.showWindow() }
        DispatchQueue.main.async { [weak self] in
            if let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }) { self?.attach(window) }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showWindow() }
        return true
    }

    func attach(_ window: NSWindow) {
        guard mainWindow !== window else { return }
        mainWindow = window
        window.delegate = self
        let minimized = !model.serverURL.isEmpty && (UserDefaults.standard.object(forKey: "startMinimized") as? Bool ?? true)
        visibility.attach(minimized: minimized)
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, self.mainWindow === window else { return }
            if self.visibility.visible { self.present(window) }
            else { self.hide(window) }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await model.flushMessages()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        visibility.close()
        hide(sender)
        return false
    }

    private func hide(_ window: NSWindow) {
        window.orderOut(nil)
        model.mainVisible = false
        NSApp.setActivationPolicy(.accessory)
    }

    @objc private func statusClicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            popover.performClose(nil)
            let menu = NSMenu()
            let heading = NSMenuItem(title: model.pauseDescription, action: nil, keyEquivalent: "")
            heading.isEnabled = false
            menu.addItem(heading)
            menu.addItem(withTitle: "Show Main Window", action: #selector(showWindowAction), keyEquivalent: "")
            menu.addItem(.separator())
            menu.addItem(withTitle: "Pause for 15 Minutes", action: #selector(pause15), keyEquivalent: "")
            menu.addItem(withTitle: "Pause for One Hour", action: #selector(pauseHour), keyEquivalent: "")
            menu.addItem(withTitle: "Pause Indefinitely", action: #selector(pauseForever), keyEquivalent: "")
            menu.addItem(withTitle: "Resume Notifications", action: #selector(resume), keyEquivalent: "")
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit", action: #selector(quit), keyEquivalent: "q")
            for item in menu.items where item.action != nil { item.target = self }
            status?.menu = menu
            sender.performClick(nil)
            status?.menu = nil
        } else {
            showQuickView()
        }
    }

    func showQuickView() {
        guard let button = status?.button else { return }
        if popover.isShown { popover.performClose(nil) }
        else {
            let available = button.window?.screen?.visibleFrame.height ?? 700
            let height = min(600, max(240, available - 42))
            popover.contentViewController = NSHostingController(rootView: QuickView(model: model, height: height))
            popover.contentSize = NSSize(width: 420, height: height)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
    }

    func showWindow() {
        visibility.show()
        popover.performClose(nil)
        if let mainWindow { present(mainWindow) }
    }

    private func present(_ window: NSWindow) {
        NSApp.setActivationPolicy(.regular)
        model.mainVisible = true
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc private func showWindowAction() { showWindow() }
    @objc private func pause15() { model.setPause(Date().addingTimeInterval(900).timeIntervalSince1970) }
    @objc private func pauseHour() { model.setPause(Date().addingTimeInterval(3600).timeIntervalSince1970) }
    @objc private func pauseForever() { model.setPause(-1) }
    @objc private func resume() { model.setPause(0) }
    @objc private func quit() { NSApp.terminate(nil) }
}

struct WindowAccessor: NSViewRepresentable {
    @ObservedObject var model: AppModel
    func makeNSView(context: Context) -> NSView { Accessor() }
    func updateNSView(_ view: NSView, context: Context) {}

    final class Accessor: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window {
                DispatchQueue.main.async { AppDelegate.instance?.attach(window) }
            }
        }
    }
}

struct QuickView: View {
    @ObservedObject var model: AppModel
    let height: CGFloat
    var body: some View {
        VStack(spacing: 0) {
            InboxBanner(title: "Gotify", subtitle: "\(model.messages.count) messages", state: model.state, compact: true)
            MessageList(model: model, compact: true)
            Divider().opacity(0.45)
            HStack {
                TimelineView(.periodic(from: .now, by: 30)) { _ in
                    Label(model.pauseDescription, systemImage: model.pauseUntil == 0 ? "bell" : "bell.slash")
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                }
                Spacer()
                Button { model.showMainWindow?() } label: {
                    HStack(spacing: 5) { Text("Main Window"); Image(systemName: "arrow.up.right") }
                        .font(.system(size: 11, weight: .semibold))
                }.buttonStyle(.borderedProminent).controlSize(.small)
            }.padding(.horizontal, 15).padding(.vertical, 11)
        }
        .frame(width: 420, height: height)
        .modifier(Themed())
    }
}

#if GOTIFY_STRESS
extension AppDelegate {
    func hideForStress() {
        if let mainWindow { hide(mainWindow) }
    }
}
#endif
