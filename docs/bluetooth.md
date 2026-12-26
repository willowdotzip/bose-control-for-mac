# Bluetooth protocol notes

Bose Control uses IOBluetooth to talk to the paired device over Classic Bluetooth RFCOMM. It looks for the `SPPS De` service, with channel 2 as a fallback. The Bluetooth Low Energy alias is skipped.

[BMAPProtocol.swift](../Sources/BoseControl/BMAPProtocol.swift) builds commands and reassembles fragmented replies. Each frame begins with four bytes for the function block, function, flags and payload length. The low four bits of the flags contain the operation.

| Block and function (hex) | Purpose |
| --- | --- |
| `09.02` | Subscribe to device notifications |
| `02.02` | Read battery levels |
| `1F.03` | Select or read the current listening mode |
| `1F.06` | Read a saved mode slot |
| `1F.0A` | Read and update live audio settings |
| `01.07` | Read EQ or adjust a band |
| `05.05` | Read or set volume |
| `04.04`, `04.05`, `05.01` | Read paired hosts and the active audio source |

## Immersive Audio

On the tested second-generation earbuds, `05.0F` returned an error. The app reads the five-byte `1F.0A` configuration and changes only the third byte. The values are 0 for Off, 1 for Still and 2 for Motion. The other bytes are carried forward so the edit preserves noise control and wind settings.

The earbuds may report `FF` as the active slot after a live change. This represents a combination outside the saved presets. It is displayed as **Custom** and cannot be selected as a slot.

## Connection lifecycle

The app attempts one connection at launch, then listens for Bluetooth connection and wake events. A failed control connection can retry after 2, 8, 30 and 120 seconds while macOS reports the device connected. Manual reconnection remains available.

The app requests menu data first and defers detailed queries until the controls are opened. Visible controls refresh telemetry roughly every 45 seconds, or 120 seconds in Low Power Mode. Closing or covering the last panel, or putting the display to sleep, stops that timer.

## References

The [Quiet Rebellion protocol notes](https://github.com/MadEyez/quietrebellion/blob/main/NOTES.md) describe live audio settings. The [QuietComfort Ultra protocol reference](https://github.com/docentYT/Bose-QuietComfort-Ultra-Protocol) documents mode slots and responses. These references cover other hardware too. Verify behaviour on the target model before relying on a new command.
