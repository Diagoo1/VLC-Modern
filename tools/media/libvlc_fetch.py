#!/usr/bin/env python3
"""Download an official VideoLAN Win32/Win64 VLC ZIP and verify it against the publisher .sha256.

Usage: libvlc_fetch.py VERSION PLATFORM CACHE   (PLATFORM = win32 | win64)
       libvlc_fetch.py latest                      -> newest published 3.0.x
Never executes anything; prints JSON with path, size and verified SHA256.
"""
import hashlib, json, re, sys, urllib.request
from pathlib import Path

BASE = 'https://download.videolan.org/pub/videolan/vlc/{v}/{p}/vlc-{v}-{p}.zip'


def get(url, dest=None, limit=200 * 1024 * 1024):
    with urllib.request.urlopen(url, timeout=120) as r:
        if dest is None:
            return r.read(4096).decode('ascii', 'replace')
        n = 0; h = hashlib.sha256()
        with open(dest, 'wb') as f:
            while b := r.read(1 << 20):
                n += len(b)
                if n > limit: raise ValueError('archive exceeds limit')
                f.write(b); h.update(b)
        return n, h.hexdigest()


def latest():
    with urllib.request.urlopen(BASE.split('{v}')[0], timeout=60) as r: page = r.read(1 << 20).decode('utf-8', 'replace')
    found = {tuple(map(int, v.split('.'))) for v in re.findall(r'href="(3\.0\.\d+(?:\.\d+)?)/"', page)}
    for v in sorted(found, reverse=True):   # a folder can exist before (or without) its Windows build
        try: get(BASE.format(v='.'.join(map(str, v)), p='win32') + '.sha256'); return '.'.join(map(str, v))
        except urllib.error.HTTPError as e:
            if e.code != 404: raise
    raise SystemExit('no 3.0.x version found')


def main():
    if sys.argv[1] == 'latest': print(latest()); return
    v, p, cache = sys.argv[1], sys.argv[2], Path(sys.argv[3])
    cache.mkdir(parents=True, exist_ok=True)
    url = BASE.format(v=v, p=p)
    expected = get(url + '.sha256').split()[0].lower()
    dest = cache / url.rsplit('/', 1)[1]
    if dest.exists():
        h = hashlib.sha256(dest.read_bytes()).hexdigest(); n = dest.stat().st_size
    else:
        part = dest.with_suffix('.part')
        n, h = get(url, part)
        if h != expected: part.unlink(); raise SystemExit(f'SHA256 mismatch for {url}')
        part.replace(dest)
    if h != expected: raise SystemExit('cached archive does not match publisher SHA256')
    print(json.dumps({'url': url, 'path': str(dest), 'bytes': n, 'sha256': h, 'publisher_sha256': expected, 'verified': True}))


if __name__ == '__main__':
    main()
