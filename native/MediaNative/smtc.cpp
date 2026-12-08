// No combase, shcore or Windows Runtime import library is linked. Windows 7
// loads this helper normally and receives E_NOTIMPL for optional SMTC.
#include "media_native.h"
#include <windows.media.h>
#include <windows.storage.streams.h>
#include <systemmediatransportcontrolsinterop.h>
#include <roapi.h>
#include <wrl/client.h>
#include <atomic>
#include <algorithm>
#include "winrt_prefixes.h"
#include <deque>
#include <memory>
#include <mutex>
#include <string>
using Microsoft::WRL::ComPtr;
using namespace ABI::Windows::Media;
using namespace ABI::Windows::Foundation;
using namespace ABI::Windows::Storage::Streams;
namespace {
using ButtonEvent=__FITypedEventHandler_2_Windows__CMedia__CSystemMediaTransportControls_Windows__CMedia__CSystemMediaTransportControlsButtonPressedEventArgs;
using PositionEvent=MNPositionEvent;
struct Commands {
  std::mutex mutex;std::deque<MN_SmtcCommand> items;bool closed=false;
  void add(uint32_t command,int64_t value=0) noexcept {
    try {
      std::lock_guard<std::mutex> lock(mutex);
      if(!closed && items.size()<32)items.push_back({sizeof(MN_SmtcCommand),command,value});
    }catch(...){} // Never propagate a C++ allocation failure through WinRT.
  }
};
template<class Interface> class HandlerBase:public Interface {
  std::atomic<ULONG> refs_{1};
public:
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid,void** out) override {
    if(!out)return E_POINTER;*out=nullptr;
    if(iid==__uuidof(IUnknown) || iid==__uuidof(Interface) || iid==__uuidof(IAgileObject)) {
      *out=static_cast<Interface*>(this);AddRef();return S_OK;
    }
    return E_NOINTERFACE;
  }
  ULONG STDMETHODCALLTYPE AddRef() override {return ++refs_;}
  ULONG STDMETHODCALLTYPE Release() override {ULONG n=--refs_;if(!n)delete this;return n;}
protected:virtual ~HandlerBase()=default;
};
class ButtonHandler final:public HandlerBase<ButtonEvent> {
  std::shared_ptr<Commands> queue_;
public:
  explicit ButtonHandler(std::shared_ptr<Commands> q):queue_(std::move(q)){}
  HRESULT STDMETHODCALLTYPE Invoke(ISystemMediaTransportControls*,ISystemMediaTransportControlsButtonPressedEventArgs* args) override {
    SystemMediaTransportControlsButton b;if(!args || FAILED(args->get_Button(&b)))return S_OK;
    switch(b) {
      case SystemMediaTransportControlsButton_Play:queue_->add(1);break;
      case SystemMediaTransportControlsButton_Pause:queue_->add(2);break;
      case SystemMediaTransportControlsButton_Stop:queue_->add(3);break;
      case SystemMediaTransportControlsButton_Next:queue_->add(4);break;
      case SystemMediaTransportControlsButton_Previous:queue_->add(5);break;
      default:break;
    }return S_OK;
  }
};
class PositionHandler final:public HandlerBase<PositionEvent> {
  std::shared_ptr<Commands> queue_;
public:
  explicit PositionHandler(std::shared_ptr<Commands> q):queue_(std::move(q)){}
  HRESULT STDMETHODCALLTYPE Invoke(ISystemMediaTransportControls*,MNPositionArgs* args) override {
    ABI::Windows::Foundation::TimeSpan p={};if(args && SUCCEEDED(args->get_RequestedPlaybackPosition(&p)) && p.Duration>=0)
      queue_->add(6,p.Duration/10000);return S_OK;
  }
};
struct Smtc {
  HMODULE combase=nullptr,shcore=nullptr;bool initialized=false,have_button=false,have_position=false;
  HRESULT(WINAPI* init)(RO_INIT_TYPE)=nullptr;
  void(WINAPI* uninit)()=nullptr;
  HRESULT(WINAPI* create_string)(PCNZWCH,UINT32,HSTRING*)=nullptr;
  HRESULT(WINAPI* delete_string)(HSTRING)=nullptr;
  HRESULT(WINAPI* factory)(HSTRING,REFIID,void**)=nullptr;
  HRESULT(WINAPI* activate)(HSTRING,IInspectable**)=nullptr;
  HRESULT(WINAPI* file_stream)(PCWSTR,DWORD,REFIID,void**)=nullptr;
  ComPtr<ISystemMediaTransportControls> control;
  ComPtr<MNControl2> control2;
  ComPtr<ISystemMediaTransportControlsDisplayUpdater> display;
  ComPtr<MNTimeline> timeline;
  EventRegistrationToken button={},position={};
  std::shared_ptr<Commands> commands=std::make_shared<Commands>();
  std::wstring title,artist,album,art;
  HSTRING string(const wchar_t* v) {
    HSTRING s=nullptr;if(v)create_string(v,uint32_t(wcsnlen(v,8192)),&s);return s;
  }
  template<class T> HRESULT get_factory(const wchar_t* name,T** value) {
    HSTRING s=string(name);HRESULT hr=factory(s,__uuidof(T),reinterpret_cast<void**>(value));delete_string(s);return hr;
  }
  ~Smtc() {
    {std::lock_guard<std::mutex> lock(commands->mutex);commands->closed=true;commands->items.clear();}
    if(control2 && have_position)control2->remove_PlaybackPositionChangeRequested(position);
    if(control && have_button)control->remove_ButtonPressed(button);
    if(control)control->put_IsEnabled(false);
    timeline.Reset();display.Reset();control2.Reset();control.Reset();
    if(initialized)uninit();
    if(shcore)FreeLibrary(shcore);if(combase)FreeLibrary(combase);
  }
};
HMODULE load_system(const wchar_t* name) {
  wchar_t path[MAX_PATH]={};if(!GetSystemDirectoryW(path,MAX_PATH-40))return nullptr;
  wcscat_s(path,L"\\");wcscat_s(path,name);return LoadLibraryW(path);
}
}
MN_API void* MN_CALL mn_smtc_open(uintptr_t window,int32_t* error) {
  if(error)*error=E_NOTIMPL;
  if(!IsWindow(reinterpret_cast<HWND>(window)))return nullptr;
  try {
    std::unique_ptr<Smtc> s(new Smtc());s->combase=load_system(L"combase.dll");if(!s->combase)return nullptr;
    #define LOAD(field,name) s->field=reinterpret_cast<decltype(s->field)>(GetProcAddress(s->combase,name));if(!s->field)return nullptr
    LOAD(init,"RoInitialize");LOAD(uninit,"RoUninitialize");LOAD(factory,"RoGetActivationFactory");
    LOAD(activate,"RoActivateInstance");LOAD(create_string,"WindowsCreateString");LOAD(delete_string,"WindowsDeleteString");
    #undef LOAD
    HRESULT hr=s->init(RO_INIT_MULTITHREADED);if(FAILED(hr)){if(error)*error=hr;return nullptr;}s->initialized=true;
    ComPtr<ISystemMediaTransportControlsInterop> interop;
    hr=s->get_factory(L"Windows.Media.SystemMediaTransportControls",interop.GetAddressOf());
    if(SUCCEEDED(hr))hr=interop->GetForWindow(reinterpret_cast<HWND>(window),IID_PPV_ARGS(&s->control));
    if(SUCCEEDED(hr))hr=s->control.As(&s->control2);
    if(SUCCEEDED(hr))hr=s->control->get_DisplayUpdater(&s->display);
    ComPtr<IInspectable> instance;HSTRING name=s->string(L"Windows.Media.SystemMediaTransportControlsTimelineProperties");
    if(SUCCEEDED(hr))hr=s->activate(name,&instance);s->delete_string(name);
    if(SUCCEEDED(hr))hr=instance.As(&s->timeline);
    if(SUCCEEDED(hr)) {
      ComPtr<ButtonEvent> handler;handler.Attach(new ButtonHandler(s->commands));
      hr=s->control->add_ButtonPressed(handler.Get(),&s->button);s->have_button=SUCCEEDED(hr);
    }
    if(SUCCEEDED(hr)) {
      ComPtr<PositionEvent> handler;handler.Attach(new PositionHandler(s->commands));
      hr=s->control2->add_PlaybackPositionChangeRequested(handler.Get(),&s->position);s->have_position=SUCCEEDED(hr);
    }
    if(SUCCEEDED(hr))hr=s->control->put_IsEnabled(true);
    if(SUCCEEDED(hr))hr=s->control->put_IsPlayEnabled(true);
    if(SUCCEEDED(hr))hr=s->control->put_IsPauseEnabled(true);
    if(SUCCEEDED(hr))hr=s->control->put_IsStopEnabled(true);
    if(FAILED(hr)){if(error)*error=hr;return nullptr;}
    s->shcore=load_system(L"shcore.dll");
    if(s->shcore)s->file_stream=reinterpret_cast<decltype(s->file_stream)>(GetProcAddress(s->shcore,"CreateRandomAccessStreamOnFile"));
    if(error)*error=S_OK;return s.release();
  }catch(...){if(error)*error=E_OUTOFMEMORY;return nullptr;}
}
MN_API int32_t MN_CALL mn_smtc_update(void* value,const MN_SmtcUpdate* u) {
  auto s=static_cast<Smtc*>(value);
  if(!s || !u || u->size!=sizeof(*u) || u->state>3 || u->position_ms<0 || u->duration_ms<0 ||
     u->position_ms>365LL*86400000 || u->duration_ms>365LL*86400000)return E_INVALIDARG;
  try {
    std::wstring title=u->title?std::wstring(u->title,wcsnlen(u->title,4096)):L"";
    std::wstring artist=u->artist?std::wstring(u->artist,wcsnlen(u->artist,4096)):L"";
    std::wstring album=u->album?std::wstring(u->album,wcsnlen(u->album,4096)):L"";
    std::wstring art=u->artwork?std::wstring(u->artwork,wcsnlen(u->artwork,4096)):L"";
    HRESULT hr=S_OK,metadata_hr=S_OK;
    if(title!=s->title || artist!=s->artist || album!=s->album || art!=s->art) {
      metadata_hr=[&]() -> HRESULT {
      hr=s->display->ClearAll();if(SUCCEEDED(hr))hr=s->display->put_Type(MediaPlaybackType_Music);
      ComPtr<IMusicDisplayProperties> music;if(SUCCEEDED(hr))hr=s->display->get_MusicProperties(&music);
      HSTRING t=s->string(title.c_str()),a=s->string(artist.c_str()),b=s->string(album.c_str());
      if(SUCCEEDED(hr))hr=music->put_Title(t);if(SUCCEEDED(hr))hr=music->put_Artist(a);
      ComPtr<IMusicDisplayProperties2> music2;if(music && SUCCEEDED(music.As(&music2)) && SUCCEEDED(hr))hr=music2->put_AlbumTitle(b);
      s->delete_string(t);s->delete_string(a);s->delete_string(b);
      if(!art.empty() && !s->file_stream)return E_NOTIMPL;
      if(!art.empty() && s->file_stream) {
        // Deliberate local artwork scope: never resolve UNC/mapped drives here.
        wchar_t drive[4]={};if(art.size()<3 || art[1]!=L':' || art[2]!=L'\\')return E_INVALIDARG;
        drive[0]=art[0];drive[1]=L':';drive[2]=L'\\';if(GetDriveTypeW(drive)!=DRIVE_FIXED)return E_INVALIDARG;
        WIN32_FILE_ATTRIBUTE_DATA fd={};
        if(!GetFileAttributesExW(art.c_str(),GetFileExInfoStandard,&fd) || fd.nFileSizeHigh ||
          fd.nFileSizeLow>8*1024*1024 || (fd.dwFileAttributes&(FILE_ATTRIBUTE_DIRECTORY|FILE_ATTRIBUTE_REPARSE_POINT)))return E_INVALIDARG;
        ComPtr<IRandomAccessStream> stream;ComPtr<MNStreamReferenceFactory> factory;ComPtr<IInspectable> reference;
        HRESULT ah=s->file_stream(art.c_str(),GENERIC_READ,IID_PPV_ARGS(&stream));
        if(SUCCEEDED(ah))ah=s->get_factory(L"Windows.Storage.Streams.RandomAccessStreamReference",factory.GetAddressOf());
        if(SUCCEEDED(ah))ah=factory->CreateFromStream(stream.Get(),reinterpret_cast<IRandomAccessStreamReference**>(reference.GetAddressOf()));
        if(SUCCEEDED(ah))ah=s->display->put_Thumbnail(reinterpret_cast<IRandomAccessStreamReference*>(reference.Get()));
        if(FAILED(ah))return ah;
      }
      if(SUCCEEDED(hr))hr=s->display->Update();
      if(FAILED(hr))return hr;s->title=title;s->artist=artist;s->album=album;s->art=art;return S_OK;
      }();
    }
    MediaPlaybackStatus state=u->state==1?MediaPlaybackStatus_Playing:u->state==2?MediaPlaybackStatus_Paused:
      u->state==3?MediaPlaybackStatus_Changing:MediaPlaybackStatus_Stopped;
    hr=s->control->put_PlaybackStatus(state);
    if(SUCCEEDED(hr))hr=s->control->put_IsNextEnabled(u->can_next!=0);
    if(SUCCEEDED(hr))hr=s->control->put_IsPreviousEnabled(u->can_previous!=0);
    ABI::Windows::Foundation::TimeSpan zero={0},end={u->duration_ms*10000},position={std::min(u->position_ms,u->duration_ms)*10000};
    if(SUCCEEDED(hr))hr=s->timeline->put_StartTime(zero);
    if(SUCCEEDED(hr))hr=s->timeline->put_EndTime(end);
    if(SUCCEEDED(hr))hr=s->timeline->put_Position(position);
    if(SUCCEEDED(hr))hr=s->timeline->put_MinSeekTime(u->can_seek?zero:position);
    if(SUCCEEDED(hr))hr=s->timeline->put_MaxSeekTime(u->can_seek?end:position);
    if(SUCCEEDED(hr))hr=s->control2->UpdateTimelineProperties(s->timeline.Get());
    // An absent/invalid cover must not freeze the independently valid player
    // state or timeline. Report the cover error after applying those fields.
    return FAILED(hr)?hr:metadata_hr;
  }catch(...){return E_OUTOFMEMORY;}
}
MN_API uint32_t MN_CALL mn_smtc_poll(void* value,MN_SmtcCommand* out) {
  auto s=static_cast<Smtc*>(value);if(!s || !out || out->size!=sizeof(*out))return 0;
  std::lock_guard<std::mutex> lock(s->commands->mutex);if(s->commands->items.empty())return 0;
  *out=s->commands->items.front();s->commands->items.pop_front();return 1;
}
MN_API void MN_CALL mn_smtc_close(void* value){delete static_cast<Smtc*>(value);}
