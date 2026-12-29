#!/bin/sh
# Puts in Chjave.app what it carries besides itself. Xcode runs it at each
# build of the Mac app, before it signs it (see app/project.yml).
#
#   Contents/Helpers/chjave                  the command, from scripts/build-core.sh
#   Contents/Resources/browser-extension     the extension, from browser/extension
#   Contents/SharedSupport/tools             GnuPG, Git and gh, from scripts/build-tools.sh
#
# The command is not in Contents/MacOS: "chjave" and "Chjave" would be the same
# file there. The tools are not in Contents/Helpers: macOS wants nothing but
# signed programs there, and they come with files of their own.
#
# The command is signed here with the identity of the build, because the
# signature of the app covers it. scripts/sign-app.sh signs everything again for
# a release.
set -eu

CONTENTS="$BUILT_PRODUCTS_DIR/$CONTENTS_FOLDER_PATH"
PROGRAM="$SRCROOT/Helpers/chjave"
HELPER="$CONTENTS/Helpers/chjave"

if [ ! -x "$PROGRAM" ]; then
    echo "error: $PROGRAM is missing. Run scripts/build-core.sh --mac first." >&2
    exit 1
fi
if [ ! -e "$HELPER" ] || [ "$PROGRAM" -nt "$HELPER" ]; then
    mkdir -p "$CONTENTS/Helpers"
    # Removed first: see the end of scripts/build-core.sh.
    rm -f "$HELPER"
    cp "$PROGRAM" "$HELPER"
    codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" --identifier app.chjave.command "$HELPER"
fi

mkdir -p "$CONTENTS/Resources/browser-extension"
rsync -a --delete --exclude .DS_Store \
    "$SRCROOT/../browser/extension/" "$CONTENTS/Resources/browser-extension/"

# A debug build does without them, on a Mac that has its own.
TOOLS="$SRCROOT/Helpers/tools"
CARRIED="$CONTENTS/SharedSupport/tools"
if [ -d "$TOOLS" ]; then
    mkdir -p "$CARRIED"
    rsync -a --delete --exclude .stamp "$TOOLS/" "$CARRIED/"
elif [ "$CONFIGURATION" = "Release" ]; then
    echo "error: $TOOLS is missing. Run scripts/build-tools.sh first." >&2
    exit 1
else
    rm -rf "$CARRIED"
fi
