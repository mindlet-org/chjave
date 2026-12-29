#!/bin/sh
# Sets up what the tests of the iPhone app need, in a folder of its own: a made-up
# store, made by GnuPG, and an SSH server on this Mac that serves its repositories
# and nothing else. Your own store, keys and settings are never read.
#
#   scripts/phone-bench.sh start <folder> <en|fr> <address of this Mac> <port>
#   scripts/phone-bench.sh allow <folder> <public key>   lets a key in
#   scripts/phone-bench.sh stop <folder>
#
# After `start`, <folder>/bench.env holds what the tests read.
set -eu

ACTION="$1"
BENCH="$2"

stop() {
    [ -f "$BENCH/sshd.pid" ] && kill "$(cat "$BENCH/sshd.pid")" 2>/dev/null || true
    GNUPGHOME="$BENCH/gnupg" gpgconf --kill all 2>/dev/null || true
}

case "$ACTION" in
    stop) stop; exit 0 ;;
    allow) echo "$3" >>"$BENCH/authorized_keys"; exit 0 ;;
    start) ;;
    *) echo "Unknown action: $ACTION" >&2; exit 2 ;;
esac

LANGUAGE="$3"
HOST="$4"
PORT="$5"
# By its name, this Mac is reached on the local network only: never on an address the
# Internet could reach. An iPhone that shares its connection has no other way to it.
case "$HOST" in
    *.local)
        LISTEN="$(for i in $(ifconfig -l); do ifconfig "$i" | awk -v i="$i" '
            i !~ /^en/ { next }
            /inet6 fe80/ { print "ListenAddress " $2 }
            /inet (10|172\.(1[6-9]|2[0-9]|3[01])|192\.168)\./ { print "ListenAddress " $2 }'
        done)" ;;
    *) LISTEN="ListenAddress $HOST" ;;
esac
PASSPHRASE="four small keys"
mkdir -p "$BENCH/gnupg" "$BENCH/repositories"
chmod 700 "$BENCH" "$BENCH/gnupg"
BENCH="$(cd "$BENCH" && pwd -P)"
export GNUPGHOME="$BENCH/gnupg"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME="Camille Rossi" GIT_AUTHOR_EMAIL=camille@example.com
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"

gpg --batch --quiet --passphrase "$PASSPHRASE" \
    --quick-generate-key "Camille Rossi <camille@example.com>" default default 2y 2>/dev/null
KEY="$(gpg --list-keys --with-colons camille@example.com | awk -F: '/^fpr/ { print $10; exit }')"
gpg --batch --quiet --pinentry-mode loopback --passphrase "$PASSPHRASE" \
    --armor --export-secret-keys "$KEY" >"$BENCH/key.asc"

# entry <store> <name> <username> <address> [2fa]
entry() {
    mkdir -p "$1/$(dirname "$2")"
    {
        openssl rand -base64 18 | tr '+/' 'xY'
        [ -z "$3" ] || echo "login: $3"
        [ -z "$4" ] || echo "url: $4"
        [ -z "${5:-}" ] || echo "otpauth://totp/$(basename "$2")?secret=$(python3 -c 'import base64, os; print(base64.b32encode(os.urandom(20)).decode())')&issuer=$(basename "$2")"
    } | gpg --batch --quiet --no-auto-check-trustdb --trust-model always --encrypt --recipient "$KEY" --output "$1/$2.gpg"
}

# repository <folder> <name>: commits it, and makes the one the iPhone clones.
repository() {
    git -C "$1" init --quiet --initial-branch=main
    git -C "$1" add --all
    git -C "$1" commit --quiet --message "Add the first entries"
    git clone --quiet --bare "$1" "$BENCH/repositories/$2.git"
}

if [ "$LANGUAGE" = fr ]; then
    HOME_FOLDER=maison; BANK=banque; POWER=électricité; MAIL=courriel; SHOP=boutique; DOMAIN=domaine; HOSTING=hébergement
else
    HOME_FOLDER=home; BANK=bank; POWER=power; MAIL=mail; SHOP=shop; DOMAIN=domain; HOSTING=hosting
fi

STORE="$BENCH/store"
mkdir -p "$STORE"
echo "$KEY" >"$STORE/.gpg-id"
entry "$STORE" dev/github.com camille-rossi https://github.com 2fa
entry "$STORE" dev/npmjs.com camille-rossi https://www.npmjs.com 2fa
entry "$STORE" dev/postgres camille ""
entry "$STORE" "clients/aurore/$SHOP" camille@example.com https://aurore.example 2fa
entry "$STORE" "clients/aurore/$DOMAIN" camille@example.com https://registrar.example
entry "$STORE" "clients/indigo/$HOSTING" indigo https://hosting.example
entry "$STORE" "$HOME_FOLDER/$BANK" 40718832 https://bank.example 2fa
entry "$STORE" "$HOME_FOLDER/$POWER" camille@example.com https://power.example
entry "$STORE" "$HOME_FOLDER/wifi" "" ""
# One site, several accounts: what AutoFill has to tell apart.
if [ -n "${BENCH_ACCOUNTS:-}" ]; then
    entry "$STORE" clients/aurore/github.com aurore-bot https://github.com
    entry "$STORE" clients/indigo/github.com indigo-ci https://github.com 2fa
fi
repository "$STORE" store

STUDIO="$BENCH/studio"
mkdir -p "$STUDIO"
echo "$KEY" >"$STUDIO/.gpg-id"
entry "$STUDIO" figma.com studio@example.com https://www.figma.com 2fa
entry "$STUDIO" "$MAIL" studio@example.com https://mail.example
entry "$STUDIO" social/video studio https://video.example
entry "$STUDIO" vela/registrar vela https://registrar.example
repository "$STUDIO" studio

# The server: this user, the keys let in with `allow`, two repositories.
cat >"$BENCH/serve.sh" <<SERVE
#!/bin/sh
for repository in store studio; do
    for service in git-upload-pack git-receive-pack; do
        [ "\$SSH_ORIGINAL_COMMAND" = "\$service '/\$repository.git'" ] || continue
        exec git-shell -c "\$service '$BENCH/repositories/\$repository.git'"
    done
done
echo "Not served here." >&2
exit 1
SERVE
chmod 700 "$BENCH/serve.sh"
: >"$BENCH/authorized_keys"
chmod 600 "$BENCH/authorized_keys"
ssh-keygen -q -t ed25519 -N "" -f "$BENCH/host_key"
cat >"$BENCH/sshd_config" <<CONFIG
Port $PORT
$LISTEN
HostKey $BENCH/host_key
PidFile $BENCH/sshd.pid
AuthorizedKeysFile $BENCH/authorized_keys
ForceCommand $BENCH/serve.sh
PasswordAuthentication no
KbdInteractiveAuthentication no
UsePAM no
StrictModes no
AllowUsers $(id -un)
DisableForwarding yes
CONFIG
/usr/sbin/sshd -f "$BENCH/sshd_config" -E "$BENCH/sshd.log"

cat >"$BENCH/bench.env" <<ENV
export BENCH_STORE=ssh://$(id -un)@$HOST:$PORT/store.git
export BENCH_STUDIO=ssh://$(id -un)@$HOST:$PORT/studio.git
export BENCH_PASSPHRASE="$PASSPHRASE"
export BENCH_LANGUAGE=$LANGUAGE
ENV
echo "Bench ready: $BENCH, on $HOST:$PORT"
