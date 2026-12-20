#!/bin/sh
# No device access: the installer on a fake root, then the start script with stub drivers.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
firmware=${FIRMWARE_DIR:-$here/..}
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
root=$work/root
dir=$root/etc/doorview
init=$root/etc/init.d
stage=$work/stage
bin=$work/bin
name=S41doorview-network
hook=$init/$name
backup=$dir/$name.before-recover
install=$here/install.sh
rollback=$here/rollback.sh
export DOORVIEW_ROOT=$root DOORVIEW_MOUNTS=$work/mounts DOORVIEW_FREE_KB=100
mkdir -p "$dir" "$init" "$stage" "$bin"
cp "$firmware/stage8-fast-boot/payload/etc/init.d/$name" "$firmware/stage18-fast-camera/payload/etc/init.d/rcS" "$init/"
chmod 755 "$init/"*
cp "$here/payload/etc/init.d/$name" "$stage/"
printf 'overlay / overlay rw,relatime 0 0\n/dev/mtdblock5 /overlay jffs2 rw 0 0\n' > "$work/mounts"
fail() { echo "FAIL - $*" >&2; exit 1; }
state() {
    python3 - "$root" <<'PY'
import hashlib, sys, os
from pathlib import Path
for p in sorted(Path(sys.argv[1]).rglob("*")):
    st = p.lstat()
    data = os.readlink(p) if p.is_symlink() else hashlib.sha256(p.read_bytes()).hexdigest() if p.is_file() else "-"
    print(p, oct(st.st_mode), st.st_nlink, data)
PY
}
refuse() {
    saved=$(state)
    if "$@" >/dev/null 2>&1; then fail "unexpected success: $*"; fi
    [ "$saved" = "$(state)" ] || fail "a refusal changed the tree: $*"
}
original=$(state)
refuse sh "$rollback"
refuse sh "$install" "$stage" --chek
refuse env DOORVIEW_MOUNTS=/dev/null sh "$install" "$stage"
refuse env DOORVIEW_FREE_KB=31 sh "$install" "$stage"
for bad in /etc /etc/doorview "/etc/init.d/$name"; do
    { cat "$work/mounts"; echo "tmpfs $bad tmpfs rw 0 0"; } > "$work/bad"
    refuse env DOORVIEW_MOUNTS="$work/bad" sh "$install" "$stage"
done
sed 's/jffs2 rw/jffs2 ro/' "$work/mounts" > "$work/bad"
refuse env DOORVIEW_MOUNTS="$work/bad" sh "$install" "$stage"
mkdir "$backup"
refuse sh "$install" "$stage"
rmdir "$backup"
for path in "$hook" "$init/rcS" "$stage/$name"; do
    mv "$path" "$work/saved"
    echo changed > "$path"
    refuse sh "$install" "$stage" --check
    refuse sh "$install" "$stage"
    ln -sf "$work/saved" "$path"
    refuse sh "$install" "$stage"
    mv -f "$work/saved" "$path"
done
[ "$(sh "$install" "$stage" --check)" = WIFI_RECOVER_READY ]
[ "$original" = "$(state)" ] || fail 'check changed the tree'
echo 'ok   - check is read-only, and a wrong mount, file, hash or free space refuses without changes'

# Fail the nth call of one tool.
fault() {
    shim=$work/shim-$1-$2
    mkdir "$shim"
    cat > "$shim/$1" <<STUB
#!/bin/sh
echo x >> "$shim/calls"
[ "\$(wc -l < "$shim/calls")" -ne "$2" ] || exit 1
exec "$(command -v "$1")" "\$@"
STUB
    chmod +x "$shim/$1"
}
for step in 'ln 1' 'mv 1' 'sync 1' 'sync 2'; do
    fault ${step% *} ${step#* }
    refuse env PATH="$shim:$PATH" sh "$install" "$stage"
    [ -s "$shim/calls" ] || fail "the fault was not reached: $step"
done
echo 'ok   - a failed link, move or sync restores the exact tree'

sh "$install" "$stage" > /dev/null
cmp "$stage/$name" "$hook"
[ -x "$hook" ] || fail 'the hook is not executable'
refuse sh "$install" "$stage"
echo changed >> "$hook"
refuse sh "$rollback"
cat "$stage/$name" > "$hook"
mv "$backup" "$work/saved"
echo changed > "$backup"
refuse sh "$rollback"
mv -f "$work/saved" "$backup"
fault rm 1
if env PATH="$shim:$PATH" sh "$rollback" >/dev/null 2>&1; then fail 'an interrupted rollback reported success'; fi
[ "$hook" -ef "$backup" ] || fail 'the interrupted rollback did not put the old file back'
sh "$rollback" > /dev/null
[ "$original" = "$(state)" ] || fail 'the rollback is not exact'
echo 'ok   - a changed installation or backup is protected, and the rollback is exact and can be resumed'

# The start script. sleep only records its argument; devmem and dmesg read files.
for tool in insmod rmmod ip; do
    cat > "$bin/$tool" <<'STUB'
#!/bin/sh
echo "${0##*/} $*" >> "$LOG"
case "${0##*/} ${1##*/}" in
    'insmod syslink_net'*) mkdir -p "$DOORVIEW_SYS_MODULE/syslink_net/parameters" ;;
esac
STUB
done
printf '#!/bin/sh\n[ "$1" = 0.1 ] && echo tick >> "$LOG" || echo "sleep $1" >> "$LOG"\n' > "$bin/sleep"
printf '#!/bin/sh\ncat "$CASE/dmesg"\n' > "$bin/dmesg"
printf '#!/bin/sh\n[ "$1" = 0x41f20000 ] && cat "$CASE/count"\n' > "$bin/devmem"
chmod +x "$bin/"*
ports() { for p in "$@"; do echo "[    1.9] syslink_sdio: port=$p confirmed, ack result=0"; done; }
start() { # $1 = boot counter, $2 = wake-up reason; the kernel log comes from stdin
    CASE=$(mktemp -d "$work/case.XXXXXX")
    mkdir -p "$CASE/sys/syslink_bg" "$CASE/sys/syslink_poll/parameters" "$CASE/etc"
    cat > "$CASE/dmesg"
    [ -z "$1" ] || echo "$1" > "$CASE/count"
    echo "$2" > "$CASE/sys/syslink_poll/parameters/reason"
    printf '%0128d\n' 0 > "$CASE/etc/station.hex"
    echo 192.0.2.10/24 > "$CASE/etc/address"
    echo 02:00:00:00:00:01 > "$CASE/etc/mac"
    touch "$CASE/etc/syslink_net_irq.ko"
    LOG=$CASE/log
    : > "$LOG"
    export CASE LOG
    result=0
    DOORVIEW_MODULE_DIR=$CASE/etc DOORVIEW_SYS_MODULE=$CASE/sys PATH=$bin:$PATH \
        sh "$here/payload/etc/init.d/$name" start > "$CASE/out" 2>&1 || result=$?
    sleep 0.3 # the restart runs in the background
}
restarts() { # $1 = expected delay
    [ "$result" -ne 0 ] || fail 'a failed start reported success'
    [ "$(grep -v tick "$LOG")" = "sleep $1
rmmod syslink_bg" ] || fail "expected a restart after $1 s: $(grep -v tick "$LOG")"
    [ "$(grep -c tick "$LOG")" -eq 30 ] || fail 'the wait for the handshake is not 3 s'
}
# Not in a pipe: start sets variables.
ports 2 3 0 > "$work/good"
ports 2 3 > "$work/bad-ports"
start 0xB0010001 pir < "$work/good"
[ "$result" -eq 0 ] && grep -q 'insmod .*syslink_net_irq.ko' "$LOG" || fail 'a good start does not load the driver'
if grep -q '^sleep\|tick' "$LOG"; then fail 'a good start waited or planned a restart'; fi
echo 'ok   - a good start loads the network driver at once'
for reason in pir wifi poweron timer ''; do
    start 0xB0010001 "$reason" < "$work/bad-ports"
    restarts 0
done
for reason in wifikey key; do
    start 0xB0010001 "$reason" < "$work/bad-ports"
    restarts 35
done
echo 'ok   - the first failure restarts at once, after a button press only when the preview has ended'
for count in 0xB0010002 0xB0010003 0x00000000 ''; do
    for reason in pir key poweron; do
        start "$count" "$reason" < "$work/bad-ports"
        restarts 300
    done
done
echo 'ok   - a repeated failure or an unreadable counter waits five minutes'
