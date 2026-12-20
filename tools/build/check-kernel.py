"""Check the legacy ARM uImage, zImage and appended DTB against the observed 8 MiB flash layout."""

import hashlib
import struct
import sys
import zlib
from pathlib import Path


def check(image, raw):
    # mtdsplit rounds the header plus payload up to an erase block. Even a smaller kernel could move rootfs.
    if (len(image) + 0xFFFF) & ~0xFFFF != 0x1E0000:
        raise ValueError("rootfs would no longer start at 0x230000")
    header, data = image[:64], image[64:]
    magic, hcrc, _, size, load, entry, crc, os, arch, kind, comp, name = struct.unpack(">7I4B32s", header)
    if (magic, load, entry, os, arch, kind, comp) != (0x27051956, 0x40008000, 0x40008000, 5, 2, 2, 0):
        raise ValueError("unexpected kernel type, compression or address")
    if name.rstrip(b"\0") != b"Linux-4.9.37-gk7202v300" or size != len(data):
        raise ValueError("unexpected kernel name or size")
    if zlib.crc32(header[:4] + bytes(4) + header[8:]) != hcrc or zlib.crc32(data) != crc:
        raise ValueError("uImage checksum mismatch")
    magic, start, end = struct.unpack_from("<3I", data, 0x24)
    if magic != 0x016F2818 or start or not 0x30 < end < len(data):
        raise ValueError("bad ARM zImage bounds")
    if hashlib.sha256(data[end:]).hexdigest() != "b88c66a69b4724a6d2b9cb80450cdd69507149548bbfb00ba05a646e6efc8859":
        raise ValueError("appended DTB differs from the camera")
    stream = zlib.decompressobj(wbits=31)
    pos = data.index(b"\x1f\x8b\x08", 0x30, end)
    if stream.decompress(data[pos:end], len(raw) + 1) != raw or not stream.eof:
        raise ValueError("embedded gzip does not reproduce the kernel Image")


if __name__ == "__main__":
    check(Path(sys.argv[1]).read_bytes(), Path(sys.argv[2]).read_bytes())
