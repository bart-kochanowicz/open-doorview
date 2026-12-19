#!/bin/sh
# SSH for a camera without a UART cable: keys only, no forwarding, idle sessions end after 15 minutes. An open session
# keeps the camera awake; after the last one the camera sleeps as usual, so a forgotten terminal cannot drain the battery.
set -eu
awake=/tmp/doorview-stay-awake
keys=/etc/dropbear/authorized_keys
host=/etc/dropbear/dropbear_ed25519_host_key
[ -s "$keys" ] && [ -s "$host" ] || { echo 'SSH is not configured'; exit 0; }
dropbear -s -j -k -p 22 -K 60 -I 900 -r "$host"
echo 'SSH started'
held=no
while sleep 3; do
    if netstat -tn | awk '$4 ~ /:22$/ && $6 == "ESTABLISHED" { open = 1 } END { exit !open }'; then
        # A file that someone else made is not ours to remove.
        if [ "$held" = no ] && [ ! -e "$awake" ]; then
            : > "$awake"
            held=yes
        fi
    elif [ "$held" = yes ]; then
        rm -f "${awake:?}"
        held=no
    fi
done
