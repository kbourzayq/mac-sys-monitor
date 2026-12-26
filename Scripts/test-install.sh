#!/bin/bash
# Tries install.sh with the files from Scripts/package.sh, in temporary folders only. The app opens for a moment.
set -euo pipefail
cd "$(dirname "$0")/.."

files="$PWD/build/release"
[ -f "$files/MacSysMonitor.zip" ] || { echo "Run Scripts/package.sh first."; exit 1; }
t=$(cd "$(mktemp -d)" && pwd -P)
trap 'pkill -f "^$t/" || true; sleep 1; chflags -R nouchg "$t"; rm -rf "$t"' EXIT
app="Mac Sys Monitor.app"
program="Contents/MacOS/Mac Sys Monitor"

# Through a pipe, as users run it.
run() { curl -fsSL "file://$PWD/install.sh" | MSM_FROM="file://$1" MSM_TO="$2" bash >"$t/log" 2>&1; }
pid() { pgrep -f "^$1/$app/$program" || true; }
wait_open() { for _ in $(seq 20); do [ -n "$(pid "$1")" ] && return; sleep 0.5; done; fail "the app did not open"; }
fail() { echo "FAILED: $1"; cat "$t/log"; exit 1; }
# refuses <what> <files> <folder> <expected words>: it must stop, say why and leave the folder as it was.
refuses() {
    local before after
    before=$(cd "$3" && find . -type f -exec shasum {} + | sort)
    if run "$2" "$3"; then fail "$1 was accepted"; fi
    grep -q "$4" "$t/log" || fail "$1 gave another message"
    after=$(cd "$3" && find . | grep -cE '\.(new|old)' || true)
    [ "$after" = 0 ] && [ "$before" = "$(cd "$3" && find . -type f -exec shasum {} + | sort)" ] || fail "$1 changed the folder"
    echo "ok: $1 is refused"
}

mkdir "$t/apps" "$t/empty" "$t/damaged" "$t/altered" "$t/other" "$t/locked"

run "$files" "$t/apps" || fail "first install"
wait_open "$t/apps"
codesign --verify --strict --deep "$t/apps/$app" || fail "the installed app's signature"
if xattr -r "$t/apps/$app" | grep -q quarantine; then fail "the app is marked as downloaded, so macOS would block it"; fi
echo "ok: first install, and the app opens"

first=$(pid "$t/apps")
folder=$(stat -f %i "$t/apps/$app")
run "$files" "$t/apps" || fail "update"
wait_open "$t/apps"
[ "$(pid "$t/apps")" != "$first" ] && [ "$(stat -f %i "$t/apps/$app")" != "$folder" ] && [ "$(ls "$t/apps")" = "$app" ] || fail "the old version is still there"
echo "ok: update while the app is open"

refuses "a missing download" "$t/empty" "$t/apps" "download failed"

cp "$files"/* "$t/damaged/"
printf x >>"$t/damaged/MacSysMonitor.zip"
refuses "a damaged download" "$t/damaged" "$t/apps" "is damaged"

# A matching checksum, but a changed app.
ditto "$t/apps/$app" "$t/work/$app"
printf x >>"$t/work/$app/Contents/Resources/Assets.car"
ditto -c -k --keepParent "$t/work/$app" "$t/altered/MacSysMonitor.zip"
(cd "$t/altered" && shasum -a 256 MacSysMonitor.zip >MacSysMonitor.zip.sha256)
refuses "a changed app" "$t/altered" "$t/apps" "app is damaged"

ditto "$t/apps/$app" "$t/other/$app"
defaults write "$t/other/$app/Contents/Info" CFBundleIdentifier com.example.other
refuses "replacing another app" "$files" "$t/other" "Another app"

chmod 555 "$t/locked"
refuses "a folder without write access" "$files" "$t/locked" "can't change"
chmod 755 "$t/locked"

# Stands in for macOS refusing the change.
chflags uchg "$t/apps/$app"
refuses "an update that macOS blocks" "$files" "$t/apps" "App Management"
chflags nouchg "$t/apps/$app"
wait_open "$t/apps"
echo "ok: the old version is open again"

[ -n "$(pid "$t/apps")" ] || fail "a refused update closed the app"
echo "All installer checks passed."
