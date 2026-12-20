#!/bin/sh
# Run the real boot scripts with a fake /sys and log the order of the mocked drivers and services.
set -eu
etc=$(cd "$(dirname "$0")/../payload/etc" && pwd)
t=$(mktemp -d)
trap 'rm -rf "${t:?}"' EXIT
export T=$t PATH=$t/bin:$PATH
unset DOORVIEW_MODULE_DIR DOORVIEW_LCD_DELAY
init=$t/etc/init.d
dir=$t/etc/doorview
mem=$t/sys/module/goke_mem/parameters
mkdir -p "$init" "$dir" "$t/etc/doorview-lcd" "$mem" "$t/sys/module/syslink_poll/parameters" \
    "$t/bin" "$t/lib/modules/4.9.37" "$t/tmp" "$t/usr/share/openipc"
touch "$t/etc/hostname.auto" "$t/etc/sysctl.conf" "$t/cmdline"
echo gk > "$mem/allocator"
echo 64 > "$mem/dram"
echo 32 > "$mem/osmem"
echo anonymous,0,0x42000000,32M > "$mem/mmz"
for file in init.d/rcS init.d/S39doorview doorview/fast-video.sh; do
    sed -e "s|/tmp/|$t/tmp/|g" -e "s|/etc/|$t/etc/|g" -e "s|/sys/module/|$t/sys/module/|g" \
        -e "s|/usr/share/|$t/usr/share/|g" -e "s|/lib/|$t/lib/|g" -e "s|/proc/cmdline|$t/cmdline|g" \
        -e "s|/sys/bus/sdio/devices/mmc1:0001:1|$t/card|g" -e "s|/sbin/sysctl|$t/bin/sysctl|g" \
        -e "s|/usr/sbin/failsafe-rescue|$t/bin/failsafe-rescue|g" "$etc/$file" > "$t/etc/$file"
done
cat > "$t/bin/fw_printenv" <<'STUB'
#!/bin/sh
case "$2" in
    sensor) echo gc2053 ;;
    sensor_mclk) [ "$SCENARIO" != mclk ] || echo 24 ;;
    sensor_dvp) [ "$SCENARIO" != dvp ] || echo 1 ;;
esac
STUB
printf '#!/bin/sh\necho 4.9.37\n' > "$t/bin/uname"
printf '#!/bin/sh\necho gk7202v300\n' > "$t/bin/ipcinfo"
cat > "$t/bin/insmod" <<'STUB'
#!/bin/sh
module=${1##*/}
shift
echo "$module $*" >> "$T/args"
echo "$module" >> "$T/events"
case "$module" in
    syslink_poll.ko)
        reason=$REASON
        case "$SCENARIO" in
            overlap) ;;
            retry) if [ -f "$T/retry" ]; then touch "$T/card"; else reason=key; fi ;;
            *) touch "$T/card" ;;
        esac
        echo "$reason" > "$T/sys/module/syslink_poll/parameters/reason"
        ;;
    open_sys_config.ko) mkdir "$T/sys/module/open_sys_config" ;;
    open_osal.ko) [ "$SCENARIO" != overlap ] || touch "$T/card" ;;
esac
[ "$SCENARIO" != "$module" ]
STUB
cat > "$t/bin/rmmod" <<'STUB'
#!/bin/sh
[ "$1" = syslink_poll ] && [ -f "$T/tmp/doorview-early/board" ] || exit 1
touch "$T/retry"
STUB
cat > "$t/bin/stub" <<'STUB'
#!/bin/sh
name=${0##*/}
case "$name" in
    S41doorview-network)
        if [ "$SCENARIO" = overlap ]; then
            # Hold the network until the picture. Waiting for the network here would deadlock startup.
            i=0
            until grep -qx picture "$T/events"; do
                [ "$i" -lt 100 ] || { echo TIMEOUT >> "$T/events"; exit 1; }
                sleep 0.02
                i=$((i + 1))
            done
        fi
        ;;
    S97doorview-mqtt)
        if [ "$REASON" = pir ] && [ ! -f "$T/tmp/doorview-early/pending" ]; then echo MISSING >> "$T/events"; fi
        ;;
    service) name="service-$1" ;;
    S96doorview-lcd) echo "delay=${DOORVIEW_LCD_DELAY:-default}" >> "$T/events" ;;
    early-snap.sh)
        if [ "${1:-}" = --preview ]; then
            echo preview >> "$T/events"
            [ "$SCENARIO" != failed ] || exit 1
            echo PANEL_ENABLED
        else
            echo snapshot >> "$T/events"
        fi
        echo picture >> "$T/events"
        if [ "$SCENARIO" = overlap ] && [ "$REASON" != pir ]; then
            i=0
            until grep -qx S99rc.local "$T/events"; do
                [ "$i" -lt 100 ] || { echo TIMEOUT >> "$T/events"; exit 1; }
                sleep 0.02
                i=$((i + 1))
            done
        fi
        [ "$SCENARIO" != shown-then-error ] || exit 1
        ;;
esac
echo "$name" >> "$T/events"
STUB
for file in "$t/bin/ifup" "$t/bin/sysctl" "$t/bin/failsafe-rescue" "$dir/lcd-off-at-boot.sh" \
    "$dir/ssh-on-demand.sh" "$dir/early-snap.sh" "$t/etc/doorview-lcd/service" "$init/S02sysctl" \
    "$init/S30customizer" "$init/S31hostname" "$init/S41doorview-network" "$init/S70vendor" \
    "$init/S95majestic" "$init/S96doorview-lcd" "$init/S97doorview-mqtt" "$init/S99rc.local"; do
    cp "$t/bin/stub" "$file"
done
chmod +x "$t/bin/"* "$init/"*
fail() { echo "Boot $REASON/$SCENARIO: $*" >&2; cat "$t/events" >&2; exit 1; }
seen() { grep -Fxq "$1" "$t/events" || fail "missing $1"; }
never() { if grep -Fxq "$1" "$t/events"; then fail "unexpected $1"; fi; }
before() {
    awk -v a="$1" -v b="$2" '$0 == a && !x { x=NR } $0 == b && !y { y=NR } END { exit !(x && y && x < y) }' \
        "$t/events" || fail "expected $1 before $2"
}
boot() {
    export REASON=$1 SCENARIO=${2:-normal}
    rm -rf "${t:?}/tmp/doorview-early" "$t/sys/module/open_sys_config"
    rm -f "$t/card" "$t/retry"
    : > "$t/events"
    : > "$t/args"
    "$init/rcS"
    [ "$SCENARIO" != rescue ] || return 0
    i=0
    until grep -qxE 'service-start|S96doorview-lcd' "$t/events" &&
          { [ "$REASON" != wifi ] || grep -qx ssh-on-demand.sh "$t/events"; }; do
        [ "$i" -lt 150 ] || fail 'camera did not finish'
        i=$((i + 1))
        sleep 0.02
    done
    never TIMEOUT
    never MISSING
    seen S95majestic
    seen S99rc.local
    before S30customizer S41doorview-network
    before S31hostname S41doorview-network
    before S41doorview-network S97doorview-mqtt
    before syslink_poll.ko syslink_bg.ko
    grep -qx 'syslink_poll.ko bit_us=12' "$t/args" || fail 'bad handshake timing'
    [ "$REASON" = wifi ] || never ssh-on-demand.sh
}
for reason in pir key wifikey; do
    boot "$reason" overlap
    before sysctl syslink_poll.ko
    before syslink_poll.ko open_osal.ko
    before open_osal.ko syslink_bg.ko
    before open_openipc_frame_ts.ko open_isp.ko
    before open_isp.ko gk7205v200_vpss.ko
    before gk7205v200_venc.ko gk7205v200_jpege.ko
    before gk7205v200_jpege.ko picture
    before open_mipi_rx.ko picture
    before open_wdt.ko picture
    grep -qx 'open_osal.ko anony=1 mmz_allocator=gk mmz=anonymous,0,0x42000000,32M' "$t/args"
    grep -qx 'gk7205v200_venc.ko VencMaxChnNum=3' "$t/args"
    for module in gk7205v200_h264e gk7205v200_h265e gk7205v200_ive open_pwm open_sensor_spi open_adc open_cipher; do
        before picture "$module.ko"
        before "$module.ko" S95majestic
    done
    never S70vendor
    before picture S41doorview-network
    if [ "$reason" = pir ]; then
        seen lcd-off-at-boot.sh
        seen snapshot
        never open_sys_config.ko
        never preview
        seen delay=1
    else
        seen open_sys_config.ko
        never lcd-off-at-boot.sh
        never snapshot
        before preview service-dark
        before S99rc.local S95majestic
        before S95majestic service-start
        never S96doorview-lcd
    fi
done
echo 'ok   - first pictures overlap SDIO and precede the network, only the front button drives the panel'

for reason in wifi poweron unknown; do
    boot "$reason"
    before lcd-off-at-boot.sh S70vendor
    never open_sys_config.ko
    never preview
    never snapshot
    before S70vendor S95majestic
    seen delay=default
    [ "$reason" != wifi ] || seen ssh-on-demand.sh
done
boot key failed
before preview service-dark
before S95majestic S96doorview-lcd
boot key shown-then-error
seen service-dark
seen service-start
never S96doorview-lcd
boot pir retry
[ "$(grep -cx syslink_poll.ko "$t/events")" -eq 2 ]
before service-dark S70vendor
seen snapshot
never preview
for invalid in mclk dvp open_osal.ko open_isp.ko; do
    boot key "$invalid"
    before S70vendor S95majestic
    seen S96doorview-lcd
    never preview
done
echo 128 > "$mem/dram"
boot pir
before lcd-off-at-boot.sh S70vendor
never open_osal.ko
echo 64 > "$mem/dram"
touch "$t/usr/share/openipc/muxes.sh"
mkdir "$t/etc/sysctl.d"
boot key
before S02sysctl S30customizer
before S31hostname syslink_poll.ko
seen S70vendor
never preview
echo failsafe > "$t/cmdline"
boot key rescue
[ "$(cat "$t/events")" = failsafe-rescue ]
echo 'ok   - fallback, retry, wrong board, rescue and network-only SSH retain their separate paths'
