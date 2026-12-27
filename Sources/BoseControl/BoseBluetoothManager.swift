import AppKit
@preconcurrency import IOBluetooth
import Combine

struct DiscoveredBoseDevice: Identifiable, Equatable {
    let address: String
    let name: String
    let isConnected: Bool
    let rfcommChannelID: BluetoothRFCOMMChannelID

    var id: String { address }
}

enum ConnectionState: Equatable {
    case disconnected(String)
    case connecting(String)
    case connected

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    var statusText: String {
        switch self {
        case .disconnected(let reason): return reason
        case .connecting(let msg):      return msg
        case .connected:                return "Connected"
        }
    }
}

@MainActor
final class BoseBluetoothManager: NSObject, ObservableObject {
    // MARK: - Published UI State
    @Published var connectionState: ConnectionState = .disconnected("Searching for Bose earbuds…")
    @Published var availableDevices: [DiscoveredBoseDevice] = []
    @Published var selectedDeviceAddress: String?

    @Published var deviceInfo = BoseDeviceInfo()
    @Published var battery = BatteryInfo()
    @Published var modes: [AudioModeSlot] = [] {
        didSet {
            cachedVisibleModes = modes
                .filter { !$0.isEmptyCustomSlot }
                .sorted { $0.slotId < $1.slotId }
        }
    }
    @Published var activeModeSlot: UInt8 = 0
    @Published var immersiveAudio: ImmersiveAudioMode = .off
    @Published var equalizer = EqualizerState()
    @Published var volume: Int = 15
    @Published var maxVolume: Int = 31
    @Published var pairedHosts: [PairedHostDevice] = []
    @Published var activeAudioSourceMAC: [UInt8]?
    @Published var lastError: String?

    @Published var announceModeSwitch: Bool {
        didSet { UserDefaults.standard.set(announceModeSwitch, forKey: "announceModeSwitch") }
    }
    @Published private(set) var launchAtLogin: Bool

    // MARK: - Computed Helpers
    private var cachedVisibleModes: [AudioModeSlot] = []

    var visibleModes: [AudioModeSlot] {
        cachedVisibleModes
    }

    var activeMode: AudioModeSlot? {
        modes.first(where: { $0.slotId == activeModeSlot })
    }

    // MARK: - Internal Bluetooth & Protocol State
    private let loginItemService: any LoginItemService
    private var rfcommChannel: IOBluetoothRFCOMMChannel?
    private var currentBTDevice: IOBluetoothDevice?
    private let parser = BMAPFrameParser()
    private lazy var commands = CommandQueue { [weak self] in self?.write($0) }
    private var policy = ActivityPolicy()
    private var refreshTimer: Timer?
    private var reconnectTimer: Timer?
    private var connectionTimeout: Timer?
    private var lastRefresh: TimeInterval?
    private var lastFullRefresh: TimeInterval?
    private var connectedSince: TimeInterval?
    private var needsDetails = true
    private var btConnectNotification: IOBluetoothUserNotification?
    private nonisolated(unsafe) var workspaceObservers: [NSObjectProtocol] = []
    private nonisolated(unsafe) var defaultObservers: [NSObjectProtocol] = []
    private var eqDebounceWorkItems: [UInt8: DispatchWorkItem] = [:]
    private var volumeDebounceWorkItem: DispatchWorkItem?
    private var hostRefreshWorkItem: DispatchWorkItem?
    private var errorDismissWorkItem: DispatchWorkItem?
    private var suppressVolumeEchoUntil: TimeInterval = 0
    private var suppressEQEchoUntil: TimeInterval = 0
    private var confirmedSlot: UInt8 = 0
    private var confirmedImmersive: ImmersiveAudioMode = .off
    private var awaitingSlot: UInt8?
    private enum SpatialRequest { case reading, writing }
    private var spatialRequest: SpatialRequest?
    private var audioTimeout: DispatchWorkItem?

    init(
        automaticallyConnect: Bool = true,
        commandSink: ((BMAPFrame) -> Void)? = nil,
        loginItemService: any LoginItemService = MainAppLoginItemService()
    ) {
        self.announceModeSwitch = UserDefaults.standard.bool(forKey: "announceModeSwitch")
        self.loginItemService = loginItemService
        self.launchAtLogin = (loginItemService.status == .enabled)
        super.init()
        if let commandSink { commands = CommandQueue(write: commandSink) }
        guard automaticallyConnect else { return }
        policy.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        setupSystemNotifications()
        // Classic audio can be active while IOBluetooth still reports isConnected == false.
        // Make one initial attempt, then require a system event or an explicit reconnect.
        Task { @MainActor [weak self] in self?.scanAndConnect() }
    }

    deinit {
        refreshTimer?.invalidate()
        reconnectTimer?.invalidate()
        connectionTimeout?.invalidate()
        btConnectNotification?.unregister()
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        for observer in defaultObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        rfcommChannel?.setDelegate(nil)
        rfcommChannel?.close()
    }

    // MARK: - Discovery & Connection

    private func setupSystemNotifications() {
        btConnectNotification = IOBluetoothDevice.register(
            forConnectNotifications: self,
            selector: #selector(handleBluetoothDeviceConnected(_:device:))
        )
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification] {
            let token = center.addObserver(forName: name, object: nil, queue: nil) { [weak self] note in
                let noteName = note.name
                Task { @MainActor [weak self] in self?.handlePowerChange(noteName) }
            }
            workspaceObservers.append(token)
        }
        let powerToken = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: nil
        ) { [weak self] note in
            let noteName = note.name
            Task { @MainActor [weak self] in self?.handlePowerChange(noteName) }
        }
        defaultObservers.append(powerToken)
    }

    func handlePowerChange(_ name: Notification.Name) {
        switch name {
        case NSWorkspace.willSleepNotification:
            policy.sleeping = true
            disconnect()
        case NSWorkspace.didWakeNotification:
            policy.sleeping = false
            policy.resetRetries()
            scheduleReconnect(after: 1.5)
        case NSWorkspace.screensDidSleepNotification:
            policy.displayAsleep = true
        case NSWorkspace.screensDidWakeNotification:
            policy.displayAsleep = false
        default:
            policy.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        updateRefreshTimer()
    }

    @objc private func handleBluetoothDeviceConnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard BoseDeviceDiscovery.looksLikeBoseDevice(device), let address = device.addressString else { return }
        Task { @MainActor in
            if case .disconnected = self.connectionState {
                self.policy.resetRetries()
                self.scheduleReconnect(after: 0.8, connectedAddress: address)
            } else {
                self.refreshDiscoveredDevices()
            }
        }
    }

    private func connectIfAvailable(connectedAddress: String? = nil) {
        guard !policy.sleeping, case .disconnected = connectionState else { return }
        refreshDiscoveredDevices()
        let connected = availableDevices.filter { $0.isConnected || $0.address == connectedAddress }
        if let target = connected.first(where: { $0.address == selectedDeviceAddress }) ?? connected.first {
            connect(to: target.address, displayName: target.name)
        } else {
            connectionState = .disconnected(availableDevices.isEmpty ? "No paired Bose earbuds found" : "Earbuds disconnected")
        }
    }

    private func scheduleReconnect(after delay: TimeInterval, connectedAddress: String? = nil) {
        guard !policy.sleeping, case .disconnected = connectionState else { return }
        reconnectTimer?.invalidate()
        reconnectTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.connectIfAvailable(connectedAddress: connectedAddress) }
        }
        reconnectTimer?.tolerance = delay * 0.15
    }

    private func connectionLost(_ reason: String) {
        // A briefly opened socket is not a recovery. Bound retries even on a flapping link.
        if let connectedSince, ProcessInfo.processInfo.systemUptime - connectedSince >= 30 {
            policy.resetRetries()
        }
        disconnect(silent: true)
        connectionState = .disconnected(reason)
        if let delay = policy.nextRetry() { scheduleReconnect(after: delay) }
    }

    func setVisible(_ surface: ActivityPolicy.Surface, _ visible: Bool) {
        let wasVisible = !policy.visible.isEmpty
        if visible { policy.visible.insert(surface) } else { policy.visible.remove(surface) }
        let isVisible = !policy.visible.isEmpty
        guard wasVisible != isVisible else { return }
        if visible, case .disconnected = connectionState { connectIfAvailable() }
        updateRefreshTimer()
    }

    private func updateRefreshTimer() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        guard connectionState.isConnected, let interval = policy.refreshInterval else { return }
        if needsDetails { requestDetails() }
        let age = ProcessInfo.processInfo.systemUptime - (lastRefresh ?? -.infinity)
        if age >= interval { refreshTelemetry() }
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshTelemetry() }
        }
        timer.tolerance = interval * 0.2
        refreshTimer = timer
    }

    private func refreshTelemetry() {
        guard connectionState.isConnected, policy.refreshInterval != nil else { return }
        lastRefresh = ProcessInfo.processInfo.systemUptime
        enqueue(BMAPCommands.getBattery)
        enqueue(BMAPCommands.getActiveAudioMode)
        enqueue(BMAPCommands.getAudioSource)
    }

    func refreshDiscoveredDevices() {
        guard let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else {
            availableDevices = []
            return
        }

        var seen = Set<String>()
        var found: [DiscoveredBoseDevice] = []

        for dev in paired {
            guard BoseDeviceDiscovery.looksLikeBoseDevice(dev), let rawAddr = dev.addressString else { continue }
            let normalized = rawAddr.lowercased()
            guard !seen.contains(normalized) else { continue }
            seen.insert(normalized)

            let ch = BoseDeviceDiscovery.findBMAPChannelID(for: dev)
            found.append(DiscoveredBoseDevice(
                address: rawAddr,
                name: BMAPDecoder.sanitize(dev.name ?? "Bose Device"),
                isConnected: dev.isConnected(),
                rfcommChannelID: ch
            ))
        }

        // Connected devices first, with deterministic address tie-breaker
        found.sort { lhs, rhs in
            if lhs.isConnected != rhs.isConnected { return lhs.isConnected }
            if lhs.name != rhs.name { return lhs.name < rhs.name }
            return lhs.address < rhs.address
        }
        if availableDevices != found { availableDevices = found }
    }

    func scanAndConnect() {
        if case .connecting = connectionState { return }
        policy.resetRetries()
        refreshDiscoveredDevices()
        if let targetAddr = selectedDeviceAddress,
           let match = availableDevices.first(where: { $0.address == targetAddr }) {
            connect(to: match.address, displayName: match.name)
            return
        }

        if let preferred = availableDevices.first(where: { $0.isConnected }) ?? availableDevices.first {
            selectedDeviceAddress = preferred.address
            connect(to: preferred.address, displayName: preferred.name)
        } else {
            connectionState = .disconnected("No paired Bose earbuds found")
        }
    }

    func selectBluetoothDevice(_ device: DiscoveredBoseDevice) {
        policy.resetRetries()
        disconnect()
        connect(to: device.address, displayName: device.name)
    }

    func connect(to address: String, displayName: String? = nil) {
        guard !policy.sleeping, !address.isEmpty else { return }
        if case .connecting = connectionState { return }

        disconnect(silent: true)
        selectedDeviceAddress = address
        let label = displayName ?? address
        resetSessionState(address: address, displayName: displayName)
        connectionState = .connecting("Connecting to \(label)…")
        clearError()

        guard let btDevice = IOBluetoothDevice(addressString: address) else {
            connectionState = .disconnected("Device not found")
            return
        }

        if let name = btDevice.name, !name.isEmpty {
            let clean = BMAPDecoder.sanitize(name)
            if !clean.isEmpty { self.deviceInfo.productName = clean }
        }
        currentBTDevice = btDevice
        let channelID = availableDevices.first { $0.address == address }?.rfcommChannelID
            ?? BoseDeviceDiscovery.findBMAPChannelID(for: btDevice)

        // Open RFCOMM asynchronously so UI remains completely responsive
        var channel: IOBluetoothRFCOMMChannel?
        let status = btDevice.openRFCOMMChannelAsync(&channel, withChannelID: channelID, delegate: self)
        if status == kIOReturnSuccess, let ch = channel {
            self.rfcommChannel = ch
            connectionTimeout = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, case .connecting = self.connectionState else { return }
                    self.connectionLost("Connection timed out")
                }
            }
        } else {
            connectionLost("Not connected (ensure earbuds are awake)")
        }
    }

    private func resetSessionState(address: String, displayName: String?) {
        var info = BoseDeviceInfo()
        info.address = address.replacingOccurrences(of: "-", with: ":").uppercased()
        if let displayName, !displayName.isEmpty {
            info.productName = displayName
        }
        deviceInfo = info
        battery = BatteryInfo()
        modes = []
        activeModeSlot = 0
        immersiveAudio = .off
        pairedHosts = []
        activeAudioSourceMAC = nil
        equalizer = EqualizerState()
        volume = 15
        maxVolume = 31
    }

    func disconnect(silent: Bool = false) {
        refreshTimer?.invalidate()
        refreshTimer = nil
        reconnectTimer?.invalidate()
        reconnectTimer = nil
        connectionTimeout?.invalidate()
        connectionTimeout = nil
        hostRefreshWorkItem?.cancel()
        hostRefreshWorkItem = nil
        audioTimeout?.cancel()
        audioTimeout = nil
        clearError()
        awaitingSlot = nil
        spatialRequest = nil
        confirmedSlot = 0
        confirmedImmersive = .off
        suppressVolumeEchoUntil = 0
        suppressEQEchoUntil = 0
        volumeDebounceWorkItem?.cancel()
        volumeDebounceWorkItem = nil
        eqDebounceWorkItems.values.forEach { $0.cancel() }
        eqDebounceWorkItems.removeAll()
        commands.reset()
        lastRefresh = nil
        lastFullRefresh = nil
        needsDetails = true
        connectedSince = nil
        currentBTDevice = nil
        parser.reset()
        if let ch = rfcommChannel {
            ch.setDelegate(nil)
            ch.close()
            rfcommChannel = nil
        }
        if !silent {
            connectionState = .disconnected("Disconnected")
        }
    }

    private func setTransientError(_ message: String) {
        lastError = message
        errorDismissWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.lastError = nil
            self?.errorDismissWorkItem = nil
        }
        errorDismissWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: item)
    }

    private func clearError() {
        errorDismissWorkItem?.cancel()
        errorDismissWorkItem = nil
        if lastError != nil { lastError = nil }
    }

    func refreshLaunchAtLogin() {
        let enabled = loginItemService.status == .enabled
        if launchAtLogin != enabled { launchAtLogin = enabled }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        if enabled {
            if loginItemService.status == .enabled {
                if !launchAtLogin { launchAtLogin = true }
                return
            }
            do {
                try loginItemService.register()
            } catch {
                let status = loginItemService.status
                let isEnabled = status == .enabled
                if launchAtLogin != isEnabled { launchAtLogin = isEnabled }
                if status == .requiresApproval {
                    loginItemService.openSystemSettingsLoginItems()
                    setTransientError("Approve Launch at Login in System Settings")
                } else {
                    setTransientError("Could not enable Launch at Login")
                }
                return
            }
            let updated = loginItemService.status
            let isEnabled = updated == .enabled
            if launchAtLogin != isEnabled { launchAtLogin = isEnabled }
            if updated == .requiresApproval {
                loginItemService.openSystemSettingsLoginItems()
                setTransientError("Approve Launch at Login in System Settings")
            } else if isEnabled {
                clearError()
            }
        } else {
            let status = loginItemService.status
            if status == .notRegistered || status == .notFound {
                if launchAtLogin { launchAtLogin = false }
                return
            }
            do {
                try loginItemService.unregister()
            } catch {
                let isEnabled = loginItemService.status == .enabled
                if launchAtLogin != isEnabled { launchAtLogin = isEnabled }
                setTransientError("Could not disable Launch at Login")
                return
            }
            let isEnabled = loginItemService.status == .enabled
            if launchAtLogin != isEnabled { launchAtLogin = isEnabled }
            if !isEnabled { clearError() }
        }
    }

    // MARK: - User Actions

    func refreshAll() {
        guard connectionState.isConnected else {
            scanAndConnect()
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        if let lastFullRefresh, now - lastFullRefresh < 1 { return }
        lastFullRefresh = now
        clearError()
        requestMenuState()
        requestDetails()
    }

    private func requestMenuState() {
        lastRefresh = ProcessInfo.processInfo.systemUptime
        enqueue(BMAPCommands.subscribeNotifications)
        enqueue(BMAPCommands.getActiveAudioMode)
        enqueue(BMAPCommands.getBattery)
        enqueue(BMAPCommands.getLiveAudioSettings)
        for slot: UInt8 in 0..<8 {
            enqueue(BMAPCommands.getAudioModeSlot(slot))
        }
    }

    // Defer the paired-host fan-out and other panel-only queries until first use.
    private func requestDetails() {
        needsDetails = false
        enqueue(BMAPCommands.getProductName)
        enqueue(BMAPCommands.getProductInfo)
        enqueue(BMAPCommands.getFirmware)
        enqueue(BMAPCommands.getSerialNumber)
        enqueue(BMAPCommands.getBMAPVersion)
        enqueue(BMAPCommands.getEqualizer)
        enqueue(BMAPCommands.getVolume)
        enqueue(BMAPCommands.getPairedDevices)
        enqueue(BMAPCommands.getAudioSource)
    }

    func selectMode(_ slotId: UInt8) {
        guard connectionState.isConnected, activeModeSlot != slotId else { return }
        clearError()
        spatialRequest = nil
        awaitingSlot = slotId
        activeModeSlot = slotId
        if let activeMode { immersiveAudio = activeMode.immersionMode }
        enqueue(BMAPCommands.setActiveAudioMode(slotId, announce: announceModeSwitch))
        enqueue(BMAPCommands.getActiveAudioMode)
        scheduleAudioTimeout()
    }

    func setImmersiveAudio(_ mode: ImmersiveAudioMode) {
        guard connectionState.isConnected, immersiveAudio != mode else { return }
        clearError()
        immersiveAudio = mode
        // A preset changes all five bytes. Wait for it before reading the settings to edit.
        spatialRequest = .reading
        if awaitingSlot == nil { enqueue(BMAPCommands.getLiveAudioSettings) }
        scheduleAudioTimeout()
    }

    private func scheduleAudioTimeout() {
        audioTimeout?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.audioRequestFailed("Earbuds didn’t confirm the change")
        }
        audioTimeout = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: item)
    }

    private func audioRequestFailed(_ reason: String) {
        guard awaitingSlot != nil || spatialRequest != nil else { return }
        audioTimeout?.cancel()
        audioTimeout = nil
        awaitingSlot = nil
        spatialRequest = nil
        activeModeSlot = confirmedSlot
        immersiveAudio = confirmedImmersive
        setTransientError(reason)
        enqueue(BMAPCommands.getActiveAudioMode)
        enqueue(BMAPCommands.getLiveAudioSettings)
    }

    private func receiveSlot(_ slot: UInt8) {
        // Ignore stale reads and acknowledgements of earlier clicks during a rapid switch.
        if let awaitingSlot, awaitingSlot != slot { return }
        let requested = awaitingSlot != nil
        awaitingSlot = nil
        confirmedSlot = slot
        let changed = slot != activeModeSlot
        if changed { activeModeSlot = slot }
        if requested && spatialRequest == nil { audioTimeout?.cancel() }
        if requested || (changed && spatialRequest == nil) {
            enqueue(BMAPCommands.getLiveAudioSettings)
        }
    }

    private func receiveSettings(_ settings: LiveAudioSettings) {
        guard awaitingSlot == nil else { return }
        confirmedImmersive = settings.immersive
        if let spatialRequest {
            if settings.immersive != immersiveAudio {
                if spatialRequest == .reading {
                    self.spatialRequest = .writing
                    enqueue(settings.settingImmersive(immersiveAudio))
                    enqueue(BMAPCommands.getLiveAudioSettings)
                    enqueue(BMAPCommands.getActiveAudioMode)
                }
                return
            }
            self.spatialRequest = nil
            audioTimeout?.cancel()
        }
        if immersiveAudio != settings.immersive { immersiveAudio = settings.immersive }
    }

    func setEqualizerBand(band: UInt8, value: Int) {
        let clamped = max(equalizer.minGain, min(equalizer.maxGain, value))
        var updated = equalizer
        switch band {
        case 0: updated.bass = clamped
        case 1: updated.mid = clamped
        case 2: updated.treble = clamped
        default: return
        }
        guard updated != equalizer else { return }
        clearError()
        equalizer = updated
        guard connectionState.isConnected else { return }

        suppressEQEchoUntil = ProcessInfo.processInfo.systemUptime + 0.35
        eqDebounceWorkItems[band]?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.eqDebounceWorkItems.removeValue(forKey: band)
            self.suppressEQEchoUntil = ProcessInfo.processInfo.systemUptime + 0.25
            self.enqueue(BMAPCommands.setEqualizerBand(band: band, value: clamped))
        }
        eqDebounceWorkItems[band] = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: item)
    }

    func applyEQPreset(_ preset: EqualizerState.Preset) {
        let bass = max(equalizer.minGain, min(equalizer.maxGain, preset.bass))
        let mid = max(equalizer.minGain, min(equalizer.maxGain, preset.mid))
        let treble = max(equalizer.minGain, min(equalizer.maxGain, preset.treble))
        var updated = equalizer
        updated.bass = bass
        updated.mid = mid
        updated.treble = treble
        guard updated != equalizer else { return }
        clearError()
        equalizer = updated
        guard connectionState.isConnected else { return }
        eqDebounceWorkItems.values.forEach { $0.cancel() }
        eqDebounceWorkItems.removeAll()
        suppressEQEchoUntil = ProcessInfo.processInfo.systemUptime + 0.35
        enqueue(BMAPCommands.setEqualizerBand(band: 0, value: bass))
        enqueue(BMAPCommands.setEqualizerBand(band: 1, value: mid))
        enqueue(BMAPCommands.setEqualizerBand(band: 2, value: treble))
    }

    func setVolume(_ level: Int) {
        let clamped = max(0, min(maxVolume, level))
        guard volume != clamped else { return }
        clearError()
        volume = clamped
        guard connectionState.isConnected else { return }

        suppressVolumeEchoUntil = ProcessInfo.processInfo.systemUptime + 0.35
        volumeDebounceWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.volumeDebounceWorkItem = nil
            self.suppressVolumeEchoUntil = ProcessInfo.processInfo.systemUptime + 0.25
            self.enqueue(BMAPCommands.setVolume(UInt8(clamped)))
        }
        volumeDebounceWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: item)
    }

    func connectPairedHost(_ host: PairedHostDevice) {
        guard connectionState.isConnected else { return }
        enqueue(BMAPCommands.connectDevice(mac: host.macBytes))
        scheduleHostRefresh(after: 1.5)
    }

    func disconnectPairedHost(_ host: PairedHostDevice) {
        guard connectionState.isConnected, !host.isThisMac else { return }
        enqueue(BMAPCommands.disconnectDevice(mac: host.macBytes))
        scheduleHostRefresh(after: 1.2)
    }

    private func scheduleHostRefresh(after delay: TimeInterval) {
        hostRefreshWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.enqueue(BMAPCommands.getPairedDevices)
            self?.enqueue(BMAPCommands.getAudioSource)
        }
        hostRefreshWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    // MARK: - Command Queue

    private func enqueue(_ frame: BMAPFrame) {
        guard connectionState.isConnected else { return }
        commands.enqueue(frame)
    }

    private func write(_ frame: BMAPFrame) {
        guard let ch = rfcommChannel, ch.isOpen() else { return }
        var bytes = frame.encode()
        let status = bytes.withUnsafeMutableBytes { buffer in
            ch.writeAsync(buffer.baseAddress, length: UInt16(buffer.count), refcon: nil)
        }
        if status != kIOReturnSuccess {
            setTransientError("Bluetooth write failed (code \(status))")
        }
    }

    // MARK: - Frame Decoding & State Updates

    private static func hostOrder(_ lhs: PairedHostDevice, _ rhs: PairedHostDevice) -> Bool {
        if lhs.isActiveAudioSource != rhs.isActiveAudioSource { return lhs.isActiveAudioSource }
        if lhs.isConnected != rhs.isConnected { return lhs.isConnected }
        if lhs.name != rhs.name { return lhs.name < rhs.name }
        return lhs.macString < rhs.macString
    }

    func handleFrame(_ frame: BMAPFrame) {
        if frame.op == .error {
            if frame.block == 0x1F && (frame.function == 0x03 || frame.function == 0x0A) {
                audioRequestFailed("Earbuds rejected the audio change")
            }
            return
        }

        switch (frame.block, frame.function) {
        // 0x00 ProductInfo
        case (0x00, 0x01):
            if let s = BMAPDecoder.decodeString(frame.payload), s != deviceInfo.bmapVersion {
                deviceInfo.bmapVersion = s
            }
        case (0x00, 0x03):
            if frame.payload.count >= 2 {
                let base = frame.payload.startIndex
                let id = (UInt16(frame.payload[base]) << 8) | UInt16(frame.payload[base + 1])
                if id != deviceInfo.productID { deviceInfo.productID = id }
            }
        case (0x00, 0x05):
            if let s = BMAPDecoder.decodeString(frame.payload), s != deviceInfo.firmwareVersion {
                deviceInfo.firmwareVersion = s
            }
        case (0x00, 0x07):
            if let s = BMAPDecoder.decodeString(frame.payload), s != deviceInfo.serialNumber {
                deviceInfo.serialNumber = s
            }

        // 0x01 Settings
        case (0x01, 0x02):
            if frame.payload.count > 1 {
                let nameData = Data(frame.payload.dropFirst())
                if let name = BMAPDecoder.decodeString(nameData), !name.isEmpty, name != deviceInfo.productName {
                    deviceInfo.productName = name
                }
            }
        case (0x01, 0x07):
            guard eqDebounceWorkItems.isEmpty, ProcessInfo.processInfo.systemUptime >= suppressEQEchoUntil else { return }
            if let eq = BMAPDecoder.parseEqualizer(frame.payload), eq != equalizer {
                equalizer = eq
            }

        // 0x02 Status / Battery
        case (0x02, 0x02):
            let updated = BMAPDecoder.parseBattery(frame.payload)
            if updated != battery { battery = updated }

        // 0x04 Device Management
        case (0x04, 0x04):
            let macs = BMAPDecoder.parsePairedMACs(frame.payload)
            // Keep existing devices while querying full details for each MAC
            let macSet = Set(macs)
            let retained = pairedHosts.filter { macSet.contains($0.macBytes) }
            if retained != pairedHosts { pairedHosts = retained }
            for mac in macs {
                enqueue(BMAPCommands.getDeviceInfo(mac: mac))
            }
        case (0x04, 0x05):
            if var host = BMAPDecoder.parsePairedDeviceInfo(frame.payload) {
                host.isActiveAudioSource = (activeAudioSourceMAC == host.macBytes)
                var updated = pairedHosts
                if let idx = updated.firstIndex(where: { $0.macBytes == host.macBytes }) {
                    guard updated[idx] != host else { return }
                    updated[idx] = host
                } else {
                    updated.append(host)
                }
                pairedHosts = updated.sorted(by: Self.hostOrder)
            }

        // 0x05 Audio Management
        case (0x05, 0x01):
            if let mac = BMAPDecoder.parseActiveAudioSourceMAC(frame.payload), mac != activeAudioSourceMAC {
                activeAudioSourceMAC = mac
                var updated = pairedHosts
                for idx in updated.indices {
                    updated[idx].isActiveAudioSource = (updated[idx].macBytes == mac)
                }
                if updated != pairedHosts { pairedHosts = updated.sorted(by: Self.hostOrder) }
            }
        case (0x05, 0x05):
            if frame.payload.count >= 2 {
                let base = frame.payload.startIndex
                let limit = max(1, Int(frame.payload[base]))
                let level = min(limit, Int(frame.payload[base + 1]))
                if maxVolume != limit { maxVolume = limit }
                if volumeDebounceWorkItem == nil,
                   ProcessInfo.processInfo.systemUptime >= suppressVolumeEchoUntil,
                   volume != level {
                    volume = level
                }
            }

        // 0x1F AudioModes
        case (0x1F, 0x03):
            guard frame.op == .status || frame.op == .result,
                  frame.payload.count == 1, let slot = frame.payload.first else { return }
            receiveSlot(slot)
        case (0x1F, 0x0A):
            if frame.op == .status, let settings = LiveAudioSettings(frame.payload) {
                receiveSettings(settings)
            }
        case (0x1F, 0x06):
            if let slot = BMAPDecoder.parseAudioModeSlot(frame.payload) {
                if let idx = modes.firstIndex(where: { $0.slotId == slot.slotId }) {
                    if modes[idx] != slot { modes[idx] = slot }
                } else {
                    modes.append(slot)
                }
            }

        default:
            break
        }
    }
}

// MARK: - IOBluetoothRFCOMMChannelDelegate

extension BoseBluetoothManager: IOBluetoothRFCOMMChannelDelegate {
    nonisolated func rfcommChannelOpenComplete(_ rfcommChannel: IOBluetoothRFCOMMChannel!, status error: IOReturn) {
        guard let rfcommChannel else { return }
        let channelID = ObjectIdentifier(rfcommChannel)
        Task { @MainActor in
            guard self.rfcommChannel.map(ObjectIdentifier.init) == channelID else { return }
            if error == kIOReturnSuccess {
                self.connectedSince = ProcessInfo.processInfo.systemUptime
                self.connectionTimeout?.invalidate()
                self.connectionTimeout = nil
                self.connectionState = .connected
                self.clearError()
                self.parser.reset()
                self.requestMenuState()
                self.updateRefreshTimer()
            } else {
                self.connectionLost("Could not connect (earbuds asleep or out of range)")
            }
        }
    }

    nonisolated func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        guard let rfcommChannel else { return }
        let channelID = ObjectIdentifier(rfcommChannel)
        Task { @MainActor in
            guard self.rfcommChannel.map(ObjectIdentifier.init) == channelID else { return }
            self.connectionLost("Earbuds disconnected")
        }
    }

    nonisolated func rfcommChannelWriteComplete(_ channel: IOBluetoothRFCOMMChannel!, refcon: UnsafeMutableRawPointer!, status: IOReturn) {
        guard status != kIOReturnSuccess, let channel else { return }
        let channelID = ObjectIdentifier(channel)
        Task { @MainActor in
            guard self.rfcommChannel.map(ObjectIdentifier.init) == channelID else { return }
            self.setTransientError("Bluetooth write failed (code \(status))")
        }
    }

    nonisolated func rfcommChannelData(_ rfcommChannel: IOBluetoothRFCOMMChannel!, data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
        guard let rfcommChannel, let dataPointer, dataLength > 0 else { return }
        let channelID = ObjectIdentifier(rfcommChannel)
        let data = Data(bytes: dataPointer, count: dataLength)
        Task { @MainActor in
            guard self.rfcommChannel.map(ObjectIdentifier.init) == channelID else { return }
            let frames = self.parser.append(data)
            for frame in frames {
                self.handleFrame(frame)
            }
        }
    }
}
