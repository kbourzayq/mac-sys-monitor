# Mac Sys Monitor: feature roadmap

A Mac menu bar app that shows what your computer is doing. (Working name.)

## Version 1: The essentials
- [x] Menu bar item with CPU and memory percentages
- [x] Warning in the menu bar and panel when the Mac is hot, low on memory or busy for a minute
- [x] Click to open a panel; right-click for a small menu
- [x] CPU: total use, each core, last-minute graph, load average
- [x] Memory: used, app, wired, compressed, cached, swap, pressure
- [x] Thermal state, chip name and uptime

## Version 2: Network
- [x] Network page in the panel, with a last-minute graph and peak speed
- [x] Wi-Fi details: signal, speed, channel, security
- [x] Local, router, DNS and public IP addresses, click to copy
- [x] Other active connections, including VPN
- [x] Top 5 apps using the network

## Version 3: Temperature, fans, power and apps
- [x] Chip and GPU temperature, with a list of all sensors
- [x] Fan speeds
- [x] GPU power
- [x] Top 5 apps by CPU, memory or power

## Version 4: Settings
- [x] Launch at login
- [x] Refresh every 1, 2 or 5 seconds
- [x] °C or °F, KB/s or Mbps
- [x] Light, dark or system appearance
- [x] Choose what the menu bar shows and in which style, with a live preview
- [x] Optional menu bar extras: network speeds, core bars, temperature, fan speed, power
- [x] Colourful icons, with a switch for the menu bar

## Version 5: Dashboard
- [x] Window with charts for CPU, memory, power, temperature, network and fans
- [x] Last hour and last 24 hours
- [x] Hover any chart to see all values at that moment
- [x] Gaps shown clearly, with the reason
- [x] Diagnostics table showing where every number comes from

## Version 6: Alerts as notifications (off by default)
- [x] High temperature
- [x] Mac is overheating (thermal state)
- [x] Memory pressure
- [x] CPU busy for too long
- [x] Temperature and CPU alerts name the busiest app

## Version 7: Optional extra
- [x] Live power of the whole Mac and of the chip
- [ ] Left out for now: CPU and Neural Engine power on their own (needs a one-time admin setup)

## Version 8: Disk
- [x] How full the disk is, and what fills it
- [x] Deep analysis, only when asked: biggest folders and files, old files, duplicates
- [x] Says what it could not read
- [x] Alert when the disk is almost full (off by default)

## Version 9: Disk cleanup
- [x] A list with sizes to choose from: caches, old build folders and other things that can be rebuilt
- [x] Nothing is removed without a confirmation, and everything goes to the Trash
- [x] Your own files are shown, but never ticked in advance

## Version 10: Notch
- [x] Shows CPU and memory beside the notch, as a choice: menu bar, notch or both
- [x] Grows when the pointer is over it, and opens the full panel on a click
- [x] Opens briefly by itself for an alert or a finished analysis
- [x] In full-screen apps, comes and goes with the menu bar; the menu bar item comes back when no screen has a notch

## Version 11: Explanations
- [x] "What happened?": click a spike in the Dashboard to see which apps caused it
- [x] "Why is my Mac slow?": one button, one plain answer

## Version 12: Battery
- [x] Health, charge cycles and charging power
- [x] Which apps drain it

## Version 13: What keeps the Mac awake
- [x] Lists every app that is stopping the Mac from sleeping, and for how long
- [x] Says whether it keeps only the Mac awake, or the screen too

## Version 14: Developer page
- [x] Lists the programs using ports, with the port and the project folder
- [x] Points out dev servers that look forgotten
- [x] Stops one, after a confirmation
- [x] Settings to show or hide each tab of the panel

## Version 15: Memory leak warning
- [ ] Warns when an app's memory keeps growing for hours

## Version 16: Processes window
- [x] Every process, as a tree or a flat list, with search and sorting
- [x] Live columns: CPU, memory, disk read and write, energy, threads, user
- [x] New processes flash green, and ended ones flash red
- [x] Quit, force quit, pause and resume, with a confirmation; processes the Mac needs are protected
- [x] Opens from the Apps page or the right-click menu

## Version 17: Process details
- [x] Double-click a process for its full command, folder, parent, start time and graphs
- [x] Its open files and network connections
- [x] Who signed it: Apple, a known developer or nobody

## Version 18: Diagnosis
- [x] "What is it doing?": records an app for a few seconds, then shows where it spends its time
- [x] "Who is using this?": type a file, folder or port to find the process
- [x] Timeline of started and ended processes; says that very brief ones can be missed

## Version 19: Startup and background items
- [x] Everything that starts by itself, who signed it and whether it is running

## Version 20: Admin mode
- [x] "Unlock" button: macOS asks for the password, and access ends when you lock it or quit
- [x] Full details and actions for system processes, except those the Mac can't do without
- [x] Only a small helper gets admin rights, for a fixed list of tasks, never the whole app

## Version 21: Ready to share
- [x] An open source project: licence, and a README with pictures and the known limits
- [x] A permanent app ID
- [x] The finished app as a download, with a checksum
- [ ] One `curl` line installs or updates it, without Xcode
- [ ] A pull request is checked automatically, and publishes nothing
- [ ] Each merge into `main` that changes the app publishes a new version by itself
- [ ] Tried on another Mac before it goes public

## In every version
- [ ] Missing readings show "—" with the reason, never a fake number
- [ ] Private: history stays in memory, and the only outside request is the public IP lookup
- [ ] Light on CPU and memory
- [ ] Works with VoiceOver

## Ideas for later
- [ ] Quit an app from the Apps page
- [ ] Menu bar icon whose energy cells show the real readings
