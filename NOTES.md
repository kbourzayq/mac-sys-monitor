# Technical notes

What we need to know when building the features in [ROADMAP.md](ROADMAP.md).

- **Assumed stack:** Swift 6, SwiftUI + AppKit, Swift Charts, XcodeGen, no third-party packages, macOS 14+, Apple Silicon only, not on the App Store (its sandbox blocks the temperature, fan and power sources).
- **Before building on a source:** test it on this Mac first (macOS 27.3.1).

The next section was checked on this Mac. In the later ones, some figures come from an M2 Pro instead: check them here before relying on them.

## Checked on this Mac (Apple M5, macOS 27.3.1, 25 December 2026)
- All Version 1 sources return data: CPU ticks, core types, memory, swap, pressure, thermal state, load, uptime.
- 10 cores: IDs 0–5 are "E", 6–9 are "P". IDs arrive as numbers, types as NUL-terminated bytes.
- **Difference:** the M5 calls its fast cores "Super", not "Performance" (`hw.perflevel0.name`); the core type is still "P". Show the name from `hw.perflevel{0,1}.name`.
- `host_processor_info` order matches those IDs: background-only load landed on cores 0–5.
- Building works with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild ...`. It prints simulator and device plug-in errors (Xcode's extra components are out of date); they don't affect a Mac app.
- Compared with Activity Monitor: CPU (50 % vs 49.9 % under steady load), app, wired, compressed, cached and swap all agree.
- **"Used" is lower than Activity Monitor's on purpose.** Theirs is total − free − file-backed (23.40 GB when ours said 21.25). It counts purgeable memory as both used and cached, plus about 0.8 GB that belongs to no category. Ours is app + wired + compressed, so it matches the bar.
- The panel is an `NSPopover` with `animates = false`: clicks during the half-second closing animation were lost.
- Set the popover's `contentSize` before showing it. Otherwise SwiftUI content opens at almost zero size and grows upwards off the screen: "shown" but invisible. Check the window's frame, not only `isVisible`.
- Version 1 idle cost, Release, 2 s refresh, panel closed: 0.075 % of one core over 4 minutes and 0.06 % over 2 minutes, 30 MB footprint. The 10-minute run had the panel opened several times, and came to 0.39 % including that.
- With Version 2 and the two-percentage menu bar: 0.22 % of one core over 2 min 10 s, 33 MB, panel closed. The earlier bars-and-speeds item took about 0.13 % over 7 minutes, so drawing icons and text probably costs more. A 10-minute run is still to do.
- Not seen yet: swap in use, pressure above normal, thermal state above nominal.
- All Version 2 sources work: interface counters pass 4 GB and aren't rounded, `nettop` takes 12 ms, Wi-Fi about 8 ms, `SCNetworkInterfaceCopyAll` 8 ms, both public IP sites answer.
- Checked against a limited download: `curl` averaged 3.2 MB/s with Safari at 0.2; we showed 3.4 in total and 3.0 for `curl`'s app. The total includes packet headers, per-app traffic doesn't.
- `nettop` cuts process names to 15 characters: take the full name from `proc_pidpath`.
- The menu bar shows two percentages; a label appears only for a `SystemAlert`: thermal state serious or critical, memory pressure above normal, or CPU above 90 % for the whole last minute. Memory % alone never warns: a high value is often normal.
- macOS moves a status item about 20 ms after its width changes, and an open popover stays behind. Set `positioningRect` again when the item's window reports `didMoveNotification`; the next run loop turn is too early.
- Not seen yet for the alerts: a real one. They were checked with simulated readings.
- Checked with a real VPN (Cloudflare WARP): one VPN row with the address macOS reports, idle system tunnels ignored, public address is the VPN's.
- With that VPN on, the primary interface stays `en0`. Look up the public address again when any address, the router or the other connections change, not only the interface.
- With that VPN on, macOS lists each DNS server twice, the second as `::ffff:` IPv6. Show it once.
- In Top apps, traffic through a VPN counts for both the app and the VPN's own process, so the rows can add up to more than the total.
- Not seen yet for the network: a second physical connection, being offline, 6 GHz Wi-Fi.
- All Version 3 sources work without admin rights: 2,906 sensor keys listed in 20–34 ms, 176 temperatures of which 141 plausible, one fan (0 rpm when cool, max 6,550), GPU energy. CPU, ANE and DRAM energy are frozen, as expected on macOS 27.
- **Different from the M2 Pro:** on the M5 the `Tp` sensors also work when idle, so "Chip" is the average of `Tp` + `Te`. Four busy fast cores for 7 s: `Tp` +17°, `Tg` +8°, `Te` +6°. With efficiency cores busy, `Te` rose most, but only by 0.3°: weaker evidence for that name.
- Apps: one busy process read as 100 % and was credited to the app that started it; `top` said 94 % over a slightly different window. macOS let us read 816 of 1,164 processes; `WindowServer` and `kernel_task` are among the hidden ones.
- Cost with the page open: Apps 1.7 % of one core, Sensors 0.9 %. Nothing of either runs while the panel is closed. Idle with Version 3: 0.22 % and 34 MB over one minute, unchanged; about 48 MB for a short while after closing the panel.
- Not seen yet for sensors: a spinning fan, a Mac with two fans or none, other chips.
- Settings are one JSON value in `UserDefaults`. Each field falls back on its own, so a new or damaged one doesn't reset the others.
- The app ID, `io.github.kbourzayq.macsysmonitor`, is permanent: with another one, macOS sees a new app, without its settings, folder access or launch at login.
- The menu bar item keeps its own appearance when `NSApp.appearance` is forced to light or dark, so its text stays readable.
- Cost, Release, panel closed: default at 2 s 0.20 % of one core, default at 1 s 0.30 %, everything in the menu bar at 2 s 0.63 % (20 s each, so rough). Settings open and untouched: about 0.5 %, up to 8 % while clicking around in it.
- Reading all 176 sensors takes 5.6 ms of CPU, so the menu bar reads only the chip's.
- Keep the live preview in a view of its own: inside the form it redrew the whole window on every reading (0.87 % against 0.49 %, side by side).
- `Scripts/install.sh` builds the app, puts it in `/Applications` and opens it. It keeps no second copy in `build/`, and a failed build leaves the installed app alone.
- Launch at login is offered only when the app is in an Applications folder. Not tried yet: turning it on.
- Dashboard history: averages per 10 s for the hour and per 4 min for the day, both filled as readings arrive. Drawn with `Canvas` like the panel's graph, not Swift Charts.
- Sleep is noticed by comparing `ContinuousClock` with `SuspendingClock`, which stops during sleep. Not tried yet with a real sleep.
- Cost, Release code, 15 s each, so rough: 0.15 % of one core before the Dashboard is opened, about 1.5 % while open, 0.13 to 0.22 % after closing it. Moving the pointer over the charts costs more.
- Size a window before `center()`: a SwiftUI window is still empty then, and the Dashboard opened partly off the screen.
- The app icon is drawn by `Scripts/AppIcon.swift`, which writes every size into the asset catalog. The 16 and 32 point sizes leave out the levels and the glow.
- Disk scan speed, Release code: 486,199 files in 2 s, 142,154 files plus duplicates in 3.2 s, 11 MB at most. Totals match `du`.

## Rules
1. Never invent a reading. Missing data is `unavailable(reason)`, shown as "—" with the reason on hover. Never 0, never another sensor.
2. Hardware readers are stateless and sit behind protocols. All delta maths is pure and tested with fakes.
3. Sample expensive things only while something on screen, a menu bar extra or an alert needs them.
4. No SMC writes and no admin rights by default.

## Structure

```
App (AppKit + SwiftUI)   status item, popover, Dashboard, Settings, notifications
Core (no UI)             readers -> calculators -> Sampler (actor) -> SystemSnapshot
                         -> Store (@MainActor @Observable, one loop) -> history, alerts, UI
Tests                    calculators, parsers, failures, a few live checks
```

Core must be a **static** framework: ad-hoc signing with Hardened Runtime rejects a dynamic one in Release, and Debug hides it.

## Data sources

| Reading | Source | Watch out for |
|---|---|---|
| CPU | `host_processor_info(PROCESSOR_CPU_LOAD_INFO)`, tick deltas | Ticks are 32-bit and wrap: use `&-`. Count nice as user. Free the buffer with `vm_deallocate` |
| Core types | IORegistry `IODeviceTree:/cpus`, `logical-cpu-id` and `cluster-type` ("E"/"P") | The ID can be a number or little-endian bytes; the type is NUL-terminated bytes. Unknown stays unknown |
| Memory | `host_statistics64(HOST_VM_INFO64)`, `hw.memsize`, `vm.swapusage` | app = internal − purgeable; cached = external + purgeable; used = app + wired + compressed |
| Memory pressure | `kern.memorystatus_vm_pressure_level` | 1 normal, 2 warning, 4 critical |
| Thermal state | `ProcessInfo.thermalState` | Coarse, but the only official thermal signal |
| Load, uptime | `getloadavg`, `kern.boottime` | |
| GPU power | IOReport "Energy Model", channel `GPU Energy` | Undocumented. Steps about once a second |
| CPU, ANE, DRAM power | IOReport `CPU Energy`, `ANE<n>`, `DRAM<n>` | **Frozen on macOS 27 without admin** |
| Temperatures, fans | AppleSMC user client | Undocumented. See SMC below |
| Processes | `proc_listallpids`, `proc_pid_rusage(RUSAGE_INFO_V6)` | CPU times are Mach ticks (× `mach_timebase_info`). Memory `ri_phys_footprint`, energy `ri_energy_nj`. EPERM = hidden root process |
| Grouping helpers under apps | `responsibility_get_pid_responsible_for_pid` via `dlsym` | Undocumented. If missing, each process stands alone |
| Network bytes | sysctl `[CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, index, IFDATA_GENERAL]` into `ifmibdata` | **Not** `getifaddrs` or `NET_RT_IFLIST2`: on macOS 27 they're cut to 32 bits and rounded to 1 KiB |
| Primary interface, router, DNS | `SCDynamicStore` `State:/Network/Global/IPv4`, `/IPv6`, `/DNS` | Use change notifications; prefer IPv4's interface |
| Interface names | `SCNetworkInterfaceCopyAll` | About 4 ms: cache until a new interface name appears |
| Addresses | `getifaddrs` + `getnameinfo` | Hide loopback, `169.254.*`, `fe80:`. A `utun`/`ipsec`/`ppp` with a routable address is a VPN |
| Wi-Fi | CoreWLAN `CWWiFiClient` | No network name without Location permission |
| Public IP | `https://ipv4.icanhazip.com`, `https://ipv6.icanhazip.com` | Validate with `inet_pton`; 5 s timeout; cache 10 min, retry failures after 1 min; refetch if the interface changes |
| Per-app traffic | `/usr/bin/nettop -L 1 -n -x -J bytes_in,bytes_out` | See nettop below |

## Disk
- Size and free space: `statfs` on `/System/Volumes/Data`. Finder shows more free space, because it adds what macOS can free when needed (18 GB more on this Mac). The disk alert uses our lower number.
- The scan walks that volume with `fts`, never crossing into other disks. Paths found there also work without the prefix. Sizes are the space taken (`st_blocks`), and a file with several names counts once.
- It runs on a thread of its own with two policies set: don't download files that are only in iCloud, and don't mark files as opened. If either is refused, there is no scan.
- macOS asks for access to Desktop, Documents, Downloads and other apps' data the first time. A refusal, or a folder that needs Full Disk Access, gives `EPERM` and is counted as "could not be read". `EACCES` means an administrator-only system folder: access wouldn't change it, so it only shows in "macOS and other".
- "macOS and other" is what is in use minus what was measured, so it also holds snapshots and everything unread.
- Groups go by place: `/Applications`, home, `~/Library`; developer files are `~/Library/Developer`, `/opt`, `/usr/local`, hidden folders in home, `node_modules`, `DerivedData`, `.build` and `.git`.
- Only files and folders of 10 MB or more are kept, to save memory. Apps, photo libraries and the Trash count as one item: nothing inside them is listed or compared.
- Old: over 100 MB, in the user's or developer files, not opened or changed for a year by file dates and Spotlight's last-used date.
- Duplicates: the user's own files over 1 MB, compared by length, then the first 64 KB, then everything (SHA-256). Copies made in Finder share their space (same clone id), so they aren't counted as savings.
- Without a developer certificate the app's signature changes with every build, so macOS may ask for access again after an update.

## Disk cleanup
- `Cleaner` is the only code that moves files. It uses the Trash, never deletes and never overwrites. The app never empties the Trash.
- Works without Full Disk Access: the app can't list `~/.Trash`, but it can move its own items back from the place `trashItem` returned.
- What can be rebuilt is a fixed list of known places (`CleanupRules`), plus folders in `~/Library/Caches` named like an app identifier. Not Apple's, and not JetBrains' or Android Studio's, which keep local history there. Not `.npm/_npx` either: tools may be running from it.
- `node_modules`, `.build` and `target` count only beside `package.json`, `Package.swift` or `Cargo.toml`, and only if nothing else in the project changed for 90 days. The project is the whole git repository, if there is one.
- The user's own files are never suggested from inside a git repository. A file that has copies is only suggested as an extra copy, so the kept one is never on the list too.
- Copies that share their space are not suggested: removing one frees nothing.
- Checked again just before moving: the app is not open, the file is unchanged (inode, size, date), and the copy to keep is unchanged. A cache only has to be the same folder, since caches change all the time. Command-line tools can't be checked for being open.
- Undo covers the last cleanup, until the app quits. After that, the Trash itself still has everything.
- Sizes can be more than what is freed when files are shared, as pnpm does between projects.

## Notch
- Position from `NSScreen.auxiliaryTopLeftArea` and `auxiliaryTopRightArea`; height is the larger of `safeAreaInsets.top` and the menu bar (185 × 33 points here).
- A borderless, non-activating `NSPanel` at `.statusBar` level. Override `constrainFrameRect`, or macOS moves it below the menu bar.
- In a full-screen app it shows only with the menu bar: when the pointer touches the top edge, until it leaves the bar. That needs a mouse-moved monitor, which runs only there. An invisible 1 × 1 window with `.fullScreenNone` tells whether such an app is in front.
- `isVisible` can be true on another desktop: check `occlusionState` too. Never make the panel key while hidden, it would take the user's keyboard.
- The window always has the open panel's width, because one that moves sideways makes the slide jump. Its height grows before the state changes and shrinks after the slide: in the same step, SwiftUI animates the growth too and the whole shape jumps. What isn't drawn lets clicks through.
- The slide is a drawer: a clipped frame grows while its content stays fixed to the lower edge. Once out, page changes grow from the top.
- Hover uses an `NSTrackingArea` with `.activeAlways`, because SwiftUI's own hover needs the app to be active.
- It is key only while open. Closing hides it and shows it again, to give the keyboard back.
- An alert goes to the notch when it's visible and not busy, otherwise to a notification. Never both.
- Idle cost: 0.13 % of one core in the notch, 0.26 % in the menu bar (12 s each, side by side, so rough).

## Explanations
- Every 30 s, panel open or not, `AppUsageReader` compares the counters of all processes: 15 ms, so 0.05 % of one core (every 10 s would be 0.15 %). The counters only grow, so nothing between two looks is lost, except for programs that ended.
- A note keeps the three busiest apps and every app over 500 MB, by path, for 24 h, in memory only. Shares are of the whole processor, unlike the Apps page.
- The visible apps explained 47 % of the CPU use here. The rest is hidden root processes and programs that ended: shown as "macOS and others", never blamed on an app.
- A click takes the busiest note within 30 s (3 minutes on the day chart), because a click rarely hits a spike exactly.
- Memory growth compares with the note of 10 minutes earlier. An app missing from it was under 500 MB.
- Not explained: GPU use per app (macOS doesn't give it) and network per app (`nettop` every 30 s would add 0.06 %).
- "Why is my Mac slow?" takes 3 s of fresh readings. Order: heat, memory pressure, processor from 70 %, disk under the alert's limit. An app is named only if it uses at least a third of what is in use. It says all is well only if all four could be read.

## Battery
- `AppleSmartBattery` in the IO registry, no admin rights, 0.3 ms. The battery updates it about once a minute. It also holds the serial number, which we never read out.
- Charge is `CurrentCapacity` ÷ `MaxCapacity` (percent on Apple silicon), full capacity in mAh is `AppleRawMaxCapacity`. Some keys sit in `BatteryData` instead of the top level: look in both.
- `TimeRemaining` 65535 means macOS is still working it out. `Amperage` can come as a huge unsigned number when negative: read it as Int64. Charging watts are `Voltage` × `Amperage`.
- Rated cycles: `DesignCycleCount9C` says 1,000, while IOPS' `DesignCycleCount` says 300. We use the first, which is what Apple publishes.
- Condition and maximum capacity come from `system_profiler -xml SPPowerDataType` (50 ms, once per page opening), so they match System Settings. "Good" is shown as "Normal", anything else as "Service recommended".
- Energy per app is `ri_energy_nj`, the processor's part only: under 1 W of the 8 to 13 W the whole Mac used (`PSTR`). The rest is shown as its own line. Averages come from the 30-second notes; `PSTR` is read once per note.
- Checked only on a full battery with a charger. Discharging and charging were tested with made-up values.

## What keeps the Mac awake
- `IOPMCopyAssertionsByProcess`, the list behind `pmset -g assertions`. No admin rights, 0.03 ms of CPU per read. Read only while the Apps page is open.
- It lists only what blocks sleep now, not what might later. The reasons apps give are often useless ("Electron"), so we don't show them.
- `AssertionTrueType` has the current name of an old type: `NoIdleSleepAssertion` is `PreventUserIdleSystemSleep`.
- System services hold blocks for apps: `coreaudiod` for sound, `runningboardd` for Safari's media. `AssertionOnBehalfOfPID` gives the app.
- "Playing sound" needs `audio-out` in `ResourcesUsed`. Recording should give `audio-in`; not seen yet.
- Left out: `powerd`'s own block (the screen is on) and `UserIsActive`. They are there whenever the Mac is in use.
- A block can be ignored: `NetworkClientActive` and others are only suggestions, above all on battery. Closing the lid can still put the Mac to sleep.
- Cost at rest, Release, panel closed: 0.26 % of one core over 2 minutes and 0.23 % over 1 minute, against 0.29 % for Version 12. 14 MB just after launch.
- Not seen yet: a video call, a real sleep with an empty list.

## Ports (Dev page)
- `proc_pidinfo(PROC_PIDLISTFDS)`, then `proc_pidfdinfo(PROC_PIDFDSOCKETINFO)` for each socket, keeping TCP ones that listen. Same list as `lsof`, no admin rights, about 1 ms per read. Other users' processes, root's included, are hidden. Read only while the Dev page is open.
- The project folder is the working folder (`PROC_PIDVNODEPATHINFO`). We only ask for its path: looking inside could make macOS ask the user for access.
- A dev server is anything outside macOS and app bundles, except Python and Ruby, whose own program lives in one.
- "Looks forgotten": its topmost ancestor belongs to launchd but has a session other than launchd's (1), and the server has no terminal. Launchd's own jobs, such as Homebrew services, share session 1. tmux looks like an orphan too, hence the terminal rule. One started in the background on purpose is also marked.
- `PROC_PIDT_SHORTBSDINFO` also answers for root's processes, so the walk up gets past a terminal's `login`.
- Stop sends SIGTERM, never SIGKILL, after comparing the start time: macOS reuses process numbers.
- `@Observable` doesn't redraw when a new value equals the old one, so ages need a `TimelineView`.
- The Diagnostics table fills its window: 21 rows of 24 points. Another row needs a taller window.
- Hidden tabs are saved, not shown ones, so a new tab appears by itself. System can't be hidden.
- Cost, Release: about 2.4 % of one core with the page open (10 s). At rest just after launch 0.15 and 0.20 % (20 s each), 14 MB. Version 13 read 0.43 % and 54 MB after 12 hours of running: measure a long run again.
- Checked with Node, `npm run` and Python. Not seen yet: Docker, tmux, tools that restart a server, the page in the notch.

## Processes (Versions 16 to 20)
- Without admin rights, `proc_pidinfo` and `proc_pid_rusage` answered for all 658 of the user's processes and none of the 345 others. Those give only path, parent and user (`proc_pidpath`, `PROC_PIDT_SHORTBSDINFO`).
- `/bin/ps` runs as root, so it also gives CPU, memory and start time for the others: 11 ms for all. Its memory is `rss`, not the footprint we show elsewhere: never mix the two without saying so.
- Cost of one read of 1,000 processes, in CPU time: 8 ms for our own calls, 40 ms with `ps` included.
- A live test window at 2 s, reading included, 16 s per run: AppKit's `NSOutlineView` 4.3 to 4.7 % of one core and 28 to 38 MB, SwiftUI's `Table` 4.5 to 5.1 % and 65 MB, with a warning about its own table code. Use AppKit for this list.
- 960 of 1,003 processes have launchd as parent, so a tree by parent is almost flat. Falling back to the responsible app nests 191 of them under 107 parents. macOS gave no responsible app for 344.
- `loginwindow` runs as the user, so nothing stops us from ending it, and that logs the user out: protect it by name. `kernel_task` is not in `ps`.
- `/usr/bin/sample` works on Finder and Dock, but is refused for `WindowServer` without admin rights.
- `SIGSTOP` and `SIGCONT` work on the user's own processes (tried on `sleep`).
- `ps` writes the decimal sign of the user's region ("14,25"): accept both.
- Quit asks apps with `NSRunningApplication.terminate()`, so they can offer to save; SIGTERM would skip that. A paused process can't answer, so it is resumed first. The start time is compared before every signal.
- Never pause services of macOS (`/System/Library`, `/usr/libexec`, `/usr/sbin`): `cfprefsd` runs as the user, and apps wait for it, this one included.
- `NSWorkspace.icon(forFile:)` gives a blank square for an app without an icon: compare with `.applicationBundle`'s. System services (`.xpc`) take the icon of the nearest app above them.
- Cost, Release, window open at 2 s: 4.4 to 4.9 % of one core over 28 s, plus about 1 % for `ps`, and 58 MB at most. Skipping unchanged cells didn't help.
- Cost at rest, Release, side by side with Version 14: the same, 0.15 and 0.20 % of one core (40 s each) and 14 MB just after launch.
- The panel's top row has no room for a third button while all seven tabs show.
- Checked with throwaway programs and two test apps, not with a real app holding unsaved work.
- Details of one process, tried on all for Version 17: command (`KERN_PROCARGS2`), folder, open files and connections answer for all of the user's own processes and none of the others. `ps` gives the others' command and start time.
- `KERN_PROCARGS2` also holds the environment, which can contain passwords: read only the arguments, and stop at their count. An argument can hold a secret too, so commands are never kept or logged.
- Open files: median 3, at most 279, and 0.7 ms for the slowest process. About 1.5 % have no path.
- Who signed it: `SecCodeCopyGuestWithAttributes` with the pid, then `SecCodeCheckValidity` against a requirement (Apple, App Store, Developer ID). Works for other users' processes too, about 0.5 ms each and 5 ms at most. Checking the file instead took up to 117 ms. Always pass `kSecCSNoNetworkAccess`: a check may otherwise ask Apple's servers.
- An App Store certificate doesn't name the developer.
- A changed program shows only when its file is checked too (`SecStaticCodeCheckValidity`, without resources): the running check still says it is fine. A replaced file, as after an update, gives -67034 and is no alarm.
- System processes have no start time in the list, so a details window compares the one from `ps` to notice a reused number.
- Cost with the Processes window open: 3.8 % of one core alone, 4.6 % with one details window too.
- Cost at rest, Release, side by side with Version 16: the same, but 0.28 to 0.40 % of one core (25 s each), above the 0.3 % limit. The cause is in the next line.
- Cost at rest, looked into after Version 20: Versions 14, 16 and 20 cost the same side by side (0.32 to 0.40 %, 30 s each), so none made it worse. About 60 % of it is drawing the menu bar item, whose icons were built again, twice, at every change. Averages of 3 × 20 s: 0.30 % with CPU, memory and temperature shown, 0.22 % with CPU and memory only, and 0.21 % with all three in a trial that kept the icons. The app now keeps them: with CPU and memory only, 0.24 % before and 0.17 % after, side by side for 60 s, with every picture the same to the pixel. Colourful or plain makes no difference. The same copy varied from 0.25 to 0.33 % within a minute, so compare only side by side.
- Memory, looked into after Version 20, each window opened and closed 4 times in its own copy: 15 MB before any window, then 33 MB after the Dashboard, 35 the panel, 38 Settings, 47 Processes, 59 Processes with a details window. Almost all of it comes with the first opening. No window stays behind, and `leaks` finds none after 12 openings of Processes. Really in use after closing: 10 to 14 MB. The rest is freed memory macOS still counts, and `malloc_zone_pressure_relief` doesn't give it back.
- AppKit fault, macOS 27.3.1: each `reloadData()` of an `NSOutlineView` makes new fold arrows for the rows on screen and never frees the old ones while the view lives. Seen in a 60-line test program too. So `ProcessOutline` gives AppKit's arrows no room, and each row has its own button with the system's pictures. The button from `makeView(withIdentifier: disclosureButtonIdentifier)` stays behind too, so only its pictures are used. Side by side with the window open for about a minute and a half: 21 arrows alive instead of 238; from 20 s to 60 s, 0.2 MB more instead of 1.3 MB. What is left, about 0.2 MB a minute (watched for 4 minutes), is small AppKit objects (`NSKeyValueDependency`) that the reload also leaves in the test program.
- `map(Double.init)` on a `UInt64` reads its raw bits instead of converting it: write `map { Double($0) }`.
- Recording a process, tried for Version 18: `/usr/bin/sample PID 1 -mayDie -file …` worked on the 12 busiest of the user's own, 7 of them with the hardened runtime, and is refused for system ones. A small program took no extra time; large apps took up to 10 s for a 1 s recording, spent on names (three at once). It writes a text report of 70 to 330 KB, so use a temporary file and delete it. Some functions have no name ("???"). It gives no progress.
- The report counts waiting threads like busy ones: a thread is waiting when its top function is one such as `__semwait_signal` or `mach_msg2_trap`.
- Who uses a file or folder: `proc_listpidspath` finds only that exact path, not what is inside a folder, and took 46 to 112 ms. Our own scan gives both: 6 ms for all open files, plus 82 ms for files in memory (`proc_pidinfo` flavour 22, not in Swift). Own processes only.
- Who uses a port: `nettop -L 1 -n -x -J state` lists waiting and connected ports of system processes too, in about 10 ms. Not `netstat -anv`: it works from a terminal, but answers nothing, without an error, when an app such as this one starts it.
- Stopping `sample` halfway with SIGTERM leaves the recorded process running (tried at four moments). A paused process is refused, as its threads would look busy.
- macOS kills a copy of its own tools, such as `/bin/sleep`, unless it is signed again: tests need `codesign -f -s -`.
- Cost, Release, windows open, side by side with Version 17: the tree is the same (about 5 %), the timeline 6.2 % of one core. The timeline takes 75 to 100 MB, mostly SwiftUI's `Table`, and didn't grow in 90 s with 14 new processes a second. Closed again: 0.34 % and 40 MB.
- Started and ended: a list every 2 s saw 2 of 100 processes that lived 20 ms. `kqueue` with `NOTE_FORK`, then listing the processes, saw all of them, and all 100 runs of `/usr/bin/true`, for 38 ms of CPU or less. `NOTE_EXITSTATUS` gives the exit code, even for a process we didn't start. Works for 662 of 672 own processes and 1 of 346 others.
- What starts by itself, tried for Version 19 from a small app of its own, without admin rights: every `.plist` in the five `LaunchAgents` and `LaunchDaemons` folders could be read, 916 of Apple's in 0.12 s and 5 others. `RunAtLoad`, `KeepAlive`, `StartInterval`, `StartCalendarInterval`, `WatchPaths` and the like say when each starts.
- Helpers inside apps are in `Contents/Library/LoginItems`, `LaunchAgents` and `LaunchDaemons`: 4 in 43 apps, 3 ms.
- Running or not: `launchctl print gui/UID` and `launchctl print system`, about 75 ms each. Switched on or off: `launchctl print-disabled`, and `SMAppService.statusForLegacyPlist(at:)` for the folders.
- The "Open at Login" list: `LSSharedFileList`, deprecated but still answering (1 item here), so look it up with `dlsym` to avoid the warning. The full database, `/private/var/db/com.apple.backgroundtaskmanagement`, is closed. Not tried: `sfltool dumpbtm`, as it may ask for a password.
- An app that adds itself with `SMAppService.mainApp` does show in that list: seen with this app's own switch. It isn't in `launchctl`.
- A helper inside an app starts only if the app switched it on, so list it only when launchd knows its label. Daemons inside apps are left out: none to test with.
- An item that runs `/bin/sh` or another tool of macOS has Apple's signature whatever it does, so don't show that as its signer.
- Cost of the Startup view, Release, read again every 10 s: 1.8 % of one core, 2.9 % with Apple's 915 items (36 s each, both at once), 57 to 65 MB. At rest just after launch: 0.30 and 0.40 % (20 s each), 15 MB, so still above the limit.
- Signature of a file that isn't running: 7 to 62 ms each, too slow for all of Apple's at once. One daemon's file can't be read by normal users.
- Admin rights, tried for Version 20 from a small app of its own, signed like ours (no certificate, Hardened Runtime), without giving a password:
  - `AuthorizationExecuteWithPrivileges` is still in macOS, with its `security_authtrampoline`. Deprecated since 10.7, so look it up with `dlsym`. macOS asks for the password in its own window, then runs one program as root and hands us its input and output. Nothing gets installed.
  - That pipe is private, so the helper needn't recognise our app, and it can end when the pipe closes: tried as a normal user, it did. 1,000 questions took 22 ms, and the helper 1.8 MB.
  - `SMJobBless` and `SMAppService.daemon` install a helper that stays. The first needs a certificate; the second wasn't tried, as it would add a background item.
  - Without a window allowed, asking for `system.privilege.admin` gives -60007 (a window is needed). macOS keeps a yes for 5 minutes, not shared between apps.
  - Risk: the app belongs to the user, so another program of the user's could swap the helper before the password is given. Without a certificate this can be made harder, not ruled out.
  - Hidden without admin rights: CPU counters, folder and files of all 346 processes of others, 339 of them in Apple's folders.
  - With the password: the helper starts in 0.08 s as root (`geteuid`; `getuid` stays the user's until `setuid(0)`), and ends with its pipe. All 348 hidden processes gave figures, folder, files and connections, in 11 ms. `sample` works on Apple's own, `WindowServer` included. 9 can't be signalled, even by root: `launchd`, XProtect and others.
  - `sh` drops root's rights when the user's are different, unless it gets `-p`. The helper starts through `env -i`, so nothing from the user's environment counts.
  - Checking our own files needs `kSecCSCheckNestedCode` and `kSecCSStrictValidate`: without the second, bytes added to the helper passed.
  - Never stop those with `_PanicOnCrash` in `/System/Library/LaunchDaemons`, such as `logd`: it could crash the Mac. A test compares our list with the Mac's. Apple's programs are also in `/Library/Apple`.
  - A process that ended stays listed as a zombie until its parent takes note: `kill(pid, 0)` still finds it.
  - Cost with the window open and unlocked: about 7 % of one core for the app and 0.4 % for the helper, which takes 9 MB (20 s).
  - Test stopping only on processes started for it, never on macOS's own.

## SMC (temperatures and fans, read-only)
- Open `AppleSMC` with `IOServiceOpen` type 0, then `IOConnectCallStructMethod` selector 2, with an 80-byte struct for input and output.
- Offsets: key 0, data size 28, data type 32, result 40, command 42, index 44, bytes 48 (max 32). Multi-byte fields are native little-endian, including the key's four-character code.
- Commands: read bytes 5, key from index 8, key info 9. Check the result byte even when the call succeeds; 132 means no such key.
- `#KEY` holds the key count, a big-endian UInt32. Enumerate once (~2,360 keys, ~30 ms), filter by name before asking for key info, keep only type `flt `.
- Decode: `flt ` little-endian float; `ui8 `/`ui16`/`ui32` big-endian; `sp78` signed ÷ 256; `fpe2` ÷ 4.
- Groups, case-sensitive: `Tp` P-cores, `Tg` GPU, `Te` other die. Ignore `Tf` (stuck at 88.2 °C), `TPD`, and HID sensors (don't follow load).
- Keep only 20–110 °C. P-core sensors report only while those cores are busy; idle placeholders are 0–8.4 °C.
- Chip temperature = average of `Te` + `Tg`, so it doesn't jump when P-cores wake. Orange from 60 °C, red from 70 °C.
- Fans: `FNum`, then `F{n}Ac`/`F{n}Mn`/`F{n}Mx` for actual/min/max. 0 rpm is normal: show "Off".
- Power, in watts, type `flt `: `PSTR` is the whole Mac, `PHPC` the chip. Undocumented, tested on one Mac only. Two busy cores: 7 → 19 W and 3 → 14 W. A busy GPU: `PHPC` rose 16.5 W while IOReport's GPU counter rose 15.9 W.
- These are readings of the moment, while GPU power is an average since the last one, so the GPU can briefly show more than the chip.

## IOReport (power)
- `dlopen("/usr/lib/libIOReport.dylib")`: it's in the shared cache, so there's no file on disk. Never link it.
- Symbols: `IOReportCopyChannelsInGroup`, `IOReportCreateSubscription`, `IOReportCreateSamples`, `IOReportChannelGetChannelName`, `IOReportChannelGetUnitLabel`, `IOReportSimpleGetIntegerValue`. C signatures are in `Core/SensorReader.swift`.
- Copy/Create results are owned (+1); the two Get string results are not. Subscribe only to the channels we use.
- Read each channel's unit (nJ, µJ, mJ, J). Watts = energy change ÷ time since the counter last changed.
- Trust a counter only while it advances. Unchanged for 10 s (150 s for the once-a-minute read) means unavailable. CPU decides for CPU, ANE and DRAM; GPU is judged alone.
- Discard the first change after any new baseline (it once showed as 482 W), and wait for windows of at least 0.9 s.

## nettop (per-app traffic)
- Run once per sample (~10 ms). Streaming mode uses ~140 % of a core.
- Format: header `,bytes_in,bytes_out,`; a process line `name.pid,in,out,`; then its connections `tcp4 a:1<->b:2,in,out,`.
- QUIC connections: macOS 27.0.1 writes `quic4`, macOS 27.3 writes `udp4` or `udp6`. Both the traffic reader and the port finder must know every kind.
- Names can contain dots and spaces: the pid follows the **last** dot. Parse numbers from the right. Empty counts are listening sockets. Add up duplicate endpoints.
- Track growth per connection, not per process: process totals drop when a connection closes. A new connection counts in full.
- If the format is unexpected, reject all of it.
- Transfers that start and finish between samples are missed; say so in the docs.

## powermetrics (not used)
Left out on purpose: it needs a permanent sudo rule, and only adds CPU and Neural Engine power on their own.
- Exact command: `/usr/bin/powermetrics -f plist -s cpu_power,gpu_power -i 1000 -n -1 -b 1 --handle-invalid-values`
- Sudo rule in `/etc/sudoers.d/`, one line, checked with `visudo -c` before installing:
  `<user> ALL=(root) NOPASSWD: /usr/bin/powermetrics -f plist -s cpu_power\,gpu_power -i 1000 -n -1 -b 1 --handle-invalid-values`
- No wildcards: options like `-o` could write files as root. The rule lets any program running as you run that one command.
- Check with `sudo -n -l <command>`, which never prompts. Start with `sudo -n`. Stop as soon as nothing shows power.
- Output is NUL-separated plists: `processor.cpu_power`, `gpu_power`, `ane_power` in mW, plus `elapsed_ns`. No memory power, so on macOS 27 memory comes only from IOReport, whose counters may wake while powermetrics runs.
- Ignore samples older than 3 s or covering less than 0.5 s or more than 2 s. Wait 10 s before relaunching after an exit.

## Sampling and history
- One loop, first sample 0.5 s after launch. If something on screen just sampled (under ¾ of an interval ago), the loop waits.
- Dropping a reading drops its baseline, so it starts fresh later. Network gaps over 15 s also start fresh.
- Key processes by pid + start time, since pids are reused.
- Once a minute with everything closed, read temperatures, fans and GPU power for the 24 h charts, using a **separate** energy tracker so its baseline survives.
- Charts: ~360 buckets. Break the line at gaps longer than max(150 s, 2.5 buckets). Minute averages skip missing samples and never turn them into 0.
- Alerts: no reading, or a pause over 30 s, restarts the "sustained" timer.
- An alert comes again only after the problem has been gone for a full minute; a missing reading doesn't count as gone.
- The temperature alert reads only the chip's sensors, every 10 s, and only while it's on. All four alerts on: 0.18 % of one core, against 0.17 % with all off (one minute each).
- The busiest app is measured over 2 s when an alert is due, and named only if it uses at least half a core. macOS hides its own processes from us, so they are never named.

## Number formats
- Memory is binary but labelled GB, like Activity Monitor. Network is decimal (1 KB = 1,000 bytes).
- Tiny traffic is "<1 KB/s", not 0. Power under 1 W gets two decimals.
- App CPU: 100 % is one core. Network graph full scale never drops below 16 KB/s.

## Performance
Budget at rest, 2 s refresh: **under 0.3 % and 40 MB**.
- Don't set the status item's `button.image` on every sample: AppKit re-snapshots it (0.42 % vs 0.17 %). Keep a blank image of the right size and swap a `CALayer`'s contents.
- Draw into one bitmap at the display's scale, and set the bitmap's size **before** creating the graphics context, or it's half size on Retina.
- Resolve colours under the vibrant menu bar appearance, and skip redraws when nothing changed.
- Cache measured text widths. Create windows and touch `UNUserNotificationCenter` only when first needed.
- Rebuild charts once per bucket, not per sample (8.5 % → 2 %).
- Compare 10-minute runs with every window closed; 3-minute runs vary too much.

## macOS traps
- `curl` doesn't mark files as downloaded, so `install.sh` avoids the block a browser download gets. The app has no certificate.
- macOS refuses changes inside an app that is running ("Operation not permitted"): close it, then replace it whole.
- `install.sh` uses GitHub's `releases/latest`, which skips releases marked as pre-release.
- The pipeline uses GitHub's `xcode-27` Mac with Xcode 27.3, the version used here. When Xcode changes here, change `DEVELOPER_DIR` in `release.yml` too.
- Version numbers: the first two are in `project.yml`, the third counts up from the Git tags. Only changes to `App/`, `Core/`, `Helper/`, `project.yml` or `Scripts/package.sh` make a release.
- To withdraw a bad version, mark the previous release as "latest" on GitHub: `install.sh` then offers that one.
- Launch at login (`SMAppService.mainApp`) registers whichever copy is running: install to `/Applications` first.
- Menu bar apps must call `NSApp.activate()` and make their window key to come forward.
- System green and orange are too pale on light backgrounds. Use darker ones in light mode, such as `#13692C` and `#8F4700`.
- A display with a different menu bar tint may get the wrong item colours, since one image serves all displays.

## Mistakes to avoid
1. **Crash risk:** stopping a child process that is stored but not launched yet raises an exception. Make launch and stop one serialized step, and test it.
2. **Fake readings:** if a failed swap read became 0, or a failed pressure read "normal", the memory alert could silently never fire. Report both as unavailable.
3. **Rate spikes:** two samples moments apart distort network and per-app rates. Give every delta tracker a minimum window, not just power.
4. **Blocked sampling:** a hanging `nettop` inside the sampler would hold up every reading for 2 s or more. Run it separately and make sure a stuck one is really killed.
