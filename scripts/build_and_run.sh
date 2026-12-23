#!/bin/bash
# Build StatDeck, stage a real foreground .app bundle in dist/, verify it, install it in
# /Applications, and launch the installed copy.
#
#   scripts/build_and_run.sh              Release build → dist/StatDeck.app → /Applications → launch
#   scripts/build_and_run.sh --verify     also run unit tests and structural checks first
#   scripts/build_and_run.sh --ui-tests   with --verify, also run the UI test suite
#   scripts/build_and_run.sh --no-launch  build, verify and install, but don't launch
#   scripts/build_and_run.sh --no-install leave /Applications alone; launch dist/StatDeck.app
#   scripts/build_and_run.sh --debug      Debug configuration instead of Release
#
# Signing: Config/Signing.local.xcconfig (git-ignored) selects your development certificate;
# without it builds are signed ad hoc. Both use the hardened runtime. Nothing here uploads,
# notarizes, or changes Gatekeeper or system configuration. Exits nonzero on any failure.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
VERIFY=0; LAUNCH=1; INSTALL=1; UI_TESTS=0; CONFIG=Release
for arg in "$@"; do
  case "$arg" in
    --verify) VERIFY=1 ;;
    --ui-tests) UI_TESTS=1 ;;
    --no-launch) LAUNCH=0 ;;
    --no-install) INSTALL=0 ;;
    --debug) CONFIG=Debug ;;
    -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
    *) echo "usage: $0 [--verify] [--ui-tests] [--no-launch] [--no-install] [--debug]" >&2; exit 2 ;;
  esac
done

fail() { echo "error: $*" >&2; exit 1; }
step() { echo "==> $*"; }

# 1. Toolchain.
[[ "$(uname -m)" == "arm64" ]] || fail "StatDeck is built and tested for Apple silicon (arm64)."
OS_MAJOR="$(sw_vers -productVersion | cut -d. -f1)"
[[ "$OS_MAJOR" -ge 26 ]] || fail "StatDeck requires macOS 26 or later (found $(sw_vers -productVersion))."
XCODE_VERSION="$(xcodebuild -version 2>/dev/null | awk 'NR==1 {print $2}')" || fail "Xcode is not installed or xcode-select points elsewhere."
[[ "${XCODE_VERSION%%.*}" -ge 26 ]] || fail "Xcode 26 or later is required (found ${XCODE_VERSION:-none})."
step "macOS $(sw_vers -productVersion), Xcode $XCODE_VERSION, SDK $(xcrun --sdk macosx --show-sdk-version)"

# 2. Project generation (the generated project is also checked in; regenerate when possible).
if command -v xcodegen >/dev/null 2>&1; then
  step "Generating StatDeck.xcodeproj from project.yml"
  xcodegen generate --quiet || fail "xcodegen failed"
fi
[[ -d StatDeck.xcodeproj ]] || fail "StatDeck.xcodeproj is missing and xcodegen is not installed."

# 3. Version sanity (single source of truth: Config/Version.xcconfig).
MARKETING="$(awk -F' = ' '/^MARKETING_VERSION/ {print $2}' Config/Version.xcconfig)"
BUILD="$(awk -F' = ' '/^CURRENT_PROJECT_VERSION/ {print $2}' Config/Version.xcconfig)"
[[ "$MARKETING" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "MARKETING_VERSION '$MARKETING' is not MAJOR.MINOR.PATCH"
[[ "$BUILD" =~ ^[1-9][0-9]*$ ]] || fail "CURRENT_PROJECT_VERSION '$BUILD' is not a positive integer"
step "Version $MARKETING ($BUILD)"

# 4. Tests.
if [[ $VERIFY == 1 ]]; then
  if [[ $UI_TESTS == 1 ]]; then scripts/test.sh --ui || fail "Tests failed."; else scripts/test.sh || fail "Tests failed."; fi
fi

# 5. Stop a running local copy safely (ask it to quit so it flushes history, then wait).
APP="$ROOT/dist/StatDeck.app"
if pgrep -f "StatDeck.app/Contents/MacOS/StatDeck" >/dev/null 2>&1; then
  step "Quitting the running copy of StatDeck"
  osascript -e 'tell application id "com.macloving.statdeck" to quit' >/dev/null 2>&1 || true
  for _ in $(seq 1 40); do pgrep -f "StatDeck.app/Contents/MacOS/StatDeck" >/dev/null || break; sleep 0.25; done
  pkill -f "StatDeck.app/Contents/MacOS/StatDeck" 2>/dev/null || true
fi

# 6. Build.
DERIVED="$ROOT/build/DerivedData"
LOG="$ROOT/build/build-$CONFIG.log"
mkdir -p "$ROOT/build"
step "Building StatDeck ($CONFIG)"
if ! xcodebuild -project StatDeck.xcodeproj -scheme StatDeck -configuration "$CONFIG" -derivedDataPath "$DERIVED" \
     -destination 'platform=macOS,arch=arm64' build >"$LOG" 2>&1; then
  grep -E "error:|BUILD FAILED" "$LOG" | head -30 >&2
  fail "Build failed. Full log: $LOG"
fi
WARNINGS="$(grep -cE "\.swift:[0-9]+:[0-9]+: warning:" "$LOG" || true)"
step "Build succeeded ($WARNINGS compiler warnings; log: $LOG)"

# 7. Stage a real .app bundle.
BUILT="$DERIVED/Build/Products/$CONFIG/StatDeck.app"
[[ -d "$BUILT" ]] || fail "Build product missing at $BUILT"
rm -rf "$APP"
mkdir -p "$ROOT/dist"
/usr/bin/ditto "$BUILT" "$APP"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
"$LSREGISTER" -f "$APP" >/dev/null 2>&1 || true

# 8. Structural and signature checks.
scripts/verify_bundle.sh "$APP" || fail "Bundle verification failed."

# 9. Install in /Applications, replacing the previous copy, and make it the one macOS knows.
TARGET="$APP"
if [[ $INSTALL == 1 ]]; then
  INSTALLED=/Applications/StatDeck.app
  step "Installing in $INSTALLED"
  [[ -w /Applications ]] || fail "/Applications is not writable by $(whoami); use --no-install or install it yourself."
  rm -rf "$INSTALLED.new"
  /usr/bin/ditto "$APP" "$INSTALLED.new"
  rm -rf "$INSTALLED"
  mv "$INSTALLED.new" "$INSTALLED"
  /usr/bin/codesign --verify --deep --strict "$INSTALLED" || fail "installed copy does not verify"
  "$LSREGISTER" -u "$APP" >/dev/null 2>&1 || true
  "$LSREGISTER" -f "$INSTALLED" >/dev/null 2>&1 || true
  TARGET="$INSTALLED"
fi

# 10. Launch as a foreground app (never the raw executable).
if [[ $LAUNCH == 1 ]]; then
  step "Launching"
  /usr/bin/open -n "$TARGET"
fi
echo ""
echo "StatDeck.app: $TARGET"
