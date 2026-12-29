#!/bin/sh
# Builds the programs Chjave.app carries, so that a Mac where nothing was ever
# installed can use it: no Homebrew, no terminal, no password of an administrator.
#
#   GnuPG          gpg, its agent and keyboxd: the encryption
#   pinentry-mac   the window that asks for the passphrase, from GPGTools
#   Git            the history, and the exchanges with a remote
#   gh             GitHub's own program: signing in, repositories, invitations
#
#   scripts/build-tools.sh            builds what is missing (a few minutes the first time)
#   scripts/build-tools.sh --clean    starts again from nothing
#
# The programs already on the Mac come first: Chjave only uses its own when it
# finds none (see crates/chjave-core/src/tools.rs).
#
# Each source is pinned to a version and a checksum: a file that changed stops
# the build. To raise a version, change both here. A fix of security in GnuPG or
# Git reaches people through a new version of Chjave: watch gnupg-announce and
# the releases of git and gh.
#
# GnuPG and pinentry-mac are linked with their own libraries, inside them. The
# rest (SQLite, zlib, bzip2, curl) comes with macOS. gh is the program GitHub
# publishes, signed and notarized by them: it is not touched.
#
# Result, generated and never committed, put in the app by scripts/embed-tools.sh:
#   app/Helpers/tools/bin             gpg, gpg-agent, gpgconf, gpg-connect-agent, git, gh
#   app/Helpers/tools/libexec         keyboxd, and what Git calls to reach a server over HTTPS
#   app/Helpers/tools/share           the words of GnuPG in French, Programs.txt (the licences)
#   app/Helpers/tools/pinentry-mac.app
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$ROOT/target/tools"
OUT="$ROOT/app/Helpers/tools"
OURS="$ROOT/scripts/tools"
DOWNLOADS="$WORK/downloads"
LIBS="$WORK/libs"       # the libraries, linked in the programs
STAGE="$WORK/stage"     # where the programs are installed first
# Where they end up. Only a default: GnuPG and Git find their files beside them.
PREFIX="/Applications/Chjave.app/Contents/SharedSupport/tools"

# The oldest macOS Chjave runs on.
export MACOSX_DEPLOYMENT_TARGET=15.0
HOST="aarch64-apple-darwin"
JOBS="$(sysctl -n hw.ncpu)"

[ "${1:-}" != "--clean" ] || rm -rf "$WORK" "$OUT"

# Built once: again only when this script or a file beside it changes.
STAMP="$(cat "$0" "$OURS"/* | shasum -a 256 | cut -d' ' -f1)"
if [ "$(cat "$OUT/.stamp" 2>/dev/null || true)" = "$STAMP" ]; then
    echo "Tools: up to date"
    exit 0
fi

mkdir -p "$DOWNLOADS"

# fetch <file> <sha256> <address>
fetch() {
    if [ ! -f "$DOWNLOADS/$1" ]; then
        curl -fsSL --retry 3 -o "$DOWNLOADS/$1.part" "$3"
        mv "$DOWNLOADS/$1.part" "$DOWNLOADS/$1"
    fi
    if [ "$(shasum -a 256 "$DOWNLOADS/$1" | cut -d' ' -f1)" != "$2" ]; then
        echo "error: $1 is not the file expected. Remove $DOWNLOADS/$1 and look why." >&2
        exit 1
    fi
}

# unpack <file> <folder it holds>: goes in it.
unpack() {
    rm -rf "$WORK/src/$2"
    mkdir -p "$WORK/src"
    tar -xf "$DOWNLOADS/$1" -C "$WORK/src"
    cd "$WORK/src/$2"
}

# quietly <command…>: says nothing, unless it fails.
quietly() {
    if ! "$@" >>"$LOG" 2>&1; then
        grep -iE "error|undefined|no rule|not found" "$LOG" | tail -8 | cut -c1-300 >&2
        echo "error: $1 failed in $(pwd). The whole answer is in $LOG." >&2
        exit 1
    fi
}

# together <part…>: builds parts that do not need each other at the same time,
# each with its own log. Most of the time goes in "configure", which uses one core.
together() {
    RUNNING=""
    for PART in "$@"; do
        ( LOG="$WORK/log-$PART.txt"; : >"$LOG"; "build_$PART"; echo "  $PART" ) &
        RUNNING="$RUNNING $!"
    done
    for JOB in $RUNNING; do wait "$JOB" || FAILED=yes; done
    [ -z "${FAILED:-}" ] || exit 1
}

# library <configure options…>: from the folder of its sources.
library() {
    quietly ./configure --host="$HOST" --prefix="$LIBS" --disable-shared --enable-static --with-pic \
        --disable-dependency-tracking "$@"
    quietly make -j"$JOBS"
    quietly make install
}

GNUPG_MIRROR="https://gnupg.org/ftp/gcrypt"

# The words of GnuPG in the language of the Mac. Only the library: the programs
# of gettext help to translate, they are not needed here.
build_libintl() {
    fetch gettext-1.0.tar.gz 85d99b79c981a404874c02e0342176cf75c7698e2b51fe41031cf6526d974f1a \
        https://ftp.gnu.org/gnu/gettext/gettext-1.0.tar.gz
    unpack gettext-1.0.tar.gz gettext-1.0
    cd gettext-runtime
    quietly ./configure --host="$HOST" --prefix="$LIBS" --disable-shared --enable-static --with-pic \
        --disable-dependency-tracking --with-included-gettext --disable-java --disable-csharp \
        --disable-libasprintf --disable-openmp --disable-curses
    quietly make -j"$JOBS" -C intl
    quietly make -C intl install
}

build_libgpg_error() {
    fetch libgpg-error-1.62.tar.bz2 d83366a8b18ed79fcd8225bf5711bf7091edde40728b6a490b8ad0a7c012efd7 \
        "$GNUPG_MIRROR/libgpg-error/libgpg-error-1.62.tar.bz2"
    unpack libgpg-error-1.62.tar.bz2 libgpg-error-1.62
    library --disable-nls --disable-doc --disable-tests --enable-install-gpg-error-config
}

build_npth() {
    fetch npth-1.8.tar.bz2 8bd24b4f23a3065d6e5b26e98aba9ce783ea4fd781069c1b35d149694e90ca3e \
        "$GNUPG_MIRROR/npth/npth-1.8.tar.bz2"
    unpack npth-1.8.tar.bz2 npth-1.8
    library --disable-tests
}

build_libgcrypt() {
    fetch libgcrypt-1.12.5.tar.bz2 e44f3071bd66b6b06b7982af42bef28001984f7ea240f9fa74b575202686cbdd \
        "$GNUPG_MIRROR/libgcrypt/libgcrypt-1.12.5.tar.bz2"
    unpack libgcrypt-1.12.5.tar.bz2 libgcrypt-1.12.5
    library --disable-doc --with-libgpg-error-prefix="$LIBS"
}

build_libassuan() {
    fetch libassuan-3.0.2.tar.bz2 d2931cdad266e633510f9970e1a2f346055e351bb19f9b78912475b8074c36f6 \
        "$GNUPG_MIRROR/libassuan/libassuan-3.0.2.tar.bz2"
    unpack libassuan-3.0.2.tar.bz2 libassuan-3.0.2
    library --disable-doc --with-libgpg-error-prefix="$LIBS"
}

build_libksba() {
    fetch libksba-1.9.3.tar.bz2 56738cd7b2cf8f614dd3e6da5d54108b94c554d902054426ed479b92986c7217 \
        "$GNUPG_MIRROR/libksba/libksba-1.9.3.tar.bz2"
    unpack libksba-1.9.3.tar.bz2 libksba-1.9.3
    library --with-libgpg-error-prefix="$LIBS"
}

# Importing a key without a passphrase is broken in 2.5.23 and 2.5.24: the three
# fixes of the authors, as Homebrew takes them (https://dev.gnupg.org/T8469).
#
# Left out: smart cards, the key servers, S/MIME, and what only a terminal uses.
# Whoever needs them has a GnuPG of their own, and Chjave takes that one.
# (TOFU stays: without it, "configure" leaves keyboxd out too.)
build_gnupg() {
    fetch gnupg-2.5.24.tar.bz2 bf149d01a2b9fcc0e4589b8ae8697d3d5c557ea48ed95a3fa55dd3b1187e6039 \
        "$GNUPG_MIRROR/gnupg/gnupg-2.5.24.tar.bz2"
    unpack gnupg-2.5.24.tar.bz2 gnupg-2.5.24
    for FIX in \
        42386bcf8861f04c1bdec5cbb139a03da83d8ef9:93817449be3f93dcade3d79960e33e72959f54f95ff6108f22176bef28111f2b \
        5523cec6913bcbd1a374d183899a6f298d2c0e32:0a0acd2f7f25723f3f84ec5c4ecf03b786d73ca61c48487d4d00c0559be89d66 \
        50680d54eae927e577cc2c2f17c8c3f09b4d52d8:c792da8992bd802e2f8b28befd1e222bf4661945ea887cf8cfb92e667742f932; do
        fetch "gnupg-${FIX%%:*}.patch" "${FIX##*:}" \
            "https://github.com/gpg/gnupg/commit/${FIX%%:*}.patch?full_index=1"
        quietly patch -p1 -i "$DOWNLOADS/gnupg-${FIX%%:*}.patch"
    done
    quietly env SQLITE3_CFLAGS=" " SQLITE3_LIBS="-lsqlite3" \
        LIBS="-framework CoreFoundation -framework CoreServices" \
        ./configure --host="$HOST" --prefix="$PREFIX" --sysconfdir=/etc --disable-dependency-tracking \
        --with-libgpg-error-prefix="$LIBS" --with-libgcrypt-prefix="$LIBS" --with-libassuan-prefix="$LIBS" \
        --with-libksba-prefix="$LIBS" --with-npth-prefix="$LIBS" --with-libintl-prefix="$LIBS" \
        --without-readline --disable-scdaemon --disable-card-support --disable-dirmngr --disable-tpm2d \
        --disable-gpgsm --disable-gpgtar --disable-wks-tools --disable-photo-viewers \
        --disable-gnutls --disable-ntbtls --disable-ldap --disable-doc --disable-tests
    quietly make -j"$JOBS"
    quietly make install DESTDIR="$STAGE"
}

# GPGTools publishes sources that need the whole of autotools. The pieces it
# shares with pinentry are built from the release of GnuPG, which does not; the
# window itself is a few files, compiled here.
build_pinentry_mac() {
    fetch pinentry-1.3.3.tar.bz2 c2970f16d6afb66ecddfca767d743936c86239bff936eed7fd7597a678414b63 \
        "$GNUPG_MIRROR/pinentry/pinentry-1.3.3.tar.bz2"
    fetch pinentry-mac-1.3.1.1.tar.gz ba929dd1c57b102fbfca12bc2d784be441498e7c82ee97a1231cbe03dcda7ae9 \
        https://github.com/GPGTools/pinentry/archive/refs/tags/v1.3.1.1.tar.gz
    unpack pinentry-mac-1.3.1.1.tar.gz pinentry-1.3.1.1
    WINDOW="$(pwd)/macosx"
    unpack pinentry-1.3.3.tar.bz2 pinentry-1.3.3
    quietly ./configure --host="$HOST" --disable-dependency-tracking --with-libgpg-error-prefix="$LIBS" \
        --with-libassuan-prefix="$LIBS" --enable-pinentry-tty --disable-pinentry-curses --disable-fallback-curses \
        --disable-pinentry-emacs --disable-inside-emacs --disable-pinentry-gtk2 --disable-pinentry-gnome3 \
        --disable-pinentry-qt --disable-pinentry-qt5 --disable-pinentry-qt4 --disable-pinentry-efl \
        --disable-pinentry-tqt --disable-pinentry-fltk --disable-libsecret --disable-doc
    quietly make -j"$JOBS" -C secmem
    quietly make -j"$JOBS" -C pinentry
    APP="$STAGE/pinentry-mac.app/Contents"
    mkdir -p "$APP/MacOS" "$APP/Resources"
    quietly clang -arch arm64 -O2 -fobjc-arc -DHAVE_CONFIG_H -I. -Ipinentry -Isecmem -I"$LIBS/include" \
        "$WINDOW/KeychainSupport.m" "$WINDOW/NSStringExtensions.m" "$WINDOW/PinentryMac.m" \
        "$WINDOW/ShortcutHandlingFields.m" "$WINDOW/PassphraseLengthFormatter.m" "$WINDOW/AppDelegate.m" \
        "$WINDOW/main.m" pinentry/libpinentry.a secmem/libsecmem.a "$LIBS/lib/libassuan.a" "$LIBS/lib/libgpg-error.a" \
        -framework Cocoa -framework Security -liconv -o "$APP/MacOS/pinentry-mac"
    for XIB in Main Pinentry; do
        quietly ibtool --compile "$APP/Resources/$XIB.nib" "$WINDOW/$XIB.xib"
    done
    cp "$WINDOW/Icon.icns" "$APP/Resources/"
    for LANGUAGE in en de; do
        mkdir -p "$APP/Resources/$LANGUAGE.lproj"
        cp "$WINDOW/$LANGUAGE.strings" "$APP/Resources/$LANGUAGE.lproj/Localizable.strings"
    done
    # The one thing added to it: its few words in French.
    mkdir -p "$APP/Resources/fr.lproj"
    cp "$OURS/pinentry-fr.strings" "$APP/Resources/fr.lproj/Localizable.strings"
    quietly "$WINDOW/copyInfoPlist.sh" "$WINDOW/Info.plist" "$APP"
}

# Without the parts written in Perl, Python and Tcl: the commands Chjave uses
# are all in C.
build_git() {
    fetch git-2.98.0.tar.xz e47d8a27b093a7f1c3bb7dd0b11af9a9f187b14b62349033f45e7e3c7ad15725 \
        https://mirrors.edge.kernel.org/pub/software/scm/git/git-2.98.0.tar.xz
    unpack git-2.98.0.tar.xz git-2.98.0
    set -- prefix="$PREFIX" sysconfdir=/etc RUNTIME_PREFIX=YesPlease HAVE_NS_GET_EXECUTABLE_PATH=YesPlease \
        CC=clang CFLAGS="-O2 -arch arm64" NO_OPENSSL=1 APPLE_COMMON_CRYPTO=1 NO_FINK=1 NO_DARWIN_PORTS=1 \
        NO_HOMEBREW=1 NO_GETTEXT=1 NO_PERL=1 NO_PYTHON=1 NO_TCLTK=1 NO_RUST=1 NO_EXPAT=1 NO_INSTALL_HARDLINKS=1 \
        SKIP_DASHED_BUILT_INS=1
    quietly make -j"$JOBS" "$@"
    quietly make "$@" DESTDIR="$STAGE" install
}

GH="$WORK/src/gh/gh_2.108.0_macOS_arm64"
build_gh() {
    fetch gh_2.108.0_macOS_arm64.zip 1d64e18a3b08c9c22109179b4c7e71efee59851afdcf36a67f0dbedbb77dc509 \
        https://github.com/cli/cli/releases/download/v2.108.0/gh_2.108.0_macOS_arm64.zip
    rm -rf "$WORK/src/gh"
    mkdir -p "$WORK/src/gh"
    ditto -xk "$DOWNLOADS/gh_2.108.0_macOS_arm64.zip" "$WORK/src/gh"
    # The certificate of GitHub.
    quietly codesign --verify --strict \
        -R='anchor apple generic and certificate leaf[subject.OU] = "VEKTX9H2N7"' "$GH/bin/gh"
}

rm -rf "$LIBS" "$STAGE"
mkdir -p "$LIBS" "$STAGE"
PATH="$LIBS/bin:$PATH"
export PATH

echo "Tools"
together libintl libgpg_error npth gh git
together libgcrypt libassuan libksba
together gnupg pinentry_mac

# Only what Chjave starts goes in the app.
NEW="$WORK/new"
rm -rf "$NEW"
mkdir -p "$NEW/bin" "$NEW/libexec/git-core" "$NEW/share"
for PROGRAM in gpg gpg-agent gpgconf gpg-connect-agent git; do
    cp "$STAGE$PREFIX/bin/$PROGRAM" "$NEW/bin/"
done
cp "$STAGE$PREFIX/libexec/keyboxd" "$NEW/libexec/"
# Git calls itself, under these names for a remote on a disk: it looks here first,
# and must not end up on the one of Apple.
for NAME in git git-upload-pack git-receive-pack; do
    ln -s ../../bin/git "$NEW/libexec/git-core/$NAME"
done
cp "$STAGE$PREFIX/libexec/git-core/git-remote-http" "$NEW/libexec/git-core/git-remote-https"
cp -R "$STAGE$PREFIX/share/git-core" "$NEW/share/"
mkdir -p "$NEW/share/locale/fr/LC_MESSAGES"
cp "$STAGE$PREFIX/share/locale/fr/LC_MESSAGES/gnupg2.mo" "$NEW/share/locale/fr/LC_MESSAGES/"
cp -R "$STAGE/pinentry-mac.app" "$NEW/"
for PROGRAM in "$NEW"/bin/* "$NEW/libexec/keyboxd" "$NEW"/libexec/git-core/* "$NEW/pinentry-mac.app/Contents/MacOS/pinentry-mac"; do
    strip -S -x "$PROGRAM" 2>/dev/null
done
cp "$GH/bin/gh" "$NEW/bin/"
# Without a pinentry in gpg-agent.conf, the agent takes the one beside it.
ln -s ../pinentry-mac.app/Contents/MacOS/pinentry-mac "$NEW/bin/pinentry"
# GnuPG looks for its programs from here, wherever the app is. Chjave says where.
printf '# Set by Chjave: see crates/chjave-core/src/tools.rs\nrootdir = ${CHJAVE_TOOLS}\n' >"$NEW/bin/gpgconf.ctl"

# What the app shows in Settings › About: who made them, where their sources are.
SRC="$WORK/src"
licence() { printf '\n%s\n%s\n%s\n\n' "$RULE" "$1" "$RULE"; cat "$2"; }
RULE="=============================================================================="
{
    cat <<LIST
The programs inside Chjave

They are used when the Mac has none. How each one is built, and the few changes
made to it: https://github.com/mindlet-org/chjave/blob/main/scripts/build-tools.sh

GnuPG 2.5.24 · GPL-3.0-or-later
$GNUPG_MIRROR/gnupg/gnupg-2.5.24.tar.bz2

pinentry-mac 1.3.1.1, with pinentry 1.3.3 · GPL-2.0-or-later
https://github.com/GPGTools/pinentry/archive/refs/tags/v1.3.1.1.tar.gz
$GNUPG_MIRROR/pinentry/pinentry-1.3.3.tar.bz2

Git 2.98.0 · GPL-2.0-only
https://mirrors.edge.kernel.org/pub/software/scm/git/git-2.98.0.tar.xz

GitHub CLI 2.108.0 · MIT
https://github.com/cli/cli/tree/v2.108.0

Inside GnuPG and pinentry-mac · LGPL-2.1-or-later
$GNUPG_MIRROR/libgcrypt/libgcrypt-1.12.5.tar.bz2
$GNUPG_MIRROR/libgpg-error/libgpg-error-1.62.tar.bz2
$GNUPG_MIRROR/libassuan/libassuan-3.0.2.tar.bz2
$GNUPG_MIRROR/npth/npth-1.8.tar.bz2
https://ftp.gnu.org/gnu/gettext/gettext-1.0.tar.gz (libintl)

Inside GnuPG · LGPL-3.0-or-later OR GPL-2.0-or-later
$GNUPG_MIRROR/libksba/libksba-1.9.3.tar.bz2
LIST
    licence "GnuPG" "$SRC/gnupg-2.5.24/COPYING"
    licence "pinentry, pinentry-mac, libksba" "$SRC/pinentry-1.3.3/COPYING"
    licence "Git" "$SRC/git-2.98.0/COPYING"
    licence "GitHub CLI" "$GH/LICENSE"
    licence "libgcrypt, libgpg-error, libassuan, npth, libintl" "$SRC/libgcrypt-1.12.5/COPYING.LIB"
} >"$NEW/share/Programs.txt"

"$OURS/check-symbols.sh" "$NEW"

rm -rf "$OUT"
mkdir -p "$(dirname "$OUT")"
mv "$NEW" "$OUT"
echo "$STAMP" >"$OUT/.stamp"
echo "Done: $OUT ($(du -sh "$OUT" | cut -f1 | tr -d ' '))"
