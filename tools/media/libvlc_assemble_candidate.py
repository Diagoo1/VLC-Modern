#!/usr/bin/env python3
"""Assemble the engine package: the official VideoLAN Win32 ZIP, plus our VP8/VP9 plugin only if theirs has no codec.
Usage: libvlc_assemble_candidate.py PACKAGE_JSON VPX_PLUGIN DEST CURRENT_RUNTIME   (PACKAGE_JSON: output of libvlc_fetch.py get)
Stops if our plugin does not fit the new core (then rebuild it: tools/media/libvlc-build/README.md) or a file needs
more than Windows 7. DEST is rebuilt on every run (it is only the intermediate package)."""
import hashlib, json, os, re, shutil, struct, subprocess, sys, zipfile
from pathlib import Path, PurePosixPath
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pe_exports as pe

VPX = 'plugins/codec/libvpx_plugin.dll'; REF = 'plugins/codec/libx264_plugin.dll'; MARK = 'RUNTIME_PROVENANCE.json'
def sha(p): return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def codecs(p): return {m.decode() for m in re.findall(rb'WebM Project VP[89] (?:En|De)coder', Path(p).read_bytes())}
def entry(p): return [e for e in pe.exports(p) if re.fullmatch(r'vlc_entry__[0-9A-Za-z_]+', e)]
def header(p):
    d = Path(p).read_bytes()[:4096]; o = struct.unpack_from('<I', d, 0x3C)[0]
    return struct.unpack_from('<H', d, o + 4)[0], struct.unpack_from('<HH', d, o + 24 + 48)   # machine, subsystem version
def system_imports(root):
    out = set()
    for p in [root / 'libvlc.dll', root / 'libvlccore.dll', *sorted((root / 'plugins').rglob('*.dll'))]:
        for dll, names in pe.imports(str(p)).items():
            if not dll.startswith('libvlc'): out |= {f'{dll}!{n}' for n in names}
    return out

info, ours, dest, current = json.loads(Path(sys.argv[1]).read_text(encoding='utf-8-sig')), Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4])
off_zip, ver = Path(info['path']), info['build']
if sha(off_zip) != info['sha256']: raise SystemExit(f'{off_zip} changed since it was verified')
if dest.exists():
    if any(dest.iterdir()) and not (dest / 'libvlc.dll').is_file(): raise SystemExit(f'{dest} is not an engine package')
    shutil.rmtree(dest)
dest.mkdir(parents=True); base = dest.resolve()
with zipfile.ZipFile(off_zip) as z:
    for e in z.infolist():
        if e.is_dir(): continue
        t = dest.joinpath(*PurePosixPath(e.filename).parts[1:]).resolve()
        if not t.is_relative_to(base): raise SystemExit(f'unsafe path {e.filename}')
        t.parent.mkdir(parents=True, exist_ok=True); t.write_bytes(z.read(e))

overlays = {}; vpx = dest / VPX; core = dest / 'libvlccore.dll'
if len(codecs(vpx)) == 4: print('official VP8/VP9 plugin is complete: used as published')
else:
    if len(codecs(ours)) != 4: raise SystemExit(f'{ours} has no VP8/VP9 codecs')
    imp = pe.imports(str(ours)); ref = {d for p in (REF, 'plugins/codec/libavcodec_plugin.dll') for d in pe.imports(str(dest / p))}
    bad = {'plugin interface': entry(ours) != entry(dest / REF), 'missing in core': sorted(set(imp['libvlccore.dll']) - set(pe.exports(str(core)))),
           'new libraries': sorted(set(imp) - ref)}
    if any(bad.values()): raise SystemExit(f'our VP8/VP9 plugin does not fit LibVLC {ver}: {bad}. Rebuild it (tools/media/libvlc-build/README.md) and pass -VpxPlugin')
    overlays[VPX] = {'official_sha256': sha(vpx), 'built_sha256': sha(ours)}; shutil.copyfile(ours, vpx)
    print('official VP8/VP9 plugin is empty: ours added')

for p in [dest / 'libvlc.dll', core, *(dest / 'plugins').rglob('*.dll')]:
    m, v = header(p)
    if m != 0x14C or v > (6, 1): raise SystemExit(f'{p.name}: machine {m:#x}, needs Windows {v}')
fresh = sorted(system_imports(dest) - system_imports(current))
newer = sorted({p.name for p in (dest / 'plugins').rglob('*.dll') if any(d.startswith('api-ms-win-') for d in pe.imports(str(p)))})
if newer: print('plugins that may not load on Windows 7:', *newer)
print(f'Windows functions not used by the current engine: {len(fresh)}', *fresh, sep='\n  ' if len(fresh) < 40 else ' ')

# plugins.dat records plugin times; ZIP keeps 2-second steps, so an odd time would make every cache entry stale.
for p in (dest / 'plugins').rglob('*.dll'):
    t = int(p.stat().st_mtime) // 2 * 2; os.utime(p, (t, t))
print('building the plugin index (the first time, the antivirus reads every new file: some minutes)', flush=True)
r = subprocess.run([str(dest / 'vlc-cache-gen.exe'), str(dest / 'plugins')], cwd=dest, capture_output=True, timeout=1200)
if r.returncode or not (dest / 'plugins/plugins.dat').is_file(): raise SystemExit('vlc-cache-gen failed: ' + r.stderr.decode(errors='replace')[-400:])

(dest / MARK).write_text(json.dumps({
    'publisher': 'VideoLAN (official package)' + (' + VP8/VP9 plugin built by VLC Modern' if overlays else ''), 'version': info['version'], 'build': ver, 'preview': info['preview'], 'architecture': 'x86',
    'official_archive': off_zip.name, 'official_archive_sha256': info['sha256'], 'official_url': info['url'],
    'corresponding_source': f"https://github.com/videolan/vlc/tree/{info['ref']}" if info['preview'] else f'https://download.videolan.org/pub/videolan/vlc/{ver}/vlc-{ver}.tar.xz',
    'overlays': overlays, 'overlay_source': 'vlc-3.0.24.tar.xz + libvpx 1.16.0, recipe tools/media/libvlc-build' if overlays else None,
    'plugins_dat_regenerated_with': 'vlc-cache-gen.exe of the same official package',
    'license': 'LGPLv2.1+ (LibVLC), BSD (libvpx), see COPYING.txt', 'minimum_windows': '6.1.7601'}, indent=2) + '\n', encoding='utf-8')
