#!/bin/sh
# Offline-only experiment for the 8 MiB NOR unit. No rootfs, bootloader, credentials or installation step.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
repo=$(dirname "$here")
cd "$repo"
if [ ! -f build/out/kernel/syslink_net_irq.ko ] || [ ! -f build/src/linux/.config ] ||
    ! docker image inspect open-doorview-build >/dev/null 2>&1; then
    sh tools/build.sh
fi
out=$repo/build/fast-kernel
mkdir -p "$out"
rm -f "$out/experimental.uImage" "$out/SHA256SUMS"
docker build -q -t open-doorview-kernel - <<'DOCKER'
FROM open-doorview-build
RUN apt-get update && apt-get install -y --no-install-recommends u-boot-tools zopfli && rm -rf /var/lib/apt/lists/*
DOCKER
docker run --rm --network none -v "$repo:/repo:ro" -v "$out:/out" open-doorview-kernel sh /repo/tools/build/fast-kernel.sh
