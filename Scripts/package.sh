#!/bin/bash
# Builds the files for a GitHub release: the app in a zip, and its checksum. Publishes nothing.
# Takes the version, such as 0.9.4. Without one, it uses the one in project.yml.
# Needs Xcode and XcodeGen (brew install xcodegen).
set -euo pipefail
cd "$(dirname "$0")/.."

name="Mac Sys Monitor"
out="build/release"
app="build/package/Build/Products/Release/$name.app"
log="build/package.log"

command -v xcodegen >/dev/null || { echo "XcodeGen is missing. Install it with: brew install xcodegen"; exit 1; }
# xcode-select may point to the command line tools, which cannot build apps.
if ! xcodebuild -version >/dev/null 2>&1; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
    xcodebuild -version >/dev/null || { echo "Xcode is missing or not set up."; exit 1; }
fi

settings=(DEPLOYMENT_POSTPROCESSING=YES)
[ -z "${1:-}" ] || settings+=(MARKETING_VERSION="$1" CURRENT_PROJECT_VERSION="$1")

echo "Building…"
rm -rf "$out"
mkdir -p "$out"
xcodegen generate --quiet
# DEPLOYMENT_POSTPROCESSING strips the symbols, which hold folder names of this Mac.
xcodebuild build -project MacSysMonitor.xcodeproj -scheme MacSysMonitor -configuration Release \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath build/package "${settings[@]}" >"$log" 2>&1 \
    || { grep -E '^/.*error:' "$log" || tail -20 "$log"; echo "The build failed. Full log: $log"; exit 1; }
codesign --verify --strict --deep "$app"
if grep -rqaF "$HOME" "$app"; then echo "The app holds the path of your home folder. Nothing was packaged."; exit 1; fi

ditto -c -k --norsrc --noextattr --noacl --keepParent "$app" "$out/MacSysMonitor.zip"
(cd "$out" && shasum -a 256 MacSysMonitor.zip >MacSysMonitor.zip.sha256)
version=$(defaults read "$PWD/$app/Contents/Info" CFBundleShortVersionString)
[ "$version" = "${1:-$version}" ] || { echo "The app says version $version, not $1."; exit 1; }
# Keep a single copy, so macOS never opens the wrong one.
rm -rf "$app"
echo "Version $version is in $out:"
ls -lh "$out"
