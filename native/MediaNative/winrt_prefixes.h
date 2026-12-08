#pragma once
// Exact, used vtable prefixes from Microsoft's Windows SDK IDL. MinGW's
// windows.media.h forward-declares these Win10 interfaces without defining them.
// Names are private to this helper; GUIDs/vtable order are the official ABI.
// Source: microsoft/win32metadata, RecompiledIdlHeaders/winrt/windows.media.h
// and windows.storage.streams.h. No replacement COM implementation is provided.
struct MNTimeline: IInspectable {
  virtual HRESULT STDMETHODCALLTYPE get_StartTime(ABI::Windows::Foundation::TimeSpan*)=0;
  virtual HRESULT STDMETHODCALLTYPE put_StartTime(ABI::Windows::Foundation::TimeSpan)=0;
  virtual HRESULT STDMETHODCALLTYPE get_EndTime(ABI::Windows::Foundation::TimeSpan*)=0;
  virtual HRESULT STDMETHODCALLTYPE put_EndTime(ABI::Windows::Foundation::TimeSpan)=0;
  virtual HRESULT STDMETHODCALLTYPE get_MinSeekTime(ABI::Windows::Foundation::TimeSpan*)=0;
  virtual HRESULT STDMETHODCALLTYPE put_MinSeekTime(ABI::Windows::Foundation::TimeSpan)=0;
  virtual HRESULT STDMETHODCALLTYPE get_MaxSeekTime(ABI::Windows::Foundation::TimeSpan*)=0;
  virtual HRESULT STDMETHODCALLTYPE put_MaxSeekTime(ABI::Windows::Foundation::TimeSpan)=0;
  virtual HRESULT STDMETHODCALLTYPE get_Position(ABI::Windows::Foundation::TimeSpan*)=0;
  virtual HRESULT STDMETHODCALLTYPE put_Position(ABI::Windows::Foundation::TimeSpan)=0;
};
struct MNPositionArgs:IInspectable {
  virtual HRESULT STDMETHODCALLTYPE get_RequestedPlaybackPosition(ABI::Windows::Foundation::TimeSpan*)=0;
};
struct MNPositionEvent:IUnknown {
  virtual HRESULT STDMETHODCALLTYPE Invoke(ABI::Windows::Media::ISystemMediaTransportControls*,MNPositionArgs*)=0;
};
struct MNControl2:IInspectable {
  virtual HRESULT STDMETHODCALLTYPE get_AutoRepeatMode(int32_t*)=0;
  virtual HRESULT STDMETHODCALLTYPE put_AutoRepeatMode(int32_t)=0;
  virtual HRESULT STDMETHODCALLTYPE get_ShuffleEnabled(boolean*)=0;
  virtual HRESULT STDMETHODCALLTYPE put_ShuffleEnabled(boolean)=0;
  virtual HRESULT STDMETHODCALLTYPE get_PlaybackRate(double*)=0;
  virtual HRESULT STDMETHODCALLTYPE put_PlaybackRate(double)=0;
  virtual HRESULT STDMETHODCALLTYPE UpdateTimelineProperties(MNTimeline*)=0;
  virtual HRESULT STDMETHODCALLTYPE add_PlaybackPositionChangeRequested(MNPositionEvent*,EventRegistrationToken*)=0;
  virtual HRESULT STDMETHODCALLTYPE remove_PlaybackPositionChangeRequested(EventRegistrationToken)=0;
};
struct MNStreamReferenceFactory:IInspectable {
  virtual HRESULT STDMETHODCALLTYPE CreateFromFile(ABI::Windows::Storage::IStorageFile*,ABI::Windows::Storage::Streams::IRandomAccessStreamReference**)=0;
  virtual HRESULT STDMETHODCALLTYPE CreateFromUri(ABI::Windows::Foundation::IUriRuntimeClass*,ABI::Windows::Storage::Streams::IRandomAccessStreamReference**)=0;
  virtual HRESULT STDMETHODCALLTYPE CreateFromStream(ABI::Windows::Storage::Streams::IRandomAccessStream*,ABI::Windows::Storage::Streams::IRandomAccessStreamReference**)=0;
};
#ifdef __MINGW32__
__CRT_UUID_DECL(MNTimeline,0x5125316a,0xc3a2,0x475b,0x85,0x07,0x93,0x53,0x4d,0xc8,0x8f,0x15)
__CRT_UUID_DECL(MNPositionArgs,0xb4493f88,0xeb28,0x4961,0x9c,0x14,0x33,0x5e,0x44,0xf3,0xe1,0x25)
__CRT_UUID_DECL(MNPositionEvent,0x44e34f15,0xbdc0,0x50a7,0xac,0xe4,0x39,0xe9,0x1f,0xb7,0x53,0xf1)
__CRT_UUID_DECL(MNControl2,0xea98d2f6,0x7f3c,0x4af2,0xa5,0x86,0x72,0x88,0x98,0x08,0xef,0xb1)
__CRT_UUID_DECL(MNStreamReferenceFactory,0x857309dc,0x3fbf,0x4e7d,0x98,0x6f,0xef,0x3b,0x1a,0x07,0xa9,0x64)
#else
struct __declspec(uuid("5125316a-c3a2-475b-8507-93534dc88f15")) MNTimeline;
struct __declspec(uuid("b4493f88-eb28-4961-9c14-335e44f3e125")) MNPositionArgs;
struct __declspec(uuid("44e34f15-bdc0-50a7-ace4-39e91fb753f1")) MNPositionEvent;
struct __declspec(uuid("ea98d2f6-7f3c-4af2-a586-72889808efb1")) MNControl2;
struct __declspec(uuid("857309dc-3fbf-4e7d-986f-ef3b1a07a964")) MNStreamReferenceFactory;
#endif
