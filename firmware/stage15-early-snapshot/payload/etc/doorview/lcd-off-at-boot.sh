#!/bin/sh
# Preload the exact GK7202V300 board driver before S70vendor. Its amplifier enable is our LCD backlight.
set -eu
[ "${SENSOR:-}" = gc2053 ]
[ "$(uname -r)" = 4.9.37 ]
[ ! -d /sys/module/open_sys_config ]
src=/lib/modules/4.9.37/extra/open_sys_config.ko
echo "70a1093f4e330cf9c4def3073c3aa40db7890c91999a50a439d9f2f36b84ae3e  $src" | sha256sum -c - >/dev/null
dir=$(mktemp -d /tmp/lcd-off.XXXXXX)
file=$dir/open_sys_config.ko
trap 'rm -f "$file"; rmdir "$dir"' EXIT
cp "$src" "$file"
# amp_unmute_mux_gk7202v300, .text+0x1254: ORR r2,r2,#32 -> BIC r2,r2,#32.
printf '\302' | dd of="$file" bs=1 seek=4782 conv=notrunc 2>/dev/null
echo "bc0ffba79ab2e8e41d1cb882ef744d46d3b4c6598640a53dff9a184532fd621b  $file" | sha256sum -c - >/dev/null
insmod "$file" chip=gk7202v300 sensors=gc2053 g_cmos_yuv_flag=0 board=demo
