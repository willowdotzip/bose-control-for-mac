# Contributing to Bose Control for Mac

Start with a small, reproducible change. Include the macOS version and, when relevant, the earbud model and firmware. Keep device names, serial numbers, Bluetooth addresses and raw captures out of issues, test fixtures and commits.

## Build and test

From the repository root, run the following commands on a Mac with Xcode 26 or later or the matching Command Line Tools.

```sh
./build.sh
./build/bosectl --help
./test.sh
```

The build uses SwiftUI, AppKit and IOBluetooth from the macOS SDK. Build products and the Swift module cache stay in `build/`. The app and CLI share [BMAPProtocol.swift](Sources/BoseControl/BMAPProtocol.swift).

The default suite uses simulated replies and a recording command queue. It covers CLI arguments, identifier handling, click routing, repeated telemetry, command ordering, rapid mode changes, failed writes, reconnect limits and sleep behaviour. It keeps the same control panel mounted across mode changes. Native glass layers are absent from offscreen bitmap captures, so the suite checks native layout size and uses the solid fallback for colour assertions.

The [macOS workflow](.github/workflows/macos.yml) runs the offline checks on pull requests and can also be started manually.

## Optional checks

- `./test.sh --idle` keeps a simulated connection hidden for a minute, checks that no scheduled Bluetooth writes occur and verifies the refresh on reopening.
- `./test.sh --live` reads battery, listening mode and firmware from a paired device. Quit other controllers first. This test opens a Bluetooth connection and subscribes to updates without changing audio settings.
- `open build/BoseControl.app --args --show-controls` launches directly into the popover. Quit any running copy first.

For UI changes, check light and dark appearances, keyboard navigation, right-click, the standalone window and the disconnected state. When testing with hardware, record the starting settings and restore them afterwards.

## Measuring idle work

Run `./test.sh` to build the sampler. Launch a single release build, let Bluetooth settle, then close both the popover and the standalone window. Leave the app running in the menu bar.

```sh
build/idle "$(pgrep -x BoseControl)" 300
```

The sampler reads process counters at the start and end. It reports CPU as a percentage of one core, wakeups, final physical footprint and average process power where macOS provides the counter. For comparable results, keep playback, Bluetooth connection, window visibility and power mode constant. These counters cannot predict total Mac or earbud battery life.
