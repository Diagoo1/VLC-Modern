#!/usr/bin/env python3
"""Check that every LibVLC/libvlccore symbol named in the Delphi/native sources is exported by a runtime.
Usage: libvlc_bindings_check.py SOURCE_ROOT RUNTIME_DIR_OR_DLLS...  (each arg: folder containing libvlc.dll+libvlccore.dll)"""
import glob, json, os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pe_exports as pe

PAT = re.compile(r"'((?:libvlc|var|vlc|config|module|input|vout|aout|playlist)_[A-Za-z0-9_]+)'")
root = sys.argv[1]
names = set()
for f in glob.glob(os.path.join(root, 'src', '**', '*.pas'), recursive=True) + \
         glob.glob(os.path.join(root, 'native', '**', '*.cpp'), recursive=True):
    names |= set(PAT.findall(open(f, encoding='utf-8', errors='ignore').read()))
report = {'bound_names': len(names)}
for rt in sys.argv[2:]:
    ex = set(pe.exports(os.path.join(rt, 'libvlc.dll'))) | set(pe.exports(os.path.join(rt, 'libvlccore.dll')))
    report[rt] = {'missing': sorted(n for n in names if n not in ex)}
print(json.dumps(report, indent=1))
sys.exit(1 if report[sys.argv[-1]]['missing'] else 0)   # the last runtime is the new one
