#!/bin/sh
# Touches the iPhone app like a person, on a made-up store served by this Mac, and
# keeps the pictures of the App Store: app/Tests/PhoneTests.
#
#   scripts/phone-tests.sh                   in two simulators at once, English and French
#   scripts/phone-tests.sh <en|fr>           in one simulator
#   scripts/phone-tests.sh --autofill [en|fr]  AutoFill alone: the real app, the settings of
#                                            iOS, then Safari
#   scripts/phone-tests.sh <en|fr> <iPhone>  on an iPhone, unlocked, on the same Wi-Fi.
#                                            Its identifier: xcrun devicectl list devices
#
# Run scripts/build-core.sh first. The simulators, "Chjave en" and "Chjave fr", are made the
# first time and kept, turned off. On an iPhone, a second app, "Chjave Essai", is installed,
# then removed: the real one is not touched.
#
# Result: dist/app-store/<language>/*.png, 1206 × 2622 in the simulator. A run that fails
# leaves <language>.xcresult beside them: Xcode opens it and shows the last screen.
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# Its own folder: the copy the other tests drive has the same name, "Chjave.app".
REAL="$ROOT/app/build-autofill"
ONLY=testTheVaultFromTheFirstLaunch
SUFFIX=
if [ "${1:-}" = --autofill ]; then
    ONLY=testAutoFill
    export BENCH_ACCOUNTS=1
    SUFFIX=-autofill
    shift
fi
IPHONE="${2:-}"
OUT="$ROOT/dist/app-store"
# In /tmp: the socket of gpg-agent refuses a long path, as $TMPDIR has.
WORK="$(mktemp -d /tmp/chjave.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT

xcodebuild_tests() {
    xcodebuild "$@" -project "$ROOT/app/ChjaveTests.xcodeproj" -scheme ChjavePhoneTests \
        -derivedDataPath "$ROOT/app/build" -allowProvisioningUpdates
}

# run <language> <port>: one bench, one device, one run.
run() (
    LANGUAGE="$1"
    BENCH="$WORK/$LANGUAGE"
    LOG="$OUT/$LANGUAGE$SUFFIX.log"
    if [ -n "$IPHONE" ]; then
        HOST="$(scutil --get LocalHostName).local"
        DESTINATION="platform=iOS,id=$IPHONE"
        PICTURES="$OUT/$LANGUAGE-iphone"
    else
        HOST=127.0.0.1
        DEVICE="Chjave $LANGUAGE"
        xcrun simctl list devices available | grep -q "    $DEVICE (" ||
            xcrun simctl create "$DEVICE" "iPhone 18 Pro" >/dev/null 2>&1
        DESTINATION="platform=iOS Simulator,name=$DEVICE"
        # The settings of iOS, Safari and the sheet of AutoFill follow the language of the device.
        UDID="$(xcrun simctl list devices available | sed -n "s/^    $DEVICE (\([0-9A-F-]*\)).*/\1/p" | head -1)"
        GLOBAL="$HOME/Library/Developer/CoreSimulator/Devices/$UDID/data/Library/Preferences/.GlobalPreferences.plist"
        [ "$LANGUAGE" = fr ] && REGION=FR || REGION=US
        # Before its first start, a device has no such file: it then speaks the language of the Mac.
        if [ -f "$GLOBAL" ]; then
            xcrun simctl shutdown "$DEVICE" 2>/dev/null || true
            plutil -replace AppleLanguages -json "[\"$LANGUAGE-$REGION\"]" "$GLOBAL"
            plutil -replace AppleLocale -string "${LANGUAGE}_$REGION" "$GLOBAL"
        fi
        PICTURES="$OUT/$LANGUAGE$SUFFIX"
    fi
    cleanup() {
        "$ROOT/scripts/phone-bench.sh" stop "$BENCH"
        if [ -n "$IPHONE" ]; then
            for app in app.chjave.essai app.chjave.essai.tests.xctrunner; do
                xcrun devicectl device uninstall app --quiet --device "$IPHONE" "$app" || true
            done
        else
            xcrun simctl shutdown "$DEVICE"
        fi
    }
    trap cleanup EXIT

    "$ROOT/scripts/phone-bench.sh" start "$BENCH" "$LANGUAGE" "$HOST" "$2" >/dev/null
    if [ -z "$IPHONE" ]; then
        xcrun simctl bootstatus "$DEVICE" -b >/dev/null
        xcrun simctl uninstall "$DEVICE" app.chjave.essai 2>/dev/null || true
        if [ -n "$SUFFIX" ]; then
            xcrun simctl uninstall "$DEVICE" app.chjave 2>/dev/null || true
            xcrun simctl install "$DEVICE" "$REAL/Build/Products/Debug-iphonesimulator/Chjave.app"
            export TEST_RUNNER_BENCH_AUTOFILL=1
        fi
        # The hour and the bars of every picture Apple shows.
        xcrun simctl status_bar "$DEVICE" override --time 09:41 --dataNetwork wifi --wifiBars 3 \
            --cellularMode active --cellularBars 4 --batteryState discharging --batteryLevel 100
    fi

    # What starts with TEST_RUNNER_ reaches the tests, without that prefix.
    . "$BENCH/bench.env"
    export TEST_RUNNER_BENCH_STORE="$BENCH_STORE" TEST_RUNNER_BENCH_STUDIO="$BENCH_STUDIO"
    export TEST_RUNNER_BENCH_PASSPHRASE="$BENCH_PASSPHRASE" TEST_RUNNER_BENCH_LANGUAGE="$LANGUAGE"
    TEST_RUNNER_BENCH_KEY="$(base64 -i "$BENCH/key.asc" | tr -d '\n')"
    export TEST_RUNNER_BENCH_KEY
    : >"$LOG"
    xcodebuild_tests test-without-building -destination "$DESTINATION" \
        -only-testing:"ChjavePhoneTests/PhoneTests/$ONLY" \
        -resultBundlePath "$BENCH/result.xcresult" 2>&1 |
        while IFS= read -r line; do
            printf '%s\n' "$line" >>"$LOG"
            case "$line" in
                *"BENCH LET IN "*) "$ROOT/scripts/phone-bench.sh" allow "$BENCH" "${line#*BENCH LET IN }" ;;
                *" error: "* | *"Test Case"*"seconds"*) echo "$LANGUAGE: $line" ;;
            esac
        done

    rm -rf "$PICTURES"
    mkdir -p "$PICTURES"
    xcrun xcresulttool export attachments --path "$BENCH/result.xcresult" --output-path "$BENCH/pictures" >/dev/null 2>&1 || true
    python3 - "$BENCH/pictures" "$PICTURES" <<'PYTHON'
import json, re, shutil, sys
from pathlib import Path
source, out = map(Path, sys.argv[1:])
if (source / "manifest.json").exists():
    for test in json.loads((source / "manifest.json").read_text()):
        for made in test["attachments"]:
            name = re.match(r"\d-[a-z]+", made["suggestedHumanReadableName"])
            if name:
                shutil.copy(source / made["exportedFileName"], out / f"{name[0]}.png")
PYTHON
    rm -rf "$OUT/$LANGUAGE$SUFFIX.xcresult"
    if ! grep -q "TEST EXECUTE SUCCEEDED" "$LOG"; then
        cp -R "$BENCH/result.xcresult" "$OUT/$LANGUAGE$SUFFIX.xcresult"
        echo "$LANGUAGE: failed, see $LOG" >&2
        exit 1
    fi

    if [ -n "$SUFFIX" ]; then
        echo "$LANGUAGE: passed, $PICTURES"
        exit
    fi

    # What the iPhone sent is a store like any other: GnuPG reads it on the Mac.
    export GNUPGHOME="$BENCH/gnupg"
    git -C "$BENCH/store" pull --quiet "$BENCH/repositories/store.git" main
    git -C "$BENCH/store" log --format="$LANGUAGE:   %an · %s"
    gpg --batch --quiet --pinentry-mode loopback --passphrase "$BENCH_PASSPHRASE" \
        --decrypt "$BENCH/store/essai-iphone.gpg" 2>/dev/null | grep -qx "username: camille" ||
        { echo "$LANGUAGE: GnuPG does not read the entry of the iPhone." >&2; exit 1; }
    echo "$LANGUAGE: passed, $PICTURES"
)

mkdir -p "$OUT"
if [ -n "$SUFFIX" ]; then
    (cd "$ROOT/app" && xcodegen generate --quiet)
    xcodebuild build -project "$ROOT/app/Chjave.xcodeproj" -scheme ChjaveMobile -configuration Debug \
        -destination "generic/platform=iOS Simulator" ARCHS=arm64 -derivedDataPath "$REAL" -quiet
fi
(cd "$ROOT/app" && xcodegen generate --quiet --spec tests.yml)
if [ -n "$IPHONE" ]; then
    xcodebuild_tests build-for-testing -destination "platform=iOS,id=$IPHONE" -quiet
    run "$1" 2247
else
    xcodebuild_tests build-for-testing -destination "generic/platform=iOS Simulator" ARCHS=arm64 -quiet
    if [ $# -eq 1 ]; then
        run "$1" 2247
        exit
    fi
    run en 2247 &
    ENGLISH=$!
    run fr 2248 &
    FRENCH=$!
    STATUS=0
    wait $ENGLISH || STATUS=1
    wait $FRENCH || STATUS=1
    exit $STATUS
fi
