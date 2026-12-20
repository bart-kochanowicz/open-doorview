#!/bin/sh
# The PIR picture or a button preview. Only one owner of the ISP and the IR-cut filter at a time.
set -eu
umask 077
ulimit -c 0
cd /tmp/doorview-early
gpio=/sys/class/gpio/gpio8
[ "$(devmem 0x120c0000 32)" = 0x00001000 ]
if [ ! -d "$gpio" ]; then
    echo 8 > /sys/class/gpio/export
    echo low > "$gpio/direction"
fi
[ "$(cat "$gpio/direction")" = out ]
old=$(cat "$gpio/value")
case "$old" in 0|1) ;; *) exit 1 ;; esac
cleanup() {
    echo "$old" > "$gpio/value"
    rm -f snapshot-*.jpg seed preview.tmp preview.frame preview.stop preview.pins preview.running
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
echo 0 > "$gpio/value"
# FIRST_EXPOSURE in first-snap.c.
echo '15000 63488 1024 1024 930000 16875 6200' > seed
case "${1:-}" in
    --preview)
        : > preview.running
        sh /etc/doorview-lcd/service dark
        [ -c /dev/vo ] || insmod /etc/doorview-lcd/vo.ko
        [ -c /dev/vo ]
        sh /etc/doorview-lcd/live-30.sh --early
        ;;
    '')
        LD_LIBRARY_PATH=/etc/doorview-lcd timeout -k 2 6 /etc/doorview/first-snap \
            -n 28 -w 960 -h 540 -q 55 -e seed -a "$gpio/value" -o snapshot > frames.log 2>&1
        ;;
    *) exit 2 ;;
esac
