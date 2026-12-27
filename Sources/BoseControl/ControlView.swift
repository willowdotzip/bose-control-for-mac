import SwiftUI

enum ControlTab: String, CaseIterable {
    case equalizer = "Equalizer"
    case devices = "Devices"
    case info = "Info"
}

extension EnvironmentValues {
    @Entry var audioGlassEnabled = true
}

struct ControlCenterView: View {
    @Environment(\.audioGlassEnabled) private var glassEnabled
    @ObservedObject var manager: BoseBluetoothManager
    var isStandaloneWindow = false
    var openWindow: () -> Void = {}
    @State private var selectedTab: ControlTab = .equalizer
    @State private var showingDetails = false

    var body: some View {
        VStack(spacing: 0) {
            header
            if manager.connectionState.isConnected {
                VolumeControl(level: manager.volume, maximum: manager.maxVolume, onChange: manager.setVolume)
                    .padding(.vertical, 14)
                Divider()
                if isStandaloneWindow || !showingDetails {
                    soundControls
                }
                if isStandaloneWindow { Divider() }
                if isStandaloneWindow || showingDetails {
                    details
                }
                if !isStandaloneWindow {
                    Divider()
                    navigation
                }
            } else {
                disconnected
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, isStandaloneWindow ? 16 : 10)
        .frame(width: isStandaloneWindow ? 376 : 344)
        .background {
            if isStandaloneWindow { Color(nsColor: .windowBackgroundColor) }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: QCArtwork.pair)
                .foregroundStyle(manager.connectionState.isConnected ? Color.white : .secondary)
                .frame(width: 38, height: 38)
                .audioGlass(in: Circle(), tint: manager.connectionState.isConnected ? .blue : nil)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(manager.deviceInfo.productName)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(manager.deviceInfo.productName)
                if let error = manager.lastError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                        .help(error)
                } else if manager.connectionState.isConnected {
                    battery
                } else {
                    Text(manager.connectionState.statusText)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Menu {
                Button("Refresh", action: manager.refreshAll)
                Toggle("Announce Mode Changes", isOn: $manager.announceModeSwitch)
                Toggle("Launch at Login", isOn: Binding(
                    get: { manager.launchAtLogin },
                    set: { manager.setLaunchAtLogin($0) }
                ))
                if !isStandaloneWindow { Button("Open in Window", action: openWindow) }
                Divider()
                Button("Quit Bose Control") { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 17))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 28)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More options")
            .help("Refresh, voice cues and more")
        }
        .frame(height: 40)
    }

    private var battery: some View {
        let levels = manager.battery
        return HStack(spacing: 12) {
            if levels.left == nil && levels.right == nil {
                charge("Earbuds", icon: QCArtwork.pair, level: levels.combined)
            } else {
                charge("Left", icon: QCArtwork.left, level: levels.left)
                charge("Right", icon: QCArtwork.right, level: levels.right)
            }
            charge("Case", icon: QCArtwork.chargingCase, level: levels.caseLevel)
        }
        .font(.system(size: 11, weight: .medium))
        .monospacedDigit()
        .lineLimit(1)
    }

    private func charge(_ label: String, icon: NSImage, level: Int?) -> some View {
        let value = level.map { "\($0)%" } ?? "–"
        return HStack(spacing: 3) {
            Image(nsImage: icon)
                .resizable()
                .scaledToFit()
                .frame(height: 12)
            Text(value)
        }
        .foregroundStyle((level ?? 100) <= 15 ? Color.red : Color.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(level == nil ? "Unavailable" : value)
        .help("\(label): \(value)")
    }

    @ViewBuilder private var soundControls: some View {
        if #available(macOS 26.0, *), glassEnabled {
            GlassEffectContainer(spacing: 4) { soundOptions }
        } else {
            soundOptions
        }
    }

    private var soundOptions: some View {
        let slot = manager.activeModeSlot
        let modes = manager.visibleModes
        let spatial = manager.immersiveAudio
        return VStack(spacing: 0) {
            sectionTitle("Listening Mode", detail: slot == 0xFF ? "Custom" : nil)
            if modes.isEmpty {
                Text("Loading modes…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(height: 70)
            } else {
                let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: min(4, modes.count))
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(modes) { mode in
                        SoundOption(title: mode.name, symbol: mode.sfSymbol, selected: slot == mode.slotId) {
                            manager.selectMode(mode.slotId)
                        }
                        .accessibilityIdentifier("mode-\(mode.slotId)")
                        .help("\(mode.name) · \(mode.subtitle)" + (mode.inCycle ? " · In touch cycle" : ""))
                    }
                }
            }
            Divider().padding(.top, 14)
            sectionTitle("Immersive Audio")
            HStack(spacing: 0) {
                ForEach(ImmersiveAudioMode.allCases) { option in
                    SoundOption(title: option.label, symbol: option.icon, selected: spatial == option) {
                        manager.setImmersiveAudio(option)
                    }
                    .accessibilityIdentifier("immersive-\(option.rawValue)")
                    .help(option.subtitle)
                }
            }
        }
        .padding(.bottom, 14)
    }

    private func sectionTitle(_ title: String, detail: String? = nil) -> some View {
        HStack {
            Text(title).font(.headline)
            Spacer()
            if let detail { Text(detail).font(.callout).foregroundStyle(.secondary) }
        }
        .frame(height: 18)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private var navigation: some View {
        HStack(spacing: 8) {
            Button {
                showingDetails.toggle()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: showingDetails ? "chevron.left" : "slider.horizontal.3")
                        .frame(width: 17)
                    Text(showingDetails ? "Sound" : "More Settings")
                    Spacer()
                    if !showingDetails {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(showingDetails ? "Back to sound controls" : "Equalizer, devices and information")
            Divider().frame(height: 16).padding(.horizontal, 3)
            Button(action: openWindow) {
                Image(systemName: "macwindow.badge.plus").frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Open in window")
            .help("Open in window")
        }
        .frame(height: 32)
        .padding(.top, 5)
    }

    private var details: some View {
        VStack(spacing: 12) {
            Picker("Settings", selection: $selectedTab) {
                ForEach(ControlTab.allCases, id: \.self) { tab in Text(tab.rawValue).tag(tab) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            ScrollView {
                switch selectedTab {
                case .equalizer: EqualizerView(manager: manager)
                case .devices: DevicesView(manager: manager)
                case .info: DeviceInfoView(manager: manager)
                }
            }
        }
        .padding(.vertical, 12)
        .frame(height: 249)
    }

    private var disconnected: some View {
        VStack(spacing: 12) {
            Divider()
            if case .connecting = manager.connectionState {
                ProgressView().controlSize(.small)
            } else {
                Text("Take your earbuds out of the case and connect them to this Mac in Bluetooth settings.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ForEach(manager.availableDevices) { device in
                    Button {
                        manager.selectBluetoothDevice(device)
                    } label: {
                        Label { Text(device.name) } icon: { Image(nsImage: QCArtwork.pair) }
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
                Button("Reconnect", action: manager.scanAndConnect)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(.vertical, 12)
    }
}

private struct SoundOption: View {
    let title: String
    let symbol: String
    let selected: Bool
    let action: () -> Void
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(selected ? Color.white : Color.primary)
                    .frame(width: 46, height: 46)
                    .audioGlass(in: Circle(), tint: selected ? .blue : nil, interactive: true)
                    .overlay(alignment: .bottomTrailing) {
                        if selected && differentiate {
                            Image(systemName: "checkmark.circle.fill")
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .blue)
                        }
                    }
                Text(title)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .frame(height: 18)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct VolumeControl: View {
    let level: Int
    let maximum: Int
    let onChange: (Int) -> Void
    @Environment(\.colorScheme) private var scheme

    private var fraction: CGFloat { CGFloat(level) / CGFloat(maximum) }
    private var percentage: String { "\(Int((fraction * 100).rounded()))%" }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(scheme == .dark ? Color.white.opacity(0.13) : Color.black.opacity(0.12))
                Capsule()
                    .fill(.white)
                    .overlay {
                        if scheme != .dark {
                            Capsule().strokeBorder(Color.black.opacity(0.12), lineWidth: 0.5)
                        }
                    }
                    .shadow(color: scheme == .dark ? .clear : Color.black.opacity(0.08), radius: 1, y: 0.5)
                    .frame(width: max(30, 30 + max(0, width - 30) * fraction))
                Image(systemName: level == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.black.opacity(0.62))
                    .frame(width: 30)
            }
            .audioGlass(in: Capsule())
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                let progress = (value.location.x - 15) / max(1, width - 30)
                onChange(Int((min(1, max(0, progress)) * CGFloat(maximum)).rounded()))
            })
        }
        .frame(height: 30)
        .focusable()
        .onMoveCommand { direction in
            switch direction {
            case .left, .down: onChange(level - 1)
            case .right, .up: onChange(level + 1)
            default: break
            }
        }
        .accessibilityRepresentation {
            Slider(value: Binding(get: { Double(level) }, set: { onChange(Int($0.rounded())) }),
                   in: 0...Double(maximum), step: 1) { Text("Volume") }
                .accessibilityValue(percentage)
        }
        .help("Volume: \(percentage)")
    }
}

private struct AudioGlass<S: Shape>: ViewModifier {
    @Environment(\.audioGlassEnabled) private var glassEnabled
    let shape: S
    let tint: Color?
    let interactive: Bool

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), glassEnabled {
            content.glassEffect(.regular.tint(tint).interactive(interactive), in: shape)
        } else {
            content.background(tint ?? Color.primary.opacity(0.08), in: shape)
        }
    }
}

private extension View {
    func audioGlass(in shape: some Shape, tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(AudioGlass(shape: shape, tint: tint, interactive: interactive))
    }
}
