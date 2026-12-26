import Foundation

// MARK: - BMAP Wire Protocol Definitions

enum BMAPFunctionBlock: UInt8 {
    case productInfo      = 0x00
    case settings         = 0x01
    case status           = 0x02
    case firmwareUpdate   = 0x03
    case deviceManagement = 0x04
    case audioManagement  = 0x05
    case callManagement   = 0x06
    case control          = 0x07
    case debug            = 0x08
    case notifications    = 0x09
    case audioModes       = 0x1F
}

enum BMAPOperator: UInt8 {
    case set        = 0x00
    case get        = 0x01
    case setGet     = 0x02
    case status     = 0x03
    case error      = 0x04
    case start      = 0x05
    case result     = 0x06
    case processing = 0x07
}

struct BMAPFrame: Equatable, CustomStringConvertible {
    let block: UInt8
    let function: UInt8
    let flags: UInt8
    let payload: Data

    var op: BMAPOperator? {
        BMAPOperator(rawValue: flags & 0x0F)
    }

    init(block: UInt8, function: UInt8, op: BMAPOperator, payload: Data = Data()) {
        self.block = block
        self.function = function
        self.flags = op.rawValue
        self.payload = payload
    }

    init(block: BMAPFunctionBlock, function: UInt8, op: BMAPOperator, payload: [UInt8] = []) {
        self.block = block.rawValue
        self.function = function
        self.flags = op.rawValue
        self.payload = Data(payload)
    }

    init(rawBlock: UInt8, function: UInt8, flags: UInt8, payload: Data) {
        self.block = rawBlock
        self.function = function
        self.flags = flags
        self.payload = payload
    }

    func encode() -> Data {
        let body = payload.prefix(255)
        var data = Data(capacity: 4 + body.count)
        data.append(block)
        data.append(function)
        data.append(flags)
        data.append(UInt8(body.count))
        data.append(body)
        return data
    }

    var description: String {
        let hex = payload.map { String(format: "%02X", $0) }.joined(separator: " ")
        return String(format: "[%02X.%02X op=%02X len=%d] %@", block, function, flags, payload.count, hex)
    }
}

/// Streaming BMAP frame reassembler for RFCOMM byte streams.
final class BMAPFrameParser {
    private var buffer = Data()

    func append(_ data: Data) -> [BMAPFrame] {
        guard !data.isEmpty else { return [] }
        buffer.append(data)
        var frames: [BMAPFrame] = []
        var offset = buffer.startIndex
        let end = buffer.endIndex

        while end - offset >= 4 {
            let block = buffer[offset]
            let function = buffer[offset + 1]
            let flags = buffer[offset + 2]
            let length = Int(buffer[offset + 3])
            let totalLength = 4 + length

            guard end - offset >= totalLength else {
                break
            }

            let payloadStart = offset + 4
            let payloadEnd = offset + totalLength
            let payload = Data(buffer[payloadStart..<payloadEnd])

            frames.append(BMAPFrame(rawBlock: block, function: function, flags: flags, payload: payload))
            offset = payloadEnd
        }

        if offset == end {
            buffer.removeAll(keepingCapacity: true)
        } else if offset > buffer.startIndex {
            buffer.removeFirst(offset - buffer.startIndex)
        }

        return frames
    }

    func reset() {
        buffer.removeAll(keepingCapacity: true)
    }
}

// MARK: - Domain Models

enum ImmersiveAudioMode: UInt8, CaseIterable, Identifiable, Equatable {
    case off    = 0x00
    case still  = 0x01
    case motion = 0x02

    var id: UInt8 { rawValue }

    var label: String {
        switch self {
        case .off:    return "Off"
        case .still:  return "Still"
        case .motion: return "Motion"
        }
    }

    var subtitle: String {
        switch self {
        case .off:    return "Stereo"
        case .still:  return "Fixed"
        case .motion: return "Head-tracked"
        }
    }

    var icon: String {
        switch self {
        case .off:
            return "speaker.wave.2"
        case .still:
            if #available(macOS 26.0, *) { return "person.spatialaudio.stereo.fill" }
            return "person.wave.2"
        case .motion:
            if #available(macOS 26.0, *) { return "person.spatialaudio.fill" }
            return "person.wave.2.fill"
        }
    }
}

/// Live settings (1F.0A) carry noise control, spatial audio and wind settings together.
/// Keep all other bytes intact, including any flags we do not interpret.
struct LiveAudioSettings: Equatable {
    private let bytes: [UInt8]
    let immersive: ImmersiveAudioMode

    init?(_ payload: Data) {
        let bytes = [UInt8](payload)
        guard bytes.count == 5, let mode = ImmersiveAudioMode(rawValue: bytes[2]) else { return nil }
        self.bytes = bytes
        immersive = mode
    }

    func settingImmersive(_ mode: ImmersiveAudioMode) -> BMAPFrame {
        var updated = bytes
        updated[2] = mode.rawValue
        return BMAPFrame(block: .audioModes, function: 0x0A, op: .setGet, payload: updated)
    }
}

struct AudioModeSlot: Identifiable, Equatable {
    let slotId: UInt8
    let presetType: UInt8
    let isCustom: Bool
    let inCycle: Bool
    let name: String
    let awareFlag: UInt8
    let transparencyLevel: UInt8 // 0 = Full ANC (Quiet), 10 = Full Transparency (Aware)
    let windBlock: Bool
    let immersionMode: ImmersiveAudioMode

    var id: UInt8 { slotId }

    var isEmptyCustomSlot: Bool {
        isCustom && (name.isEmpty || name == "None")
    }

    var ancPercent: Int {
        let clamped = min(Int(transparencyLevel), 10)
        return (10 - clamped) * 10
    }

    var subtitle: String {
        switch presetType {
        case 0x01: return "Max Noise Cancellation"
        case 0x02: return "Full Transparency"
        case 0x22: return "ANC + Spatial Motion"
        case 0x24: return "ANC + Spatial Still"
        default:
            var parts: [String] = []
            if transparencyLevel == 0 {
                parts.append("Full ANC")
            } else if transparencyLevel >= 10 {
                parts.append("Full Aware")
            } else {
                parts.append("ANC \(ancPercent)%")
            }
            if windBlock { parts.append("Wind Block") }
            if immersionMode != .off { parts.append(immersionMode.label) }
            return parts.joined(separator: " · ")
        }
    }

    var sfSymbol: String {
        switch presetType {
        case 0x01: return "waveform.slash"
        case 0x02: return "ear"
        case 0x22: return "dot.radiowaves.left.and.right"
        case 0x24: return "film"
        default:
            if windBlock { return "wind" }
            if transparencyLevel >= 7 { return "ear" }
            return "slider.horizontal.3"
        }
    }
}

struct BatteryInfo: Equatable {
    var left: Int?
    var right: Int?
    var caseLevel: Int?
    var combined: Int?

    var primaryDisplay: Int? {
        if let l = left, let r = right {
            return min(l, r)
        }
        return combined ?? left ?? right
    }
}

struct EqualizerState: Equatable {
    var bass: Int = 0
    var mid: Int = 0
    var treble: Int = 0
    var minGain: Int = -10
    var maxGain: Int = 10

    struct Preset: Identifiable, Equatable {
        let id: String
        let name: String
        let bass: Int
        let mid: Int
        let treble: Int
    }

    static let presets: [Preset] = [
        Preset(id: "flat",         name: "Flat",         bass:  0, mid:  0, treble:  0),
        Preset(id: "bass_boost",   name: "Bass Boost",   bass:  6, mid:  2, treble:  0),
        Preset(id: "bass_reduce",  name: "Bass Reducer", bass: -6, mid:  0, treble:  0),
        Preset(id: "vocal",        name: "Vocal",        bass: -2, mid:  5, treble:  3),
        Preset(id: "treble_boost", name: "Treble Boost", bass:  0, mid:  2, treble:  6),
        Preset(id: "vshape",       name: "V-Shape",      bass:  4, mid: -2, treble:  4),
    ]

    var matchingPresetID: String? {
        Self.presets.first(where: { $0.bass == bass && $0.mid == mid && $0.treble == treble })?.id
    }
}

struct PairedHostDevice: Identifiable, Equatable {
    let macBytes: [UInt8]
    var name: String
    var connectionStatus: UInt8 // 0 = disconnected, 1 = connected, 3 = connected (local host)
    var isActiveAudioSource: Bool = false

    var id: String { macString }

    var macString: String {
        macBytes.map { String(format: "%02X", $0) }.joined(separator: ":")
    }

    var isConnected: Bool {
        connectionStatus != 0
    }

    var isThisMac: Bool {
        connectionStatus == 3
    }
}

struct BoseDeviceInfo: Equatable {
    var productName: String = "Bose Earbuds"
    var productID: UInt16 = 0
    var firmwareVersion: String = ""
    var serialNumber: String = ""
    var bmapVersion: String = ""
    var address: String = ""

    var modelLabel: String {
        switch productID {
        case 0x4062: return "QuietComfort Ultra Earbuds (2nd Gen)"
        case 0x4066: return "QuietComfort Ultra"
        case 0x4065: return "QuietComfort Ultra Earbuds"
        case 0x4024: return "QuietComfort 45"
        case 0x4020: return "Noise Cancelling Headphones 700"
        default:     return productID == 0 ? "Bose Bluetooth Audio" : String(format: "Bose Device (0x%04X)", productID)
        }
    }
}

// MARK: - BMAP Command Builders & Parsers

enum BMAPCommands {
    // Device Info (0x00)
    static let getBMAPVersion    = BMAPFrame(block: .productInfo, function: 0x01, op: .get)
    static let getFunctionBlocks = BMAPFrame(block: .productInfo, function: 0x02, op: .get)
    static let getProductInfo    = BMAPFrame(block: .productInfo, function: 0x03, op: .get)
    static let getFirmware       = BMAPFrame(block: .productInfo, function: 0x05, op: .get)
    static let getSerialNumber   = BMAPFrame(block: .productInfo, function: 0x07, op: .get)

    // Settings (0x01)
    static let getProductName    = BMAPFrame(block: .settings, function: 0x02, op: .get)
    static let getCNC            = BMAPFrame(block: .settings, function: 0x05, op: .get)
    static let getEqualizer      = BMAPFrame(block: .settings, function: 0x07, op: .get)

    static func setEqualizerBand(band: UInt8, value: Int) -> BMAPFrame {
        let clamped = Int8(max(Int(Int8.min), min(Int(Int8.max), value)))
        return BMAPFrame(block: .settings, function: 0x07, op: .setGet, payload: [UInt8(bitPattern: clamped), band])
    }

    // Status (0x02)
    static let getBattery        = BMAPFrame(block: .status, function: 0x02, op: .get)

    // Device Management (0x04)
    static let getPairedDevices  = BMAPFrame(block: .deviceManagement, function: 0x04, op: .get)

    static func getDeviceInfo(mac: [UInt8]) -> BMAPFrame {
        BMAPFrame(block: .deviceManagement, function: 0x05, op: .get, payload: mac)
    }

    static func connectDevice(mac: [UInt8]) -> BMAPFrame {
        BMAPFrame(block: .deviceManagement, function: 0x01, op: .start, payload: [0x00] + mac)
    }

    static func disconnectDevice(mac: [UInt8]) -> BMAPFrame {
        BMAPFrame(block: .deviceManagement, function: 0x02, op: .start, payload: mac)
    }

    // Audio Management (0x05)
    static let getAudioSource    = BMAPFrame(block: .audioManagement, function: 0x01, op: .get)
    static let getVolume         = BMAPFrame(block: .audioManagement, function: 0x05, op: .get)

    static func setVolume(_ level: UInt8) -> BMAPFrame {
        BMAPFrame(block: .audioManagement, function: 0x05, op: .setGet, payload: [level])
    }

    // Notifications (0x09)
    // Subscribes to blocks: 0x01 (Settings), 0x02 (Status/Battery), 0x04 (Devices), 0x05 (Audio), 0x1F (AudioModes)
    // Bitmask: (1<<1)|(1<<2)|(1<<4)|(1<<5)|(1<<31) = 0x80000036
    static let subscribeNotifications = BMAPFrame(
        block: .notifications,
        function: 0x02,
        op: .setGet,
        payload: [0x01, 0x80, 0x00, 0x00, 0x36]
    )

    // AudioModes (0x1F)
    static let getLiveAudioSettings = BMAPFrame(block: .audioModes, function: 0x0A, op: .get)
    static let getAudioModesSummary = BMAPFrame(block: .audioModes, function: 0x02, op: .get)
    static let getActiveAudioMode   = BMAPFrame(block: .audioModes, function: 0x03, op: .get)

    static func getAudioModeSlot(_ slot: UInt8) -> BMAPFrame {
        BMAPFrame(block: .audioModes, function: 0x06, op: .get, payload: [slot])
    }

    static func setActiveAudioMode(_ slot: UInt8, announce: Bool = false) -> BMAPFrame {
        BMAPFrame(block: .audioModes, function: 0x03, op: .start, payload: [slot, announce ? 0x01 : 0x00])
    }
}

enum BMAPDecoder {
    /// Decode a UTF-8 wire string, stopping at NUL and stripping ANSI escape sequences,
    /// control characters, and Unicode bidirectional overrides.
    static func decodeString(_ payload: Data) -> String? {
        let trimmed = payload.prefix(while: { $0 != 0 })
        guard let raw = String(bytes: trimmed, encoding: .utf8) else { return nil }
        return sanitize(raw)
    }

    static func sanitize(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        result.reserveCapacity(text.unicodeScalars.count)
        let scalars = text.unicodeScalars
        var idx = scalars.startIndex

        while idx < scalars.endIndex {
            let v = scalars[idx].value
            if v == 0x1B { // ESC: skip CSI (\e[...X) or OSC (\e]...\a or \e\\)
                idx = scalars.index(after: idx)
                guard idx < scalars.endIndex else { break }
                let next = scalars[idx].value
                if next == 0x5B { // '[' CSI
                    idx = scalars.index(after: idx)
                    while idx < scalars.endIndex {
                        let c = scalars[idx].value
                        idx = scalars.index(after: idx)
                        if (0x40...0x7E).contains(c) { break }
                    }
                } else if next == 0x5D { // ']' OSC
                    idx = scalars.index(after: idx)
                    while idx < scalars.endIndex {
                        let c = scalars[idx].value
                        idx = scalars.index(after: idx)
                        if c == 0x07 { break }
                        if c == 0x1B, idx < scalars.endIndex, scalars[idx].value == 0x5C {
                            idx = scalars.index(after: idx)
                            break
                        }
                    }
                } else {
                    idx = scalars.index(after: idx)
                }
                continue
            }

            let isControl = v < 0x20 || v == 0x7F || (0x80...0x9F).contains(v)
            let isBidi = v == 0x061C || v == 0x200E || v == 0x200F
                || (0x202A...0x202E).contains(v) || (0x2066...0x2069).contains(v)
            if !isControl && !isBidi {
                result.append(scalars[idx])
            }
            idx = scalars.index(after: idx)
        }

        return String(result)
    }

    static func parseAudioModeSlot(_ payload: Data) -> AudioModeSlot? {
        guard payload.count >= 46 else { return nil }
        let base = payload.startIndex
        let slotId = payload[base]
        let presetType = payload[base + 2]
        let isCustom = payload[base + 3] != 0
        let inCycle = payload[base + 5] != 0

        let nameData = Data(payload[(base + 6)..<(base + 41)])
        let name = decodeString(nameData) ?? "Mode \(slotId)"

        let awareFlag = payload[base + 41]
        let transparencyLevel = payload[base + 42]
        let windBlock = payload[base + 43] != 0
        let immersion = ImmersiveAudioMode(rawValue: payload[base + 44]) ?? .off

        return AudioModeSlot(
            slotId: slotId,
            presetType: presetType,
            isCustom: isCustom,
            inCycle: inCycle,
            name: name,
            awareFlag: awareFlag,
            transparencyLevel: transparencyLevel,
            windBlock: windBlock,
            immersionMode: immersion
        )
    }

    static func parseBattery(_ payload: Data) -> BatteryInfo {
        var info = BatteryInfo()
        var idx = payload.startIndex
        let end = payload.endIndex
        while idx + 3 < end {
            let pct = Int(payload[idx])
            let component = payload[idx + 3]
            if pct <= 100 {
                switch component {
                case 0x01: info.left = pct
                case 0x02: info.right = pct
                case 0x03: info.caseLevel = pct
                case 0x04, 0x00: info.combined = pct
                default: break
                }
            }
            idx += 4
        }
        return info
    }

    static func parseEqualizer(_ payload: Data) -> EqualizerState? {
        guard payload.count >= 12 else { return nil }
        var state = EqualizerState()
        var idx = payload.startIndex
        let end = payload.endIndex
        var sawBand = false
        while idx + 3 < end {
            let minVal = Int(Int8(bitPattern: payload[idx]))
            let maxVal = Int(Int8(bitPattern: payload[idx + 1]))
            guard minVal < maxVal else { return nil }
            let curVal = max(minVal, min(maxVal, Int(Int8(bitPattern: payload[idx + 2]))))
            let bandId = payload[idx + 3]
            state.minGain = minVal
            state.maxGain = maxVal
            switch bandId {
            case 0x00: state.bass = curVal; sawBand = true
            case 0x01: state.mid = curVal; sawBand = true
            case 0x02: state.treble = curVal; sawBand = true
            default: break
            }
            idx += 4
        }
        return sawBand ? state : nil
    }

    static func parsePairedMACs(_ payload: Data) -> [[UInt8]] {
        guard payload.count >= 7 else { return [] }
        var macs: [[UInt8]] = []
        var idx = payload.startIndex + 1 // byte 0 is header/status
        let end = payload.endIndex
        while idx + 5 < end {
            macs.append(Array(payload[idx..<(idx + 6)]))
            idx += 6
        }
        return macs
    }

    static func parsePairedDeviceInfo(_ payload: Data) -> PairedHostDevice? {
        guard payload.count >= 10 else { return nil }
        let base = payload.startIndex
        let mac = Array(payload[base..<(base + 6)])
        let status = payload[base + 6]
        let nameData = Data(payload[(base + 9)...])
        let fallback = mac.map { String(format: "%02X", $0) }.joined(separator: ":")
        let decoded = decodeString(nameData)
        let name = (decoded?.isEmpty == false ? decoded : nil) ?? fallback
        return PairedHostDevice(macBytes: mac, name: name, connectionStatus: status)
    }

    static func parseActiveAudioSourceMAC(_ payload: Data) -> [UInt8]? {
        guard payload.count >= 9 else { return nil }
        let base = payload.startIndex
        return Array(payload[(base + 3)..<(base + 9)])
    }
}
