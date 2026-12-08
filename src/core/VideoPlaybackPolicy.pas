unit VideoPlaybackPolicy;

interface

uses Winapi.Windows, System.SysUtils;

type
  TVideoSignalKind = (vsUnknown, vsSDR, vsHDRPQ, vsHDRHLG);
  TPlaybackDeviceProfile = record
    OSMajor, OSMinor, LogicalProcessors: Cardinal;
    PhysicalMemoryMB: UInt64;
    Native64Bit: Boolean;
    function LegacyWindows: Boolean;
    function ConstrainedResources: Boolean;
  end;
  TVideoPlaybackInfo = record
    Width, Height, FPSNumerator, FPSDenominator, BitDepth: Cardinal;
    Signal: TVideoSignalKind;
    // Resolution and codec alone cannot prove SDR/HDR or hardware decoding.
    function FrameRate: Double;
  end;
  TDecoderFallbackState = record
    Attempts: Cardinal;
    LastOption: string;
    procedure Reset;
    function Next(const Preferred: string; out DecoderOption: string): Boolean;
  end;

function NativeSDROutputAvailable(const VLCVersion: string;
  const Device: TPlaybackDeviceProfile; out Reason: string): Boolean;
function ReadPlaybackDeviceProfile: TPlaybackDeviceProfile;
function PreferredDecoderOption(HardwareSetting: Integer;
  const Device: TPlaybackDeviceProfile): string;
function EffectsEligibility(const Video: TVideoPlaybackInfo;
  const Device: TPlaybackDeviceProfile; out Reason: string): Boolean;
function SuggestedOnlineHeight(const Device: TPlaybackDeviceProfile): Cardinal;
function IsHLSReference(const Location: string): Boolean;
function LighterCopyDimensions(SourceWidth, SourceHeight, MaximumHeight: Cardinal;
  out TargetWidth, TargetHeight: Cardinal): Boolean;

implementation

uses System.Math, System.StrUtils;

type
  TNativeVersion = record
    Size, Major, Minor, Build, Platform: Cardinal;
    ServicePack: array[0..127] of WideChar;
  end;
  TRtlGetVersion = function(var Version: TNativeVersion): Longint; stdcall;

function TPlaybackDeviceProfile.LegacyWindows: Boolean;
begin Result := (OSMajor <> 0) and (OSMajor < 10); end;

function TPlaybackDeviceProfile.ConstrainedResources: Boolean;
begin
  // This classification limits optional jobs; it is NOT a codec/GPU support test.
  Result := (LogicalProcessors < 4) or
    ((PhysicalMemoryMB <> 0) and (PhysicalMemoryMB < 4096));
end;

function TVideoPlaybackInfo.FrameRate: Double;
begin
  Result := 0;
  if (FPSDenominator <> 0) and (FPSNumerator <> 0) then
    Result := FPSNumerator / FPSDenominator;
end;

function ReadPlaybackDeviceProfile: TPlaybackDeviceProfile;
var Version: TNativeVersion; GetVersion: TRtlGetVersion;
    Memory: TMemoryStatusEx; CPU: TSystemInfo;
begin
  Result := Default(TPlaybackDeviceProfile);
  FillChar(Version, SizeOf(Version), 0); Version.Size := SizeOf(Version);
  @GetVersion := GetProcAddress(GetModuleHandle('ntdll.dll'), 'RtlGetVersion');
  if Assigned(GetVersion) and (GetVersion(Version) = 0) then
  begin Result.OSMajor := Version.Major; Result.OSMinor := Version.Minor; end;
  FillChar(Memory, SizeOf(Memory), 0); Memory.dwLength := SizeOf(Memory);
  if GlobalMemoryStatusEx(Memory) then Result.PhysicalMemoryMB := Memory.ullTotalPhys div (1024 * 1024);
  FillChar(CPU, SizeOf(CPU), 0); GetNativeSystemInfo(CPU);
  Result.LogicalProcessors := Max(Cardinal(1), CPU.dwNumberOfProcessors);
  // The process may be limited to fewer cores than the machine has (affinity
  // set by the user, a VM or a job object). Budget for the cores it can use.
  var ProcessMask, SystemMask: DWORD_PTR;
  if GetProcessAffinityMask(GetCurrentProcess, ProcessMask, SystemMask) and (ProcessMask <> 0) then
  begin
    var Usable: Cardinal := 0;
    while ProcessMask <> 0 do
    begin Inc(Usable, ProcessMask and 1); ProcessMask := ProcessMask shr 1; end;
    Result.LogicalProcessors := Max(Cardinal(1), Min(Result.LogicalProcessors, Usable));
  end;
  Result.Native64Bit := CPU.wProcessorArchitecture in [9 {AMD64}, 12 {ARM64}];
end;

function NativeSDROutputAvailable(const VLCVersion: string;
  const Device: TPlaybackDeviceProfile; out Reason: string): Boolean;
var Parts: TArray<string>; PatchText: string; Major, Minor, Patch, I: Integer;
begin
  Result := False; Reason := '';
  if Device.OSMajor < 10 then
  begin Reason := 'Native SDR output selection requires the Windows 10+ Direct3D11 route'; Exit; end;
  Parts := Trim(VLCVersion).Split(['.']);
  if (Length(Parts) < 3) or not TryStrToInt(Parts[0], Major) or
    not TryStrToInt(Parts[1], Minor) then
  begin Reason := 'The loaded LibVLC version could not be verified'; Exit; end;
  PatchText := Parts[2]; I := 1;
  while (I <= Length(PatchText)) and CharInSet(PatchText[I], ['0'..'9']) do Inc(I);
  PatchText := Copy(PatchText, 1, I - 1);
  if not TryStrToInt(PatchText, Patch) or (Major <> 3) or (Minor <> 0) or (Patch < 21) then
  begin Reason := 'Native SDR output selection requires LibVLC 3.0.21 or newer in the 3.0 branch'; Exit; end;
  // This is availability of the native module option, NOT evidence of GPU
  // decode, source HDR, display HDR mode, or verified color accuracy.
  Result := True;
end;

function PreferredDecoderOption(HardwareSetting: Integer;
  const Device: TPlaybackDeviceProfile): string;
begin
  case HardwareSetting of
    1: Result := 'd3d11va';
    2: Result := 'dxva2';
    3: Result := 'none';
  else
    // A preference, not proof that a hardware decoder was selected successfully.
    // Win7/8 get the older DXVA2 route; modern systems use VLC's D3D11VA route.
    if Device.LegacyWindows then Result := 'dxva2'
    else if Device.OSMajor >= 10 then Result := 'd3d11va'
    else Result := 'any';
  end;
end;

procedure TDecoderFallbackState.Reset;
begin Attempts := 0; LastOption := ''; end;

function TDecoderFallbackState.Next(const Preferred: string;
  out DecoderOption: string): Boolean;
begin
  Result := False; DecoderOption := '';
  if Attempts >= 3 then Exit;
  if Attempts = 0 then
  begin
    if (Preferred = 'd3d11va') or (Preferred = 'dxva2') or
       (Preferred = 'any') or (Preferred = 'none') then DecoderOption := Preferred
    else DecoderOption := 'any';
  end
  else if (Attempts = 1) and (LastOption = 'd3d11va') then DecoderOption := 'dxva2'
  else if LastOption <> 'none' then DecoderOption := 'none'
  else Exit;
  LastOption := DecoderOption; Inc(Attempts); Result := True;
end;

function EffectsEligibility(const Video: TVideoPlaybackInfo;
  const Device: TPlaybackDeviceProfile; out Reason: string): Boolean;
var Pixels: UInt64;
begin
  Result := False; Reason := '';
  if Video.Signal <> vsSDR then
  begin Reason := 'Native output preserves unknown or HDR color information'; Exit; end;
  if (Video.BitDepth = 0) or (Video.BitDepth > 8) then
  begin Reason := 'Native output is required for unknown or high bit depth'; Exit; end;
  if (Video.Width = 0) or (Video.Height = 0) then
  begin Reason := 'Video dimensions are not available yet'; Exit; end;
  Pixels := UInt64(Video.Width) * Video.Height;
  if Pixels > 1920 * 1080 then
  begin Reason := 'Native output avoids CPU frame copies for high resolution video'; Exit; end;
  if Device.ConstrainedResources and ((Pixels > 1280 * 720) or (Video.FrameRate > 30)) then
  begin Reason := 'Native output keeps the effect workload within this device budget'; Exit; end;
  if Video.FrameRate > 60 then
  begin Reason := 'Native output is used for high frame rate video'; Exit; end;
  Result := True;
end;

function SuggestedOnlineHeight(const Device: TPlaybackDeviceProfile): Cardinal;
begin
  // The source resolver still must choose an ACTUAL rendition and validate its
  // codecs. A display resize does not lower local 4K decode work.
  if (Device.LogicalProcessors <= 1) or
     ((Device.PhysicalMemoryMB <> 0) and (Device.PhysicalMemoryMB < 2048)) then Result := 720
  else if Device.ConstrainedResources then Result := 1080
  else Result := 2160;
end;

function IsHLSReference(const Location: string): Boolean;
var Value: string; Stop, I: Integer;
begin
  Result := False;
  if not StartsText('https://', Location) and not StartsText('http://', Location) then Exit;
  Value := Location;
  Stop := Length(Value) + 1;
  for I := 1 to Length(Value) do
    if CharInSet(Value[I], ['?', '#']) then begin Stop := I; Break; end;
  Value := Copy(Value, 1, Stop - 1);
  Result := EndsText('.m3u8', Value);
end;

function LighterCopyDimensions(SourceWidth, SourceHeight, MaximumHeight: Cardinal;
  out TargetWidth, TargetHeight: Cardinal): Boolean;
var LimitWidth, W, H: UInt64;
begin
  Result := False; TargetWidth := 0; TargetHeight := 0;
  if (SourceWidth < 2) or (SourceHeight < 2) or
     (SourceWidth > 32768) or (SourceHeight > 32768) or
     ((MaximumHeight <> 480) and (MaximumHeight <> 720) and (MaximumHeight <> 1080)) then Exit;
  // Fit inside a 16:9 budget, retain aspect, avoid upscaling. Encoders require
  // even dimensions; rounding down changes aspect only by at most one pixel.
  LimitWidth := UInt64(MaximumHeight) * 16 div 9;
  W := SourceWidth;
  H := SourceHeight;
  if (W > LimitWidth) or (H > MaximumHeight) then
    if UInt64(SourceWidth) * MaximumHeight >= UInt64(SourceHeight) * LimitWidth then
    begin
      W := LimitWidth;
      H := UInt64(SourceHeight) * LimitWidth div SourceWidth;
    end
    else
    begin
      H := MaximumHeight;
      W := UInt64(SourceWidth) * MaximumHeight div SourceHeight;
    end;
  W := W and not UInt64(1);
  H := H and not UInt64(1);
  if (W < 2) or (H < 2) then Exit;
  TargetWidth := Cardinal(W); TargetHeight := Cardinal(H); Result := True;
end;

end.

