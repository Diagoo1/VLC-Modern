#!/usr/bin/env python3
"""Create reviewable offline component manifests. Never downloads or executes code.
The player requires explicit digest approval and native startup before activation.
"""
from __future__ import annotations
import argparse,hashlib,json,pathlib,re,struct
PE_EXT={'.exe','.dll','.pyd'}
def sha(path):
    with path.open('rb') as f:return hashlib.file_digest(f,'sha256').hexdigest()
def machine(path):
    with path.open('rb') as f:
        if f.read(2)!=b'MZ':raise ValueError(f'Not PE: {path.name}')
        f.seek(0x3c);offset=struct.unpack('<I',f.read(4))[0]
        if offset<64 or offset>path.stat().st_size-26:raise ValueError('PE bounds')
        f.seek(offset)
        if f.read(4)!=b'PE\0\0':raise ValueError('PE signature')
        value=struct.unpack('<H',f.read(2))[0]
        if value not in (0x14c,0x8664,0xaa64):raise ValueError('Unsupported PE machine')
        return value

def safe_name(value):
    if not re.fullmatch(r'[A-Za-z0-9_.@\-/]{1,220}',value):return False
    return all(p not in ('.','..','') and not p.endswith('.') and
      p.split('.')[0].upper() not in {'CON','PRN','AUX','NUL',*[f'COM{i}' for i in range(1,10)],*[f'LPT{i}' for i in range(1,10)]}
      for p in value.split('/'))
def records(folder,excluded):
    rows=[];total=0;seen=set()
    for p in sorted(folder.rglob('*')):
        if p.is_symlink():raise ValueError('Symlink package entry')
        if not p.is_file():continue
        rel=p.relative_to(folder).as_posix()
        if rel in excluded:continue
        if not safe_name(rel) or rel.casefold() in seen:raise ValueError(f'Invalid or duplicate bundle path {rel}')
        seen.add(rel.casefold());size=p.stat().st_size;total+=size
        if size>256*1024*1024 or total>512*1024*1024 or len(rows)>=4096:raise ValueError('Package quota')
        rows.append(dict(path=rel,size=size,sha256=sha(p),machine=machine(p) if p.suffix.lower() in PE_EXT else 0))
    return rows

def emit(folder,kind,id,version,source,license,minimum,platform_selftest=False,media_requires_sse2=False):
    folder=pathlib.Path(folder).resolve(); major,minor,build=map(int,minimum.split('.'))
    if not re.fullmatch(r'[A-Za-z0-9_.-]{1,80}',id) or not source or not license:raise ValueError('Missing package provenance')
    result=dict(schema=1,id=id,version=version,source=source,license=license,
                minimum_windows_major=major,minimum_windows_minor=minor,minimum_windows_build=build)
    if kind=='media':
        for name in ('ffmpeg','ffprobe'):
            path=folder/f'{name}.exe';result[f'{name}_bytes']=path.stat().st_size
            result[f'{name}_sha256']=sha(path)
        result['machine']=machine(folder/'ffmpeg.exe')
        if media_requires_sse2:result['requires_sse2']=True
        if machine(folder/'ffprobe.exe')!=result['machine']:raise ValueError('Architecture mismatch')
        result['documents']=[]
        total_documents=0
        for path in sorted(folder.glob('*.txt')):
            if path.is_symlink() or not path.is_file() or not safe_name(path.name):raise ValueError('Invalid notice path')
            size=path.stat().st_size;total_documents+=size
            if size<1 or size>1024*1024 or total_documents>4*1024*1024 or len(result['documents'])>=32:raise ValueError('Notice quota')
            result['documents'].append(dict(path=path.name,size=size,sha256=sha(path)))
        name='media-tools.json'
    else:
        name='platform-runtime.json' if kind=='platform' else 'playback-runtime.json'
        result['files']=records(folder,{name,'approved.dpapi'})
        if kind=='platform':
            result.update(resolver='yt-dlp.exe',javascript='qjs.exe');result['machine']=machine(folder/'yt-dlp.exe')
            if platform_selftest:result['native_self_test']=True
        else:result.update(libvlc='libvlc.dll',libvlccore='libvlccore.dll');result['machine']=machine(folder/'libvlc.dll')
        if kind=='playback' and any(x['machine'] not in (0,result['machine']) for x in result['files']):raise ValueError('Mixed LibVLC/plugin architecture')
    text=json.dumps(result,ensure_ascii=False,sort_keys=True,separators=(',',':'))
    (folder/name).write_text(text,encoding='utf-8')
    return dict(manifest=name,manifest_sha256=hashlib.sha256(text.encode()).hexdigest(),files=len(result.get('files',[])) or 2)

def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('kind',choices=['media','platform','playback']);p.add_argument('folder',type=pathlib.Path)
    for key in ('id','version','source','license'):p.add_argument('--'+key,required=True)
    p.add_argument('--minimum-windows',default='10.0.19045',help='Publisher-supported minimum major.minor.build, not a compatibility guess')
    args=p.parse_args();print(json.dumps(emit(args.folder,args.kind,args.id,args.version,args.source,args.license,args.minimum_windows),indent=2))
if __name__=='__main__':main()
