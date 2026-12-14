# Motu M4 Console

**An unofficial mixer and test console for the MOTU M4 audio interface, for macOS.**

The M4 has a single MONITOR knob for outputs 1-2 and no control software on the Mac. Motu M4 Console gives you faders and mutes for all four outputs, input metering, sample rate and latency at a glance, and a test section with a signal generator and an input-to-output routing matrix.

![Motu M4 Console](docs/screenshot.png)

> **Not affiliated with MOTU.** This is an independent open-source project. It is not made, endorsed or supported by MOTU, Inc. "MOTU" and "M4" are trademarks of MOTU, Inc., used here only to say which hardware the app works with. The app talks to the interface only through Apple's public Core Audio APIs and the official MOTU driver; it does not modify the driver or the device firmware.

## What it does

| Section | Controls | Where it lives |
|---|---|---|
| **Outputs 1–4** | fader and mute per output, stereo link 1-2 / 3-4, post-fader meters of the real output signal | **system**: the driver's own volume controls, the same ones as *Audio MIDI Setup*. Every app is affected and the settings stay after quitting |
| **Inputs** (In 1–4, Loopback, Loopback Mix) | LED meters, peak hold, clip, mute | mute = **system**. Input level is set by the analog GAIN knobs on the front panel (the driver exposes no input volume) |
| **Toolbar** | sample rate, M4 as Mac default input / output, presets, round-trip latency | **system** (presets are stored by the app) |
| **Generator** | sine (with 100 Hz–15 kHz shortcuts), white, pink, log sweep, *cycle* (pink noise stepping through the outputs) | **app only**, plays only while *Arm* is on |
| **Routing** | In 1–4 → Out 1–4 matrix with gain | **app only**, plays only while *Arm* is on |

- The M4 is found automatically and re-attached when you unplug and plug it back in.
- Changes made in Audio MIDI Setup show up live in the console.
- `Space` arms / disarms the tests, `Esc` stops everything. Closing the window quits the app, so a test signal never keeps playing unseen.
- Faders: double-click → 0 dB, ⌥-drag → fine.

### Good to know

- **Hardware.** The front MONITOR knob acts on outputs 1-2 only and the headphones mirror 1-2. Outputs 3-4 have no knob: their only level control is the system volume set here. The RCA outputs mirror the 1/4" outputs 1-4 (MOTU M Series user guide).
- **Loopback** channels are inputs only: a copy of what the Mac sends to outputs 1-2 (*Loop*), and the same plus the live inputs (*Mix*). They never reach the outputs.
- **Buffer size is per app.** macOS has no system-wide buffer setting: every app asks for its own. The latency menu sets the buffer of this app only (used by the test routing) and shows the round trip for each size. For [Faust](https://faust.grame.fr) apps built with `faust2caqt` the default is 512 samples; start them with `--buffer 128` (or another size) for lower latency.
- **You can quit the app** while you play: volumes and mutes stay set in the system.

## Requirements

- A Mac with **Apple Silicon** and **macOS 14 Sonoma** or later (output meters need **macOS 14.2** or later)
- The **MOTU M Series driver for Mac**, from MOTU's website. Without it the M4 runs class-compliant and exposes no output volumes or loopback channels.
- The **Xcode Command Line Tools** (Xcode itself is not needed)

## Install

```sh
# 1. Command Line Tools (skip if already installed)
xcode-select --install

# 2. Get the source
git clone https://github.com/LucaSpanedda/motu-m4-console.git
cd motu-m4-console

# 3. Build and copy the app to /Applications
scripts/build-app.sh --install
```

Then open **Motu M4 Console** from Applications (drag it to the Dock if you like). On first launch macOS asks for two permissions:

1. **Microphone**: for the input meters and the test routing.
2. **System Audio Recording**: for the output meters (the app only measures levels; nothing is recorded).

Volumes and mutes work even if you decline both.

The app is built and signed locally on your Mac (ad-hoc signature), so Gatekeeper does not block it. After each rebuild macOS may ask for the permissions again.

### Build options

```sh
scripts/build-app.sh                          # build only: build/Motu M4 Console.app
scripts/build-app.sh --install                # build and copy to /Applications
scripts/build-app.sh --motu-icon --install    # personal build with the M Series icon
```

`--motu-icon` takes the icon from the MOTU driver app installed on your Mac. It is MOTU's artwork, so it is never stored in this repository: use it only for your own build.

### Diagnostics

```sh
"build/Motu M4 Console.app/Contents/MacOS/M4Console" --probe     # print the detected device and its controls, change nothing
"build/Motu M4 Console.app/Contents/MacOS/M4Console" --no-audio  # open the UI without opening the audio device
```

## Project layout

```
Sources/M4Console/
  CoreAudioHelpers.swift   HAL property helpers, M4 discovery, listeners
  ConsoleModel.swift       system state (volumes, mutes, rate, defaults, latency), presets, meter ballistics
  AudioEngine.swift        full-duplex AUHAL: input meters, generator, test routing (real-time safe)
  OutputTap.swift          Core Audio process tap on the M4 output stream for the output meters
  ContentView.swift        window, toolbar, status bar
  Strips.swift             input and output channel strips
  TestPanel.swift          generator, routing matrix, arm / stop
  Controls.swift           LED meter, fader, knob
  Theme.swift              palette and shared components
  App.swift                entry point, --probe
scripts/
  build-app.sh             build, bundle, sign, install
  make-icon.swift          draws the default app icon
  extract-motu-assets.swift  optional local M Series icon (--motu-icon)
Resources/Info.plist
```

## Credits

Developed by **Luca Spanedda** with **Claude** (Anthropic).

## License

[MIT](LICENSE)
