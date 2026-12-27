import AppKit
import Combine
import ServiceManagement
import SwiftUI

@main
@MainActor
struct Evals {
    static var checks = 0
    static func check(_ condition: @autoclosure () -> Bool, _ description: String) {
        guard condition() else {
            print("FAIL: \(description)")
            exit(1)
        }
        checks += 1
    }

    static func waitUntil(timeout: TimeInterval = 2.0, _ condition: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
    }

    static func main() {
        _ = NSApplication.shared
        checkCLI()
        checkProtocol()
        checkPolicy()
        checkArtwork()
        checkMenu()
        checkAudioChanges()
        checkPopover()
        checkQueue()
        checkTelemetry()
        checkSession()
        checkHostsAndPower()
        checkLaunchAtLogin()
        if CommandLine.arguments.contains("--idle") { checkIdle() }
        if CommandLine.arguments.contains("--live") { checkLiveDevice() }
        print("PASS: \(checks) checks")
    }

    static func checkCLI() {
        check(CLICommand([]) == .help, "No arguments show help")
        check(CLICommand(["mode", "aware", "--announce"]) == .mode(1, announce: true), "Announced mode")
        check(CLICommand(["volume", "32"]) == nil, "Reject excessive volume")
        check(CLICommand(["eq", "-11", "0", "5"]) == nil, "Reject unsupported gain")
        check(CLICommand(["eq", "-10", "0", "10"]) == .eq(-10, 0, 10), "Accept EQ limits")
        check(CLICommand(["status"]) == .status(identifiers: false), "Private status by default")
        check(CLICommand(["status", "--identifiers"]) == .status(identifiers: true), "Explicit identifier display")
        check(CLICommand(["status", "--unknown"]) == nil, "Reject unknown flags")
        let standard = CLIStatus(identifiers: false)
        let detailed = CLIStatus(identifiers: true)
        for query in [BMAPCommands.getProductName, BMAPCommands.getSerialNumber] {
            check(!standard.queries.contains(query) && detailed.queries.contains(query), "Identifier query is opt-in")
        }
        let custom = AudioModeSlot(slotId: 5, presetType: 0, isCustom: true, inCycle: true,
                                   name: "Example", awareFlag: 0, transparencyLevel: 1,
                                   windBlock: false, immersionMode: .off)
        check(standard.modeName(custom) == "Custom" && detailed.modeName(custom) == custom.name, "Custom mode privacy")
    }

    static func checkProtocol() {
        // Oversized payload must truncate consistently with the 1-byte wire length header.
        let huge = BMAPFrame(block: 0x01, function: 0x02, op: .status, payload: Data(repeating: 0x41, count: 300))
        let encoded = huge.encode()
        check(encoded.count == 4 + 255 && encoded[3] == 255, "Encode caps payload at 255 bytes without trailing frame leak")
        let reparsed = BMAPFrameParser().append(encoded)
        check(reparsed.count == 1 && reparsed[0].payload.count == 255, "Capped frame roundtrips cleanly")

        // Sanitize NUL-terminated, ANSI CSI/OSC escape sequences and bidi override strings.
        let dirty = Data("\u{1B}[31mBose\u{1B}[0m \u{1B}]52;c;evil\u{07}Ultra\u{202E}2\u{00}TRAILING".utf8)
        check(BMAPDecoder.decodeString(dirty) == "Bose Ultra2", "Strip ANSI/OSC escapes, bidi overrides and trailing NUL")
        let normal = Data("Café Earbuds 🎧".utf8)
        check(BMAPDecoder.decodeString(normal) == "Café Earbuds 🎧", "Preserve valid UTF-8 text")

        // Reject malformed EQ frames that would crash SwiftUI Slider ranges.
        let zeroedEQ = Data(repeating: 0, count: 12)
        check(BMAPDecoder.parseEqualizer(zeroedEQ) == nil, "Reject zeroed EQ range (min == max)")
        let invertedEQ = Data([10, UInt8(bitPattern: -10), 0, 0, 10, UInt8(bitPattern: -10), 0, 1, 10, UInt8(bitPattern: -10), 0, 2])
        check(BMAPDecoder.parseEqualizer(invertedEQ) == nil, "Reject inverted EQ range (min > max)")
        let clampedEQ = Data([UInt8(bitPattern: -6), 6, 40, 0, UInt8(bitPattern: -6), 6, UInt8(bitPattern: -40), 1, UInt8(bitPattern: -6), 6, 2, 2])
        let parsedEQ = BMAPDecoder.parseEqualizer(clampedEQ)
        check(parsedEQ == EqualizerState(bass: 6, mid: -6, treble: 2, minGain: -6, maxGain: 6), "Clamp EQ gains to reported bounds")

        // Valid SF Symbols for all immersive modes on current OS.
        for mode in ImmersiveAudioMode.allCases {
            check(NSImage(systemSymbolName: mode.icon, accessibilityDescription: nil) != nil,
                  "Valid SF Symbol for immersive mode \(mode.label)")
        }
    }

    static func checkPolicy() {
        var policy = ActivityPolicy()
        check(policy.refreshInterval == nil, "No background polling")
        policy.visible.insert(.popover)
        check(policy.refreshInterval == 45, "Foreground polling")
        policy.visible.insert(.window)
        policy.visible.remove(.popover)
        check(policy.refreshInterval == 45, "Closing popover leaves visible window live")
        policy.lowPower = true
        check(policy.refreshInterval == 120, "Low Power Mode")
        policy.displayAsleep = true
        check(policy.refreshInterval == nil, "Display sleep")
        policy.displayAsleep = false
        policy.sleeping = true
        check(policy.refreshInterval == nil && policy.nextRetry() == nil, "System sleep")
        policy.sleeping = false
        policy.visible.remove(.window)
        check(policy.refreshInterval == nil, "Last view closed")
        check((0..<4).compactMap { _ in policy.nextRetry() } == [2, 8, 30, 120], "Reconnect backoff")
        check(policy.nextRetry() == nil, "No unlimited retry loop")
        policy.resetRetries()
        check(policy.nextRetry() == 2, "Recovery after new connection event")
    }

    static func checkArtwork() {
        let icons = [QCArtwork.left, QCArtwork.right, QCArtwork.pair, QCArtwork.chargingCase]
        for icon in icons {
            check(icon.isTemplate, "Artwork follows system tint")
            guard let data = icon.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data) else {
                check(false, "Rasterise device artwork")
                return
            }
            let alpha = (0..<bitmap.pixelsHigh).flatMap { y in
                (0..<bitmap.pixelsWide).compactMap { x in bitmap.colorAt(x: x, y: y)?.alphaComponent }
            }
            check(alpha.contains { $0 > 0.9 } && alpha.contains { $0 < 0.1 }, "Visible glyph on a transparent background")
        }
        check(QCArtwork.left.tiffRepresentation != QCArtwork.right.tiffRepresentation, "Distinct earbud sides")
        check(QCArtwork.pair.size.width <= 26 && QCArtwork.pair.size.height <= 18, "Pair fits the offline status item")
    }

    static func checkMenu() {
        check(StatusMenu.showsMenu(for: .rightMouseUp, modifiers: []), "Secondary click")
        check(StatusMenu.showsMenu(for: .leftMouseUp, modifiers: .control), "Control-click")
        check(!StatusMenu.showsMenu(for: .leftMouseUp, modifiers: []), "Normal click")
        check(!StatusMenu.showsMenu(for: nil, modifiers: []), "Accessibility press")
        let manager = BoseBluetoothManager(automaticallyConnect: false)
        var opened = false
        let status = StatusMenu(manager: manager) { opened = true }
        let offline = status.makeMenu()
        check(offline.item(withTitle: "Reconnect")?.isEnabled == true, "Offline reconnect")
        check(offline.item(withTitle: "Immersive Audio") == nil, "No offline controls")
        manager.connectionState = .connecting("Connecting")
        check(status.makeMenu().item(withTitle: "Reconnect") == nil, "No overlapping reconnect")
        manager.connectionState = .connected
        check(StatusMenu.LabelState(connected: true, modes: [], slot: 0).width == 34,
              "Connected item stays compact before modes load")
        manager.battery = BatteryInfo(combined: 82)
        check(status.makeMenu().item(withTitle: "Battery 82%") != nil, "Combined-only battery appears in right-click menu")
        manager.battery = BatteryInfo(left: 33, right: 77)
        for (id, name) in [(5, "Custom"), (2, "None"), (0, "Quiet")] {
            var bytes = [UInt8](repeating: 0, count: 46)
            bytes[0] = UInt8(id)
            bytes[3] = id == 0 ? 0 : 1
            bytes.replaceSubrange(6..<(6 + name.utf8.count), with: name.utf8)
            manager.handleFrame(BMAPFrame(block: .audioModes, function: 6, op: .status, payload: bytes))
        }
        let labels = [UInt8(0), 5, 255].map { StatusMenu.LabelState(connected: true, modes: manager.modes, slot: $0) }
        check(Set(labels.map(\.width)).count == 1 && labels[0].title != labels[1].title,
              "Popover anchor stays fixed even when the title changes")
        let menu = status.makeMenu()
        check(menu.item(withTitle: "L 33%   R 77%") != nil, "Partial battery data")
        check(menu.item(withTitle: "Quiet")?.state == .on, "Check active mode")
        check(menu.item(withTitle: "None") == nil, "Hide empty custom slots")
        check(menu.indexOfItem(withTitle: "Custom") > menu.indexOfItem(withTitle: "Quiet"), "Sort by slot")
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "Custom"))
        check(manager.activeModeSlot == 5, "Select by slot rather than menu index")
        guard let audio = menu.item(withTitle: "Immersive Audio")?.submenu else {
            check(false, "Immersive audio menu exists")
            return
        }
        check(audio.item(withTitle: "Off")?.state == .on, "Check active immersive mode")
        audio.performActionForItem(at: audio.indexOfItem(withTitle: "Motion"))
        check(manager.immersiveAudio == .motion, "Immersive action")
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "Open Bose Control"))
        check(opened, "Open window action")
        check(menu.item(withTitle: "Quit Bose Control")?.keyEquivalent == "q", "Quit shortcut")
        manager.disconnect()
        audio.performActionForItem(at: audio.indexOfItem(withTitle: "Still"))
        check(manager.immersiveAudio == .motion, "Ignore stale action after disconnect")
    }

    // Keep a single hosting view mounted. Recreating it for each state masks stale ForEach content.
    static func checkPopover() {
        let manager = BoseBluetoothManager(automaticallyConnect: false)
        manager.connectionState = .connected
        for (index, name) in ["Quiet", "Aware", "Immersion", "Cinema"].enumerated() {
            var bytes = [UInt8](repeating: 0, count: 46)
            bytes[0] = UInt8(index)
            bytes[2] = [1, 2, 34, 36][index]
            bytes[44] = [0, 0, 2, 1][index]
            bytes.replaceSubrange(6..<(6 + name.utf8.count), with: name.utf8)
            manager.handleFrame(BMAPFrame(block: .audioModes, function: 6, op: .status, payload: bytes))
        }
        // AppKit's offscreen cache omits GPU glass layers. Measure the native view too,
        // and use the same controls with their solid fallback for colour assertions.
        let native = NSHostingView(rootView: ControlCenterView(manager: manager))
        let view = NSHostingView(rootView: ControlCenterView(manager: manager).environment(\.audioGlassEnabled, false))
        let initialSize = native.fittingSize
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: initialSize), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.contentView = view
        defer { window.contentView = nil; manager.disconnect() }

        func checkSelection(slot: Int, spatial: Int) {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.12))
            view.layoutSubtreeIfNeeded()
            check(native.fittingSize == initialSize && view.fittingSize == initialSize, "Mode change keeps the popover size stable")
            guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                check(false, "Capture the mounted control panel")
                return
            }
            view.cacheDisplay(in: view.bounds, to: image)
            // Sample the coloured fill away from text and icons, in points at either display scale.
            func highlighted(_ x: Int, _ y: Int) -> Bool {
                let pixel = image.colorAt(x: x * image.pixelsWide / Int(initialSize.width),
                                          y: y * image.pixelsHigh / Int(initialSize.height))
                return (pixel?.usingColorSpace(.deviceRGB)?.saturationComponent ?? 0) > 0.28
            }
            let cards = (0..<4).filter { highlighted(39 + 78 * $0, 178) }
            let buttons = (0..<3).filter { highlighted(52 + 104 * $0, 303) }
            check(cards == [slot], "Exactly the requested listening mode is highlighted for slot \(slot)")
            check(buttons == [spatial], "Exactly the requested spatial control is highlighted for setting \(spatial)")
        }

        for slot in 0..<4 {
            manager.selectMode(UInt8(slot))
            manager.handleFrame(BMAPFrame(block: .audioModes, function: 3, op: .status, payload: [UInt8(slot)]))
            checkSelection(slot: slot, spatial: [0, 0, 2, 1][slot])
        }
        for mode in [ImmersiveAudioMode.off, .motion, .still] {
            manager.setImmersiveAudio(mode)
            manager.handleFrame(BMAPFrame(block: .audioModes, function: 10, op: .status, payload: [0, 0, mode.rawValue, 0, 1]))
            checkSelection(slot: 3, spatial: Int(mode.rawValue))
        }
    }

    static func checkAudioChanges() {
        var writes: [BMAPFrame] = []
        let manager = BoseBluetoothManager(automaticallyConnect: false) { writes.append($0) }
        manager.connectionState = .connected
        func slot(_ value: UInt8, op: BMAPOperator = .status) {
            manager.handleFrame(BMAPFrame(block: .audioModes, function: 3, op: op, payload: [value]))
        }
        func settings(_ spatial: UInt8) {
            manager.handleFrame(BMAPFrame(block: .audioModes, function: 10, op: .status, payload: [7, 1, spatial, 1, 1]))
        }
        manager.selectMode(1)
        manager.selectMode(2)
        slot(1, op: .result)
        slot(0, op: .processing)
        slot(0)
        check(manager.activeModeSlot == 2, "Late replies cannot undo a rapid mode switch")
        slot(2)
        settings(2)
        check(manager.activeModeSlot == 2 && manager.immersiveAudio == .motion, "Immersion updates without reopening")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.35))
        writes.removeAll()
        manager.setImmersiveAudio(.still)
        waitUntil { writes == [BMAPCommands.getLiveAudioSettings] }
        check(writes == [BMAPCommands.getLiveAudioSettings], "Read live audio settings before editing")
        settings(2)
        settings(2)
        slot(255)
        settings(1)
        waitUntil { writes.contains { $0.op == .setGet } }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
        let edits = writes.filter { $0.op == .setGet }
        check(edits.count == 1 && edits.first?.encode() == Data([31,10,2,5,7,1,1,1,1]),
              "Write only spatial byte, preserving noise control, wind and ANC")
        check(manager.activeModeSlot == 255 && manager.immersiveAudio == .still, "Custom live setting confirmed")
        check(LiveAudioSettings(Data([0,0,2])) == nil && LiveAudioSettings(Data([0,0,9,0,1])) == nil,
              "Invalid settings are never used as write templates")
        manager.setImmersiveAudio(.off)
        manager.handleFrame(BMAPFrame(block: .audioModes, function: 10, op: .error, payload: [4]))
        check(manager.immersiveAudio == .still && manager.lastError != nil, "Rejected change rolls back")
        manager.selectMode(1)
        manager.setImmersiveAudio(.motion)
        settings(0)
        check(manager.immersiveAudio == .motion, "Ignore old configuration while preset is changing")
        slot(1)
        settings(0)
        settings(2)
        check(manager.immersiveAudio == .motion && manager.lastError == nil, "Queued spatial change confirmed")
        manager.disconnect()
    }

    static func checkQueue() {
        var writes: [BMAPFrame] = []
        let queue = CommandQueue { writes.append($0) }
        queue.enqueue(BMAPCommands.subscribeNotifications)
        for _ in 0..<100 { queue.enqueue(BMAPCommands.getBattery) }
        queue.enqueue(BMAPCommands.setVolume(9))
        queue.enqueue(BMAPCommands.getAudioModeSlot(1))
        queue.enqueue(BMAPCommands.getAudioModeSlot(2))
        waitUntil { writes.count == 5 }
        check(writes == [BMAPCommands.subscribeNotifications, BMAPCommands.setVolume(9), BMAPCommands.getBattery,
                         BMAPCommands.getAudioModeSlot(1), BMAPCommands.getAudioModeSlot(2)],
              "Prioritise edits and deduplicate only identical reads")
        // Reset pacing window so getVolume writes immediately while setVolume(11) is queued and cancelled.
        queue.reset()
        queue.enqueue(BMAPCommands.getVolume)
        queue.enqueue(BMAPCommands.setVolume(11))
        queue.reset()
        queue.enqueue(BMAPCommands.getFirmware)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        check(writes.suffix(2) == [BMAPCommands.getVolume, BMAPCommands.getFirmware], "Cancel stale writes")
    }

    static func checkSession() {
        var writes: [BMAPFrame] = []
        let manager = BoseBluetoothManager(automaticallyConnect: false) { writes.append($0) }
        manager.connectionState = .connected
        for level in 0...100 {
            manager.setVolume(level)
            manager.setEqualizerBand(band: 1, value: -level)
        }
        waitUntil { writes.count == 2 }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        check(writes.count == 2 && writes.contains(BMAPCommands.setVolume(31)) &&
              writes.contains(BMAPCommands.setEqualizerBand(band: 1, value: -10)),
              "Slider bursts send only the two final clamped values")
        writes.removeAll()
        manager.setVolume(11)
        manager.setEqualizerBand(band: 0, value: 4)
        manager.disconnect()
        manager.connectionState = .connected
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
        check(writes.isEmpty, "Debounced edits cannot reach a new device")

        let mode = BMAPFrame(block: .audioModes, function: 3, op: .status, payload: [1])
        for _ in 0..<1_000 { manager.handleFrame(mode) }
        waitUntil { !writes.isEmpty }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        check(writes == [BMAPCommands.getLiveAudioSettings], "One hidden mode sync for 1,000 identical pushes")
        writes.removeAll()
        manager.setVisible(.window, true)
        manager.setVisible(.popover, true)
        manager.setVisible(.window, false)
        waitUntil(timeout: 3.0) { writes.contains(BMAPCommands.getAudioSource) }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        check(writes.filter { $0 == BMAPCommands.getPairedDevices }.count == 1, "Load panel details once")
        check(writes.filter { $0 == BMAPCommands.getAudioSource }.count == 1, "No duplicate source refresh")
        writes.removeAll()
        manager.setVisible(.popover, false)
        manager.setVisible(.popover, true)
        manager.setVisible(.popover, false)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        check(writes.isEmpty, "Reopening fresh controls sends no traffic")
        for _ in 0..<100 { manager.refreshAll() }
        waitUntil(timeout: 5.0) { writes.count == 21 }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        check(writes.count == 21 && writes.first == BMAPCommands.subscribeNotifications,
              "100 refresh clicks produce one complete refresh")
        manager.disconnect()
    }

    static func checkHostsAndPower() {
        var writes: [BMAPFrame] = []
        let manager = BoseBluetoothManager(automaticallyConnect: false) { writes.append($0) }
        manager.connectionState = .connected

        // Paired hosts: active audio source first, then connected, then name + MAC tie-breaker.
        let macA: [UInt8] = [0xAA, 0xBB, 0xCC, 0x00, 0x00, 0x02]
        let macB: [UInt8] = [0xAA, 0xBB, 0xCC, 0x00, 0x00, 0x01]
        let macLocal: [UInt8] = [0x11, 0x22, 0x33, 0x44, 0x55, 0x66]
        func hostFrame(_ mac: [UInt8], status: UInt8, name: String) -> BMAPFrame {
            BMAPFrame(block: .deviceManagement, function: 5, op: .status,
                      payload: mac + [status, 0, 0] + Array(name.utf8) + [0])
        }
        manager.handleFrame(hostFrame(macA, status: 0, name: "Phone"))
        manager.handleFrame(hostFrame(macB, status: 0, name: "Phone"))
        manager.handleFrame(hostFrame(macLocal, status: 3, name: "Mac"))
        check(manager.pairedHosts.map(\.macBytes) == [macLocal, macB, macA],
              "Deterministic host sorting with MAC tie-breaker")
        manager.handleFrame(BMAPFrame(block: .audioManagement, function: 1, op: .status, payload: [0, 0, 0] + macA))
        check(manager.pairedHosts.first?.macBytes == macA && manager.pairedHosts.first?.isActiveAudioSource == true,
              "Active audio source promoted to top")

        // Guard against disconnecting this Mac.
        writes.removeAll()
        if let local = manager.pairedHosts.first(where: \.isThisMac) {
            manager.disconnectPairedHost(local)
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        check(writes.isEmpty, "Refuse to disconnect local Mac host")

        // Suppress stale volume echo while slider drag is debouncing.
        writes.removeAll()
        manager.setVolume(20)
        manager.handleFrame(BMAPFrame(block: .audioManagement, function: 5, op: .status, payload: [31, 10]))
        check(manager.volume == 20, "Ignore stale volume echo mid-drag")
        waitUntil { writes.contains(BMAPCommands.setVolume(20)) }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.35))
        manager.handleFrame(BMAPFrame(block: .audioManagement, function: 5, op: .status, payload: [31, 10]))
        check(manager.volume == 10, "Accept external volume change after suppression window")

        // Background power-state notification must not deadlock or race when pumping MainRunLoop.
        var posted = false
        DispatchQueue.global(qos: .utility).async {
            NotificationCenter.default.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
            DispatchQueue.main.async { posted = true }
        }
        waitUntil { posted }
        check(posted, "Background power-state notification delivered cleanly")
        manager.handlePowerChange(NSWorkspace.willSleepNotification)
        check(!manager.connectionState.isConnected, "Sleep disconnects cleanly")
        manager.disconnect()
    }

    final class MockLoginItemService: LoginItemService {
        var status: SMAppService.Status
        var registerCalls = 0
        var unregisterCalls = 0
        var openSettingsCalls = 0
        var registerHandler: ((MockLoginItemService) throws -> Void)?
        var unregisterHandler: ((MockLoginItemService) throws -> Void)?

        init(status: SMAppService.Status = .notRegistered) {
            self.status = status
        }

        func register() throws {
            registerCalls += 1
            if let registerHandler {
                try registerHandler(self)
            } else {
                status = .enabled
            }
        }

        func unregister() throws {
            unregisterCalls += 1
            if let unregisterHandler {
                try unregisterHandler(self)
            } else {
                status = .notRegistered
            }
        }

        func openSystemSettingsLoginItems() {
            openSettingsCalls += 1
        }
    }

    static func checkLaunchAtLogin() {
        enum MockError: Error { case failed }

        // Default state is disabled and never auto-registers on launch.
        let service = MockLoginItemService(status: .notRegistered)
        let manager = BoseBluetoothManager(automaticallyConnect: false, loginItemService: service)
        check(!manager.launchAtLogin && service.registerCalls == 0, "Launch at Login defaults to disabled without registering")

        // Enabling registers once and skips duplicate registration.
        manager.setLaunchAtLogin(true)
        check(manager.launchAtLogin && service.registerCalls == 1 && manager.lastError == nil, "Enable Launch at Login registers once")
        manager.setLaunchAtLogin(true)
        check(service.registerCalls == 1, "Skip duplicate Launch at Login registration")

        // Disabling unregisters once and skips duplicate unregistration.
        manager.setLaunchAtLogin(false)
        check(!manager.launchAtLogin && service.unregisterCalls == 1 && manager.lastError == nil, "Disable Launch at Login unregisters once")
        manager.setLaunchAtLogin(false)
        check(service.unregisterCalls == 1, "Skip duplicate Launch at Login unregistration")

        // Requires approval after register() succeeding.
        let approvalSuccess = MockLoginItemService(status: .notRegistered)
        approvalSuccess.registerHandler = { $0.status = .requiresApproval }
        let approvalManagerA = BoseBluetoothManager(automaticallyConnect: false, loginItemService: approvalSuccess)
        approvalManagerA.setLaunchAtLogin(true)
        check(!approvalManagerA.launchAtLogin && approvalSuccess.openSettingsCalls == 1 && approvalManagerA.lastError != nil,
              "Prompt for approval when register leaves status requiresApproval")

        // Requires approval when register() throws.
        let approvalThrow = MockLoginItemService(status: .notRegistered)
        approvalThrow.registerHandler = {
            $0.status = .requiresApproval
            throw MockError.failed
        }
        let approvalManagerB = BoseBluetoothManager(automaticallyConnect: false, loginItemService: approvalThrow)
        approvalManagerB.setLaunchAtLogin(true)
        check(!approvalManagerB.launchAtLogin && approvalThrow.openSettingsCalls == 1 && approvalManagerB.lastError != nil,
              "Prompt for approval when register throws with requiresApproval status")

        // Generic register/unregister errors keep real status and report error.
        let failing = MockLoginItemService(status: .notRegistered)
        failing.registerHandler = { _ in throw MockError.failed }
        let failingManager = BoseBluetoothManager(automaticallyConnect: false, loginItemService: failing)
        failingManager.setLaunchAtLogin(true)
        check(!failingManager.launchAtLogin && failing.openSettingsCalls == 0 && failingManager.lastError != nil,
              "Generic register error keeps Launch at Login off and sets error")
        failing.status = .enabled
        failingManager.refreshLaunchAtLogin()
        failing.unregisterHandler = { _ in throw MockError.failed }
        failingManager.setLaunchAtLogin(false)
        check(failingManager.launchAtLogin && failingManager.lastError != nil,
              "Generic unregister error keeps Launch at Login on and sets error")

        // Zero redundant UI publications on refreshLaunchAtLogin().
        var publications = 0
        let obs = manager.objectWillChange.sink { publications += 1 }
        manager.refreshLaunchAtLogin()
        check(publications == 0, "Unchanged Launch at Login refresh causes no UI invalidations")
        service.status = .enabled
        manager.refreshLaunchAtLogin()
        check(publications == 1 && manager.launchAtLogin, "Changed Launch at Login status publishes once")
        obs.cancel()

        // Status menu shows Launch at Login off by default and toggles when disconnected and connected.
        let menuService = MockLoginItemService(status: .notRegistered)
        let menuManager = BoseBluetoothManager(automaticallyConnect: false, loginItemService: menuService)
        let statusMenu = StatusMenu(manager: menuManager) {}
        let offlineMenu = statusMenu.makeMenu()
        let offlineIdx = offlineMenu.indexOfItem(withTitle: "Launch at Login")
        check(offlineIdx >= 0 && offlineMenu.item(at: offlineIdx)?.state == .off,
              "Disconnected status menu lists Launch at Login disabled by default")
        offlineMenu.performActionForItem(at: offlineIdx)
        check(menuManager.launchAtLogin && menuService.registerCalls == 1,
              "Status menu enables Launch at Login while disconnected")
        menuManager.connectionState = .connected
        let onlineMenu = statusMenu.makeMenu()
        let onlineIdx = onlineMenu.indexOfItem(withTitle: "Launch at Login")
        check(onlineIdx >= 0 && onlineMenu.item(at: onlineIdx)?.state == .on,
              "Connected status menu reflects enabled Launch at Login")
        onlineMenu.performActionForItem(at: onlineIdx)
        check(!menuManager.launchAtLogin && menuService.unregisterCalls == 1,
              "Status menu disables Launch at Login while connected")
        menuManager.disconnect()
    }

    static func checkIdle() {
        var writes: [BMAPFrame] = []
        let manager = BoseBluetoothManager(automaticallyConnect: false) { writes.append($0) }
        manager.connectionState = .connected
        manager.setVisible(.popover, true)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1))
        check(!writes.isEmpty, "Visible session started")
        manager.setVisible(.popover, false)
        writes.removeAll()
        // Both the old 8-second scan and 45-second refresh would have fired by now.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 60))
        check(writes.isEmpty, "No scheduled Bluetooth traffic for a hidden session")
        manager.setVisible(.window, true)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        check(writes == [BMAPCommands.getBattery, BMAPCommands.getActiveAudioMode, BMAPCommands.getAudioSource],
              "One stale telemetry refresh on return")
        manager.disconnect()
        print("60 seconds hidden, zero Bluetooth writes, three reads on return")
    }

    // Optional, read-only smoke test. Never log device identifiers or change audio settings.
    static func checkLiveDevice() {
        let manager = BoseBluetoothManager()
        let deadline = Date(timeIntervalSinceNow: 20)
        while Date() < deadline && ((manager.activeMode == nil && manager.activeModeSlot != 255) || manager.battery.primaryDisplay == nil) {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        }
        if !manager.connectionState.isConnected {
            print("Paired candidates: \(manager.availableDevices.count), connected: \(manager.availableDevices.filter(\.isConnected).count)")
            if case .disconnected(let reason) = manager.connectionState { print(reason) }
        }
        check(manager.connectionState.isConnected, "Live Bluetooth connection")
        check(manager.battery.primaryDisplay != nil && (manager.activeMode != nil || manager.activeModeSlot == 255), "Live menu telemetry")
        manager.setVisible(.popover, true)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 3))
        check(!manager.deviceInfo.firmwareVersion.isEmpty, "Live panel details")
        check(manager.lastError == nil, "No live RFCOMM write errors")
        manager.setVisible(.popover, false)
        manager.disconnect()
        print("Live menu and panel reads passed")
    }

    static func checkTelemetry() {
        let manager = BoseBluetoothManager(automaticallyConnect: false)
        manager.connectionState = .connected
        let frames = [
            BMAPFrame(block: .status, function: 2, op: .status, payload: [50, 0, 0, 1, 70, 0, 0, 2]),
            BMAPFrame(block: .audioModes, function: 3, op: .status, payload: [3]),
            BMAPFrame(block: .audioManagement, function: 1, op: .status, payload: [0, 0, 0, 1, 2, 3, 4, 5, 6]),
            BMAPFrame(block: .audioManagement, function: 5, op: .status, payload: [31, 13]),
            BMAPFrame(block: .audioModes, function: 10, op: .status, payload: [0, 0, 2, 0, 1])
        ]
        let parser = BMAPFrameParser()
        let wire = frames.reduce(into: Data()) { $0.append($1.encode()) }
        let decoded = wire.flatMap { parser.append(Data([$0])) }
        check(decoded == frames, "Fragmented RFCOMM stream")
        decoded.forEach(manager.handleFrame)
        check(manager.battery.right == 70 && manager.activeModeSlot == 3 && manager.volume == 13 &&
              manager.immersiveAudio == .motion && manager.activeAudioSourceMAC == [1,2,3,4,5,6], "Apply changed telemetry")
        var publications = 0
        let observer = manager.objectWillChange.sink { publications += 1 }
        let start = ProcessInfo.processInfo.systemUptime
        for _ in 0..<10_000 {
            parser.append(wire).forEach(manager.handleFrame)
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        print(String(format: "50,000 repeated frames in %.1f ms, %d UI invalidations", elapsed * 1000, publications))
        check(publications == 0, "Repeated packets cause no UI invalidations")
        manager.setVolume(13)
        manager.setEqualizerBand(band: 1, value: 0)
        manager.setImmersiveAudio(.motion)
        check(publications == 0, "Unchanged slider and immersive values")
        manager.handleFrame(BMAPFrame(block: .audioManagement, function: 5, op: .status, payload: [31, 15]))
        check(publications == 1 && manager.volume == 15, "Publish only changed volume")
        observer.cancel()
        manager.disconnect()
    }
}
