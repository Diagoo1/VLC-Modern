#!/usr/bin/env python3
"""List PE32 exports/imports without executing. Usage: pe_exports.py exports|imports FILE [DLLNAME]"""
import struct, sys


def load(p):
    d = open(p, 'rb').read(); o = struct.unpack_from('<I', d, 0x3C)[0]
    ns = struct.unpack_from('<H', d, o + 6)[0]; osz = struct.unpack_from('<H', d, o + 20)[0]
    opt = o + 24; magic = struct.unpack_from('<H', d, opt)[0]
    ddir = opt + (96 if magic == 0x10b else 112)
    secs = []
    for i in range(ns):
        s = opt + osz + 40 * i; vs, va, rs, rp = struct.unpack_from('<IIII', d, s + 8); secs.append((va, max(vs, rs), rp))
    def rva(r):
        for va, sz, rp in secs:
            if va <= r < va + sz: return r - va + rp
        raise ValueError(hex(r))
    return d, ddir, rva, magic


def cstr(d, off): return d[off:d.index(b'\0', off)].decode('latin1')


def exports(p):
    d, ddir, rva, _ = load(p); er = struct.unpack_from('<I', d, ddir)[0]
    if not er: return []
    e = rva(er); n, names = struct.unpack_from('<I', d, e + 24)[0], struct.unpack_from('<I', d, e + 32)[0]
    return sorted(cstr(d, rva(struct.unpack_from('<I', d, rva(names) + 4 * i)[0])) for i in range(n))


def imports(p, want=None):
    d, ddir, rva, magic = load(p); ir = struct.unpack_from('<I', d, ddir + 8)[0]; out = {}
    off = rva(ir); w = 4 if magic == 0x10b else 8
    while True:
        oft, _, _, name, ft = struct.unpack_from('<IIIII', d, off)
        if not name: break
        dll = cstr(d, rva(name)).lower(); t = rva(oft or ft); fs = []
        while True:
            v = struct.unpack_from('<I' if w == 4 else '<Q', d, t)[0]
            if not v: break
            if not (v >> (31 if w == 4 else 63)): fs.append(cstr(d, rva(v & 0x7fffffff) + 2))
            t += w
        out[dll] = fs; off += 20
    return {k: v for k, v in out.items() if want is None or k == want.lower()}


if __name__ == '__main__':
    if sys.argv[1] == 'exports': print('\n'.join(exports(sys.argv[2])))
    else:
        for k, v in imports(sys.argv[2], sys.argv[3] if len(sys.argv) > 3 else None).items(): print(k, len(v)); print('  ' + '\n  '.join(v))
