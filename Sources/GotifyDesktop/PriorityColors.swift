import SwiftUI
import AppKit

struct PriorityThreshold: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var minimum: Int
    var red: Double
    var green: Double
    var blue: Double
    var color: Color { Color(red: red, green: green, blue: blue) }

    static func defaults(theme: Theme) -> [PriorityThreshold] {
        let colors: [Int]
        switch theme {
        case .dracula: colors = [0x8BE9FD, 0xFFB86C, 0xFF5555]
        case .alucard: colors = [0x036A96, 0xA34D14, 0xCB3A2A]
        default: colors = [0x477DBD, 0xDE911C, 0xD44040]
        }
        return zip([0, 5, 8], colors).map { level, hex in
            PriorityThreshold(minimum: level, red: Double(hex >> 16)/255,
                              green: Double((hex >> 8) & 255)/255, blue: Double(hex & 255)/255)
        }
    }
    static func decode(_ value: String, theme: Theme) -> [PriorityThreshold] {
        guard let data = value.data(using: .utf8), let decoded = try? JSONDecoder().decode([PriorityThreshold].self, from: data), !decoded.isEmpty else { return defaults(theme: theme) }
        return decoded
    }
}

struct PriorityThresholdEditor: View {
    @AppStorage("priorityThresholds") private var encoded = ""
    @Environment(\.theme) private var theme
    @State private var rows: [PriorityThreshold] = []
    var body: some View {
        VStack(alignment: .leading) {
            ForEach($rows) { $row in
                HStack {
                    Stepper("Priority ≥ \(row.minimum)", value: $row.minimum, in: 0...10)
                    ColorPicker("Color", selection: Binding(get: { row.color }, set: { color in
                        guard let value = NSColor(color).usingColorSpace(.deviceRGB) else { return }
                        row.red = value.redComponent; row.green = value.greenComponent; row.blue = value.blueComponent
                    }), supportsOpacity: false).labelsHidden()
                    Button(role: .destructive) { if rows.count > 1 { rows.removeAll { $0.id == row.id } } } label: { Image(systemName: "minus.circle") }.disabled(rows.count <= 1)
                }
            }
            HStack {
                Button("Add threshold") { rows.append(PriorityThreshold(minimum: 0, red: 0.5, green: 0.5, blue: 0.5)) }
                Button("Reset to theme default") { encoded = ""; rows = PriorityThreshold.defaults(theme: theme) }
            }
        }.onAppear { rows = PriorityThreshold.decode(encoded, theme: theme) }
        .onChange(of: theme) { _, _ in
            if encoded.isEmpty { rows = PriorityThreshold.defaults(theme: theme) }
        }
        .onChange(of: rows) { _, value in
            let defaults = PriorityThreshold.defaults(theme: theme)
            if encoded.isEmpty && value.elementsEqual(defaults, by: {
                $0.minimum == $1.minimum && $0.red == $1.red && $0.green == $1.green && $0.blue == $1.blue
            }) { return }
            if let data = try? JSONEncoder().encode(value), let string = String(data: data, encoding: .utf8) { encoded = string }
        }
    }
}

struct PriorityBadge: View {
    let priority: Int
    @AppStorage("priorityThresholds") private var encoded = ""
    @Environment(\.theme) private var theme
    var body: some View {
        let thresholds = PriorityThreshold.decode(encoded, theme: theme).sorted { $0.minimum > $1.minimum }
        let color = (thresholds.first { priority >= $0.minimum } ?? thresholds.last)?.color ?? .gray
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text("P\(priority)").font(.system(size: 10, weight: .bold, design: .rounded))
        }
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(color.opacity(0.16), in: Capsule())
        .accessibilityLabel("Priority \(priority)").help("Priority \(priority)")
    }
}
