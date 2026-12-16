import SwiftUI

enum Theme: String, CaseIterable {
    case system, light, dark, dracula, alucard

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .dark, .dracula: .dark
        case .light, .alucard: .light
        }
    }

    // Classic palettes from https://draculatheme.com/spec
    var paper: Color { pick(0x282A36, 0xFFFBEB, Color(nsColor: .textBackgroundColor)) }
    var ink: Color { pick(0xF8F8F2, 0x1F1F1F, .primary) }
    var accent: Color { pick(0xBD93F9, 0x644AC9, .blue) }
    var source: Color { pick(0x8BE9FD, 0x036A96, .blue) }
    var connected: Color { pick(0x50FA7B, 0x14710A, .green) }
    var sidebar: Color { pick(0x282A36, 0xFFFBEB, Color(nsColor: .windowBackgroundColor)) }
    var selection: Color { pick(0x44475A, 0xCFCFDE, accent.opacity(0.14)) }
    var hover: Color { pick(0x343747, 0xE2DECA, accent.opacity(0.055)) }
    var warning: Color { pick(0xFFB86C, 0xA34D14, .orange) }
    var danger: Color { pick(0xFF5555, 0xCB3A2A, .red) }
    private func pick(_ dark: Int, _ light: Int, _ fallback: Color) -> Color {
        guard self == .dracula || self == .alucard else { return fallback }
        let hex = self == .dracula ? dark : light
        return Color(red: Double(hex >> 16)/255, green: Double((hex >> 8) & 255)/255, blue: Double(hex & 255)/255)
    }
}

private struct ThemeKey: EnvironmentKey { static let defaultValue = Theme.system }
extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

struct Themed: ViewModifier {
    @AppStorage("appearance") private var theme = Theme.system
    func body(content: Content) -> some View {
        content.environment(\.theme, theme)
            .background(theme.paper)
            .tint(theme.accent)
            .preferredColorScheme(theme.scheme)
    }
}

struct ThemePicker: View {
    @AppStorage("appearance") private var theme = Theme.system
    var body: some View {
        Picker("Appearance", selection: $theme) {
            ForEach(Theme.allCases, id: \.self) { option in
                Text(option == .system ? "System (automatic)" : option.rawValue.capitalized).tag(option)
            }
        }
    }
}
