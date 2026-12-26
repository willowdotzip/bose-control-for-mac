# Bose Control for Mac

Control **Bose QuietComfort Ultra Earbuds** from the macOS menu bar. Switch noise cancellation modes, adjust Immersive Audio and EQ, and check the battery level of each earbud and the charging case.

The app and its companion CLI, `bosectl`, talk directly to your paired earbuds over Bluetooth. No account, phone app or internet connection is required.

<p align="center">
  <img src="docs/light.png" width="320" alt="Bose Control in light mode with Aware selected and Immersive Audio off">
  <img src="docs/dark.png" width="320" alt="Bose Control in dark mode with Immersion and Motion selected">
</p>

*The previews use sample data and the solid controls available on older versions of macOS. macOS 26 and later use native Liquid Glass.*

## Compatibility

Tested with **QuietComfort Ultra Earbuds (2nd Gen)** on Apple silicon. Other Bose devices that use the same Bluetooth protocol may work, but support varies by model and firmware. The build targets macOS 13 or later.

## Get started

Install Xcode 26 or later, or the corresponding Command Line Tools. Pair the earbuds in **System Settings → Bluetooth**, then run the following commands in Terminal.

```sh
git clone https://github.com/willowdotzip/bose-control-for-mac.git
cd bose-control-for-mac
./build.sh
open build/BoseControl.app
```

Allow Bluetooth access when prompted. Look for the earbuds or listening mode icon in the menu bar. To keep the app, drag `BoseControl.app` from the `build` folder into Applications. The build script signs the app locally for your Mac.

## Using the app

| Action | What you can do |
| --- | --- |
| Click the menu bar icon | Adjust volume and switch between Quiet, Aware, Immersion, Cinema and saved custom modes. |
| Right-click or Control-click | Check battery levels, switch modes, refresh or reconnect. |
| Choose Off, Still or Motion | Change Immersive Audio while keeping your current noise control settings. A combination outside a saved preset appears as **Custom**. |
| Open **More Settings** | Adjust bass, mid and treble, switch multipoint connections or view device information. |
| Open the **•••** menu | Toggle voice announcements, refresh, open a separate window or quit. |

When the controls are closed, the app listens for changes from the earbuds. It stops scheduled status checks until a panel is visible again. Low Power Mode reduces the refresh frequency while the controls are open.

## Command line

Quit the menu bar app first. Some earbuds allow only one controller on the Bluetooth channel at a time.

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

Bose Control for Mac is an independent project. It is not affiliated with or endorsed by Bose or Apple.
