#!/bin/sh
# Stage 17: the LCD lights up early after a press of the front button that wakes the camera, and the preview starts
# sooner. Replaces the stage 16 rcS, the stage 11 LCD hook, and two LCD scripts and the preview program of stage 2.
set -eu
root=${DOORVIEW_ROOT:-}
dir=$root/etc/doorview
init=$root/etc/init.d
lcd=$root/etc/doorview-lcd
# In the order of installation: each new file works with the old version of those after it. Restored in reverse.
names='vo-live-30 service live-30.sh S96doorview-lcd rcS'
reversed='rcS S96doorview-lcd live-30.sh service vo-live-30'

digest() {
    if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1
}
regular() { [ -f "$1" ] && [ ! -L "$1" ]; }
absent() { [ ! -e "$1" ] && [ ! -L "$1" ]; }
target() {
    case "$1" in
        rcS|S96doorview-lcd) echo "$init/$1" ;;
        *) echo "$lcd/$1" ;;
    esac
}
old_digest() {
    case "$1" in
        rcS) echo a2765102f85396ed9bcc512badd76b8ee46a7d0ff90c9c5c7515a2b044c6d117 ;;
        S96doorview-lcd) echo 5069740efffa87fb5907450315de50fca7dd90a1679900f222729e9aee059f7c ;;
        service) echo 4b688c9f1bb873029ebe6491fadc311ee8b28d494ef0cdbf2a8722b781260eb2 ;;
        vo-live-30) echo 5dcad652596d62389e5b92fbc0265dff3c8629542d52e8f32055383ce29e178c ;;
        live-30.sh) echo 8866b22de1c9dc6d3efeb5ed1c43635a792214bbbab6cae0746b91fa0db06c70 ;;
    esac
}
original() { regular "$2" && [ "$(digest "$2")" = "$(old_digest "$1")" ]; }
backup() { echo "$dir/$1.before-light"; }
restore() {
    # Never discard a backup before every old file is back.
    for name in $names; do original "$name" "$(backup "$name")" || return 1; done
    for name in $reversed; do
        path=$(target "$name")
        tmp=$(mktemp "$dir/.light.XXXXXX") || return 1
        if ! cp -p "$(backup "$name")" "$tmp" || ! cmp -s "$(backup "$name")" "$tmp" || ! mv "$tmp" "$path"; then
            rm -f "${tmp:?}"
            return 1
        fi
        original "$name" "$path" || return 1
    done
    rm -f "${dir:?}/light.sha256" || return 1
    sync || echo "Rollback sync failed" >&2
    for name in $names; do rm -f "${dir:?}/${name:?}.before-light"; done
}

awk '
    $2 == "/" && $3 == "overlay" { root = 1 }
    $1 == "/dev/mtdblock5" && $2 == "/overlay" && $3 == "jffs2" { data = 1 }
    $2 == "/etc" || $2 == "/etc/init.d" || $2 == "/etc/doorview" || $2 == "/etc/doorview-lcd" { masked = 1 }
    END { exit !(root && data && !masked) }
' "${DOORVIEW_MOUNTS:-/proc/mounts}"
for path in "$dir" "$init" "$lcd"; do [ -d "$path" ] && [ ! -L "$path" ] || exit 1; done

if [ "$1" = --rollback ]; then
    regular "$dir/light.sha256"
    for name in $names; do
        path=$(target "$name")
        regular "$path"
        grep -Fqx "$(digest "$path")  $name" "$dir/light.sha256"
    done
    restore
    echo BUTTON_LIGHT_ROLLED_BACK
    exit 0
fi

stage=$1
absent "$dir/light.sha256"
for name in $names; do
    original "$name" "$(target "$name")"
    absent "$(backup "$name")"
done
regular "$stage/SHA256SUMS"
[ "$(wc -l < "$stage/SHA256SUMS")" -eq 5 ]
for name in $names; do
    regular "$stage/$name"
    grep -Fqx "$(digest "$stage/$name")  $name" "$stage/SHA256SUMS"
    [ "$name" = vo-live-30 ] || sh -n "$stage/$name"
done
free=${DOORVIEW_FREE_KB:-$(df -k /overlay | awk 'NR == 2 { print $4 }')}
[ "$free" -ge 48 ]
[ "${2:-}" != --check ] || { echo BUTTON_LIGHT_READY; exit 0; }

umask 077
work=$(mktemp -d "$dir/.light.XXXXXX")
active=no
cleanup() {
    result=$?
    trap - EXIT
    if [ "$active" = yes ]; then
        restore || echo "ROLLBACK_FAILED: keep $dir/*.before-light" >&2
    fi
    rm -rf "${work:?}"
    exit "$result"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
for name in $names; do
    cp -p "$(target "$name")" "$work/$name.old"
    original "$name" "$work/$name.old"
    # The new file takes the mode of the old one.
    cp -p "$work/$name.old" "$work/$name"
    cat "$stage/$name" > "$work/$name"
    cmp -s "$stage/$name" "$work/$name"
done
cp "$stage/SHA256SUMS" "$work/sums"
made=
drop_backups() { for name in $made; do rm -f "${dir:?}/${name:?}.before-light"; done; }
for name in $names; do
    made="$made $name"
    mv "$work/$name.old" "$(backup "$name")" || { drop_backups; exit 1; }
done
active=yes
mv "$work/sums" "$dir/light.sha256"
for name in $names; do
    mv "$work/$name" "$(target "$name")"
    cmp -s "$stage/$name" "$(target "$name")"
done
sync
active=no
echo BUTTON_LIGHT_INSTALLED
