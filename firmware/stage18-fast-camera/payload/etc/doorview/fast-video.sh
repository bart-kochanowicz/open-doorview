#!/bin/sh
# The module set and options of load_goke on the 64 MiB GC2053 board. S70vendor remains the fallback.
set -eu
cd /lib/modules/4.9.37

board() {
    [ "${SENSOR:-}" = gc2053 ] && [ "$(uname -r)" = 4.9.37 ] || return 1
    [ "$(ipcinfo --chip-name)" = gk7202v300 ]
    [ -z "$(fw_printenv -n sensor_mclk 2>/dev/null)" ]
    [ "$(fw_printenv -n sensor_dvp 2>/dev/null)" != 1 ]
    mem=/sys/module/goke_mem/parameters
    read -r allocator < "$mem/allocator"
    read -r dram < "$mem/dram"
    read -r osmem < "$mem/osmem"
    read -r mmz < "$mem/mmz"
    [ "$allocator:$dram:$osmem:$mmz" = gk:64:32:anonymous,0,0x42000000,32M ]
    case "$1" in
        pir) sh /etc/doorview/lcd-off-at-boot.sh ;;
        wifikey|key) insmod extra/open_sys_config.ko chip=gk7202v300 sensors=gc2053 g_cmos_yuv_flag=0 board=demo ;;
        *) return 1 ;;
    esac
    insmod extra/open_hwrng.ko
    insmod extra/open_osal.ko anony=1 mmz_allocator="$allocator" mmz="$mmz"
    echo "$1" > /tmp/doorview-early/board
}

camera() {
    insmod goke/gk7205v200_base.ko
    insmod goke/gk7205v200_sys.ko
    insmod goke/gk7205v200_rgn.ko
    insmod goke/gk7205v200_vgs.ko max_vgs_job=20 max_vgs_node=20 max_vgs_task=20
    insmod goke/gk7205v200_vi.ko
    insmod extra/open_openipc_frame_ts.ko
    insmod extra/open_isp.ko
    insmod goke/gk7205v200_vpss.ko
    insmod goke/gk7205v200_chnl.ko
    insmod goke/gk7205v200_vedu.ko
    insmod goke/gk7205v200_rc.ko
    insmod goke/gk7205v200_venc.ko VencMaxChnNum=3
    insmod goke/gk7205v200_jpege.ko
    insmod extra/open_sensor_i2c.ko
    insmod extra/open_mipi_rx.ko
    insmod extra/open_wdt.ko
}

late() {
    insmod goke/gk7205v200_h264e.ko
    insmod goke/gk7205v200_h265e.ko
    insmod goke/gk7205v200_ive.ko save_power=0
    insmod extra/open_pwm.ko
    insmod extra/open_sensor_spi.ko
    insmod extra/open_adc.ko || echo "open_adc failed to load: no /dev/lsadc"
    insmod extra/open_cipher.ko || true
}

case "$1" in
    board) board "$2" ;;
    camera) camera ;;
    late) late ;;
    *) exit 2 ;;
esac
