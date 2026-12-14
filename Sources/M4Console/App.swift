import AppKit
import CoreAudio
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    // Closing the window quits: test signals must never keep playing unseen.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct M4ConsoleApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = ConsoleModel()

    init() {
        if CommandLine.arguments.contains("--probe") {
            Probe.run()
            exit(0)
        }
    }

    var body: some Scene {
        Window("Motu M4 Console", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 1240, minHeight: 640)
                .preferredColorScheme(.dark)
                .tint(T.accent)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1400, height: 780)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}

/// Read-only diagnostic: prints what the console would control, changes nothing.
enum Probe {
    static func run() {
        guard let d = DeviceInfo.findM4() else { print("M4 not found"); return }
        print("Device: \(d.manufacturer) \(d.name)  id=\(d.id)  uid=\(d.uid)  in=\(d.inputCount) out=\(d.outputCount)")
        let sr = CA.get(d.id, CA.addr(kAudioDevicePropertyNominalSampleRate), Float64(0)) ?? 0
        print("Sample rate: \(sr)")
        for ch in 1...d.outputCount {
            let el = UInt32(ch)
            let name = CA.string(d.id, CA.addr(kAudioObjectPropertyElementName, kAudioObjectPropertyScopeOutput, el)) ?? "?"
            let a = CA.addr(kAudioDevicePropertyVolumeDecibels, kAudioObjectPropertyScopeOutput, el)
            let db = CA.get(d.id, a, Float32(0)).map { String($0) } ?? "-"
            print("  OUT \(ch) \(name): \(db) dB settable=\(CA.isSettable(d.id, a)) pos=\(FaderLaw.pos(Float(db) ?? 0))")
        }
        for ch in 1...d.inputCount {
            let el = UInt32(ch)
            let name = CA.string(d.id, CA.addr(kAudioObjectPropertyElementName, kAudioObjectPropertyScopeInput, el)) ?? "?"
            let m = CA.get(d.id, CA.addr(kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput, el), UInt32(0)).map { String($0) } ?? "-"
            print("  IN \(ch) \(name): mute=\(m)")
        }
    }
}
