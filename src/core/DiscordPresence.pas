unit DiscordPresence;

// Discord Rich Presence over the local Discord IPC pipe (\\.\pipe\discord-ipc-N).
// Opt-in (Tools > Discord Status). Nothing is sent when Discord is not running.
// Only a media title and play state are shared: never paths, URLs or IPTV data
// (the caller passes a safe title). Calls are cheap and non-blocking enough for
// the UI timer: the pipe is local and writes are tiny; replies are drained.

interface

const
  DiscordApplicationId = '1580119970321408093';

type
  TDiscordPresence = class
  private
    FPipe: THandle;
    FNextConnectTry: UInt64;
    FLastSent: string;
    FLastSendAt: UInt64;
    FPending: string;
    FNonce: Integer;
    function Connect: Boolean;
    procedure Disconnect;
    function WriteFrame(Op: Integer; const Json: string): Boolean;
    procedure Drain;
  public
    constructor Create;
    destructor Destroy; override;
    // Title='' clears the status. StartUnix>0 shows elapsed time while playing.
    procedure Update(const Title, State: string; StartUnix: Int64);
    procedure Clear;
    function Connected: Boolean;
  end;

function DiscordJsonString(const S: string): string;

implementation

uses Winapi.Windows, System.SysUtils, System.JSON;

function DiscordJsonString(const S: string): string;
begin
  var V := TJSONString.Create(S);
  try Result := V.ToJSON; finally V.Free; end;
end;

constructor TDiscordPresence.Create;
begin
  inherited;
  FPipe := INVALID_HANDLE_VALUE;
end;

destructor TDiscordPresence.Destroy;
begin
  if FPipe <> INVALID_HANDLE_VALUE then
  begin
    FLastSent := #1; FLastSendAt := 0;
    Clear;
  end;
  Disconnect;
  inherited;
end;

function TDiscordPresence.Connected: Boolean;
begin
  Result := FPipe <> INVALID_HANDLE_VALUE;
end;

procedure TDiscordPresence.Disconnect;
begin
  if FPipe <> INVALID_HANDLE_VALUE then CloseHandle(FPipe);
  FPipe := INVALID_HANDLE_VALUE;
end;

function TDiscordPresence.Connect: Boolean;
begin
  if FPipe <> INVALID_HANDLE_VALUE then Exit(True);
  Result := False;
  if GetTickCount64 < FNextConnectTry then Exit;
  FNextConnectTry := GetTickCount64 + 20000; // Discord not running: retry rarely
  for var I := 0 to 9 do
  begin
    var H := CreateFile(PChar('\\.\pipe\discord-ipc-' + IntToStr(I)), GENERIC_READ or GENERIC_WRITE,
      0, nil, OPEN_EXISTING, FILE_FLAG_OVERLAPPED, 0);
    if H = INVALID_HANDLE_VALUE then Continue;
    FPipe := H;
    if WriteFrame(0, '{"v":1,"client_id":"' + DiscordApplicationId + '"}') then
    begin
      FLastSent := #1; // force the next activity
      Exit(True);
    end;
    Disconnect;
  end;
end;

// Overlapped I/O with a short wait: a stalled Discord can never freeze the player.
function PipeIO(Pipe: THandle; Write: Boolean; var Buf; Len: DWORD): Boolean;
var Ov: TOverlapped; Done: DWORD; Ok: Boolean;
begin
  FillChar(Ov, SizeOf(Ov), 0);
  Ov.hEvent := CreateEvent(nil, True, False, nil);
  if Ov.hEvent = 0 then Exit(False);
  try
    if Write then Ok := WriteFile(Pipe, Buf, Len, Done, @Ov) else Ok := ReadFile(Pipe, Buf, Len, Done, @Ov);
    if not Ok then
    begin
      if GetLastError <> ERROR_IO_PENDING then Exit(False);
      if WaitForSingleObject(Ov.hEvent, 500) <> WAIT_OBJECT_0 then
      begin
        CancelIo(Pipe);
        GetOverlappedResult(Pipe, Ov, Done, True);
        Exit(False);
      end;
    end;
    Result := GetOverlappedResult(Pipe, Ov, Done, False) and (Done = Len);
  finally CloseHandle(Ov.hEvent); end;
end;

function TDiscordPresence.WriteFrame(Op: Integer; const Json: string): Boolean;
begin
  Result := False;
  if FPipe = INVALID_HANDLE_VALUE then Exit;
  var Body := TEncoding.UTF8.GetBytes(Json);
  var Frame: TBytes;
  SetLength(Frame, 8 + Length(Body));
  PInteger(@Frame[0])^ := Op;
  PInteger(@Frame[4])^ := Length(Body);
  if Length(Body) > 0 then Move(Body[0], Frame[8], Length(Body));
  Result := PipeIO(FPipe, True, Frame[0], Length(Frame));
  if not Result then Disconnect;
end;

procedure TDiscordPresence.Drain;
var Avail: DWORD; Buf: array[0..4095] of Byte;
begin
  while (FPipe <> INVALID_HANDLE_VALUE) do
  begin
    Avail := 0;
    if not PeekNamedPipe(FPipe, nil, 0, nil, @Avail, nil) then begin Disconnect; Exit; end;
    if Avail = 0 then Exit;
    if Avail > SizeOf(Buf) then Avail := SizeOf(Buf);
    if not PipeIO(FPipe, False, Buf, Avail) then begin Disconnect; Exit; end;
  end;
end;

procedure TDiscordPresence.Update(const Title, State: string; StartUnix: Int64);
begin
  var Activity := 'null';
  if Title <> '' then
  begin
    Activity := '{"details":' + DiscordJsonString(Copy(Title, 1, 120)) +
      ',"state":' + DiscordJsonString(Copy(State, 1, 120)) +
      ',"assets":{"large_text":"VLC Modern"}';
    if StartUnix > 0 then Activity := Activity + ',"timestamps":{"start":' + IntToStr(StartUnix) + '}';
    Activity := Activity + '}';
  end;
  FPending := Activity;
  if not Connect then Exit;
  Drain;
  // Discord allows about 5 updates per 20 s: send changes at most every 4 s.
  if (FPending = FLastSent) or (GetTickCount64 < FLastSendAt + 4000) then Exit;
  Inc(FNonce);
  if WriteFrame(1, '{"cmd":"SET_ACTIVITY","args":{"pid":' + IntToStr(GetCurrentProcessId) +
    ',"activity":' + FPending + '},"nonce":"' + IntToStr(FNonce) + '"}') then
  begin
    FLastSent := FPending; FLastSendAt := GetTickCount64;
  end;
end;

procedure TDiscordPresence.Clear;
begin
  if FPipe = INVALID_HANDLE_VALUE then Exit;
  FLastSendAt := 0;
  Update('', '', 0);
end;

end.
