#!/bin/bash
# Downloads Mac Sys Monitor, puts it in Applications and opens it. Run it again to update.
# To build it from the code instead, use Scripts/install.sh.
set -euo pipefail

# In a function, so that a download cut short runs nothing.
main() {
    local name="Mac Sys Monitor" zip="MacSysMonitor.zip"
    # Both can be changed, to test without the internet or the real Applications folder.
    local from="${MSM_FROM:-https://github.com/kbourzayq/mac-sys-monitor/releases/latest/download}"
    local folder="${MSM_TO:-/Applications}"
    local target="$folder/$name.app"

    [ "$(uname -s)" = Darwin ] || stop "This app is only for Macs."
    [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ] || stop "This app needs a Mac with Apple Silicon (M1 or later)."
    [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || stop "This app needs macOS 14 or later."
    [ -w "$folder" ] || stop "You can't change $folder. Use an account that can administer this Mac."
    if [ -e "$target" ]; then
        case "$(app_id "$target")" in
            *macsysmonitor*) ;;
            *) stop "Another app is already at $target." ;;
        esac
    fi

    # Not local: the trap runs after this function has ended.
    work=$(mktemp -d)
    new="$target.new"
    trap 'rm -rf "$work" "$new"' EXIT

    echo "Downloading…"
    local file
    for file in "$zip" "$zip.sha256"; do
        curl -fsSL --proto '=https,file' --proto-redir '=https' -o "$work/$file" "$from/$file" || stop "The download failed."
    done
    (cd "$work" && shasum -a 256 -c "$zip.sha256" >/dev/null 2>&1) || stop "The download is damaged. Try again."
    ditto -x -k "$work/$zip" "$work/app"
    local app="$work/app/$name.app"
    codesign --verify --strict --deep "$app" 2>/dev/null || stop "The downloaded app is damaged. Try again."
    [ "$(app_id "$app")" = io.github.kbourzayq.macsysmonitor ] || stop "The download isn't Mac Sys Monitor."

    echo "Installing…"
    # Copied next to the old version first, so a failed copy never leaves you without the app.
    rm -rf "$new"
    ditto "$app" "$new"
    # Only the copy being replaced.
    if pkill -f "^$target/Contents/MacOS/"; then
        local i
        for i in 1 2 3 4 5 6 7 8 9 10; do pgrep -f "^$target/Contents/MacOS/" >/dev/null || break; sleep 0.5; done
    fi
    # Moved in one step, so a refusal by macOS never leaves half an app.
    local old="$target.old"
    if [ -e "$target" ]; then
        rm -rf "$old"
        if ! mv "$target" "$old" 2>/dev/null; then
            open "$target"
            stop "macOS didn't allow replacing the old version. Allow your terminal in System Settings > Privacy & Security > App Management, then try again."
        fi
    fi
    if ! mv "$new" "$target"; then
        [ ! -e "$old" ] || mv "$old" "$target"
        stop "The new version could not be put in place."
    fi
    rm -rf "$old"

    open "$target"
    echo "Done: $target"
}

app_id() { defaults read "$1/Contents/Info" CFBundleIdentifier 2>/dev/null || true; }
stop() { echo "$1 Nothing was installed." >&2; exit 1; }

main
