#!/bin/sh
# Opens the debug app as on a Mac where nothing was ever installed: an empty
# home folder, and no Homebrew, Xcode, store nor key of yours in sight.
#
#   scripts/first-launch.sh            starts from nothing
#   scripts/first-launch.sh --again    goes on with what the last time left
#
# Build the app and the tools it carries before: scripts/build-tools.sh, then
# scripts/run-app.sh. Quit the copy it opened: two would fight for ⌥Space.
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/app/build/Build/Products/Debug/Chjave.app"
# Short: the agent of GnuPG listens on a file in there, whose path is limited.
HERE="/tmp/chjave-first-launch"
# Its settings are kept apart too: see SettingsModel.swift.
SETTINGS="app.chjave.first-launch"

if [ ! -d "$APP/Contents/SharedSupport/tools" ]; then
    echo "The app carries no tools yet: run scripts/build-tools.sh, then scripts/run-app.sh." >&2
    exit 1
fi

if [ "${1:-}" != "--again" ]; then
    rm -rf "$HERE"
    defaults delete "$SETTINGS" 2>/dev/null || true
fi
mkdir -p "$HERE/home"
cat >"$HERE/nothing-installed.sb" <<RULES
(version 1)
(allow default)
(deny file-read* file-write* process-exec
    (subpath "/opt/homebrew") (subpath "/usr/local") (subpath "/Library/Developer")
    (subpath "/Applications/Xcode.app") (literal "/private/var/db/xcode_select_link")
    (subpath "$HOME/.gnupg") (subpath "$HOME/.password-store") (subpath "$HOME/.config")
    (subpath "$HOME/Library/Application Support/Chjave"))
RULES

TOOLS="$APP/Contents/SharedSupport/tools"
finish() { HOME="$HERE/home" CHJAVE_TOOLS="$TOOLS" "$TOOLS/bin/gpgconf" --kill all 2>/dev/null || true; }
trap finish EXIT

# No LANG, as for an app opened from the Finder: GnuPG asks the Mac for the language.
env -i HOME="$HERE/home" USER="$USER" TMPDIR="$TMPDIR" PATH=/usr/bin:/bin:/usr/sbin:/sbin \
    CHJAVE_DEFAULTS_SUITE="$SETTINGS" CHJAVE_DEBUG_CHANNEL=first-launch \
    sandbox-exec -f "$HERE/nothing-installed.sb" "$APP/Contents/MacOS/Chjave"
