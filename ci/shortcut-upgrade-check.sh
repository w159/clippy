#!/bin/bash
# Launches the real app and checks which "Show Clippy" shortcut it registers after a new install and
# after an update from a released build.
#
# Usage: shortcut-upgrade-check.sh <new Clippy.app> <released Clippy.app>
# CI only: it erases Clippy's settings and history on this Mac between cases.
set -euo pipefail
if [[ "${GITHUB_ACTIONS:-}" != "true" ]]; then
    echo "Refusing to run outside GitHub Actions: this erases Clippy's settings and history." >&2
    exit 2
fi

NEW="$1" OLD="$2"
DOMAIN="com.jerry.clippy"
SUPPORT="$HOME/Library/Application Support/Clippy"
LOG="$SUPPORT/Logs/clippy.log"
failures=0

quit_app() {
    pkill -x Clippy || true
    for _ in {1..20}; do pgrep -x Clippy > /dev/null || return 0; sleep 0.5; done
    pkill -9 -x Clippy || true
}

fresh_mac() {
    quit_app
    rm -rf "$SUPPORT"
    defaults delete "$DOMAIN" 2> /dev/null || true
}

# launch <app> <log text that means the launch is done>
launch() {
    rm -f "$LOG"
    "$1/Contents/MacOS/Clippy" > /dev/null 2>&1 &
    for _ in {1..60}; do
        if grep -qF "$2" "$LOG" 2> /dev/null; then sleep 2; quit_app; return 0; fi
        sleep 0.5
    done
    echo "FAIL: '$2' did not appear in the log within 30 s"; cat "$LOG" 2> /dev/null || true
    quit_app
    exit 1
}

# expect <case> <outcome> <shortcut>: launches the new build and compares what it logged.
expect() {
    launch "$NEW" "Show Clippy shortcut is "
    local outcome chord
    outcome=$(sed -n 's/.*Show Clippy shortcut default: //p' "$LOG" | tail -1)
    chord=$(sed -n 's/.*Show Clippy shortcut is //p' "$LOG" | tail -1)
    if [[ "$outcome" == "$2" && "$chord" == "$3" ]]; then
        echo "SHORTCUT ok   $1: $outcome, $chord"
    else
        echo "SHORTCUT FAIL $1: got '$outcome, $chord', expected '$2, $3'"
        failures=$((failures + 1))
    fi
}

released() {
    launch "$OLD" "Clippy launched"
    [[ -f "$SUPPORT/clippy.sqlite" ]] || { echo "FAIL: the released build created no database"; exit 1; }
    echo "SHORTCUT      ran released build $(defaults read "$(cd "$OLD" && pwd)/Contents/Info" CFBundleShortVersionString)"
}

fresh_mac
expect "new install, first launch" newInstall "Control Shift Command V"
expect "new install, second launch" alreadySettled "Control Shift Command V"

fresh_mac; released
expect "update, old default never changed" keptOldDefault "Shift Command V"
expect "update, old default, second launch" alreadySettled "Shift Command V"

fresh_mac; released
# {"keyCode":38,"modifiers":2304}: Option-Command-J, stored the way the recorder stores it.
defaults write "$DOMAIN" hotkey.chord.showPanel -data "$(printf '{"keyCode":38,"modifiers":2304}' | od -An -tx1 | tr -d ' \n')"
expect "update, custom shortcut" keptUserChoice "Option Command J"
expect "update, custom shortcut, second launch" alreadySettled "Option Command J"

fresh_mac; released
defaults write "$DOMAIN" hotkey.disabled.showPanel -bool true
expect "update, shortcut turned off" keptUserChoice "off"

fresh_mac
exit $((failures > 0))
