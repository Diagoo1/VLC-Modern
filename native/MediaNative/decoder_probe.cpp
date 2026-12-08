#include "media_native.h"
#include <d3d11.h>
#include <dxgi.h>
#include <d3d9.h>
#include <dxva2api.h>
#include <wrl/client.h>
#include <algorithm>
#include <string>
using Microsoft::WRL::ComPtr;
// Microsoft DXVA decoder profile GUIDs; explicit constants keep the helper
// buildable with SDKs which predate AV1 declarations.
static const GUID H264={0x1b81be68,0xa0c7,0x11d3,{0xb9,0x84,0x00,0xc0,0x4f,0x2e,0x73,0xc5}};
static const GUID HEVC={0x5b11d51b,0x2f4c,0x4452,{0xbc,0xc3,0x09,0xf2,0xa1,0x16,0x0c,0xc0}};
static const GUID HEVC10={0x107af0e0,0xef1a,0x4d19,{0xab,0xa8,0x67,0xa1,0x63,0x07,0x3d,0x13}};
static const GUID VP9={0x463707f8,0xa1d0,0x4585,{0x87,0x6d,0x83,0xaa,0x6d,0x60,0xb8,0x9e}};
static const GUID VP910={0xa4c749ef,0x6ecf,0x48aa,{0x84,0x48,0x50,0xa7,0xa1,0x16,0x5f,0xf7}};
static const GUID AV1={0xb8be4ccb,0xcf53,0x46ba,{0x8d,0x59,0xd6,0xb8,0xa6,0xda,0x5d,0x2a}};
static HRESULT probe_dxva2(MN_DecoderProbe* p,const GUID& profile) {
  // Windows 7's native decoder API. No D3D11VideoDevice availability guess.
  wchar_t system[MAX_PATH]={};if(!GetSystemDirectoryW(system,MAX_PATH-16))return E_FAIL;
  std::wstring base=system;
  HMODULE d3d=LoadLibraryW((base+L"\\d3d9.dll").c_str());
  HMODULE dxva=LoadLibraryW((base+L"\\dxva2.dll").c_str());
  if(!d3d || !dxva){if(d3d)FreeLibrary(d3d);if(dxva)FreeLibrary(dxva);return E_NOINTERFACE;}
  using CreateD3D=IDirect3D9*(WINAPI*)(UINT);
  using CreateService=HRESULT(WINAPI*)(IDirect3DDevice9*,REFIID,void**);
  auto create=reinterpret_cast<CreateD3D>(GetProcAddress(d3d,"Direct3DCreate9"));
  auto service=reinterpret_cast<CreateService>(GetProcAddress(dxva,"DXVA2CreateVideoService"));
  HWND window=CreateWindowExW(0,L"STATIC",L"",WS_POPUP,0,0,1,1,nullptr,nullptr,GetModuleHandleW(nullptr),nullptr);
  HRESULT hr=E_NOINTERFACE;
  {
    ComPtr<IDirect3D9> api;ComPtr<IDirect3DDevice9> device;ComPtr<IDirectXVideoDecoderService> decoder_service;
    if(create)api.Attach(create(D3D_SDK_VERSION));
    D3DPRESENT_PARAMETERS pp={};pp.Windowed=TRUE;pp.SwapEffect=D3DSWAPEFFECT_DISCARD;pp.hDeviceWindow=window;
    pp.BackBufferWidth=pp.BackBufferHeight=1;pp.BackBufferFormat=D3DFMT_UNKNOWN;
    if(api && window)hr=api->CreateDevice(D3DADAPTER_DEFAULT,D3DDEVTYPE_HAL,window,
      D3DCREATE_SOFTWARE_VERTEXPROCESSING|D3DCREATE_MULTITHREADED,&pp,&device);
    if(SUCCEEDED(hr) && service)hr=service(device.Get(),IID_PPV_ARGS(&decoder_service));
    if(SUCCEEDED(hr) && decoder_service) {
      D3DFORMAT format=D3DFORMAT(p->bits==10?MAKEFOURCC('P','0','1','0'):MAKEFOURCC('N','V','1','2'));
      UINT count=0;D3DFORMAT* formats=nullptr;hr=decoder_service->GetDecoderRenderTargets(profile,&count,&formats);
      bool has_format=false;for(UINT i=0;formats && i<std::min(count,UINT(256));++i)if(formats[i]==format)has_format=true;
      CoTaskMemFree(formats);if(SUCCEEDED(hr)&&!has_format)hr=DXGI_ERROR_UNSUPPORTED;
      DXVA2_VideoDesc desc={};desc.SampleWidth=p->width;desc.SampleHeight=p->height;desc.Format=format;
      desc.InputSampleFreq.Numerator=desc.OutputFrameFreq.Numerator=30;desc.InputSampleFreq.Denominator=desc.OutputFrameFreq.Denominator=1;
      DXVA2_ConfigPictureDecode* configs=nullptr;count=0;
      if(SUCCEEDED(hr))hr=decoder_service->GetDecoderConfigurations(profile,&desc,nullptr,&count,&configs);
      p->configuration_count=count;
      if(SUCCEEDED(hr)) {
        hr=DXGI_ERROR_UNSUPPORTED;
        for(UINT c=0;configs && c<std::min(count,UINT(64));++c) {
          UINT surfaces=std::max(UINT(1),UINT(configs[c].ConfigMinRenderTargetBuffCount));
          UINT surface_width=(p->width+63)&~UINT(63),surface_height=(p->height+63)&~UINT(63);
          if(surfaces>32 || uint64_t(surface_width)*surface_height*(p->bits==10?3:2)*surfaces>192*1024*1024)continue;
          IDirect3DSurface9* raw[32]={};
          HRESULT attempt=decoder_service->CreateSurface(surface_width,surface_height,surfaces-1,format,D3DPOOL_DEFAULT,
            0,DXVA2_VideoDecoderRenderTarget,raw,nullptr);
          ComPtr<IDirectXVideoDecoder> decoder;
          if(SUCCEEDED(attempt))attempt=decoder_service->CreateVideoDecoder(profile,&desc,&configs[c],raw,surfaces,&decoder);
          decoder.Reset();for(auto surface:raw)if(surface)surface->Release();
          if(SUCCEEDED(attempt)){hr=S_OK;p->supported=1;break;}
          hr=attempt;
        }
      }
      CoTaskMemFree(configs);
      D3DADAPTER_IDENTIFIER9 id={};if(SUCCEEDED(api->GetAdapterIdentifier(0,0,&id))) {
        p->vendor_id=id.VendorId;p->device_id=id.DeviceId;p->feature_level=0x9300;
        MultiByteToWideChar(CP_ACP,0,id.Description,-1,p->adapter,128);p->adapter[127]=0;
      }
    }
  }
  if(window)DestroyWindow(window);FreeLibrary(dxva);FreeLibrary(d3d);return hr;
}
MN_API int32_t MN_CALL mn_decoder_probe(MN_DecoderProbe* p) {
  if(!p || p->size!=sizeof(*p))return E_INVALIDARG;
  p->supported=0;p->configuration_count=0;p->adapter[0]=0;p->result=E_INVALIDARG;
  if(p->codec<1 || p->codec>4 || (p->bits!=8 && p->bits!=10) ||
    p->width<16 || p->height<16 || p->width>8192 || p->height>8192 || (p->codec==1 && p->bits!=8))return p->result;
  wchar_t system[MAX_PATH]={};if(!GetSystemDirectoryW(system,MAX_PATH-12))return E_FAIL;
  wcscat_s(system,L"\\d3d11.dll");HMODULE module=LoadLibraryW(system);
  if(!module){p->result=HRESULT_FROM_WIN32(GetLastError());return p->result;}
  using Create=HRESULT(WINAPI*)(IDXGIAdapter*,D3D_DRIVER_TYPE,HMODULE,UINT,const D3D_FEATURE_LEVEL*,UINT,UINT,ID3D11Device**,D3D_FEATURE_LEVEL*,ID3D11DeviceContext**);
  auto create=reinterpret_cast<Create>(GetProcAddress(module,"D3D11CreateDevice"));
  HRESULT hr=E_NOINTERFACE;
  {
    ComPtr<ID3D11Device> device;ComPtr<ID3D11DeviceContext> context;
    D3D_FEATURE_LEVEL feature={};
    if(create)hr=create(nullptr,D3D_DRIVER_TYPE_HARDWARE,nullptr,D3D11_CREATE_DEVICE_VIDEO_SUPPORT,
      nullptr,0,D3D11_SDK_VERSION,&device,&feature,&context);
    p->feature_level=feature;
    if(SUCCEEDED(hr)) {
      ComPtr<IDXGIDevice> dxgi;ComPtr<IDXGIAdapter> adapter;DXGI_ADAPTER_DESC desc={};
      if(SUCCEEDED(device.As(&dxgi)) && SUCCEEDED(dxgi->GetAdapter(&adapter)) && SUCCEEDED(adapter->GetDesc(&desc))) {
        p->vendor_id=desc.VendorId;p->device_id=desc.DeviceId;
        wcsncpy_s(p->adapter,desc.Description,_TRUNCATE);
      }
      ComPtr<ID3D11VideoDevice> video;hr=device.As(&video);
      if(SUCCEEDED(hr)) {
        const GUID& profile=p->codec==1?H264:p->codec==2?(p->bits==10?HEVC10:HEVC):p->codec==3?(p->bits==10?VP910:VP9):AV1;
        DXGI_FORMAT format=p->bits==10?DXGI_FORMAT_P010:DXGI_FORMAT_NV12;
        BOOL supported=FALSE;hr=video->CheckVideoDecoderFormat(&profile,format,&supported);
        if(SUCCEEDED(hr) && !supported)hr=DXGI_ERROR_UNSUPPORTED;
        D3D11_VIDEO_DECODER_DESC dd={profile,p->width,p->height,format};
        UINT count=0;
        if(SUCCEEDED(hr))hr=video->GetVideoDecoderConfigCount(&dd,&count);
        p->configuration_count=count;
        if(SUCCEEDED(hr)) {
          hr=DXGI_ERROR_UNSUPPORTED;
          for(UINT i=0;i<std::min(count,UINT(64));++i) {
            D3D11_VIDEO_DECODER_CONFIG config={};ComPtr<ID3D11VideoDecoder> decoder;
            HRESULT attempt=video->GetVideoDecoderConfig(&dd,i,&config);
            if(SUCCEEDED(attempt))attempt=video->CreateVideoDecoder(&dd,&config,&decoder);
            if(SUCCEEDED(attempt)){p->supported=1;hr=S_OK;break;}
            hr=attempt;
          }
        }
      }
    }
    // All COM references are released before unloading d3d11.dll.
  }
  FreeLibrary(module);
  if(FAILED(hr) && (p->codec<=3)) {
    const GUID& profile=p->codec==1?H264:p->codec==2?(p->bits==10?HEVC10:HEVC):(p->bits==10?VP910:VP9);
    hr=probe_dxva2(p,profile);
  }
  p->result=hr;return hr;
}
