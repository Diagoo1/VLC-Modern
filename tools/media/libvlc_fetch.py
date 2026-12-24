#!/usr/bin/env python3
"""The three LibVLC lines VideoLAN publishes for 32-bit Windows, and verified downloads from them. Never executes anything.
  libvlc_fetch.py find LINE|VERSION        -> JSON {line, version, build, ref, date, url, preview}
  libvlc_fetch.py get  LINE|VERSION CACHE  -> the same + {path, sha256}; checked against VideoLAN's checksum file
  libvlc_fetch.py newer VERSION            -> one line when VideoLAN has published a newer 3.0.x, else nothing
  release  newest published 3.0.x                       download.videolan.org
  next     nightly of the 3.0.x branch (coming 3.0.x)   artifacts.videolan.org
  v4       newest published 4.x, else nightly of master artifacts.videolan.org
'build' names one exact package (3.0.24, 3.0.25-dev-73e31014); 'ref' is its tag or commit in github.com/videolan/vlc."""
import hashlib, json, re, sys, urllib.error, urllib.request
from pathlib import Path

RELEASES = 'https://download.videolan.org/pub/videolan/vlc/'
NIGHTLY = {'next': 'https://artifacts.videolan.org/vlc-3.0/nightly-win32/', 'v4': 'https://artifacts.videolan.org/vlc/nightly-win32-llvm/'}


def get(url, limit=1 << 22):
    with urllib.request.urlopen(url, timeout=60) as r:
        data = r.read(limit + 1)
    if len(data) > limit: raise SystemExit(f'{url} is larger than expected')
    return data.decode('utf-8', 'replace')


def published(version):
    url = f'{RELEASES}{version}/win32/vlc-{version}-win32.zip'
    try: digest = get(url + '.sha256').split()[0].lower()
    except urllib.error.HTTPError as e:
        if e.code == 404: return None   # the folder can exist before (or without) its Windows build
        raise
    return {'line': 'release' if version.startswith('3.') else 'v4', 'version': version, 'build': version, 'ref': version, 'date': None, 'preview': False,
            'url': url, 'checksum': ['sha256', digest]}


def newest_published(pattern):
    found = {tuple(map(int, v.split('.'))) for v in re.findall(r'href="(\d+\.\d+\.\d+(?:\.\d+)?)/"', get(RELEASES)) if re.match(pattern, v)}
    for v in sorted(found, reverse=True):
        if r := published('.'.join(map(str, v))): return r


def nightly(line):
    base = NIGHTLY[line]
    for day in sorted(set(re.findall(r'href="(\d{8}-\d{4})/"', get(base))), reverse=True)[:10]:
        try: sums = get(f'{base}{day}/SHA512SUM')
        except urllib.error.HTTPError as e:
            if e.code == 404: continue   # that night's build failed
            raise
        for digest, name in re.findall(r'^([0-9a-f]{128})\s+\*?(?:\./)?(\S+)$', sums, re.M):
            if m := re.fullmatch(r'vlc-(\d+\.\d+\.\d+)(?:-\w+)?-win32-([0-9a-f]{7,40})\.zip', name):
                return {'line': line, 'version': m[1], 'build': f'{m[1]}-dev-{m[2]}', 'ref': m[2], 'date': f'{day[:4]}-{day[4:6]}-{day[6:8]}', 'preview': True,
                        'url': f'{base}{day}/{name}', 'checksum': ['sha512', digest]}
    raise SystemExit(f'no Windows build found in {base}')


def find(what):
    r = newest_published(r'3\.0\.') if what == 'release' else nightly('next') if what == 'next' else \
        newest_published(r'4\.') or nightly('v4') if what == 'v4' else published(what) if re.fullmatch(r'[34]\.\d+\.\d+(\.\d+)?', what) else None
    if not r: raise SystemExit(f'{what}: no such LibVLC line or published Windows version')
    return r


def download(r, cache):
    kind, want = r['checksum']; cache.mkdir(parents=True, exist_ok=True); dest = cache / f"vlc-{r['build']}-win32.zip"
    def digest(p):
        with open(p, 'rb') as f: return hashlib.file_digest(f, kind).hexdigest()
    if not dest.exists() or digest(dest) != want:
        part = dest.with_suffix('.part'); n = 0
        with urllib.request.urlopen(r['url'], timeout=120) as src, open(part, 'wb') as out:
            while b := src.read(1 << 20):
                n += len(b)
                if n > 300 << 20: raise SystemExit('archive exceeds limit')
                out.write(b)
        if digest(part) != want: part.unlink(); raise SystemExit(f"{kind.upper()} mismatch for {r['url']}")
        part.replace(dest)
    with open(dest, 'rb') as f: return dest, hashlib.file_digest(f, 'sha256').hexdigest()


if __name__ == '__main__':
    if sys.argv[1] == 'newer':
        v = find('release')['version']; n = lambda s: tuple(map(int, s.split('.')))
        if n(v) > n(sys.argv[2]): print(f'LibVLC {v} is published (this program ships {sys.argv[2]}): tools\\engine_update.ps1 -Line release')
        sys.exit()
    r = find(sys.argv[2])
    if sys.argv[1] == 'get': p, h = download(r, Path(sys.argv[3])); r |= {'path': str(p), 'sha256': h}
    print(json.dumps(r))
