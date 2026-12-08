unit VideoDecoderCapabilities;

interface

uses System.SysUtils, MediaToolProbe;

type
  TDecoderCapability = record
    Finished, Supported: Boolean;
    Codec: string;
    Width, Height, Bits, VendorID, DeviceID, FeatureLevel: Cardinal;
    Adapter, ErrorCode: string;
  end;
  IDecoderCapabilityProbe = interface
    ['{2781ED15-9866-4B25-9C69-3DE7FE095C63}']
    function Snapshot: TDecoderCapability;
    procedure Cancel;
  end;

// Pure source admission: only the explicit 4:2:0 profiles represented by the
// native NV12/P010 probe are accepted. Unknown or contradictory metadata is
// rejected; Bits remains zero on failure. No driver or filesystem work occurs.
function HardwareProbeSourceSupported(const Stream:TMediaToolStream;
  out Bits:Integer):Boolean;

// Call HardwareProbeSourceSupported first for an actual source. This lower-level
// probe creates the predefined decoder profile selected by Codec/Bits, not an
// arbitrary source profile. Creation is NOT proof the current VLC session uses it.
function StartDecoderCapabilityProbe(const Codec: string; Bits, Width, Height: Cardinal): IDecoderCapabilityProbe;

implementation

uses System.SyncObjs, System.StrUtils, OwnedWorkerLifetime, MediaNativeApi, MediaWorkCoordinator;

type
  TDecoderCapabilityProbe=class(TInterfacedObject,IDecoderCapabilityProbe)
  private
    FGuard:TObject;
    FCancel:Integer;
    FValue:TDecoderCapability;
    procedure Execute;
  public
    constructor Create(const Codec:string;Bits,Width,Height:Cardinal);
    destructor Destroy;override;
    procedure Start;
    procedure Cancel;
    function Snapshot:TDecoderCapability;
  end;

function HardwareProbeSourceSupported(const Stream:TMediaToolStream;
  out Bits:Integer):Boolean;
var Pixel,Codec,Profile:string;PixelBits:Integer;
begin
  Result:=False;Bits:=0;
  if not SameText(Stream.CodecType,'video') or Stream.AttachedPicture or
    (Stream.Width<16) or (Stream.Height<16) or
    (Stream.Width>8192) or (Stream.Height>8192) then Exit;
  Pixel:=LowerCase(Trim(Stream.PixelFormat));
  // Explicit FFmpeg pixel descriptors: 8-bit 4:2:0 or little-endian 10-bit
  // 4:2:0. In particular P010's 16-bit storage must not imply 16-bit samples.
  if MatchText(Pixel,['yuv420p','yuvj420p','nv12']) then PixelBits:=8
  else if MatchText(Pixel,['yuv420p10le','p010le']) then PixelBits:=10
  else Exit;
  if (Stream.BitsPerRawSample<>0) and (Stream.BitsPerRawSample<>PixelBits) then Exit;
  Codec:=LowerCase(Trim(Stream.CodecName));Profile:=LowerCase(Trim(Stream.Profile));
  if Codec='h264' then
    Result:=(PixelBits=8) and MatchText(Profile,['baseline','constrained baseline','main','high'])
  else if (Codec='hevc') or (Codec='h265') then
    // Main10 with an 8-bit surface cannot use the different Main8 GUID.
    Result:=((PixelBits=8) and (Profile='main')) or
      ((PixelBits=10) and (Profile='main 10'))
  else if Codec='vp9' then
    Result:=((PixelBits=8) and (Profile='profile 0')) or
      ((PixelBits=10) and (Profile='profile 2'))
  else if Codec='av1' then
    Result:=MatchText(Profile,['main','profile 0']);
  if Result then Bits:=PixelBits;
end;

constructor TDecoderCapabilityProbe.Create(const Codec:string;Bits,Width,Height:Cardinal);
begin inherited Create;FGuard:=TObject.Create;FValue.Codec:=LowerCase(Codec);FValue.Bits:=Bits;FValue.Width:=Width;FValue.Height:=Height;end;
destructor TDecoderCapabilityProbe.Destroy;
begin FGuard.Free;inherited;end;
procedure TDecoderCapabilityProbe.Cancel;
begin TInterlocked.Exchange(FCancel,1);end;
function TDecoderCapabilityProbe.Snapshot:TDecoderCapability;
begin TMonitor.Enter(FGuard);try Result:=FValue;finally TMonitor.Exit(FGuard);end;end;
procedure TDecoderCapabilityProbe.Start;
var Keep:IDecoderCapabilityProbe;
begin Keep:=Self;StartOwnedWorker(procedure begin Execute;end,procedure begin Keep.Cancel;end);end;
procedure TDecoderCapabilityProbe.Execute;
var API:TMediaNativeAPI;ErrorText:string;Probe:TNativeDecoderProbe;Value:TDecoderCapability;
  Lease:IMediaWorkLease;
begin
  Value:=Snapshot;Lease:=nil;
  try
    try
      if TInterlocked.CompareExchange(FCancel,0,0)<>0 then begin Value.ErrorCode:='cancelled';Exit;end;
      if not TryAcquireMediaWork(mwPreview,Lease) then begin Value.ErrorCode:='decoder_probe_deferred_resource_budget';Exit;end;
      if not TryLoadMediaNative(API,ErrorText) then begin Value.ErrorCode:=ErrorText;Exit;end;
      Probe:=Default(TNativeDecoderProbe);Probe.Size:=SizeOf(Probe);Probe.Bits:=Value.Bits;Probe.Width:=Value.Width;Probe.Height:=Value.Height;
      if Value.Codec='h264' then Probe.Codec:=1 else if (Value.Codec='hevc') or (Value.Codec='h265') then Probe.Codec:=2
      else if Value.Codec='vp9' then Probe.Codec:=3 else if Value.Codec='av1' then Probe.Codec:=4
      else begin Value.ErrorCode:='codec_probe_unsupported';Exit;end;
      API.DecoderProbe(Probe);
      Value.Supported:=(Probe.Supported<>0) and (Probe.ResultCode>=0);
      Value.Adapter:=string(PWideChar(@Probe.Adapter[0]));Value.VendorID:=Probe.VendorID;Value.DeviceID:=Probe.DeviceID;Value.FeatureLevel:=Probe.FeatureLevel;
      if not Value.Supported then Value.ErrorCode:='decoder_probe_'+IntToHex(Probe.ResultCode,8);
      if TInterlocked.CompareExchange(FCancel,0,0)<>0 then begin Value.Supported:=False;Value.ErrorCode:='cancelled';end;
    except Value.ErrorCode:='decoder_probe_failed';end;
  finally Lease:=nil;Value.Finished:=True;TMonitor.Enter(FGuard);try FValue:=Value;finally TMonitor.Exit(FGuard);end;end;
end;
function StartDecoderCapabilityProbe(const Codec:string;Bits,Width,Height:Cardinal):IDecoderCapabilityProbe;
var Value:TDecoderCapabilityProbe;
begin
  Result:=nil;if (Length(Codec)>32) or (Width<16) or (Height<16) or (Width>8192) or (Height>8192) or not (Bits in [8,10]) then Exit;
  Value:=TDecoderCapabilityProbe.Create(Codec,Bits,Width,Height);Result:=Value;try Value.Start;except Result:=nil;end;
end;
end.
