unit SessionMute;

interface

// Mutes this program's own sound in the Windows mixer at once. LibVLC applies a
// mute only when its audio thread is free, which on a live channel takes up to
// a second. Best effort: the caller still tells LibVLC.
procedure MuteOwnAudioNow(Mute: Boolean);

implementation

uses Winapi.Windows, Winapi.ActiveX, System.SysUtils, CoreAudioInterop;

type
  ISimpleAudioVolume = interface(IUnknown)
    ['{87CE5498-68D6-44E5-9215-6DA47EF883D8}']
    function SetMasterVolume(Level: Single; Context: PGUID): HRESULT; stdcall;
    function GetMasterVolume(out Level: Single): HRESULT; stdcall;
    function SetMute(Mute: BOOL; Context: PGUID): HRESULT; stdcall;
    function GetMute(out Mute: BOOL): HRESULT; stdcall;
  end;

procedure MuteOwnAudioNow(Mute: Boolean);
var
  Enumerator: ICoreAudioEnumerator; Devices: ICoreAudioDevices; Device: ICoreAudioDevice;
  Found: IUnknown; Manager: ICoreAudioSessionManager; Sessions: ICoreAudioSessionEnumerator;
  Session: ICoreAudioSessionControl; Owner: ICoreAudioSessionControl2; Volume: ISimpleAudioVolume;
  DeviceCount: UINT; Count: Integer; PID: DWORD;
begin
  if Failed(CoCreateInstance(CoreAudioEnumeratorCLSID, nil, CLSCTX_ALL, ICoreAudioEnumerator, Enumerator)) then Exit;
  // Every active output: the player may be sending its sound to a chosen device.
  if Failed(Enumerator.EnumAudioEndpoints(0, 1, Devices)) or Failed(Devices.GetCount(DeviceCount)) then Exit;
  for var D := 0 to Integer(DeviceCount) - 1 do
  begin
    if Failed(Devices.Item(D, Device)) or
      Failed(Device.Activate(CoreAudioSessionManagerIID, CLSCTX_ALL, nil, Found)) or
      not Supports(Found, ICoreAudioSessionManager, Manager) or
      Failed(Manager.GetSessionEnumerator(Sessions)) or Failed(Sessions.GetCount(Count)) then Continue;
    for var I := 0 to Count - 1 do
      if Succeeded(Sessions.GetSession(I, Session)) and Supports(Session, ICoreAudioSessionControl2, Owner) and
        (Owner.GetProcessID(PID) = S_OK) and (PID = GetCurrentProcessId) and
        Supports(Session, ISimpleAudioVolume, Volume) then
        Volume.SetMute(Mute, nil);
  end;
end;

end.
