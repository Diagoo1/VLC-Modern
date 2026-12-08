/* VLC Modern's thin resolver launcher. No shell, registry Python lookup or PATH.
   Build inputs and every runtime file are pinned into runtime_pins.h. */
#ifndef UNICODE
#define UNICODE
#endif
#ifndef _UNICODE
#define _UNICODE
#endif
#define _WIN32_WINNT 0x0601
#include <windows.h>
#include <bcrypt.h>
#include <stdint.h>
#include <stdio.h>
#include <wchar.h>
#include <string.h>

typedef struct { const wchar_t *path; uint64_t bytes; unsigned char hash[32]; } runtime_pin;
#include "runtime_pins.h"
#define MAX_COMMAND 32767
static wchar_t root[MAX_COMMAND+1];
static HANDLE held[RUNTIME_PIN_COUNT];
static int append(wchar_t *dst,size_t *n,wchar_t c) {
    if (*n>=MAX_COMMAND) return 0;
    dst[(*n)++]=c; dst[*n]=0; return 1;
}
/* Exact MSVCRT quoting; arguments containing quotes and trailing backslashes
   are passed as data. The complete command never exceeds CreateProcessW limit. */
static int quote(wchar_t *dst,size_t *n,const wchar_t *src) {
    if (*n && !append(dst,n,L' ')) return 0;
    if (!append(dst,n,L'"')) return 0;
    while (*src) {
        size_t slashes=0;while (*src==L'\\') {++slashes;++src;}
        if (*src==L'"' || !*src) slashes*=2;
        while (slashes--) if (!append(dst,n,L'\\')) return 0;
        if (!*src) break;
        if (*src==L'"' && !append(dst,n,L'\\')) return 0;
        if (!append(dst,n,*src++)) return 0;
    }
    return append(dst,n,L'"');
}
static int pinned_path(wchar_t *dst,const wchar_t *relative) {
    size_t a=wcslen(root), b=wcslen(relative);
    if(a+b+1>MAX_COMMAND) return 0;
    memcpy(dst,root,(a+1)*sizeof(wchar_t));wcscat(dst,relative);return 1;
}
static int verify(size_t index,BCRYPT_ALG_HANDLE alg,DWORD object_bytes) {
    wchar_t path[MAX_COMMAND+1]; unsigned char buf[65536],digest[32]; DWORD got;
    const runtime_pin *pin=&runtime_pins[index];
    if(!pinned_path(path,pin->path)) return 0;
    HANDLE file=CreateFileW(path,GENERIC_READ,FILE_SHARE_READ,NULL,OPEN_EXISTING,
        FILE_ATTRIBUTE_NORMAL|FILE_FLAG_OPEN_REPARSE_POINT,NULL);
    if(file==INVALID_HANDLE_VALUE) return 0;
    BY_HANDLE_FILE_INFORMATION info;LARGE_INTEGER size;
    if(!GetFileInformationByHandle(file,&info) ||
       (info.dwFileAttributes&(FILE_ATTRIBUTE_DIRECTORY|FILE_ATTRIBUTE_REPARSE_POINT)) ||
       !GetFileSizeEx(file,&size) || (uint64_t)size.QuadPart!=pin->bytes) {CloseHandle(file);return 0;}
    unsigned char *object=HeapAlloc(GetProcessHeap(),0,object_bytes);
    BCRYPT_HASH_HANDLE hash=NULL;int ok=0;
    if(!object || BCryptCreateHash(alg,&hash,object,object_bytes,NULL,0,0)<0) goto done;
    uint64_t read=0;
    for (;;) {
        if(!ReadFile(file,buf,sizeof(buf),&got,NULL)) goto done;
        if(!got) break;
        read+=got;
        if(read>pin->bytes || BCryptHashData(hash,buf,got,0)<0) goto done;
    }
    if(read!=pin->bytes || BCryptFinishHash(hash,digest,sizeof(digest),0)<0 || memcmp(digest,pin->hash,32)) goto done;
    /* The read-only handle remains open until Python exits, preventing a file
       replacement between verification and a delayed import. */
    held[index]=file;file=INVALID_HANDLE_VALUE;ok=1;
 done:
    if(hash) BCryptDestroyHash(hash);
    if(object) HeapFree(GetProcessHeap(),0,object);
    if(file!=INVALID_HANDLE_VALUE) CloseHandle(file);
    return ok;
}
static int known(const wchar_t *relative) {
    if(!_wcsicmp(relative,L"yt-dlp.exe") || !_wcsicmp(relative,L"platform-runtime.json") ||
       !_wcsicmp(relative,L"approved.dpapi")) return 1;
    for(size_t i=0;i<RUNTIME_PIN_COUNT;i++) if(!_wcsicmp(relative,runtime_pins[i].path)) return 1;
    return 0;
}
static int scan(const wchar_t *relative,unsigned depth) {
    if(depth>24) return 0;
    wchar_t path[MAX_COMMAND+1],child[MAX_COMMAND+1];
    if(!pinned_path(path,relative) || wcslen(path)+3>MAX_COMMAND) return 0;
    wcscat(path,L"*");
    WIN32_FIND_DATAW data;HANDLE search=FindFirstFileW(path,&data);if(search==INVALID_HANDLE_VALUE) return 0;
    int ok=1;
    do {
        if(!wcscmp(data.cFileName,L".") || !wcscmp(data.cFileName,L"..")) continue;
        if(data.dwFileAttributes&FILE_ATTRIBUTE_REPARSE_POINT) {ok=0;break;}
        if(wcslen(relative)+wcslen(data.cFileName)+2>MAX_COMMAND) {ok=0;break;}
        wcscpy(child,relative);wcscat(child,data.cFileName);
        if(data.dwFileAttributes&FILE_ATTRIBUTE_DIRECTORY) {
            wcscat(child,L"\\");if(!scan(child,depth+1)) {ok=0;break;}
        } else if(!known(child)) {ok=0;break;}
    } while(FindNextFileW(search,&data));
    if(ok && GetLastError()!=ERROR_NO_MORE_FILES) ok=0;
    FindClose(search);return ok;
}
int wmain(int argc,wchar_t **argv) {
    DWORD n=GetModuleFileNameW(NULL,root,MAX_COMMAND+1);DWORD exit_code=126;
    BCRYPT_ALG_HANDLE alg=NULL;DWORD object_bytes=0,returned=0;
    if(!n || n>=MAX_COMMAND) goto done;
    wchar_t *slash=wcsrchr(root,L'\\');if(!slash) goto done;slash[1]=0;
    if(BCryptOpenAlgorithmProvider(&alg,BCRYPT_SHA256_ALGORITHM,NULL,0)<0 ||
       BCryptGetProperty(alg,BCRYPT_OBJECT_LENGTH,(PUCHAR)&object_bytes,sizeof(object_bytes),&returned,0)<0 ||
       !object_bytes || object_bytes>65536) goto done;
    for(size_t i=0;i<RUNTIME_PIN_COUNT;i++) if(!verify(i,alg,object_bytes)) goto done;
    if(!scan(L"",0)) goto done;
    wchar_t python[MAX_COMMAND+1],command[MAX_COMMAND+1]={0};size_t length=0;
    if(!pinned_path(python,L"python\\python.exe") || !quote(command,&length,python) ||
       !quote(command,&length,L"-I") || !quote(command,&length,L"-B")) goto done;
    if(argc==2 && !wcscmp(argv[1],L"--vlc-runtime-selftest")) {
        /* Fixed offline import/crypto/TLS smoke check. No user-supplied script,
           network request, token or account is used. */
        const wchar_t *test=L"import ssl,certifi,brotli,charset_normalizer,idna,mutagen,requests,urllib3,websockets,websockets.speedups,yt_dlp,yt_dlp_ejs; "
          L"from Cryptodome.Cipher import AES; "
          L"assert brotli.decompress(brotli.compress(b'vlc'))==b'vlc'; "
          L"assert len(AES.new(bytes(16),AES.MODE_ECB).encrypt(bytes(16)))==16; "
          L"ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT).load_verify_locations(certifi.where()); "
          L"print('vlc-youtube-selftest-ok')";
        if(!quote(command,&length,L"-c") || !quote(command,&length,test)) goto done;
    } else {
        if(!quote(command,&length,L"-m") || !quote(command,&length,L"yt_dlp")) goto done;
        for(int i=1;i<argc;i++) if(!quote(command,&length,argv[i])) goto done;
    }
    STARTUPINFOW startup={0};PROCESS_INFORMATION process={0};startup.cb=sizeof(startup);
    startup.dwFlags=STARTF_USESTDHANDLES;startup.hStdInput=GetStdHandle(STD_INPUT_HANDLE);
    startup.hStdOutput=GetStdHandle(STD_OUTPUT_HANDLE);startup.hStdError=GetStdHandle(STD_ERROR_HANDLE);
    /* Python stays inside the parent's Job; no breakaway is requested. */
    if(!CreateProcessW(python,command,NULL,NULL,TRUE,CREATE_UNICODE_ENVIRONMENT,NULL,root,&startup,&process)) goto done;
    CloseHandle(process.hThread);WaitForSingleObject(process.hProcess,INFINITE);
    if(!GetExitCodeProcess(process.hProcess,&exit_code)) exit_code=126;
    CloseHandle(process.hProcess);
 done:
    for(size_t i=0;i<RUNTIME_PIN_COUNT;i++) if(held[i]) CloseHandle(held[i]);
    if(alg) BCryptCloseAlgorithmProvider(alg,0);
    if(exit_code==126) fputs("The pinned resolver runtime failed validation or startup.\n",stderr);
    return (int)exit_code;
}
