#!/usr/bin/env python3
"""Verify a locally built libvlccore/plugin against the official package of the same version.
Usage: libvlc_build_verify.py OFFICIAL.zip BUILT_CORE.dll BUILT_PLUGIN.dll [WIN7_CHECK]
Checks: PE i386, imported DLL set (no new runtime DLLs), imported system functions vs official
(new ones listed for Win7 review), exports (core), plugin entry ABI suffix vs official plugins, VPx codecs."""
import json, os, re, sys, zipfile
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pe_exports as pe
import tempfile

off, core, plug = sys.argv[1], sys.argv[2], sys.argv[3]
z = zipfile.ZipFile(off); root = z.namelist()[0].split('/')[0]
tmp = tempfile.mkdtemp()
def extract(name):
    p = os.path.join(tmp, name.replace('/', '_')); open(p, 'wb').write(z.read(f'{root}/{name}')); return p
ocore = extract('libvlccore.dll'); oplug = extract('plugins/codec/libvpx_plugin.dll'); oref = extract('plugins/codec/libx264_plugin.dll')
def imp(p): return {k: set(v) for k, v in pe.imports(p).items()}
r = {}
oi, bi = imp(ocore), imp(core)
r['core_import_dlls'] = {'official': sorted(oi), 'built': sorted(bi), 'new_dlls': sorted(set(bi) - set(oi))}
r['core_new_functions'] = {d: sorted(bi[d] - oi.get(d, set())) for d in bi if bi[d] - oi.get(d, set())}
oe, be = set(pe.exports(ocore)), set(pe.exports(core))
r['core_exports'] = {'official': len(oe), 'built': len(be), 'missing': sorted(oe - be), 'extra': sorted(be - oe)}
pe_ = lambda p: [x for x in pe.exports(p) if x.startswith('vlc_entry')]
r['plugin_entry'] = {'official_ref': pe_(oref), 'built': pe_(plug)}
pi = imp(plug); r['plugin_import_dlls'] = sorted(pi); r['plugin_new_dlls'] = sorted(set(pi) - set(imp(oref)))
r['plugin_new_functions'] = {d: sorted(pi[d] - imp(oref).get(d, set())) for d in pi if d != 'libvlccore.dll' and pi[d] - imp(oref).get(d, set())}
data = open(plug, 'rb').read()
r['vpx_codecs'] = sorted(set(m.decode() for m in re.findall(rb'WebM Project VP[89] (?:En|De)coder', data)))
r['machine'] = {p: pe.load(p)[3] for p in (core, plug)}
print(json.dumps(r, indent=1))
