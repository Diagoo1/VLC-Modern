#!/usr/bin/env python3
"""Fetch the official VLC source tarball (verified against the publisher .sha256)
and extract selected files only. Usage: libvlc_source_extract.py VERSION CACHE OUTDIR relpath [relpath...]"""
import hashlib, sys, tarfile, urllib.request
from pathlib import Path

v, cache, out = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3])
want = set(sys.argv[4:])
url = f'https://download.videolan.org/pub/videolan/vlc/{v}/vlc-{v}.tar.xz'
cache.mkdir(parents=True, exist_ok=True)
tar = cache / f'vlc-{v}.tar.xz'
expected = urllib.request.urlopen(url + '.sha256', timeout=60).read().decode().split()[0].lower()
if not tar.exists():
    part = tar.with_suffix('.part')
    with urllib.request.urlopen(url, timeout=120) as r, open(part, 'wb') as f:
        while b := r.read(1 << 20): f.write(b)
    part.replace(tar)
h = hashlib.sha256(tar.read_bytes()).hexdigest()
if h != expected: tar.unlink(); raise SystemExit('source SHA256 mismatch')
print(f'{tar.name} sha256 verified {h}')
with tarfile.open(tar, 'r:xz') as t:
    for m in t:
        rel = m.name.split('/', 1)[1] if '/' in m.name else ''
        if rel in want and m.isfile():
            dst = out / v / rel; dst.parent.mkdir(parents=True, exist_ok=True)
            dst.write_bytes(t.extractfile(m).read()); print('extracted', rel)
