import CoreAudio
import Foundation

/// Meters the real signal every app sends to the M4 outputs, using a Core Audio
/// process tap on the device's output stream (macOS 14.2+). The tap is private,
/// read-only and does not mute or alter the audio.
/// Taps see the mix before the device volume; the console adds the fader gain
/// to show post-fader levels.
final class OutputTap {
    let peaks = UnsafeMutablePointer<Float>.allocate(capacity: DSPState.maxCh)
    private(set) var channels = 0
    private(set) var running = false
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "m4console.outputtap", qos: .userInteractive)

    init() { peaks.initialize(repeating: 0, count: DSPState.maxCh) }

    /// Returns nil on success, otherwise a short error description.
    private let lock = NSLock()

    func start(deviceUID: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        stopLocked()
        guard #available(macOS 14.2, *) else { return "needs macOS 14.2" }

        let desc = CATapDescription(__excludingProcesses: [], andDeviceUID: deviceUID, withStream: 0)
        desc.name = "Motu M4 Console output meters"
        desc.uuid = UUID()
        desc.isPrivate = true
        desc.muteBehavior = .unmuted

        var tap = AudioObjectID(kAudioObjectUnknown)
        var st = AudioHardwareCreateProcessTap(desc, &tap)
        guard st == noErr, tap != kAudioObjectUnknown else { return "tap not created (\(st))" }
        tapID = tap

        if let fmt = CA.get(tap, CA.addr(kAudioTapPropertyFormat), AudioStreamBasicDescription()) {
            channels = min(Int(fmt.mChannelsPerFrame), DSPState.maxCh)
        }

        let agg: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Motu M4 Console Meters",
            kAudioAggregateDeviceUIDKey: "m4console.meters." + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapUIDKey: desc.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]
            ],
        ]
        var aggOut = AudioObjectID(kAudioObjectUnknown)
        st = AudioHardwareCreateAggregateDevice(agg as CFDictionary, &aggOut)
        guard st == noErr, aggOut != kAudioObjectUnknown else { stopLocked(); return "aggregate not created (\(st))" }
        aggID = aggOut

        let peaks = self.peaks
        let maxCh = DSPState.maxCh
        st = AudioDeviceCreateIOProcIDWithBlock(&procID, aggID, queue) { _, input, _, _, _ in
            // Non-interleaved or interleaved: walk every buffer, channel by channel.
            let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            var ch = 0
            for buf in list {
                guard let data = buf.mData?.assumingMemoryBound(to: Float.self) else { ch += Int(buf.mNumberChannels); continue }
                let nCh = Int(max(buf.mNumberChannels, 1))
                let frames = Int(buf.mDataByteSize) / MemoryLayout<Float>.size / nCh
                for c in 0..<nCh where ch + c < maxCh {
                    var p: Float = 0
                    var i = c
                    for _ in 0..<frames { let v = abs(data[i]); if v > p { p = v }; i += nCh }
                    if p > peaks[ch + c] { peaks[ch + c] = p }
                }
                ch += nCh
            }
        }
        guard st == noErr, let procID else { stopLocked(); return "meter I/O not created (\(st))" }
        st = AudioDeviceStart(aggID, procID)
        guard st == noErr else { stopLocked(); return "meter I/O not started (\(st))" }
        running = true
        return nil
    }

    func stop() {
        lock.lock(); defer { lock.unlock() }
        stopLocked()
    }

    private func stopLocked() {
        if let procID, aggID != kAudioObjectUnknown {
            AudioDeviceStop(aggID, procID)
            AudioDeviceDestroyIOProcID(aggID, procID)
        }
        procID = nil
        if aggID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggID) }
        aggID = AudioObjectID(kAudioObjectUnknown)
        if tapID != kAudioObjectUnknown {
            if #available(macOS 14.2, *) { AudioHardwareDestroyProcessTap(tapID) }
        }
        tapID = AudioObjectID(kAudioObjectUnknown)
        running = false
    }

    deinit { stopLocked() }
}
