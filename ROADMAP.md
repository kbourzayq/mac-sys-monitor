# Mac Sys Monitor: feature roadmap

A Mac menu bar app that shows what your computer is doing. (Working name.)

## Version 1: The essentials
- [x] Menu bar item with live CPU bars and a memory pie
- [x] Click to open a panel; right-click for a small menu
- [x] CPU: total use, each core, last-minute graph, load average
- [x] Memory: used, app, wired, compressed, cached, swap, pressure
- [x] Thermal state, chip name and uptime

## Version 2: Network
- [ ] Upload and download speed in the menu bar, with a live graph
- [ ] Network page in the panel, with a last-minute graph and peak speed
- [ ] Wi-Fi details: signal, speed, channel, security
- [ ] Local, router, DNS and public IP addresses, click to copy
- [ ] Other active connections, including VPN
- [ ] Top 5 apps using the network

## Version 3: Temperature, fans, power and apps
- [ ] Chip and GPU temperature, with a list of all sensors
- [ ] Fan speeds
- [ ] GPU power
- [ ] Top 5 apps by CPU, memory or power

## Version 4: Settings
- [ ] Launch at login
- [ ] Refresh every 1, 2 or 5 seconds
- [ ] °C or °F, KB/s or Mbps
- [ ] Light, dark or system appearance
- [ ] Choose what the menu bar shows and in which style, with a live preview
- [ ] Optional menu bar extras: temperature, fan speed, power

## Version 5: Dashboard
- [ ] Window with charts for CPU, memory, power, temperature, network and fans
- [ ] Last hour and last 24 hours
- [ ] Hover any chart to see all values at that moment
- [ ] Gaps shown clearly, with the reason
- [ ] Diagnostics table showing where every number comes from

## Version 6: Alerts (off by default)
- [ ] High temperature
- [ ] Mac is overheating (thermal state)
- [ ] Memory pressure
- [ ] CPU busy for too long
- [ ] Temperature and CPU alerts name the busiest app

## Version 7: Optional extra
- [ ] Live CPU and Neural Engine power (needs a one-time admin setup)

## In every version
- [ ] Missing readings show "—" with the reason, never a fake number
- [ ] Private: history stays in memory, and the only outside request is the public IP lookup
- [ ] Light on CPU and memory
- [ ] Works with VoiceOver

## Ideas: what makes it ours
- [ ] To decide together
