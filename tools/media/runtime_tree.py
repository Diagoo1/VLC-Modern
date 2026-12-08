#!/usr/bin/env python3
"""Fingerprint, verify and install the app's LibVLC runtime (libvlc.dll, libvlccore.dll, plugins/**).
  runtime_tree.py digest  <runtime_dir>                      -> JSON {files, tree_sha256, libvlc, libvlccore}
  runtime_tree.py verify  <runtime_dir> <pin.json> [slot]   -> exit 0 if the dir matches pin[slot] (default 'current')
  runtime_tree.py install <runtime_dir> <pin.json> <app_dir> [slot] -> verify source, replace app runtime, verify target
The tree digest ignores the app stamp plugins/.release-digest. Never downloads anything."""
import hashlib, json, shutil, sys
from pathlib import Path

STAMP = 'plugins/.release-digest'

def sha(p):
    with open(p, 'rb') as f: return hashlib.file_digest(f, 'sha256').hexdigest().upper()

def files(root):
    root = Path(root); out = []
    for name in ('libvlc.dll', 'libvlccore.dll'):
        if not (root / name).is_file(): raise SystemExit(f'missing {name} in {root}')
        out.append(name)
    plugins = root / 'plugins'
    if not plugins.is_dir(): raise SystemExit(f'missing plugins in {root}')
    for p in sorted(plugins.rglob('*')):
        if p.is_symlink(): raise SystemExit(f'symlink not allowed: {p}')
        if p.is_file():
            rel = p.relative_to(root).as_posix()
            if rel != STAMP: out.append(rel)
    return out

def digest(root):
    root = Path(root); rows = [(rel, sha(root / rel)) for rel in files(root)]
    tree = hashlib.sha256(''.join(f'{r}\t{h}\n' for r, h in rows).encode()).hexdigest().upper()
    return {'files': len(rows), 'tree_sha256': tree, 'libvlc': dict(rows)['libvlc.dll'], 'libvlccore': dict(rows)['libvlccore.dll']}

def check(root, pin, slot):
    want = json.loads(Path(pin).read_text(encoding='utf-8'))[slot]; got = digest(root)
    bad = [k for k in ('files', 'tree_sha256', 'libvlc', 'libvlccore') if str(want[k]).upper() != str(got[k]).upper()]
    return got, bad

def main(a):
    if a[0] == 'digest': print(json.dumps(digest(a[1]), indent=1)); return 0
    if a[0] == 'verify':
        got, bad = check(a[1], a[2], a[3] if len(a) > 3 else 'current')
        print(json.dumps({'match': not bad, 'mismatch': bad, **got})); return 1 if bad else 0
    if a[0] == 'install':
        src, pin, app = Path(a[1]), a[2], Path(a[3]); slot = a[4] if len(a) > 4 else 'current'
        _, bad = check(src, pin, slot)
        if bad: raise SystemExit(f'source runtime does not match pin {slot}: {bad}')
        app.mkdir(parents=True, exist_ok=True)
        if (app / 'plugins').exists(): shutil.rmtree(app / 'plugins')
        for name in ('libvlc.dll', 'libvlccore.dll'): shutil.copy2(src / name, app / name)
        shutil.copytree(src / 'plugins', app / 'plugins', ignore=shutil.ignore_patterns('.release-digest'))
        got, bad = check(app, pin, slot)
        print(json.dumps({'installed': slot, 'match': not bad, **got})); return 1 if bad else 0
    raise SystemExit(__doc__)

if __name__ == '__main__': sys.exit(main(sys.argv[1:]))
