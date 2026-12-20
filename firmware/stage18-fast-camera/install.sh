#!/bin/sh
# Stage 18. Prepare everything on the same overlay, with rcS last and the old files linked for rollback.
set -eu
root=${DOORVIEW_ROOT:-}
dir=$root/etc/doorview
init=$root/etc/init.d
lcd=$root/etc/doorview-lcd
backup=$dir/before-fast
replace='doorview-mqtt first-snap live-30.sh early-snap.sh S39doorview rcS'
reverse='rcS S39doorview early-snap.sh live-30.sh first-snap doorview-mqtt'
files="fast-video.sh $replace"

digest() {
    if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1
}
regular() { [ -f "$1" ] && [ ! -L "$1" ]; }
absent() { [ ! -e "$1" ] && [ ! -L "$1" ]; }
directory() { [ -d "$1" ] && [ ! -L "$1" ]; }
target() {
    case "$1" in
        rcS|S39doorview) echo "$init/$1" ;;
        live-30.sh) echo "$lcd/$1" ;;
        *) echo "$dir/$1" ;;
    esac
}
old_digest() {
    case "$1" in
        rcS) echo bb1f8b9e4de3c8197b3aed7046c5fb27527c73686ad9eb31c7aef3b00cbe6369 ;;
        S39doorview) echo b87e52510be259424d95ddb12aea706d7039c78970d738236ab05e155bbc89e4 ;;
        doorview-mqtt) echo b3860e0fb24190f28c986ea032e1e07ed5cf36f9159f2234229681bce0954de9 ;;
        first-snap) echo 2badbd945361e0c3416ce5892defef34c12c321c2b9770c5cad160cf8fd3129e ;;
        early-snap.sh) echo c6422a7ef54abde320727074f2987bb9727f6c8d648fd6a9f531970f151d953f ;;
        live-30.sh) echo 884d46efc403db1e76e0938af958d80371262d1fcff2982feaa9ed53e405df6f ;;
    esac
}
expected() { regular "$1" && [ "$(digest "$1")" = "$2" ]; }
original() { expected "$2" "$(old_digest "$1")"; }
verified() {
    regular "$2" || return 1
    hash=$(digest "$2")
    [ "${#hash}" = 64 ] && grep -Fqx "$hash  $1" "$3"
}
dependencies() {
    expected "$dir/lcd-off-at-boot.sh" 7aef0b60a3d5cb00339922c80f826c682d22eb1650f96fe298ca9d126029dfde
    expected "$lcd/service" 4dc882f3e5f9129c76874041598d8461d306afa95be0c01df018d5b19eec579c
    expected "$init/S96doorview-lcd" 12743e47edc1b8ee12495c16f5fcdfcbd37be9871eb4b0eefcdbe89413b84a67
    expected "$init/S41doorview-network" 2fe27991176e2a0a1dfc65917992892a47b4e55a88862a3b0a54a2a779963615
    expected "$init/S97doorview-mqtt" 95d86355643a2688b732b03f7ecf2cb5ff64c28d8e1a31a6ecb217a1ebbfc2a2
    expected "$root/usr/bin/load_goke" 1a093242d34c41d064990fad0b271ee5d8551e4cc4379c54835caa90f2ec8d49
    expected "$dir/syslink_poll.ko" 5bd5b4c98b2384e26d9bfd43d3674b5c1ad70102dc143317dbba6c9edbf1fc52
    expected "$dir/syslink_bg.ko" a21e588ba837f217edcbb9d77c35181f436a6e8409925b0bbbc5809d42358911
    # The host fixture has no vendor blobs or running board. On the unit check the exact dependencies and layout.
    [ -z "$root" ] || return 0
    [ "$(uname -r)" = 4.9.37 ] && [ "$(ipcinfo --chip-name)" = gk7202v300 ] || return 1
    [ "$(fw_printenv -n sensor)" = gc2053 ]
    [ -z "$(fw_printenv -n sensor_mclk 2>/dev/null)" ]
    [ "$(fw_printenv -n sensor_dvp 2>/dev/null)" != 1 ]
    [ "$(cat /sys/module/goke_mem/parameters/mmz)" = anonymous,0,0x42000000,32M ]
    expected "$lcd/vo.ko" 0ce191cd9c5663dbf26e0c170429e9c2efcbd282cea51e5c103fcb871bc95447
    expected "$init/S70vendor" 559af17d58eae43cfa9eb724979a6226e2e78c2b2ae74dd5d6cf1d63c3566a48
    expected "$init/S02sysctl" 9a39cde9e4082c449d3390dcb5902b3e08f77e9a12af00dfda96a8cbe1723adc
    expected "$init/S30customizer" 7b512df2182ba5a866677d9b550fd5e3f7509679abe24f5cb2fcd699bcd3b23c
    expected "$init/S31hostname" 44dd9978188fe544ee1aed50dd64b6db41ee4b446495635d0b5d0e641e407e2d
    modules=/lib/modules/4.9.37
    expected "$modules/modules.dep" 998cae264916a795cd1822a291827c6c4eead7ee3844db8b92f988d7240f8d80
    [ "$(sha256sum "$modules"/goke/*.ko "$modules"/extra/open*.ko | sha256sum | cut -d' ' -f1)" = \
        8ff77ff3e72a82c44b886435376ff775f51f1b4a0313d7a8ded1fd819e441650 ]
}

drop_backup() {
    for name in $replace SHA256SUMS; do rm -f "${backup:?}/${name:?}" || return 1; done
    rmdir "$backup"
}
restore() {
    directory "$backup" || return 1
    for name in $replace; do original "$name" "$backup/$name" || return 1; done
    for name in $reverse; do
        path=$(target "$name")
        [ "$path" -ef "$backup/$name" ] && continue
        ln "$backup/$name" "$work/$name.restore" || return 1
        mv "$work/$name.restore" "$path" || return 1
        original "$name" "$path" || return 1
    done
    if ! absent "$dir/fast-video.sh"; then
        verified fast-video.sh "$dir/fast-video.sh" "$backup/SHA256SUMS" || return 1
        rm "$dir/fast-video.sh" || return 1
    fi
    sync || echo "Rollback sync failed" >&2
    drop_backup
}
cleanup() {
    result=$?
    trap - EXIT
    case "$active" in
        making) drop_backup || echo "Keep $backup" >&2 ;;
        replacing) restore || echo "ROLLBACK_FAILED: keep $backup" >&2 ;;
    esac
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
    $2 == "/etc" || $2 ~ "^/etc/(init[.]d|doorview|doorview-lcd)(/|$)" { masked = 1 }
    END { exit !(root && data && !masked) }
' "${DOORVIEW_MOUNTS:-/proc/mounts}"
for path in "$root/etc" "$dir" "$init" "$lcd"; do directory "$path"; done

if [ "$action" = rollback ]; then
    directory "$backup"
    regular "$backup/SHA256SUMS"
    [ "$(wc -l < "$backup/SHA256SUMS")" -eq 7 ]
    # An interrupted install or rollback can leave a suffix of the original hard links in place.
    old=no
    if absent "$dir/fast-video.sh"; then
        old=yes
    else
        verified fast-video.sh "$dir/fast-video.sh" "$backup/SHA256SUMS"
    fi
    for name in $replace; do
        path=$(target "$name")
        original "$name" "$backup/$name"
        regular "$path"
        if [ "$path" -ef "$backup/$name" ]; then
            old=yes
        else
            [ "$old" = no ]
            verified "$name" "$path" "$backup/SHA256SUMS"
        fi
    done
else
    stage=$1
    directory "$stage"
    absent "$backup"
    absent "$dir/fast-video.sh"
    for name in $replace; do original "$name" "$(target "$name")"; done
    dependencies
    regular "$stage/SHA256SUMS"
    [ "$(wc -l < "$stage/SHA256SUMS")" -eq 7 ]
    for name in $files; do
        verified "$name" "$stage/$name" "$stage/SHA256SUMS"
        case "$name" in doorview-mqtt|first-snap) ;; *) sh -n "$stage/$name" ;; esac
    done
    free=${DOORVIEW_FREE_KB:-$(df -k /overlay | awk 'NR == 2 { print $4 }')}
    [ "$free" -ge 112 ]
    [ "$action" != check ] || { echo FAST_CAMERA_READY; exit 0; }
fi

umask 077
active=no
work=$(mktemp -d "$dir/.fast.XXXXXX")
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
if [ "$action" = rollback ]; then
    restore
    echo FAST_CAMERA_ROLLED_BACK
    exit 0
fi
cp "$stage/SHA256SUMS" "$work/SHA256SUMS"
for name in $files; do
    cp "$stage/$name" "$work/$name"
    case "$name" in
        rcS|S39doorview) chmod 755 "$work/$name" ;;
        live-30.sh) chmod 600 "$work/$name" ;;
        *) chmod 700 "$work/$name" ;;
    esac
    verified "$name" "$work/$name" "$work/SHA256SUMS"
done
# Links preserve the modes and avoid copying 50 KiB twice on a nearly full overlay.
mkdir "$backup"
active=making
for name in $replace; do
    ln "$(target "$name")" "$backup/$name"
    original "$name" "$backup/$name"
done
mv "$work/SHA256SUMS" "$backup/SHA256SUMS"
sync
active=replacing
ln "$work/fast-video.sh" "$dir/fast-video.sh"
for name in $replace; do
    mv "$work/$name" "$(target "$name")"
    verified "$name" "$(target "$name")" "$backup/SHA256SUMS"
done
sync
active=no
echo FAST_CAMERA_INSTALLED
