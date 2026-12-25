#!/bin/bash
# Builds Hark from source, checks it has no internet code, signs it, and installs it in Applications.
#   ./build.sh            build, check and install
#   ./build.sh --no-install   build and check only
set -euo pipefail
cd "$(dirname "$0")"
# local.env is yours alone and is never published. HARK_ID there gives the app its own identifier.
if [ -f local.env ]; then . ./local.env; fi
APP_ID="${HARK_ID:-local.hark}"
WORK="${HARK_BUILD:-$HOME/Library/Caches/hark-build}"
APP="$WORK/Hark.app"
swift build -c release --scratch-path "$WORK/swift"
BIN="$WORK/swift/release/Hark"

# Anything that opens a connection would show up here.
if nm -u "$BIN" | grep -E 'URLSession|NWConnection|NWListener|CFSocket|CFNetwork|_(socket|connect|getaddrinfo|sendto)$'; then echo "STOP: internet code found"; exit 1; fi

rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Hark"; cp Resources/Info.plist "$APP/Contents/"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $APP_ID" "$APP/Contents/Info.plist"
[ -f "$WORK/Hark.icns" ] || { swift Resources/icon.swift "$WORK/Hark.iconset"; iconutil -c icns "$WORK/Hark.iconset" -o "$WORK/Hark.icns"; }
cp "$WORK/Hark.icns" "$APP/Contents/Resources/"
xattr -cr "$APP"
# The same identity every time, so macOS remembers the permissions after an update.
ID=$(security find-identity -v -p codesigning | awk '/Apple Development/{print $2; exit}')
[ -n "$ID" ] || { echo "STOP: no signing identity"; exit 1; }
codesign --force --options runtime --timestamp=none --entitlements Resources/Hark.entitlements -s "$ID" "$APP"
codesign --verify --strict "$APP"
[ "${1:-}" = "--no-install" ] && { echo "Built $APP"; exit 0; }
osascript -e "tell application id \"$APP_ID\" to quit" 2>/dev/null || true
for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x Hark >/dev/null || break; sleep 0.3; done
rm -rf /Applications/Hark.app; ditto "$APP" /Applications/Hark.app
echo "Installed /Applications/Hark.app"
