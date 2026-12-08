unit AudioDeviceService;

interface

uses Winapi.Windows, System.SysUtils;

type
  TAudioDeviceKind = (adUnknown, adSpeakers, adHeadphones, adDigital);
  TAudioDeviceInfo = record
    ID, Name: string;
    Kind: TAudioDeviceKind;
    IsDefault: Boolean;
  end;
  TAudioDeviceSnapshot = record
    Devices: TArray<TAudioDeviceInfo>;
    DefaultID: string;
    Generation, ScannedAt: UInt64;
    Ready, Truncated: Boolean;
    ErrorCode: HRESULT;
    function Contains(const DeviceID: string): Boolean;
    function KindOf(const DeviceID: string): TAudioDeviceKind;
  end;
  IAudioDeviceMonitor = interface
    ['{51BC4082-13BC-45F5-8E0D-9E6462DC4E3F}']
    function Snapshot: TAudioDeviceSnapshot;
    procedure RequestRefresh;
    procedure Cancel;
  end;

function CreateAudioDeviceMonitor: IAudioDeviceMonitor;

implementation

uses Winapi.ActiveX, System.Classes, System.SyncObjs, CoreAudioInterop, CoreAudioWorkerLifetime;

type
  IAudioMonitorState = interface
    ['{75DAA533-445F-4A6F-9D55-A159A8F85691}']
    function StopEvent: THandle;
    function RefreshEvent: THandle;
    function Snapshot: TAudioDeviceSnapshot;
    procedure Publish(const Value: TAudioDeviceSnapshot);
    procedure RequestRefresh;
    procedure Cancel;
  end;
  TAudioMonitorState = class(TInterfacedObject, IAudioMonitorState)
  private
    FLock: TCriticalSection;
    FStop, FRefresh: THandle;
    FSnapshot: TAudioDeviceSnapshot;
  public
    constructor Create;
    destructor Destroy; override;
    function StopEvent: THandle;
    function RefreshEvent: THandle;
    function Snapshot: TAudioDeviceSnapshot;
    procedure Publish(const Value: TAudioDeviceSnapshot);
    procedure RequestRefresh;
    procedure Cancel;
  end;
  TAudioDeviceMonitor = class(TInterfacedObject, IAudioDeviceMonitor)
  private
    FState: IAudioMonitorState;
  public
    constructor Create;
    destructor Destroy; override;
    function Snapshot: TAudioDeviceSnapshot;
    procedure RequestRefresh;
    procedure Cancel;
  end;

function TAudioDeviceSnapshot.Contains(const DeviceID: string): Boolean;
begin
  Result := False;
  if DeviceID = '' then Exit;
  for var Item in Devices do if SameText(Item.ID, DeviceID) then Exit(True);
end;

function TAudioDeviceSnapshot.KindOf(const DeviceID: string): TAudioDeviceKind;
begin
  Result := adUnknown;
  for var Item in Devices do if SameText(Item.ID, DeviceID) then Exit(Item.Kind);
end;

constructor TAudioMonitorState.Create;
begin
  inherited;
  FLock := TCriticalSection.Create;
  FStop := CreateEvent(nil, True, False, nil);
  FRefresh := CreateEvent(nil, False, False, nil);
  if (FStop = 0) or (FRefresh = 0) then RaiseLastOSError;
end;

destructor TAudioMonitorState.Destroy;
begin
  if FStop <> 0 then CloseHandle(FStop);
  if FRefresh <> 0 then CloseHandle(FRefresh);
  FLock.Free;
  inherited;
end;

function TAudioMonitorState.StopEvent: THandle;
begin Result := FStop; end;
function TAudioMonitorState.RefreshEvent: THandle;
begin Result := FRefresh; end;
procedure TAudioMonitorState.RequestRefresh;
begin SetEvent(FRefresh); end;
procedure TAudioMonitorState.Cancel;
begin SetEvent(FStop); end;
function TAudioMonitorState.Snapshot: TAudioDeviceSnapshot;
begin
  FLock.Acquire;
  try
    Result := FSnapshot;
    // Never expose the mutable dynamic-array backing store to a UI caller.
    Result.Devices := Copy(FSnapshot.Devices);
  finally FLock.Release; end;
end;
procedure TAudioMonitorState.Publish(const Value: TAudioDeviceSnapshot);
begin
  FLock.Acquire;
  try
    FSnapshot := Value;
    FSnapshot.Devices := Copy(Value.Devices);
  finally FLock.Release; end;
end;

procedure ReadEndpointProperties(const Device: ICoreAudioDevice; var Info: TAudioDeviceInfo);
var Store: IAudioPropertyStore; Value: TAudioPropVariant; N: Integer;
begin
  Info.Kind := adUnknown;
  if Failed(Device.OpenPropertyStore(0 {STGM_READ}, Store)) or (Store = nil) then Exit;
  FillChar(Value, SizeOf(Value), 0);
  try
    if Succeeded(Store.GetValue(AudioFriendlyNameKey, Value)) and
       (Value.VType = 31 {VT_LPWSTR}) and (Value.TextValue <> nil) then
    begin
      N := 0;
      while (N < 512) and (Value.TextValue[N] <> #0) do Inc(N);
      if N < 512 then SetString(Info.Name, Value.TextValue, N);
    end;
  finally ClearAudioPropVariant(Value); end;
  FillChar(Value, SizeOf(Value), 0);
  try
    if Succeeded(Store.GetValue(AudioFormFactorKey, Value)) and (Value.VType = 19 {VT_UI4}) then
      case Value.UIntValue of
        1: Info.Kind := adSpeakers;
        3, 5: Info.Kind := adHeadphones; // Headphones / Headset, from endpoint metadata
        7, 8, 9: Info.Kind := adDigital; // UnknownDigitalPassthrough / SPDIF / DigitalAudioDisplayDevice
      end;
  finally ClearAudioPropVariant(Value); end;
end;

procedure RunMonitor(const State: IAudioMonitorState);
var Enumerator: ICoreAudioEnumerator; Devices: ICoreAudioDevices; Device: ICoreAudioDevice;
    Value: TAudioDeviceSnapshot; Count: UINT; Info: TAudioDeviceInfo;
    HR: HRESULT; Events: array[0..1] of THandle; Generation: UInt64;
begin
  Events[0] := State.StopEvent; Events[1] := State.RefreshEvent;
  HR := CoInitializeEx(nil, COINIT_MULTITHREADED);
  if Failed(HR) then
  begin
    Value := Default(TAudioDeviceSnapshot); Value.ErrorCode := HR;
    Value.ScannedAt := GetTickCount64; State.Publish(Value); Exit;
  end;
  try
    Generation := 0;
    repeat
      if WaitForSingleObject(Events[0], 0) = WAIT_OBJECT_0 then Break;
      Value := Default(TAudioDeviceSnapshot);
      Inc(Generation); Value.Generation := Generation;
      Value.ScannedAt := GetTickCount64;
      try
        Enumerator := nil; Devices := nil; Device := nil;
        HR := CoCreateInstance(CoreAudioEnumeratorCLSID, nil, CLSCTX_INPROC_SERVER,
          ICoreAudioEnumerator, Enumerator);
        if Succeeded(HR) and (Enumerator <> nil) then
        begin
          if Succeeded(Enumerator.GetDefaultAudioEndpoint(0, 1 {eMultimedia}, Device)) then
            Value.DefaultID := ReadCoreAudioDeviceID(Device);
          HR := Enumerator.EnumAudioEndpoints(0 {eRender}, 1 {DEVICE_STATE_ACTIVE}, Devices);
          if Succeeded(HR) and (Devices <> nil) then
          begin
            HR := Devices.GetCount(Count);
            if Succeeded(HR) then
            begin
              Value.Ready := True;
              Value.Truncated := Count > MaximumAudioEndpoints;
              if Count > MaximumAudioEndpoints then Count := MaximumAudioEndpoints;
              for var I := 0 to Integer(Count) - 1 do
              begin
                if WaitForSingleObject(Events[0], 0) = WAIT_OBJECT_0 then Exit;
                Device := nil;
                if Failed(Devices.Item(I, Device)) or (Device = nil) then
                begin Value.Truncated := True; Continue; end;
                Info := Default(TAudioDeviceInfo);
                Info.ID := ReadCoreAudioDeviceID(Device);
                if Info.ID = '' then begin Value.Truncated := True; Continue; end;
                Info.Name := Info.ID;
                Info.IsDefault := SameText(Info.ID, Value.DefaultID);
                ReadEndpointProperties(Device, Info);
                SetLength(Value.Devices, Length(Value.Devices) + 1);
                Value.Devices[High(Value.Devices)] := Info;
              end;
            end;
          end;
        end;
        Value.ErrorCode := HR;
      except
        Value.Ready := False; Value.ErrorCode := E_FAIL;
      end;
      // COM references are always released on their creating thread.
      Device := nil; Devices := nil; Enumerator := nil;
      State.Publish(Value);
    until WaitForMultipleObjects(Length(Events), @Events[0], False, 2000) = WAIT_OBJECT_0;
  finally
    Device := nil; Devices := nil; Enumerator := nil;
    CoUninitialize;
  end;
end;

constructor TAudioDeviceMonitor.Create;
var Shared: IAudioMonitorState;
begin
  inherited;
  FState := TAudioMonitorState.Create;
  Shared := FState;
  StartCoreAudioWorker(procedure begin RunMonitor(Shared); end,
    procedure begin Shared.Cancel; end);
end;

destructor TAudioDeviceMonitor.Destroy;
begin
  // No UI-thread Join and no closure referencing this facade. The worker holds
  // its own state reference until COM has shut down, then frees all handles.
  Cancel;
  FState := nil;
  inherited;
end;
function TAudioDeviceMonitor.Snapshot: TAudioDeviceSnapshot;
begin Result := FState.Snapshot; end;
procedure TAudioDeviceMonitor.RequestRefresh;
begin if FState <> nil then FState.RequestRefresh; end;
procedure TAudioDeviceMonitor.Cancel;
begin if FState <> nil then FState.Cancel; end;
function CreateAudioDeviceMonitor: IAudioDeviceMonitor;
begin Result := TAudioDeviceMonitor.Create; end;

end.
