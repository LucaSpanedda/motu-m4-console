import SwiftUI

/// Test section: generator and routing matrix. Lives only inside the app
/// and only while armed; nothing here touches the system configuration.
struct TestPanel: View {
    @Environment(ConsoleModel.self) private var model

    var body: some View {
        Surface(padding: 12) {
            VStack(alignment: .leading, spacing: 14) {
                generator
                Rectangle().fill(T.stroke).frame(height: 1)
                routing
                Rectangle().fill(T.stroke).frame(height: 1)
                arm
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    // MARK: Generator

    private var generator: some View {
        @Bindable var m = model
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Caption(text: "Generator")
                Spacer()
                Text("inside the app only").font(T.label(10, .regular)).foregroundStyle(T.text3)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                ForEach(GenMode.allCases) { g in
                    FlatButton(label: g.title, on: model.genMode == g, height: 24) { m.genMode = g }
                }
            }

            HStack(alignment: .top, spacing: 4) {
                Knob(title: "Freq", value: log(model.genFreq / 20) / log(1000), display: formatHz(model.genFreq),
                     defaultValue: log(50) / log(1000), enabled: model.genMode == .sine) {
                    m.genFreq = (20 * pow(1000, $0)).rounded()
                }
                Knob(title: "Level", value: (model.genLevelDb + 60) / 60,
                     display: String(format: "%.0f dBFS", model.genLevelDb), defaultValue: 36.0 / 60) {
                    m.genLevelDb = ($0 * 60 - 60).rounded()
                }
                Knob(title: "Sweep", value: (model.sweepSeconds - 2) / 28,
                     display: String(format: "%.0f s", model.sweepSeconds), defaultValue: 6.0 / 28,
                     enabled: model.genMode == .sweep) {
                    m.sweepSeconds = (2 + $0 * 28).rounded()
                }
                Knob(title: "Step", value: (model.cycleSeconds - 0.5) / 4.5,
                     display: String(format: "%.1f s", model.cycleSeconds), defaultValue: 1.0 / 4.5,
                     enabled: model.genMode == .cycle) {
                    m.cycleSeconds = ((0.5 + $0 * 4.5) * 10).rounded() / 10
                }
            }
            .frame(maxWidth: .infinity)
            HStack(spacing: 4) {
                ForEach([100.0, 440, 1000, 5000, 10000, 15000], id: \.self) { f in
                    FlatButton(label: f >= 1000 ? "\(Int(f / 1000))k" : "\(Int(f))",
                               on: model.genMode == .sine && model.genFreq == f, height: 20,
                               help: "Sine at \(formatHz(f))") {
                        m.genFreq = f
                        if m.genMode != .sine { m.genMode = .sine }
                    }
                }
            }
            HStack(spacing: 6) {
                rowLabel("Outputs")
                ForEach(0..<min(4, model.outs.count), id: \.self) { o in
                    FlatButton(label: "\(o + 1)", on: model.genTargets[o], onColor: T.pair(o + 1), width: 34) { m.genTargets[o].toggle() }
                }
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: Routing

    private var routing: some View {
        @Bindable var m = model
        let nIn = min(4, model.ins.filter { !$0.isLoopback }.count)
        let nOut = min(4, model.outs.count)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Caption(text: "Routing")
                Spacer()
                Text("input → output").font(T.label(10, .regular)).foregroundStyle(T.text3)
            }
            Grid(horizontalSpacing: 3, verticalSpacing: 3) {
                GridRow {
                    Color.clear.frame(width: 34, height: 14)
                    ForEach(0..<nOut, id: \.self) { o in
                        Text("Out \(o + 1)").font(T.label(9.5, .medium)).foregroundStyle(T.text2).frame(width: 54)
                    }
                }
                ForEach(0..<nIn, id: \.self) { i in
                    GridRow {
                        Text("In \(i + 1)").font(T.label(9.5, .medium)).foregroundStyle(T.text2)
                            .frame(width: 34, alignment: .leading)
                        ForEach(0..<nOut, id: \.self) { o in
                            let on = model.routes[i][o]
                            Button { m.routes[i][o].toggle() } label: {
                                Text(on ? String(format: "%.0f", model.routeLevelDb) : "")
                                    .font(T.num(10, .semibold))
                                    .foregroundStyle(T.accent)
                                    .frame(width: 54, height: 24)
                                    .background(RoundedRectangle(cornerRadius: 5).fill(on ? T.accent.opacity(0.16) : T.well))
                                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(on ? T.accent.opacity(0.6) : T.stroke))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            HStack(alignment: .center, spacing: 12) {
                Knob(title: "Gain", value: (model.routeLevelDb + 40) / 46,
                     display: String(format: "%.0f dB", model.routeLevelDb), defaultValue: 28.0 / 46) {
                    m.routeLevelDb = ($0 * 46 - 40).rounded()
                }
                FlatButton(label: "Clear", on: false, width: 60, height: 22, help: "Remove all routes") {
                    m.routes = Array(repeating: Array(repeating: false, count: 4), count: 4)
                }
                Spacer(minLength: 0)
            }
            Text("Mind feedback between microphones and speakers.")
                .font(T.label(10, .regular)).foregroundStyle(T.text3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Arm

    private var arm: some View {
        @Bindable var m = model
        let live = model.engine.running
        return VStack(alignment: .leading, spacing: 10) {
            Caption(text: "Test")
            HStack(spacing: 8) {
                Button { m.armed.toggle() } label: {
                    Text(model.armed ? "Armed" : "Arm")
                        .font(T.label(12, .semibold))
                        .foregroundStyle(model.armed ? Color.black : T.text)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(RoundedRectangle(cornerRadius: 6).fill(model.armed ? T.armed : T.raised))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(model.armed ? .clear : T.strokeStrong))
                }
                .buttonStyle(.plain)
                .disabled(!live)
                .keyboardShortcut(.space, modifiers: [])
                .help("Space: arm / disarm")
                FlatButton(label: "Stop all", on: false, width: 100, height: 34, help: "Esc") { model.panic() }
                    .keyboardShortcut(.escape, modifiers: [])
            }
            Text(live ? "Generator and routing play only while armed, and stop when the app quits." : "Audio not running.")
                .font(T.label(10, .regular)).foregroundStyle(T.text3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func rowLabel(_ s: String) -> some View {
        Text(s).font(T.label(10.5, .medium)).foregroundStyle(T.text2).frame(width: 62, alignment: .leading)
    }

    private func value(_ s: String) -> some View {
        Text(s).font(T.num(10.5, .medium)).foregroundStyle(T.text).frame(width: 62, alignment: .trailing)
    }
}
