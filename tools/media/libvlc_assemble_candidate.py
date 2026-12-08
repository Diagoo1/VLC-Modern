#!/usr/bin/env python3
"""Assemble a VLCModern LibVLC candidate: official VideoLAN package + locally rebuilt overlays.
Usage: libvlc_assemble_candidate.py OFFICIAL_ZIP BUILD_OUT_DIR DEST_PARENT VERSION
BUILD_OUT_DIR holds libvlccore.dll, libvpx_plugin.dll, vlc-cache-gen.exe (from scripts/30-build.sh).
Never overwrites; regenerates plugins.dat with the matching vlc-cache-gen; writes provenance + manifest + zip."""
import hashlib, json, os, shutil, subprocess, sys, zipfile
from pathlib import Path, PurePosixPath
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from package_runtime import emit

def sha(p): return hashlib.sha256(Path(p).read_bytes()).hexdigest()

off_zip, out, parent, ver = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]), sys.argv[4]
dest = parent / f'vlc-{ver}-vlcmodern-x86'
if dest.exists(): raise SystemExit(f'refusing to overwrite {dest}')
dest.mkdir(parents=True)
with zipfile.ZipFile(off_zip) as z:
    for e in z.infolist():
        if e.is_dir(): continue
        rel = PurePosixPath(*PurePosixPath(e.filename).parts[1:])
        t = dest.joinpath(*rel.parts); t.parent.mkdir(parents=True, exist_ok=True); t.write_bytes(z.read(e))
overlays = {'libvlccore.dll': out / 'libvlccore.dll', 'plugins/codec/libvpx_plugin.dll': out / 'libvpx_plugin.dll'}
replaced = {}
for rel, src in overlays.items():
    t = dest / rel; replaced[rel] = {'official_sha256': sha(t), 'built_sha256': sha(src)}; shutil.copyfile(src, t)
# plugins.dat must describe the shipped plugin files
gen = dest / 'vlc-cache-gen.exe'; shutil.copyfile(out / 'vlc-cache-gen.exe', gen)
try:
    r = subprocess.run([str(gen), str(dest / 'plugins')], cwd=dest, capture_output=True, timeout=300)
    if r.returncode: raise SystemExit('vlc-cache-gen failed: ' + r.stderr.decode(errors='replace')[-400:])
finally:
    gen.unlink()
build = Path(out).parent
prov = {
    'publisher': 'VideoLAN (official package) + VLCModern local rebuild of two files', 'version': ver, 'architecture': 'x86',
    'official_archive': off_zip.name, 'official_archive_sha256': sha(off_zip),
    'corresponding_source': f'vlc-{ver}.tar.xz (sha256 in Build/libvlc-{ver}/sources/SHA256SUMS) + patches/',
    'overlays': replaced, 'plugins_dat_regenerated_with': 'vlc-cache-gen from the same build',
    'toolchain': (build / 'TOOLCHAIN_VERSIONS.txt').read_text().strip().splitlines() if (build / 'TOOLCHAIN_VERSIONS.txt').exists() else [],
    'license': 'LGPLv2.1+ (libvlccore), BSD (libvpx), see COPYING.txt; modified source and patches are kept with the build recipe',
    'minimum_windows': '6.1.7601',
}
(dest / 'RUNTIME_PROVENANCE.json').write_text(json.dumps(prov, indent=2) + '\n', encoding='utf-8')
manifest = emit(dest, 'playback', f'vlcmodern-vlc-{ver}-x86', ver, prov['official_archive'], prov['license'], '6.1.7601')
zpath = parent / f'VLCModern_LibVLC_{ver}_x86_candidate.zip'
with zipfile.ZipFile(zpath, 'x', zipfile.ZIP_DEFLATED, compresslevel=6) as zz:
    for p in sorted(dest.rglob('*')):
        if p.is_file(): zz.write(p, (Path(dest.name) / p.relative_to(dest)).as_posix())
print(json.dumps({'dir': str(dest), 'zip': str(zpath), 'zip_sha256': sha(zpath), 'overlays': replaced, **manifest}, indent=1))
