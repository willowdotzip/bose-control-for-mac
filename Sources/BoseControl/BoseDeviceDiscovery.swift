import IOBluetooth

/// Shared Classic Bluetooth discovery and RFCOMM channel lookup for Bose BMAP devices.
enum BoseDeviceDiscovery {
    static func looksLikeBoseDevice(_ device: IOBluetoothDevice) -> Bool {
        let name = device.name ?? ""
        if name.localizedCaseInsensitiveContains("LE-") {
            return false // Classic RFCOMM device, not BLE-only alias
        }
        if hasSPPSDeService(device) {
            return true
        }
        return name.localizedCaseInsensitiveContains("Bose")
            || name.localizedCaseInsensitiveContains("QC Ultra")
            || name.localizedCaseInsensitiveContains("QuietComfort")
    }

    static func findBMAPChannelID(for device: IOBluetoothDevice) -> BluetoothRFCOMMChannelID {
        if let services = device.services as? [IOBluetoothSDPServiceRecord] {
            // Prefer exact Bose SPPS De service
            for svc in services where svc.getServiceName() == "SPPS De" {
                var ch: BluetoothRFCOMMChannelID = 0
                if svc.getRFCOMMChannelID(&ch) == kIOReturnSuccess {
                    return ch
                }
            }
            // Fallback to standard SPP UUID 0x1101
            let sppUUID = IOBluetoothSDPUUID(uuid16: 0x1101)
            for svc in services where svc.hasService(from: [sppUUID as Any]) {
                var ch: BluetoothRFCOMMChannelID = 0
                if svc.getRFCOMMChannelID(&ch) == kIOReturnSuccess {
                    return ch
                }
            }
        }
        return 2
    }

    private static func hasSPPSDeService(_ device: IOBluetoothDevice) -> Bool {
        guard let services = device.services as? [IOBluetoothSDPServiceRecord] else { return false }
        return services.contains { $0.getServiceName() == "SPPS De" }
    }
}
