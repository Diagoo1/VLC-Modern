unit InstanceBroker;

interface

uses Winapi.Windows;

const PLAYER_OPEN_REQUEST = $564C4301;
      PLAYER_ADD_REQUEST = $564C4302; // /add: queue without interrupting playback

function ForwardToRunningPlayer: Boolean;
procedure PublishPlayerWindow(Window: HWND);
procedure UnpublishPlayerWindow(Window: HWND);
// The closing player is hidden and has saved its state: a new start is the
// first instance from now on and need not wait for native teardown.
procedure ReleasePlayerInstance;

implementation

uses System.SysUtils, System.Classes, Winapi.Messages, SettingsStore;

const WindowMarker = 'Orvana.VLCModern.MainWindow';
type PPlayerWindow = ^HWND;
var InstanceMutex: THandle;

function FindPlayer(Window: HWND; Param: LPARAM): BOOL; stdcall;
begin
  Result := True;
  if GetProp(Window, WindowMarker) = 1 then
  begin
    PPlayerWindow(Param)^ := Window;
    Result := False;
  end;
end;

procedure PublishPlayerWindow(Window: HWND);
begin
  if SameText(ExtractFileName(ParamStr(0)), 'VLCModern.exe') then SetProp(Window, WindowMarker, 1);
end;

procedure UnpublishPlayerWindow(Window: HWND);
begin
  RemoveProp(Window, WindowMarker);
end;

procedure ReleasePlayerInstance;
begin
  if InstanceMutex <> 0 then CloseHandle(InstanceMutex);
  InstanceMutex := 0;
end;

function ForwardToRunningPlayer: Boolean;
var Store: TAppSettings; Window: HWND; Deadline: UInt64; Data: TCopyDataStruct;
    Arguments: TStringList; Text, MutexName: string; Reply: DWORD_PTR; PID: DWORD;
begin
  Result := False;
  Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try
    if not Store.ReadBool('General', 'SingleInstance', True) then Exit;
  finally Store.Free; end;
  MutexName := 'Local\Orvana.VLCModern.' + GetEnvironmentVariable('USERNAME');
  InstanceMutex := CreateMutex(nil, False, PChar(MutexName));
  if (InstanceMutex = 0) or (GetLastError <> ERROR_ALREADY_EXISTS) then Exit;
  Arguments := TStringList.Create;
  try
    for var I := 1 to ParamCount do
      if FileExists(ParamStr(I)) or DirectoryExists(ParamStr(I)) then Arguments.Add(ExpandFileName(ParamStr(I)))
      else if ParamStr(I).Contains('://') then Arguments.Add(ParamStr(I));
    Text := Arguments.Text;
    Data.dwData := PLAYER_OPEN_REQUEST;
    for var I := 1 to ParamCount do
      if SameText(ParamStr(I), '/add') then Data.dwData := PLAYER_ADD_REQUEST;
    Data.cbData := (Length(Text) + 1) * SizeOf(Char);
    Data.lpData := PChar(Text);
    // The other instance may be starting (no window yet) or closing (hidden,
    // still releasing the engine). Only an accepted request may end this start:
    // a closing player used to swallow it, or cost a fixed two-second wait.
    Deadline := GetTickCount64 + 4000;
    repeat
      Window := 0;
      EnumWindows(@FindPlayer, LPARAM(@Window));
      if Window <> 0 then
      begin
        GetWindowThreadProcessId(Window, @PID);
        AllowSetForegroundWindow(PID);
        Reply := 0;
        if SendMessageTimeout(Window, WM_COPYDATA, 0, LPARAM(@Data), SMTO_ABORTIFHUNG, 1000, @Reply) = 0 then Exit;
        if Reply = 1 then Exit(True);
      end;
      CloseHandle(InstanceMutex);
      InstanceMutex := CreateMutex(nil, False, PChar(MutexName));
      if (InstanceMutex = 0) or (GetLastError <> ERROR_ALREADY_EXISTS) then Exit;
      Sleep(20);
    until GetTickCount64 >= Deadline;
  finally Arguments.Free; end;
end;

initialization

finalization
  if InstanceMutex <> 0 then CloseHandle(InstanceMutex);

end.
