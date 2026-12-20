#!/bin/sh
# No device access. Exercise the installer against an exact stage 17 tree, then boot with stub drivers.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
firmware=${FIRMWARE_DIR:-$here/..}
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
root=$work/root
dir=$root/etc/doorview
init=$root/etc/init.d
lcd=$root/etc/doorview-lcd
stage=$work/stage
bin=$work/bin
backup=$dir/before-fast
replace='doorview-mqtt first-snap live-30.sh early-snap.sh S39doorview rcS'
files="fast-video.sh $replace"
export DOORVIEW_ROOT=$root DOORVIEW_MOUNTS=$work/mounts DOORVIEW_FREE_KB=144 WORK=$work
mkdir -p "$dir" "$init" "$lcd" "$root/usr/bin" "$stage" "$bin"
cp "$firmware/stage1-wifi/payload/etc/doorview/syslink_bg.ko" "$firmware/stage4-sleep/payload/etc/doorview/syslink_poll.ko" "$dir/"
cp "$firmware/stage3-mqtt/payload/etc/init.d/S97doorview-mqtt" "$init/"
cp "$firmware/stage8-fast-boot/payload/etc/init.d/"S[34]* "$init/"
cp "$firmware/stage9-lean/payload/usr/bin/load_goke" "$root/usr/bin/"
cp "$firmware/stage15-early-snapshot/payload/etc/doorview/"* "$dir/"
cp "$firmware/stage17-button-light/payload/etc/init.d/"* "$init/"
cp "$firmware/stage17-button-light/payload/etc/doorview-lcd/"* "$lcd/"
chmod 755 "$init/"*
chmod 600 "$lcd/"*
chmod 700 "$dir/"* "$lcd/vo-live-30"
cp "$here/payload/etc/init.d/"* "$here/payload/etc/doorview/"* "$here/payload/etc/doorview-lcd/"* "$stage/"
sums() { (cd "$stage" && shasum -a 256 $files > SHA256SUMS); }
sums
printf 'overlay / overlay rw,relatime 0 0\n/dev/mtdblock5 /overlay jffs2 rw 0 0\n' > "$work/mounts"
target() {
    case "$1" in
        rcS|S39doorview) echo "$init/$1" ;;
        live-30.sh) echo "$lcd/$1" ;;
        *) echo "$dir/$1" ;;
    esac
}
state() {
    python3 - "$root" <<'PY'
import hashlib, sys, os
from pathlib import Path
for p in sorted(Path(sys.argv[1]).rglob("*")):
    st = p.lstat()
    data = os.readlink(p) if p.is_symlink() else hashlib.sha256(p.read_bytes()).hexdigest() if p.is_file() else "-"
    print(p, oct(st.st_mode), st.st_nlink, data)
PY
}
refuse() {
    saved=$(state)
    if "$@" >/dev/null 2>&1; then echo "Unexpected success: $*" >&2; exit 1; fi
    [ "$saved" = "$(state)" ] || { echo "Refusal changed the tree: $*" >&2; exit 1; }
}
install=$here/install.sh
rollback=$here/rollback.sh
original=$(state)
refuse sh "$rollback"
refuse sh "$install" "$stage" --chek
refuse env DOORVIEW_MOUNTS=/dev/null sh "$install" "$stage"
refuse env DOORVIEW_FREE_KB=111 sh "$install" "$stage"
for bad in '/etc' '/etc/doorview' '/etc/doorview-lcd' '/etc/init.d/rcS'; do
    { cat "$work/mounts"; echo "tmpfs $bad tmpfs rw 0 0"; } > "$work/bad"
    refuse env DOORVIEW_MOUNTS="$work/bad" sh "$install" "$stage"
done
sed 's/jffs2 rw/jffs2 ro/' "$work/mounts" > "$work/bad"
refuse env DOORVIEW_MOUNTS="$work/bad" sh "$install" "$stage"
mkdir "$backup"
refuse sh "$install" "$stage"
rmdir "$backup"
ln -s "$work/missing" "$dir/fast-video.sh"
refuse sh "$install" "$stage"
rm "$dir/fast-video.sh"
touch "$dir/fast-video.sh"
refuse sh "$install" "$stage"
rm "$dir/fast-video.sh"
for name in $replace; do
    path=$(target "$name")
    mv "$path" "$work/saved"
    ln -s "$work/saved" "$path"
    refuse sh "$install" "$stage"
    rm "$path"
    echo 'changed' > "$path"
    refuse sh "$install" "$stage" --check
    refuse sh "$install" "$stage"
    mv "$work/saved" "$path"
done
for path in "$dir/lcd-off-at-boot.sh" "$lcd/service" "$init/S96doorview-lcd" "$root/usr/bin/load_goke" "$dir/syslink_bg.ko" "$dir/syslink_poll.ko"; do
    mv "$path" "$work/saved"
    echo changed > "$path"
    refuse sh "$install" "$stage" --check
    mv "$work/saved" "$path"
done
for name in $files; do
    mv "$stage/$name" "$work/saved"
    ln -s "$work/saved" "$stage/$name"
    refuse sh "$install" "$stage"
    rm "$stage/$name"
    echo 'changed' > "$stage/$name"
    refuse sh "$install" "$stage"
    mv "$work/saved" "$stage/$name"
done
echo 'extra entry' >> "$stage/SHA256SUMS"
refuse sh "$install" "$stage"
mv "$stage/rcS" "$work/saved"
echo 'if then' > "$stage/rcS"
sums
refuse sh "$install" "$stage"
mv "$work/saved" "$stage/rcS"
sums
[ "$(sh "$install" "$stage" --check)" = FAST_CAMERA_READY ]
[ "$original" = "$(state)" ]
echo 'ok   - check is read-only and wrong mounts, files, scripts, hashes or free space refuse without changes'

# Fail each backup link, installation move and sync exactly once. An automatic rollback must remain possible.
fault() {
    tool=$1
    real=$(command -v "$tool")
    cat > "$bin/$tool" <<STUB
#!/bin/sh
echo x >> "$work/calls"
[ "\$(wc -l < "$work/calls")" -ne "$2" ] || exit 1
exec "$real" "\$@"
STUB
    chmod +x "$bin/$tool"
    : > "$work/calls"
}
for tool in ln mv sync; do
    case "$tool" in sync) attempts=2 ;; *) attempts=7 ;; esac
    for nth in $(seq 1 "$attempts"); do
        fault "$tool" "$nth"
        refuse env PATH="$bin:$PATH" sh "$install" "$stage"
        rm "$bin/$tool"
    done
done
echo 'ok   - every failed link, move or sync restores the exact tree'

sh "$install" "$stage"
for name in $files; do cmp -s "$stage/$name" "$(target "$name")"; done
[ -x "$dir/first-snap" ] && [ -x "$dir/doorview-mqtt" ] && [ -x "$init/rcS" ] && [ -x "$init/S39doorview" ]
refuse sh "$install" "$stage"
for name in $files; do
    path=$(target "$name")
    echo changed >> "$path"
    refuse sh "$rollback"
    cat "$stage/$name" > "$path"
done
for name in $replace; do
    mv "$backup/$name" "$work/saved"
    echo changed > "$backup/$name"
    refuse sh "$rollback"
    mv "$work/saved" "$backup/$name"
done
sh "$rollback"
[ "$original" = "$(state)" ]
echo 'ok   - modified installations and backups are protected, rollback restores the original contents and modes'
sh "$install" "$stage"
fault mv 3
if env PATH="$bin:$PATH" sh "$rollback" >/dev/null 2>&1; then exit 1; fi
rm "$bin/mv"
[ "$init/rcS" -ef "$backup/rcS" ]
[ "$init/S39doorview" -ef "$backup/S39doorview" ]
sh "$rollback"
[ "$original" = "$(state)" ]
echo 'ok   - interrupted rollback resumes from the remaining originals'

sh "$here/tests/boot.sh"
sh "$here/tests/preview.sh"
