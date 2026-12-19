#!/bin/sh
# The PIR wake-up only. The daemon claims pending independently of camera startup.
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
trap 'echo "$old" > "$gpio/value"; rm -f frame-*.jpg seed' EXIT
trap 'exit 1' HUP INT TERM
echo 0 > "$gpio/value"
echo '33274 13600 1072 1100 999294 16875 1493' > seed
LD_LIBRARY_PATH=/etc/doorview-lcd timeout 6 /etc/doorview/first-snap -n 10 -w 960 -h 540 -q 55 -e seed -o frame > frames.log 2>&1 &
capture=$!
sleep 0.15
# Ignore the first sample, which can still be the ISP default (128).
for i in $(seq 1 50); do
    kill -0 "$capture" 2>/dev/null || break
    if awk '/^  ae: luma / { n++; if (n > 1 && n <= 3 && $3 ~ /^[0-9]+,$/ && $3+0 < 24) dark++ } END { exit !(dark == 2) }' frames.log; then
        echo 1 > "$gpio/value"
        echo "IR $(cat "$gpio/value") $(cat /proc/uptime)"
        break
    fi
    usleep 20000
done
wait "$capture"
# Prefer the first frame if the initial exposure was usable. Give IR and AE time to settle otherwise.
frame=10
if awk '/^  ae: luma / { n++; if (n == 2 && $3+0 >= 24 && $3+0 <= 90) ok=1 } END { exit !ok }' frames.log; then
    frame=1
fi
echo "frame $frame"
sha256sum "frame-$frame.jpg"
mv "frame-$frame.jpg" snapshot.jpg
