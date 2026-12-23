#!/bin/bash
# Refreshes StatDeck/Resources/Localizable.xcstrings from the strings the compiler
# extracted during the last build (String(localized:) and SwiftUI literals, app and core).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
mapfile_list="$(find "$ROOT/build/DerivedData/Build/Intermediates.noindex" -name '*.stringsdata' | tr '\n' ' ')"
[[ -n "$mapfile_list" ]] || { echo "Build the app first (scripts/build_and_run.sh --no-launch)." >&2; exit 1; }
# shellcheck disable=SC2086
xcrun xcstringstool sync "$ROOT/StatDeck/Resources/Localizable.xcstrings" --stringsdata $mapfile_list
echo "Catalog now has $(xcrun xcstringstool print "$ROOT/StatDeck/Resources/Localizable.xcstrings" | wc -l | tr -d ' ') lines of keys."
