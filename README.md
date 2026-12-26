# Mac Sys Monitor

See what your Mac is doing, from the menu bar or the notch: CPU, memory, apps, temperature, fans, power, network, disk and battery.

It is a native app written in Swift, with no third-party packages, no account and no tracking. See it on [its web page](https://kbourzayq.github.io/mac-sys-monitor/).

> **Beta.** So far it has only run on one Mac: an Apple M5 with macOS 27. Reports from other Macs are welcome.

<p>
  <img src="docs/images/system.jpg" width="49%" alt="The System page: CPU, cores, memory and thermal state">
  <img src="docs/images/network.jpg" width="49%" alt="The Network page: speeds, Wi-Fi, addresses and top apps">
</p>

*All pictures show example data.*

## What it does

- **Panel:** one page each for the system, apps, sensors, network, disk, battery and developer servers.
- **"Why is my Mac slow?"** One button, one plain answer.
- **Dashboard:** charts for the last hour and the last 24 hours. Click a spike to see which apps caused it.
- **Processes:** every process as a tree or a list, with its files, connections and signature. Quit or pause one, or find out which one uses a file or a port.
- **Disk:** the biggest folders and files, old files and duplicates. Cleanup asks first and moves things to the Trash.
- **Alerts:** heat, memory, a busy processor or a full disk. They are all off until you choose them.

![The Dashboard, showing which apps caused a CPU spike](docs/images/dashboard.jpg)

![The Processes window, as a tree](docs/images/processes.jpg)

![Disk cleanup: you tick what may go](docs/images/cleanup.jpg)

![An alert in the notch](docs/images/notch.jpg)

## Install

You need a Mac with Apple Silicon and macOS 14 or later. Paste this line in Terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/kbourzayq/mac-sys-monitor/main/install.sh | bash
```

It downloads the latest version, checks that the file is intact, puts the app in Applications and opens it. Run the same line again to update. You can read [the script](install.sh) first.

The app isn't signed with an Apple developer certificate, so Apple hasn't scanned it. If you download the zip with a browser instead, macOS blocks the first launch until you allow it in System Settings > Privacy & Security.

**To build it yourself,** you also need [Xcode](https://developer.apple.com/xcode/) and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`). In the project's folder, run:

```bash
./Scripts/install.sh
```

**To remove it:** switch off "Launch at login" in its settings, quit it, then move it from Applications to the Trash.

## Privacy

- Readings and history stay in memory, and are gone when you quit. Only your settings are saved.
- The only outside request asks icanhazip.com for your public IP address, while the Network page is open.

## Admin mode

macOS hides some details of system processes. "Unlock" in the Processes window shows them, and lets you quit those processes too.

It is optional. macOS asks for your password, and the app never sees it. Only a small helper gets admin rights, for [a fixed list of tasks](Core/Admin.swift), until you lock it or quit. Processes the Mac can't do without stay protected.

Without an Apple developer certificate, another program running under your account could try to replace the helper before you type your password. The app checks for this, but can't rule it out.

## Known limits

- Temperature, fan and power readings use parts of macOS that Apple doesn't document. They may be missing or different on other chips and versions.
- A reading that isn't available shows "—" with the reason, never a made-up number.
- macOS 27 no longer updates the separate CPU power counter, so the app shows the power of the whole chip instead.
- Very brief processes and network transfers can be missed.

## For developers

- [AGENT.md](AGENT.md): commands, code layout and rules
- [NOTES.md](NOTES.md): where each reading comes from, and the macOS traps
- [ROADMAP.md](ROADMAP.md): what is done and what comes next

Changes are welcome as pull requests. GitHub checks each one, and every merge that changes the app becomes a new version.

## Licence

[MIT](LICENSE)
