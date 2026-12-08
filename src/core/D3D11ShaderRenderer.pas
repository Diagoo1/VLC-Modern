unit D3D11ShaderRenderer;

interface

uses
  Winapi.Windows, Winapi.D3D11, Winapi.DXGI, Winapi.DxgiFormat, Winapi.D3DCommon, Winapi.D3DCompiler,
  System.SysUtils, System.Classes, System.SyncObjs, System.IOUtils, System.Math, System.RegularExpressions,
  LibVLC, Lut3D;

const
  // Delivered to the existing video-panel WindowProc. No renderer pointer is
  // embedded in the message, so a late message cannot dereference a freed owner.
  WM_VIDEO_EFFECT_FRAME = $8000 + $379;
  MaximumEffectPixels = 1920 * 1080;
  MaximumEffectOutputPixels = 3840 * 2160;
  MaximumEffectBufferBytes = 64 * 1024 * 1024;

function TryGetVideoFrameLayout(W, H: Cardinal; out Pitch, Lines: Cardinal;
  out BufferBytes: NativeInt): Boolean;

type
  TGPUShaderFlag = (gsAnime4K, gsCAS, gsDeband, gsACES, gsCRT, gsLevels16_235, gsBT601to709, gsLut3D);
  TGPUShaderFlags = set of TGPUShaderFlag;

  TShaderCBuffer = packed record
    TexSizeX: Single;
    TexSizeY: Single;
    InvTexX: Single;
    InvTexY: Single;
    Flags: Cardinal;
    LutEnabled: Cardinal;
    LutSize: Single;
    TimeSec: Single;
  end;

  TD3D11ShaderRenderer = class
  private
    FHwnd: HWND;
    FWidth: Cardinal;
    FHeight: Cardinal;
    FDevice: ID3D11Device;
    FContext: ID3D11DeviceContext;
    FSwapChain: IDXGISwapChain;
    FRTV: ID3D11RenderTargetView;
    FVideoTex: ID3D11Texture2D;
    FVideoSRV: ID3D11ShaderResourceView;
    FLutTex: ID3D11Texture3D;
    FLutSRV: ID3D11ShaderResourceView;
    FVertexShader: ID3D11VertexShader;
    FPixelShader: ID3D11PixelShader;
    FDefaultPS: ID3D11PixelShader;
    FSampler: ID3D11SamplerState;
    FCB: ID3D11Buffer;
    FFlags: TGPUShaderFlags;
    FLutSize: Integer;
    FFrameBuf: TBytes;
    FFramePointer: Pointer;
    FFrameWidth, FFrameHeight, FFramePitch, FFrameLines: Cardinal;
    FFrameReady, FFrameMessagePending, FFallbackPending: Boolean;
    FFallbackReason: string;
    FDeviceFeatureLevel: Cardinal;
    FRenderedFrames, FCoalescedFrames: UInt64;
    FLock: TCriticalSection;
    FInitialized: Boolean;
    FStartTick: UInt64;
    function CompileBuiltinShaders(out ErrorMsg: string): Boolean;
    function EnsureVideoTexture(W, H: Cardinal): Boolean;
    procedure RecreateRenderTarget(W, H: Cardinal);
    procedure RequestNativeFallback(const Reason: string);
    function CheckDeviceResult(HR: HRESULT; const Operation: string): Boolean;
    function GetFlags: TGPUShaderFlags;
    procedure SetFlags(const Value: TGPUShaderFlags);
  public
    constructor Create;
    destructor Destroy; override;
    function Initialize(AHwnd: HWND; AWidth, AHeight: Cardinal; out ErrorMsg: string): Boolean;
    procedure Resize(AWidth, AHeight: Cardinal);
    function UploadLut3D(const ALut: TLut3DProfile; out ErrorMsg: string): Boolean;
    function LoadCustomHLSL(const AFilePath: string; out ErrorMsg: string): Boolean;
    procedure ResetCustomHLSL;
    procedure RenderFrame(const Data: Pointer; Pitch, W, H: Cardinal);
    procedure RenderPendingFrame;
    function ConsumeNativeFallback(out Reason: string): Boolean;
    procedure AttachToPlayer(Player: Plibvlc_media_player_t);
    procedure ReleaseDevice;
    property Initialized: Boolean read FInitialized;
    property Flags: TGPUShaderFlags read GetFlags write SetFlags;
    property DeviceFeatureLevel: Cardinal read FDeviceFeatureLevel;
    property RenderedFrames: UInt64 read FRenderedFrames;
    property CoalescedFrames: UInt64 read FCoalescedFrames;
    property VideoWidth: Cardinal read FFrameWidth;
    property VideoHeight: Cardinal read FFrameHeight;
  end;

implementation

const
  BuiltinHLSL =
    'cbuffer Params : register(b0) {' + #10 +
    '  float4 TexInfo;' + #10 + // x=W, y=H, z=1/W, w=1/H
    '  uint Flags;' + #10 +
    '  uint LutEnabled;' + #10 +
    '  float LutSize;' + #10 +
    '  float TimeSec;' + #10 +
    '};' + #10 +
    'Texture2D VideoTex : register(t0);' + #10 +
    'Texture3D LutTex : register(t1);' + #10 +
    'SamplerState LinearSampler : register(s0);' + #10 +
    'struct VSOut { float4 pos : SV_POSITION; float2 uv : TEXCOORD0; };' + #10 +
    'VSOut VSMain(uint id : SV_VertexID) {' + #10 +
    '  VSOut o;' + #10 +
    '  o.uv = float2((id << 1) & 2, id & 2);' + #10 +
    '  o.pos = float4(o.uv * float2(2, -2) + float2(-1, 1), 0, 1);' + #10 +
    '  return o;' + #10 +
    '}' + #10 +
    'float Luma(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }' + #10 +
    'float4 PSMain(VSOut i) : SV_TARGET {' + #10 +
    '  float2 px = TexInfo.zw;' + #10 +
    '  float3 c = VideoTex.Sample(LinearSampler, i.uv).rgb;' + #10 +
    '  if ((Flags & 1) != 0) {' + #10 + // gsAnime4K: legacy setting name; SDR Sobel edge-aware sharpen, not upscaling
    '    float3 tl = VideoTex.Sample(LinearSampler, i.uv + float2(-px.x, -px.y)).rgb;' + #10 +
    '    float3 t  = VideoTex.Sample(LinearSampler, i.uv + float2(0, -px.y)).rgb;' + #10 +
    '    float3 tr = VideoTex.Sample(LinearSampler, i.uv + float2(px.x, -px.y)).rgb;' + #10 +
    '    float3 l  = VideoTex.Sample(LinearSampler, i.uv + float2(-px.x, 0)).rgb;' + #10 +
    '    float3 r  = VideoTex.Sample(LinearSampler, i.uv + float2(px.x, 0)).rgb;' + #10 +
    '    float3 bl = VideoTex.Sample(LinearSampler, i.uv + float2(-px.x, px.y)).rgb;' + #10 +
    '    float3 b  = VideoTex.Sample(LinearSampler, i.uv + float2(0, px.y)).rgb;' + #10 +
    '    float3 br = VideoTex.Sample(LinearSampler, i.uv + float2(px.x, px.y)).rgb;' + #10 +
    '    float gx = Luma(tr + 2*r + br) - Luma(tl + 2*l + bl);' + #10 +
    '    float gy = Luma(bl + 2*b + br) - Luma(tl + 2*t + tr);' + #10 +
    '    float edge = saturate(sqrt(gx*gx + gy*gy) * 1.8);' + #10 +
    '    float3 blur = (t + b + l + r) * 0.25;' + #10 +
    '    c = saturate(c + (c - blur) * (0.45 + 0.85 * edge));' + #10 +
    '  }' + #10 +
    '  if ((Flags & 2) != 0) {' + #10 + // gsCAS: local contrast-adaptive sharpening approximation
    '    float3 t = VideoTex.Sample(LinearSampler, i.uv + float2(0, -px.y)).rgb;' + #10 +
    '    float3 b = VideoTex.Sample(LinearSampler, i.uv + float2(0, px.y)).rgb;' + #10 +
    '    float3 l = VideoTex.Sample(LinearSampler, i.uv + float2(-px.x, 0)).rgb;' + #10 +
    '    float3 r = VideoTex.Sample(LinearSampler, i.uv + float2(px.x, 0)).rgb;' + #10 +
    '    float3 mn = min(c, min(min(t, b), min(l, r)));' + #10 +
    '    float3 mx = max(c, max(max(t, b), max(l, r)));' + #10 +
    '    float3 amp = saturate(min(mn, 1.0 - mx) / max(mx, 1e-4)) * 0.35;' + #10 +
    '    c = saturate(c + (c - (t + b + l + r) * 0.25) * amp * 2.2);' + #10 +
    '  }' + #10 +
    '  if ((Flags & 4) != 0) {' + #10 + // gsDeband: lightweight noise dither (not a full debanding pass)
    '    float2 p = floor(i.uv * TexInfo.xy);' + #10 +
    '    float d = frac(sin(dot(p, float2(12.9898, 78.233))) * 43758.5453) - 0.5;' + #10 +
    '    c = saturate(c + d * (1.5 / 255.0));' + #10 +
    '  }' + #10 +
    '  if ((Flags & 8) != 0) {' + #10 + // gsACES: SDR filmic curve; cannot recover HDR from an RV32 input
    '    float3 x = c * 1.15;' + #10 +
    '    c = saturate((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14));' + #10 +
    '  }' + #10 +
    '  if ((Flags & 16) != 0) {' + #10 + // gsCRT: Scanlines
    '    float scan = 0.88 + 0.12 * sin(i.uv.y * TexInfo.y * 3.14159265);' + #10 +
    '    c *= scan;' + #10 +
    '  }' + #10 +
    '  if ((Flags & 32) != 0) {' + #10 + // gsLevels16_235: TV (16-235) -> PC (0-255)
    '    c = saturate((c - (16.0 / 255.0)) * (255.0 / 219.0));' + #10 +
    '  }' + #10 +
    '  if ((Flags & 64) != 0) {' + #10 + // gsBT601to709: Color Matrix
    '    float3 r709;' + #10 +
    '    r709.r = dot(c, float3(1.0440, -0.0440, 0.0000));' + #10 +
    '    r709.g = dot(c, float3(0.0000,  0.9648, 0.0352));' + #10 +
    '    r709.b = dot(c, float3(0.0000,  0.0095, 0.9905));' + #10 +
    '    c = saturate(r709);' + #10 +
    '  }' + #10 +
    '  if ((LutEnabled != 0) && (LutSize >= 2.0)) {' + #10 + // Real 3D LUT Texture3D
    '    float3 uvw = (saturate(c) * (LutSize - 1.0) + 0.5) / LutSize;' + #10 +
    '    c = LutTex.Sample(LinearSampler, uvw).rgb;' + #10 +
    '  }' + #10 +
    '  return float4(c, 1.0);' + #10 +
    '}';

function TryGetVideoFrameLayout(W, H: Cardinal; out Pitch, Lines: Cardinal;
  out BufferBytes: NativeInt): Boolean;
var RowBytes, PaddedRows, Total: UInt64;
begin
  Result := False; Pitch := 0; Lines := 0; BufferBytes := 0;
  // The custom path is an explicitly bounded SDR effect path. Native LibVLC
  // output remains available for larger frames without these CPU allocations.
  if (W = 0) or (H = 0) or (W > 8192) or (H > 8192) or
     (UInt64(W) * H > MaximumEffectPixels) then Exit;
  RowBytes := (UInt64(W) * 4 + 31) and not UInt64(31);
  PaddedRows := (UInt64(H) + 31) and not UInt64(31);
  Total := RowBytes * PaddedRows;
  if (Total = 0) or (Total + 31 > MaximumEffectBufferBytes) or
     (Total + 31 > UInt64(High(NativeInt))) then Exit;
  Pitch := Cardinal(RowBytes); Lines := Cardinal(PaddedRows);
  BufferBytes := NativeInt(Total);
  Result := True;
end;

function VlcLockCB(Opaque: Pointer; Planes: PPointer): Pointer; cdecl;
var Renderer: TD3D11ShaderRenderer;
begin
  Result := nil;
  if Planes <> nil then Planes^ := nil;
  if (Opaque = nil) or (Planes = nil) then Exit;
  Renderer := TD3D11ShaderRenderer(Opaque);
  Renderer.FLock.Enter;
  // The lock spans native decoder writes, not just the pointer hand-off.
  Planes^ := Renderer.FFramePointer;
  Result := Opaque;
end;

procedure VlcUnlockCB(Opaque, Picture: Pointer; const Planes: PPointer); cdecl;
begin
  if (Opaque <> nil) and (Picture = Opaque) then
    TD3D11ShaderRenderer(Opaque).FLock.Leave;
end;

procedure VlcDisplayCB(Opaque, Picture: Pointer); cdecl;
var Renderer: TD3D11ShaderRenderer;
begin
  if (Opaque = nil) or (Picture <> Opaque) then Exit;
  Renderer := TD3D11ShaderRenderer(Opaque);
  Renderer.FLock.Enter;
  try
  try
    if not Renderer.FInitialized or (Renderer.FFramePointer = nil) then Exit;
    if Renderer.FFrameReady then Inc(Renderer.FCoalescedFrames);
    Renderer.FFrameReady := True;
    if not Renderer.FFrameMessagePending then
    begin
      Renderer.FFrameMessagePending := True;
      if not PostMessage(Renderer.FHwnd, WM_VIDEO_EFFECT_FRAME, 0, 0) then
      begin
        Renderer.FFrameMessagePending := False;
        Renderer.RequestNativeFallback('Unable to notify video output');
      end;
    end;
  except
    // Exceptions must never escape through a LibVLC C callback.
    Renderer.RequestNativeFallback('Video frame delivery failed');
  end;
  finally Renderer.FLock.Leave; end;
end;

function VlcFormatCB(Opaque: PPointer; Chroma: PAnsiChar;
  Width, Height, Pitches, Lines: PCardinal): Cardinal; cdecl;
var Renderer: TD3D11ShaderRenderer; Pitch, RowCount: Cardinal; Bytes: NativeInt;
begin
  Result := 0;
  if (Opaque = nil) or (Opaque^ = nil) or (Chroma = nil) or
     (Width = nil) or (Height = nil) or (Pitches = nil) or (Lines = nil) then Exit;
  Renderer := TD3D11ShaderRenderer(Opaque^);
  Renderer.FLock.Enter;
  try
  try
    if not Renderer.FInitialized then Exit;
    if not TryGetVideoFrameLayout(Width^, Height^, Pitch, RowCount, Bytes) then
    begin
      Renderer.RequestNativeFallback('Native output is required for this frame size');
      Exit;
    end;
    // VLC requires each returned plane to be aligned to 32 bytes. Padding both
    // pitch and line count also accommodates optimized decoder/converter writes.
    Renderer.FFramePointer := nil;
    SetLength(Renderer.FFrameBuf, Bytes + 31);
    Renderer.FFramePointer := Pointer((NativeUInt(@Renderer.FFrameBuf[0]) + 31) and not NativeUInt(31));
    Renderer.FFrameWidth := Width^; Renderer.FFrameHeight := Height^;
    Renderer.FFramePitch := Pitch; Renderer.FFrameLines := RowCount;
    Renderer.FFrameReady := False;
    Chroma[0] := 'R'; Chroma[1] := 'V'; Chroma[2] := '3'; Chroma[3] := '2';
    Pitches^ := Pitch; Lines^ := RowCount;
    Result := 1;
  except
    Renderer.FFramePointer := nil;
    SetLength(Renderer.FFrameBuf, 0);
    Renderer.RequestNativeFallback('Unable to allocate the video effect buffer');
  end;
  finally Renderer.FLock.Leave; end;
end;

procedure VlcCleanupCB(Opaque: Pointer); cdecl;
var Renderer: TD3D11ShaderRenderer;
begin
  if Opaque = nil then Exit;
  Renderer := TD3D11ShaderRenderer(Opaque);
  Renderer.FLock.Enter;
  try
    Renderer.FFrameReady := False;
    Renderer.FFramePointer := nil;
    SetLength(Renderer.FFrameBuf, 0);
  finally Renderer.FLock.Leave; end;
end;

constructor TD3D11ShaderRenderer.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FStartTick := GetTickCount64;
  FFlags := [];
end;

destructor TD3D11ShaderRenderer.Destroy;
begin
  ReleaseDevice;
  FreeAndNil(FLock);
  inherited Destroy;
end;

procedure TD3D11ShaderRenderer.ReleaseDevice;
begin
  FLock.Enter;
  try
    FInitialized := False;
    FFrameReady := False; FFrameMessagePending := False;
    FFramePointer := nil;
    if FContext <> nil then FContext.ClearState;
    FRTV := nil;
    FVideoSRV := nil;
    FVideoTex := nil;
    FLutSRV := nil;
    FLutTex := nil;
    FPixelShader := nil;
    FDefaultPS := nil;
    FVertexShader := nil;
    FSampler := nil;
    FCB := nil;
    FSwapChain := nil;
    FContext := nil;
    FDevice := nil;
    SetLength(FFrameBuf, 0);
    FFrameWidth := 0; FFrameHeight := 0; FFramePitch := 0; FFrameLines := 0;
    FDeviceFeatureLevel := 0;
  finally
    FLock.Leave;
  end;
end;

function TD3D11ShaderRenderer.CompileBuiltinShaders(out ErrorMsg: string): Boolean;
var
  VSBlob, PSBlob, ErrBlob: ID3DBlob;
  HR: HRESULT;
  Src: AnsiString;
begin
  Result := False;
  ErrorMsg := '';
  Src := AnsiString(BuiltinHLSL);

  HR := D3DCompile(PAnsiChar(Src), Length(Src), 'VLCModernBuiltin.hlsl', nil, nil,
    'VSMain', 'vs_4_0', 0, 0, VSBlob, ErrBlob);
  if Failed(HR) then
  begin
    if ErrBlob <> nil then ErrorMsg := string(PAnsiChar(ErrBlob.GetBufferPointer))
    else ErrorMsg := Format('VS compile failed: 0x%.8x', [HR]);
    Exit;
  end;

  HR := FDevice.CreateVertexShader(VSBlob.GetBufferPointer, VSBlob.GetBufferSize, nil, @FVertexShader);
  if Failed(HR) then
  begin
    ErrorMsg := Format('CreateVertexShader failed: 0x%.8x', [HR]);
    Exit;
  end;

  ErrBlob := nil;
  HR := D3DCompile(PAnsiChar(Src), Length(Src), 'VLCModernBuiltin.hlsl', nil, nil,
    'PSMain', 'ps_4_0', 0, 0, PSBlob, ErrBlob);
  if Failed(HR) then
  begin
    if ErrBlob <> nil then ErrorMsg := string(PAnsiChar(ErrBlob.GetBufferPointer))
    else ErrorMsg := Format('PS compile failed: 0x%.8x', [HR]);
    Exit;
  end;

  HR := FDevice.CreatePixelShader(PSBlob.GetBufferPointer, PSBlob.GetBufferSize, nil, FDefaultPS);
  if Failed(HR) then
  begin
    ErrorMsg := Format('CreatePixelShader failed: 0x%.8x', [HR]);
    Exit;
  end;
  FPixelShader := FDefaultPS;
  Result := True;
end;

procedure TD3D11ShaderRenderer.RequestNativeFallback(const Reason: string);
begin
  // Only a small state change. The UI owns stop/detach/restart, never a VLC callback.
  FInitialized := False;
  if FFallbackReason = '' then FFallbackReason := Copy(Reason, 1, 200);
  FFallbackPending := True;
end;

function TD3D11ShaderRenderer.CheckDeviceResult(HR: HRESULT; const Operation: string): Boolean;
begin
  Result := Succeeded(HR);
  if not Result then RequestNativeFallback(Operation + Format(' (0x%.8x)', [HR]));
end;

function TD3D11ShaderRenderer.ConsumeNativeFallback(out Reason: string): Boolean;
begin
  FLock.Enter;
  try
    Result := FFallbackPending;
    Reason := FFallbackReason;
    FFallbackPending := False;
  finally FLock.Leave; end;
end;

function TD3D11ShaderRenderer.GetFlags: TGPUShaderFlags;
begin
  FLock.Enter;
  try Result := FFlags; finally FLock.Leave; end;
end;

procedure TD3D11ShaderRenderer.SetFlags(const Value: TGPUShaderFlags);
begin
  FLock.Enter;
  try FFlags := Value; finally FLock.Leave; end;
end;

procedure TD3D11ShaderRenderer.RecreateRenderTarget(W, H: Cardinal);
var BackBuf: ID3D11Texture2D;
begin
  if (FSwapChain = nil) or (FDevice = nil) or (FContext = nil) then Exit;
  if (W = 0) or (H = 0) then Exit; // minimized window
  if (W > 16384) or (H > 16384) or (UInt64(W) * H > MaximumEffectOutputPixels) then
  begin RequestNativeFallback('Output window dimensions are unsupported'); Exit; end;
  // ResizeBuffers requires releasing both application and context references.
  FContext.ClearState;
  FRTV := nil;
  if not CheckDeviceResult(FSwapChain.ResizeBuffers(0, W, H, DXGI_FORMAT_UNKNOWN, 0), 'ResizeBuffers failed') then Exit;
  if not CheckDeviceResult(FSwapChain.GetBuffer(0, ID3D11Texture2D, BackBuf), 'Output buffer unavailable') then Exit;
  CheckDeviceResult(FDevice.CreateRenderTargetView(BackBuf, nil, FRTV), 'Output target creation failed');
end;

function TD3D11ShaderRenderer.Initialize(AHwnd: HWND; AWidth, AHeight: Cardinal; out ErrorMsg: string): Boolean;
var SwapDesc: DXGI_SWAP_CHAIN_DESC; FeatLevel: D3D_FEATURE_LEVEL; HR: HRESULT;
    BackBuf: ID3D11Texture2D; SampDesc: D3D11_SAMPLER_DESC; CBDesc: D3D11_BUFFER_DESC;
begin
  Result := False; ErrorMsg := '';
  ReleaseDevice;
  FFallbackReason := ''; FFallbackPending := False;
  FRenderedFrames := 0; FCoalescedFrames := 0;
  if not IsWindow(AHwnd) or (AWidth = 0) or (AHeight = 0) or
     (AWidth > 16384) or (AHeight > 16384) or
     (UInt64(AWidth) * AHeight > MaximumEffectOutputPixels) then
  begin ErrorMsg := 'Invalid video output window'; Exit; end;
  FHwnd := AHwnd;
  FWidth := 0; FHeight := 0;
  try
    ZeroMemory(@SwapDesc, SizeOf(SwapDesc));
    SwapDesc.BufferCount := 1;
    SwapDesc.BufferDesc.Width := AWidth;
    SwapDesc.BufferDesc.Height := AHeight;
    SwapDesc.BufferDesc.Format := DXGI_FORMAT_B8G8R8A8_UNORM;
    SwapDesc.BufferUsage := DXGI_USAGE_RENDER_TARGET_OUTPUT;
    SwapDesc.OutputWindow := AHwnd;
    SwapDesc.SampleDesc.Count := 1;
    SwapDesc.Windowed := True;
    SwapDesc.SwapEffect := DXGI_SWAP_EFFECT_DISCARD;
    // This optional SDR path must not silently fall back to CPU WARP rendering.
    HR := D3D11CreateDeviceAndSwapChain(nil, D3D_DRIVER_TYPE_HARDWARE, 0, 0, nil, 0,
      D3D11_SDK_VERSION, @SwapDesc, FSwapChain, FDevice, FeatLevel, FContext);
    if Failed(HR) then
    begin ErrorMsg := Format('Hardware D3D11 effects are unavailable (0x%.8x)', [HR]); Exit; end;
    if FeatLevel < D3D_FEATURE_LEVEL_10_0 then
    begin ErrorMsg := 'Shader model 4 requires D3D feature level 10.0'; Exit; end;
    FDeviceFeatureLevel := Cardinal(FeatLevel);
    if not CheckDeviceResult(FSwapChain.GetBuffer(0, ID3D11Texture2D, BackBuf), 'Output buffer unavailable') or
       not CheckDeviceResult(FDevice.CreateRenderTargetView(BackBuf, nil, FRTV), 'Output target creation failed') then
    begin ErrorMsg := FFallbackReason; Exit; end;
    if not CompileBuiltinShaders(ErrorMsg) then Exit;
    ZeroMemory(@SampDesc, SizeOf(SampDesc));
    SampDesc.Filter := D3D11_FILTER_MIN_MAG_MIP_LINEAR;
    SampDesc.AddressU := D3D11_TEXTURE_ADDRESS_CLAMP;
    SampDesc.AddressV := D3D11_TEXTURE_ADDRESS_CLAMP;
    SampDesc.AddressW := D3D11_TEXTURE_ADDRESS_CLAMP;
    if not CheckDeviceResult(FDevice.CreateSamplerState(SampDesc, FSampler), 'Video sampler creation failed') then
    begin ErrorMsg := FFallbackReason; Exit; end;
    ZeroMemory(@CBDesc, SizeOf(CBDesc));
    CBDesc.ByteWidth := SizeOf(TShaderCBuffer);
    CBDesc.Usage := D3D11_USAGE_DYNAMIC;
    CBDesc.BindFlags := D3D11_BIND_CONSTANT_BUFFER;
    CBDesc.CPUAccessFlags := D3D11_CPU_ACCESS_WRITE;
    if not CheckDeviceResult(FDevice.CreateBuffer(CBDesc, nil, FCB), 'Shader parameter buffer creation failed') then
    begin ErrorMsg := FFallbackReason; Exit; end;
    FInitialized := True;
    Result := True;
  finally
    if not Result then ReleaseDevice;
  end;
end;

function TD3D11ShaderRenderer.EnsureVideoTexture(W, H: Cardinal): Boolean;
var TexDesc: D3D11_TEXTURE2D_DESC; Pitch, Lines: Cardinal; Bytes: NativeInt;
begin
  Result := False;
  if (FDevice = nil) or not TryGetVideoFrameLayout(W, H, Pitch, Lines, Bytes) then Exit;
  if (FVideoTex <> nil) and (FVideoSRV <> nil) and (FWidth = W) and (FHeight = H) then Exit(True);
  FVideoSRV := nil; FVideoTex := nil;
  ZeroMemory(@TexDesc, SizeOf(TexDesc));
  TexDesc.Width := W; TexDesc.Height := H;
  TexDesc.MipLevels := 1; TexDesc.ArraySize := 1;
  TexDesc.Format := DXGI_FORMAT_B8G8R8A8_UNORM;
  TexDesc.SampleDesc.Count := 1;
  TexDesc.Usage := D3D11_USAGE_DYNAMIC;
  TexDesc.BindFlags := D3D11_BIND_SHADER_RESOURCE;
  TexDesc.CPUAccessFlags := D3D11_CPU_ACCESS_WRITE;
  if not CheckDeviceResult(FDevice.CreateTexture2D(TexDesc, nil, FVideoTex), 'Video texture creation failed') then Exit;
  if not CheckDeviceResult(FDevice.CreateShaderResourceView(FVideoTex, nil, FVideoSRV), 'Video texture view failed') then Exit;
  FWidth := W; FHeight := H;
  Result := True;
end;

procedure TD3D11ShaderRenderer.Resize(AWidth, AHeight: Cardinal);
begin
  if not FInitialized then Exit;
  FLock.Enter;
  try
    RecreateRenderTarget(AWidth, AHeight);
  finally
    FLock.Leave;
  end;
end;

function TD3D11ShaderRenderer.UploadLut3D(const ALut: TLut3DProfile; out ErrorMsg: string): Boolean;
var
  Desc: D3D11_TEXTURE3D_DESC;
  SubData: D3D11_SUBRESOURCE_DATA;
  HR: HRESULT;
begin
  Result := False;
  ErrorMsg := '';
  if not FInitialized or (FDevice = nil) then
  begin
    ErrorMsg := 'D3D11 device not initialized';
    Exit;
  end;
  if (ALut.Size < 2) or (ALut.Size > 65) or
     (UInt64(Length(ALut.LatticeRGBA)) <> UInt64(ALut.Size) * ALut.Size * ALut.Size * 4) then
  begin
    ErrorMsg := 'Invalid 3D LUT lattice data';
    Exit;
  end;

  FLock.Enter;
  try
    FLutSRV := nil;
    FLutTex := nil;
    ZeroMemory(@Desc, SizeOf(Desc));
    Desc.Width := ALut.Size;
    Desc.Height := ALut.Size;
    Desc.Depth := ALut.Size;
    Desc.MipLevels := 1;
    Desc.Format := DXGI_FORMAT_R32G32B32A32_FLOAT;
    Desc.Usage := D3D11_USAGE_IMMUTABLE;
    Desc.BindFlags := D3D11_BIND_SHADER_RESOURCE;

    ZeroMemory(@SubData, SizeOf(SubData));
    SubData.pSysMem := @ALut.LatticeRGBA[0];
    SubData.SysMemPitch := ALut.Size * 16;
    SubData.SysMemSlicePitch := ALut.Size * ALut.Size * 16;

    HR := FDevice.CreateTexture3D(@Desc, @SubData, FLutTex);
    if Failed(HR) then
    begin
      ErrorMsg := Format('CreateTexture3D failed: 0x%.8x', [HR]);
      Exit;
    end;
    HR := FDevice.CreateShaderResourceView(FLutTex, nil, FLutSRV);
    if Failed(HR) then
    begin
      ErrorMsg := Format('CreateShaderResourceView(3D) failed: 0x%.8x', [HR]);
      Exit;
    end;
    FLutSize := ALut.Size;
    Include(FFlags, gsLut3D);
    Result := True;
  finally
    FLock.Leave;
  end;
end;

function TD3D11ShaderRenderer.LoadCustomHLSL(const AFilePath: string; out ErrorMsg: string): Boolean;
var
  RawText, Wrapped: string;
  Src: AnsiString;
  PSBlob, ErrBlob: ID3DBlob;
  NewPS: ID3D11PixelShader;
  HR: HRESULT;
begin
  Result := False;
  ErrorMsg := '';
  if not FInitialized or (FDevice = nil) then
  begin
    ErrorMsg := 'D3D11 device not initialized';
    Exit;
  end;
  if not TFile.Exists(AFilePath) then
  begin
    ErrorMsg := 'HLSL file not found';
    Exit;
  end;

  // Bound source before the compiler sees it. Includes are deliberately disabled.
  try
    var Input := TFileStream.Create(AFilePath, fmOpenRead or fmShareDenyWrite);
    try
      if (Input.Size <= 0) or (Input.Size > 256 * 1024) then
      begin ErrorMsg := 'Custom shader source must be at most 256 KiB'; Exit; end;
      var Bytes: TBytes;
      SetLength(Bytes, Integer(Input.Size));
      Input.ReadBuffer(Bytes[0], Length(Bytes));
      RawText := TEncoding.UTF8.GetString(Bytes);
    finally Input.Free; end;
  except
    ErrorMsg := 'The custom shader source could not be read';
    Exit;
  end;
  // Auto-adapt PotPlayer / MPC-HC PxShader (*.txt) ps_2_0 / ps_3_0 syntax to D3D11 ps_4_0
  if (Pos('tex2D', RawText) > 0) or (Pos(': COLOR', UpperCase(RawText)) > 0) then
  begin
    RawText := TRegEx.Replace(RawText, '^\s*sampler\s+s0\s*:\s*register\s*\(\s*s0\s*\)\s*;', '', [roIgnoreCase, roMultiLine]);
    RawText := TRegEx.Replace(RawText, '^\s*float4\s+p0\s*:\s*register\s*\(\s*c0\s*\)\s*;', '', [roIgnoreCase, roMultiLine]);
    RawText := TRegEx.Replace(RawText, '^\s*float4\s+p1\s*:\s*register\s*\(\s*c1\s*\)\s*;', '', [roIgnoreCase, roMultiLine]);
    RawText := TRegEx.Replace(RawText, '#define\s+one_over_width\s+\(p1\[0\]\)', '#define one_over_width (p0[2])', [roIgnoreCase]);
    RawText := TRegEx.Replace(RawText, '#define\s+one_over_height\s+\(p1\[1\]\)', '#define one_over_height (p0[3])', [roIgnoreCase]);
    Wrapped :=
      'Texture2D _PotTex : register(t0);' + #10 +
      'SamplerState _PotSamp : register(s0);' + #10 +
      'cbuffer _PotCB : register(b0) { float4 p0; float4 p1; };' + #10 +
      '#define tex2D(s, uv) _PotTex.Sample(_PotSamp, (uv))' + #10 +
      '#define COLOR SV_TARGET' + #10 +
      RawText;
    Src := AnsiString(Wrapped);
  end
  else
    Src := AnsiString(RawText);

  HR := D3DCompile(PAnsiChar(Src), Length(Src), PAnsiChar(AnsiString(AFilePath)), nil, nil,
    'PSMain', 'ps_4_0', 0, 0, PSBlob, ErrBlob);
  if Failed(HR) then
    HR := D3DCompile(PAnsiChar(Src), Length(Src), PAnsiChar(AnsiString(AFilePath)), nil, nil,
      'main', 'ps_4_0', 0, 0, PSBlob, ErrBlob);
  if Failed(HR) then
  begin
    if ErrBlob <> nil then ErrorMsg := string(PAnsiChar(ErrBlob.GetBufferPointer))
    else ErrorMsg := Format('HLSL compile failed: 0x%.8x', [HR]);
    Exit;
  end;

  HR := FDevice.CreatePixelShader(PSBlob.GetBufferPointer, PSBlob.GetBufferSize, nil, NewPS);
  if Failed(HR) then
  begin
    ErrorMsg := Format('CreatePixelShader failed: 0x%.8x', [HR]);
    Exit;
  end;

  FLock.Enter;
  try
    FPixelShader := NewPS;
  finally
    FLock.Leave;
  end;
  Result := True;
end;

procedure TD3D11ShaderRenderer.ResetCustomHLSL;
begin
  FLock.Enter;
  try
    FPixelShader := FDefaultPS;
  finally
    FLock.Leave;
  end;
end;

procedure TD3D11ShaderRenderer.RenderPendingFrame;
begin
  // Called by the video-panel WindowProc only. DXGI Present stays on the window
  // thread, so VLC teardown never waits for a callback blocked inside Present.
  FLock.Enter;
  try
    FFrameMessagePending := False;
    if not FFrameReady or not FInitialized or (FFramePointer = nil) then Exit;
    FFrameReady := False;
    try
      if EnsureVideoTexture(FFrameWidth, FFrameHeight) then
        RenderFrame(FFramePointer, FFramePitch, FFrameWidth, FFrameHeight);
    except
      RequestNativeFallback('Video effect rendering failed');
    end;
  finally FLock.Leave; end;
end;

procedure TD3D11ShaderRenderer.RenderFrame(const Data: Pointer; Pitch, W, H: Cardinal);
var Mapped: D3D11_MAPPED_SUBRESOURCE; Row: Cardinal; SrcP, DstP: PByte;
    VP: D3D11_VIEWPORT; Params: ^TShaderCBuffer; FlagBits: Cardinal;
    RC: TRect; EmptySRV: ID3D11ShaderResourceView;
begin
  if not FInitialized or (Data = nil) or (FVideoTex = nil) or (FRTV = nil) or
     (FContext = nil) or (FCB = nil) or (FSampler = nil) then Exit;
  if (W = 0) or (H = 0) or (W <> FWidth) or (H <> FHeight) or (Pitch < W * 4) then
  begin RequestNativeFallback('Invalid decoded frame layout'); Exit; end;
  if not IsWindow(FHwnd) or not GetClientRect(FHwnd, RC) or
     (RC.Right <= RC.Left) or (RC.Bottom <= RC.Top) then Exit;
  if not CheckDeviceResult(FContext.Map(FVideoTex, 0, D3D11_MAP_WRITE_DISCARD, 0, Mapped), 'Video texture map failed') then Exit;
  try
    if (Mapped.pData = nil) or (Mapped.RowPitch < W * 4) then
    begin RequestNativeFallback('Invalid mapped video texture'); Exit; end;
    SrcP := PByte(Data); DstP := PByte(Mapped.pData);
    for Row := 0 to H - 1 do
    begin
      Move(SrcP^, DstP^, W * 4); // never copy source padding into a shorter GPU row
      Inc(SrcP, Pitch); Inc(DstP, Mapped.RowPitch);
    end;
  finally FContext.Unmap(FVideoTex, 0); end;
  if not CheckDeviceResult(FContext.Map(FCB, 0, D3D11_MAP_WRITE_DISCARD, 0, Mapped), 'Shader parameters map failed') then Exit;
  try
    if Mapped.pData = nil then
    begin RequestNativeFallback('Invalid shader parameter buffer'); Exit; end;
    Params := Mapped.pData;
    Params^.TexSizeX := FWidth; Params^.TexSizeY := FHeight;
    Params^.InvTexX := 1.0 / FWidth; Params^.InvTexY := 1.0 / FHeight;
    FlagBits := 0;
    if gsAnime4K in FFlags then FlagBits := FlagBits or 1;
    if gsCAS in FFlags then FlagBits := FlagBits or 2;
    if gsDeband in FFlags then FlagBits := FlagBits or 4;
    if gsACES in FFlags then FlagBits := FlagBits or 8;
    if gsCRT in FFlags then FlagBits := FlagBits or 16;
    if gsLevels16_235 in FFlags then FlagBits := FlagBits or 32;
    if gsBT601to709 in FFlags then FlagBits := FlagBits or 64;
    Params^.Flags := FlagBits;
    if (gsLut3D in FFlags) and (FLutSRV <> nil) then Params^.LutEnabled := 1
    else Params^.LutEnabled := 0;
    Params^.LutSize := FLutSize;
    Params^.TimeSec := (GetTickCount64 - FStartTick) / 1000.0;
  finally FContext.Unmap(FCB, 0); end;
  ZeroMemory(@VP, SizeOf(VP));
  VP.Width := RC.Right - RC.Left; VP.Height := RC.Bottom - RC.Top; VP.MaxDepth := 1.0;
  FContext.OMSetRenderTargets(1, FRTV, nil);
  FContext.RSSetViewports(1, @VP);
  FContext.IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
  FContext.VSSetShader(FVertexShader, nil, 0);
  FContext.PSSetShader(FPixelShader, nil, 0);
  FContext.PSSetConstantBuffers(0, 1, FCB);
  FContext.PSSetSamplers(0, 1, FSampler);
  FContext.PSSetShaderResources(0, 1, FVideoSRV);
  if FLutSRV <> nil then FContext.PSSetShaderResources(1, 1, FLutSRV)
  else
  begin EmptySRV := nil; FContext.PSSetShaderResources(1, 1, EmptySRV); end;
  FContext.Draw(3, 0);
  if CheckDeviceResult(FSwapChain.Present(0, 0), 'Video presentation failed') then Inc(FRenderedFrames);
end;

procedure TD3D11ShaderRenderer.AttachToPlayer(Player: Plibvlc_media_player_t);
begin
  // Caller has stopped/joined the old video output before attaching callbacks.
  if (Player = nil) or not FInitialized then Exit;
  if Assigned(libvlc_video_set_format_callbacks) then
    libvlc_video_set_format_callbacks(Player, @VlcFormatCB, @VlcCleanupCB);
  if Assigned(libvlc_video_set_callbacks) then
    libvlc_video_set_callbacks(Player, @VlcLockCB, @VlcUnlockCB, @VlcDisplayCB, Self);
end;

end.

