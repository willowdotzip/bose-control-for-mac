import Foundation
import IOBluetooth

final class CLIDelegate: NSObject, IOBluetoothRFCOMMChannelDelegate {
    let parser = BMAPFrameParser()
    var frames: [BMAPFrame] = []

    func rfcommChannelData(_ rfcommChannel: IOBluetoothRFCOMMChannel!, data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
        let data = Data(bytes: dataPointer, count: dataLength)
        frames.append(contentsOf: parser.append(data))
    }
}

func findConnectedBoseDevice() -> (IOBluetoothDevice, BluetoothRFCOMMChannelID)? {
    guard let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else { return nil }
    let candidates = paired.filter { dev in
        let name = dev.name ?? ""
        if name.localizedCaseInsensitiveContains("LE-") { return false }
        return name.localizedCaseInsensitiveContains("Bose") || name.localizedCaseInsensitiveContains("QC Ultra")
    }
    guard let device = candidates.first(where: { $0.isConnected() }) ?? candidates.first else {
        return nil
    }
    var channelID: BluetoothRFCOMMChannelID = 2
    if let services = device.services as? [IOBluetoothSDPServiceRecord] {
        for svc in services where svc.getServiceName() == "SPPS De" {
            var ch: BluetoothRFCOMMChannelID = 0
            if svc.getRFCOMMChannelID(&ch) == kIOReturnSuccess {
                channelID = ch
                break
            }
        }
    }
    return (device, channelID)
}

func sendAndWait(_ ch: IOBluetoothRFCOMMChannel, _ delegate: CLIDelegate, _ frame: BMAPFrame, wait: TimeInterval = 0.2) -> [BMAPFrame] {
    let beforeCount = delegate.frames.count
    var bytes = [UInt8](frame.encode())
    guard ch.writeSync(&bytes, length: UInt16(bytes.count)) == kIOReturnSuccess else {
        fputs("Bluetooth write failed. Check the connection and try again.\n", stderr)
        exit(1)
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

guard let command = CLICommand(Array(CommandLine.arguments.dropFirst())) else {
    fputs("Invalid command or arguments.\n\(usage)\n", stderr)
    exit(2)
}
if command == .help {
    print(usage)
    exit(0)
}

guard let (device, channelID) = findConnectedBoseDevice() else {
    fputs("Error: No paired Bose earbuds found.\n", stderr)
    exit(1)
}

let delegate = CLIDelegate()
var channel: IOBluetoothRFCOMMChannel?
let status = device.openRFCOMMChannelSync(&channel, withChannelID: channelID, delegate: delegate)
guard status == kIOReturnSuccess, let ch = channel else {
    fputs("Error: Could not open RFCOMM channel \(channelID) (status \(status)). Quit other Bose controllers and try again.\n", stderr)
    exit(1)
}

defer { ch.close() }
RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))

switch command {
case .help:
    break
case .status(let identifiers):
    let report = CLIStatus(identifiers: identifiers)
    var info = BoseDeviceInfo()
    var battery = BatteryInfo()
    var eq: EqualizerState?
    var modes: [AudioModeSlot] = []
    var activeSlot: UInt8?
    var immersive: ImmersiveAudioMode?
    var vol: (Int, Int)?

    for query in report.queries {
        _ = sendAndWait(ch, delegate, query, wait: 0.08)
    }
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))

    for f in delegate.frames where f.op != .error {
        switch (f.block, f.function) {
        case (0x00, 0x03) where f.payload.count >= 2:
            let b = [UInt8](f.payload)
            info.productID = (UInt16(b[0]) << 8) | UInt16(b[1])
        case (0x00, 0x05):
            info.firmwareVersion = String(data: f.payload, encoding: .utf8) ?? ""
        case (0x00, 0x07):
            info.serialNumber = String(data: f.payload, encoding: .utf8) ?? ""
        case (0x01, 0x02) where f.payload.count > 1:
            info.productName = String(data: f.payload.dropFirst(), encoding: .utf8) ?? info.productName
        case (0x01, 0x07):
            if let parsed = BMAPDecoder.parseEqualizer(f.payload) { eq = parsed }
        case (0x02, 0x02):
            battery = BMAPDecoder.parseBattery(f.payload)
        case (0x05, 0x05) where f.payload.count >= 2:
            let b = [UInt8](f.payload)
            vol = (Int(b[1]), Int(b[0]))
        case (0x1F, 0x0A):
            immersive = LiveAudioSettings(f.payload)?.immersive
        case (0x1F, 0x03):
            if let first = f.payload.first { activeSlot = first }
        case (0x1F, 0x06):
            if let slot = BMAPDecoder.parseAudioModeSlot(f.payload), !slot.isEmptyCustomSlot {
                modes.append(slot)
            }
        default: break
        }
    }

    if identifiers {
        print("\(info.productName) (\(info.modelLabel))")
        print("  Serial:    \(info.serialNumber)")
    } else {
        print(info.modelLabel)
    }
    func percent(_ value: Int?) -> String { value.map { "\($0)%" } ?? "n/a" }
    func gain(_ value: Int) -> String { value > 0 ? "+\(value)" : String(value) }
    print("  Firmware:  \(info.firmwareVersion.isEmpty ? "Unavailable" : info.firmwareVersion)")
    print("  Battery:   L \(percent(battery.left))  |  R \(percent(battery.right))  |  Case \(percent(battery.caseLevel))")
    if let slot = activeSlot {
        let mode = modes.first { $0.slotId == slot }
        let name = mode.map(report.modeName) ?? (slot == 0xff ? "Custom" : "Slot \(slot)")
        print("  Mode:      \(name)")
    }
    let available = modes.sorted { $0.slotId < $1.slotId }.map { "\(report.modeName($0))[\($0.slotId)]" }
    print("  Available: " + available.joined(separator: ", "))
    print("  Immersive: " + (immersive.map { "\($0.label) (\($0.subtitle))" } ?? "Unavailable"))
    if let eq {
        print("  EQ:        Bass \(gain(eq.bass))  Mid \(gain(eq.mid))  Treble \(gain(eq.treble))")
    }
    if let (level, maximum) = vol, maximum > 0 {
        print("  Volume:    \(level)/\(maximum) (\(Int((100 * Double(level) / Double(maximum)).rounded()))%)")
    }

case .mode(let slot, let announce):
    let request = BMAPCommands.setActiveAudioMode(slot, announce: announce)
    let response = sendAndWait(ch, delegate, request, wait: 0.35)
    if response.contains(where: { $0.block == 0x1F && $0.function == 0x03 && $0.op == .result && $0.payload.first == slot }) {
        print("Switched to slot \(slot).")
    } else {
        print("Sent mode switch command for slot \(slot).")
    }

case .immersive(let m):
    func readSettings() -> LiveAudioSettings? {
        sendAndWait(ch, delegate, BMAPCommands.getLiveAudioSettings, wait: 0.3)
            .last { $0.block == 0x1F && $0.function == 0x0A && $0.op == .status }
            .flatMap { LiveAudioSettings($0.payload) }
    }
    guard let settings = readSettings() else {
        fputs("Could not read current audio settings. Nothing changed.\n", stderr)
        exit(1)
    }
    if settings.immersive != m {
        _ = sendAndWait(ch, delegate, settings.settingImmersive(m), wait: 0.3)
        guard readSettings()?.immersive == m else {
            fputs("Earbuds did not confirm the immersive audio setting.\n", stderr)
            exit(1)
        }
    }
    print("Immersive Audio set to \(m.label).")

case .eq(let bass, let mid, let treble):
    _ = sendAndWait(ch, delegate, BMAPCommands.setEqualizerBand(band: 0, value: bass), wait: 0.12)
    _ = sendAndWait(ch, delegate, BMAPCommands.setEqualizerBand(band: 1, value: mid), wait: 0.12)
    _ = sendAndWait(ch, delegate, BMAPCommands.setEqualizerBand(band: 2, value: treble), wait: 0.15)
    print("Sent EQ settings: Bass=\(bass), Mid=\(mid), Treble=\(treble)")

case .volume(let level):
    _ = sendAndWait(ch, delegate, BMAPCommands.setVolume(level))
    print("Sent volume setting \(level)/31.")
}
