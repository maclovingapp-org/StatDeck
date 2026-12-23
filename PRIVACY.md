# StatDeck privacy

StatDeck has no accounts, advertising, analytics, tracking, telemetry or cloud sync. Everything it measures is stored only on your Mac.

## What stays on your Mac

StatDeck keeps these files locally:

- **Settings.** Stored as JSON, with a backup copy of the last good version.
- **Metric history.** Averaged into time buckets in a SQLite database that is excluded from Time Machine. Retention is 12 hours at 10-second resolution, 3 days at 2-minute resolution and 28 days at 15-minute resolution. Per-process data is never saved to history.
- **Rule history.** The last 500 events.
- **Weather cache.** The last forecast for each place you added.

StatDeck treats the following as private: network addresses, Wi-Fi network names, process names, places, calendar event titles and device names. They are never logged in plain text. Unified logging uses privacy annotations.

## Network requests

StatDeck only contacts the network for features you turn on:

| Feature | Destination | What is sent |
|---|---|---|
| Weather | `api.open-meteo.com` | The latitude and longitude of each place you add. For your current location, the position is rounded to about 1 km. |
| Place search | `geocoding-api.open-meteo.com` | The text you type |
| U.S. weather alerts | `api.weather.gov` | The coordinates of U.S. places |
| Public IP lookup | `api.ipify.org`, `api6.ipify.org` | A plain HTTPS request. The service sees your public IP, as any server would. |
| Latency | Hosts you add | ICMP echo packets. The default target is your own router. |

StatDeck also checks macloving.app for updates (Sparkle, through MaclovingKit). The request carries only what Sparkle sends: the app version and macOS version. StatDeck makes no other network requests.

## Diagnostics

About & Diagnostics can generate a plain-text report. Private values are redacted by default, and you choose whether to save or copy the report. It is never sent automatically.

## Deleting your data

General › History and data has separate controls to:

- clear metric history
- clear cached weather
- clear rule history
- reset all StatDeck data

To remove everything by hand, quit StatDeck and delete the folders listed in README.md.
