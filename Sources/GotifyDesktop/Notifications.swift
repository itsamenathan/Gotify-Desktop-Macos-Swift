import Foundation
import UserNotifications
import AppKit
import GotifyCore

@MainActor final class Notifications: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    var onSelect: ((Int64) -> Void)?
    @Published private(set) var status: UNAuthorizationStatus = .notDetermined
    @Published private(set) var failure: String?
    private var pending: Task<Bool, Never>?

    @discardableResult
    func checkPermission(request: Bool = false) async -> Bool {
        guard Bundle.main.bundleIdentifier != nil else { return false }
        if let pending { return await pending.value }
        let center = UNUserNotificationCenter.current()
        status = await center.notificationSettings().authorizationStatus
        guard request, status == .notDetermined else { return status == .authorized || status == .provisional }
        if let pending { return await pending.value }
        let task = Task {
            do {
                let allowed = try await center.requestAuthorization(options: [.alert, .sound])
                status = await center.notificationSettings().authorizationStatus
                failure = nil
                return allowed
            } catch {
                failure = "Could not request notification permission."
                return false
            }
        }
        pending = task
        defer { pending = nil }
        return await task.value
    }

    override init() {
        super.init()
        if Bundle.main.bundleIdentifier != nil { UNUserNotificationCenter.current().delegate = self }
    }

    func deliver(_ message: Message, application: String, icon: NSImage?, inbox: Inbox) {
        let defaults = UserDefaults.standard
        guard inbox.allowsNotification(message, at: Date(), defaults: defaults), Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        let title = message.title.flatMap { $0.isEmpty ? nil : $0 } ?? "New message"
        let priority = defaults.bool(forKey: "showPriority") ? " [\(message.priority ?? 0)]" : ""
        content.title = "\(application): \(title)\(priority)"
        content.body = message.message
        content.sound = .default
        content.userInfo = ["messageID": message.id]
        Task {
            var temporaryDirectory: URL?
            if let image = icon, let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
               let data = bitmap.representation(using: .png, properties: [:]) {
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent("gotify-notification-\(UUID().uuidString)", isDirectory: true)
                do {
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    let url = directory.appendingPathComponent("icon.png")
                    try data.write(to: url, options: [.atomic])
                    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                    content.attachments = [try UNNotificationAttachment(identifier: "application-icon", url: url)]
                    temporaryDirectory = directory
                } catch { try? FileManager.default.removeItem(at: directory) }
            }
            defer { if let temporaryDirectory { try? FileManager.default.removeItem(at: temporaryDirectory) } }
            let request = UNNotificationRequest(identifier: "gotify-\(message.id)", content: content, trigger: nil)
            let center = UNUserNotificationCenter.current()
            do {
                guard await checkPermission(request: true) else { return }
                try await center.add(request)
                failure = nil
            } catch { failure = "macOS could not deliver the latest notification." }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = (response.notification.request.content.userInfo["messageID"] as? NSNumber)?.int64Value
        Task { @MainActor [weak self] in
            if UserDefaults.standard.object(forKey: "openOnNotification") == nil || UserDefaults.standard.bool(forKey: "openOnNotification"), let id { self?.onSelect?(id) }
            completionHandler()
        }
    }
}

import SwiftUI

struct NotificationPermissionRow: View {
    @ObservedObject var notifications: Notifications
    var body: some View {
        HStack {
            switch notifications.status {
            case .notDetermined:
                Button("Enable macOS notifications") {
                    Task { await notifications.checkPermission(request: true) }
                }
            case .denied:
                Label("Notifications blocked", systemImage: "bell.slash").foregroundStyle(.orange)
                Spacer()
                Button("Open System Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
            default:
                Label("macOS notifications allowed", systemImage: "bell.badge.fill")
            }
        }
        .task { await notifications.checkPermission() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await notifications.checkPermission() }
        }
        if let failure = notifications.failure { Text(failure).foregroundStyle(.orange) }
    }
}
