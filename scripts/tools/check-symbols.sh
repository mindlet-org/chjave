#!/bin/sh
# Stops when a program calls a function that the oldest macOS of Chjave does not
# have: it would not start there, and this Mac would not show it.
#
#   scripts/tools/check-symbols.sh <folder of the tools>
#
# A "configure" only asks the linker, which answers for the newest macOS. The
# compiler knows since when each function exists: it is asked here.
set -eu

TOOLS="$1"
OLDEST="${MACOSX_DEPLOYMENT_TARGET:-15.0}"
PROBE="$(mktemp -d)"
trap 'rm -rf "$PROBE"' EXIT

for PROGRAM in "$TOOLS"/bin/* "$TOOLS"/libexec/keyboxd "$TOOLS"/libexec/git-core/* \
    "$TOOLS/pinentry-mac.app/Contents/MacOS/pinentry-mac"; do
    # gh is built by GitHub, for its own list of systems.
    case "$PROGRAM" in */gh | */gpgconf.ctl) continue ;; esac
    file -b "$PROGRAM" | grep -q Mach-O || continue
    nm -u "$PROGRAM" | sed 's/^ *//' | grep -E '^_[a-z][a-z0-9_]*$' | sed 's/^_//'
done | sort -u >"$PROBE/names"

{
    for HEADER in stdlib stdio string strings unistd fcntl time signal errno math locale langinfo \
        pthread sched semaphore spawn poll dirent pwd grp termios syslog netdb iconv wchar wctype \
        regex libproc zlib bzlib sqlite3 dlfcn setjmp ctype inttypes xlocale \
        sys/stat sys/mman sys/random sys/socket sys/uio sys/wait sys/time sys/resource sys/select \
        sys/ioctl sys/event sys/attr sys/xattr sys/mount sys/file sys/utsname sys/un sys/sysctl sys/clonefile \
        copyfile netinet/in arpa/inet mach-o/dyld mach/mach mach/mach_time curl/curl \
        CommonCrypto/CommonDigest CommonCrypto/CommonHMAC CommonCrypto/CommonCryptor; do
        echo "#if __has_include(<$HEADER.h>)"
        echo "#include <$HEADER.h>"
        echo "#endif"
    done
    echo "void probe(void) {"
    # One line each, so that the compiler names the ones it refuses. A name it
    # does not know is private or a part of the runtime: not what is looked for.
    while read -r NAME; do echo "    (void)&$NAME;"; done <"$PROBE/names"
    echo "}"
} >"$PROBE/probe.c"

xcrun clang -fsyntax-only -ferror-limit=0 -Wno-everything -Werror=unguarded-availability \
    -target "arm64-apple-macosx$OLDEST" "$PROBE/probe.c" 2>"$PROBE/answer" || true
if grep "only available on macOS" "$PROBE/answer" >&2; then
    echo "error: these functions are newer than macOS $OLDEST." >&2
    exit 1
fi
echo "  $(wc -l <"$PROBE/names" | tr -d ' ') functions of macOS $OLDEST"
