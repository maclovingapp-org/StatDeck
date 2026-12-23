<p align="center">
  <a href="https://macloving.app/apps/statdeck"><img src="docs/icon.png" width="128" height="128" alt="StatDeck app icon"></a>
</p>

<h1 align="center">StatDeck for Mac</h1>

<p align="center"><strong>Your Mac's vital signs in the menu bar, with a control room behind them.</strong></p>

<p align="center">
  <img alt="macOS: 26+" src="https://img.shields.io/badge/macOS-26%2B-1f6feb">
  <img alt="Mac: Apple silicon" src="https://img.shields.io/badge/Mac-Apple%20silicon-444">
  <img alt="License: GPL-3.0" src="https://img.shields.io/badge/License-GPL--3.0-2ea043">
  <img alt="Price: Free" src="https://img.shields.io/badge/Price-Free-8957e5">
</p>

<p align="center">
  <a href="https://macloving.app/download/statdeck"><strong>Download</strong></a> ·
  <a href="https://macloving.app/apps/statdeck">Website</a> ·
  <a href="#features">Features</a> ·
  <a href="#questions">Questions</a> ·
  <a href="https://macloving.app/support">Support</a>
</p>

See what your Mac is doing at a glance, find out what's slowing it down, and hear about it when something stays too hot or too full.

<!-- screenshot: docs/screenshot-light.png and docs/screenshot-dark.png go here once they exist -->

## What it does

StatDeck is a system monitor made of small, monochrome instruments that sit in your menu bar, with a full window behind them for when you want to dig in.

It's for people who like to know why the fans just spun up. Every reading comes from a real system interface, and anything your Mac can't report is labelled as unavailable rather than guessed.

Use it to:

- Spot a runaway app before everything feels slow
- Work out what happened earlier, after your battery dropped or your Mac got hot
- Keep an eye on a filling disk without remembering to look

## Features

- **Menu bar instruments:** CPU, GPU, memory, disks, network, sensors, power, weather and time, in eleven display styles.
- **Top apps:** Lists what's using the most CPU, GPU, memory and bandwidth, with helpers counted toward their app.
- **Overview in plain words:** Describes what your Mac is doing, above a shared timeline and a page for each part of it.
- **History:** Keeps 10-second detail for 12 hours and 15-minute detail for 28 days.
- **Rules:** Alert only when a condition lasts, with hysteresis, cooldowns and schedules.
- **Sensors and health:** Temperatures, fan speeds, power draw, battery and NVMe health, all read-only.
- **Network detail:** Live rates, Wi-Fi details and ping times to your router or any host you add.
- **Time and weather:** A clock, a month calendar with your events, world clocks and a forecast with no account.

## Install

1. [Download StatDeck](https://macloving.app/download/statdeck) from macloving.app.
2. Open the disk image and drag StatDeck to Applications.
3. Open it. StatDeck checks macloving.app for updates and installs them when you agree.

The download is signed and notarized by Apple. It's free, with no Macloving account.

## Requirements

- macOS 26 or later
- A Mac with Apple silicon

### Permissions

| Permission | Why |
| --- | --- |
| Notifications | Only when you turn on a rule or notifications, so it can alert you. |
| Location | Only if you turn on weather for your current location or ask to see the Wi-Fi network name. |
| Calendars | Only if you turn on upcoming events. macOS offers only full access, but StatDeck just reads events to show them. |
| Bluetooth | Only if you turn on battery levels for AirPods and other Bluetooth headphones. |

## Privacy

- **Network:** Checks macloving.app for updates and pings your own router to measure latency. Only if you turn them on: weather and place search (Open-Meteo), U.S. alerts (weather.gov), public IP lookup (ipify) and pings to hosts you add.
- **Your data:** Measurements, history, places and settings stay on your Mac, and per-app figures are never saved to history. Diagnostics reports hide private details by default and are never sent automatically. Current location is rounded to about 1 km before it goes to the weather service.

Read the full [privacy policy](https://macloving.app/privacy).

## Questions

### Can it control my fans?

No. StatDeck reads fan speeds but never changes them, and it installs no helper.

### Can I quit an app from StatDeck?

No. It can open Activity Monitor or reveal an app in Finder, but it doesn't control processes.

### Why are some processes missing from the lists?

macOS lets StatDeck measure only your own processes directly. Turn on Include System Processes to add the rest, with no password needed.

## Build from source

You need Xcode 27 or later.

```bash
git clone https://github.com/maclovingapp-org/StatDeck.git
cd StatDeck
open StatDeck.xcodeproj
```

Pick the **StatDeck** scheme, choose your own team under Signing & Capabilities, and press Run.

[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) explains how the code is laid out and tested.

## Help and contributing

- Found a bug or have an idea? [Open an issue](https://github.com/maclovingapp-org/StatDeck/issues).
- Want to send a change? Read [CONTRIBUTING.md](CONTRIBUTING.md) first.
- Found a security problem? Please report it privately. [SECURITY.md](SECURITY.md) explains how.

## More free Mac apps from Macloving

- [BrowserPick](https://github.com/maclovingapp-org/BrowserPick): The right browser for every link.
- [Clonewell](https://github.com/maclovingapp-org/Clonewell): Keeps a complete, verified copy of your Mac on another disk, up to date on a schedule and simple to restore.
- [Crossmount](https://github.com/maclovingapp-org/Crossmount): Read and write Windows and Linux disks on your Mac, right in Finder.
- [Edgehop](https://github.com/maclovingapp-org/Edgehop): Use one keyboard and mouse for your Mac and the PC beside it, moving the pointer across the shared screen edge.

See [all apps](https://macloving.app/apps).

## License

StatDeck is released under the [GPL-3.0 license](LICENSE). Third-party parts keep their own licenses.

The Macloving and StatDeck names, logos and icons are not covered by that license. Please use your own if you publish a changed version.

© 2026 Macloving, a Space Cherries LLC product.
