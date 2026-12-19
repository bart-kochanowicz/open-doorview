#!/bin/sh
# Exercise the exact installer on a fake overlay, including a failure after the boot hook was replaced.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
firmware=${FIRMWARE_DIR:-$here/..}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
root=$work/root
dir=$root/etc/doorview
init=$root/etc/init.d
stage=$work/stage
export DOORVIEW_ROOT=$root DOORVIEW_MOUNTS=$work/mounts DOORVIEW_FREE_KB=164
mkdir -p "$dir" "$init" "$stage" "$work/bin"
cp "$firmware/stage10-early-daemon/payload/etc/init.d/rcS" "$init/"
cp "$firmware/stage14-remote-wake/payload/etc/doorview/doorview-mqtt" "$dir/"
chmod 700 "$dir/doorview-mqtt"
printf 'snapshot=1\n' > "$dir/mqtt.conf"
cp "$here"/payload/etc/doorview/* "$here/payload/etc/init.d/rcS" "$stage/"
(cd "$stage" && shasum -a 256 doorview-mqtt first-snap lcd-off-at-boot.sh early-snap.sh rcS > SHA256SUMS)
printf 'overlay / overlay rw 0 0\n/dev/mtdblock5 /overlay jffs2 rw 0 0\n' > "$work/mounts"
state() {
    (cd "$root"; find . | sort | while read -r name; do
        stat -f '%Lp %N' "$name" 2>/dev/null || stat -c '%a %n' "$name"
        if [ -f "$name" ]; then shasum -a 256 "$name"; fi
    done)
}
refuse() {
    saved=$(state)
    if "$@" >/dev/null 2>&1; then echo "Unexpected success: $*" >&2; exit 1; fi
    [ "$saved" = "$(state)" ] || { echo "Refusal changed the tree" >&2; exit 1; }
}
install=$here/install.sh
rollback=$here/rollback.sh
original=$(state)
refuse env DOORVIEW_MOUNTS=/dev/null sh "$install" "$stage"
refuse env DOORVIEW_FREE_KB=40 sh "$install" "$stage"
refuse sh "$rollback"
touch "$dir/first-snap"
refuse sh "$install" "$stage"
rm "$dir/first-snap"
cp "$stage/SHA256SUMS" "$work/manifest"
sed '1d' "$work/manifest" > "$stage/SHA256SUMS"
refuse sh "$install" "$stage"
cp "$work/manifest" "$stage/SHA256SUMS"
echo broken >> "$stage/rcS"
refuse sh "$install" "$stage"
cp "$here/payload/etc/init.d/rcS" "$stage/"
echo 'ok   - unsafe targets and incomplete packages leave the tree untouched'
printf '#!/bin/sh\nexit 1\n' > "$work/bin/sync"
chmod +x "$work/bin/sync"
refuse env PATH="$work/bin:$PATH" sh "$install" "$stage"
echo 'ok   - failure after hook replacement restores every file and mode'
sh "$install" "$stage" --check
[ "$original" = "$(state)" ]
sh "$install" "$stage"
for name in first-snap early-snap.sh lcd-off-at-boot.sh doorview-mqtt; do
    cmp "$stage/$name" "$dir/$name"
    [ -x "$dir/$name" ]
done
cmp "$stage/rcS" "$init/rcS"
refuse sh "$install" "$stage"
echo broken >> "$dir/before-snapshot/rcS"
refuse sh "$rollback"
cp -p "$firmware/stage10-early-daemon/payload/etc/init.d/rcS" "$dir/before-snapshot/"
sh "$rollback"
[ "$original" = "$(state)" ]
echo 'ok   - install and rollback restore the exact original tree'

# Use the shipped scripts with a private GPIO directory, fake capture and fake init services.
mkdir "$work/gpio8"
echo out > "$work/gpio8/direction"
echo 0 > "$work/gpio8/value"
printf '#!/bin/sh\necho 0x00001000\n' > "$work/bin/devmem"
printf '#!/bin/sh\nsleep 0.02\n' > "$work/bin/usleep"
printf '#!/bin/sh\nshift; exec "$@"\n' > "$work/bin/timeout"
cat > "$work/bin/first-snap" <<'STUB'
#!/bin/sh
echo '  ae: luma 128,'
echo "  ae: luma $LIGHT,"
echo "  ae: luma $LIGHT,"
printf 'first' > frame-1.jpg
printf 'settled' > frame-10.jpg
sleep 0.4
cat ../gpio8/value > pin
exit "$STATUS"
STUB
chmod +x "$work/bin/"*
sed -e "s|/tmp/doorview-early|$work/early|g; s|/sys/class/gpio|$work|g; s|/etc/doorview/first-snap|$work/bin/first-snap|g; s|/proc/uptime|/dev/null|g" "$stage/early-snap.sh" > "$work/early.sh"
for scenario in dim normal bright failed; do
    mkdir "$work/early"
    case "$scenario" in
        dim) light=12; pin=1; frame=settled ;;
        normal) light=45; pin=0; frame=first ;;
        bright) light=120; pin=0; frame=settled ;;
        failed) light=12; pin=1; frame=none ;;
    esac
    status=0
    [ "$scenario" != failed ] || status=1
    rc=0
    PATH="$work/bin:$PATH" LIGHT=$light STATUS=$status sh "$work/early.sh" >/dev/null || rc=$?
    [ "$rc" = "$status" ]
    [ "$(cat "$work/early/pin")" = "$pin" ]
    [ "$(cat "$work/gpio8/value")" = 0 ]
    if [ "$scenario" = failed ]; then
        [ ! -e "$work/early/snapshot.jpg" ]
    else
        [ "$(cat "$work/early/snapshot.jpg")" = "$frame" ]
    fi
    [ ! -e "$work/early/frame-1.jpg" ] && [ ! -e "$work/early/frame-10.jpg" ] || exit 1
    rm -rf "$work/early"
done
echo 'ok   - exposure selection, IR, pin restoration and capture failure'

# A failed capture must still bring up Majestic. Only a PIR boot creates a claim.
sed -e "s|/tmp/doorview-early|$work/early|g; s|/tmp/lcd-off.log|$work/lcd.log|g; s|/sys/module/syslink_poll/parameters/reason|$work/reason|g; s|/etc/doorview/|$dir/|g; s|/etc/init.d/|$init/|g; s|/etc/TZ|$work/TZ|g; s|/proc/cmdline|/dev/null|g" "$stage/rcS" > "$work/boot"
printf '#!/bin/sh\nexit 0\n' > "$work/bin/fw_printenv"
cp "$work/bin/fw_printenv" "$work/bin/ifup"
chmod +x "$work/bin/fw_printenv" "$work/bin/ifup"
for script in "$dir/lcd-off-at-boot.sh" "$dir/early-snap.sh" "$init/S70vendor" "$init/S95majestic" "$init/S99rc.local"; do
    printf '#!/bin/sh\necho "%s" >> "%s"\n' "$(basename "$script")" "$work/order" > "$script"
    chmod +x "$script"
done
echo 'exit 1' >> "$dir/early-snap.sh"
for reason in pir wifi poweron key wifikey; do
    echo "$reason" > "$work/reason"
    : > "$work/order"
    PATH="$work/bin:$PATH" sh "$work/boot"
    if [ "$reason" = pir ]; then
        [ -f "$work/early/pending" ]
        [ "$(cat "$work/order")" = "$(printf 'lcd-off-at-boot.sh\nS70vendor\nearly-snap.sh\nS95majestic\nS99rc.local')" ]
        rm -rf "$work/early"
    else
        [ ! -e "$work/early" ]
        [ "$(cat "$work/order")" = "$(printf 'lcd-off-at-boot.sh\nS70vendor\nS95majestic\nS99rc.local')" ]
    fi
done
echo 'ok   - only PIR captures early and Majestic starts even on failure'
