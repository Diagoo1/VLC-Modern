#!/usr/bin/env python3
"""Copy the tested engine package into the runtime store and make its Lite plugin package.
Usage: libvlc_stage.py PACKAGE STORE SLOT  -> STORE/SLOT, STORE/VLC-Modern-LibVLC3-<libvlc8>-x86-Plugins.zip, STORE/SLOT.json"""
import json, os, shutil, sys, zipfile
from pathlib import Path
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import runtime_tree as rt

pkg, store, slot = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3]
dest, part = store / slot, store / (slot + '.part')
if dest.exists(): raise SystemExit(f'{dest} already exists')
if part.exists(): shutil.rmtree(part)
part.mkdir(parents=True)
for a, b in (('libvlc.dll',) * 2, ('libvlccore.dll',) * 2, ('vlc-cache-gen.exe',) * 2, ('RUNTIME_PROVENANCE.json',) * 2, ('COPYING.txt', 'LibVLC-COPYING.txt')):
    shutil.copy2(pkg / a, part / b)
shutil.copytree(pkg / 'plugins', part / 'plugins')
d = rt.digest(part); prov = json.loads((part / 'RUNTIME_PROVENANCE.json').read_text(encoding='utf-8'))
asset = store / f"VLC-Modern-LibVLC3-{d['libvlc'][:8]}-x86-Plugins.zip"; asset.unlink(missing_ok=True)
with zipfile.ZipFile(asset, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as z:
    for p in sorted((part / 'plugins').rglob('*')):
        if p.is_file(): z.write(p, p.relative_to(part / 'plugins').as_posix())
mod = sorted(prov['overlays'])
info = {'version': prov['version'], 'build': prov['build'], 'preview': prov['preview'], 'dir': slot, **d, 'modified': mod,
        'source': f"official {prov['official_archive']} sha256 {prov['official_archive_sha256']}" + (' + libvpx_plugin (libvpx 1.16.0)' if mod else '') + ' + regenerated plugins.dat',
        'source_code': prov['corresponding_source'], 'plugins_asset': asset.name, 'plugins_bytes': asset.stat().st_size, 'plugins_sha256': rt.sha(asset).lower(),
        'recipe': 'tools/engine_update.ps1', 'license': 'LGPL-2.1-or-later'}
(store / f'{slot}.json').write_text(json.dumps({'staged': info}, indent=2) + '\n', encoding='utf-8')
part.rename(dest); print(json.dumps(info, indent=1))
