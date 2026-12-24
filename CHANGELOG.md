# StatDeck changelog

## 1.3.2 — 2026-12-24

- One slow system check no longer holds up all the other readings.
- A disk that reports an impossible size can no longer crash StatDeck.
- History frees up space, and recovers after a damaged file or a full disk.
- Network readings use a little less processor time.

## 1.3.1 — 2026-11-25

- Smoother, more natural animations across the app, including gauges, charts and the calendar.
- The controls in the top bar now change shape smoothly instead of popping in and out.
- Hovering over a chart is quicker and follows the pointer more closely.
- Reduce Motion now swaps movement for gentle fades, and Increase Contrast makes hover highlights easier to see.

## 1.3.0 — 2026-11-21

- Settings now open in their own window, with a sidebar of categories and a search field.
- The main window's sidebar now lists only your monitors, with Rules and Settings at the bottom.
- The menu-bar editor shows an instrument's options in a panel beside the list.
- The About window now shows the Macloving logo.

## 1.2.1 — 2026-11-08

- When StatDeck opens at login, it now starts in the menu bar without opening its window.
- A new, shorter welcome for first-time setup. You can reopen it any time from Help.

## 1.2.0 — 2026-11-07

- A new look for the main window: a translucent frame with one rounded panel and Liquid Glass controls.
- The window now uses your Mac's accent color and system colors, with simpler, more consistent text.
- The sidebar is always visible, with cleaner icons.
- The history range, sensor filter and pause button now sit in a bar at the top of each page.

## 1.1.2 — 2026-11-06

- Removed the extra space beside the date in the menu bar.

## 1.1.1 — 2026-11-04

- Now built for Apple silicon Macs.
- A new app icon, with light, dark and tinted versions that follow your Mac's appearance settings.

## 1.1.0 — 2026-11-02

- A new app icon, with light, dark and tinted versions that follow your Mac's appearance settings.

## 1.0.1 — 2026-11-02

- First public release of StatDeck: menu-bar instruments for CPU, GPU, memory, disks, network, sensors, power, weather and time.
- A control-room window with an Overview in plain words, a shared timeline, history for up to 28 days, and rules that notify you.
- Lists the apps using the most CPU, GPU, memory and bandwidth.
- A new About window with links to the Macloving website, support and privacy policy.
- Automatic updates from macloving.app, with an optional beta channel.

## 1.0.0 — 2026-11-02

First release.

- Available from macloving.app, with automatic updates and an optional beta channel (Updates page and the StatDeck menu), plus Help → Report a Problem.

- Monochrome menu-bar instruments for CPU, GPU, memory, disks, network, sensors, power, weather and time, plus a Combined instrument, each with fixed-width rendering in icon, value, text, stacked, bar, dot, arrow, sparkline, ring, history and analogue modes.
- The Memory instrument's ring, bar, dot and graph show memory pressure; its text shows memory used. Values use the system font with tabular figures.
- Time & Calendar instrument: show the time, the calendar or both, with the date as a small calendar page or as text. Its menu has a live clock, a browsable month calendar with event dots and month jumping, and an agenda for the picked day with daylight and moon phase.
- CPU Bars mode can draw one bar per core cluster or one narrow bar per core.
- Control-room window with Overview narrative, synchronised timeline and detail sections.
- Sidebar icons in coloured rounded squares, in the style of System Settings.
- Menus open StatDeck from a small icon in their header and no longer show a footer. Sections with nothing to show (events without Calendar access, world clocks you haven't added, sun without a place) stay out of the menu. Sun and Moon are off by default.
- Optional system processes: include root and other users' processes in Top processes lists, read through macOS's own `/bin/ps` without any password or helper.
- Calendar events appear once Calendar access is granted.
- Network menu and page list the apps using the most bandwidth, with helpers counted toward their app, read from macOS's `nettop` only while shown.
- GPU menu and the CPU & GPU page list the apps using the GPU most, from the per-process GPU time macOS records in the I/O Registry.
- Real measurements from host statistics, IOKit, the SMC (read-only), the HID sensor hub, IOReport, NVMe SMART, IOPowerSources, SystemConfiguration and CoreWLAN; unsupported values are labelled, never guessed.
- Local SQLite history with 10-minute to 28-day ranges and a documented retention policy.
- Typed rules engine with duration, hysteresis, cooldown, schedules, recovery notifications and storm protection.
- Credential-free weather (Open-Meteo, NWS alerts for the U.S.), local astronomy, world clocks and calendar.
- Permissions requested only for features you turn on; privacy-redacted diagnostics.
