#!/usr/bin/env python3
"""Build a pinned Windows 7 thin launcher + portable Python yt-dlp bundle.
Cross-compiles actual PE launchers; does not claim Windows execution. All inputs
must match build-lock.json and yt-dlp's committed wheel hashes. Native activation
in the player still requires real startup on the target Windows host.
"""
from __future__ import annotations
import argparse,hashlib,importlib.util,json,pathlib,re,shutil,struct,subprocess,sys,tarfile,zipfile
HERE=pathlib.Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location('package_runtime',HERE.parent/'media'/'package_runtime.py')
pkg=importlib.util.module_from_spec(spec);spec.loader.exec_module(pkg)
def pinned(path,record):
    if path.stat().st_size!=record['size'] or pkg.sha(path)!=record['sha256']:raise ValueError(f'Input pin mismatch: {path.name}')
def write_zip(path,entries):
    with zipfile.ZipFile(path,'w',compression=zipfile.ZIP_DEFLATED,compresslevel=9) as z:
        for name,data in sorted(entries):
            info=zipfile.ZipInfo(name,date_time=(2026,11,23,0,0,0));info.compress_type=zipfile.ZIP_DEFLATED;info.external_attr=0o100644<<16
            z.writestr(info,data)
def upstream_wheels(requirements):
    result={}
    for block in re.split(r'(?m)^(?=[a-zA-Z0-9][a-zA-Z0-9_-]*==)',requirements):
        m=re.match(r'([a-zA-Z0-9_-]+)==([^\s;\\]+)',block)
        if m:result[m.group(1).lower().replace('-','_')]=(m.group(2),set(re.findall(r'--hash=sha256:([0-9a-f]{64})',block)))
    return result
def main():
    ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('--architecture',choices=['x86','x64'],required=True)
    ap.add_argument('--inputs',type=pathlib.Path,required=True);ap.add_argument('--wheels',type=pathlib.Path,required=True)
    ap.add_argument('--cc',type=pathlib.Path,required=True);ap.add_argument('--output',type=pathlib.Path,required=True)
    args=ap.parse_args();lock=json.loads((HERE/'build-lock.json').read_text());arch=args.architecture
    source=args.inputs/lock['yt_dlp_source']['name'];python=args.inputs/lock['python'][arch]['name']
    pinned(source,lock['yt_dlp_source']);pinned(python,lock['python'][arch])
    source_files={}
    with tarfile.open(source,'r:gz') as tf:
        for m in tf.getmembers():
            if not m.isfile():continue
            rel='/'.join(m.name.split('/')[1:])
            if not (rel.startswith('yt_dlp/') or rel in ('bundle/requirements/default.txt','LICENSE','pyproject.toml')):continue
            if m.size>16*1024*1024 or not pkg.safe_name(rel):raise ValueError('Invalid source archive entry')
            source_files[rel]=tf.extractfile(m).read()
    approved=upstream_wheels(source_files['bundle/requirements/default.txt'].decode())
    required={'brotli','certifi','charset_normalizer','idna','mutagen','pycryptodomex','requests','urllib3','websockets','yt_dlp_ejs'}
    wheels=[]
    for w in sorted(args.wheels.glob('*.whl')):
        name,version=w.name.split('-')[:2];name=name.lower().replace('-','_')
        if name not in required:continue
        if name in {x[0] for x in wheels}:raise ValueError('Duplicate wheel')
        wanted,digests=approved[name]
        if version!=wanted or pkg.sha(w) not in digests:raise ValueError(f'Wheel not pinned by source commit: {w.name}')
        if not (w.name.endswith('any.whl') or w.name.endswith(('win32.whl' if arch=='x86' else 'win_amd64.whl'))):raise ValueError('Wrong architecture wheel')
        wheels.append((name,w))
    if {x[0] for x in wheels}!=required:raise ValueError('Missing pinned default dependency wheels')
    output=args.output.resolve();folder=output/f'vlc-youtube-win7-{arch}';work=output/f'build-{arch}'
    if folder.exists():raise ValueError('Refusing to replace an existing bundle; choose a fresh output directory')
    folder.mkdir(parents=True);work.mkdir(parents=True,exist_ok=True)
    with zipfile.ZipFile(python) as z:
        for item in z.infolist():
            if item.is_dir() or not item.filename.startswith('tools/'):continue
            rel=item.filename[len('tools/'):]
            if not pkg.safe_name(rel):raise ValueError('Invalid Python runtime path')
            if rel.startswith(('include/','libs/','Scripts/','Tools/','Lib/site-packages/')) or rel=='pythonw.exe':continue
            if item.file_size>64*1024*1024:raise ValueError('Python runtime entry quota')
            dest=folder/'python'/rel;dest.parent.mkdir(parents=True,exist_ok=True);dest.write_bytes(z.read(item))
    site=folder/'python'/'Lib'/'site-packages';site.mkdir(parents=True)
    for _,wheel in wheels:
        with zipfile.ZipFile(wheel) as z:
            for item in z.infolist():
                if item.is_dir():continue
                rel=item.filename
                if not pkg.safe_name(rel) or item.file_size>64*1024*1024:raise ValueError('Invalid wheel path')
                # Wheel .data scripts are not executed by this runtime and are
                # deliberately excluded; module and license contents are kept.
                if '.data/' in rel:continue
                dest=site/rel;dest.parent.mkdir(parents=True,exist_ok=True)
                if dest.exists():raise ValueError('Overlapping runtime wheel path')
                dest.write_bytes(z.read(item))
    entries=[(n,data) for n,data in source_files.items() if n.startswith('yt_dlp/') and '__pycache__/' not in n]
    entries.append(('yt_dlp-2026.11.23.dist-info/METADATA',b'Metadata-Version: 2.1\nName: yt-dlp\nVersion: 2026.11.23\n'))
    write_zip(site/'yt_dlp_source.zip',entries)
    (site/'yt_dlp_source.pth').write_text('yt_dlp_source.zip\n',encoding='ascii')
    (folder/'python'/'python314._pth').write_text('.\nLib\nDLLs\nLib/site-packages\nimport site\n',encoding='ascii')
    (folder/'YTDLP-LICENSE.txt').write_bytes(source_files['LICENSE'])
    pins=(HERE.parent.parent/'src/core/PlatformRuntimePins.inc').read_text()
    q=re.search(r'PinnedQuickJSX86:.*?SHA256:\s*\x27([^\x27]+)\x27;\s*FileName:\s*\x27([^\x27]+)\x27;\s*Size:\s*(\d+)',pins,re.S)
    if not q:raise ValueError('QuickJS pin not found')
    quick=args.inputs/'quickjs-ng-x86.exe';pinned(quick,dict(sha256=q[1].lower(),size=int(q[3])))
    shutil.copyfile(quick,folder/'qjs.exe')
    qlicense=HERE/'quickjs-v0.18.0-LICENSE.txt'
    pinned(qlicense,json.loads(qlicense.with_suffix('.json').read_text()))
    shutil.copyfile(qlicense,folder/'QUICKJS-LICENSE.txt')
    notices='''Optional VLC Modern resolver runtime
This aggregate includes GPL-licensed Mutagen Python source. Preserve component notices when redistributing.
yt-dlp: Unlicense (YTDLP-LICENSE.txt); complete source is python/Lib/site-packages/yt_dlp_source.zip.
PythonVista/CPython: Python Software Foundation license (python/LICENSE.txt); source https://github.com/adang1345/PythonVista/tree/v3.14.10.
QuickJS-NG: MIT (QUICKJS-LICENSE.txt); source https://github.com/quickjs-ng/quickjs/tree/v0.18.0.
QuickJS is the explicitly pinned x86 executable in both bundles. The x64 bundle requires WOW64 for this separate subprocess; no x86 DLL is loaded into x64 Python.
Default dependencies include brotli, certifi, charset-normalizer, idna, mutagen, pycryptodomex, requests, urllib3, websockets and yt-dlp-ejs.
Their exact versions/hashes are in BUILD-PROVENANCE.json; licenses are preserved in their .dist-info directories.
Pure Python modules, including Mutagen, are included as source.
The thin launcher source and reproducible build recipe are in BUILD-SOURCES. MinGW/libgcc use their runtime exceptions.
Requires Windows 7 SP1 plus KB2533623 or superseding KB3063858 (secure DLL loader) and KB2999226 or superseding Universal CRT update.
The launcher alone uses classic MSVCRT; the complete PythonVista bundle requires Universal CRT. No OS update is installed automatically.
Cross-compiled for Windows 7 SP1. Native Windows startup/decoding has not been executed on the Linux build host.
'''
    (folder/'THIRD-PARTY-NOTICES.txt').write_text(notices,encoding='utf-8')
    (folder/'README.txt').write_text('Extract this complete folder, then use Optional components > YouTube > Import an offline package.\nReview the shown digest before approval. Activation runs resolver, fixed offline dependency/TLS/crypto self-test and QuickJS on the target Windows machine.\nWindows 7 SP1 requires secure-loader KB2533623 or KB3063858 and Universal CRT KB2999226 or superseding Windows updates.\nQuickJS is a separately launched, pinned x86 executable. The x64 bundle therefore requires WOW64; all Python DLLs and the launcher match the declared bundle architecture.\nThis is a pinned optional package, not a Windows-native execution certification or a guarantee that a remote provider will serve every video.\nNo runtime or OS update is selected from an arbitrary latest URL.\n',encoding='utf-8')
    sources=folder/'BUILD-SOURCES';sources.mkdir()
    for path in [HERE/'win7_launcher.c',HERE/'build_portable_runtime.py',HERE/'build-lock.json',HERE.parent/'media'/'package_runtime.py']:
        shutil.copyfile(path,sources/path.name)
    receipt=dict(schema=1,architecture=arch,source_commit=lock['yt_dlp_source']['commit'],source_sha256=lock['yt_dlp_source']['sha256'],
      python_version=lock['python_version'],python_archive_sha256=lock['python'][arch]['sha256'],
      wheels=[dict(file=w.name,sha256=pkg.sha(w),source_hash_list='yt-dlp committed bundle/requirements/default.txt') for _,w in wheels],
      launcher_source_sha256=pkg.sha(HERE/'win7_launcher.c'),native_windows_execution='NOT_RUN',
      prerequisites=['Windows 7 SP1 or newer','KB2533623 or superseding KB3063858 secure-loader update on Windows 7','KB2999226 Universal CRT or superseding update on Windows 7']+(['WOW64 for the pinned x86 QuickJS subprocess'] if arch=='x64' else []),
      javascript_machine='x86',javascript_execution='Separate subprocess, never an in-process DLL',
      launcher_crt='classic MSVCRT',python_runtime_crt='Universal CRT (OS update required on Windows 7)',
      native_gate='Player import verifies every file, executes resolver --version, fixed offline dependency/crypto/TLS self-test, and QuickJS expression on target Windows before activation.')
    (folder/'BUILD-PROVENANCE.json').write_text(json.dumps(receipt,sort_keys=True,separators=(',',':')),encoding='utf-8')
    rows=pkg.records(folder,{'platform-runtime.json'})
    header=['static const runtime_pin runtime_pins[] = {']
    for r in rows:
        literal=json.dumps(r['path'].replace('/','\\'))
        digest=','.join('0x'+r['sha256'][i:i+2] for i in range(0,64,2))
        header.append('{L'+literal+','+str(r['size'])+'ULL,{'+digest+'}},')
    header+=['};','#define RUNTIME_PIN_COUNT (sizeof(runtime_pins)/sizeof(runtime_pins[0]))']
    (work/'runtime_pins.h').write_text('\n'.join(header),encoding='ascii')
    cc=args.cc.resolve();exe=folder/'yt-dlp.exe'
    command=[str(cc),str(HERE/'win7_launcher.c'),'-I'+str(work),'-std=c11','-municode','-Os','-s','-static','-Wall','-Wextra',
      '-Wl,--major-os-version,6,--minor-os-version,1,--major-subsystem-version,6,--minor-subsystem-version,1,--stack,8388608',
      '-Wl,--no-insert-timestamp','-lbcrypt','-o',str(exe)]
    run=subprocess.run(command,text=True,capture_output=True,timeout=180)
    (work/'compiler.log').write_text(run.stdout+run.stderr)
    if run.returncode:raise RuntimeError('Launcher compiler failed; see compiler.log')
    if pkg.machine(exe)!=(0x14c if arch=='x86' else 0x8664):raise ValueError('Compiler produced wrong architecture')
    manifest=pkg.emit(folder,'platform',f'vlc-own-win7-{arch}','2026.11.23-pythonvista3.14.10',
      'https://github.com/yt-dlp/yt-dlp/tree/'+lock['yt_dlp_source']['commit'],
      'GPL aggregate with component notices: yt-dlp Unlicense, Python PSF, Mutagen GPL, MIT/BSD/Apache/MPL dependencies','6.1.7601',platform_selftest=True)
    archive=output/(folder.name+'.zip')
    write_zip(archive,[(p.relative_to(folder).as_posix(),p.read_bytes()) for p in folder.rglob('*') if p.is_file()])
    receipt.update(manifest,launcher_bytes=exe.stat().st_size,launcher_sha256=pkg.sha(exe),bundle_bytes=archive.stat().st_size,bundle_sha256=pkg.sha(archive),
      launcher_build='CROSS_COMPILED_PE',compiler=subprocess.check_output([str(cc),'--version'],text=True).splitlines()[0])
    (output/(folder.name+'-receipt.json')).write_text(json.dumps(receipt,indent=2)+'\n')
    print(json.dumps({k:receipt[k] for k in ('architecture','launcher_build','launcher_bytes','bundle_bytes','bundle_sha256','manifest_sha256','files','native_windows_execution')},indent=2))
if __name__=='__main__':main()
