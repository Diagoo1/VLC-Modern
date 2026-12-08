#include "media_native.h"
#include "pcm_mixer.h"
#include <audioclient.h>
#include <mmdeviceapi.h>
#include <ksmedia.h>
#include <wrl/client.h>
#include <memory>
#include <atomic>

using Microsoft::WRL::ComPtr;
namespace {
const GUID PCMSubformat={1,0,0x0010,{0x80,0x00,0x00,0xaa,0x00,0x38,0x9b,0x71}};
const GUID FloatSubformat={3,0,0x0010,{0x80,0x00,0x00,0xaa,0x00,0x38,0x9b,0x71}};
struct Audio {
  ComPtr<IMMDeviceEnumerator> enumerator;
  ComPtr<IMMDevice> device;
  ComPtr<IAudioClient> client;
  ComPtr<IAudioRenderClient> render;
  std::unique_ptr<vlcm::PcmMixer> mixer;
  std::vector<float> scratch;
  HANDLE event=nullptr;
  WAVEFORMATEX* format=nullptr;
  uint32_t frames=0,rate=0,channels=0,bits=0,valid_bits=0,channel_mask=0,fade=0;
  bool floating=false,started=false,com=false;
  std::atomic<bool> paused{false};
  std::atomic<bool> drained{false};
  std::atomic<int32_t> error{0};
  ~Audio() {
    if(client && started) client->Stop();
    render.Reset();client.Reset();device.Reset();enumerator.Reset();
    if(format) CoTaskMemFree(format);
    if(event) CloseHandle(event);
    if(com) CoUninitialize();
  }
};
}
MN_API uint32_t MN_CALL mn_abi() {return 0x00010000u | uint32_t(sizeof(void*));}
MN_API uint32_t MN_CALL mn_sizeof(uint32_t n) {
  switch(n){case 1:return sizeof(MN_AudioInfo);case 2:return sizeof(MN_AudioSnapshot);
    case 3:return sizeof(MN_DecoderProbe);case 4:return sizeof(MN_SmtcUpdate);case 5:return sizeof(MN_SmtcCommand);default:return 0;}
}
MN_API void* MN_CALL mn_audio_open(const wchar_t* endpoint,uint32_t fade_ms,MN_AudioInfo* info,int32_t* error) {
  if(error) *error=E_INVALIDARG;
  if(!info || info->size!=sizeof(*info) || fade_ms>2000 || (endpoint && wcsnlen(endpoint,4097)>4096)) return nullptr;
  try {
    std::unique_ptr<Audio> a(new Audio());
    HRESULT hr=CoInitializeEx(nullptr,COINIT_MULTITHREADED);
    if(FAILED(hr)) {if(error)*error=hr;return nullptr;} a->com=true;
    hr=CoCreateInstance(__uuidof(MMDeviceEnumerator),nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&a->enumerator));
    if(SUCCEEDED(hr)) hr=(endpoint && *endpoint) ? a->enumerator->GetDevice(endpoint,&a->device) :
      a->enumerator->GetDefaultAudioEndpoint(eRender,eMultimedia,&a->device);
    if(SUCCEEDED(hr)) hr=a->device->Activate(__uuidof(IAudioClient),CLSCTX_INPROC_SERVER,nullptr,&a->client);
    if(SUCCEEDED(hr)) hr=a->client->GetMixFormat(&a->format);
    if(FAILED(hr)){if(error)*error=hr;return nullptr;}
    auto f=a->format;
    a->rate=f->nSamplesPerSec;a->channels=f->nChannels;a->bits=f->wBitsPerSample;
    GUID sub={};a->valid_bits=a->bits;
    if(f->wFormatTag==WAVE_FORMAT_EXTENSIBLE && f->cbSize>=22) {
      auto ext=reinterpret_cast<WAVEFORMATEXTENSIBLE*>(f);
      sub=ext->SubFormat;a->channel_mask=ext->dwChannelMask;
      a->valid_bits=ext->Samples.wValidBitsPerSample;
    }
    if(!a->channel_mask && a->channels<=2) a->channel_mask=a->channels==1?SPEAKER_FRONT_CENTER:(SPEAKER_FRONT_LEFT|SPEAKER_FRONT_RIGHT);
    uint32_t mask_channels=0;
    for(uint32_t m=a->channel_mask;m;m>>=1)mask_channels+=m&1;
    a->floating=f->wFormatTag==WAVE_FORMAT_IEEE_FLOAT || sub==FloatSubformat;
    bool integer=f->wFormatTag==WAVE_FORMAT_PCM || sub==PCMSubformat;
    if(a->rate<8000 || a->rate>192000 || a->channels<1 || a->channels>8 ||
      f->nBlockAlign!=a->channels*(a->bits/8) || mask_channels!=a->channels || (a->channel_mask&~uint32_t(0x3ffff)) ||
      !((a->floating && a->bits==32 && a->valid_bits==32) ||
        (integer && ((a->bits==16 && a->valid_bits==16) ||
         (a->bits==32 && (a->valid_bits==16 || a->valid_bits==24 || a->valid_bits==32)))))) {
      if(error)*error=AUDCLNT_E_UNSUPPORTED_FORMAT;return nullptr;
    }
    uint32_t capacity=std::min(a->rate*4, uint32_t(16*1024*1024/(2*a->channels*sizeof(float))));
    uint32_t fade=uint32_t(uint64_t(fade_ms)*a->rate/1000);
    a->fade=fade;
    if(fade>capacity/2){if(error)*error=E_INVALIDARG;return nullptr;}
    a->mixer.reset(new vlcm::PcmMixer(a->channels,capacity,fade));
    // Default shared-engine format: no format-conversion compatibility guesses.
    hr=a->client->Initialize(AUDCLNT_SHAREMODE_SHARED,AUDCLNT_STREAMFLAGS_EVENTCALLBACK,1000000,0,f,nullptr);
    if(SUCCEEDED(hr)) hr=a->client->GetBufferSize(&a->frames);
    if(SUCCEEDED(hr) && (a->frames>capacity || !a->frames)) hr=E_UNEXPECTED;
    if(SUCCEEDED(hr)) hr=a->client->GetService(IID_PPV_ARGS(&a->render));
    a->event=CreateEventW(nullptr,FALSE,FALSE,nullptr);
    if(SUCCEEDED(hr) && !a->event) hr=HRESULT_FROM_WIN32(GetLastError());
    if(SUCCEEDED(hr)) hr=a->client->SetEventHandle(a->event);
    if(FAILED(hr)){if(error)*error=hr;return nullptr;}
    a->scratch.resize(size_t(a->frames)*a->channels);
    info->rate=a->rate;info->channels=a->channels;info->capacity_frames=capacity;info->fade_frames=fade;info->format_bits=a->bits;info->channel_mask=a->channel_mask;
    a->mixer->pause(false);
    if(error)*error=S_OK;return a.release();
  } catch(...) {if(error)*error=E_OUTOFMEMORY;return nullptr;}
}
MN_API int32_t MN_CALL mn_audio_pump(void* value,uint32_t timeout_ms) {
  auto a=static_cast<Audio*>(value);if(!a || timeout_ms>100)return E_INVALIDARG;
  HRESULT hr=S_OK;
  if(a->paused.load()) {
    if(a->started){hr=a->client->Stop();a->started=false;}
    if(timeout_ms)WaitForSingleObject(a->event,timeout_ms);
    return hr;
  }
  auto state=a->mixer->snapshot();
  UINT32 padding=0;hr=a->client->GetCurrentPadding(&padding);
  if(FAILED(hr) || padding>a->frames){a->error=FAILED(hr)?hr:E_UNEXPECTED;return a->error;}
  if(state.finished) {
    // Submitted frames still belong to the output engine. Do not close/reset
    // it when the producer ring becomes empty, and do not keep adding silence.
    if(!padding) {
      if(a->started){hr=a->client->Stop();if(SUCCEEDED(hr))a->started=false;}
      if(SUCCEEDED(hr))a->drained=true;
    } else {
      if(!a->started){hr=a->client->Start();if(SUCCEEDED(hr))a->started=true;}
      if(timeout_ms)WaitForSingleObject(a->event,timeout_ms);
    }
    if(FAILED(hr))a->error=hr;return hr;
  }
  if(!a->started) {
    // Prebuffer enough source PCM to reserve an overlap tail. Starting an empty
    // engine would create a measurable silent gap before the first decoded frame.
    if(!padding && state.buffered[state.active_slot]<a->frames+(state.queued?a->fade:0) && !state.ended[state.active_slot]) {
      if(timeout_ms)WaitForSingleObject(a->event,timeout_ms);return S_FALSE;
    }
    if(!padding && state.queued && a->fade && state.ended[state.active_slot] &&
      state.buffered[state.active_slot]<=a->fade && !state.ended[state.active_slot^1] &&
      state.buffered[state.active_slot^1]<state.buffered[state.active_slot]) {
      if(timeout_ms)WaitForSingleObject(a->event,timeout_ms);return S_FALSE;
    }
  } else if(timeout_ms)WaitForSingleObject(a->event,timeout_ms);
  hr=a->client->GetCurrentPadding(&padding);
  if(FAILED(hr) || padding>a->frames){a->error=FAILED(hr)?hr:E_UNEXPECTED;return a->error;}
  UINT32 count=a->frames-padding;
  if(!count) {
    if(!a->started){hr=a->client->Start();if(SUCCEEDED(hr))a->started=true;}
    if(FAILED(hr))a->error=hr;return hr;
  }
  BYTE* output=nullptr;hr=a->render->GetBuffer(count,&output);
  if(FAILED(hr)){a->error=hr;return hr;}
  uint32_t actual=a->mixer->render(a->scratch.data(),count);
  if(actual) {
    if(a->floating) memcpy(output,a->scratch.data(),size_t(count)*a->channels*sizeof(float));
    else if(a->bits==16) {
      auto dst=reinterpret_cast<int16_t*>(output);
      for(size_t i=0;i<size_t(count)*a->channels;++i)
        dst[i]=int16_t(std::lround(std::max(-1.0f,std::min(1.0f,a->scratch[i]))*32767.0f));
    } else {
      auto dst=reinterpret_cast<int32_t*>(output);
      const int64_t scale=(int64_t(1)<<(a->valid_bits-1))-1;
      const int64_t align=int64_t(1)<<(32-a->valid_bits);
      for(size_t i=0;i<size_t(count)*a->channels;++i)
        dst[i]=int32_t(std::llround(double(std::max(-1.0f,std::min(1.0f,a->scratch[i])))*double(scale))*align);
    }
  }
  hr=a->render->ReleaseBuffer(count,actual?0:AUDCLNT_BUFFERFLAGS_SILENT);
  if(SUCCEEDED(hr) && !a->started){hr=a->client->Start();if(SUCCEEDED(hr))a->started=true;}
  if(FAILED(hr))a->error=hr;return hr;
}
MN_API void MN_CALL mn_audio_close(void* a){delete static_cast<Audio*>(a);}
MN_API uint32_t MN_CALL mn_audio_prepare(void* value,uint32_t s,uint32_t g){
  auto a=static_cast<Audio*>(value);if(!a || !a->mixer->prepare(s,g))return 0;
  a->drained=false;return 1;
}
MN_API uint32_t MN_CALL mn_audio_push(void* a,uint32_t s,uint32_t g,const float* p,uint32_t n){return a?static_cast<Audio*>(a)->mixer->push(s,g,p,n):0;}
MN_API void MN_CALL mn_audio_end(void* a,uint32_t s,uint32_t g){if(a)static_cast<Audio*>(a)->mixer->end(s,g);}
MN_API void MN_CALL mn_audio_pause(void* a,uint32_t p){if(a)static_cast<Audio*>(a)->paused=(p!=0);}
MN_API void MN_CALL mn_audio_volume(void* a,float g){if(a)static_cast<Audio*>(a)->mixer->volume(g);}
MN_API uint32_t MN_CALL mn_audio_snapshot(void* value,MN_AudioSnapshot* out){
  if(!value || !out || out->size!=sizeof(*out))return 0;
  auto a=static_cast<Audio*>(value);auto s=a->mixer->snapshot();
  out->active_slot=s.active_slot;out->queued=s.queued;out->transitions=s.transitions;
  out->position_frames=s.position_frames;out->rendered_frames=s.rendered_frames;out->underrun_frames=s.underrun_frames;
  for(int i=0;i<2;++i){out->generation[i]=s.generation[i];out->buffered[i]=s.buffered[i];out->ended[i]=s.ended[i];}
  out->finished=s.finished && a->drained.load();out->error=uint32_t(a->error.load());return 1;
}
