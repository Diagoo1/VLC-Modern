unit SafeStartup;

interface

uses System.SysUtils;

type
  TRecoverySession = record
    Source: string;
    PositionMS: Int64;
    Paused: Boolean;
  end;

procedure BeginPlayerSession;
procedure EndPlayerSession(Clean: Boolean);
function PlayerSafeMode: Boolean;
function PreviousSessionUnclean: Boolean;
procedure WriteRecoverySession(const Session: TRecoverySession);
function ReadRecoverySession(out Session: TRecoverySession): Boolean;
procedure ClearRecoverySession;

implementation

uses Winapi.Windows, System.Classes, System.IOUtils, System.JSON,
  PlayerPaths, IPTVSecrets;

var Marker: THandle = INVALID_HANDLE_VALUE; SafeMode, Unclean: Boolean;

function RecoveryPath: string;
begin Result:=PlayerDataPath('recovery\last-session.dpapi'); end;

function PlayerSafeMode:Boolean;
begin Result:=SafeMode; end;
function PreviousSessionUnclean:Boolean;
begin Result:=Unclean; end;

procedure BeginPlayerSession;
var Bytes: DWORD; Previous: AnsiChar; Flag: AnsiChar;
begin
  if Marker<>INVALID_HANDLE_VALUE then Exit;
  SafeMode:=False; Unclean:=False;
  for var I:=1 to ParamCount do
    if SameText(ParamStr(I),'/safe') or SameText(ParamStr(I),'--safe-mode') then SafeMode:=True;
  try
    var Path:=PlayerDataPath('recovery\running.lock');
    if not ForceDirectories(ExtractFileDir(Path)) then Exit;
    // No delete/rename race: the exclusive writer handle remains open until
    // process teardown. A second instance cannot mark an active session dirty.
    Marker:=CreateFile(PChar(Path),GENERIC_READ or GENERIC_WRITE,FILE_SHARE_READ,nil,
      OPEN_ALWAYS,FILE_ATTRIBUTE_NORMAL,0);
    if Marker=INVALID_HANDLE_VALUE then Exit;
    Previous:=#0; Bytes:=0;
    if ReadFile(Marker,Previous,1,Bytes,nil) then Unclean:=(Bytes=1) and (Previous='1');
    // An unclean exit can be a power loss, not necessarily a program crash.
    // Conservative recovery is session-only; saved user preferences survive.
    SafeMode:=SafeMode or Unclean;
    SetFilePointer(Marker,0,nil,FILE_BEGIN); Flag:='1';
    if not WriteFile(Marker,Flag,1,Bytes,nil) or (Bytes<>1) then RaiseLastOSError;
    SetEndOfFile(Marker); FlushFileBuffers(Marker);
  except
    if Marker<>INVALID_HANDLE_VALUE then CloseHandle(Marker);
    Marker:=INVALID_HANDLE_VALUE;
    // Recording recovery is optional. A read-only folder cannot break playback.
  end;
end;

procedure EndPlayerSession(Clean:Boolean);
begin
  if Marker=INVALID_HANDLE_VALUE then Exit;
  if Clean then
  begin
    SetFilePointer(Marker,0,nil,FILE_BEGIN);
    SetEndOfFile(Marker); FlushFileBuffers(Marker);
  end;
  CloseHandle(Marker); Marker:=INVALID_HANDLE_VALUE;
end;

procedure WriteRecoverySession(const Session:TRecoverySession);
var Stage:string;
begin
  if (Session.Source='') or (Length(Session.Source)>8192) or
    (Session.PositionMS<0) or Session.Source.Contains(#0) then Exit;
  var JSON:=TJSONObject.Create;
  Stage:='';
  try
    JSON.AddPair('source',Session.Source);
    JSON.AddPair('position_ms',TJSONNumber.Create(Session.PositionMS));
    JSON.AddPair('paused',TJSONBool.Create(Session.Paused));
    var Sealed:=ProtectIPTVSecret(JSON.ToJSON);
    var Path:=RecoveryPath;
    if not ForceDirectories(ExtractFileDir(Path)) then Exit;
    var ID:TGUID; if CreateGUID(ID)<>0 then Exit;
    Stage:=Path+'.'+GUIDToString(ID)+'.pending';
    TFile.WriteAllText(Stage,Sealed,TEncoding.UTF8);
    if not MoveFileEx(PChar(Stage),PChar(Path),MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then
      RaiseLastOSError;
    Stage:='';
  finally
    JSON.Free;
    if Stage<>'' then DeleteFile(PChar(Stage));
  end;
end;

function ReadRecoverySession(out Session:TRecoverySession):Boolean;
begin
  Result:=False; Session:=Default(TRecoverySession);
  try
    var Stream:=TFileStream.Create(RecoveryPath,fmOpenRead or fmShareDenyNone);
    var Data:TBytes;
    try
      if (Stream.Size<=0) or (Stream.Size>65536) then Exit;
      SetLength(Data,Integer(Stream.Size)); Stream.ReadBuffer(Data[0],Length(Data));
    finally Stream.Free; end;
    var Sealed:=TEncoding.UTF8.GetString(Data).Trim([#$FEFF,#13,#10,' ']);
    if not IsProtectedIPTVSecret(Sealed) then Exit;
    var JSON:=TJSONObject.ParseJSONValue(UnprotectIPTVSecret(Sealed));
    try
      if not (JSON is TJSONObject) then Exit;
      if not TJSONObject(JSON).TryGetValue<string>('source',Session.Source) or
        not TJSONObject(JSON).TryGetValue<Int64>('position_ms',Session.PositionMS) then Exit;
      TJSONObject(JSON).TryGetValue<Boolean>('paused',Session.Paused);
      Result:=(Session.Source<>'') and (Length(Session.Source)<=8192) and
        (Session.PositionMS>=0) and not Session.Source.Contains(#0);
    finally JSON.Free; end;
  except Result:=False; end;
end;

procedure ClearRecoverySession;
begin DeleteFile(PChar(RecoveryPath)); end;

initialization
finalization
  EndPlayerSession(False);
end.
