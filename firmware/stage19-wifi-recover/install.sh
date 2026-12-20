#!/bin/sh
# Stage 19. Replace only S41doorview-network. The old file stays as a hard link for the rollback.
set -eu
root=${DOORVIEW_ROOT:-}
dir=$root/etc/doorview
init=$root/etc/init.d
name=S41doorview-network
hook=$init/$name
backup=$dir/$name.before-recover
old_hash=2fe27991176e2a0a1dfc65917992892a47b4e55a88862a3b0a54a2a779963615
new_hash=1de2a3df0f3e07d2980207fdd8e3cb379d5648091f8a7411a22022a809a6c223

digest() {
    if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1
}
expected() { [ -f "$1" ] && [ ! -L "$1" ] && [ "$(digest "$1")" = "$2" ]; }
absent() { [ ! -e "$1" ] && [ ! -L "$1" ]; }
directory() { [ -d "$1" ] && [ ! -L "$1" ]; }

restore() {
    expected "$backup" "$old_hash" || return 1
    if ! [ "$hook" -ef "$backup" ]; then
        ln "$backup" "$work/restore" || return 1
        mv "$work/restore" "$hook" || return 1
    fi
    expected "$hook" "$old_hash" || return 1
    sync || echo "Rollback sync failed" >&2
    rm "${backup:?}"
}
cleanup() {
    result=$?
    trap - EXIT
    [ "$active" = no ] || restore || echo "ROLLBACK_FAILED: keep $backup" >&2
    rm -rf "${work:?}"
    exit "$result"
}

case "$#:${1:-}:${2:-}" in
    1:--rollback:) action=rollback ;;
    1:?*:) action=install ;;
    2:?*:--check) action=check ;;
    *) echo "Usage: $0 STAGE [--check] | --rollback" >&2; exit 2 ;;
esac
if [ -n "$root" ]; then
    directory "$root"
    [ "$(cd "$root" && pwd -P)" != / ]
fi
awk '
    $2 == "/" && $3 == "overlay" && $4 ~ /(^|,)rw(,|$)/ { root = 1 }
    $1 == "/dev/mtdblock5" && $2 == "/overlay" && $3 == "jffs2" && $4 ~ /(^|,)rw(,|$)/ { data = 1 }
    $2 == "/etc" || $2 ~ "^/etc/(init[.]d|doorview)(/|$)" { masked = 1 }
    END { exit !(root && data && !masked) }
' "${DOORVIEW_MOUNTS:-/proc/mounts}"
for path in "$root/etc" "$dir" "$init"; do directory "$path"; done

if [ "$action" = rollback ]; then
    expected "$backup" "$old_hash"
    # An interrupted rollback can have put the old file back already.
    [ "$hook" -ef "$backup" ] || expected "$hook" "$new_hash"
else
    directory "$1"
    absent "$backup"
    expected "$hook" "$old_hash"
    expected "$1/$name" "$new_hash"
    sh -n "$1/$name"
    # The rcS of stage 18 goes on when the network start fails.
    expected "$init/rcS" cb7ec611f9ad85c582edceee7c39f99b975d20d91fda230d4a10169e0f443526
    [ -n "$root" ] || command -v devmem >/dev/null
    free=${DOORVIEW_FREE_KB:-$(df -k /overlay | awk 'NR == 2 { print $4 }')}
    [ "$free" -ge 32 ]
    [ "$action" != check ] || { echo WIFI_RECOVER_READY; exit 0; }
fi

umask 077
active=no
work=$(mktemp -d "$dir/.recover.XXXXXX")
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
if [ "$action" = rollback ]; then
    restore
    echo WIFI_RECOVER_ROLLED_BACK
    exit 0
fi
cp "$1/$name" "$work/$name"
chmod 755 "$work/$name"
expected "$work/$name" "$new_hash"
ln "$hook" "$backup"
active=yes
sync
mv "$work/$name" "$hook"
expected "$hook" "$new_hash"
sync
active=no
echo WIFI_RECOVER_INSTALLED
