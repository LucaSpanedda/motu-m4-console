import AppKit
import SwiftUI

struct ContentView: View {
    @Environment(ConsoleModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            Toolbar()
            if model.device == nil {
                Disconnected()
            } else {
                VStack(spacing: 10) {
                    if model.micDenied {
                        Banner(text: "Microphone access is off: input meters and tests are disabled. Volumes and mutes still work.",
                               action: "Open Privacy Settings") { model.openMicPrivacy() }
                    }
                    if let err = model.engineError { Banner(text: "Audio not started: \(err)") }
                    if let err = model.tapError { Banner(text: "Output meters unavailable: \(err)") }
                    HStack(alignment: .top, spacing: 10) {
                        inputs
                        outputs
                        if model.showTest {
                            TestPanel()
                                .frame(minWidth: 300, maxWidth: .infinity)
                                .frame(maxHeight: .infinity, alignment: .top)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
                .padding(10)
            }
            StatusBar()
        }
        .background(T.bg)
        .animation(.easeOut(duration: 0.18), value: model.showTest)
    }

    private var inputs: some View {
        let physical = model.ins.enumerated().filter { !$0.element.isLoopback }
        let loop = model.ins.enumerated().filter { $0.element.isLoopback }
        return Surface {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Caption(text: "Inputs")
                    Text("to the Mac · gain on the front knobs").font(T.label(9.5, .regular)).foregroundStyle(T.text3)
                }
                HStack(alignment: .top, spacing: 6) {
                    StripScale().padding(.top, 18)
                    VStack(alignment: .leading, spacing: 6) {
                        GroupLabel(text: "Analog", note: "jacks", color: T.cyan)
                        HStack(alignment: .top, spacing: 6) {
                            ForEach(physical, id: \.element.id) { slot, ch in InputStrip(ch: ch, slot: slot) }
                        }
                    }
                    if !loop.isEmpty {
                        Rectangle().fill(T.stroke).frame(width: 1).padding(.horizontal, 5)
                        VStack(alignment: .leading, spacing: 6) {
                            GroupLabel(text: "Loopback", note: "→ Mac", color: T.teal)
                                .help("Driver channels, inputs only: a copy of what the Mac sends to outputs 1-2 (Loop), and the same plus the live inputs (Mix). They never reach the outputs; recording and monitoring them in the same app makes a feedback loop.")
                            HStack(alignment: .top, spacing: 6) {
                                ForEach(loop, id: \.element.id) { slot, ch in InputStrip(ch: ch, slot: slot) }
                            }
                        }
                    }
                }
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var outputs: some View {
        Surface {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Caption(text: "Outputs")
                        .help("From the Mac. Faders and mutes are the system volume of each output: they apply to every app.")
                    Spacer()
                    ForEach(0..<(model.outs.count / 2), id: \.self) { p in
                        let on = p < model.linkPairs.count && model.linkPairs[p]
                        FlatButton(label: "\(p * 2 + 1)–\(p * 2 + 2)", systemImage: "link", on: on, width: 56, height: 20,
                                   help: "Link outputs \(p * 2 + 1)–\(p * 2 + 2) as a stereo pair") { model.toggleLink(pair: p) }
                    }
                }
                if model.outs.count >= 4 {
                    HStack(spacing: 0) {
                        GroupLabel(text: "Main", note: "1–2", color: T.blue).frame(width: 146, alignment: .leading)
                        Spacer().frame(width: 21)
                        GroupLabel(text: "Line", note: "3–4", color: T.purple)
                        Spacer(minLength: 0)
                    }
                    .padding(.bottom, -4)
                }
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(model.outs.enumerated()), id: \.element.id) { slot, ch in
                        OutputStrip(ch: ch, slot: slot)
                        if slot + 1 < model.outs.count {
                            if slot % 2 == 1 {
                                Rectangle().fill(T.stroke).frame(width: 1).padding(.horizontal, 10)
                            } else {
                                Spacer().frame(width: 6)
                            }
                        }
                    }
                }
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

// MARK: - Toolbar

private struct Toolbar: View {
    @Environment(ConsoleModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            AppMark().frame(width: 18, height: 18)
            Text("Motu M4 Console").font(.system(size: 13, weight: .semibold)).foregroundStyle(T.text)
            if let d = model.device {
                divider
                HStack(spacing: 6) {
                    Circle().fill(T.ok).frame(width: 6, height: 6)
                    Text("MOTU \(d.name)").font(T.label(11.5, .medium)).foregroundStyle(T.text)
                }
                divider
                Menu {
                    ForEach(model.availableRates, id: \.self) { r in
                        Button { model.setSampleRate(r) } label: {
                            if r == model.sampleRate { Label(formatRate(r), systemImage: "checkmark") } else { Text(formatRate(r)) }
                        }
                    }
                } label: {
                    Text(formatRate(model.sampleRate)).font(T.num(11, .medium)).foregroundStyle(T.text)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Sample rate of the M4 (system setting)")
                LatencyMenu()
                Spacer()
                FlatButton(label: "Default In", systemImage: model.isDefaultInput ? "checkmark" : nil,
                           on: false, width: 92, height: 22,
                           help: "Use the M4 as the Mac default input") { model.makeDefaultInput() }
                FlatButton(label: "Default Out", systemImage: model.isDefaultOutput ? "checkmark" : nil,
                           on: false, width: 100, height: 22,
                           help: "Use the M4 as the Mac default output") { model.makeDefaultOutput() }
                PresetMenu()
                FlatButton(label: "", systemImage: "pianokeys", on: false, width: 28, height: 22,
                           help: "Open Audio MIDI Setup") { model.openAudioMIDISetup() }
                FlatButton(label: "Test", systemImage: "waveform", on: model.showTest,
                           onColor: model.armed ? T.armed : T.accent, width: 70, height: 22,
                           help: "Show the generator and test routing") { model.showTest.toggle() }
            } else {
                Spacer()
            }
        }
        .padding(.leading, 78)   // traffic lights
        .padding(.trailing, 12)
        .frame(height: 40)
        .background(T.surface)
        .overlay(alignment: .bottom) { Rectangle().fill(T.stroke).frame(height: 1) }
    }

    private var divider: some View { Rectangle().fill(T.stroke).frame(width: 1, height: 16) }
}

/// Latency readout with the app's own buffer choice and a round-trip table.
private struct LatencyMenu: View {
    @Environment(ConsoleModel.self) private var model
    var body: some View {
        let sizes = [32, 64, 128, 256, 512, 1024, 2048].filter { model.bufferRange.contains($0) }
        Menu {
            Section("Round trip at \(formatRate(model.sampleRate)), analog in → app → analog out") {
                ForEach(sizes, id: \.self) { b in
                    Button { model.setAppBuffer(b) } label: {
                        let t = String(format: "%d samples — %.2f ms", b, model.roundTripMs(buffer: b))
                        if b == model.appBuffer { Label(t, systemImage: "checkmark") } else { Text(t) }
                    }
                }
            }
            Section("Driver: \(model.inLatency) in + \(model.outLatency) out samples, fixed") {}
            Section("Every app sets its own buffer. ✓ = Motu M4 Console's, used by test routing.") {}
        } label: {
            Text(String(format: "%d smp · %.1f ms", model.appBuffer, model.roundTripMs(buffer: model.appBuffer)))
                .font(T.num(11, .medium)).foregroundStyle(T.text2)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("Round-trip latency of the M4 at this buffer size")
    }
}

private struct PresetMenu: View {
    @Environment(ConsoleModel.self) private var model
    var body: some View {
        Menu {
            if model.presets.isEmpty { Text("No saved presets") }
            ForEach(model.presets) { p in Button(p.name) { model.apply(p) } }
            Divider()
            Button("Save Current Configuration…") { model.promptSavePreset() }
            if !model.presets.isEmpty {
                Menu("Delete") { ForEach(model.presets) { p in Button(p.name) { model.deletePreset(p) } } }
            }
        } label: {
            HStack(spacing: 4) {
                Text("Presets").font(T.label(10.5, .semibold))
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
            }
            .foregroundStyle(T.text2)
            .frame(width: 80, height: 22)
            .background(RoundedRectangle(cornerRadius: 5).fill(T.raised.opacity(0.7)))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(T.stroke))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }
}

private struct StatusBar: View {
    @Environment(ConsoleModel.self) private var model
    var body: some View {
        HStack(spacing: 14) {
            Text("Volumes, mutes and sample rate are system settings: they stay as set after quitting.")
            if model.armed { Text("Test armed").foregroundStyle(T.armed) }
            Spacer()
            Text("Double-click fader: 0 dB  ·  ⌥-drag: fine")
        }
        .font(T.label(10, .regular))
        .foregroundStyle(T.text3)
        .padding(.horizontal, 12)
        .frame(height: 24)
        .background(T.surface)
        .overlay(alignment: .top) { Rectangle().fill(T.stroke).frame(height: 1) }
    }
}

private struct Disconnected: View {
    var body: some View {
        VStack(spacing: 10) {
            Spacer()
            AppMark().frame(width: 56, height: 56).opacity(0.7)
            Text("M4 not connected").font(.system(size: 15, weight: .semibold)).foregroundStyle(T.text)
            Text("Connect the MOTU M4 via USB. It is detected automatically.")
                .font(T.label(11, .regular)).foregroundStyle(T.text2)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct Banner: View {
    let text: String
    var action: String? = nil
    var onAction: () -> Void = {}
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(T.armed).font(.system(size: 11))
            Text(text).font(T.label(11, .regular)).foregroundStyle(T.text)
            Spacer()
            if let action { FlatButton(label: action, on: false, width: 160, action: onAction) }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 6).fill(T.surface))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(T.stroke))
    }
}

/// The app icon (the M Series "M" when built with the MOTU driver installed).
struct AppMark: View {
    var body: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
    }
}
