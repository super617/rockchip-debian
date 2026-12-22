#!/usr/bin/env python3
import struct, sys, os

def pad(data, page=2048):
    r = len(data) % page
    return data if r == 0 else data + b'\0' * (page - r)

def main():
    out, kernel, ramdisk, second, cmdline = sys.argv[1:6]
    idhex = sys.argv[6] if len(sys.argv) > 6 else None
    k = open(kernel, 'rb').read()
    r = open(ramdisk, 'rb').read() if ramdisk != '-' else b''
    s = open(second, 'rb').read() if second != '-' else b''
    page = 2048
    hdr = bytearray(page)
    hdr[0:8] = b'ANDROID!'
    struct.pack_into('<10I', hdr, 8,
        len(k), 0x10008000,
        len(r), 0x11000000,
        len(s), 0x10f00000,
        0x10000100, page, 0, 0x1004013a)
    cb = cmdline.encode()
    assert len(cb) < 512
    hdr[64:64 + len(cb)] = cb
    # Rockchip U-Boot verifies boot/recovery images with a custom SHA1 over
    # loaded data + selected header fields (see U-Boot function at 0x21154c).
    import hashlib
    h = hashlib.sha1()
    def add_seg(d):
        h.update(d)
        h.update(struct.pack('<I', len(d)))
        padn = (-len(d)) % 4
        if padn:
            h.update(b'\0' * padn)
    add_seg(k)
    add_seg(r)
    add_seg(s)
    h.update(bytes(hdr[32:36]))
    h.update(bytes(hdr[36:40]))
    h.update(bytes(hdr[40:48]))
    h.update(bytes(hdr[48:64]))
    h.update(bytes(hdr[64:576]))
    hdr[576:608] = h.digest() + b'\0' * 12
    if idhex:
        idb = bytes.fromhex(idhex)
        hdr[576:576+len(idb)] = idb
    img = bytes(hdr) + pad(k, page) + pad(r, page) + pad(s, page)
    with open(out, 'wb') as f:
        f.write(img)
    print(f"{out}: {len(img)} bytes (kernel {len(k)}, ramdisk {len(r)}, second {len(s)})")

if __name__ == '__main__':
    main()
