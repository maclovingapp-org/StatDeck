# Diagnostics export

About & Diagnostics › Diagnostics builds a plain-text report on your Mac. You can read it in the app and choose to save or copy it. StatDeck never sends it anywhere.

## What the report contains

- StatDeck version and build, and when the report was generated
- Mac model, macOS version, chip and core clusters, and whether this model is in the verified sensor table
- Each collector's on/off state and sampling interval
- Status and reading count for each sensor provider (HID sensor hub, SMC, IOReport), and the number of fans
- Active network interfaces, with their kind and whether each is primary
- Volumes: file system, kind, capacity and free space
- How many processes can be measured and how many can't
- History database size, row count and dropped rows
- The status of each permission
- Rule and weather summaries
- StatDeck's own CPU, memory and wake-ups

## Redaction

Redaction is on by default. It replaces the following with `‹redacted›`:

- IPv4, IPv6 and MAC addresses anywhere in the report, including compressed IPv6 forms such as `fe80::1%en0`
- the router and DNS servers
- the Wi-Fi SSID
- process names
- names of volumes other than the startup disk and system volumes
- names of weather places

Turning redaction off includes these values. The report says clearly which mode was used.

## Logs

StatDeck logs through unified logging under the subsystem `app.statdeck.StatDeck`. The categories are:

- `sampling`
- `collectors`
- `persistence`
- `rules`
- `weather`
- `settings`
- `app`

Values are marked `.private` unless they are non-identifying, such as error codes or durations.

To read the logs, run:

```bash
log show --predicate 'subsystem == "app.statdeck.StatDeck"' --last 1h
```

You can also filter Console by the subsystem name.
