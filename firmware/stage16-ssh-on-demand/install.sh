#!/bin/sh
# Stage 16: the SSH server after a wake-up from the network. Replaces the stage 15 rcS and adds one script.
set -eu
root=${DOORVIEW_ROOT:-}
dir=$root/etc/doorview
init=$root/etc/init.d
script=$dir/ssh-on-demand.sh
backup=$dir/rcS.before-ssh
old=38392e9999262c7ddd2b74c989ce7b0822a7f301450ad99e5c29e5701f8fb514

digest() {
    if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1
}
regular() { [ -f "$1" ] && [ ! -L "$1" ]; }
absent() { [ ! -e "$1" ] && [ ! -L "$1" ]; }
original() { regular "$1" && [ "$(digest "$1")" = "$old" ]; }
restore() {
    # The old boot script first: it does not need the new file. Never discard the backup if this fails.
    original "$backup" || return 1
    tmp=$(mktemp "$dir/.rcS.XXXXXX") || return 1
    if ! cp -p "$backup" "$tmp" || ! cmp -s "$backup" "$tmp" || ! mv "$tmp" "$init/rcS"; then
        rm -f "${tmp:?}"
        return 1
    fi
    original "$init/rcS" || return 1
    rm -f "${script:?}" "${dir:?}/ssh.sha256" || return 1
    sync || echo "Rollback sync failed" >&2
    rm -f "${backup:?}"
}

awk '
    $2 == "/" && $3 == "overlay" { root = 1 }
    $1 == "/dev/mtdblock5" && $2 == "/overlay" && $3 == "jffs2" { data = 1 }
    $2 == "/etc" || $2 == "/etc/init.d" || $2 == "/etc/doorview" { masked = 1 }
    END { exit !(root && data && !masked) }
' "${DOORVIEW_MOUNTS:-/proc/mounts}"
for path in "$dir" "$init"; do [ -d "$path" ] && [ ! -L "$path" ] || exit 1; done

if [ "$1" = --rollback ]; then
    regular "$dir/ssh.sha256"
    for path in "$script" "$init/rcS"; do
        regular "$path"
        grep -Fqx "$(digest "$path")  ${path##*/}" "$dir/ssh.sha256"
    done
    restore
    echo SSH_ON_DEMAND_ROLLED_BACK
    exit 0
fi

stage=$1
original "$init/rcS"
for path in "$backup" "$script" "$dir/ssh.sha256"; do absent "$path"; done
regular "$stage/SHA256SUMS"
[ "$(wc -l < "$stage/SHA256SUMS")" -eq 2 ]
for name in ssh-on-demand.sh rcS; do
    regular "$stage/$name"
    grep -Fqx "$(digest "$stage/$name")  $name" "$stage/SHA256SUMS"
    sh -n "$stage/$name"
done
free=${DOORVIEW_FREE_KB:-$(df -k /overlay | awk 'NR == 2 { print $4 }')}
[ "$free" -ge 40 ]
[ "${2:-}" != --check ] || { echo SSH_ON_DEMAND_READY; exit 0; }

umask 077
work=$(mktemp -d "$dir/.ssh.XXXXXX")
active=no
cleanup() {
    result=$?
    trap - EXIT
    if [ "$active" = yes ]; then
        restore || echo "ROLLBACK_FAILED: keep $backup" >&2
    fi
    rm -rf "${work:?}"
    exit "$result"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
cp -p "$init/rcS" "$work/backup"
original "$work/backup"
for name in ssh-on-demand.sh rcS; do
    cp "$stage/$name" "$work/$name"
    cmp -s "$stage/$name" "$work/$name"
done
cp "$stage/SHA256SUMS" "$work/sums"
chmod 700 "$work/ssh-on-demand.sh"
chmod 755 "$work/rcS"
mv "$work/backup" "$backup"
active=yes
mv "$work/sums" "$dir/ssh.sha256"
mv "$work/ssh-on-demand.sh" "$script"
cmp -s "$stage/ssh-on-demand.sh" "$script"
mv "$work/rcS" "$init/rcS"
cmp -s "$stage/rcS" "$init/rcS"
sync
active=no
echo SSH_ON_DEMAND_INSTALLED
