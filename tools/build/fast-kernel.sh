#!/bin/sh
# Run by tools/build-fast-kernel.sh, in a case-sensitive build tree separate from the stock module build.
set -eu
. /repo/tools/pins.sh
src=/repo/build/src/linux
export ARCH=arm CROSS_COMPILE=arm-linux-gnueabi- KBUILD_BUILD_VERSION=1
export KBUILD_BUILD_USER=doorview KBUILD_BUILD_HOST=build SOURCE_DATE_EPOCH=1797724800
KBUILD_BUILD_TIMESTAMP=$(date -u -d "@$SOURCE_DATE_EPOCH")
export KBUILD_BUILD_TIMESTAMP
mkdir /tmp/kernel
cd /tmp/kernel
git -c safe.directory="$src" -C "$src" archive "$LINUX_COMMIT" | tar xf -
cp "$src/.config" .config
echo "5ef47d63a52f044f42eccf15a1b4e8a45c79efeda4df7dc87d0ccc29b3e3b89b  .config" | sha256sum -c -
# Preserve FS_POSIX_ACL (a different struct inode breaks modules). This unit uses SPI NOR and custom SDIO.
scripts/config -d KERNEL_XZ -e KERNEL_GZIP -d NETWORK_FILESYSTEMS -d ROOT_NFS -d IP_PNP \
    -m CFG80211 -m BRIDGE -d MTD_NAND -d MTD_UBI -d UBIFS_FS -d YAFFS_FS -d USB_SUPPORT \
    -d GOKE_FEMAC -d MDIO_GOKE_FEMAC -d PHY_GOKE_USBP2 -e TMPFS_POSIX_ACL -d BLK_DEV_RAM \
    -d BLK_DEV_LOOP -d ETHERNET -d NET_VENDOR_GOKE
# Tighter gzip at build time, the regular Linux inflater at boot.
sed -i 's|cat $(filter-out FORCE,$^) [|] gzip -n -f -9 > $@|cat $(filter-out FORCE,$^) > $@.tmp \&\& zopfli --gzip -c --i8 $@.tmp > $@|' scripts/Makefile.lib
grep -q 'zopfli --gzip' scripts/Makefile.lib
make -s olddefconfig
echo "18fe12ad6ffd202ec22b6dc3318a12cec437d2ba389471e1363fcb57e2041349  .config" | sha256sum -c -
make -s -j4 zImage gk7202v300-demb.dtb
[ "$(cat include/config/kernel.release)" = 4.9.37 ]
# Check the layouts used by the available driver sources against their stock builds.
for driver in syslink-handshake syslink-net-poll syslink-net-irq; do
    mkdir "/tmp/$driver"
    cp /repo/firmware/kernel/"$driver"/* "/tmp/$driver/"
    make -s M="/tmp/$driver" modules
done
stock=/repo/build/out/kernel
cmp /tmp/syslink-handshake/syslink_poll.ko "$stock/syslink_poll.ko"
cmp /tmp/syslink-handshake/syslink_bg.ko "$stock/syslink_bg.ko"
cmp /tmp/syslink-net-poll/syslink_net.ko "$stock/syslink_net.ko"
cmp /tmp/syslink-net-irq/syslink_net.ko "$stock/syslink_net_irq.ko"
cp .config /out/kernel.config
cp Module.symvers /out/
cd arch/arm/boot
echo "b88c66a69b4724a6d2b9cb80450cdd69507149548bbfb00ba05a646e6efc8859  dts/gk7202v300-demb.dtb" | sha256sum -c -
cat zImage dts/gk7202v300-demb.dtb > /tmp/boot
mkimage -A arm -O linux -T kernel -C none -a 0x40008000 -e 0x40008000 -n Linux-4.9.37-gk7202v300 \
    -d /tmp/boot /tmp/uImage
python3 /repo/tools/build/check-kernel.py /tmp/uImage Image
cp /tmp/uImage /out/experimental.uImage
cd /out
sha256sum kernel.config experimental.uImage > SHA256SUMS
cat SHA256SUMS
echo 'Experimental kernel. Run on one camera; no stage installs it.'
