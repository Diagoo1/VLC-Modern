#!/usr/bin/env python3
"""Acquire ONE explicitly chosen pinned optional FFmpeg pair, outside base EXE.
No latest lookup. Verifies archive SHA/size before extraction; never executes
binaries. Import the resulting folder through the player's approval dialog.
"""
from __future__ import annotations
import argparse,hashlib,json,pathlib,shutil,tempfile,time,urllib.request,urllib.parse,zipfile
from package_runtime import emit,machine,sha
HERE=pathlib.Path(__file__).resolve().parent
ALLOWED={'github.com','release-assets.githubusercontent.com','objects.githubusercontent.com'}
class LockedRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self,req,fp,code,msg,headers,newurl):
        u=urllib.parse.urlsplit(newurl)
        if u.scheme!='https' or u.hostname not in ALLOWED or u.username or u.password:raise ValueError('Unapproved redirect')
        return super().redirect_request(req,fp,code,msg,headers,newurl)
def prepare(package,output,cache=None):
    output=pathlib.Path(output).resolve()
    if output.exists():raise ValueError('Output folder already exists; it will not be replaced')
    url=urllib.parse.urlsplit(package['url'])
    if url.scheme!='https' or url.hostname!='github.com' or '/download/latest/' in url.path:raise ValueError('Unpinned URL')
    if package['archive_bytes']>300*1024*1024:raise ValueError('Archive size exceeds limit')
    with tempfile.TemporaryDirectory(prefix='vlc-media-package-') as work:
        work=pathlib.Path(work);archive=work/'download.zip'
        if cache:shutil.copyfile(cache,archive)
        else:
            deadline=time.monotonic()+900;total=0;opener=urllib.request.build_opener(LockedRedirect)
            with opener.open(urllib.request.Request(package['url'],headers={'User-Agent':'VLCModern-optional-package'}),timeout=30) as response,archive.open('wb') as f:
                while chunk:=response.read(1024*1024):
                    total+=len(chunk)
                    if total>package['archive_bytes'] or time.monotonic()>deadline:raise ValueError('Download quota/deadline')
                    f.write(chunk)
        if archive.stat().st_size!=package['archive_bytes'] or sha(archive)!=package['archive_sha256']:raise ValueError('Archive pin mismatch')
        stage=work/'prepared';stage.mkdir();license_bytes=[]
        with zipfile.ZipFile(archive) as z:
            selected={}
            for info in z.infolist():
                pure=pathlib.PurePosixPath(info.filename)
                if info.is_dir():continue
                if pure.name.lower() in ('ffmpeg.exe','ffprobe.exe') and pure.parent.name=='bin':
                    if pure.name.lower() in selected or info.file_size>256*1024*1024:raise ValueError('Duplicate or oversized media tool')
                    selected[pure.name.lower()]=info
                if pure.name.lower().startswith(('license','copying')) and info.file_size<=1024*1024:license_bytes.append(z.read(info))
            if set(selected)!={'ffmpeg.exe','ffprobe.exe'}:raise ValueError('Pair missing')
            for name,info in selected.items():
                with z.open(info) as src,(stage/name).open('wb') as dst:shutil.copyfileobj(src,dst,1024*1024)
                if machine(stage/name)!=package['machine']:raise ValueError('Architecture does not match pin')
        (stage/'FFMPEG-LICENSE.txt').write_bytes(b'\n\n'.join(license_bytes) if license_bytes else (package['license']+'\n'+package['release']+'\n').encode())
        (stage/'BUILD-SOURCE.txt').write_text(package['source_repository']+'\n'+package['release']+'\nArchive SHA-256: '+package['archive_sha256']+'\n',encoding='utf-8')
        receipt=emit(stage,'media',package['id'],package['name'],package['release'],package['license'],package['minimum_windows'])
        output.parent.mkdir(parents=True,exist_ok=True);shutil.copytree(stage,output)
        return receipt

def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--list',action='store_true');p.add_argument('--package-id');p.add_argument('--output',type=pathlib.Path);p.add_argument('--verified-archive',type=pathlib.Path)
    a=p.parse_args();catalog=json.loads((HERE/'pinned-packages.json').read_text())['packages']
    if a.list:print(json.dumps(catalog,indent=2));return
    chosen=next((p for p in catalog if p['id']==a.package_id),None)
    if chosen is None or a.output is None:p.error('Choose an exact --package-id and fresh --output folder (use --list)')
    print(json.dumps(prepare(chosen,a.output,a.verified_archive),indent=2))
if __name__=='__main__':main()
