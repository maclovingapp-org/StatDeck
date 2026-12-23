# StatDeck performance

## How these numbers were measured

All figures come from the Release build (`dist/StatDeck.app`, signed ad hoc) on a MacBook Pro `Mac17,8` (M5 Pro, 48 GB) running macOS 27.0.

**CPU, wake-ups and memory** were measured from outside the app with `scripts/measure_performance.swift`. The script reads `proc_pid_rusage` for StatDeck's process ID and reports:

- CPU time as a percentage of one core
- package-idle plus interrupt wake-ups per second
- `ri_phys_footprint`, the memory figure Activity Monitor shows

The CPU numbers were cross-checked with `ps` cumulative CPU time (1.31% against 1.38%).

**Per-collector cost** comes from `CollectorCostTests`, run with `STATDECK_LIVE_TESTS=1 swift test -c release`. It includes user and system CPU time.

**Launch time** is logged by the app ("Launch to first sample") and measured from the kernel's process start time.

The Mac was running heavy unrelated work during every measurement: other projects' compilers and image encoders used 230–930% CPU in total. Under that contention the per-process figures are pessimistic.

## Results

| Measurement | Result | Target |
|---|---|---|
| Idle CPU, **Balanced** preset, window closed (October 2026 pass, 10-minute side-by-side run) | **0.79%** of one core (previous build: 1.48% at the same time) | about 1% or less |
| Idle CPU, **Balanced** preset, window closed, 30-minute soak (first optimised build) | 1.58% of one core, with the Mac at about 990% total CPU from other work | about 1% or less |
| Idle CPU, **Essential** preset (single Combined instrument), 5 min | **0.90%** of one core | about 1% or less |
| Idle CPU, first build, 30-minute soak | 4.05% | — (led to the optimisations below) |
| Wake-ups, Balanced / Essential | 4.6 / 2.2 per second | — |
| Memory footprint, window closed, 30 minutes | 75.2 MB rising to 78.1 MB (max 78.6 MB), flat after the first 4 minutes | under 120 MB |
| Control-room window open on the Overview (Detailed preset) | about 4.4% CPU. Footprint about 186–196 MB, of which about 90 MB is GPU compositing memory owned by the window on this 4K display; it is released when the window closes. | — |
| Growth over 30 minutes | none after the fixed-size live buffers (900 points per series) fill | no persistent growth |
| Launch to first sample | 975–1,043 ms | — |
| Menu opening latency (Release build, 14 opens across 7 instruments) | 33–66 ms (median about 43 ms) | feels immediate |
| History database after 28 days × 20 series (simulated) | about 10 MB, 111,000 rows (limit 183,000) | bounded |

Before the October 2026 pass, the Balanced figure was above the ~1% target; it is now 0.79%. Each measurement ran alongside heavy unrelated work on the same Mac: compilers and image encoders from other projects used 230–990% CPU in total. That inflates per-process CPU time (smaller caches, lower clocks), but not by enough to explain the whole gap.

What's left is mainly Core Animation committing the menu-bar images for four live instruments every 3 seconds. The Essential preset, which draws one Combined item, stays under 1%.

The two changes made after the final soak (menu-bar items always monochrome, and the Overview headline no longer re-laying out the window every tick) don't add any per-tick work.

## October 2026 performance pass: before and after

Measured side by side: the previous release (commit `bad0203`) and the optimised build ran at the same time on the same Mac, so both saw the same background load. The Mac was running unrelated work throughout, at a load average of about 8.

Both copies used the Balanced layout with no Dock icon, and each had its window opened and then closed. Measured over 10 minutes with `scripts/measure_performance.swift`:

| Measurement | Before | After | Change |
|---|---|---|---|
| Idle CPU (one core) | 1.48% | 0.79% | −47% |
| Wake-ups per second | 4.6 | 3.5 | −24% |
| Memory footprint | 70 MB | 62 MB, flat | −11% |
| Release executable | 12.9 MB | 5.2 MB | −60% (symbols stripped; they stay in the dSYM) |

Where the gains come from:

- **SMC reads:** one kernel call per key instead of two; fan limits are read once.
- **HID sensors:** names are fetched once. In the background, only the sensors something uses are read (die, battery, favourites and rule targets).
- **Battery:** only the needed registry keys are read, not the whole property dictionary.
- **IOReport:** state names are cached.
- **Disks:** macOS's own volumes are skipped in the volume scan.
- **Wake-ups:** slower collectors land on the fastest collector's schedule, so they share its wake-ups.

With the window open, charts no longer rescan every series for every plotted point, and they skip redraws when their data hasn't changed.

A closed main window used to keep its whole view tree. The content is now released on close, worth about 6 MB. Most of the remaining footprint after a window has been shown is frameworks that stay loaded.

## Per-collector cost

Release build; CPU time per sample.

| Collector | Before | After | Change |
|---|---|---|---|
| IOReport energy and frequency | 9.3 ms | about 5 ms, now sampled every 10 s in the background (every 2 s while visible) | Subscription filtered from about 380 channels to 23. The remaining cost is the kernel sampling itself. |
| HID sensors | 5.7 ms | 2.25 ms | Voltage and current rails (about 140 IPC calls) are now read only while the detailed Sensors view is open. |
| Processes | 3.4 ms | 0 ms in the background | Only sampled while a process list is on screen. |
| Network | 1.5 ms | 0.95 ms | The SystemConfiguration session and address list are cached for 10 s. |
| GPU | 0.93 ms | 0.05 ms | Reads only the needed registry properties. |
| Power | 0.67 ms | 0.30 ms | Energy-mode preference is cached for 60 s. |
| CPU, memory, disks | ≤ 0.05 ms | — | — |

## Where the remaining CPU goes

With the collectors down to about 0.15% of a core, most of what remains is Core Animation committing new status-item images, about 0.7%.

Two changes reduce this:

- Status items now redraw only when something visible changes. Fractions in the redraw check are rounded to what an 18 pt glyph can actually show.
- Length, tooltip and accessibility attributes are set only when their values change.

The Balanced preset samples CPU, memory and network every 3 s in the background and every 1 s while a menu or page is open.

**Choices that lower cost further:**

- The Essential preset uses a single Combined instrument sampled every 5 s.
- Monochrome display modes cost less than sparklines.
- Low Power Mode doubles background intervals automatically.

## Reproducing

```bash
scripts/build_and_run.sh --no-launch
open -n dist/StatDeck.app --args -StatDeckDataDirectory /tmp/sd-perf -StatDeckPreset balanced -StatDeckStartHidden YES
swiftc -O scripts/measure_performance.swift -o /tmp/measure && /tmp/measure $(pgrep -f dist/StatDeck.app/Contents/MacOS/StatDeck) 1800 60
```
