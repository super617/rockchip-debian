#!/usr/bin/env python3
"""Verify Rockchip U-Boot boot image custom SHA1 id and segment alignment."""
import hashlib
import struct
import sys


def parse(path):
    data = open(path, 'rb').read()
    if len(data) < 2048 or data[:8] != b'ANDROID!':
        raise SystemExit(f'{path}: not an Android boot image')
    hdr = data[:2048]
    ksz, kaddr, rsz, raddr, ssz, saddr, tags, page, hdr_ver, os_ver = \
        struct.unpack_from('<10I', hdr, 8)
    if page != 2048:
        raise SystemExit(f'{path}: unexpected page size {page}')
    k = data[page:page + ksz]
    roff = page + (ksz + page - 1) // page * page
    r = data[roff:roff + rsz]
    soff = roff + (rsz + page - 1) // page * page
    s = data[soff:soff + ssz]
    if len(k) != ksz or len(r) != rsz or len(s) != ssz:
        raise SystemExit(f'{path}: truncated segments')
    h = hashlib.sha1()
    for seg in (k, r, s):
        h.update(seg)
        h.update(struct.pack('<I', len(seg)))
        padn = (-len(seg)) % 4
        if padn:
            h.update(b'\0' * padn)
    for a, b in ((32, 36), (36, 40), (40, 48), (48, 64), (64, 576)):
        h.update(hdr[a:b])
    calc = h.digest()
    stored = hdr[576:596]
    return {
        'path': path, 'size': len(data), 'ksz': ksz, 'rsz': rsz, 'ssz': ssz,
        'id_ok': calc == stored, 'calc': calc.hex(), 'stored': stored.hex(),
        'align_ok': not (ksz % 4 or rsz % 4 or ssz % 4),
        'cmdline': hdr[64:576].split(b'\0', 1)[0].decode(errors='replace'),
        'kaddr': kaddr, 'raddr': raddr, 'saddr': saddr,
    }


def main(paths):
    rc = 0
    for p in paths:
        info = parse(p)
        status = 'OK' if info['id_ok'] and info['align_ok'] else 'FAIL'
        print(f"{status} {p}: size={info['size']} k={info['ksz']} "
              f"r={info['rsz']} s={info['ssz']}")
        print(f"     cmdline: {info['cmdline']}")
        print(f"     id stored={info['stored']} calc={info['calc']} "
              f"aligned={info['align_ok']}")
        if not (info['id_ok'] and info['align_ok']):
            rc = 1
    return rc


if __name__ == '__main__':
    if len(sys.argv) < 2:
        raise SystemExit('usage: verify_bootimg.py IMAGE...')
    sys.exit(main(sys.argv[1:]))
