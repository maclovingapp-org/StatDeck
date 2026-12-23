# StatDeck capability matrix

Reference: the iStat Menus 7 product page, help pages and version history, reviewed on 2026-09-27. They were used as a feature and workflow benchmark only. StatDeck doesn't reuse any of iStat Menus' naming, layouts, copy or artwork.

Verification Mac: MacBook Pro `Mac17,8` (Apple M5 Pro, 6 Super + 12 Performance cores, 48 GB), macOS 27.0, Xcode 27.0.

**Status legend**

| Status | Meaning |
|---|---|
| **Verified** | Implemented and verified on the Mac above |
| **Limited** | Implemented, with a documented platform limitation |
| **Unavailable** | Not exposed on this Mac or by any macOS API StatDeck can use; shown as a labelled state |
| **Permission** | Needs an optional permission, requested only when the feature is turned on |
| **Helper** | Would need a privileged helper, which isn't shipped (see Sensors and fans) |
| **External** | Needs an external service or developer credential |

## CPU

| Capability | Status | Notes |
|---|---|---|
| Total, user, system and idle usage | Verified | Per-core `host_processor_info` tick deltas. 32-bit wrap and reset are handled. |
| Per-core usage | Verified | |
| Core classes (Efficiency / Performance / Super) | Verified | Names come from `hw.perflevelN.name`. Cores are matched to classes using the device-tree `cluster-type` value (M5 Pro: "Super" and "Performance"). |
| Load averages (1, 5, 15 min) and uptime | Verified | |
| CPU frequency per cluster | Limited | Residency-weighted average of the IOReport DVFS states. A frequency table is used only if its entry count uniquely matches the chip's state count, and the value is labelled *estimated*. |
| CPU temperature | Limited | Apple silicon has no single CPU sensor. StatDeck shows the hottest of the SoC die sensors that macOS names (`PMU tdie*`) and says so. |
| CPU power | Limited (estimated) | IOReport "CPU Energy" is published in bursts on this Mac: individual 1–3 s deltas read 0 at light load and overshoot under heavy load. StatDeck averages it over a rolling ~12 s window and labels it *modelled by macOS*. Until any energy has been reported, it is shown as unavailable. |
| Top processes: icon, name, PID, % | Verified (system processes opt-in, limited) | The user's own processes come from `proc_pid_rusage` (CPU, memory footprint, disk, energy). Root and other users' processes (about 200 of 960 on this Mac) are counted by default. Once you include system processes, their CPU and resident memory are read through the setuid-root, Apple-signed `/bin/ps`, at most every 2.5 s and only while a process list is on screen. macOS doesn't expose their footprint, disk or energy this way, and the lists say so. |
| Top apps by network traffic | Verified | Per-process byte counts from the built-in `/usr/bin/nettop` (no privileges needed; it covers every process), turned into rates between samples and grouped by app bundle. Runs only while the Network menu or page is open, costing about 10 ms per sample. |
| Top apps by GPU use | Verified | Each GPU client object under the accelerator records its creating process and `accumulatedGPUTime` (nanoseconds), the source of Activity Monitor's GPU columns. Readable by any user. Deltas become each app's share of GPU time; on this Mac the shares added up to the device utilisation (89% against 90–96%). Read only while the GPU menu or CPU & GPU page is open. |
| Whole-machine vs single-core % | Verified | Setting in CPU & GPU. |
| Frozen / unresponsive apps | Unavailable | macOS has no public API for this. The UI says so. |
| Open Activity Monitor, reveal in Finder | Verified | No process control of any kind is offered. |
| History, hover, keyboard inspection, VoiceOver audio graph | Verified | |

## GPU

| Capability | Status | Notes |
|---|---|---|
| Device, renderer and tiler utilisation | Verified | From IOAccelerator `PerformanceStatistics`. |
| GPU memory in use | Verified | |
| GPU power | Verified (estimated) | IOReport "GPU Energy", modelled by macOS. |
| GPU frequency | Unavailable | No frequency table could be validated for this chip, so the value isn't shown. The code falls back safely. |
| GPU temperature | Unavailable | macOS doesn't name a GPU-specific sensor. Die temperatures are listed under Sensors. |
| Active GPU / multiple GPUs | Verified (single GPU) | Every IOAccelerator is listed; integrated vs discrete is labelled. |
| System-wide frame rate (FPS) | Unavailable | There's no public interface for this. |

## Memory

| Capability | Status | Notes |
|---|---|---|
| App, wired, compressed, cached files, free, active, inactive, purgeable, speculative | Verified | Same definitions as Activity Monitor. |
| Memory pressure and history | Verified | Uses the kernel's `kern.memorystatus_vm_pressure_level`, plus a continuous level that never contradicts it. |
| Swap used and total, page-ins and page-outs, swap-ins and swap-outs | Verified | |
| Compression and decompression rates | Verified | |
| Top processes by memory, configurable count | Limited | Same privilege limit as CPU. |
| Plain-language explanations | Verified | |

## Disks

| Capability | Status | Notes |
|---|---|---|
| Internal, external, removable, network, disk-image, virtual and system volumes | Verified | Uses `getmntinfo(MNT_NOWAIT)` so an unreachable network share never blocks, then Disk Arbitration descriptions. |
| Fusion / RAID | Limited | Listed as volumes. RAID member topology isn't broken down. |
| Total, used, free, *available* and *purgeable* | Verified | Kept separate. Purgeable is labelled *estimated*. |
| Read/write throughput and IOPS per physical disk | Verified | APFS volumes are traced to the physical disk. |
| Top processes by disk activity | Limited | Same privilege limit as CPU. |
| BSD name, file system, mount point, connection, read-only, encrypted | Verified | |
| NVMe SMART health and temperature | Verified | Public `NVMeSMARTLibExternal.h` plug-in (internal SSD: good, 35 °C). USB enclosures usually hide it; the UI says so. |
| ATA SMART | Unavailable | No SATA drive to verify against. |
| Hide and restore disks; keep preferences for disconnected disks | Verified | |
| Reveal, Disk Utility, unmount, eject, mount | Verified | Uses FileManager and Disk Arbitration, with confirmation dialogs. |
| APFS snapshots | Limited | Explained in the UI. Individual snapshots aren't listed. |

## Network

| Capability | Status | Notes |
|---|---|---|
| All interfaces: Ethernet, Wi-Fi, VPN, bridge, bond, virtual | Verified | 64-bit `NET_RT_IFLIST2` counters. |
| Primary / all-physical / specific-interface rate source | Verified | "All physical" leaves out VPN tunnels so traffic isn't counted twice. |
| Rates, totals since boot, resettable session totals | Verified | |
| Units (bits or bytes), decimal or binary, decimals, auto units, visible-peak scaling | Verified | |
| Interface name, BSD name, state, MAC, link speed, IPv4/IPv6, subnet, router, DNS | Verified | SystemConfiguration and `getifaddrs`. Copy actions are included. |
| IPv4/IPv6 filtering; hide and restore interfaces | Verified | |
| Wi-Fi RSSI, noise, SNR, channel, band, width, PHY, transmit rate, security | Verified | CoreWLAN |
| Wi-Fi SSID / BSSID | Permission | macOS only reveals these to apps with Location access. |
| Internet reachability | Verified | Uses NWPathMonitor, which sends no traffic. |
| Latency to configurable targets, including a router-only default | Verified | Unprivileged ICMP (router: 2.5 ms). |
| Public IP | External | Opt-in, and the exact request is disclosed. Verified live against api.ipify.org. |
| Rules: IP changes, interface, Wi-Fi, VPN, connectivity, latency | Verified | |
| Top apps by bandwidth | Unavailable | Needs private NetworkStatistics or root. There's no safe, verified public method. |

## Sensors and fans

| Capability | Status | Notes |
|---|---|---|
| Temperatures with macOS-provided names | Verified | HID sensor hub, via runtime-resolved symbols. Returned 117 readings here. |
| Voltages and currents | Verified | HID power sensors |
| Fan RPM, minimum, maximum, target, mode | Verified | Read-only SMC access. 2 fans on this Mac. |
| Documented SMC power keys (`PSTR`, `PDTR`) and battery thermistors | Verified | Recorded in the compatibility table. |
| Unidentified SMC keys | Limited | Shown only by raw key code, only in Detailed mode, and never given a name. |
| Simple and Detailed modes, favourites, hide/reset, filter, units, decimals, history | Verified | |
| Compatibility table by model and provider | Verified | `SensorCompatibility` |
| Fan control (Automatic / Fixed minimum / Curve) | Helper | Safe control needs a Developer ID–signed helper that authenticates its client. This build is ad-hoc signed, so it can't. The typed request policy (baseline floor, ramp, hysteresis, curve validation) is implemented and unit-tested, but no helper ships and no write path exists. The UI explains this instead of showing a dead slider. |

## Battery and power

| Capability | Status | Notes |
|---|---|---|
| Charge %, state, time remaining or until full | Verified | |
| Health, cycle count, full-charge and design capacity, voltage, amperage, watts | Verified | |
| Battery temperature | Verified | From the SMC and HID battery sensors. |
| Adapter name, watts, negotiated voltage and current | Verified | |
| System power and adapter input power | Verified | |
| Energy by process | Limited | Kernel-billed energy for the user's own processes. |
| Energy mode (Automatic / Low / High Power) | Verified (read) | Changing it isn't possible through a supported API, so StatDeck links to System Settings instead. |
| UPS | Limited | Implemented through IOPowerSources. No UPS attached to verify. |
| Separate menu-bar layouts for charging, discharging and charged | Verified | |
| Battery rules | Verified | |
| Magic Keyboard, Mouse and Trackpad battery | Verified | Opt-in. Read from the I/O Registry: keyboard 48 %, trackpad 65 %. |
| AirPods / Beats left, right and case | Permission | Opt-in, needs Bluetooth access, and reads properties only when the device answers. Not verified (no AirPods connected). |

## Weather

| Capability | Status | Notes |
|---|---|---|
| Credential-free provider (Open-Meteo) | External | Verified live. The free tier is for non-commercial use. |
| Manual place search without Location access | Verified | |
| Current location | Permission | Position rounded to about 1 km. No reverse geocoding. |
| Current conditions, feels-like, high/low, hourly (48 h), 14-day | Verified | |
| Precipitation chance and amount, clouds, humidity, dew point, UV, pressure, visibility, wind and gusts | Verified | |
| Severe-weather alerts | Limited | U.S. only, via the National Weather Service, with attribution. Other regions say that no alert feed is available. |
| WeatherKit | External | Needs a paid developer entitlement, so it isn't used. |
| Units, multiple places, attribution, update time, stale, rate-limit and error states, cache | Verified | |
| Weather rules | Verified | |

## Time, calendar and astronomy

| Capability | Status | Notes |
|---|---|---|
| Token-composed clocks: 12/24 h, seconds, one or two lines, analogue | Verified | Whitelisted tokens only. |
| Multiple menu-bar clocks | Verified | |
| World clocks with labels, sorting, abbreviation, offset, relative difference | Verified | |
| Month, 7-day and 14-day calendar; first weekday; week numbers | Verified | |
| Upcoming events with calendar filtering and a 48-hour window | Permission | Full calendar access, explained before the prompt. |
| Daylight-saving warnings and rules | Verified | |
| Sunrise, sunset, noon, twilights, golden and blue hour, day length | Verified | Checked against NOAA/USNO fixtures. |
| Moonrise, moonset, phase, illumination, age, altitude graph | Verified | |
| Seeing / transparency | Unavailable | No legitimate credential-free provider supplies these. |

## Combined instrument and menu bar

| Capability | Status | Notes |
|---|---|---|
| Separate instruments for each domain, plus Combined | Verified | |
| Independent menu-bar and menu contents for Combined | Verified | |
| Drag-to-reorder instruments, menu sections and Combined elements | Verified | |
| Modes: icon, value, text, stacked, bar, dot, arrows, sparkline, ring, history, analogue | Verified | |
| Always-monochrome template rendering that matches the menu bar; compact or comfortable spacing; graph width and scale | Verified | Meaning comes from shape, position and text, never colour. |
| Fixed width, so the menu bar never jitters | Verified | Width comes from the widest possible value. |
| Per-item update interval | Verified | |
| Global hotkeys | Verified | Carbon hotkeys, no permission needed. |
| Multiple displays | Verified | Uses standard NSStatusItem behaviour. |
| Keyboard and VoiceOver navigation of menus | Verified | Default-action key, labelled controls. |
| Pause monitoring | Verified | |
| Link from every menu to its detail page | Verified | |
| App launchers | Verified | |
| Settings import (previewed), export, reset, restore defaults | Verified | |

## Rules

| Capability | Status | Notes |
|---|---|---|
| All metric categories | Verified | |
| Conditions: above, below, equals, changes to, changes from, changes, becomes unavailable; recovery | Verified | |
| Threshold, duration, hysteresis, cooldown, days, time window, power constraint, severity, sound, enable, test | Verified | |
| Last fired and next eligible; deduplication; global notification budget | Verified | |
| Notification permission asked only after an in-app preview | Verified | |
| Rule-driven fan modes | Helper | Not available; see Sensors and fans. |

## App-level

| Capability | Status | Notes |
|---|---|---|
| History from 10 minutes to 28 days, with retention and clear | Verified | |
| Diagnostics export with redaction | Verified | |
| Launch at login | Verified | SMAppService.mainApp |
| Automatic updates (Sparkle 2) | External | Designed for Sparkle 2 but disabled: no signed feed or EdDSA key. |
| Localisation-ready strings and locale-aware formatting | Limited | `String(localized:)` is used throughout. Only English is shipped. |
