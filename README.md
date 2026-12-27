<img src="Resources/AppIcon.png" width="96" align="right" alt="">

# Bose Control for Mac

Bose Control for Mac is an independent project. It is not affiliated with or endorsed by Bose or Apple.

**Leave your phone in your pocket.** Switch your **Bose QuietComfort Ultra Earbuds** from Quiet to Aware, turn on Immersive Audio or fine-tune the EQ right from the macOS menu bar. See your current mode at a glance. Right-click to check the battery level of each earbud and the charging case.

The native Swift app and its companion CLI, `bosectl`, talk directly to your earbuds over Bluetooth. No account, phone app or internet connection required. [See how little CPU and power the app used in testing.](#cpu-and-battery-impact)

<p align="center">
  <img src="docs/menu-bar.png" width="520" alt="Menu bar preview with the QuietComfort earbuds icon and Aware mode selected">
</p>

<p align="center">
  <img src="docs/light.png" width="320" alt="Bose Control in light mode with Aware selected and Immersive Audio off">
  <img src="docs/dark.png" width="320" alt="Bose Control in dark mode with Immersion and Motion selected">
</p>

## Compatibility

Tested with **QuietComfort Ultra Earbuds (2nd Gen)** on Apple silicon. Other Bose devices that use the same Bluetooth protocol may work, but support varies by model and firmware. The build targets macOS 13 or later. Direct support for Bose QC Ultra Headphones (Gen 1 and 2) is coming at a later date.

## Get started

### Download

Download the latest universal (Apple silicon and Intel) `BoseControl-<version>.dmg` from [GitHub Releases](https://github.com/willowdotzip/bose-control-for-mac/releases/latest), open it, and drag **Bose Control** into **Applications**. Pair the earbuds in **System Settings → Bluetooth**, then open the app.

> **First launch:** Release builds are built and ad-hoc signed on GitHub Actions rather than notarized with an Apple Developer ID. On first launch, click **Done** on the macOS warning, then go to **System Settings → Privacy & Security** and click **Open Anyway** (or run `xattr -dr com.apple.quarantine /Applications/BoseControl.app` in Terminal).

Each release includes `SHA256SUMS.txt` and GitHub build provenance attestations so you can verify the download came directly from this repository's workflow:

```sh
shasum -a 256 -c SHA256SUMS.txt
gh attestation verify BoseControl-<version>.dmg --repo willowdotzip/bose-control-for-mac
```

### Build from source

Install Xcode 26 or later, or the corresponding Command Line Tools. Pair the earbuds in **System Settings → Bluetooth**, then run the following commands in Terminal. Locally built apps are not quarantined, so they launch without a Gatekeeper prompt.

```sh
git clone https://github.com/willowdotzip/bose-control-for-mac.git
cd bose-control-for-mac
./build.sh
open build/BoseControl.app
```

Allow Bluetooth access when prompted. Look for the pair of earbuds in the menu bar. The current listening mode appears beside it once connected. To keep the app, drag `BoseControl.app` from the `build` folder into Applications. The build script signs the app locally for your Mac.

## Using the app

| Action | What you can do |
| --- | --- |
| Click the menu bar icon | Adjust volume and switch between Quiet, Aware, Immersion, Cinema and saved custom modes. |
| Right-click or Control-click | Check battery levels, switch modes, refresh or reconnect. |
| Choose Off, Still or Motion | Change Immersive Audio while keeping your current noise control settings. A combination outside a saved preset appears as **Custom**. |
| Open **More Settings** | Adjust bass, mid and treble, switch multipoint connections or view device information. |
| Open the **•••** menu | Toggle voice announcements or launch at login (off by default), refresh, open a separate window or quit. |

## CPU and battery impact

**Close the controls and scheduled status checks stop.** Bose Control keeps listening for changes from the earbuds, so the menu bar can stay up to date. With the controls open, Low Power Mode stretches the refresh interval from 45 seconds to 2 minutes.

In a 60-second sample on Apple silicon running macOS 27.2.1, the menu bar app averaged **0.021% of one CPU core**. The macOS process energy counter reported **0.045 mW** on average. This is a snapshot of the app's activity. It doesn't measure total Mac or earbud battery life.

Two automated checks guard against unnecessary work in the background.

- **No background polling.** With the controls closed for 60 seconds, a simulated connection recorded zero scheduled Bluetooth writes.
- **No redundant UI updates.** Replaying 50,000 unchanged Bluetooth messages took 41.8 ms and triggered zero UI updates.

Run `./test.sh --idle` to repeat the simulated checks or [measure the running app on your Mac](CONTRIBUTING.md#measuring-idle-work).

## Command line

Quit the menu bar app first. Some earbuds allow only one controller on the Bluetooth channel at a time. You can build `bosectl` from source (`./build.sh`) or download `bosectl-<version>-macos.tar.gz` from [GitHub Releases](https://github.com/willowdotzip/bose-control-for-mac/releases/latest).

```sh
./build/bosectl status
./build/bosectl mode quiet
./build/bosectl mode aware --announce
./build/bosectl immersive motion
./build/bosectl eq 4 0 -2
./build/bosectl volume 15
```

Use `./build/bosectl --help` for the full syntax. EQ accepts three integer gains from −10 to +10 dB. Volume uses the device's 0–31 scale.

## Privacy and troubleshooting

The app stores the voice announcement preference locally. It has no analytics or cloud service. The **Info** and **Devices** panels can show device identifiers and names. The CLI omits the serial number, earbud name and custom mode names from `status` unless you pass `--identifiers`. Check screenshots and terminal output before sharing them.

- **No earbuds found?** Check Bluetooth access in **System Settings → Privacy & Security → Bluetooth**. Take the earbuds out of their case, connect them to your Mac and choose **Reconnect**.
- **Bluetooth channel busy?** Quit other controllers, including the menu bar app if you are using the CLI.
- **A setting looks stale?** Choose **Refresh**. If it persists, include the model, firmware, macOS version and steps to reproduce in a [bug report](https://github.com/willowdotzip/bose-control-for-mac/issues/new).

See [Contributing](CONTRIBUTING.md) for build checks, hardware tests and performance measurements, or [Bluetooth protocol notes](docs/bluetooth.md) for implementation details.

## License

[MIT](LICENSE) © 2026 willowdotzip.
