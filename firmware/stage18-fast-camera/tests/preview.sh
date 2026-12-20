#!/bin/sh
# Exercise both LCD owners without touching GPIO, the sensor or the display.
set -eu
etc=$(cd "$(dirname "$0")/../payload/etc" && pwd)
t=$(mktemp -d)
trap 'rm -rf "${t:?}"' EXIT
export T=$t PATH=$t/bin:$PATH
mkdir -p "$t/bin" "$t/early" "$t/lcd" "$t/gpio/gpio8" "$t/gpio/gpio13" "$t/regs" "$t/before"
# BusyBox ash may run sleep internally. Only shorten the display timer and keep vendor libraries out of the stub.
for file in doorview/early-snap.sh doorview-lcd/live-30.sh; do
    sed -e "s|/tmp/doorview-early|$t/early|g" -e "s|/tmp/lcd-vo-test|$t/lcd|g" \
        -e "s|/sys/class/gpio|$t/gpio|g" -e "s|/etc/doorview-lcd|$t/bin|g" -e "s|/etc/doorview/|$t/bin/|g" \
        -e "s|/proc/umap/vo|$t/status|g" -e "s|/proc/uptime|$t/uptime|g" \
        -e 's|^    sleep 1$|    /bin/sleep 0.01|' -e '/^    LD_PRELOAD=/d' \
        -e "s|-c /dev/vo|-f $t/vo|g" "$etc/$file" > "$t/bin/${file##*/}"
done
printf '1.0 0.1\n' > "$t/uptime"
echo out > "$t/gpio/gpio8/direction"
echo out > "$t/gpio/gpio13/direction"
for offset in 74 70 6c 68 58 5c 60 64 50 4c 54 48; do
    case "$offset" in
        48) value=0x00001A30 ;;
        4c|58|5c|60|64) value=0x00001120 ;;
        54|6c) value=0x00001A00 ;;
        *) value=0x00001000 ;;
    esac
    echo "$value" > "$t/before/0x112c00$offset"
done
cp "$t/before/"* "$t/regs/"
cat > "$t/bin/devmem" <<'STUB'
#!/bin/sh
set -eu
case "$1" in
    0x120c0000) echo 0x00001000 ;;
    0x120b1080)
        [ "$(cat "$T/gpio/gpio13/value")" = 1 ] || exit 1
        echo lit >> "$T/events"
        echo 0x00000020 ;;
    0x112c00*)
        if [ "$#" = 2 ]; then
            cat "$T/regs/$1"
        else
            [ "$(cat "$T/gpio/gpio13/value")" = 0 ] || echo lit-during-mux >> "$T/events"
            echo write >> "$T/events"
            echo "$3" > "$T/regs/$1"
            if [ "$CASE" = broken-write ] && [ "$1:$3" = 0x112c0058:0x00001005 ]; then exit 1; fi
        fi ;;
    *) exit 2 ;;
esac
STUB
cat > "$t/bin/first-snap" <<'STUB'
#!/bin/sh
set -eu
[ -s seed ] && [ "$(cat "$T/gpio/gpio8/value")" = 0 ] || exit 1
echo 1 > "$T/gpio/gpio8/value"
if [ "$1" != -l ]; then
    [ "$CASE" != camera-error ] || exit 1
    echo jpeg > snapshot.jpg
    exit 0
fi
[ -e preview.running ]
for n in $(seq 1 400); do
    [ ! -e preview.stop ] || exit 1
    [ ! -e preview.pins ] || break
    /bin/sleep 0.01
done
[ -e preview.pins ] || exit 1
[ "$(cat "$T/gpio/gpio13/value")" = 0 ]
echo image > preview.frame
[ "$CASE" = no-picture ] || echo PREVIEW_READY
if [ "$CASE" = no-picture ] || [ "$CASE" = no-scanout ]; then /bin/sleep 0.15; exit 1; fi
for n in $(seq 1 400); do
    [ ! -e preview.stop ] || exit 0
    /bin/sleep 0.01
done
exit 1
STUB
cat > "$t/bin/timeout" <<'STUB'
#!/bin/sh
[ "$1" = -k ] && [ "$2" = 2 ] || exit 1
shift 3
exec "$@"
STUB
cat > "$t/lcd/vo-live-30" <<'STUB'
#!/bin/sh
echo 'Live frames ready: 0x00000000'
/bin/sleep 1.5
STUB
printf '#!/bin/sh\n[ "$1" = dark ] && echo 0 > "$T/gpio/gpio13/value"\n' > "$t/bin/service"
printf '#!/bin/sh\n[ "$CASE" != no-vo ] && touch "$T/vo"\n' > "$t/bin/insmod"
printf '#!/bin/sh\nexit 0\n' > "$t/bin/flock"
chmod +x "$t/bin/"* "$t/lcd/vo-live-30"
reset_panel() {
    export CASE=$1
    : > "$t/events"
    echo 0 > "$t/gpio/gpio8/value"
    echo 1 > "$t/gpio/gpio13/value"
    printf '%s\n' '-----BySingle CHN STATUS 1' '0 0 0 0 0 0 0 3 0 0 0 1' > "$t/status"
    rm -f "$t/vo"
}
restored() {
    [ "$(cat "$t/gpio/gpio8/value")" = 0 ]
    [ "$(cat "$t/gpio/gpio13/value")" = 0 ]
    [ -z "$(find "$t/early" -name 'preview.*' -print)" ]
    [ ! -e "$t/early/seed" ]
    if grep -qx lit-during-mux "$t/events"; then exit 1; fi
    diff -r "$t/regs" "$t/before"
}
reset_panel ok
sh "$t/bin/early-snap.sh" --preview > "$t/log" 2>&1
grep -qx PANEL_ENABLED "$t/log"
grep -qx 'PANEL_DISABLED (seconds=30)' "$t/log"
grep -qx lit "$t/events"
restored
for error in no-vo broken-write no-picture no-scanout wrong-mux; do
    reset_panel "$error"
    case "$error" in
        no-scanout) sed '2s/ 1$/ 0/' "$t/status" > "$t/tmp"; mv "$t/tmp" "$t/status" ;;
        wrong-mux) echo 0x55555555 > "$t/regs/0x112c0048" ;;
    esac
    if sh "$t/bin/early-snap.sh" --preview > "$t/log" 2>&1; then echo "Unexpected success: $error"; exit 1; fi
    if grep -qx lit "$t/events" || grep -qx PANEL_ENABLED "$t/log"; then echo "Panel lit on $error"; exit 1; fi
    if [ "$error" = wrong-mux ]; then
        [ ! -s "$t/events" ]
        cp "$t/before/0x112c0048" "$t/regs/"
    fi
    restored
done
echo 'ok   - no backlight before a usable frame and active scanout, even after camera or pin failures'
reset_panel normal
sh "$t/bin/live-30.sh" > "$t/log" 2>&1
grep -qx PANEL_ENABLED "$t/log"
restored
reset_panel pir
echo 0 > "$t/gpio/gpio13/value"
sh "$t/bin/early-snap.sh"
[ -s "$t/early/snapshot.jpg" ]
[ ! -s "$t/events" ]
restored
export CASE=camera-error
if sh "$t/bin/early-snap.sh"; then exit 1; fi
restored
echo 'ok   - regular preview still works, PIR leaves the panel dark and restores IR even on failure'
