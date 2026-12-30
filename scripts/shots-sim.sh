#!/usr/bin/env bash
# Simulator screenshots of demo-mode screens on "Vault iPhone" and "Vault iPad":
#   scripts/shots-sim.sh address profiles password
# Builds and installs the simulator app, then for each screen launches it with
# `-VaultDemo 1 -VaultScreen <screen>`, waits 3 s (SHOT_DELAY) and saves
# docs/screenshots/app-<screen>-<phone|pad>.png, checked with check-png.swift.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
bundle="${VAULT_BUNDLE_ID:-app.antresol.ios}"
[ $# -gt 0 ] || { echo "usage: $0 <screen>…" >&2; exit 2; }
mkdir -p "$repo/docs/screenshots"

for name in "Vault iPhone" "Vault iPad"; do
  xcrun simctl list devices available | grep -q "$name (" || { echo "shots-sim: no \"$name\" simulator (see README.md)" >&2; exit 1; }
done

xcodebuild -project "$repo/Vault.xcodeproj" -scheme Vault -derivedDataPath "$repo/.build/dd" \
  -destination 'generic/platform=iOS Simulator' CODE_SIGN_IDENTITY=- -quiet build
app="$repo/.build/dd/Build/Products/Debug-iphonesimulator/${VAULT_APP_NAME:-Antresol}.app"

for pair in "Vault iPhone:phone" "Vault iPad:pad"; do
  name=${pair%%:*}
  kind=${pair##*:}
  xcrun simctl boot "$name" 2>/dev/null || true
  xcrun simctl bootstatus "$name" -b >/dev/null
  xcrun simctl ui "$name" appearance dark
  xcrun simctl status_bar "$name" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4 >/dev/null 2>&1 || true
  xcrun simctl install "$name" "$app"
  for screen in "$@"; do
    out="$repo/docs/screenshots/app-$screen-$kind.png"
    xcrun simctl launch --terminate-running-process "$name" "$bundle" -VaultDemo 1 -VaultScreen "$screen" >/dev/null
    sleep "${SHOT_DELAY:-3}"
    xcrun simctl io "$name" screenshot "$out" >/dev/null 2>&1
    swift "$repo/scripts/check-png.swift" "$out"
  done
  xcrun simctl terminate "$name" "$bundle" 2>/dev/null || true
  xcrun simctl shutdown "$name" 2>/dev/null || true
done
