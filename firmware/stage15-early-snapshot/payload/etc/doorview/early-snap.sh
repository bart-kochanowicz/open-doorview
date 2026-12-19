#!/bin/sh
# The PIR wake-up only. The daemon claims pending independently of camera startup and publishes snapshot.jpg, which
# first-snap puts there as soon as it has a good picture, before it shuts the camera pipeline down.
set -eu
umask 077
ulimit -c 0
cd /tmp/doorview-early
gpio=/sys/class/gpio/gpio8
[ "$(devmem 0x120c0000 32)" = 0x00001000 ] || exit 1
if [ ! -d "$gpio" ]; then
    echo 8 > /sys/class/gpio/export
    echo low > "$gpio/direction"
fi
[ "$(cat "$gpio/direction")" = out ] || exit 1
old=$(cat "$gpio/value")
trap 'echo "$old" > "$gpio/value"; rm -f snapshot-*.jpg seed' EXIT
trap 'exit 1' HUP INT TERM
echo 0 > "$gpio/value"
# The sensor's starting exposure, the same as FIRST_EXPOSURE in first-snap.c.
echo '15000 63488 1024 1024 930000 16875 6200' > seed
LD_LIBRARY_PATH=/etc/doorview-lcd timeout 6 /etc/doorview/first-snap \
    -n 28 -w 960 -h 540 -q 55 -e seed -a "$gpio/value" -o snapshot > frames.log 2>&1
