import SwiftUI

struct DevicesView: View {
    @ObservedObject var manager: BoseBluetoothManager

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Connections")
                    .font(.headline)
                Spacer()
                Text("\(manager.pairedHosts.filter(\.isConnected).count) connected")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if manager.pairedHosts.isEmpty {
                VStack(spacing: 6) {
                    Text("No paired devices found")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 110)
            } else {
                VStack(spacing: 6) {
                    ForEach(manager.pairedHosts) { host in
                        HStack(spacing: 10) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(host.isActiveAudioSource ? Color.blue.opacity(0.18) : Color.primary.opacity(0.06))
                                    .frame(width: 32, height: 32)
                                Image(systemName: iconForDeviceName(host.name))
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(host.isActiveAudioSource ? Color.blue : .secondary)
                            }
                            .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(host.name)
                                    .font(.system(size: 12, weight: .semibold))
                                    .lineLimit(1)
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(host.isConnected ? Color.green : Color.secondary.opacity(0.4))
                                        .frame(width: 6, height: 6)
                                        .accessibilityHidden(true)
                                    Text(statusSubtitle(for: host))
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                }
                            }

                            Spacer()

                            if host.isThisMac {
                                Text("This Mac")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                            } else if host.isConnected {
                                Button("Disconnect") {
                                    manager.disconnectPairedHost(host)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            } else {
                                Button("Connect") {
                                    manager.connectPairedHost(host)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.mini)
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color.primary.opacity(0.04))
                        )
                    }
                }
            }
        }
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func statusSubtitle(for host: PairedHostDevice) -> String {
        if host.isActiveAudioSource { return "Active Audio Source" }
        if host.isConnected { return "Connected" }
        return "Paired"
    }

    private func iconForDeviceName(_ name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("iphone") || lower.contains("phone") || lower.contains("pixel") || lower.contains("galaxy") {
            return "iphone"
        }
        if lower.contains("ipad") || lower.contains("tab") {
            return "ipad"
        }
        if lower.contains("macbook") || lower.contains("laptop") {
            return "laptopcomputer"
        }
        if lower.contains("imac") || lower.contains("mac") {
            return "desktopcomputer"
        }
        if lower.contains("tv") || lower.contains("apple tv") {
            return "appletv"
        }
        return "wave.3.right"
    }
}

struct DeviceInfoView: View {
    @ObservedObject var manager: BoseBluetoothManager

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            infoRow("Model", manager.deviceInfo.modelLabel)
            infoRow("Firmware", manager.deviceInfo.firmwareVersion.isEmpty ? "–" : manager.deviceInfo.firmwareVersion)
            infoRow("Serial", manager.deviceInfo.serialNumber.isEmpty ? "–" : manager.deviceInfo.serialNumber)
            infoRow("Bluetooth", manager.deviceInfo.address.isEmpty ? "–" : manager.deviceInfo.address)
            infoRow("BMAP Protocol", manager.deviceInfo.bmapVersion.isEmpty ? "–" : "v\(manager.deviceInfo.bmapVersion)")

            if manager.availableDevices.count > 1 {
                Divider().padding(.vertical, 2)
                HStack {
                    Text("Switch Device")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Menu(manager.deviceInfo.productName) {
                        ForEach(manager.availableDevices) { dev in
                            Button(dev.name) {
                                manager.selectBluetoothDevice(dev)
                            }
                        }
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(2)
                .multilineTextAlignment(.trailing)
        }
    }
}
