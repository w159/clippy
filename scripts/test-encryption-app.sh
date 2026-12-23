#!/bin/bash
#
# End-to-end check of history encryption with the built app: the bundled SQLCipher, the real
# Keychain, the conversion at launch and the command line tool talking to the running app.
#
# For CI only. It uses the account's real Clippy history and changes its default Keychain
# while it runs.
#
# USAGE: scripts/test-encryption-app.sh build/Clippy.app
set -euo pipefail

[[ "${CI:-}" == "true" ]] || { echo "refusing to run outside CI: this changes the real clip history" >&2; exit 2; }

APP="$1"
CLI="$APP/Contents/Resources/bin/clippy"
SUPPORT="$HOME/Library/Application Support/Clippy"
DB="$SUPPORT/clippy.sqlite"
STATE="$SUPPORT/history-encryption.json"
SERVICE="com.bytesavvy.clippy.history"
MARKER="zebra-marker-$RANDOM"

say() { echo "ENCRYPTION-E2E $*"; }
fail() { say "FAILED: $*"; ls -la "$SUPPORT" || true; cat "$STATE" 2>/dev/null || true; exit 1; }
is_plain() { [[ "$(head -c 15 "$DB")" == "SQLite format 3" ]]; }
is_encrypted() { [[ -s "$DB" ]] && ! is_plain; }
wait_for() { # description, command...
    local what="$1"; shift
    for _ in $(seq 1 60); do if "$@"; then return 0; fi; sleep 0.5; done
    fail "timed out waiting: $what"
}
# Files under Clippy's folder that hold clip text anyone could read. Sockets cannot be searched.
readable_files() { find "$SUPPORT" -type f -exec grep -lF "$MARKER" {} + || true; }
start_app() { open "$APP"; wait_for "Clippy to run" pgrep -qx Clippy; }
stop_app() {
    pkill "-${1:-TERM}" -x Clippy || true
    for _ in $(seq 1 60); do if ! pgrep -qx Clippy; then return 0; fi; sleep 0.2; done
    fail "Clippy did not quit"
}
lists() { local out; out="$("$CLI" list --limit 50 2>&1 || true)"; [[ "$out" == *"$1"* ]]; }
# Copies again on each try: the first copy can land before the app watches the clipboard.
copy_until_listed() {
    for _ in $(seq 1 30); do
        printf '%s' "other $RANDOM" | pbcopy; sleep 0.7
        printf '%s' "$1" | pbcopy; sleep 0.7
        if lists "$1"; then return 0; fi
    done
    "$CLI" list || true
    fail "'$1' was not saved"
}
set_phase() {
    /usr/bin/python3 - "$STATE" "$1" <<'PY'
import json, sys
state = json.load(open(sys.argv[1])); state["phase"] = sys.argv[2]
json.dump(state, open(sys.argv[1], "w"))
PY
}

# A Keychain of our own, because macOS asks the user before an app reads an item that another
# program made, unless the item lists the app - and changing that list takes the Keychain password.
KEYCHAIN="$(mktemp -d)/clippy-e2e.keychain-db"
KEYCHAIN_PASSWORD="e2e"
OLD_DEFAULT="$(security default-keychain -d user | tr -d ' "')"
OLD_LIST=()
while IFS= read -r line; do OLD_LIST+=("$line"); done < <(security list-keychains -d user | tr -d '"' | sed 's/^ *//')
cleanup() {
    stop_app KILL || true
    security default-keychain -d user -s "$OLD_DEFAULT" || true
    security list-keychains -d user -s "${OLD_LIST[@]}" || true
    security delete-keychain "$KEYCHAIN" || true
}
trap cleanup EXIT
security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security set-keychain-settings "$KEYCHAIN"  # never locks by itself
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security list-keychains -d user -s "$KEYCHAIN" "${OLD_LIST[@]}"
security default-keychain -d user -s "$KEYCHAIN"

stop_app
start_app
copy_until_listed "$MARKER one"
is_plain || fail "the history should start out plain"
stop_app
[[ -n "$(readable_files)" ]] || fail "the search for readable clip text finds nothing in a plain history"
say "plain history holds the first clip"

# What Settings does when you turn encryption on: a key in the Keychain and a request beside the database.
/usr/bin/python3 - "$STATE" "$SERVICE" "$KEYCHAIN" <<'PY'
import hashlib, hmac, json, os, subprocess, sys
key = os.urandom(32)
subprocess.run(["security", "add-generic-password", "-U", "-A", "-a", "history-key", "-s", sys.argv[2], "-X", key.hex(), sys.argv[3]], check=True)
prk = hmac.new(bytes(32), key, hashlib.sha256).digest()
okm = hmac.new(prk, b"clippy.history.fingerprint.v1" + b"\x01", hashlib.sha256).digest()
json.dump({"version": 1, "phase": "turningOn", "fingerprint": okm[:16].hex()}, open(sys.argv[1], "w"))
PY
cdhash="$(codesign -dvvv "$APP" 2>&1 | sed -n 's/^CDHash=//p')"
security set-generic-password-partition-list -S "apple-tool:,apple:,cdhash:$cdhash" -s "$SERVICE" \
    -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" >/dev/null

start_app
wait_for "the database to be encrypted" is_encrypted
wait_for "the command line tool to see the first clip through Clippy" lists "$MARKER one"
copy_until_listed "$MARKER two"
leaks="$(readable_files)"
[[ -z "$leaks" ]] || fail "clip text is readable on disk: $leaks"
grep -q '"on"' "$STATE" || fail "the state is not 'on'"
say "encrypted; both clips listed through Clippy; no clip text readable on disk"

stop_app KILL
message="$("$CLI" list 2>&1 || true)"
[[ "$message" == *"Open Clippy"* ]] || fail "unexpected message without Clippy: $message"
start_app
wait_for "the encrypted history after a crash" lists "$MARKER two"
say "opens again after a kill"
stop_app

set_phase turningOff
start_app
wait_for "the database to be plain again" is_plain
wait_for "all clips after turning off" lists "$MARKER one"
lists "$MARKER two" || fail "the clip saved while encrypted is gone"
[[ "$(sqlite3 "$DB" 'PRAGMA integrity_check')" == "ok" ]] || fail "integrity check"
grep -q '"off"' "$STATE" || fail "the state is not 'off'"
say "PASSED: plain again with every clip"
