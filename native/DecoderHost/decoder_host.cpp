#include "protocol.h"
#include <windows.h>
#include <stdint.h>
#include <algorithm>
#include <cmath>
#include <cstring>
#include <string>
#include <vector>
#include <memory>

namespace {
struct Instance;struct Media;struct Player;
struct Track {int id;char* name;Track* next;};
struct VLC {
  HMODULE core=nullptr,module=nullptr;
  Instance*(__cdecl* create)(int,const char*const*)=nullptr;
  void(__cdecl* release)(Instance*)=nullptr;
  const char*(__cdecl* version)()=nullptr;
  Media*(__cdecl* path)(Instance*,const char*)=nullptr;
  Media*(__cdecl* location)(Instance*,const char*)=nullptr;
  void(__cdecl* option)(Media*,const char*)=nullptr;
  void(__cdecl* media_release)(Media*)=nullptr;
  Player*(__cdecl* player_new)(Instance*)=nullptr;
  void(__cdecl* player_release)(Player*)=nullptr;
  void(__cdecl* set_media)(Player*,Media*)=nullptr;
  void(__cdecl* hwnd)(Player*,void*)=nullptr;
  int(__cdecl* play)(Player*)=nullptr;
  void(__cdecl* pause)(Player*,int)=nullptr;
  void(__cdecl* stop)(Player*)=nullptr;
  void(__cdecl* time)(Player*,int64_t)=nullptr;
  int64_t(__cdecl* get_time)(Player*)=nullptr;
  int64_t(__cdecl* length)(Player*)=nullptr;
  int(__cdecl* get_state)(Player*)=nullptr;
  int(__cdecl* seekable)(Player*)=nullptr;
  int(__cdecl* volume)(Player*,int)=nullptr;
  int(__cdecl* get_volume)(Player*)=nullptr;
  void(__cdecl* mute)(Player*,int)=nullptr;
  int(__cdecl* get_mute)(Player*)=nullptr;
  int(__cdecl* rate)(Player*,float)=nullptr;
  float(__cdecl* get_rate)(Player*)=nullptr;
  int(__cdecl* audio)(Player*,int)=nullptr;
  int(__cdecl* get_audio)(Player*)=nullptr;
  int(__cdecl* spu)(Player*,int)=nullptr;
  int(__cdecl* get_spu)(Player*)=nullptr;
  int(__cdecl* audio_count)(Player*)=nullptr;
  int(__cdecl* spu_count)(Player*)=nullptr;
  Track*(__cdecl* audio_tracks)(Player*)=nullptr;
  Track*(__cdecl* spu_tracks)(Player*)=nullptr;
  void(__cdecl* tracks_release)(Track*)=nullptr;
  int(__cdecl* slave)(Player*,unsigned,const char*,bool)=nullptr;
  void(__cdecl* device)(Player*,const char*,const char*)=nullptr;
  char*(__cdecl* get_device)(Player*)=nullptr;
  void(__cdecl* free_memory)(void*)=nullptr;
  bool load(const std::wstring& directory) {
    std::wstring base=directory;if(base.empty() || base.size()>30000)return false;
    if(base.back()!=L'\\')base+=L'\\';
    // DLLs/plugins are the same explicit verified runtime selected by parent.
    using SetSearch=BOOL(WINAPI*)(DWORD);using AddDirectory=void*(WINAPI*)(PCWSTR);
    auto set_search=reinterpret_cast<SetSearch>(GetProcAddress(GetModuleHandleW(L"kernel32.dll"),"SetDefaultDllDirectories"));
    auto add_directory=reinterpret_cast<AddDirectory>(GetProcAddress(GetModuleHandleW(L"kernel32.dll"),"AddDllDirectory"));
    if(!set_search || !add_directory || !set_search(0x1000) || !add_directory(base.c_str()))return false;
    std::vector<wchar_t> inherited(32768);DWORD size=GetEnvironmentVariableW(L"VLC_PLUGIN_PATH",inherited.data(),DWORD(inherited.size()));
    std::wstring plugins=size && size<inherited.size()?std::wstring(inherited.data(),size):base+L"plugins";
    SetEnvironmentVariableW(L"VLC_PLUGIN_PATH",plugins.c_str());
    // LibVLC 3's msvcrt getenv has an independent environment cache.
    std::wstring wide_env=L"VLC_PLUGIN_PATH="+plugins;
    int bytes=WideCharToMultiByte(CP_UTF8,0,wide_env.c_str(),-1,nullptr,0,nullptr,nullptr);
    std::vector<char> environment(size_t(bytes),0);
    if(bytes<1 || !WideCharToMultiByte(CP_UTF8,0,wide_env.c_str(),-1,environment.data(),bytes,nullptr,nullptr))return false;
    _putenv(environment.data());
    wchar_t crt_path[MAX_PATH]={};if(!GetSystemDirectoryW(crt_path,MAX_PATH-16))return false;
    wcscat_s(crt_path,L"\\msvcrt.dll");HMODULE crt=LoadLibraryW(crt_path);
    using PutEnv=int(__cdecl*)(const char*);auto putenv=crt?reinterpret_cast<PutEnv>(GetProcAddress(crt,"_putenv")):nullptr;
    if(putenv)putenv(environment.data());
    core=LoadLibraryExW((base+L"libvlccore.dll").c_str(),nullptr,0x100|0x800);
    if(!core)return false;
    module=LoadLibraryExW((base+L"libvlc.dll").c_str(),nullptr,0x100|0x800);if(!module)return false;
    #define LOAD(field,name) field=reinterpret_cast<decltype(field)>(GetProcAddress(module,name));if(!field)return false
    LOAD(create,"libvlc_new");LOAD(release,"libvlc_release");LOAD(version,"libvlc_get_version");
    LOAD(path,"libvlc_media_new_path");LOAD(location,"libvlc_media_new_location");LOAD(option,"libvlc_media_add_option");LOAD(media_release,"libvlc_media_release");
    LOAD(player_new,"libvlc_media_player_new");LOAD(player_release,"libvlc_media_player_release");LOAD(set_media,"libvlc_media_player_set_media");
    LOAD(hwnd,"libvlc_media_player_set_hwnd");LOAD(play,"libvlc_media_player_play");LOAD(pause,"libvlc_media_player_set_pause");LOAD(stop,"libvlc_media_player_stop");
    LOAD(time,"libvlc_media_player_set_time");LOAD(get_time,"libvlc_media_player_get_time");LOAD(length,"libvlc_media_player_get_length");
    LOAD(get_state,"libvlc_media_player_get_state");LOAD(seekable,"libvlc_media_player_is_seekable");
    LOAD(volume,"libvlc_audio_set_volume");LOAD(get_volume,"libvlc_audio_get_volume");LOAD(mute,"libvlc_audio_set_mute");LOAD(get_mute,"libvlc_audio_get_mute");
    LOAD(rate,"libvlc_media_player_set_rate");LOAD(get_rate,"libvlc_media_player_get_rate");LOAD(audio,"libvlc_audio_set_track");LOAD(get_audio,"libvlc_audio_get_track");
    LOAD(spu,"libvlc_video_set_spu");LOAD(get_spu,"libvlc_video_get_spu");LOAD(audio_count,"libvlc_audio_get_track_count");LOAD(spu_count,"libvlc_video_get_spu_count");
    LOAD(audio_tracks,"libvlc_audio_get_track_description");LOAD(spu_tracks,"libvlc_video_get_spu_description");LOAD(tracks_release,"libvlc_track_description_list_release");
    LOAD(slave,"libvlc_media_player_add_slave");LOAD(device,"libvlc_audio_output_device_set");LOAD(free_memory,"libvlc_free");
    get_device=reinterpret_cast<decltype(get_device)>(GetProcAddress(module,"libvlc_audio_output_device_get"));
    #undef LOAD
    return version() && version()[0]=='3' && version()[1]=='.';
  }
  ~VLC(){if(module)FreeLibrary(module);if(core)FreeLibrary(core);}
};
bool read_exact(HANDLE pipe,void* data,DWORD size) {
  auto p=static_cast<uint8_t*>(data);
  while(size){DWORD done=0;if(!ReadFile(pipe,p,size,&done,nullptr)||!done)return false;p+=done;size-=done;}return true;
}
bool write_exact(HANDLE pipe,const void* data,DWORD size) {
  auto p=static_cast<const uint8_t*>(data);
  while(size){DWORD done=0;if(!WriteFile(pipe,p,size,&done,nullptr)||!done)return false;p+=done;size-=done;}return true;
}
bool send(HANDLE pipe,dh::Op op,uint32_t seq,const void* data,uint32_t size){
  dh::Header h={dh::magic,1,op,size,seq};return write_exact(pipe,&h,sizeof(h)) && (!size||write_exact(pipe,data,size));
}
bool text(const std::vector<uint8_t>& data,size_t& offset,std::string& out,size_t maximum) {
  if(offset+4>data.size())return false;uint32_t count=0;memcpy(&count,data.data()+offset,4);offset+=4;
  if(count>maximum || offset+count>data.size())return false;
  out.assign(reinterpret_cast<const char*>(data.data()+offset),count);offset+=count;
  if(out.find('\0')!=std::string::npos || out.find('\r')!=std::string::npos || out.find('\n')!=std::string::npos)return false;
  return out.empty() || MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,out.data(),int(out.size()),nullptr,0)>0;
}
void append(std::vector<uint8_t>& data,const void* value,size_t n){auto p=static_cast<const uint8_t*>(value);data.insert(data.end(),p,p+n);}
void append_text(std::vector<uint8_t>& data,const char* value){uint32_t n=value?uint32_t(strnlen(value,256)):0;append(data,&n,4);if(n)append(data,value,n);}
bool allowed_source(const std::string& s){
  if(s.size()>32767 || s.empty())return false;
  if(s.size()>2 && s[1]==':' && (s[2]=='\\'||s[2]=='/'))return true;
  if(s.rfind("\\\\",0)==0)return true;
  for(auto scheme:{"http://","https://","rtsp://","udp://","rtp://"})if(s.rfind(scheme,0)==0)return true;
  return false;
}
}
int wmain(int argc,wchar_t** argv) {
  // Runtime path and parent window/PID are nonsecret; media stays inside IPC.
  if(argc!=4)return 20;
  wchar_t* end=nullptr;uintptr_t window=uintptr_t(_wcstoui64(argv[2],&end,10));if(!end||*end)return 21;
  uint32_t parent=wcstoul(argv[3],&end,10);if(!end||*end)return 21;
  DWORD owner=0;GetWindowThreadProcessId(reinterpret_cast<HWND>(window),&owner);if(!owner||owner!=parent)return 22;
  HANDLE parent_handle=OpenProcess(SYNCHRONIZE,FALSE,parent);if(!parent_handle)return 23;
  HANDLE input=GetStdHandle(STD_INPUT_HANDLE),output=GetStdHandle(STD_OUTPUT_HANDLE);
  SetErrorMode(SEM_FAILCRITICALERRORS|SEM_NOGPFAULTERRORBOX|SEM_NOOPENFILEERRORBOX);
  int result=0;
  try {
    VLC api;if(!api.load(argv[1])){CloseHandle(parent_handle);return 24;}
    const char* options[]={"--ignore-config","--no-spdif","--audio-replay-gain-mode=none","--audio-filter=", 
      "--no-video-title-show","--no-stats","--no-media-library","--no-one-instance","--no-snapshot-preview","--quiet","--no-audio-time-stretch"};
    Instance* instance=api.create(int(sizeof(options)/sizeof(*options)),options);if(!instance){CloseHandle(parent_handle);return 25;}
    Player* player=api.player_new(instance);if(!player){api.release(instance);CloseHandle(parent_handle);return 26;}
    api.hwnd(player,reinterpret_cast<void*>(window));
    dh::Ready ready={1,uint32_t(sizeof(void*)),0x1ff};
    bool running=send(output,dh::ready,0,&ready,sizeof(ready));uint64_t last_state=0,last_tracks=0;
    int32_t last_error=0;std::string requested_device;uint32_t sequence=0;
    while(running && WaitForSingleObject(parent_handle,0)==WAIT_TIMEOUT) {
      DWORD available=0;if(!PeekNamedPipe(input,nullptr,0,nullptr,&available,nullptr)){result=30;break;}
      if(available>=sizeof(dh::Header)) {
        dh::Header h={};if(!read_exact(input,&h,sizeof(h))){result=31;break;}
        if(h.magic!=dh::magic || h.version!=1 || h.bytes>dh::maximum_payload){result=32;break;}
        std::vector<uint8_t> data(h.bytes);if(h.bytes && !read_exact(input,data.data(),h.bytes)){result=31;break;}
        sequence=h.sequence;last_error=0;
        auto exact=[&](size_t n){return data.size()==n;};
        int32_t integer=0;int64_t wide=0;float single=0;
        if(exact(4)){memcpy(&integer,data.data(),4);memcpy(&single,data.data(),4);}if(exact(8))memcpy(&wide,data.data(),8);
        switch(h.operation) {
          case dh::open: {
            size_t offset=8;std::string source,ua,ref,slave,device;
            if(data.size()<8 || !text(data,offset,source,32767) || !text(data,offset,ua,2048) ||
              !text(data,offset,ref,4096) || !text(data,offset,slave,32767) || !text(data,offset,device,4096) ||
              offset!=data.size() || !allowed_source(source) || !slave.empty()){last_error=1001;break;}
            memcpy(&wide,data.data(),8);if(wide<0 || wide>365LL*86400000){last_error=1001;break;}
            if(!device.empty()&&!api.get_device){last_error=1011;break;}
            api.stop(player);Media* media=source.find("://")==std::string::npos?api.path(instance,source.c_str()):api.location(instance,source.c_str());
            if(!media){last_error=1002;break;}
            if(!ua.empty())api.option(media,(":http-user-agent="+ua).c_str());
            if(!ref.empty())api.option(media,(":http-referrer="+ref).c_str());
            if(wide)api.option(media,(":start-time="+std::to_string(double(wide)/1000.0)).c_str());
            api.set_media(player,media);api.media_release(media);requested_device=device;
            api.device(player,nullptr,device.empty()?nullptr:device.c_str());
            if(api.play(player)!=0)last_error=1003;
            last_tracks=0;break;
          }
          case dh::pause:if(exact(4)&&(integer==0||integer==1))api.pause(player,integer);else last_error=1001;break;
          case dh::seek:if(exact(8)&&wide>=0&&api.seekable(player))api.time(player,wide);else last_error=1004;break;
          case dh::volume:if(exact(4)&&integer>=0&&integer<=125){if(api.volume(player,integer)!=0)last_error=1005;}else last_error=1001;break;
          case dh::mute:if(exact(4)&&(integer==0||integer==1))api.mute(player,integer);else last_error=1001;break;
          case dh::rate:if(exact(4)&&std::isfinite(single)&&single>=0.25f&&single<=4.0f){if(api.rate(player,single)!=0)last_error=1006;}else last_error=1001;break;
          case dh::audio_track:if(exact(4)){if(api.audio(player,integer)!=0)last_error=1007;}else last_error=1001;break;
          case dh::subtitle_track:if(exact(4)){if(api.spu(player,integer)!=0)last_error=1007;}else last_error=1001;break;
          case dh::subtitle_file: {
            size_t at=0;std::string uri;if(!text(data,at,uri,32767)||at!=data.size()||uri.rfind("file:///",0)!=0){last_error=1001;break;}
            if(api.slave(player,0,uri.c_str(),true)!=0)last_error=1008;break;
          }
          case dh::stop:if(exact(0))api.stop(player);else last_error=1001;break;
          case dh::close:running=false;break;
          default:last_error=1009;break;
        }
        if(last_error && !send(output,dh::error,sequence,&last_error,4)){running=false;break;}
      }
      uint64_t now=GetTickCount64();
      if(now-last_state>=200) {
        dh::State s={};s.state=api.get_state(player);s.time_ms=api.get_time(player);s.length_ms=api.length(player);
        s.rate=api.get_rate(player);s.volume=api.get_volume(player);s.muted=api.get_mute(player)>0;s.seekable=api.seekable(player)!=0;
        s.audio_track=api.get_audio(player);s.subtitle_track=api.get_spu(player);
        s.audio_count=std::max(0,api.audio_count(player));s.subtitle_count=std::max(0,api.spu_count(player));s.last_error=last_error;
        if(!requested_device.empty() && s.state==3 && api.get_device) {
          char* actual=api.get_device(player);bool match=actual && requested_device==actual;if(actual)api.free_memory(actual);
          if(!match){s.last_error=1010;last_error=1010;}
        }
        if(!send(output,dh::state,sequence,&s,sizeof(s))){running=false;break;}last_state=now;
      }
      if(now-last_tracks>=2000) {
        std::vector<uint8_t> data;uint32_t total=0;append(data,&total,4);
        for(uint32_t kind=0;kind<2;++kind) {
          Track* first=kind?api.spu_tracks(player):api.audio_tracks(player);Track* item=first;
          for(uint32_t count=0;item && count<64;++count,item=item->next) {
            append(data,&kind,4);append(data,&item->id,4);append_text(data,item->name);++total;
          }if(first)api.tracks_release(first);
        }memcpy(data.data(),&total,4);
        if(!send(output,dh::tracks,sequence,data.data(),uint32_t(data.size()))){running=false;break;}last_tracks=now;
      }
      if(!available)Sleep(10);
    }
    api.stop(player);api.player_release(player);api.release(instance);
  }catch(...){result=40;}
  CloseHandle(parent_handle);return result;
}
