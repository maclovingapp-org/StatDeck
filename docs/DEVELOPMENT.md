# Working on StatDeck

## Requirements

- An Apple silicon Mac running macOS 26.0 or later.
- Xcode 26 or later. This project was built and tested with Xcode 27.0 on macOS 27.0.
- Optional: [XcodeGen](https://github.com/yonaskolb/XcodeGen). If it's installed, it regenerates `StatDeck.xcodeproj` from `project.yml`. The generated project is also included in the repository, so XcodeGen isn't required.

## Build and run

```bash
scripts/build_and_run.sh
```

This builds a Release copy, puts a signed `dist/StatDeck.app` together and checks it. It then installs it as `/Applications/StatDeck.app`, replacing the previous build, and opens the installed copy with `open -n`.

Options:

- `--verify` runs the unit tests first.
- `--ui-tests` also runs the XCUITest suite. Use it together with `--verify`.
- `--no-launch` builds, checks and installs the app without opening it.
- `--no-install` leaves `/Applications` alone and opens `dist/StatDeck.app` instead.
- `--debug` builds the Debug configuration instead of Release.

### Signing

To sign with your own Apple Development certificate, copy `Config/Signing.local.xcconfig.example` to `Config/Signing.local.xcconfig` and set your team ID (YOURTEAMID). That file is git-ignored; without it, builds are signed ad hoc. A stable signature matters because macOS ties permission grants to it. Calendars, Location and the UI-test runner's automation approval then survive rebuilds, instead of being asked for again after every build. The app and the test runner both use it, and `scripts/verify_bundle.sh` checks that the configured team actually signed the build.

## Tests

| Command | What it runs |
|---|---|
| `scripts/test.sh` | 381 deterministic unit tests (Swift Testing, no network) |
| `scripts/test.sh --live` | Also runs collectors against this Mac's real hardware, including a per-collector cost benchmark |
| `scripts/test.sh --ui` | Also runs the UI tests, which briefly take control of the keyboard and pointer |

## Local release

```bash
scripts/release_local.sh patch --notes "What changed"
```

This does the following:

1. Bumps the version in `Config/Version.xcconfig` and increases the build number.
2. Adds an entry to `CHANGELOG.md`.
3. Runs the tests, builds, and checks that the versions match.
4. Zips the app into `dist/releases/`.

It never uploads, publishes or notarizes anything. See `RELEASE.md`.

## Repository layout

| Path | Contents |
|---|---|
| `StatDeck/App` | App entry point, app delegate, root model and navigation |
| `StatDeck/MenuBar` | Status items, the fixed-width renderer and the instrument menus |
| `StatDeck/Views` | Detail sections, onboarding, components and Canvas charts |
| `StatDeck/Services` | Notifications, location, calendar, Bluetooth, login item, hotkeys and disk actions |
| `StatDeck/Stores` | Live data store, health narrative and change feed |
| `Packages/StatDeckCore` | Collectors, sampling coordinator, SQLite history, rules, settings, weather, astronomy and C shims, plus the unit tests |
| `Tests/StatDeckUITests` | UI tests |
| `scripts/` | Build, verify, test and release scripts |

## Documentation

- [ARCHITECTURE.md](../ARCHITECTURE.md): how StatDeck is built
- [CAPABILITY_MATRIX.md](../CAPABILITY_MATRIX.md): what works on this Mac and what doesn't, with reasons
- [PRIVACY.md](../PRIVACY.md): what data StatDeck uses
- [PERMISSIONS.md](../PERMISSIONS.md): which permissions it can ask for, and when
- RELEASE.md: versioning and local releases
- [DIAGNOSTICS.md](../DIAGNOSTICS.md): the diagnostics export
- [PERFORMANCE.md](../PERFORMANCE.md): how much CPU and memory StatDeck itself uses
- [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md): data sources and attributions

## Data locations

| Data | Location |
|---|---|
| Settings | `~/Library/Application Support/StatDeck/Settings.json`, plus a `.backup` copy |
| History | `~/Library/Application Support/StatDeck/History/history.sqlite`, excluded from Time Machine |
| Weather cache | `~/Library/Caches/app.statdeck.StatDeck/Weather/` |

To keep test and QA runs separate from these, pass `-StatDeckDataDirectory <path>`.
