import AVFoundation
import AppKit
import CoreAudio
import Foundation
import Observation

/// One output channel: volume and mute are the system (HAL) controls of the driver,
/// the same ones shown in Audio MIDI Setup.
struct OutChannel: Identifiable {
    let index: Int            // 1-based HAL element
    var name: String
    var hasVolume: Bool
    var hasMute: Bool
    var db: Float             // -inf ... 0
    var mute: Bool
    var id: Int { index }
}

struct InChannel: Identifiable {
    let index: Int
    var name: String
    var hasMute: Bool
    var mute: Bool
    var id: Int { index }
    var isLoopback: Bool { name.localizedCaseInsensitiveContains("loopback") }
}

struct Preset: Codable, Identifiable, Equatable {
    var name: String
    var outDb: [Float]
    var outMute: [Bool]
    var inMute: [Bool]
    var linkPairs: [Bool]
    var id: String { name }
}

/// Fader law: position 0...1 <-> dB. Bottom of the travel is -inf.
enum FaderLaw {
    static let floorDb: Float = -72
    static func db(_ p: Double) -> Float {
        if p <= 0.004 { return -.infinity }
        let q = 1 - min(max(p, 0), 1)
        return FaderLaw.floorDb * Float(q * q)
    }
    static func pos(_ db: Float) -> Double {
        if !db.isFinite || db <= floorDb { return 0 }
        return 1 - Double((min(db, 0) / floorDb)).squareRoot()
    }
}

@MainActor
@Observable
final class ConsoleModel {
    // Device and system state
    var device: DeviceInfo?
    var outs: [OutChannel] = []
    var ins: [InChannel] = []
    var sampleRate: Double = 0
    var availableRates: [Double] = []
    var isDefaultOutput = false
    var isDefaultInput = false
    var linkPairs: [Bool] = [false, false, false, false]

    // Latency (frames). Driver side = latency + safety offset + stream latency.
    var inLatency = 0
    var outLatency = 0
    var appBuffer = 0
    var bufferRange: ClosedRange<Int> = 32...4096
    /// Analog in -> analog out through an app running with `buffer` frames.
    func roundTripMs(buffer: Int) -> Double {
        guard sampleRate > 0 else { return 0 }
        return Double(inLatency + outLatency + 2 * buffer) / sampleRate * 1000
    }
    var draggingOut: Set<Int> = []

    // Output metering (process tap on the M4 output stream)
    var tapError: String?
    var tapRunning = false
    var showTest = UserDefaults.standard.object(forKey: "showTest") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showTest, forKey: "showTest") }
    }

    // Engine / permissions
    var engineError: String?
    var micDenied = false
    var audioEnabled = !CommandLine.arguments.contains("--no-audio")

    // Test section (lives only inside the app)
    var armed = false { didSet { pushTest() } }
    var genMode: GenMode = .off { didSet { pushTest() } }
    var genFreq: Double = 1000 { didSet { pushTest() } }
    var genLevelDb: Double = -24 { didSet { pushTest() } }
    var genTargets: [Bool] = [true, true, false, false] { didSet { pushTest() } }
    var routes: [[Bool]] = Array(repeating: Array(repeating: false, count: 4), count: 4) { didSet { pushTest() } }
    var routeLevelDb: Double = -12 { didSet { pushTest() } }
    var cycleSeconds: Double = 1.5 { didSet { pushTest() } }
    var sweepSeconds: Double = 8 { didSet { pushTest() } }

    // Presets
    var presets: [Preset] = []

    let engine = AudioEngine()
    let tap = OutputTap()
    let meters = Meters()
    private let deviceListeners = ListenerBag()
    private let systemListeners = ListenerBag()
    private var meterTimer: Timer?

    init() {
        loadPresets()
        systemListeners.add(CA.system, CA.addr(kAudioHardwarePropertyDevices)) { [weak self] in
            self?.scanForDevice()
        }
        systemListeners.add(CA.system, CA.addr(kAudioHardwarePropertyDefaultOutputDevice)) { [weak self] in
            self?.readDefaults()
        }
        systemListeners.add(CA.system, CA.addr(kAudioHardwarePropertyDefaultInputDevice)) { [weak self] in
            self?.readDefaults()
        }
        scanForDevice()
        meterTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickMeters() }
        }
    }

    // MARK: Device discovery

    func scanForDevice() {
        let found = DeviceInfo.findM4()
        if found?.id == device?.id, found != nil { return }
        detach()
        device = found
        if found != nil { attach() }
    }

    private func attach() {
        guard let d = device else { return }
        readAll()
        let refresh: () -> Void = { [weak self] in self?.readChannels() }
        for o in outs {
            deviceListeners.add(d.id, CA.addr(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, UInt32(o.index)), refresh)
            deviceListeners.add(d.id, CA.addr(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, UInt32(o.index)), refresh)
        }
        for i in ins {
            deviceListeners.add(d.id, CA.addr(kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput, UInt32(i.index)), refresh)
        }
        deviceListeners.add(d.id, CA.addr(kAudioDevicePropertyNominalSampleRate)) { [weak self] in
            self?.readRate()
            self?.restartEngine()
            self?.startTap()
        }
        deviceListeners.add(d.id, CA.addr(kAudioDevicePropertyDeviceIsAlive)) { [weak self] in
            self?.scanForDevice()
        }
        startEngine()
        startTap()
    }

    /// The first start waits for the "System Audio Recording" permission, so it runs off the main thread.
    func startTap() {
        guard audioEnabled, let d = device else { return }
        let tap = self.tap
        let uid = d.uid
        DispatchQueue.global(qos: .userInitiated).async {
            let err = tap.start(deviceUID: uid)
            let running = tap.running
            let channels = tap.channels
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.tapError = err
                self.tapRunning = running
            }
        }
    }

    private func detach() {
        engine.stop()
        tap.stop()
        tapRunning = false
        deviceListeners.removeAll()
        device = nil
        outs = []
        ins = []
        meters.reset(inputs: 0, outputs: 0)
    }

    // MARK: Reading system state

    private func readAll() {
        readChannels()
        readRate()
        readDefaults()
        if let d = device { meters.reset(inputs: ins.count, outputs: outs.count); _ = d }
    }

    func readChannels() {
        guard let d = device else { return }
        var newOuts: [OutChannel] = []
        for ch in 1...max(d.outputCount, 1) where ch <= d.outputCount {
            let el = UInt32(ch)
            let name = CA.string(d.id, CA.addr(kAudioObjectPropertyElementName, kAudioObjectPropertyScopeOutput, el)) ?? "Out \(ch)"
            let volA = CA.addr(kAudioDevicePropertyVolumeDecibels, kAudioObjectPropertyScopeOutput, el)
            let muteA = CA.addr(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, el)
            let hasVol = CA.has(d.id, volA)
            let hasMute = CA.has(d.id, muteA)
            var db: Float = 0
            if hasVol {
                let scalar = CA.get(d.id, CA.addr(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, el), Float32(1)) ?? 1
                db = scalar <= 0.0001 ? -.infinity : (CA.get(d.id, volA, Float32(0)) ?? 0)
            }
            let mute = hasMute ? ((CA.get(d.id, muteA, UInt32(0)) ?? 0) != 0) : false
            var oc = OutChannel(index: ch, name: name, hasVolume: hasVol, hasMute: hasMute, db: db, mute: mute)
            // Keep the value under the user's finger while dragging (avoid listener echo jitter).
            if draggingOut.contains(ch), let old = outs.first(where: { $0.index == ch }) { oc.db = old.db }
            newOuts.append(oc)
        }
        var newIns: [InChannel] = []
        for ch in 1...max(d.inputCount, 1) where ch <= d.inputCount {
            let el = UInt32(ch)
            let name = CA.string(d.id, CA.addr(kAudioObjectPropertyElementName, kAudioObjectPropertyScopeInput, el)) ?? "In \(ch)"
            let muteA = CA.addr(kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput, el)
            let hasMute = CA.has(d.id, muteA)
            let mute = hasMute ? ((CA.get(d.id, muteA, UInt32(0)) ?? 0) != 0) : false
            newIns.append(InChannel(index: ch, name: name, hasMute: hasMute, mute: mute))
        }
        outs = newOuts
        ins = newIns
    }

    func readLatency() {
        guard let d = device else { return }
        func side(_ scope: AudioObjectPropertyScope) -> Int {
            let lat = CA.get(d.id, CA.addr(kAudioDevicePropertyLatency, scope), UInt32(0)) ?? 0
            let safety = CA.get(d.id, CA.addr(kAudioDevicePropertySafetyOffset, scope), UInt32(0)) ?? 0
            let streams = CA.array(d.id, CA.addr(kAudioDevicePropertyStreams, scope), AudioObjectID(0))
            let stream = streams.first.flatMap { CA.get($0, CA.addr(kAudioStreamPropertyLatency), UInt32(0)) } ?? 0
            return Int(lat + safety + stream)
        }
        inLatency = side(kAudioObjectPropertyScopeInput)
        outLatency = side(kAudioObjectPropertyScopeOutput)
        appBuffer = Int(CA.get(d.id, CA.addr(kAudioDevicePropertyBufferFrameSize), UInt32(0)) ?? 0)
        if let r = CA.get(d.id, CA.addr(kAudioDevicePropertyBufferFrameSizeRange),
                          AudioValueRange(mMinimum: 0, mMaximum: 0)), r.mMaximum > 0 {
            bufferRange = Int(r.mMinimum)...Int(r.mMaximum)
        }
    }

    /// Buffer size of this app's own I/O (each Core Audio client sets its own).
    func setAppBuffer(_ frames: Int) {
        guard let d = device else { return }
        CA.set(d.id, CA.addr(kAudioDevicePropertyBufferFrameSize), UInt32(frames))
        restartEngine()
        readLatency()
    }

    private func readRate() {
        guard let d = device else { return }
        sampleRate = CA.get(d.id, CA.addr(kAudioDevicePropertyNominalSampleRate), Float64(0)) ?? 0
        let ranges = CA.array(d.id, CA.addr(kAudioDevicePropertyAvailableNominalSampleRates),
                              AudioValueRange(mMinimum: 0, mMaximum: 0))
        let common: [Double] = [44100, 48000, 88200, 96000, 176400, 192000]
        availableRates = common.filter { r in ranges.contains { r >= $0.mMinimum && r <= $0.mMaximum } }
        readLatency()
    }

    func readDefaults() {
        guard let d = device else { isDefaultInput = false; isDefaultOutput = false; return }
        isDefaultOutput = CA.get(CA.system, CA.addr(kAudioHardwarePropertyDefaultOutputDevice), AudioObjectID(0)) == d.id
        isDefaultInput = CA.get(CA.system, CA.addr(kAudioHardwarePropertyDefaultInputDevice), AudioObjectID(0)) == d.id
    }

    // MARK: Writing system state

    func setOut(_ ch: Int, db: Float, fromLink: Bool = false) {
        guard let d = device, let i = outs.firstIndex(where: { $0.index == ch }), outs[i].hasVolume else { return }
        outs[i].db = db
        let el = UInt32(ch)
        if db.isFinite {
            CA.set(d.id, CA.addr(kAudioDevicePropertyVolumeDecibels, kAudioObjectPropertyScopeOutput, el), Float32(db))
        } else {
            CA.set(d.id, CA.addr(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, el), Float32(0))
        }
        if !fromLink, let mate = pairMate(ch), linkPairs[(ch - 1) / 2] {
            setOut(mate, db: db, fromLink: true)
        }
    }

    func setOutMute(_ ch: Int, _ on: Bool, fromLink: Bool = false) {
        guard let d = device, let i = outs.firstIndex(where: { $0.index == ch }), outs[i].hasMute else { return }
        outs[i].mute = on
        CA.set(d.id, CA.addr(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, UInt32(ch)), UInt32(on ? 1 : 0))
        if !fromLink, let mate = pairMate(ch), linkPairs[(ch - 1) / 2] {
            setOutMute(mate, on, fromLink: true)
        }
    }

    func setInMute(_ ch: Int, _ on: Bool) {
        guard let d = device, let i = ins.firstIndex(where: { $0.index == ch }), ins[i].hasMute else { return }
        ins[i].mute = on
        CA.set(d.id, CA.addr(kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput, UInt32(ch)), UInt32(on ? 1 : 0))
    }

    func toggleLink(pair: Int) {
        guard pair < linkPairs.count else { return }
        linkPairs[pair].toggle()
        // On link, the right channel follows the left one.
        let left = pair * 2 + 1
        if linkPairs[pair], let l = outs.first(where: { $0.index == left }) {
            setOut(left, db: l.db)
            setOutMute(left, l.mute)
        }
    }

    private func pairMate(_ ch: Int) -> Int? {
        let mate = ch % 2 == 1 ? ch + 1 : ch - 1
        return outs.contains(where: { $0.index == mate }) ? mate : nil
    }

    func setSampleRate(_ r: Double) {
        guard let d = device else { return }
        CA.set(d.id, CA.addr(kAudioDevicePropertyNominalSampleRate), Float64(r))
    }

    func makeDefaultOutput() {
        guard let d = device else { return }
        CA.set(CA.system, CA.addr(kAudioHardwarePropertyDefaultOutputDevice), d.id)
        CA.set(CA.system, CA.addr(kAudioHardwarePropertyDefaultSystemOutputDevice), d.id)
        readDefaults()
    }

    func makeDefaultInput() {
        guard let d = device else { return }
        CA.set(CA.system, CA.addr(kAudioHardwarePropertyDefaultInputDevice), d.id)
        readDefaults()
    }

    func openAudioMIDISetup() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Audio MIDI Setup.app"))
    }

    // MARK: Engine

    func startEngine() {
        guard audioEnabled, let d = device else { return }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            micDenied = false
            engineError = engine.start(device: d, sampleRate: sampleRate > 0 ? sampleRate : 48000)
            meters.reset(inputs: ins.count, outputs: outs.count)
            pushTest()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { ok in
                DispatchQueue.main.async { [weak self] in
                    self?.micDenied = !ok
                    if ok { self?.startEngine() }
                }
            }
        default:
            micDenied = true
        }
    }

    func restartEngine() {
        guard engine.running || device != nil else { return }
        engine.stop()
        startEngine()
    }

    func openMicPrivacy() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Copies the test parameters to the audio thread.
    func pushTest() {
        let s = engine.state
        s.armed.pointee = armed ? 1 : 0
        s.genMode.pointee = genMode.rawValue
        s.genFreq.pointee = Float(genFreq)
        s.genLevel.pointee = Float(pow(10, genLevelDb / 20))
        s.cycleSeconds.pointee = Float(cycleSeconds)
        s.sweepSeconds.pointee = Float(sweepSeconds)
        for o in 0..<DSPState.maxCh {
            s.genMask[o] = (o < genTargets.count && genTargets[o]) ? 1 : 0
        }
        let rl = Float(pow(10, routeLevelDb / 20))
        for i in 0..<DSPState.routedInputs {
            for o in 0..<DSPState.maxCh {
                let on = i < routes.count && o < routes[i].count && routes[i][o]
                s.route[i * DSPState.maxCh + o] = on ? rl : 0
            }
        }
    }

    /// Stops every test signal at once.
    func panic() {
        armed = false
        genMode = .off
        routes = Array(repeating: Array(repeating: false, count: 4), count: 4)
    }

    private func tickMeters() {
        let s = engine.state
        meters.cycleIndex = Int(s.cycleIndex.pointee)
        // Post-fader: the tap sees the mix before the device volume.
        let gains = outs.map { o -> Float in
            if o.mute { return 0 }
            return o.hasVolume ? (o.db.isFinite ? powf(10, o.db / 20) : 0) : 1
        }
        meters.update(inPeaks: s.inPeak, nIn: ins.count, outPeaks: tap.peaks, nOut: outs.count, outGains: gains)
    }

    // MARK: Presets

    private var presetsURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Motu M4 Console", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("presets.json")
    }

    private func loadPresets() {
        guard let data = try? Data(contentsOf: presetsURL),
              let list = try? JSONDecoder().decode([Preset].self, from: data) else { return }
        presets = list
    }

    private func savePresets() {
        if let data = try? JSONEncoder().encode(presets) { try? data.write(to: presetsURL) }
    }

    func saveCurrent(as name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        // -inf is stored as a large negative number (JSON has no infinity).
        let p = Preset(name: trimmed,
                       outDb: outs.map { $0.db.isFinite ? $0.db : -200 },
                       outMute: outs.map(\.mute),
                       inMute: ins.map(\.mute),
                       linkPairs: linkPairs)
        presets.removeAll { $0.name == trimmed }
        presets.append(p)
        presets.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        savePresets()
    }

    func apply(_ p: Preset) {
        linkPairs = p.linkPairs + Array(repeating: false, count: max(0, 4 - p.linkPairs.count))
        for (i, db) in p.outDb.enumerated() where i < outs.count {
            setOut(outs[i].index, db: db <= -199 ? -.infinity : db, fromLink: true)
        }
        for (i, m) in p.outMute.enumerated() where i < outs.count { setOutMute(outs[i].index, m, fromLink: true) }
        for (i, m) in p.inMute.enumerated() where i < ins.count { setInMute(ins[i].index, m) }
    }

    func deletePreset(_ p: Preset) {
        presets.removeAll { $0 == p }
        savePresets()
    }

    func promptSavePreset() {
        let alert = NSAlert()
        alert.messageText = "Save configuration"
        alert.informativeText = "Volumes and mutes of inputs and outputs."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = "Preset name (e.g. Studio, Concert)"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn { saveCurrent(as: field.stringValue) }
    }
}

/// Meter ballistics, kept in its own observable so only meters redraw at 30 Hz.
@MainActor
@Observable
final class Meters {
    var inDb: [Float] = []
    var inHold: [Float] = []
    var inClip: [Bool] = []
    var outDb: [Float] = []
    var outHold: [Float] = []
    var outClip: [Bool] = []
    var cycleIndex = -1
    private var inHoldAge: [Int] = []
    private var outHoldAge: [Int] = []

    static let floor: Float = -70

    func reset(inputs: Int, outputs: Int) {
        inDb = Array(repeating: Self.floor, count: inputs)
        inHold = inDb
        inClip = Array(repeating: false, count: inputs)
        inHoldAge = Array(repeating: 0, count: inputs)
        outDb = Array(repeating: Self.floor, count: outputs)
        outHold = outDb
        outClip = Array(repeating: false, count: outputs)
        outHoldAge = Array(repeating: 0, count: outputs)
    }

    func clearClip(_ i: Int) {
        if i < inClip.count { inClip[i] = false }
        if i < inHold.count { inHold[i] = Self.floor }
    }
    func clearOutClip(_ i: Int) {
        if i < outClip.count { outClip[i] = false }
        if i < outHold.count { outHold[i] = Self.floor }
    }

    func update(inPeaks: UnsafeMutablePointer<Float>, nIn: Int, outPeaks: UnsafeMutablePointer<Float>, nOut: Int, outGains: [Float]) {
        if inDb.count != nIn || outDb.count != nOut { reset(inputs: nIn, outputs: nOut) }
        let fall: Float = 26.0 / 30.0     // dB per frame (26 dB/s)
        func step(_ peak: Float, _ cur: inout Float, _ hold: inout Float, _ age: inout Int) {
            let db = peak > 0 ? max(20 * log10f(peak), Self.floor) : Self.floor
            cur = max(db, cur - fall)
            if db >= hold { hold = db; age = 0 } else {
                age += 1
                if age > 45 { hold = max(hold - fall * 0.6, cur) }
            }
        }
        for i in 0..<nIn {
            let p = inPeaks[i]; inPeaks[i] = 0
            if p >= 0.999 { inClip[i] = true }
            step(p, &inDb[i], &inHold[i], &inHoldAge[i])
        }
        for o in 0..<nOut {
            let p = outPeaks[o] * (o < outGains.count ? outGains[o] : 1); outPeaks[o] = 0
            if p >= 0.999 { outClip[o] = true }
            step(p, &outDb[o], &outHold[o], &outHoldAge[o])
        }
    }
}
