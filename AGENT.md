# Mac Sys Monitor

A native macOS menu bar system monitor: CPU, memory, apps, sensors, network, disk and battery, in a panel, in the notch and in a Dashboard window.

- [ROADMAP.md](ROADMAP.md): the features, in plain words. Versions 1 to 14 and 16 to 20 are done.
- [NOTES.md](NOTES.md): where each reading comes from, what it costs and the macOS traps. Read the matching section before you touch a data source, and update it when you learn something.

## Commands

Build and install the app, or update it. This quits the running app and replaces the one in Applications:

```bash
./Scripts/install.sh
```

Build the files for a GitHub release (zip and checksum, in `build/release`), then try the installer that users run, `install.sh`, with them. Neither publishes anything. GitHub runs the same scripts, see `.github/workflows/release.yml`:

```bash
./Scripts/package.sh && ./Scripts/test-install.sh
```

Generate the Xcode project. Needed after adding, renaming or removing a file; the project isn't in git, so change `project.yml` instead:

```bash
xcodegen generate
```

Run all tests:

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test -project MacSysMonitor.xcodeproj -scheme MacSysMonitor -configuration Debug -destination 'platform=macOS,arch=arm64' -derivedDataPath build/tests
```

`DEVELOPER_DIR` is there because `xcode-select` may point to the command line tools, which can't build apps.

## Code

- `Core/`: reads and calculates. No UI code. `Store` runs the one loop and holds everything the views show.
- `App/`: AppKit for the menu bar, notch and windows, SwiftUI for the pages.
- `Helper/`: the only part that can get admin rights, once the user unlocks admin mode. It does what `AdminTask` in `Core/Admin.swift` lists, and nothing else.
- `Tests/`: Swift Testing, for `Core` only. Logic is tested with made-up values; a few live checks read the real Mac.
- Swift 6, macOS 14 or later, Apple Silicon. A warning fails the build. No third-party packages.
- Readers that only one page needs run only while that page is open: see `Store.open(_:)`.
- A comment gives the reason the code can't show, in one line. `shortcut:` marks a known limit.

## Rules

- **Never show an invented reading.** A failed read is `.unavailable(reason)`, shown as "—" with the reason. It is never 0 or "Normal".
- **Private.** History stays in memory. The only outside request is the public IP lookup. Never read out serial numbers.
- **No admin rights.** Don't add anything that needs `sudo` or a helper without asking.
- **Light.** At rest, with every window closed: under 0.3 % of one core and 40 MB. The last measurement was 0.20 % and 42 MB, after windows had been open.
- **VoiceOver.** Every control and reading has words, and a warning is never shown by colour alone.
- **Cleanup deletes real files.** Test it only on temporary folders you made.
- **Admin mode stops real processes.** Test it only on processes you started, never on macOS's or the user's.
- **Merging into `main` publishes.** On GitHub, each merge that changes the app becomes a new version that users can install. Work on a branch, open a pull request, and never merge without a clear yes.
- **The web page** is `docs/index.html`, with its pictures in `docs/page`. A change to `docs/` or to the `.md` files here skips the checks on GitHub and makes no new version.

## Workflow

Work in small versions. The user decides at two points in each one: after the drawing, and after trying the result. Never pass either one without a clear yes.

1. **Start.** The user names the version. If it's a new idea, add it to the roadmap first. Work on that version only, and prepare nothing for later ones.
2. **Probe.** Test the risky part on the real Mac first. Can we get this data? What does it cost? Remove the probe afterwards.
3. **Draw.** Show a picture at real size with example data, never the user's private data. Include the empty, warning and error states. Say what isn't possible.
   **Stop. Wait for a yes such as "Build it".** With nothing to see on screen, describe the behaviour instead.
4. **Build.** Make the smallest complete change, with tests for the logic.
5. **Check.** Run all tests. Look at every screen the change touches, in light and dark. Use real data, and compare the cost at rest with the previous version.
6. **Install.** Run the install script. Say what to try, and what you couldn't test.
   **Stop. Wait for a yes such as "Yes, save it".** If the user reports a problem, reproduce it, fix the cause and return to step 5.
7. **Save.** Tick the roadmap, update the notes and make one commit. Never commit before the yes. Once the project is on GitHub, that commit goes in a pull request, and merging it needs its own yes.

Throughout:

- For a matter of taste, show two or three options and recommend one.
- Ask before deleting or publishing anything.
- Keep messages short and in plain words, with one question at the end. Say what was not checked.
- Tests passing is not the same as working: panels that don't show, small jumps and full-screen problems only appear in real use.
- Measure twice, with every window closed, before you report a cost or a cause.

## Never tested in real use

Launch at login, a real sleep gap, 24 hours of history, alerts as real notifications, cleanup of real caches, a spinning fan, VoiceOver by ear, "Reduce motion", external screens, other Macs, and the battery while unplugged or charging.
