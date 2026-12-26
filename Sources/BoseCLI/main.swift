import Foundation
import IOBluetooth

final class CLIDelegate: NSObject, IOBluetoothRFCOMMChannelDelegate {
    let parser = BMAPFrameParser()
    var frames: [BMAPFrame] = []

    func rfcommChannelData(_ rfcommChannel: IOBluetoothRFCOMMChannel!, data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
        guard let dataPointer, dataLength > 0 else { return }
        let data = Data(bytes: dataPointer, count: dataLength)
        frames.append(contentsOf: parser.append(data))
    }
}

func findConnectedBoseDevice() -> (IOBluetoothDevice, BluetoothRFCOMMChannelID)? {
    guard let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else { return nil }
    let candidates = paired.filter(BoseDeviceDiscovery.looksLikeBoseDevice)
    guard let device = candidates.first(where: { $0.isConnected() }) ?? candidates.first else {
        return nil
    }
    return (device, BoseDeviceDiscovery.findBMAPChannelID(for: device))
}

func sendAndWait(_ ch: IOBluetoothRFCOMMChannel, _ delegate: CLIDelegate, _ frame: BMAPFrame, wait: TimeInterval = 0.2) -> [BMAPFrame]? {
    let beforeCount = delegate.frames.count
    var bytes = [UInt8](frame.encode())
    guard ch.writeSync(&bytes, length: UInt16(bytes.count)) == kIOReturnSuccess else {
        fputs("Bluetooth write failed. Check the connection and try again.\n", stderr)
        return nil
    }
    RunLoop.current.run(until: Date(timeIntervalSinceNow: wait))
    if delegate.frames.count > beforeCount {
        return Array(delegate.frames[beforeCount...])
    }
    return []
}

let usage = """
    Bose Control for macOS

    Usage:
      bosectl status [--identifiers]        Include device name, serial and custom names only with the flag
      bosectl mode <quiet|aware|immersion|cinema|slotId> [--announce]
      bosectl immersive <off|still|motion>
      bosectl eq <bass> <mid> <treble>      Each gain must be between -10 and +10
      bosectl volume <0-31>
    """

func runCLI() -> Int32 {
    guard let command = CLICommand(Array(CommandLine.arguments.dropFirst())) else {
        fputs("Invalid command or arguments.\n\(usage)\n", stderr)
        return 2
    }
    if command == .help {
        print(usage)
        return 0
    }

    guard let (device, channelID) = findConnectedBoseDevice() else {
        fputs("Error: No paired Bose earbuds found.\n", stderr)
        return 1
    }

    let delegate = CLIDelegate()
    var channel: IOBluetoothRFCOMMChannel?
    let status = device.openRFCOMMChannelSync(&channel, withChannelID: channelID, delegate: delegate)
    guard status == kIOReturnSuccess, let ch = channel else {
        fputs("Error: Could not open RFCOMM channel \(channelID) (status \(status)). Quit other Bose controllers and try again.\n", stderr)
        return 1
    }

    defer {
        ch.setDelegate(nil)
        ch.close()
    }
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))

    switch command {
    case .help:
        return 0

    case .status(let identifiers):
        let report = CLIStatus(identifiers: identifiers)
        var info = BoseDeviceInfo()
        var battery = BatteryInfo()
        var eq: EqualizerState?
        var modesBySlot: [UInt8: AudioModeSlot] = [:]
        var activeSlot: UInt8?
        var immersive: ImmersiveAudioMode?
        var vol: (Int, Int)?

        for query in report.queries {
            guard sendAndWait(ch, delegate, query, wait: 0.08) != nil else { return 1 }
        }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))

        for f in delegate.frames where f.op != .error {
            switch (f.block, f.function) {
            case (0x00, 0x03) where f.payload.count >= 2:
                let base = f.payload.startIndex
                info.productID = (UInt16(f.payload[base]) << 8) | UInt16(f.payload[base + 1])
            case (0x00, 0x05):
                info.firmwareVersion = BMAPDecoder.decodeString(f.payload) ?? ""
            case (0x00, 0x07):
                info.serialNumber = BMAPDecoder.decodeString(f.payload) ?? ""
            case (0x01, 0x02) where f.payload.count > 1:
                if let name = BMAPDecoder.decodeString(Data(f.payload.dropFirst())), !name.isEmpty {
                    info.productName = name
                }
            case (0x01, 0x07):
                if let parsed = BMAPDecoder.parseEqualizer(f.payload) { eq = parsed }
            case (0x02, 0x02):
                battery = BMAPDecoder.parseBattery(f.payload)
            case (0x05, 0x05) where f.payload.count >= 2:
                let base = f.payload.startIndex
                vol = (Int(f.payload[base + 1]), Int(f.payload[base]))
            case (0x1F, 0x0A) where f.op == .status:
                immersive = LiveAudioSettings(f.payload)?.immersive
            case (0x1F, 0x03) where f.op == .status || f.op == .result:
                if f.payload.count == 1, let first = f.payload.first { activeSlot = first }
            case (0x1F, 0x06):
                if let slot = BMAPDecoder.parseAudioModeSlot(f.payload), !slot.isEmptyCustomSlot {
                    modesBySlot[slot.slotId] = slot
                }
            default: break
            }
        }

        let modes = modesBySlot.values.sorted { $0.slotId < $1.slotId }
        if identifiers {
            print("\(info.productName) (\(info.modelLabel))")
            print("  Serial:    \(info.serialNumber)")
        } else {
            print(info.modelLabel)
        }
        func percent(_ value: Int?) -> String { value.map { "\($0)%" } ?? "n/a" }
        func gain(_ value: Int) -> String { value > 0 ? "+\(value)" : String(value) }
        print("  Firmware:  \(info.firmwareVersion.isEmpty ? "Unavailable" : info.firmwareVersion)")
        if battery.left == nil && battery.right == nil, let combined = battery.combined {
            print("  Battery:   \(combined)%")
        } else {
            print("  Battery:   L \(percent(battery.left))  |  R \(percent(battery.right))  |  Case \(percent(battery.caseLevel))")
        }
        if let slot = activeSlot {
            let mode = modesBySlot[slot]
            let name = mode.map(report.modeName) ?? (slot == 0xff ? "Custom" : "Slot \(slot)")
            print("  Mode:      \(name)")
        }
        let available = modes.map { "\(report.modeName($0))[\($0.slotId)]" }
        print("  Available: " + available.joined(separator: ", "))
        print("  Immersive: " + (immersive.map { "\($0.label) (\($0.subtitle))" } ?? "Unavailable"))
        if let eq {
            print("  EQ:        Bass \(gain(eq.bass))  Mid \(gain(eq.mid))  Treble \(gain(eq.treble))")
        }
        if let (level, maximum) = vol, maximum > 0 {
            print("  Volume:    \(level)/\(maximum) (\(Int((100 * Double(level) / Double(maximum)).rounded()))%)")
        }
        return 0

    case .mode(let slot, let announce):
        let request = BMAPCommands.setActiveAudioMode(slot, announce: announce)
        guard let response = sendAndWait(ch, delegate, request, wait: 0.35) else { return 1 }
        if response.contains(where: { $0.block == 0x1F && $0.function == 0x03 && $0.op == .error }) {
            fputs("Earbuds rejected mode slot \(slot).\n", stderr)
            return 1
        }
        if response.contains(where: { $0.block == 0x1F && $0.function == 0x03 && ($0.op == .result || $0.op == .status) && $0.payload.first == slot }) {
            print("Switched to slot \(slot).")
        } else {
            print("Sent mode switch command for slot \(slot).")
        }
        return 0

    case .immersive(let m):
        func readSettings() -> LiveAudioSettings? {
            guard let frames = sendAndWait(ch, delegate, BMAPCommands.getLiveAudioSettings, wait: 0.3) else {
                return nil
            }
            return frames
                .last { $0.block == 0x1F && $0.function == 0x0A && $0.op == .status }
                .flatMap { LiveAudioSettings($0.payload) }
        }
        guard let settings = readSettings() else {
            fputs("Could not read current audio settings. Nothing changed.\n", stderr)
            return 1
        }
        if settings.immersive != m {
            guard let response = sendAndWait(ch, delegate, settings.settingImmersive(m), wait: 0.3) else { return 1 }
            if response.contains(where: { $0.block == 0x1F && $0.function == 0x0A && $0.op == .error }) {
                fputs("Earbuds rejected the immersive audio setting.\n", stderr)
                return 1
            }
            guard readSettings()?.immersive == m else {
                fputs("Earbuds did not confirm the immersive audio setting.\n", stderr)
                return 1
            }
        }
        print("Immersive Audio set to \(m.label).")
        return 0

    case .eq(let bass, let mid, let treble):
        for (band, value, wait) in [(UInt8(0), bass, 0.12), (UInt8(1), mid, 0.12), (UInt8(2), treble, 0.15)] {
            guard let response = sendAndWait(ch, delegate, BMAPCommands.setEqualizerBand(band: band, value: value), wait: wait) else {
                return 1
            }
            if response.contains(where: { $0.block == 0x01 && $0.function == 0x07 && $0.op == .error }) {
                fputs("Earbuds rejected EQ setting for band \(band).\n", stderr)
                return 1
            }
        }
        print("Sent EQ settings: Bass=\(bass), Mid=\(mid), Treble=\(treble)")
        return 0

    case .volume(let level):
        guard let response = sendAndWait(ch, delegate, BMAPCommands.setVolume(level)) else { return 1 }
        if response.contains(where: { $0.block == 0x05 && $0.function == 0x05 && $0.op == .error }) {
            fputs("Earbuds rejected volume setting \(level).\n", stderr)
            return 1
        }
        if let reply = response.last(where: { $0.block == 0x05 && $0.function == 0x05 && $0.payload.count >= 2 }) {
            let base = reply.payload.startIndex
            let maximum = max(1, Int(reply.payload[base]))
            let current = min(maximum, Int(reply.payload[base + 1]))
            print("Volume set to \(current)/\(maximum).")
        } else {
            print("Sent volume setting \(level)/31.")
        }
        return 0
    }
}

exit(runCLI())
