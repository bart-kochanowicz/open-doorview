#!/bin/sh
# The installer and the rollback on a fake overlay; the boot script, the LCD hook and the LCD service with stubs.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
firmware=${FIRMWARE_DIR:-$here/..}
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
root=$work/root
dir=$root/etc/doorview
init=$root/etc/init.d
lcd=$root/etc/doorview-lcd
stage=$work/stage
bin=$work/bin
names='vo-live-30 service live-30.sh S96doorview-lcd rcS'
export DOORVIEW_ROOT=$root DOORVIEW_MOUNTS=$work/mounts DOORVIEW_FREE_KB=140 WORK=$work
mkdir -p "$dir" "$init" "$lcd" "$stage" "$bin"
old_files() {
    cp "$firmware/stage16-ssh-on-demand/payload/etc/init.d/rcS" "$init/"
    cp "$firmware/stage11-wake-preview/payload/etc/init.d/S96doorview-lcd" "$init/"
    cp "$firmware/stage2-lcd/payload/etc/doorview-lcd/service" "$firmware/stage2-lcd/payload/etc/doorview-lcd/live-30.sh" \
        "$firmware/stage2-lcd/payload/etc/doorview-lcd/vo-live-30" "$lcd/"
    chmod 755 "$init/"*
    chmod 600 "$lcd/"*
    chmod 700 "$lcd/vo-live-30"
}
new_files() { cp "$here/payload/etc/init.d/"* "$here/payload/etc/doorview-lcd/"* "$stage/"; }
target() { case "$1" in rcS|S96doorview-lcd) echo "$init/$1" ;; *) echo "$lcd/$1" ;; esac; }
old_files
new_files
(cd "$stage" && shasum -a 256 $names > SHA256SUMS)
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
    [ "$saved" = "$(state)" ] || { echo "Refusal changed the tree: $*" >&2; exit 1; }
}
original=$(state)
refuse env DOORVIEW_MOUNTS=/dev/null sh "$here/install.sh" "$stage"
refuse env DOORVIEW_FREE_KB=20 sh "$here/install.sh" "$stage"
refuse sh "$here/rollback.sh"
for name in $names; do
    touch "$dir/$name.before-light"
    refuse sh "$here/install.sh" "$stage"
    rm "${dir:?}/${name:?}.before-light"
    echo '# changed' >> "$(target "$name")"
    refuse sh "$here/install.sh" "$stage"
    old_files
    echo '# changed' >> "$stage/$name"
    refuse sh "$here/install.sh" "$stage"
    new_files
done
[ "$original" = "$(state)" ]
echo 'ok   - unsafe targets and changed files leave the tree untouched'
printf '#!/bin/sh\nexit 1\n' > "$bin/sync"
chmod +x "$bin/sync"
refuse env PATH="$bin:$PATH" sh "$here/install.sh" "$stage"
rm "${bin:?}/sync"
real_mv=$(command -v mv)
# The n-th move fails: while the backups are made, and while the files are replaced.
for nth in 1 2 3 4 5 6 7 8 9 10 11; do
    printf '#!/bin/sh\necho x >> "%s/moves"\n[ "$(wc -l < "%s/moves")" -ne %s ] || exit 1\nexec "%s" "$@"\n' \
        "$work" "$work" "$nth" "$real_mv" > "$bin/mv"
    chmod +x "$bin/mv"
    : > "$work/moves"
    refuse env PATH="$bin:$PATH" sh "$here/install.sh" "$stage"
done
rm "${bin:?}/mv"
echo 'ok   - a failure at any step of the install restores everything'
sh "$here/install.sh" "$stage" --check
[ "$original" = "$(state)" ]
sh "$here/install.sh" "$stage"
for name in $names; do cmp "$stage/$name" "$(target "$name")"; done
modes() { grep '^[0-7]* \./etc/.*/.*' | grep -v doorview/; }
[ "$(state | modes)" = "$(echo "$original" | modes)" ]
refuse sh "$here/install.sh" "$stage"
for name in $names; do
    echo '# changed' >> "$(target "$name")"
    refuse sh "$here/rollback.sh"
    cat "$stage/$name" > "$(target "$name")"
done
sh "$here/rollback.sh"
[ "$original" = "$(state)" ]
echo 'ok   - install and rollback restore the exact original tree and modes'

# The boot script: only a press of the button leaves the vendor driver free to light the LCD.
sed -e "s|/tmp/doorview-early|$work/early|g; s|/tmp/lcd-off.log|$work/lcd.log|g; s|/tmp/ssh.log|$work/ssh.log|g; s|/sys/module/syslink_poll/parameters/reason|$work/reason|g; s|/etc/doorview/|$dir/|g; s|/etc/init.d/|$init/|g; s|/etc/TZ|$work/TZ|g; s|/proc/cmdline|/dev/null|g" "$stage/rcS" > "$work/boot"
printf '#!/bin/sh\nexit 0\n' > "$bin/fw_printenv"
cp "$bin/fw_printenv" "$bin/ifup"
for script in "$dir/lcd-off-at-boot.sh" "$dir/early-snap.sh" "$dir/ssh-on-demand.sh" "$init/S70vendor" "$init/S95majestic" "$init/S96doorview-lcd"; do
    printf '#!/bin/sh\necho "%s" >> "%s"\n' "$(basename "$script")" "$work/order" > "$script"
    chmod +x "$script"
done
# A slow network: it ends only when the LCD hook has started, or after 3 s.
cat > "$init/S97doorview-mqtt" <<'STUB'
#!/bin/sh
i=0
while ! grep -q S96 "$WORK/order" && [ "$i" -lt 60 ]; do sleep 0.05; i=$((i + 1)); done
echo network >> "$WORK/order"
STUB
chmod +x "$bin/"* "$init/S97doorview-mqtt"
for reason in pir wifi poweron '' wifikey key; do
    echo "$reason" > "$work/reason"
    : > "$work/order"
    PATH="$bin:$PATH" sh "$work/boot" || :
    first=$(grep -v ssh-on-demand "$work/order" | head -n 1)
    case "$reason" in
        wifikey|key) [ "$first" = S70vendor ] && ! grep -q lcd-off "$work/order" || exit 1 ;;
        *) [ "$first" = lcd-off-at-boot.sh ] ;;
    esac
    [ "$(grep -cx S96doorview-lcd "$work/order")" -eq 1 ]
    lcd_then_network=$(grep -e S96 -e network "$work/order" | tr '\n' ' ')
    case "$reason" in
        wifikey|key) [ "$lcd_then_network" = 'S96doorview-lcd network ' ] ;;
        *) [ "$lcd_then_network" = 'network S96doorview-lcd ' ] ;;
    esac
    rm -rf "${work:?}/early"
done
echo 'ok   - the LCD stays dark on every wake-up except by the button, whose preview does not wait for the network'

# The LCD service against a fake GPIO. "locked" stands for a running preview.
gpio=$work/gpio13
mkdir -p "$gpio"
cat > "$bin/devmem" <<'STUB'
#!/bin/sh
case "$1" in
    0x120c0014) cat "$WORK/mux" ;;
    0x120b1080)
        [ ! -e "$WORK/no-register" ] || exec echo 0x00000000
        case "$(cat "$WORK/gpio13/direction")" in
            high) echo 0x00000020 ;;
            low) echo 0x00000000 ;;
            *) if [ "$(cat "$WORK/gpio13/value")" = 1 ]; then echo 0x00000020; else echo 0x00000000; fi ;;
        esac ;;
esac
STUB
cat > "$bin/flock" <<'STUB'
#!/bin/sh
[ "$2" != 9 ] || [ ! -e "$WORK/locked" ]
STUB
chmod +x "$bin/"*
echo 0x00001E02 > "$work/mux"
sed -e "s|/tmp/lcd-vo-test|$work/run|g; s|/sys/class/gpio/gpio13|$gpio|g" "$stage/service" > "$work/service"
service() { PATH="$bin:$PATH" sh "$work/service" "$@"; }
lit() { echo out > "$gpio/direction"; echo 1 > "$gpio/value"; }
lit
service dark
[ "$(cat "$gpio/value")" = 0 ]
lit
touch "$work/locked"
service dark
[ "$(cat "$gpio/value")" = 1 ]
rm "${work:?}/locked"
echo 'ok   - "dark" turns the light off, unless a preview owns it'
# No LCD files here, so the start fails after it took the pin over.
lit
if (export DOORVIEW_LCD_DIR="$work/none" DOORVIEW_LCD_LIT=yes; service start 2>/dev/null); then exit 1; fi
[ "$(cat "$gpio/direction")" = high ]
lit
if (export DOORVIEW_LCD_DIR="$work/none"; service start 2>/dev/null); then exit 1; fi
[ "$(cat "$gpio/value")" = 0 ]
echo 'ok   - only a start after the button keeps the light on'

# The hook: whatever fails after the button, the light goes off at the end.
printf '#!/bin/sh\n[ ! -e "$WORK/no-picture" ]\n' > "$bin/wget"
chmod +x "$bin/wget"
cat > "$work/fake-service" <<'STUB'
echo "service $1 ${DOORVIEW_LCD_LIT:-}" >> "$WORK/calls"
[ "$1" != start ] || [ ! -e "$WORK/no-service" ]
STUB
cat > "$work/fake-preview" <<'STUB'
echo preview >> "$WORK/calls"
[ ! -e "$WORK/shown" ] || echo PANEL_ENABLED
[ ! -e "$WORK/no-preview" ] || exit 1
# Without frames until the third try.
[ ! -e "$WORK/late" ] || [ "$(grep -c preview "$WORK/calls")" -ge 3 ]
STUB
hook() {
    : > "$work/calls"
    echo "$1" > "$work/reason"
    PATH="$bin:$PATH" DOORVIEW_LCD_SERVICE=$work/fake-service DOORVIEW_LCD_PREVIEW=$work/fake-preview \
        DOORVIEW_LCD_PREVIEW_LOG=$work/preview.log DOORVIEW_LCD_BOOT_LOG=$work/boot.log DOORVIEW_LCD_DELAY=0 \
        DOORVIEW_REASON_FILE=$work/reason DOORVIEW_LCD_WAIT_TENTHS=2 sh "$stage/S96doorview-lcd" start
    sleep 2
    tr '\n' ',' < "$work/calls"
}
for reason in wifikey key; do
    [ "$(hook $reason)" = 'service start yes,preview,service dark ,' ]
done
touch "$work/late"
[ "$(hook wifikey)" = 'service start yes,preview,preview,preview,service dark ,' ]
rm "${work:?}/late"
touch "$work/no-preview" "$work/shown"
[ "$(hook wifikey)" = 'service start yes,preview,service dark ,' ]
rm "${work:?}/shown"
[ "$(hook wifikey)" = "service start yes,$(printf 'preview,%.0s' 1 2 3 4 5 6 7 8)service dark ," ]
echo 'ok   - the preview is tried again until there is a picture, at most 8 times, and not after it was shown'
touch "$work/no-service"
[ "$(hook wifikey)" = 'service start yes,service dark ,' ]
touch "$work/no-picture"
[ "$(hook wifikey)" = 'service dark ,' ]
rm "${work:?}/no-picture" "${work:?}/no-service" "${work:?}/no-preview"
for reason in pir wifi poweron; do [ "$(hook $reason)" = 'service start ,' ]; done
echo 'ok   - after the button the light always goes off at the end; other wake-ups never light it'

# The preview on a lit LCD: dark while the pins and the video output start, lit with the frames, dark at the end.
run=$work/run
mkdir -p "$run" "$work/mux.d"
for pair in 48:1A30 4c:1120 50:1000 54:1A00 58:1120 5c:1120 60:1120 64:1120 68:1000 6c:1A00 70:1000 74:1000; do
    echo "0x0000${pair#*:}" > "$work/mux.d/0x112c00${pair%:*}"
done
mux_before=$(cat "$work/mux.d/"*)
mv "$bin/devmem" "$bin/devmem-gpio"
cat > "$bin/devmem" <<'STUB'
#!/bin/sh
case "$1" in 0x112c00*) ;; *) exec devmem-gpio "$@" ;; esac
[ $# -eq 3 ] || exec cat "$WORK/mux.d/$1"
echo "$3" > "$WORK/mux.d/$1"
echo "mux $(cat "$WORK/gpio13/value")" >> "$WORK/light"
STUB
cat > "$run/vo-live-30" <<'STUB'
#!/bin/sh
echo "vo $(cat "$WORK/gpio13/value")" >> "$WORK/light"
[ ! -e "$WORK/no-frames" ] || exit 1
echo 'Live frames ready: 0x00000000'
# Until the 30 s are over, or 20 s of real time.
i=0
while [ "$(grep -c picture "$WORK/light")" -lt 30 ] && [ "$i" -lt 400 ]; do
    /bin/sleep 0.05
    i=$((i + 1))
done
STUB
# "sleep 1" is one of the 30 s of the picture.
cat > "$bin/sleep" <<'STUB'
#!/bin/sh
[ "$1" != 1 ] || echo "picture $(cat "$WORK/gpio13/value")" >> "$WORK/light"
exec /bin/sleep 0.02
STUB
chmod +x "$bin/"* "$run/vo-live-30"
printf -- '-----BySingle CHN STATUS 1\n0 0 0 0 0 0 0 3 20 0 1 1 N\n' > "$work/umap"
sed -e "s|/tmp/lcd-vo-test|$run|g; s|/sys/class/gpio/gpio13|$gpio|g; s|/proc/umap/vo|$work/umap|g; s|LD_PRELOAD=|IGNORED=|" \
    "$stage/live-30.sh" > "$work/live"
for before in 0 1; do
    echo out > "$gpio/direction"
    echo "$before" > "$gpio/value"
    : > "$work/light"
    PATH="$bin:$PATH" sh "$work/live" > "$work/live.log" 2>&1
    grep -qx PANEL_ENABLED "$work/live.log"
    [ "$(sort "$work/light" | uniq -c | awk '{ print $1, $2, $3 }' | tr '\n' ',')" = '24 mux 0,30 picture 1,1 vo 0,' ]
    [ "$(cat "$gpio/value")" = 0 ] && [ "$mux_before" = "$(cat "$work/mux.d/"*)" ]
done
touch "$work/no-frames"
lit
if PATH="$bin:$PATH" sh "$work/live" > /dev/null 2>&1; then exit 1; fi
[ "$(cat "$gpio/value")" = 0 ] && [ "$mux_before" = "$(cat "$work/mux.d/"*)" ]
mv "$work/no-frames" "$work/no-register"
lit
if PATH="$bin:$PATH" sh "$work/live" > /dev/null 2>&1; then exit 1; fi
[ "$(cat "$gpio/value")" = 0 ]
echo 'ok   - the LCD is dark while the picture starts, lit with it and dark after it, also when it fails'
