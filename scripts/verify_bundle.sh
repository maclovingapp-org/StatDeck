#!/bin/bash
# Structural checks for a built StatDeck.app. Exits nonzero on the first failure.
set -euo pipefail
APP="${1:?usage: verify_bundle.sh path/to/StatDeck.app}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "verify: $*" >&2; exit 1; }
plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP/Contents/Info.plist" 2>/dev/null; }

[[ -d "$APP" ]] || fail "missing bundle $APP"
[[ -x "$APP/Contents/MacOS/StatDeck" ]] || fail "missing executable"
[[ "$(plist CFBundlePackageType)" == "APPL" ]] || fail "not an application bundle"
[[ "$(plist CFBundleIdentifier)" == "com.macloving.statdeck" ]] || fail "unexpected bundle identifier"
[[ "$(plist LSMinimumSystemVersion)" == "26.0" ]] || fail "deployment target is not macOS 26.0"
[[ -f "$APP/Contents/Resources/Assets.car" ]] || fail "compiled asset catalog missing"
[[ -f "$APP/Contents/Resources/AppIcon.icns" ]] || fail "app icon missing"
[[ -f "$APP/Contents/Resources/CHANGELOG.md" ]] || fail "bundled release notes missing"
for key in NSLocationUsageDescription NSCalendarsFullAccessUsageDescription NSBluetoothAlwaysUsageDescription; do
  [[ -n "$(plist $key)" ]] || fail "missing $key"
done

# Version synchronisation: xcconfig → Info.plist.
MARKETING="$(awk -F' = ' '/^MARKETING_VERSION/ {print $2}' "$ROOT/Config/Version.xcconfig")"
BUILD="$(awk -F' = ' '/^CURRENT_PROJECT_VERSION/ {print $2}' "$ROOT/Config/Version.xcconfig")"
[[ "$(plist CFBundleShortVersionString)" == "$MARKETING" ]] || fail "bundle version $(plist CFBundleShortVersionString) != $MARKETING"
[[ "$(plist CFBundleVersion)" == "$BUILD" ]] || fail "bundle build $(plist CFBundleVersion) != $BUILD"

# No privileged helper is shipped: fan control is unavailable in locally signed builds.
[[ ! -d "$APP/Contents/Library/LaunchDaemons" ]] || fail "unexpected LaunchDaemons in bundle"
[[ ! -d "$APP/Contents/Library/LaunchServices" ]] || fail "unexpected privileged helper in bundle"

# Apple silicon only: every Mach-O file in the bundle is arm64 alone.
while IFS= read -r -d '' file; do
  archs="$(lipo -archs "$file" 2>/dev/null)" || continue
  [[ "$archs" == "arm64" ]] || fail "$file is not arm64 only ($archs)"
done < <(find "$APP" -type f -print0)

# Signature and entitlements.
/usr/bin/codesign --verify --deep --strict "$APP" || fail "code signature does not verify"
FLAGS="$(/usr/bin/codesign -dv "$APP" 2>&1 | grep -E '^CodeDirectory' || true)"
[[ "$FLAGS" == *runtime* ]] || fail "hardened runtime is not enabled"
ENTITLEMENTS="$(/usr/bin/codesign -d --entitlements - --xml "$APP" 2>/dev/null || true)"
for forbidden in com.apple.security.cs.disable-library-validation com.apple.security.get-task-allow com.apple.security.device.camera com.apple.security.device.audio-input com.apple.security.personal-information.addressbook; do
  [[ "$ENTITLEMENTS" != *"$forbidden"* ]] || fail "unexpected entitlement $forbidden"
done
# A local signing identity, when configured, must actually have been used.
SIGNER="$(/usr/bin/codesign -dvv "$APP" 2>&1 | awk -F= '/^Authority=/ && !found++ {print $2}' || true)"
TEAM="$(/usr/bin/codesign -dv "$APP" 2>&1 | awk -F= '/^TeamIdentifier=/ && $2 != "not set" {print $2}' || true)"
LOCAL_TEAM="$(awk -F' = ' '/^DEVELOPMENT_TEAM/ {print $2}' "$(dirname "$0")/../Config/Signing.local.xcconfig" 2>/dev/null || true)"
if [[ -n "$LOCAL_TEAM" ]]; then
  [[ "$TEAM" == "$LOCAL_TEAM" ]] || fail "expected a signature from team $LOCAL_TEAM, found '${TEAM:-ad hoc}'"
fi
echo "==> Bundle verified: $(plist CFBundleShortVersionString) ($(plist CFBundleVersion)), signed by ${SIGNER:-ad hoc}${TEAM:+ (team $TEAM)}"
