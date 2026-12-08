unit AudioMeter;

interface

uses Winapi.Windows;

type
  IPlayerAudioMeter = interface(IUnknown)
    ['{C02216F6-8C67-4B5B-9D00-D008E73E0064}']
    function GetPeakValue(out Peak: Single): HRESULT; stdcall;
  end;
  // Internal shared state has independent lifetime; no worker owns a form or
  // TProcessAudioMeter pointer. All COM objects stay on the worker thread.
  IAudioMeterState = interface
    ['{722CE9B2-BFEA-44CB-BA7C-92661D22B3CD}']
    function StopEvent: THandle;
    function RequestedAt: UInt64;
    function ReadPeak: Single;
    procedure Publish(Peak: Single; SampledAt: UInt64);
    procedure Cancel;
  end;
  TProcessAudioMeter = class
  private
    FState: IAudioMeterState;
  public
    constructor Create;
    destructor Destroy; override;
    function Sample: Single;
  end;

implementation

uses Winapi.ActiveX, System.SysUtils, System.Classes, System.SyncObjs,
  System.Math, CoreAudioInterop, CoreAudioWorkerLifetime;

type
  TAudioMeterState = class(TInterfacedObject, IAudioMeterState)
  private
    FLock: TCriticalSection;
    FStop: THandle;
    FRequestedAt, FSampledAt: UInt64;
    FPeak: Single;
  public
    constructor Create;
    destructor Destroy; override;
    function StopEvent: THandle;
    function RequestedAt: UInt64;
    function ReadPeak: Single;
    procedure Publish(Peak: Single; SampledAt: UInt64);
    procedure Cancel;
  end;

constructor TAudioMeterState.Create;
begin
  inherited;
  FLock := TCriticalSection.Create;
  FStop := CreateEvent(nil, True, False, nil);
  if FStop = 0 then RaiseLastOSError;
  FRequestedAt := GetTickCount64;
end;
destructor TAudioMeterState.Destroy;
begin
  if FStop <> 0 then CloseHandle(FStop);
  FLock.Free;
  inherited;
end;
function TAudioMeterState.StopEvent: THandle;
begin Result := FStop; end;
procedure TAudioMeterState.Cancel;
begin SetEvent(FStop); end;
function TAudioMeterState.RequestedAt: UInt64;
begin
  FLock.Acquire;
  try Result := FRequestedAt; finally FLock.Release; end;
end;
function TAudioMeterState.ReadPeak: Single;
begin
  FLock.Acquire;
  try
    FRequestedAt := GetTickCount64;
    if (FSampledAt <> 0) and (FRequestedAt >= FSampledAt) and
       (FRequestedAt - FSampledAt <= 500) then Result := FPeak
    else Result := 0;
  finally FLock.Release; end;
end;
procedure TAudioMeterState.Publish(Peak: Single; SampledAt: UInt64);
begin
  FLock.Acquire;
  try FPeak := Peak; FSampledAt := SampledAt; finally FLock.Release; end;
end;

procedure ScanProcessMeters(const Shared: IAudioMeterState; out Meters: TArray<IPlayerAudioMeter>);
var Enumerator: ICoreAudioEnumerator; Devices: ICoreAudioDevices; Device: ICoreAudioDevice;
    Obj: IUnknown; Manager: ICoreAudioSessionManager; Sessions: ICoreAudioSessionEnumerator;
    Session: ICoreAudioSessionControl; Control: ICoreAudioSessionControl2; Meter: IPlayerAudioMeter;
    DeviceCount, PID: DWORD; Count, Inspected: Integer;
begin
  Meters := nil; Inspected := 0;
  if Failed(CoCreateInstance(CoreAudioEnumeratorCLSID, nil, CLSCTX_INPROC_SERVER,
    ICoreAudioEnumerator, Enumerator)) or (Enumerator = nil) then Exit;
  if Failed(Enumerator.EnumAudioEndpoints(0, 1, Devices)) or (Devices = nil) then Exit;
  if Failed(Devices.GetCount(DeviceCount)) then Exit;
  DeviceCount := Min(DeviceCount, DWORD(MaximumAudioEndpoints));
  for var D := 0 to Integer(DeviceCount) - 1 do
  begin
    if WaitForSingleObject(Shared.StopEvent, 0) = WAIT_OBJECT_0 then Exit;
    if Failed(Devices.Item(D, Device)) or (Device = nil) then Continue;
    Obj := nil; Manager := nil; Sessions := nil;
    if Failed(Device.Activate(CoreAudioSessionManagerIID, CLSCTX_ALL, nil, Obj)) then Continue;
    if not Supports(Obj, ICoreAudioSessionManager, Manager) then Continue;
    if Failed(Manager.GetSessionEnumerator(Sessions)) or (Sessions = nil) then Continue;
    if Failed(Sessions.GetCount(Count)) or (Count <= 0) then Continue;
    Count := Min(Count, MaximumAudioSessions - Inspected);
    for var I := 0 to Count - 1 do
    begin
      if WaitForSingleObject(Shared.StopEvent, 0) = WAIT_OBJECT_0 then Exit;
      Inc(Inspected); Session := nil; Control := nil; Meter := nil;
      if Failed(Sessions.GetSession(I, Session)) or (Session = nil) then Continue;
      if not Supports(Session, ICoreAudioSessionControl2, Control) then Continue;
      if Failed(Control.GetProcessID(PID)) or (PID <> GetCurrentProcessId) then Continue;
      if Supports(Session, IPlayerAudioMeter, Meter) then
      begin
        SetLength(Meters, Length(Meters) + 1);
        Meters[High(Meters)] := Meter;
        if Length(Meters) >= MaximumAudioEndpoints then Exit;
      end;
    end;
    if Inspected >= MaximumAudioSessions then Exit;
  end;
end;

function SampleProcessMeters(const Shared: IAudioMeterState;
  const Meters: TArray<IPlayerAudioMeter>): Single;
var Peak: Single;
begin
  // This nested operation releases all enumeration/interface temporaries on
  // return, before the outer worker can uninitialize its COM apartment.
  Result := 0;
  for var Meter in Meters do
  begin
    if WaitForSingleObject(Shared.StopEvent, 0) = WAIT_OBJECT_0 then Exit;
    Peak := 0;
    if Succeeded(Meter.GetPeakValue(Peak)) and not IsNan(Peak) and not IsInfinite(Peak) then
      Result := Max(Result, EnsureRange(Peak, 0.0, 1.0));
  end;
end;

procedure RunAudioMeter(const Shared: IAudioMeterState);
var Meters: TArray<IPlayerAudioMeter>; NextScan, NowTick, Requested: UInt64;
    Value: Single; HR: HRESULT;
begin
  HR := CoInitializeEx(nil, COINIT_MULTITHREADED);
  if Failed(HR) then Exit;
  try
    NextScan := 0;
    while WaitForSingleObject(Shared.StopEvent, 50) = WAIT_TIMEOUT do
    begin
      NowTick := GetTickCount64;
      Requested := Shared.RequestedAt;
      if (NowTick >= Requested) and (NowTick - Requested > 1500) then
      begin
        // No visible visualizer: stop session scans and peak sampling entirely.
        Meters := nil; NextScan := 0;
        if WaitForSingleObject(Shared.StopEvent, 200) <> WAIT_TIMEOUT then Break;
        Continue;
      end;
      try
        if NowTick >= NextScan then
        begin
          NextScan := NowTick + 2000;
          ScanProcessMeters(Shared, Meters);
        end;
        Value := SampleProcessMeters(Shared, Meters);
        Shared.Publish(Value, GetTickCount64);
      except
        Meters := nil; NextScan := NowTick + 2000;
        Shared.Publish(0, GetTickCount64);
      end;
    end;
  finally
    Meters := nil; // Release COM before uninitializing its apartment.
    CoUninitialize;
  end;
end;

constructor TProcessAudioMeter.Create;
var Shared: IAudioMeterState;
begin
  inherited;
  FState := TAudioMeterState.Create;
  Shared := FState;
  StartCoreAudioWorker(procedure begin RunAudioMeter(Shared); end,
    procedure begin Shared.Cancel; end);
end;

destructor TProcessAudioMeter.Destroy;
begin
  if FState <> nil then FState.Cancel;
  FState := nil;
  inherited;
end;

function TProcessAudioMeter.Sample: Single;
begin
  Result := 0;
  if FState <> nil then Result := FState.ReadPeak;
end;

end.
