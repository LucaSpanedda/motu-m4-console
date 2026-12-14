import AppKit
import SwiftUI

// MARK: - Meter

/// Segmented LED peak meter with peak-hold segment, -60 ... 0 dBFS.
struct MeterBar: View {
    let db: Float
    let hold: Float
    var width: CGFloat = 8
    var active: Bool = true

    static let range: Float = 60
    static func norm(_ db: Float) -> CGFloat { CGFloat(max(0, min(1, (db + range) / range))) }

    var body: some View {
        Canvas { ctx, size in
            let r = CGRect(origin: .zero, size: size)
            ctx.fill(Path(roundedRect: r, cornerRadius: 2), with: .color(T.well))
            let segH: CGFloat = 2, gap: CGFloat = 1.5
            let inner = r.insetBy(dx: 1, dy: 1)
            let count = max(1, Int((inner.height + gap) / (segH + gap)))
            let level = Self.norm(db)
            let holdN = Self.norm(hold)
            for i in 0..<count {
                let lo = CGFloat(i) / CGFloat(count)
                let hi = CGFloat(i + 1) / CGFloat(count)
                let y = inner.maxY - CGFloat(i + 1) * (segH + gap) + gap
                let seg = CGRect(x: inner.minX, y: y, width: inner.width, height: segH)
                let segDb = Float(hi) * Self.range - Self.range
                let color: Color = segDb > -3 ? T.mRed : (segDb > -12 ? T.mYellow : T.mGreen)
                let lit = active && lo < level
                let isHold = active && hold > -Self.range + 0.5 && lo < holdN && holdN <= hi
                ctx.fill(Path(roundedRect: seg, cornerRadius: 0.5),
                         with: .color(lit || isHold ? color : color.opacity(0.07)))
            }
        }
        .frame(width: width)
    }
}

/// dB scale matching MeterBar.
struct MeterScale: View {
    var marks: [Int] = [0, -6, -12, -20, -30, -40, -50, -60]
    var body: some View {
        GeometryReader { g in
            ForEach(marks, id: \.self) { m in
                Text(m == 0 ? "0" : "\(-m)")
                    .font(T.num(8, .regular))
                    .foregroundStyle(T.text3)
                    .frame(width: g.size.width, alignment: .trailing)
                    .position(x: g.size.width / 2, y: g.size.height * (1 - MeterBar.norm(Float(m))))
            }
        }
        .frame(width: 16)
    }
}

/// Numeric peak-hold readout; red when the channel clipped (click to reset).
struct PeakReadout: View {
    let hold: Float
    let clip: Bool
    var active: Bool = true
    var onReset: () -> Void = {}

    var body: some View {
        Button(action: onReset) {
            Text(active ? (hold > -69 ? formatDb(hold) : "−∞") : "—")
                .font(T.num(9.5, .semibold))
                .foregroundStyle(clip ? T.mRed : (hold > -3 ? T.mRed : T.text))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .frame(height: 20)
                .background(RoundedRectangle(cornerRadius: 5).fill(clip ? T.mRed.opacity(0.18) : T.well))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(clip ? T.mRed.opacity(0.7) : T.stroke, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help("Peak hold in dBFS · red = clipped · click to reset")
    }
}

// MARK: - Fader

/// Flat console fader (TotalMix-like) writing straight into the system volume.
struct Fader: View {
    let db: Float
    var accent: Color = T.blue
    let enabled: Bool
    let onChange: (Float) -> Void
    var onDrag: (Bool) -> Void = { _ in }

    private let marks: [Float] = [0, -6, -12, -20, -30, -40, -60]
    private let capH: CGFloat = 16
    private let capW: CGFloat = 30
    @State private var dragging = false
    @State private var startPos: Double = 0

    var body: some View {
        GeometryReader { g in
            let travel = max(1, g.size.height - capH)
            let pos = FaderLaw.pos(db)
            let capY = travel * (1 - pos)
            let x = g.size.width / 2
            ZStack(alignment: .topLeading) {
                ForEach(marks, id: \.self) { m in
                    let y = capH / 2 + travel * (1 - FaderLaw.pos(m))
                    Rectangle().fill(m == 0 ? T.text3 : T.stroke)
                        .frame(width: m == 0 ? 22 : 14, height: 1)
                        .position(x: x, y: y)
                }
                // track
                Capsule()
                    .fill(Color.black.opacity(0.85))
                    .frame(width: 3, height: travel)
                    .position(x: x, y: capH / 2 + travel / 2)
                // cap
                ZStack {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(enabled ? T.capFace : T.text3)
                        .shadow(color: .black.opacity(0.5), radius: 1.5, y: 1)
                    Rectangle().fill(Color.black.opacity(0.75)).frame(height: 1.5)
                }
                .frame(width: capW, height: capH)
                .position(x: x, y: capY + capH / 2)
                // value while dragging
                if dragging {
                    Text(formatDb(db))
                        .font(T.num(9.5, .semibold))
                        .foregroundStyle(T.text)
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4).fill(T.raised))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(accent.opacity(0.7)))
                        .fixedSize()
                        .position(x: x, y: max(9, capY - 11))
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        guard enabled else { return }
                        if !dragging {
                            dragging = true
                            onDrag(true)
                            // Grabbing the cap moves relatively; clicking the track jumps there.
                            let onCap = abs(v.startLocation.y - (capY + capH / 2)) < capH / 2 + 3
                            startPos = onCap ? pos : 1 - Double((v.startLocation.y - capH / 2) / travel)
                        }
                        let fine = NSEvent.modifierFlags.contains(.option) ? 0.2 : 1.0
                        let p = startPos - Double(v.translation.height / travel) * fine
                        onChange(FaderLaw.db(min(max(p, 0), 1)))
                    }
                    .onEnded { _ in dragging = false; onDrag(false) }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { if enabled { onChange(0) } })
        }
    }
}

/// Scale labels for the fader.
struct FaderScale: View {
    private let marks: [Float] = [0, -6, -12, -20, -30, -40, -60]
    private let capH: CGFloat = 16
    var body: some View {
        GeometryReader { g in
            let travel = max(1, g.size.height - capH)
            ForEach(marks, id: \.self) { m in
                Text(m == 0 ? "0" : "\(Int(-m))")
                    .font(T.num(8, m == 0 ? .semibold : .regular))
                    .foregroundStyle(m == 0 ? T.text2 : T.text3)
                    .frame(width: g.size.width, alignment: .trailing)
                    .position(x: g.size.width / 2, y: capH / 2 + travel * (1 - FaderLaw.pos(m)))
            }
            Text("∞").font(T.num(8)).foregroundStyle(T.text3)
                .frame(width: g.size.width, alignment: .trailing)
                .position(x: g.size.width / 2, y: capH / 2 + travel)
        }
        .frame(width: 14)
    }
}

// MARK: - Knob

/// Sober rotary knob: vertical drag, ⌥ for fine, double-click for the default.
struct Knob: View {
    let title: String
    let value: Double            // 0...1
    let display: String
    var accent: Color = T.accent
    var size: CGFloat = 46
    var defaultValue: Double = 0.5
    var enabled: Bool = true
    let onChange: (Double) -> Void

    @State private var dragging = false
    @State private var start: Double = 0

    var body: some View {
        VStack(spacing: 5) {
            Text(title.uppercased()).font(T.label(8.5, .bold)).tracking(1).foregroundStyle(T.text2)
            ZStack {
                arc(0, 1).stroke(T.well, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                arc(0, max(0.001, value)).stroke(enabled ? accent : T.text3, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                Circle().fill(T.raised).overlay(Circle().strokeBorder(T.strokeStrong, lineWidth: 1)).padding(7)
                Capsule().fill(enabled ? T.text : T.text3)
                    .frame(width: 2, height: size * 0.17)
                    .offset(y: -size * 0.17)
                    .rotationEffect(.degrees(-135 + 270 * value))
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    guard enabled else { return }
                    if !dragging { dragging = true; start = value }
                    let fine = NSEvent.modifierFlags.contains(.option) ? 0.2 : 1.0
                    onChange(min(max(start - Double(v.translation.height) / 160 * fine, 0), 1))
                }
                .onEnded { _ in dragging = false })
            .simultaneousGesture(TapGesture(count: 2).onEnded { if enabled { onChange(defaultValue) } })
            Text(display)
                .font(T.num(9.5, .medium))
                .foregroundStyle(dragging ? accent : T.text)
                .lineLimit(1)
                .fixedSize()
        }
        .frame(minWidth: 58)
        .opacity(enabled ? 1 : 0.45)
    }

    private func arc(_ a: Double, _ b: Double) -> Path {
        Path { p in
            p.addArc(center: CGPoint(x: size / 2, y: size / 2), radius: size / 2 - 2,
                     startAngle: .degrees(135 + 270 * a), endAngle: .degrees(135 + 270 * b), clockwise: false)
        }
    }
}
