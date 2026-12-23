unit AudioSpectrum;
{ Frequency bands of what is playing, for the audio screens. WASAPI loopback of
  the default output (polled, so Windows 7 works) and a small FFT, all on one
  worker. LibVLC's own output is not touched. Loopback hears the whole device:
  callers gate the bands with this process's own peak level. }

interface

const
  SpectrumBands = 64;

type
  TSpectrumBandValues = array[0..SpectrumBands - 1] of Single; // 0..1

  ISpectrumState = interface
    ['{4D0C7F0B-6B9E-4C55-9A0E-4F0F5B7E9C11}']
    function Read(out Values: TSpectrumBandValues): Boolean;
  end;

  TAudioSpectrum = class
  private
    FState: ISpectrumState;
  public
    constructor Create;
    destructor Destroy; override;
    // False when nothing recent was captured (silence, or capture unavailable).
    function Sample(out Values: TSpectrumBandValues): Boolean;
  end;

// Pure analysis of the newest 2048 mono samples, separate so it can be tested.
procedure SpectrumFromSamples(const Samples: array of Single; Rate: Integer;
  out Values: TSpectrumBandValues);

implementation

uses Winapi.Windows, Winapi.ActiveX, Winapi.MMSystem, System.Math, System.SyncObjs,
  CoreAudioInterop, CoreAudioWorkerLifetime;

const
  FFTSize = 2048;

type
  ILoopbackClient = interface(IUnknown)
    ['{1CB9AD4C-DBFA-4C32-B178-C2F568A703B2}']
    function Initialize(ShareMode: Integer; StreamFlags: DWORD; BufferDuration, Periodicity: Int64;
      Format: PWaveFormatEx; SessionGuid: PGUID): HRESULT; stdcall;
    function GetBufferSize(out Frames: UINT): HRESULT; stdcall;
    function GetStreamLatency(out Latency: Int64): HRESULT; stdcall;
    function GetCurrentPadding(out Frames: UINT): HRESULT; stdcall;
    function IsFormatSupported(ShareMode: Integer; Format: PWaveFormatEx; out Closest: PWaveFormatEx): HRESULT; stdcall;
    function GetMixFormat(out Format: PWaveFormatEx): HRESULT; stdcall;
    function GetDevicePeriod(Default, Minimum: PInt64): HRESULT; stdcall;
    function Start: HRESULT; stdcall;
    function Stop: HRESULT; stdcall;
    function Reset: HRESULT; stdcall;
    function SetEventHandle(Event: THandle): HRESULT; stdcall;
    function GetService(const IID: TGUID; out Obj): HRESULT; stdcall;
  end;
  ILoopbackCapture = interface(IUnknown)
    ['{C8ADBD64-E71E-48A0-A4DE-185C395CD317}']
    function GetBuffer(out Data: PByte; out Frames: UINT; out Flags: DWORD;
      DevicePosition, QPCPosition: PUInt64): HRESULT; stdcall;
    function ReleaseBuffer(Frames: UINT): HRESULT; stdcall;
    function GetNextPacketSize(out Frames: UINT): HRESULT; stdcall;
  end;

  TSpectrumState = class(TInterfacedObject, ISpectrumState)
  private
    FLock: TCriticalSection;
    FValues: TSpectrumBandValues;
    FRequestedAt, FPublishedAt: UInt64;
  public
    Stop: THandle;
    constructor Create;
    destructor Destroy; override;
    function Read(out Values: TSpectrumBandValues): Boolean;
    procedure Publish(const Values: TSpectrumBandValues);
    function Wanted: Boolean;
  end;

constructor TSpectrumState.Create;
begin
  inherited;
  FLock := TCriticalSection.Create;
  Stop := CreateEvent(nil, True, False, nil);
  FRequestedAt := GetTickCount64;
end;

destructor TSpectrumState.Destroy;
begin
  if Stop <> 0 then CloseHandle(Stop);
  FLock.Free;
  inherited;
end;

function TSpectrumState.Read(out Values: TSpectrumBandValues): Boolean;
begin
  FLock.Acquire;
  try
    FRequestedAt := GetTickCount64;
    Result := (FPublishedAt <> 0) and (FRequestedAt - FPublishedAt <= 250);
    if Result then Values := FValues else FillChar(Values, SizeOf(Values), 0);
  finally FLock.Release; end;
end;

procedure TSpectrumState.Publish(const Values: TSpectrumBandValues);
begin
  FLock.Acquire;
  try FValues := Values; FPublishedAt := GetTickCount64; finally FLock.Release; end;
end;

function TSpectrumState.Wanted: Boolean;
begin
  FLock.Acquire;
  try Result := GetTickCount64 - FRequestedAt <= 1500; finally FLock.Release; end;
end;

procedure SpectrumFromSamples(const Samples: array of Single; Rate: Integer;
  out Values: TSpectrumBandValues);
var
  Re, Im: array[0..FFTSize - 1] of Double;
begin
  FillChar(Values, SizeOf(Values), 0);
  if (Length(Samples) < FFTSize) or (Rate < 8000) then Exit;
  var First := Length(Samples) - FFTSize;
  for var I := 0 to FFTSize - 1 do
  begin
    Re[I] := Samples[First + I] * (0.5 - 0.5 * Cos(2 * Pi * I / (FFTSize - 1)));
    Im[I] := 0;
  end;
  // In-place radix-2 FFT: bit reversal, then butterflies.
  var J := 0;
  for var I := 1 to FFTSize - 1 do
  begin
    var Bit := FFTSize shr 1;
    while J and Bit <> 0 do begin J := J xor Bit; Bit := Bit shr 1; end;
    J := J or Bit;
    if I < J then
    begin
      var T := Re[I]; Re[I] := Re[J]; Re[J] := T;
      T := Im[I]; Im[I] := Im[J]; Im[J] := T;
    end;
  end;
  var Len := 2;
  while Len <= FFTSize do
  begin
    var Angle := -2 * Pi / Len;
    var StepRe := Cos(Angle); var StepIm := Sin(Angle);
    var Start := 0;
    while Start < FFTSize do
    begin
      var WRe: Double := 1; var WIm: Double := 0;
      for var K := 0 to Len div 2 - 1 do
      begin
        var A := Start + K; var B := A + Len div 2;
        var VRe := Re[B] * WRe - Im[B] * WIm;
        var VIm := Re[B] * WIm + Im[B] * WRe;
        Re[B] := Re[A] - VRe; Im[B] := Im[A] - VIm;
        Re[A] := Re[A] + VRe; Im[A] := Im[A] + VIm;
        var Next := WRe * StepRe - WIm * StepIm;
        WIm := WRe * StepIm + WIm * StepRe;
        WRe := Next;
      end;
      Inc(Start, Len);
    end;
    Len := Len * 2;
  end;
  // Log-spaced bands, 40 Hz to 16 kHz; the loudest bin of each, in decibels.
  var Top := Min(16000.0, Rate / 2);
  for var Band := 0 to SpectrumBands - 1 do
  begin
    var LoHz := 40 * Power(Top / 40, Band / SpectrumBands);
    var HiHz := 40 * Power(Top / 40, (Band + 1) / SpectrumBands);
    var Lo := Max(1, Round(LoHz * FFTSize / Rate));
    var Hi := Min(FFTSize div 2 - 1, Max(Lo, Round(HiHz * FFTSize / Rate) - 1));
    var Best: Double := 0;
    for var Bin := Lo to Hi do Best := Max(Best, Sqr(Re[Bin]) + Sqr(Im[Bin]));
    // A full-scale sine reaches FFTSize/4 with this window.
    var Db := 10 * Log10(Best / Sqr(FFTSize / 4) + 1E-12);
    Values[Band] := EnsureRange((Db + 62) / 56, 0, 1);
  end;
end;

procedure CaptureLoop(const State: TSpectrumState);
const
  LoopbackFlag = $00020000;
  SilentFlag = 2;
var
  Enumerator: ICoreAudioEnumerator;
  Device: ICoreAudioDevice;
  Obj: IUnknown;
  Client: ILoopbackClient;
  Capture: ILoopbackCapture;
  Format: PWaveFormatEx;
  Ring: array[0..FFTSize - 1] of Single;
  Ordered: array[0..FFTSize - 1] of Single;
  Data: PByte;
  Frames, Packet: UINT;
  Flags: DWORD;
  Values: TSpectrumBandValues;
begin
  if Failed(CoCreateInstance(CoreAudioEnumeratorCLSID, nil, CLSCTX_INPROC_SERVER,
    ICoreAudioEnumerator, Enumerator)) then Exit;
  if Failed(Enumerator.GetDefaultAudioEndpoint(0, 0, Device)) then Exit;
  if Failed(Device.Activate(ILoopbackClient, CLSCTX_ALL, nil, Obj)) then Exit;
  Client := Obj as ILoopbackClient;
  Format := nil;
  if Failed(Client.GetMixFormat(Format)) then Exit;
  try
    // The mix format is 32-bit float on every supported Windows; 16-bit for safety.
    var Bits := Format.wBitsPerSample;
    var Channels := Format.nChannels;
    var Rate := Format.nSamplesPerSec;
    if ((Bits <> 32) and (Bits <> 16)) or (Channels = 0) then Exit;
    if Failed(Client.Initialize(0, LoopbackFlag, 2000000, 0, Format, nil)) then Exit;
    if Failed(Client.GetService(ILoopbackCapture, Capture)) then Exit;
    if Failed(Client.Start) then Exit;
    try
      FillChar(Ring, SizeOf(Ring), 0);
      var Head := 0;
      var Fresh := False;
      while (WaitForSingleObject(State.Stop, 15) = WAIT_TIMEOUT) and State.Wanted do
      begin
        repeat
          if Failed(Capture.GetNextPacketSize(Packet)) then Exit; // device changed
          if Packet = 0 then Break;
          if Failed(Capture.GetBuffer(Data, Frames, Flags, nil, nil)) then Exit;
          for var F := 0 to Integer(Frames) - 1 do
          begin
            var Mono: Single := 0;
            if Flags and SilentFlag = 0 then
            begin
              for var C := 0 to Channels - 1 do
                if Bits = 32 then Mono := Mono + PSingle(Data + (F * Channels + C) * 4)^
                else Mono := Mono + PSmallInt(Data + (F * Channels + C) * 2)^ / 32768;
              Mono := Mono / Channels;
            end;
            Ring[Head] := Mono;
            Head := (Head + 1) and (FFTSize - 1);
          end;
          Capture.ReleaseBuffer(Frames);
          Fresh := True;
        until False;
        if Fresh then
        begin
          Fresh := False;
          for var I := 0 to FFTSize - 1 do Ordered[I] := Ring[(Head + I) and (FFTSize - 1)];
          SpectrumFromSamples(Ordered, Rate, Values);
          State.Publish(Values);
        end;
      end;
    finally
      Client.Stop;
    end;
  finally
    CoTaskMemFree(Format);
  end;
end;

constructor TAudioSpectrum.Create;
begin
  inherited;
  var State := TSpectrumState.Create;
  FState := State;
  var Shared: ISpectrumState := State;
  var Stop := State.Stop;
  StartCoreAudioWorker(
    procedure
    begin
      var Worker := TSpectrumState(Shared as TObject);
      if Failed(CoInitializeEx(nil, COINIT_MULTITHREADED)) then Exit;
      try
        // Capture only while somebody reads; retry after a device change.
        while WaitForSingleObject(Worker.Stop, 250) = WAIT_TIMEOUT do
          if Worker.Wanted then
            try CaptureLoop(Worker); except end;
      finally
        CoUninitialize;
      end;
    end,
    procedure
    begin
      SetEvent(TSpectrumState(Shared as TObject).Stop);
    end);
end;

destructor TAudioSpectrum.Destroy;
begin
  if FState <> nil then SetEvent(TSpectrumState(FState as TObject).Stop);
  FState := nil;
  inherited;
end;

function TAudioSpectrum.Sample(out Values: TSpectrumBandValues): Boolean;
begin
  Result := (FState <> nil) and FState.Read(Values);
  if not Result then FillChar(Values, SizeOf(Values), 0);
end;

end.
