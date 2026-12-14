import SwiftUI

/// Shared vertical metrics so meters line up across inputs and outputs.
enum StripMetrics {
    static let top: CGFloat = 20          // peak readout
    static let footer: CGFloat = 86       // value row + name plate + mute
    static let spacing: CGFloat = 8
}

struct NamePlate: View {
    let title: String
    let subtitle: String
    var tint: Color = T.text2
    var highlight: Color? = nil
    var body: some View {
        VStack(spacing: 1) {
            Text(title).font(T.label(11, .bold)).foregroundStyle(T.text)
            Text(subtitle).font(T.label(8.5, .regular)).foregroundStyle(tint)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 30)
        .overlay(alignment: .bottom) {
            Rectangle().fill(highlight ?? .clear).frame(height: 2)
        }
    }
}

/// Output strip: post-fader meter of the real output signal, system volume fader, mute.
struct OutputStrip: View {
    @Environment(ConsoleModel.self) private var model
    let ch: OutChannel
    let slot: Int

    private var subtitle: String {
        switch ch.index {
        case 1: return "Main L"
        case 2: return "Main R"
        default: return "Line \(ch.index)"
        }
    }

    var body: some View {
        let meters = model.meters
        let db = slot < meters.outDb.count ? meters.outDb[slot] : -70
        let hold = slot < meters.outHold.count ? meters.outHold[slot] : -70
        let clip = slot < meters.outClip.count && meters.outClip[slot]
        let live = model.tapRunning
        let cycling = model.armed && model.genMode == .cycle && meters.cycleIndex == slot
        VStack(spacing: StripMetrics.spacing) {
            PeakReadout(hold: hold, clip: clip, active: live) { meters.clearOutClip(slot) }
                .frame(height: StripMetrics.top)
            HStack(spacing: 4) {
                FaderScale()
                Fader(db: ch.db, accent: T.pair(ch.index), enabled: ch.hasVolume,
                      onChange: { model.setOut(ch.index, db: $0) },
                      onDrag: { d in
                          if d { model.draggingOut.insert(ch.index) } else { model.draggingOut.remove(ch.index) }
                      })
                    .frame(width: 34)
                MeterBar(db: db, hold: hold, width: 7, active: live)
                    .help("Post-fader level of everything the Mac sends to this output")
            }
            .frame(maxHeight: .infinity)
            VStack(spacing: 6) {
                Text(ch.hasVolume ? formatDb(ch.db) : "fixed")
                    .font(T.num(11, .semibold))
                    .foregroundStyle(ch.mute ? T.mute : T.text)
                    .frame(maxWidth: .infinity, minHeight: 20)
                    .background(RoundedRectangle(cornerRadius: 5).fill(T.well))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(T.stroke))
                NamePlate(title: "Out \(ch.index)", subtitle: subtitle, tint: T.pair(ch.index), highlight: cycling ? T.armed : nil)
                FlatButton(label: "M", on: ch.mute, onColor: T.mute, height: 22,
                           help: "Mute output \(ch.index) (system)") { model.setOutMute(ch.index, !ch.mute) }
                    .disabled(!ch.hasMute)
            }
            .frame(height: StripMetrics.footer)
        }
        .frame(width: 70)
    }
}

/// Input strip: peak meter with numeric peak hold, system mute.
struct InputStrip: View {
    @Environment(ConsoleModel.self) private var model
    let ch: InChannel
    let slot: Int

    private var title: String {
        if ch.isLoopback {
            let side = ch.name.hasSuffix("1") ? "L" : (ch.name.hasSuffix("2") ? "R" : "")
            return (ch.name.localizedCaseInsensitiveContains("mix") ? "Mix " : "Loop ") + side
        }
        return "In \(ch.index)"
    }
    private var subtitle: String {
        if ch.isLoopback { return ch.name.localizedCaseInsensitiveContains("mix") ? "Out+In" : "Out 1–2" }
        return ch.index <= 2 ? "Mic/Inst" : "Line"
    }

    var body: some View {
        let meters = model.meters
        let db = slot < meters.inDb.count ? meters.inDb[slot] : -70
        let hold = slot < meters.inHold.count ? meters.inHold[slot] : -70
        let clip = slot < meters.inClip.count && meters.inClip[slot]
        let live = model.engine.running && !ch.mute
        VStack(spacing: StripMetrics.spacing) {
            PeakReadout(hold: hold, clip: clip, active: live) { meters.clearClip(slot) }
                .frame(height: StripMetrics.top)
            MeterBar(db: db, hold: hold, width: 10, active: live)
                .frame(maxHeight: .infinity)
            VStack(spacing: 6) {
                Color.clear.frame(height: 20)
                NamePlate(title: title, subtitle: subtitle, tint: ch.isLoopback ? T.teal : (ch.index <= 2 ? T.cyan : T.ok))
                    .help(ch.name)
                FlatButton(label: "M", on: ch.mute, onColor: T.mute, height: 22,
                           help: "Mute \(ch.name) (system, every app)") { model.setInMute(ch.index, !ch.mute) }
                    .disabled(!ch.hasMute)
            }
            .frame(height: StripMetrics.footer)
        }
        .frame(width: 44)
    }
}

/// Scale column aligned with the strips' meters.
struct StripScale: View {
    var body: some View {
        VStack(spacing: StripMetrics.spacing) {
            Color.clear.frame(height: StripMetrics.top)
            MeterScale().frame(maxHeight: .infinity)
            Color.clear.frame(height: StripMetrics.footer)
        }
    }
}
