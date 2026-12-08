unit CoreAudioInterop;

interface

uses Winapi.Windows, Winapi.ActiveX;

type
  // Exact COM vtable prefixes used by the worker-only Core Audio services.
  TAudioPropertyKey = record
    FmtID: TGUID;
    PID: DWORD;
  end;
  TAudioPropVariant = record
    VType, Reserved1, Reserved2, Reserved3: Word;
    case Integer of
      0: (UIntValue: Cardinal);
      1: (TextValue: PWideChar);
      2: (Storage: array[0..{$IFDEF WIN64}15{$ELSE}7{$ENDIF}] of Byte);
  end;
  IAudioPropertyStore = interface(IUnknown)
    ['{886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99}']
    function GetCount(out Count: DWORD): HRESULT; stdcall;
    function GetAt(Index: DWORD; out Key: TAudioPropertyKey): HRESULT; stdcall;
    function GetValue(const Key: TAudioPropertyKey; out Value: TAudioPropVariant): HRESULT; stdcall;
    function SetValue(const Key: TAudioPropertyKey; const Value: TAudioPropVariant): HRESULT; stdcall;
    function Commit: HRESULT; stdcall;
  end;
  ICoreAudioDevice = interface(IUnknown)
    ['{D666063F-1587-4E43-81F1-B948E807363F}']
    function Activate(const IID: TGUID; Context: DWORD; Params: Pointer; out Obj: IUnknown): HRESULT; stdcall;
    function OpenPropertyStore(Access: DWORD; out Store: IAudioPropertyStore): HRESULT; stdcall;
    function GetID(out ID: PWideChar): HRESULT; stdcall;
    function GetState(out State: DWORD): HRESULT; stdcall;
  end;
  ICoreAudioDevices = interface(IUnknown)
    ['{0BD7A1BE-7A1A-44DB-8397-C0A94C4EFD1F}']
    function GetCount(out Count: UINT): HRESULT; stdcall;
    function Item(Index: UINT; out Device: ICoreAudioDevice): HRESULT; stdcall;
  end;
  ICoreAudioEnumerator = interface(IUnknown)
    ['{A95664D2-9614-4F35-A746-DE8DB63617E6}']
    function EnumAudioEndpoints(Flow: Integer; State: DWORD; out Devices: ICoreAudioDevices): HRESULT; stdcall;
    function GetDefaultAudioEndpoint(Flow, Role: Integer; out Device: ICoreAudioDevice): HRESULT; stdcall;
    function GetDevice(ID: PWideChar; out Device: ICoreAudioDevice): HRESULT; stdcall;
    // Notification callbacks are deliberately not registered. Bounded worker
    // polling avoids callback shutdown races and supports Windows 7.
  end;
  ICoreAudioSessionControl = interface(IUnknown)
    ['{F4B1A599-7266-4319-A8CA-E70ACB11E8CD}']
    function GetState(out State: Integer): HRESULT; stdcall;
    function GetDisplayName(out Name: PWideChar): HRESULT; stdcall;
    function SetDisplayName(Name: PWideChar; Context: Pointer): HRESULT; stdcall;
    function GetIconPath(out Path: PWideChar): HRESULT; stdcall;
    function SetIconPath(Path: PWideChar; Context: Pointer): HRESULT; stdcall;
    function GetGroupingParam(out Group: TGUID): HRESULT; stdcall;
    function SetGroupingParam(const Group: TGUID; Context: Pointer): HRESULT; stdcall;
    function RegisterNotification(Events: Pointer): HRESULT; stdcall;
    function UnregisterNotification(Events: Pointer): HRESULT; stdcall;
  end;
  ICoreAudioSessionControl2 = interface(ICoreAudioSessionControl)
    ['{BFB7FF88-7239-4FC9-8FA2-07C950BE9C6D}']
    function GetSessionIdentifier(out ID: PWideChar): HRESULT; stdcall;
    function GetSessionInstanceIdentifier(out ID: PWideChar): HRESULT; stdcall;
    function GetProcessID(out PID: DWORD): HRESULT; stdcall;
  end;
  ICoreAudioSessionEnumerator = interface(IUnknown)
    ['{E2F5BB11-0570-40CA-ACDD-3AA01277DEE8}']
    function GetCount(out Count: Integer): HRESULT; stdcall;
    function GetSession(Index: Integer; out Session: ICoreAudioSessionControl): HRESULT; stdcall;
  end;
  ICoreAudioSessionManager = interface(IUnknown)
    ['{77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F}']
    function GetAudioSessionControl(const ID: TGUID; Flags: DWORD; out Session: ICoreAudioSessionControl): HRESULT; stdcall;
    function GetSimpleAudioVolume(const ID: TGUID; Flags: DWORD; out Volume: IUnknown): HRESULT; stdcall;
    function GetSessionEnumerator(out Sessions: ICoreAudioSessionEnumerator): HRESULT; stdcall;
  end;

const
  CoreAudioEnumeratorCLSID: TGUID = '{BCDE0395-E52F-467C-8E3D-C4579291692E}';
  CoreAudioSessionManagerIID: TGUID = '{77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F}';
  AudioFriendlyNameKey: TAudioPropertyKey = (FmtID: (D1: $A45C254E; D2: $DF1C; D3: $4EFD;
    D4: ($80, $20, $67, $D1, $46, $A8, $50, $E0)); PID: 14);
  AudioFormFactorKey: TAudioPropertyKey = (FmtID: (D1: $1DA5D803; D2: $D492; D3: $4EDD;
    D4: ($8C, $23, $E0, $C0, $FF, $EE, $7F, $0E)); PID: 0);
  MaximumAudioEndpoints = 64;
  MaximumAudioSessions = 256;

function ClearAudioPropVariant(var Value: TAudioPropVariant): HRESULT; stdcall;
  external 'ole32.dll' name 'PropVariantClear';
function ReadCoreAudioDeviceID(const Device: ICoreAudioDevice): string;

implementation

function ReadCoreAudioDeviceID(const Device: ICoreAudioDevice): string;
var Value: PWideChar; N: Integer;
begin
  Result := ''; Value := nil;
  if Device = nil then Exit;
  try
    if Failed(Device.GetID(Value)) or (Value = nil) then Exit;
    N := 0;
    while (N < 4096) and (Value[N] <> #0) do Inc(N);
    if N < 4096 then SetString(Result, Value, N);
  finally
    if Value <> nil then CoTaskMemFree(Value);
  end;
end;

end.
