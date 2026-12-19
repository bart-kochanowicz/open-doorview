#!/bin/sh
# Usage: configure.sh <file with one public key>. Allows that key to log in and makes the camera's own host key.
# Writes /etc/dropbear/authorized_keys and /etc/dropbear/dropbear_ed25519_host_key; prints the host key's fingerprint.
set -eu
dir=${DOORVIEW_ROOT:-}/etc/dropbear
host=$dir/dropbear_ed25519_host_key
[ -f "$1" ] && [ ! -L "$1" ] || { echo 'no key file' >&2; exit 1; }
[ "$(wc -l < "$1")" -le 1 ] && grep -Eqx 'ssh-ed25519 [A-Za-z0-9+/=]{68}( [A-Za-z0-9@._ -]*)?' "$1" ||
    { echo 'expected exactly one ssh-ed25519 public key' >&2; exit 1; }
[ -d "$dir" ] && [ ! -L "$dir" ] || { echo "$dir is missing" >&2; exit 1; }
umask 077
trap 'rm -f "${dir:?}/keys.new" "${dir:?}/host.new"' EXIT
trap 'exit 1' HUP INT TERM
if [ ! -s "$host" ]; then
    rm -f "${dir:?}/host.new"
    dropbearkey -t ed25519 -f "$dir/host.new" > /dev/null 2>&1
    [ -s "$dir/host.new" ]
    mv "$dir/host.new" "$host"
fi
cp "$1" "$dir/keys.new"
cmp -s "$1" "$dir/keys.new"
mv "$dir/keys.new" "$dir/authorized_keys"
sync
dropbearkey -y -f "$host" | grep -i '^fingerprint'
echo SSH_CONFIGURED
