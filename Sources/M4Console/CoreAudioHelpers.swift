import CoreAudio
import Foundation

/// Thin helpers around the Core Audio HAL property API.
enum CA {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func addr(_ selector: AudioObjectPropertySelector,
                     _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                     _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    static func has(_ id: AudioObjectID, _ a: AudioObjectPropertyAddress) -> Bool {
        var a = a
        return AudioObjectHasProperty(id, &a)
    }

    static func isSettable(_ id: AudioObjectID, _ a: AudioObjectPropertyAddress) -> Bool {
        var a = a
        var settable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(id, &a, &settable) == noErr else { return false }
        return settable.boolValue
    }

    static func get<T>(_ id: AudioObjectID, _ a: AudioObjectPropertyAddress, _ initial: T) -> T? {
        var a = a
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(id, &a, 0, nil, &size, $0)
        }
        return status == noErr ? value : nil
    }

    @discardableResult
    static func set<T>(_ id: AudioObjectID, _ a: AudioObjectPropertyAddress, _ value: T) -> OSStatus {
        var a = a
        var value = value
        return withUnsafeMutablePointer(to: &value) {
            AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<T>.size), $0)
        }
    }

    static func string(_ id: AudioObjectID, _ a: AudioObjectPropertyAddress) -> String? {
        var a = a
        var ref: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &ref) {
            AudioObjectGetPropertyData(id, &a, 0, nil, &size, $0)
        }
        guard status == noErr, let ref else { return nil }
        return ref.takeRetainedValue() as String
    }

    static func array<T>(_ id: AudioObjectID, _ a: AudioObjectPropertyAddress, _ zero: T) -> [T] {
        var a = a
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var out = [T](repeating: zero, count: Int(size) / MemoryLayout<T>.stride)
        let status = out.withUnsafeMutableBytes {
            AudioObjectGetPropertyData(id, &a, 0, nil, &size, $0.baseAddress!)
        }
        return status == noErr ? out : []
    }

    /// Total channel count of a device in the given scope.
    static func channelCount(_ id: AudioObjectID, _ scope: AudioObjectPropertyScope) -> Int {
        var a = addr(kAudioDevicePropertyStreamConfiguration, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static func allDevices() -> [AudioObjectID] {
        array(system, addr(kAudioHardwarePropertyDevices), AudioObjectID(0))
    }
}

/// Description of the interface the console is attached to.
struct DeviceInfo: Equatable {
    let id: AudioObjectID
    let name: String
    let manufacturer: String
    let uid: String
    let inputCount: Int
    let outputCount: Int

    /// Finds a connected MOTU M4 (by manufacturer and name).
    static func findM4() -> DeviceInfo? {
        for id in CA.allDevices() {
            let name = CA.string(id, CA.addr(kAudioObjectPropertyName)) ?? ""
            let maker = CA.string(id, CA.addr(kAudioObjectPropertyManufacturer)) ?? ""
            guard maker.localizedCaseInsensitiveContains("MOTU"),
                  name.localizedCaseInsensitiveContains("M4") else { continue }
            let outs = CA.channelCount(id, kAudioObjectPropertyScopeOutput)
            let ins = CA.channelCount(id, kAudioObjectPropertyScopeInput)
            guard outs > 0 else { continue }
            let uid = CA.string(id, CA.addr(kAudioDevicePropertyDeviceUID)) ?? ""
            return DeviceInfo(id: id, name: name, manufacturer: maker, uid: uid,
                              inputCount: ins, outputCount: outs)
        }
        return nil
    }
}

/// Keeps HAL property listeners so they can be removed together.
final class ListenerBag {
    private var items: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

    func add(_ id: AudioObjectID, _ a: AudioObjectPropertyAddress, _ block: @escaping () -> Void) {
        guard CA.has(id, a) || id == CA.system else { return }
        var a = a
        let listener: AudioObjectPropertyListenerBlock = { _, _ in block() }
        if AudioObjectAddPropertyListenerBlock(id, &a, DispatchQueue.main, listener) == noErr {
            items.append((id, a, listener))
        }
    }

    func removeAll() {
        for (id, a, block) in items {
            var a = a
            AudioObjectRemovePropertyListenerBlock(id, &a, DispatchQueue.main, block)
        }
        items.removeAll()
    }

    deinit { removeAll() }
}
