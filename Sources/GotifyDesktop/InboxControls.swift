import SwiftUI
import GotifyCore

struct InboxBanner: View {
    let title: String
    let subtitle: String
    let state: String
    var compact = false
    @Environment(\.theme) private var theme
    var body: some View {
        HStack(spacing: 9) {
            if compact {
                Image(nsImage: NSImage(named: "Gotify") ?? NSApp.applicationIconImage)
                    .resizable().scaledToFit().frame(width: 32, height: 28)
            }
            Text(title).font(.system(size: compact ? 17 : 19, weight: .bold))
                .lineLimit(1).foregroundStyle(theme.ink)
            if !compact {
                Text(subtitle).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            ConnectionIndicator(state: state)
            if compact {
                Menu { ThemePicker().pickerStyle(.inline) } label: {
                    Image(systemName: "circle.lefthalf.filled")
                }.menuStyle(.borderlessButton).fixedSize().help("Appearance")
            }
        }
        .padding(.horizontal, compact ? 14 : 20).padding(.top, 12)
        .padding(.bottom, compact ? 0 : 4)
    }
}

struct ApplicationRules: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Section("Application notifications") {
            Text("Override the global minimum priority. Pause and quiet hours always apply.").font(.callout).foregroundStyle(.secondary)
            ForEach(model.applications) { app in
                HStack {
                    ApplicationIcon(model: model, id: app.id)
                    Text(model.applicationName(app.id)).lineLimit(1)
                    Spacer()
                    Picker("Notifications for \(model.applicationName(app.id))", selection: Binding<Int?>(
                        get: { model.inbox.rules[app.id] },
                        set: { model.inbox.rules[app.id] = $0 }
                    )) {
                        Text("Use global").tag(nil as Int?)
                        Text("Mute").tag(Optional(Inbox.muted))
                        ForEach(0...10, id: \.self) { level in Text("Priority ≥ \(level)").tag(Optional(level)) }
                    }.labelsHidden().frame(width: 135)
                }
            }
        }
    }
}
