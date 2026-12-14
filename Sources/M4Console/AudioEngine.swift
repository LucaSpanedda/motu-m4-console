import AudioToolbox
import CoreAudio
import Foundation

/// Generator modes of the test section.
enum GenMode: Int32, CaseIterable, Identifiable {
    case off = 0, sine, white, pink, sweep, cycle
    var id: Int32 { rawValue }
    var title: String { label.prefix(1) + label.dropFirst().lowercased() }
    var label: String {
        switch self {
        case .off: return "OFF"
        case .sine: return "SINE"
        case .white: return "WHITE"
        case .pink: return "PINK"
        case .sweep: return "SWEEP"
        case .cycle: return "CYCLE"
        }
    }
}

/// State shared between the UI thread and the real-time render thread.
/// Everything the render callback touches lives in preallocated raw memory:
/// no allocation, no locks on the audio thread. Torn reads of single floats
/// are harmless here (meters and smoothed parameters).
final class DSPState {
    static let maxCh = 32
    static let maxFrames = 8192
    static let routedInputs = 4   // only physical inputs 1-4 can be routed

    var unit: AudioUnit?
    var nIn = 0
    var nOut = 0
    var sampleRate: Double = 48000

    // Parameters written by the UI.
    let armed = UnsafeMutablePointer<Float>.allocate(capacity: 1)          // 0/1 master enable
    let genMode = UnsafeMutablePointer<Int32>.allocate(capacity: 1)
    let genFreq = UnsafeMutablePointer<Float>.allocate(capacity: 1)
    let genLevel = UnsafeMutablePointer<Float>.allocate(capacity: 1)       // linear
    let genMask = UnsafeMutablePointer<Float>.allocate(capacity: maxCh)    // per output 0/1
    let route = UnsafeMutablePointer<Float>.allocate(capacity: maxCh * maxCh) // [in * maxCh + out] linear
    let cycleSeconds = UnsafeMutablePointer<Float>.allocate(capacity: 1)
    let sweepSeconds = UnsafeMutablePointer<Float>.allocate(capacity: 1)

    // Values written by the audio thread, read (and reset) by the UI.
    let inPeak = UnsafeMutablePointer<Float>.allocate(capacity: maxCh)
    let outPeak = UnsafeMutablePointer<Float>.allocate(capacity: maxCh)
    let cycleIndex = UnsafeMutablePointer<Int32>.allocate(capacity: 1)

    // Audio-thread private state.
    private let inBuf = UnsafeMutablePointer<Float>.allocate(capacity: maxCh * maxFrames)
    private let inList = AudioBufferList.allocate(maximumBuffers: maxCh)
    private let maskCur = UnsafeMutablePointer<Float>.allocate(capacity: maxCh)
    private let routeCur = UnsafeMutablePointer<Float>.allocate(capacity: maxCh * maxCh)
    private var levelCur: Float = 0
    private var phase: Double = 0
    private var sweepPos: Double = 0
    private var sampleCount: Int64 = 0
    private var rng: UInt32 = 0x1234_5678
    private var p0: Float = 0, p1: Float = 0, p2: Float = 0, p3: Float = 0, p4: Float = 0, p5: Float = 0, p6: Float = 0

    init() {
        armed.pointee = 0
        genMode.pointee = GenMode.off.rawValue
        genFreq.pointee = 1000
        genLevel.pointee = 0
        cycleSeconds.pointee = 1.5
        sweepSeconds.pointee = 8
        cycleIndex.pointee = -1
        genMask.initialize(repeating: 0, count: Self.maxCh)
        maskCur.initialize(repeating: 0, count: Self.maxCh)
        route.initialize(repeating: 0, count: Self.maxCh * Self.maxCh)
        routeCur.initialize(repeating: 0, count: Self.maxCh * Self.maxCh)
        inPeak.initialize(repeating: 0, count: Self.maxCh)
        outPeak.initialize(repeating: 0, count: Self.maxCh)
        inBuf.initialize(repeating: 0, count: Self.maxCh * Self.maxFrames)
    }

    @inline(__always) private func nextWhite() -> Float {
        // xorshift32 -> [-1, 1)
        rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5
        return Float(Int32(bitPattern: rng)) / 2_147_483_648.0
    }

    @inline(__always) private func nextPink() -> Float {
        // Paul Kellet's refined pink noise filter.
        let w = nextWhite()
        p0 = 0.99886 * p0 + w * 0.0555179
        p1 = 0.99332 * p1 + w * 0.0750759
        p2 = 0.96900 * p2 + w * 0.1538520
        p3 = 0.86650 * p3 + w * 0.3104856
        p4 = 0.55000 * p4 + w * 0.5329522
        p5 = -0.7616 * p5 - w * 0.0168980
        let pink = p0 + p1 + p2 + p3 + p4 + p5 + p6 + w * 0.5362
        p6 = w * 0.115926
        return pink * 0.11
    }

    func render(_ flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
                _ ts: UnsafePointer<AudioTimeStamp>,
                _ frames: UInt32,
                _ ioData: UnsafeMutablePointer<AudioBufferList>?) -> OSStatus {
        let n = min(Int(frames), Self.maxFrames)
        let nIn = min(self.nIn, Self.maxCh)

        // 1. Pull the inputs of the same device.
        inList.count = nIn
        for c in 0..<nIn {
            inList[c] = AudioBuffer(mNumberChannels: 1,
                                    mDataByteSize: UInt32(n * MemoryLayout<Float>.size),
                                    mData: UnsafeMutableRawPointer(inBuf + c * Self.maxFrames))
        }
        var gotInput = false
        if let unit, nIn > 0 {
            gotInput = AudioUnitRender(unit, flags, ts, 1, UInt32(n), inList.unsafeMutablePointer) == noErr
        }
        for c in 0..<nIn {
            let src = inBuf + c * Self.maxFrames
            if !gotInput { src.update(repeating: 0, count: n) }
            var peak: Float = 0
            for i in 0..<n { let v = abs(src[i]); if v > peak { peak = v } }
            if peak > inPeak[c] { inPeak[c] = peak }
        }

        // 2. Build outputs: generator + test routing, both gated by "armed".
        guard let ioData else { return noErr }
        let outs = UnsafeMutableAudioBufferListPointer(ioData)
        let nOut = min(min(self.nOut, outs.count), Self.maxCh)
        for c in 0..<outs.count {
            if let d = outs[c].mData { d.assumingMemoryBound(to: Float.self).update(repeating: 0, count: n) }
        }

        let isArmed = armed.pointee > 0.5
        let mode = GenMode(rawValue: genMode.pointee) ?? .off
        let sr = Float(sampleRate)
        let k: Float = 1 - expf(-1 / (0.015 * sr))   // ~15 ms parameter smoothing

        // Generator targets (cycle mode overrides the mask with one active output).
        var cycleOut = -1
        if mode == .cycle, nOut > 0 {
            // Pick the k-th enabled output without allocating.
            var enabledCount = 0
            for o in 0..<nOut where genMask[o] > 0.5 { enabledCount += 1 }
            if enabledCount > 0 {
                let step = max(Int64(Double(max(cycleSeconds.pointee, 0.2)) * sampleRate), 1)
                var k = Int((sampleCount / step) % Int64(enabledCount))
                for o in 0..<nOut where genMask[o] > 0.5 {
                    if k == 0 { cycleOut = o; break }
                    k -= 1
                }
            }
        }
        cycleIndex.pointee = Int32(cycleOut)
        let levelTarget: Float = (isArmed && mode != .off) ? genLevel.pointee : 0
        let nRouteIn = min(Self.routedInputs, nIn)

        // Skip all work when everything is silent and settled.
        var active = levelTarget > 0 || levelCur > 1e-6
        if !active {
            for i in 0..<nRouteIn { for o in 0..<nOut where route[i * Self.maxCh + o] > 0 || routeCur[i * Self.maxCh + o] > 1e-6 { active = true } }
        }
        if !active {
            sampleCount &+= Int64(n)
            return noErr
        }

        let freq = Double(max(genFreq.pointee, 1))
        let sweepLen = Double(max(sweepSeconds.pointee, 1)) * sampleRate
        for i in 0..<n {
            levelCur += (levelTarget - levelCur) * k
            var g: Float = 0
            switch mode {
            case .sine:
                g = Float(sin(2 * .pi * phase)); phase += freq / sampleRate
            case .sweep:
                let f = 20 * pow(1000, sweepPos / sweepLen)
                g = Float(sin(2 * .pi * phase)); phase += f / sampleRate
                sweepPos += 1; if sweepPos >= sweepLen { sweepPos = 0 }
            case .white: g = nextWhite()
            case .pink, .cycle: g = nextPink()
            case .off: g = 0
            }
            if phase >= 1 { phase -= floor(phase) }
            g *= levelCur

            for o in 0..<nOut {
                let mt: Float = isArmed ? (mode == .cycle ? (o == cycleOut ? 1 : 0) : genMask[o]) : 0
                maskCur[o] += (mt - maskCur[o]) * k
                var y = g * maskCur[o]
                for r in 0..<nRouteIn {
                    let idx = r * Self.maxCh + o
                    let t: Float = isArmed ? route[idx] : 0
                    routeCur[idx] += (t - routeCur[idx]) * k
                    if routeCur[idx] > 1e-7 { y += inBuf[r * Self.maxFrames + i] * routeCur[idx] }
                }
                y = max(-1, min(1, y))   // hard safety clip
                if let d = outs[o].mData { d.assumingMemoryBound(to: Float.self)[i] = y }
            }
        }
        for o in 0..<nOut {
            if let d = outs[o].mData?.assumingMemoryBound(to: Float.self) {
                var peak: Float = 0
                for i in 0..<n { let v = abs(d[i]); if v > peak { peak = v } }
                if peak > outPeak[o] { outPeak[o] = peak }
            }
        }
        sampleCount &+= Int64(n)
        return noErr
    }
}

private let renderCallback: AURenderCallback = { refCon, flags, ts, _, frames, ioData in
    let state = Unmanaged<DSPState>.fromOpaque(refCon).takeUnretainedValue()
    return state.render(flags, ts, frames, ioData)
}

/// Full-duplex AUHAL on the M4: inputs for metering, outputs for test signals.
final class AudioEngine {
    let state = DSPState()
    private(set) var running = false

    func start(device: DeviceInfo, sampleRate: Double) -> String? {
        stop()
        var desc = AudioComponentDescription(componentType: kAudioUnitType_Output,
                                             componentSubType: kAudioUnitSubType_HALOutput,
                                             componentManufacturer: kAudioUnitManufacturer_Apple,
                                             componentFlags: 0, componentFlagsMask: 0)
        guard let comp = AudioComponentFindNext(nil, &desc) else { return "AUHAL not found" }
        var unitOpt: AudioUnit?
        guard AudioComponentInstanceNew(comp, &unitOpt) == noErr, let unit = unitOpt else { return "AUHAL not created" }

        func fail(_ msg: String, _ st: OSStatus) -> String {
            AudioComponentInstanceDispose(unit)
            return "\(msg) (\(st))"
        }
        var one: UInt32 = 1
        let u32 = UInt32(MemoryLayout<UInt32>.size)
        var st = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &one, u32)
        if st != noErr { return fail("input not enabled", st) }
        st = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &one, u32)
        if st != noErr { return fail("output not enabled", st) }
        var dev = device.id
        st = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                  &dev, UInt32(MemoryLayout<AudioObjectID>.size))
        if st != noErr { return fail("device not selected", st) }

        let nIn = min(device.inputCount, DSPState.maxCh)
        let nOut = min(device.outputCount, DSPState.maxCh)
        func format(_ ch: Int) -> AudioStreamBasicDescription {
            AudioStreamBasicDescription(mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
                                        mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
                                        mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
                                        mChannelsPerFrame: UInt32(ch), mBitsPerChannel: 32, mReserved: 0)
        }
        let asbdSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        if nIn > 0 {
            var f = format(nIn)
            st = AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &f, asbdSize)
            if st != noErr { return fail("input format", st) }
        }
        var fo = format(nOut)
        st = AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &fo, asbdSize)
        if st != noErr { return fail("output format", st) }
        var maxFrames = UInt32(DSPState.maxFrames)
        AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxFrames, u32)

        state.nIn = nIn
        state.nOut = nOut
        state.sampleRate = sampleRate
        state.unit = unit
        var cb = AURenderCallbackStruct(inputProc: renderCallback,
                                        inputProcRefCon: Unmanaged.passUnretained(state).toOpaque())
        st = AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0,
                                  &cb, UInt32(MemoryLayout<AURenderCallbackStruct>.size))
        if st != noErr { state.unit = nil; return fail("callback", st) }
        st = AudioUnitInitialize(unit)
        if st != noErr { state.unit = nil; return fail("initialization", st) }
        st = AudioOutputUnitStart(unit)
        if st != noErr { AudioUnitUninitialize(unit); state.unit = nil; return fail("start", st) }
        running = true
        return nil
    }

    func stop() {
        guard let unit = state.unit else { running = false; return }
        AudioOutputUnitStop(unit)
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
        state.unit = nil
        running = false
    }
}
