#!/usr/bin/env python3
"""Export exact cross-build provenance and matching source without rebuilding."""
import argparse, hashlib, json, pathlib, shutil, zipfile
from package_runtime import sha

HERE=pathlib.Path(__file__).resolve().parent

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--sources',type=pathlib.Path,required=True)
    parser.add_argument('--work',type=pathlib.Path,required=True)
    parser.add_argument('--optional-root',type=pathlib.Path,required=True)
    parser.add_argument('--evidence',type=pathlib.Path,required=True)
    args=parser.parse_args();args.evidence.mkdir(parents=True,exist_ok=True)
    lock=json.loads((HERE/'win7-build-lock.json').read_text())
    entries={}
    for source in lock['sources']:
        archive=args.sources/source['name']
        if archive.stat().st_size!=source['size'] or sha(archive)!=source['sha256']:
            raise ValueError('Source archive does not match the actual build lock')
        entries['sources/'+archive.name]=archive.read_bytes()
    for name in ('build_win7_media_tools.py','prepare_build_inputs.py','package_runtime.py',
                 'export_media_evidence.py','win7-build-lock.json','build-host-lock.json','BUILD_WIN7.md'):
        entries['recipe/'+name]=(HERE/name).read_bytes()
    runtime_index=[];capabilities={}
    for architecture in ('x86','x64'):
        for kind,prefix in (('media','media'),('youtube','youtube')):
            parent=args.optional_root/(prefix+'-win7');name='vlc-'+prefix+'-win7-'+architecture
            receipt_path=parent/(name+'-receipt.json');receipt=json.loads(receipt_path.read_text())
            archive=parent/(name+'.zip')
            expected=receipt['archive'] if kind=='media' else dict(bytes=receipt['bundle_bytes'],sha256=receipt['bundle_sha256'])
            if archive.stat().st_size!=expected['bytes'] or sha(archive)!=expected['sha256']:
                raise ValueError('Runtime ZIP changed since its build receipt')
            manifest_name='media-tools.json' if kind=='media' else 'platform-runtime.json'
            manifest=parent/name/manifest_name;parsed=json.loads(manifest.read_text())
            shutil.copyfile(receipt_path,args.evidence/receipt_path.name)
            shutil.copyfile(manifest,args.evidence/(name+'-'+manifest_name))
            runtime_index.append(dict(name=archive.name,kind=kind,architecture=architecture,bytes=archive.stat().st_size,
                sha256=sha(archive),manifest_sha256=sha(manifest),minimum_windows='7 SP1',
                native_execution='NOT_RUN',compile_status='CROSS_COMPILED_PE' if kind=='media' else 'LAUNCHER_CROSS_COMPILED_PE_WITH_PINNED_DEPENDENCIES',
                requires_sse2=parsed.get('requires_sse2',False),license=parsed['license'],
                prerequisites=receipt.get('prerequisites',[])))
            if kind=='media':entries['provenance/'+receipt_path.name]=receipt_path.read_bytes()
        configuration=args.work/architecture/'ffmpeg/config_components.h'
        text=configuration.read_text()
        enabled=[line.split()[1] for line in text.splitlines() if line.startswith('#define CONFIG_') and line.endswith(' 1')]
        capabilities[architecture]=dict(config_sha256=sha(configuration),enabled=enabled)
        for relative in ('ffmpeg/config.h','ffmpeg/config_components.h','ffmpeg/ffbuild/config.mak','x264/config.mak','dav1d-build/config.h'):
            path=args.work/architecture/relative
            if path.is_file():entries['provenance/'+architecture+'/'+relative]=path.read_bytes()
    (args.evidence/'media_capabilities.json').write_text(json.dumps(capabilities,indent=2)+'\n')
    for name in ('win7-build-lock.json','build-host-lock.json'):
        shutil.copyfile(HERE/name,args.evidence/name)
    source_manifest={name:dict(bytes=len(data),sha256=hashlib.sha256(data).hexdigest()) for name,data in sorted(entries.items())}
    entries['SOURCE-MANIFEST.json']=(json.dumps(dict(schema=1,files=source_manifest),indent=2)+'\n').encode()
    source_zip=args.optional_root/'media-win7/vlc-media-win7-corresponding-source.zip'
    with zipfile.ZipFile(source_zip,'w') as output:
        for name,data in sorted(entries.items()):
            info=zipfile.ZipInfo(name,date_time=(2026,11,3,0,0,0));info.external_attr=0o100644<<16
            info.compress_type=zipfile.ZIP_STORED if name.startswith('sources/') else zipfile.ZIP_DEFLATED
            output.writestr(info,data)
    with zipfile.ZipFile(source_zip) as check:
        if check.testzip() is not None:raise ValueError('Corresponding-source ZIP validation failed')
        for name,item in source_manifest.items():
            if hashlib.sha256(check.read(name)).hexdigest()!=item['sha256']:raise ValueError('Corresponding-source member mismatch')
    runtime_index.append(dict(name=source_zip.name,kind='corresponding_source',bytes=source_zip.stat().st_size,sha256=sha(source_zip),
        source_archives=lock['sources'],native_execution='NOT_APPLICABLE'))
    index=dict(schema=1,scope='Online agent optional artifacts; merge with separately supplied LibVLC/native helper evidence.',artifacts=runtime_index)
    (args.evidence/'optional_runtime_index.json').write_text(json.dumps(index,indent=2)+'\n')
    print(json.dumps(dict(artifacts=len(runtime_index),source_zip=source_zip.name,source_bytes=source_zip.stat().st_size,source_sha256=sha(source_zip)),indent=2))

if __name__=='__main__':main()
