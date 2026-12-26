// Validate the complete request before looking up or connecting to a device.
enum CLICommand: Equatable {
    case help
    case status(identifiers: Bool)
    case mode(UInt8, announce: Bool)
    case immersive(ImmersiveAudioMode)
    case eq(Int, Int, Int)
    case volume(UInt8)

    init?(_ arguments: [String]) {
        let args = arguments.map { $0.lowercased() }
        guard let command = args.first else { self = .help; return }
        switch command {
        case "-h", "--help", "help":
            self = .help
        case "status":
            guard args.count == 1 || args == ["status", "--identifiers"] else { return nil }
            self = .status(identifiers: args.count == 2)
        case "mode":
            guard args.count == 2 || (args.count == 3 && args[2] == "--announce") else { return nil }
            let presets: [String: UInt8] = ["quiet": 0, "aware": 1, "immersion": 2, "cinema": 3]
            guard let slot = presets[args[1]] ?? UInt8(args[1]), slot != 0xff else { return nil }
            self = .mode(slot, announce: args.count == 3)
        case "immersive":
            guard args.count == 2,
                  let mode = ImmersiveAudioMode.allCases.first(where: { $0.label.lowercased() == args[1] })
            else { return nil }
            self = .immersive(mode)
        case "eq":
            let gains = args.dropFirst().compactMap { Int($0) }
            guard args.count == 4, gains.count == 3, gains.allSatisfy({ (-10...10).contains($0) }) else { return nil }
            self = .eq(gains[0], gains[1], gains[2])
        case "volume":
            guard args.count == 2, let level = UInt8(args[1]), level <= 31 else { return nil }
            self = .volume(level)
        default:
            return nil
        }
    }
}

struct CLIStatus {
    let identifiers: Bool

    var queries: [BMAPFrame] {
        var frames = [
            BMAPCommands.getProductInfo, BMAPCommands.getFirmware, BMAPCommands.getBattery,
            BMAPCommands.getActiveAudioMode, BMAPCommands.getLiveAudioSettings,
            BMAPCommands.getEqualizer, BMAPCommands.getVolume
        ]
        if identifiers {
            frames += [BMAPCommands.getProductName, BMAPCommands.getSerialNumber]
        }
        return frames + (0..<8).map { BMAPCommands.getAudioModeSlot(UInt8($0)) }
    }

    func modeName(_ mode: AudioModeSlot) -> String {
        if identifiers { return mode.name }
        switch mode.presetType {
        case 0x01: return "Quiet"
        case 0x02: return "Aware"
        case 0x22: return "Immersion"
        case 0x24: return "Cinema"
        default: return "Custom"
        }
    }
}
