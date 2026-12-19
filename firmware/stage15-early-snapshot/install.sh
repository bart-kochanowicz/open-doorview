#!/bin/sh
# Stage 15. Both the stock stage 10 rcS and the unit's LCD-only variant are supported.
set -eu
root=${DOORVIEW_ROOT:-}
dir=$root/etc/doorview
init=$root/etc/init.d
backup=$dir/before-snapshot
extra='early-snap.sh lcd-off-at-boot.sh first-snap'
files="$extra doorview-mqtt rcS"

digest() {
    if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1
}
regular() { [ -f "$1" ] && [ ! -L "$1" ]; }
absent() { [ ! -e "$1" ] && [ ! -L "$1" ]; }
original() {
    regular "$1" && regular "$2" || return 1
    [ "$(digest "$1")" = 0c10b8567a0398f8e6e10c11876124496229202c4396919a01eea48898a0e4fa ] || return 1
    case "$(digest "$2")" in
        694e15de2cf25fc30d2ceefdb20e545c699be975ff7fd40938af18cc37aad2a8|cf697b50252c61b6e52a7d90f06c7ef3b13f64960342daba33490332c93e5780) ;;
        *) return 1 ;;
    esac
}
destination() {
    if [ "$1" = rcS ]; then echo "$init/rcS"; else echo "$dir/$1"; fi
}
restore() {
    # Never discard the backup if a restore fails.
    original "$backup/doorview-mqtt" "$backup/rcS" || return 1
    for name in rcS doorview-mqtt; do
        dest=$(destination "$name")
        tmp=$(mktemp "$dest.XXXXXX") || return 1
        if ! cp -p "$backup/$name" "$tmp" || ! cmp -s "$backup/$name" "$tmp" || ! mv "$tmp" "$dest"; then
            rm -f "$tmp"
            return 1
        fi
    done
    original "$dir/doorview-mqtt" "$init/rcS" || return 1
    for name in $extra; do rm -f "$dir/$name" || return 1; done
    sync || echo "Rollback sync failed" >&2
    rm -f "$backup/doorview-mqtt" "$backup/rcS" "$backup/SHA256SUMS" && rmdir "$backup"
}

awk '
    $2 == "/" && $3 == "overlay" { root = 1 }
    $1 == "/dev/mtdblock5" && $2 == "/overlay" && $3 == "jffs2" { data = 1 }
    $2 == "/etc" || $2 == "/etc/init.d" || $2 == "/etc/doorview" { masked = 1 }
    END { exit !(root && data && !masked) }
' "${DOORVIEW_MOUNTS:-/proc/mounts}"
for path in "$dir" "$init"; do [ -d "$path" ] && [ ! -L "$path" ] || exit 1; done

if [ "$1" = --rollback ]; then
    [ -d "$backup" ] && [ ! -L "$backup" ] || exit 1
    regular "$backup/SHA256SUMS"
    for name in $files; do
        dest=$(destination "$name")
        regular "$dest"
        grep -Fqx "$(digest "$dest")  $name" "$backup/SHA256SUMS"
    done
    restore
    echo EARLY_SNAPSHOT_ROLLED_BACK
    exit 0
fi

stage=$1
original "$dir/doorview-mqtt" "$init/rcS"
absent "$backup"
for name in $extra; do absent "$dir/$name"; done
regular "$stage/SHA256SUMS"
for name in $files; do
    regular "$stage/$name"
    grep -Fqx "$(digest "$stage/$name")  $name" "$stage/SHA256SUMS"
done
[ "$(wc -l < "$stage/SHA256SUMS")" -eq 5 ]
for name in rcS early-snap.sh lcd-off-at-boot.sh; do sh -n "$stage/$name"; done
free=${DOORVIEW_FREE_KB:-$(df -k /overlay | awk 'NR == 2 { print $4 }')}
[ "$free" -ge 120 ]
[ "${2:-}" != --check ] || { echo EARLY_SNAPSHOT_READY; exit 0; }

umask 077
work=$(mktemp -d "$dir/.snapshot.XXXXXX")
active=no
cleanup() {
    result=$?
    trap - EXIT
    if [ "$active" = yes ]; then
        restore || echo "ROLLBACK_FAILED: keep $backup" >&2
    fi
    rm -rf "$work"
    exit "$result"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
mkdir "$work/backup"
cp -p "$dir/doorview-mqtt" "$init/rcS" "$work/backup/"
cp "$stage/SHA256SUMS" "$work/backup/"
original "$work/backup/doorview-mqtt" "$work/backup/rcS"
for name in $files; do
    cp "$stage/$name" "$work/$name"
    grep -Fqx "$(digest "$work/$name")  $name" "$work/backup/SHA256SUMS"
    chmod 700 "$work/$name"
done
chmod 755 "$work/rcS"
mv "$work/backup" "$backup"
active=yes
for name in $files; do
    dest=$(destination "$name")
    mv "$work/$name" "$dest"
    cmp -s "$stage/$name" "$dest"
done
sync
active=no
echo EARLY_SNAPSHOT_INSTALLED
