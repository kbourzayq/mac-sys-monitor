#!/bin/bash
# Builds Mac Sys Monitor, puts it in Applications and opens it. Run it again to update.
# Needs Xcode and XcodeGen (brew install xcodegen).
set -euo pipefail
cd "$(dirname "$0")/.."

name="Mac Sys Monitor"
target="/Applications/$name.app"
built="build/Build/Products/Release/$name.app"
log="build/install.log"

command -v xcodegen >/dev/null || { echo "XcodeGen is missing. Install it with: brew install xcodegen"; exit 1; }
# xcode-select may point to the command line tools, which cannot build apps.
if ! xcodebuild -version >/dev/null 2>&1; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
    xcodebuild -version >/dev/null || { echo "Xcode is missing or not set up."; exit 1; }
fi

echo "Building…"
mkdir -p build
xcodegen generate --quiet
xcodebuild build -project MacSysMonitor.xcodeproj -scheme MacSysMonitor -configuration Release \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath build >"$log" 2>&1 \
    || { grep -E '^/.*error:' "$log" || tail -20 "$log"; echo "The build failed, nothing was installed. Full log: $log"; exit 1; }
codesign --verify --strict "$built"

echo "Installing…"
# Copied next to the old version first, so a failed copy never leaves you without the app.
new="$target.new"
trap 'rm -rf "$new"' EXIT
rm -rf "$new"
ditto "$built" "$new"
pkill -x "$name" && sleep 1 || true
rm -rf "$target"
mv "$new" "$target"
# Keep a single copy, so macOS never opens the wrong one.
rm -rf "$built"

open "$target"
echo "Done: $target"
