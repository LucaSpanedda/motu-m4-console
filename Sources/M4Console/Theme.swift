import SwiftUI

/// Dark graphite with a Tokyo Night undertone; orange marks the test section,
/// blue / purple mark output pairs 1-2 / 3-4. No glows, soft corners, monospaced type.
enum T {
    static let bg = Color(hex: 0x0F1014)
    static let surface = Color(hex: 0x16171D)
    static let raised = Color(hex: 0x1F2129)
    static let well = Color(hex: 0x0A0B0E)
    static let stroke = Color(hex: 0x252731)
    static let strokeStrong = Color(hex: 0x343746)
    static let text = Color(hex: 0xD9DDEC)
    static let text2 = Color(hex: 0x8B91A8)
    static let text3 = Color(hex: 0x555A70)
    static let accent = Color(hex: 0xFF9E64)      // orange: test, generator, routing
    static let blue = Color(hex: 0x7AA2F7)
    static let purple = Color(hex: 0xBB9AF7)
    static let teal = Color(hex: 0x73DACA)
    static let cyan = Color(hex: 0x7DCFFF)
    static let mute = Color(hex: 0xF7768E)
    static let armed = Color(hex: 0xFF9E64)
    static let ok = Color(hex: 0x9ECE6A)
    static let mGreen = Color(hex: 0x9ECE6A)
    static let mYellow = Color(hex: 0xE0AF68)
    static let mRed = Color(hex: 0xF7768E)
    static let capFace = Color(hex: 0xD6D8E0)

    /// Colour of an output pair (1-2 blue, 3-4 purple).
    static func pair(_ ch: Int) -> Color { ch <= 2 ? blue : purple }

    static func label(_ size: CGFloat = 10, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
    static func num(_ size: CGFloat = 11, _ weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

func formatDb(_ db: Float, decimals: Int = 1) -> String {
    if !db.isFinite || db <= -100 { return "−∞" }
    if abs(db) < 0.05 { return "0.0" }
    let s = String(format: "%.\(decimals)f", abs(db))
    return db < 0 ? "−" + s : "+" + s
}

func formatHz(_ hz: Double) -> String {
    hz >= 1000 ? String(format: hz >= 10000 ? "%.1f kHz" : "%.2f kHz", hz / 1000) : String(format: "%.0f Hz", hz)
}

func formatRate(_ r: Double) -> String {
    let k = r / 1000
    return k == k.rounded() ? String(format: "%.0f kHz", k) : String(format: "%.1f kHz", k)
}

/// Small uppercase caption.
struct Caption: View {
    let text: String
    var color: Color = T.text
    var body: some View {
        Text(text.uppercased()).font(T.label(10, .bold)).tracking(2).foregroundStyle(color)
    }
}

/// Group caption above a set of strips, with a coloured tick.
struct GroupLabel: View {
    let text: String
    let note: String
    let color: Color
    var body: some View {
        HStack(spacing: 6) {
            Capsule().fill(color).frame(width: 3, height: 10)
            Text(text.uppercased()).font(T.label(9, .bold)).tracking(1.5).foregroundStyle(color)
            Text(note).font(T.label(9, .regular)).foregroundStyle(T.text3)
        }
        .lineLimit(1)
        .fixedSize()
    }
}

/// Card with soft corners and a hairline border.
struct Surface<Content: View>: View {
    var padding: CGFloat = 12
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(T.surface))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(T.stroke, lineWidth: 1))
    }
}

/// Tinted toggle button: translucent colour when on, quiet when off.
struct FlatButton: View {
    let label: String
    var systemImage: String? = nil
    let on: Bool
    var onColor: Color = T.accent
    var width: CGFloat? = nil
    var height: CGFloat = 22
    var help: String = ""
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let systemImage { Image(systemName: systemImage).font(.system(size: 10, weight: .semibold)) }
                if !label.isEmpty { Text(label).font(T.label(10, .semibold)) }
            }
            .foregroundStyle(on ? onColor : (hover ? T.text : T.text2))
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(on ? onColor.opacity(0.16) : (hover ? T.raised : T.raised.opacity(0.6))))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(on ? onColor.opacity(0.55) : T.stroke, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
        .animation(.easeOut(duration: 0.12), value: on)
    }
}
