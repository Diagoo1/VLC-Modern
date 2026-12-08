#!/usr/bin/env python3
"""Cross-build actual Win7-targeted FFmpeg/ffprobe PE pairs from pinned sources.
Requires a Linux MinGW-w64 classic MSVCRT toolchain, NASM and GNU autotools.
Does not claim native Windows execution. Emits separate optional packages.
"""
from __future__ import annotations
import argparse,concurrent.futures,hashlib,json,os,pathlib,posixpath,shutil,subprocess,tarfile,time,zipfile
from package_runtime import emit,sha,machine
HERE=pathlib.Path(__file__).resolve().parent
FILTERS='aformat,anull,aresample,asplit,atrim,asetpts,anullsrc,amix,volume,afade,concat,null,scale,format,fps,select,trim,setpts,settb,transpose,hflip,vflip,rotate,zscale,tonemap,split,setparams,sidedata,showinfo,ashowinfo,color,sine,testsrc2,blackdetect,scdet,signalstats,crop,yadif,bwdif'
ENCODERS='libx264,aac,ac3,eac3,alac,flac,pcm_f32le,pcm_s16le,pcm_s24le,pcm_s32le,rawvideo,mjpeg,bmp,ffv1,wrapped_avframe'
MUXERS='mp4,mov,matroska,webm,mpegts,hls,adts,ac3,eac3,mp3,wav,flac,ogg,opus,image2,image2pipe,rawvideo,pcm_f32le,pcm_s16le,pcm_s24le,pcm_s32le,framehash,framemd5,null,hash'
PROTOCOLS='file,pipe,http,https,httpproxy,tcp,udp,rtp,crypto,data,concat,concatf,subfile,tls,mmsh,mmst'
def prepare_source(archive,destination):
    # Never trust a mutable, pre-extracted source directory. Fresh builds extract
    # verified archive members; resumes verify every original source byte again.
    existed=destination.exists();destination.mkdir(parents=True,exist_ok=True)
    count=0;total=0;seen=set()
    with tarfile.open(archive) as source:
        for item in source.getmembers():
            parts=pathlib.PurePosixPath(item.name).parts
            if not parts or len(parts)==1:continue
            if parts[0]=='/' or any(p in ('.','..') for p in parts):raise ValueError('Unsafe source path')
            relative=pathlib.Path(*parts[1:]);path=destination/relative
            if item.isdir():
                if path.is_symlink():raise ValueError('Source directory replaced by symlink')
                path.mkdir(parents=True,exist_ok=True);continue
            if not (item.isfile() or item.issym()):raise ValueError('Unsupported source member')
            if item.issym():
                # Upstream zimg uses example-file symlinks. Materialize only an
                # internal regular file, never create an escaping filesystem link.
                target=posixpath.normpath(posixpath.join(posixpath.dirname(item.name),item.linkname))
                if target.startswith('/') or target.split('/')[0]!=parts[0]:raise ValueError('Escaping source link')
                linked=source.getmember(target)
                if not linked.isfile():raise ValueError('Source link is not a regular file')
                data=source.extractfile(linked).read()
            else:data=source.extractfile(item).read()
            total+=len(data);count+=1
            if len(data)>64*1024*1024 or total>512*1024*1024 or count>50000:raise ValueError('Source archive quota')
            if str(relative) in seen or path.is_symlink():raise ValueError('Duplicate/linked source entry')
            seen.add(str(relative))
            if existed:
                if not path.is_file() or path.read_bytes()!=data:raise ValueError('Build source was modified: '+str(relative))
            else:
                path.parent.mkdir(parents=True,exist_ok=True);path.write_bytes(data);path.chmod(item.mode&0o777)

def build(arch,args,lock):
    started=time.monotonic();target='i686-w64-mingw32' if arch=='x86' else 'x86_64-w64-mingw32'
    root=args.work.resolve()/arch;root.mkdir(parents=True,exist_ok=True);prefix=root/'prefix';logs=root/'logs';logs.mkdir(exist_ok=True)
    tool=args.toolchain.resolve()/'usr';host=args.host_tools.resolve()/'usr'
    gcc=tool/'bin'/(target+'-gcc-posix');gxx=tool/'bin'/(target+'-g++-posix')
    env=os.environ.copy();env.update(PATH=str(host/'bin')+os.pathsep+str(tool/'bin')+os.pathsep+env['PATH'],
      CC=str(gcc),CXX=str(gxx),AR=str(tool/'bin'/(target+'-ar')),RANLIB=str(tool/'bin'/(target+'-ranlib')),
      NM=str(tool/'bin'/(target+'-nm')),STRIP=str(tool/'bin'/(target+'-strip')),LD=str(tool/'bin'/(target+'-ld')),
      M4=str(host/'bin/m4'),AUTOCONF=str(host/'bin/autoconf'),AUTOHEADER=str(host/'bin/autoheader'),
      AUTOM4TE=str(host/'bin/autom4te'),AUTORECONF=str(host/'bin/autoreconf'),AUTOMAKE=str(host/'bin/automake-1.17'),
      ACLOCAL=str(host/'bin/aclocal-1.17'),LIBTOOLIZE=str(host/'bin/libtoolize'),ACLOCAL_PATH=str(host/'share/aclocal'),
      AC_MACRODIR=str(host/'share/autoconf'),autom4te_perllibdir=str(host/'share/autoconf'),
      AUTOM4TE_CFG=str(host/'share/autoconf/autom4te.cfg'),AUTOMAKE_LIBDIR=str(host/'share/automake-1.17'),
      PKG_CONFIG_LIBDIR=str(prefix/'lib/pkgconfig'),PKG_CONFIG_PATH='',SOURCE_DATE_EPOCH='1793664000',TZ='UTC',LC_ALL='C')
    common=('-msse2 ' if arch=='x86' else '')+'-O2 -D_WIN32_WINNT=0x0601 -DWINVER=0x0601 -fno-ident -ffile-prefix-map='+str(root)+'=.'
    env.update(CFLAGS=common,CXXFLAGS=common,LDFLAGS='-static -static-libgcc -static-libstdc++ -Wl,--no-insert-timestamp')
    def call(name,command,cwd,timeout=1800):
        print(arch,name,flush=True)
        with (logs/(name+'.log')).open('w') as log:
            r=subprocess.run(command,cwd=cwd,env=env,stdout=log,stderr=subprocess.STDOUT,timeout=timeout)
        if r.returncode:raise RuntimeError(f'{arch} {name} failed: {logs/(name+".log")}')
    for source in lock['sources']:
        prepare_source(args.sources/source['name'],root/source['id'])
    x=root/'x264';z=root/'zimg';f=root/'ffmpeg'
    if not (prefix/'lib/libx264.a').exists():
        call('x264-configure',['bash','configure','--host='+target,'--prefix='+str(prefix),'--enable-static','--disable-cli','--disable-opencl','--disable-avs','--disable-lavf','--disable-swscale','--disable-ffms','--extra-cflags='+common],x)
        call('x264-make',['make','-j'+str(args.jobs)],x)
        call('x264-install',['make','install-lib-static'],x)
    if not (prefix/'lib/libzimg.a').exists():
        call('zimg-autogen',['sh','autogen.sh'],z)
        call('zimg-configure',['sh','configure','--host='+target,'--prefix='+str(prefix),'--disable-shared','--enable-static','--disable-testapp','--disable-example','--disable-unit-test'],z)
        call('zimg-make',['make','-j'+str(args.jobs)],z)
        call('zimg-install',['make','install'],z)
    if not (prefix/'lib/libdav1d.a').exists():
        env['PYTHONPATH']=str(host/'lib/python3/dist-packages')
        meson_cross=root/'dav1d-cross.ini'
        meson_cross.write_text('[binaries]\nc = '+repr(str(gcc))+'\nar = '+repr(env['AR'])+'\nstrip = '+repr(env['STRIP'])+'\n'
          +'pkg-config = '+repr('/usr/bin/pkg-config')+'\n[host_machine]\nsystem = \'windows\'\ncpu_family = '+repr('x86' if arch=='x86' else 'x86_64')
          +'\ncpu = '+repr('i686' if arch=='x86' else 'x86_64')+'\nendian = \'little\'\n[built-in options]\nc_args = '+repr(common.split())
          +'\nc_link_args = [\'-static\',\'-static-libgcc\',\'-Wl,--no-insert-timestamp\']\n',encoding='utf-8')
        d=root/'dav1d';db=root/'dav1d-build'
        if not (db/'build.ninja').exists():
            call('dav1d-configure',[str(host/'bin/meson'),'setup',str(db),str(d),'--prefix='+str(prefix),'--libdir=lib','--cross-file='+str(meson_cross),
              '--default-library=static','--buildtype=release','-Denable_tools=false','-Denable_tests=false','-Denable_examples=false'],root)
        call('dav1d-make',[str(host/'bin/ninja'),'-C',str(db),'-j'+str(args.jobs)],root)
        call('dav1d-install',[str(host/'bin/ninja'),'-C',str(db),'install'],root)
    flags=['--prefix='+str(prefix),'--target-os=mingw32','--arch='+('x86' if arch=='x86' else 'x86_64'),
      '--enable-cross-compile','--cc='+str(gcc),'--cxx='+str(gxx),'--ar='+env['AR'],'--ranlib='+env['RANLIB'],
      '--nm='+env['NM'],'--strip='+env['STRIP'],'--windres='+str(tool/'bin'/(target+'-windres')),
      '--pkg-config=pkg-config','--pkg-config-flags=--static','--disable-autodetect','--disable-shared','--enable-static',
      '--enable-gpl','--enable-version3','--enable-libx264','--enable-libzimg','--enable-libdav1d','--enable-schannel','--enable-w32threads',
      '--disable-doc','--disable-debug','--disable-ffplay','--disable-avdevice','--disable-devices','--disable-postproc',
      '--disable-encoders','--enable-encoder='+ENCODERS,'--disable-muxers','--enable-muxer='+MUXERS,
      '--disable-filters','--enable-filter='+FILTERS,'--disable-protocols','--enable-protocol='+PROTOCOLS,
      '--disable-d3d12va','--disable-vulkan','--disable-mediafoundation','--enable-dxva2','--enable-d3d11va',
      '--extra-cflags='+common+' -I'+str(prefix/'include'),
      '--extra-cxxflags='+common+' -I'+str(prefix/'include'),
      '--extra-ldflags=-static -static-libgcc -static-libstdc++ -L'+str(prefix/'lib')+' -Wl,--no-insert-timestamp,--major-os-version,6,--minor-os-version,1,--major-subsystem-version,6,--minor-subsystem-version,1',
      '--extra-libs=-lstdc++ -lwinpthread','--enable-small']
    call('ffmpeg-configure',['sh','configure']+flags,f)
    required=['CONFIG_LIBX264_ENCODER','CONFIG_AAC_ENCODER','CONFIG_LIBDAV1D_DECODER','CONFIG_ZSCALE_FILTER','CONFIG_TONEMAP_FILTER','CONFIG_SIDEDATA_FILTER','CONFIG_FPS_FILTER','CONFIG_SCALE_FILTER','CONFIG_FORMAT_FILTER','CONFIG_ARESAMPLE_FILTER','CONFIG_ATRIM_FILTER','CONFIG_TRIM_FILTER','CONFIG_SETPTS_FILTER','CONFIG_ASETPTS_FILTER','CONFIG_SETTB_FILTER','CONFIG_TRANSPOSE_FILTER','CONFIG_HFLIP_FILTER','CONFIG_VFLIP_FILTER','CONFIG_ROTATE_FILTER','CONFIG_HLS_DEMUXER','CONFIG_MPEGTS_MUXER','CONFIG_PCM_F32LE_MUXER','CONFIG_PCM_S16LE_MUXER','CONFIG_PCM_F32LE_ENCODER','CONFIG_RAWVIDEO_MUXER','CONFIG_RAWVIDEO_ENCODER','CONFIG_HTTP_PROTOCOL','CONFIG_HTTPS_PROTOCOL','CONFIG_UDP_PROTOCOL','CONFIG_RTP_PROTOCOL','CONFIG_RTSP_DEMUXER']
    configuration=(f/'config_components.h').read_text()
    missing=[name for name in required if '#define '+name+' 1' not in configuration]
    if missing:raise ValueError('Required media capability disabled: '+', '.join(missing))
    call('ffmpeg-make',['make','-j'+str(args.jobs),'ffmpeg.exe','ffprobe.exe'],f,3600)
    output=args.output.resolve()/('vlc-media-win7-'+arch);output.mkdir(parents=True,exist_ok=True)
    for exe in ('ffmpeg.exe','ffprobe.exe'):shutil.copyfile(f/exe,output/exe)
    notices=['VLC Modern optional Windows 7 targeted media tools\nNative Windows execution: NOT RUN in the cross-build host.\n']
    for name in ('mingw-w64-common','gcc-mingw-w64-i686-posix' if arch=='x86' else 'gcc-mingw-w64-x86-64-posix'):
        notice=tool/'share/doc'/name/'copyright'
        if notice.is_file():shutil.copyfile(notice,output/(name.upper()+'-COPYRIGHT.txt'))
    for key in ('ffmpeg','x264','zimg','dav1d'):
        source=root/key;license=source/('COPYING.GPLv3' if key=='ffmpeg' else ('COPYING' if key!='dav1d' else 'COPYING'))
        if license.exists():shutil.copyfile(license,output/(key.upper()+'-LICENSE.txt'))
    (output/'BUILD-SOURCE.txt').write_text('\n'.join(x['url']+'\nSHA-256: '+x['sha256'] for x in lock['sources'])+'\n',encoding='utf-8')
    (output/'NOTICE.txt').write_text('\n'.join(notices)+'FFmpeg + x264: GPL-3.0-or-later combination. zimg: WTFPL. dav1d: BSD-2-Clause. Classic MinGW CRT and static libgcc/libstdc++ use their runtime exceptions. Corresponding source archives and recipe are supplied separately.\n',encoding='utf-8')
    (output/'README.txt').write_text('Optional VLC Modern media toolkit: FFmpeg 7.1.6 + ffprobe, statically linked x264/zimg/dav1d.\nExtract the complete folder and use Optional components > FFmpeg and ffprobe > Import an offline package.\nTargets Windows 7 SP1 or newer. The x86 package requires an SSE2 CPU; x64 has SSE2 as part of its architecture.\nThese two binaries use classic MSVCRT and do not depend on Universal CRT, unlike the separate Python-based YouTube package.\nNative Windows execution was NOT RUN on this Linux cross-build host. The player executes both -version checks before activation and validates the needed filters/streams at feature use.\nThe tools stay outside the base EXE and run only for requested media work. The matching corresponding-source package is vlc-media-win7-corresponding-source.zip.\n',encoding='utf-8')
    compiler=subprocess.check_output([str(gcc),'--version'],text=True).splitlines()[0]
    provenance=dict(schema=1,architecture=arch,target_windows='7 SP1',requires_sse2=arch=='x86',crt='classic MSVCRT',compiler=compiler,sources=lock['sources'],configure_flags=flags,native_windows_execution='NOT_RUN')
    (output/'BUILD-PROVENANCE.txt').write_text(json.dumps(provenance,indent=2)+'\n',encoding='utf-8')
    manifest=emit(output,'media','vlc-own-media-win7-'+arch,'7.1.6-vlc-win7','https://ffmpeg.org/releases/ffmpeg-7.1.6.tar.xz','GPL-3.0-or-later; zimg WTFPL; dav1d BSD-2; runtime exceptions','6.1.7601',media_requires_sse2=arch=='x86')
    objdump=tool/'bin'/(target+'-objdump')
    imports={}
    for exe in ('ffmpeg.exe','ffprobe.exe'):
        text=subprocess.check_output([str(objdump),'-p',str(output/exe)],text=True)
        (logs/(exe+'-pe.txt')).write_text(text);imports[exe]=[line.split('DLL Name: ')[1].strip() for line in text.splitlines() if 'DLL Name: ' in line]
        if any(x.lower().startswith(('api-ms-win-crt-','ucrtbase','libstdc++-','libgcc_s_','libwinpthread-')) for x in imports[exe]):raise ValueError('Unexpected non-system/UCRT dependency')
        if machine(output/exe)!=(0x14c if arch=='x86' else 0x8664):raise ValueError('PE architecture mismatch')
    archive=args.output.resolve()/(output.name+'.zip')
    with zipfile.ZipFile(archive,'w',zipfile.ZIP_DEFLATED,compresslevel=9) as dest:
        for p in sorted(output.iterdir()):
            if p.is_file():
                info=zipfile.ZipInfo(p.name,date_time=(2026,11,3,0,0,0));info.compress_type=zipfile.ZIP_DEFLATED;info.external_attr=0o100644<<16;dest.writestr(info,p.read_bytes())
    receipt=dict(schema=1,architecture=arch,compile_status='CROSS_COMPILED_PE',native_windows_execution='NOT_RUN',elapsed_seconds=round(time.monotonic()-started,1),
      sources=lock['sources'],compiler=compiler,requires_sse2=arch=='x86',configure_flags=flags,imports=imports,manifest=manifest,archive=dict(name=archive.name,bytes=archive.stat().st_size,sha256=sha(archive)),
      binaries=[dict(name=n,bytes=(output/n).stat().st_size,sha256=sha(output/n)) for n in ('ffmpeg.exe','ffprobe.exe')])
    (args.output/(output.name+'-receipt.json')).write_text(json.dumps(receipt,indent=2)+'\n');print(json.dumps({k:receipt[k] for k in ('architecture','compile_status','elapsed_seconds','archive')},indent=2),flush=True)
    return receipt

def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--sources',type=pathlib.Path,required=True);p.add_argument('--toolchain',type=pathlib.Path,required=True);p.add_argument('--host-tools',type=pathlib.Path,required=True)
    p.add_argument('--work',type=pathlib.Path,required=True);p.add_argument('--output',type=pathlib.Path,required=True);p.add_argument('--architecture',choices=['x86','x64','both'],default='both');p.add_argument('--jobs',type=int,default=3)
    a=p.parse_args();lock=json.loads((HERE/'win7-build-lock.json').read_text())
    for src in lock['sources']:
        archive=a.sources/src['name']
        if archive.stat().st_size!=src['size'] or sha(archive)!=src['sha256']:raise ValueError('Source archive pin mismatch')
    a.output.mkdir(parents=True,exist_ok=True)
    arches=['x86','x64'] if a.architecture=='both' else [a.architecture]
    with concurrent.futures.ThreadPoolExecutor(max_workers=len(arches)) as pool:list(pool.map(lambda arch:build(arch,a,lock),arches))
if __name__=='__main__':main()
