# StatDeck permissions

StatDeck requests **nothing at launch**. Each permission is requested only when you turn on the feature that needs it, and never several in a row. The Permissions & Privacy section shows the status of each one and has recovery steps.

| Permission | Requested when | Used for | Works without it |
|---|---|---|---|
| Notifications | You enable a rule or turn notifications on. An in-app preview appears first. | Rule alerts only | Rules still run and are logged in rule history. |
| Location Services | You turn on "weather for my current location" or ask to see the Wi-Fi network name | Local weather; macOS only reveals SSID and BSSID to apps that have location access | Places you search for, world clocks and astronomy |
| Calendars (full access) | You turn on Upcoming events. StatDeck explains beforehand that macOS has no read-only option. | Reading upcoming events to display them | The calendar grid, world clocks and astronomy |
| Bluetooth | You turn on AirPods/Beats battery monitoring | Battery levels of Bluetooth headphones | Magic Keyboard, Mouse and Trackpad battery levels, read from the I/O Registry |
| System processes (not a macOS permission) | You choose Include System Processes in Permissions & Privacy | CPU and resident memory of root and other users' processes in Top processes lists, read by running the Apple-signed `/bin/ps` with fixed arguments. No password, helper or entitlement; StatDeck gains no privileges. | Lists show your own processes, and the rest are counted |
| Login Item | You turn on "Open at login" | Starting StatDeck when you log in | Everything; you just open StatDeck yourself |
| Privileged helper | Never in this build | Fan control | All monitoring, including fan speeds |

## Access StatDeck never requests

StatDeck never asks for Accessibility, Screen Recording, Microphone, Camera, Contacts, Automation, Input Monitoring or Full Disk Access.

- Global shortcuts use the Carbon hotkey API, which doesn't need Accessibility or Input Monitoring.
- Per-process statistics come from `proc_pid_rusage`. This only covers processes you own, and StatDeck says so in the interface.

## Why there is no fan control

Changing fan speed requires writing to the SMC, which only a root process can do. Doing that safely needs a privileged helper that checks the identity of the app talking to it on every connection.

This build is signed locally (ad hoc), so the helper would have no Team ID or Developer ID to check against. It therefore can't verify its client, and StatDeck does not ship a helper at all.

The request format and safety policy are implemented and unit-tested in `FanControlPolicy`:

- typed operations only
- speeds are never set below Apple's automatic baseline
- curve validation
- ramping and hysteresis
- automatic control restored under emergency temperatures

A Developer ID–signed build could add the helper without changing the app's design.

## System Settings locations (macOS 26)

| Permission | Where to find it |
|---|---|
| Notifications | System Settings › Notifications › StatDeck |
| Location | System Settings › Privacy & Security › Location Services |
| Calendars | System Settings › Privacy & Security › Calendars |
| Bluetooth | System Settings › Privacy & Security › Bluetooth |
| Login items | System Settings › General › Login Items & Extensions |
