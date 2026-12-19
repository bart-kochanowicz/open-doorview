#!/bin/sh
# The installer, the rollback and configure.sh on a fake overlay; the boot script and the SSH script with stubs.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
firmware=${FIRMWARE_DIR:-$here/..}
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
root=$work/root
dir=$root/etc/doorview
init=$root/etc/init.d
stage=$work/stage
bin=$work/bin
export DOORVIEW_ROOT=$root DOORVIEW_MOUNTS=$work/mounts DOORVIEW_FREE_KB=140
mkdir -p "$dir" "$init" "$root/etc/dropbear" "$stage" "$bin"
cp "$firmware/stage15-early-snapshot/payload/etc/init.d/rcS" "$init/"
cp "$here/payload/etc/doorview/ssh-on-demand.sh" "$here/payload/etc/init.d/rcS" "$stage/"
(cd "$stage" && shasum -a 256 ssh-on-demand.sh rcS > SHA256SUMS)
printf 'overlay / overlay rw 0 0\n/dev/mtdblock5 /overlay jffs2 rw 0 0\n' > "$work/mounts"
state() {
    (cd "$root"; find . | sort | while read -r name; do
        stat -f '%Lp %N' "$name" 2>/dev/null || stat -c '%a %n' "$name"
        if [ -f "$name" ]; then shasum -a 256 "$name"; fi
    done)
}
refuse() {
    saved=$(state)
    if "$@" >/dev/null 2>&1; then echo "Unexpected success: $*" >&2; exit 1; fi
    [ "$saved" = "$(state)" ] || { echo "Refusal changed the tree: $*" >&2; exit 1; }
}
original=$(state)
refuse env DOORVIEW_MOUNTS=/dev/null sh "$here/install.sh" "$stage"
refuse env DOORVIEW_FREE_KB=20 sh "$here/install.sh" "$stage"
refuse sh "$here/rollback.sh"
for name in ssh-on-demand.sh rcS.before-ssh; do
    touch "$dir/$name"
    refuse sh "$here/install.sh" "$stage"
    rm "${dir:?}/${name:?}"
done
echo '# changed' >> "$init/rcS"
refuse sh "$here/install.sh" "$stage"
cp "$firmware/stage15-early-snapshot/payload/etc/init.d/rcS" "$init/"
echo '# changed' >> "$stage/ssh-on-demand.sh"
refuse sh "$here/install.sh" "$stage"
cp "$here/payload/etc/doorview/ssh-on-demand.sh" "$stage/"
echo 'ok   - unsafe targets and changed files leave the tree untouched'
printf '#!/bin/sh\nexit 1\n' > "$bin/sync"
chmod +x "$bin/sync"
refuse env PATH="$bin:$PATH" sh "$here/install.sh" "$stage"
rm "${bin:?}/sync"
echo 'ok   - a failure after the boot script was replaced restores everything'
sh "$here/install.sh" "$stage" --check
[ "$original" = "$(state)" ]
sh "$here/install.sh" "$stage"
cmp "$stage/rcS" "$init/rcS"
cmp "$stage/ssh-on-demand.sh" "$dir/ssh-on-demand.sh"
refuse sh "$here/install.sh" "$stage"
echo '# changed' >> "$init/rcS"
refuse sh "$here/rollback.sh"
cp "$stage/rcS" "$init/rcS"
sh "$here/rollback.sh"
[ "$original" = "$(state)" ]
echo 'ok   - install and rollback restore the exact original tree'

cat > "$bin/dropbearkey" <<'STUB'
#!/bin/sh
if [ "$1" = -y ]; then echo 'Fingerprint: SHA256:test'; else echo "$$ host" > "$4"; fi
STUB
chmod +x "$bin/dropbearkey"
key="ssh-ed25519 $(printf 'A%.0s' $(seq 1 68))"
: > "$work/empty"
echo "ssh-rsa AAAA" > "$work/rsa"
echo "command=\"x\" $key" > "$work/options"
printf '%s\n%s\n' "$key" "$key" > "$work/two"
for bad in empty rsa options two missing; do
    refuse env PATH="$bin:$PATH" sh "$here/configure.sh" "$work/$bad"
done
echo "$key me@mac" > "$work/key"
PATH="$bin:$PATH" sh "$here/configure.sh" "$work/key" | grep -qx SSH_CONFIGURED
cmp "$work/key" "$root/etc/dropbear/authorized_keys"
host=$(cat "$root/etc/dropbear/dropbear_ed25519_host_key")
PATH="$bin:$PATH" sh "$here/configure.sh" "$work/key" > /dev/null
[ "$host" = "$(cat "$root/etc/dropbear/dropbear_ed25519_host_key")" ]
[ "$(ls "$root/etc/dropbear" | wc -l)" -eq 2 ]
echo 'ok   - configure.sh takes one plain ed25519 key and keeps the host key'

# The SSH script: each "sleep" plays one line of the session list, then ends the loop.
cat > "$bin/dropbear" <<'STUB'
#!/bin/sh
echo "$*" > "$WORK/dropbear-args"
STUB
cat > "$bin/sleep" <<'STUB'
#!/bin/sh
if [ -e "$WORK/awake" ]; then echo yes >> "$WORK/seen"; else echo no >> "$WORK/seen"; fi
[ -s "$WORK/sessions" ] || exit 1
head -n 1 "$WORK/sessions" > "$WORK/now"
sed 1d "$WORK/sessions" > "$WORK/rest"
mv "$WORK/rest" "$WORK/sessions"
STUB
cat > "$bin/netstat" <<'STUB'
#!/bin/sh
echo "tcp 0 0 10.0.0.2:40000 10.0.0.9:1883 ESTABLISHED"
[ "$(cat "$WORK/now")" != open ] || echo "tcp 0 0 10.0.0.2:22 10.0.0.9:50000 ESTABLISHED"
STUB
chmod +x "$bin/"*
export WORK=$work
sed -e "s|/tmp/doorview-stay-awake|$work/awake|; s|/etc/dropbear|$root/etc/dropbear|g" "$stage/ssh-on-demand.sh" > "$work/ssh.sh"
run() {
    printf '%s\n' "$@" > "$work/sessions"
    : > "$work/seen"
    PATH="$bin:$PATH" sh "$work/ssh.sh" > /dev/null
    tr '\n' ' ' < "$work/seen"
}
[ "$(run closed open open closed closed)" = 'no no yes yes no no ' ]
grep -q -- '-s -j -k' "$work/dropbear-args"
! grep -q -- '-B' "$work/dropbear-args" || exit 1
touch "$work/awake"
[ "$(run open closed)" = 'yes yes yes ' ]
rm "${work:?}/awake" "${work:?}/dropbear-args" "${root:?}/etc/dropbear/authorized_keys"
run closed > /dev/null
[ ! -e "$work/dropbear-args" ]
echo 'ok   - keys only, an open session holds the camera awake, no key means no server'

# Only a wake-up from the network starts it, and it never holds up the boot.
sed -e "s|/tmp/doorview-early|$work/early|g; s|/tmp/lcd-off.log|$work/lcd.log|g; s|/tmp/ssh.log|$work/ssh.log|g; s|/sys/module/syslink_poll/parameters/reason|$work/reason|g; s|/etc/doorview/|$dir/|g; s|/etc/init.d/|$init/|g; s|/etc/TZ|$work/TZ|g; s|/proc/cmdline|/dev/null|g" "$stage/rcS" > "$work/boot"
rm "${bin:?}/sleep"
printf '#!/bin/sh\nexit 0\n' > "$bin/fw_printenv"
cp "$bin/fw_printenv" "$bin/ifup"
chmod +x "$bin/fw_printenv" "$bin/ifup"
for script in "$dir/lcd-off-at-boot.sh" "$dir/early-snap.sh" "$init/S70vendor" "$init/S95majestic" "$init/S99rc.local"; do
    printf '#!/bin/sh\necho "%s" >> "%s"\n' "$(basename "$script")" "$work/order" > "$script"
    chmod +x "$script"
done
printf 'sleep 1\necho started > "%s"\n' "$work/ssh-started" > "$dir/ssh-on-demand.sh"
for reason in pir poweron key wifikey wifi; do
    echo "$reason" > "$work/reason"
    : > "$work/order"
    PATH="$bin:$PATH" sh "$work/boot"
    [ ! -e "$work/ssh-started" ]
    if [ "$reason" = pir ]; then grep -qx early-snap.sh "$work/order"; else ! grep -qx early-snap.sh "$work/order" || exit 1; fi
    tail -n 1 "$work/order" | grep -qx S99rc.local
    rm -rf "${work:?}/early"
    # Long enough for a wrongly started script to leave its mark.
    sleep 2
    if [ "$reason" = wifi ]; then [ -e "$work/ssh-started" ]; else [ ! -e "$work/ssh-started" ]; fi
done
echo 'ok   - only a wake-up from the network starts SSH'
