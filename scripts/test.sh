#!/bin/bash
# Runs StatDeck's automated tests.
#   scripts/test.sh          unit tests (StatDeckCore, deterministic fixtures, no network)
#   scripts/test.sh --live   also run collector tests against this Mac's hardware
#   scripts/test.sh --ui     also run the XCUITest suite (drives the app's UI)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LIVE=0; UI=0
for arg in "$@"; do
  case "$arg" in
    --live) LIVE=1 ;;
    --ui) UI=1 ;;
    *) echo "usage: $0 [--live] [--ui]" >&2; exit 2 ;;
  esac
done
mkdir -p "$ROOT/build"
echo "==> Unit tests (StatDeckCore)"
cd "$ROOT/Packages/StatDeckCore"
if [[ $LIVE == 1 ]]; then export STATDECK_LIVE_TESTS=1; fi
swift test --scratch-path "$ROOT/build/core-tests" 2>&1 | tee "$ROOT/build/unit-tests.log" | grep -E "Test run|✘|error:" || true
grep -q "Test run with .* passed" "$ROOT/build/unit-tests.log" || { echo "Unit tests failed; see build/unit-tests.log" >&2; exit 1; }

if [[ $UI == 1 ]]; then
  echo "==> UI tests (StatDeckUITests)"
  cd "$ROOT"
  if ! xcodebuild -project StatDeck.xcodeproj -scheme StatDeck -derivedDataPath "$ROOT/build/DerivedData" \
       -destination 'platform=macOS,arch=arm64' -only-testing:StatDeckUITests test >"$ROOT/build/ui-tests.log" 2>&1; then
    grep -E "error|failed|Failing" "$ROOT/build/ui-tests.log" | head -40 >&2
    echo "UI tests failed; see build/ui-tests.log" >&2
    exit 1
  fi
  grep -E "Executed [0-9]+ tests" "$ROOT/build/ui-tests.log" | tail -1
fi
