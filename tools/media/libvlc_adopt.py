#!/usr/bin/env python3
"""Make a staged runtime the 'current' engine (previous one -> 'rollback') and update every pin and version text.
Usage: libvlc_adopt.py SOURCE STORE SLOT. All edits are prepared first; nothing is written if one does not apply."""
import json, os, re, sys
from pathlib import Path
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import runtime_tree as rt

src, store, slot = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3]
_, bad = rt.check(store / slot, store / f'{slot}.json', 'staged')
new = json.loads((store / f'{slot}.json').read_text(encoding='utf-8'))['staged']
if bad: raise SystemExit(f'staged runtime changed since it was tested: {bad}')
if rt.sha(store / new['plugins_asset']).lower() != new['plugins_sha256']: raise SystemExit('Lite plugin package changed since it was made')
pin_file = src / 'tools/media/libvlc-runtime.json'; pin = json.loads(pin_file.read_text(encoding='utf-8'))
old = pin['current']['version']
if pin['current'].get('dir') == slot: raise SystemExit('already the current engine')
# a nightly is only tried out: the last real engine stays the one to go back to
if not pin['current'].get('preview'): pin['rollback'] = pin['current']
pin['current'] = new
out = {pin_file: (json.dumps(pin, indent=2) + '\n').encode()}

def edit(name, *rules):   # bytes: keeps each file's BOM and line endings
    p = src / name; t = p.read_bytes()
    for pattern, text in rules:
        t, n = re.subn(pattern.encode(), lambda m: text.encode(), t)
        if n != 1: raise SystemExit(f'{name}: {pattern} found {n} times, expected once')
    out[p] = t
o, v = re.escape(old), new['version']
edit('src/core/RuntimeComponents.pas',
     (r"PluginsPackageBytes = \d+;", f"PluginsPackageBytes = {new['plugins_bytes']};"),
     (rf"Bundled LibVLC {o} ", f"Bundled LibVLC {v} "),
     (r"BundledLibVLCDigest = '[0-9A-F]{64}'", f"BundledLibVLCDigest = '{new['libvlc']}'"),
     (r"PluginsAsset = '[^']+'", f"PluginsAsset = '{new['plugins_asset']}'"),
     (r"PluginsDigest = 'sha256:[0-9a-f]{64}'", f"PluginsDigest = 'sha256:{new['plugins_sha256']}'"))
for f in ('src/core/SeekPreviewFrames.pas', 'src/forms/MainForm.pas'): edit(f, (rf"VLC/{o} LibVLC/{o}", f"VLC/{v} LibVLC/{v}"))
edit('THIRD_PARTY_NOTICES.md', (rf"(?<=libvlc\.html\) ){o}", v))
edit('README.md', (rf"\({o} is tested\)", f"({v} is tested)"))
edit('README_AR.md', ("(?<=\u0627\u0644\u0645\u062e\u062a\u0628\u064e\u0631 )" + o, v))
for p, t in out.items(): p.write_bytes(t); print('updated', p.relative_to(src).as_posix())
