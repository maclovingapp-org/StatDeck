# StatDeck architecture

StatDeck is a native macOS 26 app written in Swift 6 with strict concurrency. It has two modules:

- **`StatDeckCore`** is a local Swift package in `Packages/StatDeckCore`. It contains everything below the user interface: getting metrics, normalising them, aggregating them, storing them, evaluating rules, fetching weather, calculating astronomy, and handling settings. It has no UI and can be tested without an app host. The C target `CStatDeckNative` provides narrow, read-only shims for IOKit interfaces that are awkward to call from Swift.
- **The `StatDeck` app target** contains the SwiftUI views, the AppKit menu-bar integration, and the system services that need an app bundle: notifications, location, EventKit, Bluetooth, login items, hotkeys and Disk Arbitration actions. Code in the app target is isolated to the main actor by default (`SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`).

## How data moves through the app

```
Collectors (actors) ──▶ SamplingCoordinator (actor) ──▶ SampleBatch stream
                                                         ├─▶ LiveData (@MainActor @Observable) ──▶ views, status items
                                                         ├─▶ RuleEngine (evaluated on main) ──▶ NotificationService, rule history
                                                         └─▶ HistoryStore (actor) ──▶ HistoryDatabase (actor, SQLite/WAL)
```

### Collectors

Each collector is an actor that conforms to `MetricCollector`. It owns its counter baselines and returns immutable, `Sendable` snapshots.

- **Fast collectors** run every tick: CPU, GPU, processes, memory, disks, network, Wi-Fi, sensors, power and accessories.
- **Slow collectors** set `isSlow`: disk health, latency, public IP and weather. The coordinator runs them outside the main tick so network or SMART I/O never holds up hardware sampling.
- **Blocking calls** such as `getaddrinfo` and ICMP `poll` run on a GCD utility queue, never on the cooperative thread pool.

Collectors are injected into the coordinator, so the UI never depends on a specific provider.

### SamplingCoordinator

The coordinator is the only scheduler; there are no other timers for sampling. One task sleeps until the next domain is due and can be woken early. `SamplingPlan` holds the scheduling logic as pure, testable code:

- Intervals are aligned to whole seconds, so domains with the same interval are collected in the same tick.
- Domains shown on screen use their "visible" interval; others use the "background" interval.
- In Low Power Mode, background intervals double.
- Domains you have turned off are never scheduled.
- After sleep and wake, or after a pause, every collector resets its baselines, so the first sample after wake doesn't show a spike averaged over the sleep. `RateTracker` also drops any gap longer than 60 s.

Subscribers receive an `AsyncStream` that buffers only the newest batches. This provides back-pressure: a slow consumer never delays collection.

### Measuring rates

- Rates use `CLOCK_UPTIME_RAW` time, which doesn't advance during sleep. Wall-clock time is used only for timestamps.
- Cumulative counters go through `CounterMath`. A 32-bit counter that wraps is treated as a wrap. Any other decrease is treated as a reset: the collector re-baselines and skips that sample.
- Processes that exit and interfaces that disappear are pruned (`retain(only:)`), so the internal tables never grow without limit.

## Providers and hardware safety

| Domain | Interface |
|---|---|
| CPU | `host_processor_info` and `getloadavg`. Core classes come from `hw.perflevelN` and the device tree's `cluster-type`. |
| CPU/GPU frequency and power | IOReport (resolved with `dlsym`) and DVFS tables from `pmgr`. A table is accepted only if it uniquely matches the chip's performance-state count; otherwise the value is reported as unsupported. |
| GPU | IOAccelerator `PerformanceStatistics` |
| Processes | `proc_listallpids` and `proc_pid_rusage` v6. CPU time is converted from Mach ticks with `mach_timebase_info`. |
| Memory | `host_statistics64`, `vm.swapusage` and `kern.memorystatus_vm_pressure_level` |
| Disks | `getmntinfo(MNT_NOWAIT)`, URL resource values (local volumes only), Disk Arbitration and IOBlockStorageDriver statistics. APFS volumes are traced to their physical disk. |
| Disk health | The public `IONVMeSMARTInterface` plug-in |
| Network | `NET_RT_IFLIST2` (64-bit counters), `getifaddrs`, SystemConfiguration, NWPathMonitor and CoreWLAN |
| Latency | Unprivileged `SOCK_DGRAM` ICMP |
| Sensors | HID event sensors (resolved with `dlsym`, macOS-provided names) and **read-only** SMC access. SMC keys are named only if they appear in `SensorCompatibility`. |
| Power | IOPowerSources, the AppleSmartBattery registry entry, and SMC `PSTR`/`PDTR` |
| Accessories | I/O Registry `BatteryPercent` values. IOBluetooth is used only after you opt in. |

Every reading is checked against a physical range. Values outside the range are discarded, never clamped. The HID sensor hub, SMC and IOReport each fail independently and report their status separately. Undocumented interfaces are isolated behind `dlsym`; if a symbol is missing, that capability is reported as unsupported and the app doesn't crash.

## Persistence

**History.** `HistoryDatabase` is an actor wrapping SQLite in WAL mode with synchronous `NORMAL` writes and incremental auto-vacuum. `PRAGMA user_version` records the schema version, and `HistorySchema.migrations` upgrades it; each migration runs in its own transaction and rolls back if it fails.

**Aggregation.** `HistoryStore` keeps two kinds of data:

- a 900-point ring buffer per series (at most 256 series) for the 10-minute view
- three aggregation tiers, each storing average, minimum and maximum per bucket

| Tier | Bucket | Kept for |
|---|---|---|
| Fine | 10 s | 12 h |
| Medium | 2 min | 3 days |
| Coarse | 15 min | 28 days |

**Writes.** Closed buckets are written in a single transaction every 60 s. Pending rows are capped at 40,000; if the cap is reached, the oldest rows are dropped and the drop is counted. Retention runs every hour. A simulated 28-day run of 20 series kept about 111,000 rows in a database of about 10 MB.

**Settings.** `SettingsStore` stores a versioned JSON envelope, written atomically and debounced, with a `.backup` copy. Loading and importing both go through `SettingsCodec.preview`, which validates and migrates the file, repairs it with `sanitize()`, and describes the changes with `SettingsDiff`.

## Rules

`RuleEngine` is a deterministic value type. It supports:

- duration before a rule fires
- hysteresis before it counts as recovered
- a cooldown between notifications
- schedules by weekday and time window, including windows that cross midnight
- power-source constraints
- rules that fire on a change in state, with a debounce and with the first observation used only as a baseline
- optional recovery notifications
- no repeat notification while a rule stays active
- a global limit of six notifications per minute

`RuleContext` resolves each metric into a value in the units shown in the rule editor.

## User interface

**Menu bar.** `StatusBarController` owns one `NSStatusItem` for each enabled instrument, created right to left so the configured order reads left to right. `StatusRenderer` draws each item into an image whose width comes from the widest possible value, so the menu bar never shifts as numbers change. Items redraw only when the rendered content changes. Clicking an item opens a transient `NSPopover` that hosts `InstrumentMenuView`; while it is open, the item's data is sampled at the visible interval.

**Main window.** The main window is drawn directly, without a split view or system toolbar: a fixed sidebar on one window-wide translucent material, beside a rounded card that holds the section and its top bar (Liquid Glass title row, range picker, sensor filter and actions). Colours and type are the system's. Each detail section builds on `DetailScroll`, which sets `scrollEdgeEffectStyle(.soft)`.

**Liquid Glass.** Glass is used only on navigation, controls, popover footers (`GlassEffectContainer`), onboarding navigation (`glassEffectID` morphing), and the chart inspector overlay. Charts and data sit on stable `instrumentSurface()` panels, never on glass.

**Charts.** `TimeSeriesChart` draws on a SwiftUI `Canvas`:

- Data is downsampled with min/max buckets.
- Lines break at gaps rather than joining across them.
- Hover inspection can be shared across charts, so the Overview timeline stays in sync.
- The arrow keys move the inspection point.
- An `AXChartDescriptor` and a text summary describe each chart to VoiceOver.

**Updates and redraws.** `LiveData` is `@Observable` with one property per domain, so a view redraws only when the domains it reads change.

## Concurrency and lifecycle

- Mutable state lives in actors or on the main actor. Snapshots are `Sendable` value types.
- `NativeHandle` owns C handles (SMC, HID, IOReport) and releases each exactly once.
- On quit, the app delegate uses `terminateLater` to stop the coordinator, flush open history buckets and save settings before exiting.
- Sleep, wake, volume mount and unmount, Low Power Mode and accessibility-option notifications are routed to the model and status bar.
