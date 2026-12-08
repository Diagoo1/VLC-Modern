unit WebRemoteServer;

interface

uses
  Winapi.Windows, Winapi.WinSock2, System.SysUtils, System.Classes,
  System.StrUtils, System.SyncObjs, RemoteTLS;

type
  TWebRemoteCommandProc = reference to procedure(const Cmd: string);

  TWebRemoteServer = class
  private
    FPort: Word;
    FToken, FBindIPv4, FLastError: string;
    FRunning, FPendingCommands: Integer;
    FWSAStarted: Boolean;
    FListenSock, FClientSock: TSocket;
    FThread: TThread;
    FCritSec: TCriticalSection;
    FCachedTitle, FCachedState: string;
    FCachedPosMs, FCachedDurMs: Int64;
    FCachedVol: Integer;
    FCachedMuted: Boolean;
    FOnCommand: TWebRemoteCommandProc;
    FGeneration: Cardinal;
    FTLSCredentials: TRemoteTLSCredentials;
    FTLSClient: TRemoteTLSConnection;
    FUseTLS: Boolean;
    FRequestEpoch, FCommandEpoch: UInt64;
    FRequests, FCommands: Cardinal;
    function GetRunning: Boolean;
    procedure SetPort(Value: Word);
    function GetPairingURL: string;
    function StartBound(AOnCommand: TWebRemoteCommandProc; const Address: string): Boolean;
    function AcceptRequestRate: Boolean;
    function QueueCommand(const Cmd: string): Boolean;
    procedure ServerLoop;
    procedure HandleClient(ClientSock: TSocket);
    procedure SendResponse(ClientSock: TSocket; const Status, ContentType: string;
      const Body: UTF8String; const ScriptNonce: string = '');
    function BuildHtmlPage(const ScriptNonce: string): UTF8String;
    function BuildStatusJson: UTF8String;
    function ReceiveBytes(ClientSock:TSocket;Buffer:Pointer;Count:Integer):Integer;
    function SendBytes(ClientSock:TSocket;Buffer:Pointer;Count:Integer):Integer;
    function Scheme:string;
  public
    constructor Create(APort: Word = 8080);
    destructor Destroy; override;
    function Start(AOnCommand: TWebRemoteCommandProc): Boolean;
    function StartLAN(AOnCommand: TWebRemoteCommandProc; const BindIPv4: string): Boolean;
    function StartTLS(AOnCommand:TWebRemoteCommandProc;const BindIPv4,CertificateThumbprint:string):Boolean;
    procedure UpdateStatus(const Title, State: string; PosMs, DurMs: Int64; Vol: Integer; Muted: Boolean);
    procedure Stop;
    property Running: Boolean read GetRunning;
    property Port: Word read FPort write SetPort;
    property BindIPv4: string read FBindIPv4;
    property PairingURL: string read GetPairingURL;
    property LastError: string read FLastError;
  end;

function IsPrivateRemoteIPv4(const Address: string): Boolean;
function IsRemoteCommandAllowed(const Cmd: string): Boolean;

implementation

uses IPTVSecrets, System.Math, RemoteWebContent;

const
  MaximumHeaderBytes = 8192;
  MaximumHeaderLines = 32;
  MaximumQueuedCommands = 16;
  MaximumRequestsPerSecond = 32;
  MaximumCommandsPerSecond = 8;

function BCryptGenRandom(Handle: Pointer; Buffer: PByte; Length, Flags: ULONG): LongInt;
  stdcall; external 'bcrypt.dll';

function RandomNonce(Bytes: Integer): string;
var Buffer: array[0..31] of Byte;
begin
  Result := '';
  if (Bytes < 16) or (Bytes > Length(Buffer)) then Exit;
  if BCryptGenRandom(nil, @Buffer[0], Bytes, 2 {BCRYPT_USE_SYSTEM_PREFERRED_RNG}) < 0 then Exit;
  SetLength(Result, Bytes * 2);
  for var I := 0 to Bytes - 1 do
  begin
    var Hex := LowerCase(IntToHex(Buffer[I], 2));
    Result[I * 2 + 1] := Hex[1]; Result[I * 2 + 2] := Hex[2];
  end;
  SecureZeroMemory(@Buffer[0], SizeOf(Buffer));
end;

function IsPrivateRemoteIPv4(const Address: string): Boolean;
var Parts: TArray<string>; Octets: array[0..3] of Integer;
begin
  Result := False;
  if (Length(Address) < 7) or (Length(Address) > 15) then Exit;
  Parts := Address.Split(['.']);
  if Length(Parts) <> 4 then Exit;
  for var I := 0 to 3 do
  begin
    if (Parts[I] = '') or (Length(Parts[I]) > 3) or
       ((Length(Parts[I]) > 1) and (Parts[I][1] = '0')) then Exit;
    for var C in Parts[I] do if not CharInSet(C, ['0'..'9']) then Exit;
    if not TryStrToInt(Parts[I], Octets[I]) or (Octets[I] > 255) then Exit;
  end;
  // Literal RFC1918 addresses only. Successful bind additionally requires a
  // local interface carrying this exact address. No wildcard or DNS resolution.
  Result := (Octets[0] = 10) or ((Octets[0] = 172) and
    (Octets[1] >= 16) and (Octets[1] <= 31)) or
    ((Octets[0] = 192) and (Octets[1] = 168));
end;

function IsRemoteCommandAllowed(const Cmd: string): Boolean;
begin
  Result := (Cmd = 'playpause') or (Cmd = 'prev') or (Cmd = 'stop') or
    (Cmd = 'next') or (Cmd = 'back10') or (Cmd = 'fullscreen') or
    (Cmd = 'fwd10') or (Cmd = 'voldown') or (Cmd = 'mute') or (Cmd = 'volup');
end;

function TokensEqual(const Supplied, Expected: string): Boolean;
var Difference: Cardinal;
begin
  Result := False;
  if (Length(Supplied) <> 64) or (Length(Expected) <> 64) then Exit;
  Difference := 0;
  for var I := 1 to 64 do Difference := Difference or (Ord(Supplied[I]) xor Ord(Expected[I]));
  Result := Difference = 0;
end;

constructor TWebRemoteServer.Create(APort: Word);
begin
  inherited Create;
  FPort := APort;
  FListenSock := INVALID_SOCKET; FClientSock := INVALID_SOCKET;
  FCritSec := TCriticalSection.Create;
  FCachedTitle := 'VLC Modern (Idle)'; FCachedState := 'Stopped'; FCachedVol := 100;
end;

destructor TWebRemoteServer.Destroy;
begin
  Stop;
  FreeAndNil(FCritSec);
  inherited Destroy;
end;

function TWebRemoteServer.GetRunning: Boolean;
begin Result := InterlockedCompareExchange(FRunning, 0, 0) <> 0; end;

procedure TWebRemoteServer.SetPort(Value: Word);
begin
  if Running then raise EInvalidOperation.Create('Stop the remote before changing its port.');
  FPort := Value;
end;

function TWebRemoteServer.GetPairingURL: string;
begin
  Result := '';
  FCritSec.Enter;
  try
    if Running and (FToken <> '') then
      Result := Format('%s://%s:%d/#%s', [Scheme,FBindIPv4, FPort, FToken]);
  finally FCritSec.Leave; end;
end;

procedure TWebRemoteServer.UpdateStatus(const Title, State: string;
  PosMs, DurMs: Int64; Vol: Integer; Muted: Boolean);
begin
  FCritSec.Enter;
  try
    FCachedTitle := Copy(Title, 1, 512);
    // Raw playback URLs can carry provider passwords in path components.
    if Pos('://', FCachedTitle) > 0 then FCachedTitle := 'Network media';
    FCachedState := Copy(State, 1, 40);
    FCachedPosMs := Max(Int64(0), PosMs); FCachedDurMs := Max(Int64(0), DurMs);
    FCachedVol := EnsureRange(Vol, 0, 200); FCachedMuted := Muted;
  finally FCritSec.Leave; end;
end;

function TWebRemoteServer.Start(AOnCommand: TWebRemoteCommandProc): Boolean;
begin
  if not Running then begin FUseTLS:=False;FreeAndNil(FTLSCredentials);end;
  Result := StartBound(AOnCommand, '127.0.0.1');
end;

function TWebRemoteServer.StartLAN(AOnCommand: TWebRemoteCommandProc;
  const BindIPv4: string): Boolean;
begin
  Result := False;
  if not IsPrivateRemoteIPv4(BindIPv4) then
  begin FLastError := 'Choose the exact private IPv4 address of a local network interface.'; Exit; end;
  if not Running then begin FUseTLS:=False;FreeAndNil(FTLSCredentials);end;
  Result := StartBound(AOnCommand, BindIPv4);
end;

function TWebRemoteServer.Scheme:string;
begin if FUseTLS then Result:='https' else Result:='http';end;

function TWebRemoteServer.StartTLS(AOnCommand:TWebRemoteCommandProc;
  const BindIPv4,CertificateThumbprint:string):Boolean;
begin
  Result:=False;
  if Running then begin FLastError:='Stop the current remote session before changing TLS.';Exit;end;
  Stop;
  if (BindIPv4<>'127.0.0.1') and not IsPrivateRemoteIPv4(BindIPv4) then
  begin FLastError:='Choose an exact local private IPv4 address for HTTPS.';Exit;end;
  try
    FTLSCredentials:=TRemoteTLSCredentials.Create(CertificateThumbprint);
    FUseTLS:=True;
    Result:=StartBound(AOnCommand,BindIPv4);
  except
    on E:Exception do begin FLastError:=E.Message;Stop;end;
  end;
end;

function TWebRemoteServer.ReceiveBytes(ClientSock:TSocket;Buffer:Pointer;Count:Integer):Integer;
begin
  if FUseTLS then
  begin if FTLSClient=nil then Exit(-1);Result:=FTLSClient.Receive(Buffer,Count);end
  else Result:=recv(ClientSock,Buffer^,Count,0);
end;

function TWebRemoteServer.SendBytes(ClientSock:TSocket;Buffer:Pointer;Count:Integer):Integer;
begin
  if FUseTLS then
  begin if FTLSClient=nil then Exit(-1);Result:=FTLSClient.Send(Buffer,Count);end
  else Result:=send(ClientSock,Buffer^,Count,0);
end;

function TWebRemoteServer.StartBound(AOnCommand: TWebRemoteCommandProc;
  const Address: string): Boolean;
var WSA: TWSAData; Addr: TSockAddrIn; Opt, AddressLength: Integer; Token: string;
begin
  Result := False; FLastError := '';
  if Running then
  begin
    Result := FBindIPv4 = Address;
    if not Result then FLastError := 'Stop the current remote session before changing its interface.';
    Exit;
  end;
  if (FThread <> nil) or FWSAStarted or (FListenSock <> INVALID_SOCKET) then Stop;
  if not Assigned(AOnCommand) then
  begin FLastError := 'The remote command handler is unavailable.'; Exit; end;
  Token := RandomNonce(32);
  if Token = '' then
  begin FLastError := 'Unable to generate a remote pairing secret.'; Exit; end;
  if WSAStartup($0202, WSA) <> 0 then
  begin FLastError := 'Windows sockets could not initialize.'; Exit; end;
  FWSAStarted := True;
  try
    FListenSock := socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if FListenSock = INVALID_SOCKET then
    begin FLastError := 'Unable to create the remote listener.'; Exit; end;
    Opt := 1;
    if setsockopt(FListenSock, SOL_SOCKET, not Integer(SO_REUSEADDR) {SO_EXCLUSIVEADDRUSE},
      PAnsiChar(@Opt), SizeOf(Opt)) = SOCKET_ERROR then
    begin FLastError := 'Unable to reserve the remote listening address.'; Exit; end;
    ZeroMemory(@Addr, SizeOf(Addr));
    Addr.sin_family := AF_INET;
    var AddressBytes := AnsiString(Address);
    Addr.sin_addr.s_addr := inet_addr(PAnsiChar(AddressBytes));
    Addr.sin_port := htons(FPort);
    if bind(FListenSock, PSockAddr(@Addr)^, SizeOf(Addr)) = SOCKET_ERROR then
    begin FLastError := 'The selected local address or port is unavailable.'; Exit; end;
    // Port 0 is permitted for fixtures/explicit callers; report the real port.
    AddressLength := SizeOf(Addr);
    if getsockname(FListenSock, PSockAddr(@Addr)^, AddressLength) = SOCKET_ERROR then
    begin FLastError := 'Unable to read the selected remote port.'; Exit; end;
    FPort := ntohs(Addr.sin_port);
    if listen(FListenSock, 8) = SOCKET_ERROR then
    begin FLastError := 'The remote listener could not start.'; Exit; end;
    FCritSec.Enter;
    try
      FBindIPv4 := Address; FToken := Token; FOnCommand := AOnCommand;
      Inc(FGeneration);
      FRequestEpoch := 0; FCommandEpoch := 0; FRequests := 0; FCommands := 0;
      FPendingCommands := 0;
    finally FCritSec.Leave; end;
    InterlockedExchange(FRunning, 1);
    FThread := TThread.CreateAnonymousThread(procedure begin ServerLoop; end);
    FThread.FreeOnTerminate := False;
    FThread.Start;
    Result := True;
  finally
    if not Result then Stop;
  end;
end;

procedure TWebRemoteServer.Stop;
begin
  InterlockedExchange(FRunning, 0);
  if FListenSock <> INVALID_SOCKET then
  begin
    shutdown(FListenSock, SD_BOTH);
    closesocket(FListenSock); FListenSock := INVALID_SOCKET;
  end;
  FCritSec.Enter;
  try
    if FClientSock <> INVALID_SOCKET then shutdown(FClientSock, SD_BOTH);
  finally FCritSec.Leave; end;
  if FThread <> nil then
  begin
    FThread.WaitFor;
    TThread.RemoveQueuedEvents(FThread);
    FreeAndNil(FThread);
  end;
  FCritSec.Enter;
  try
    Inc(FGeneration); FToken := ''; FOnCommand := nil; FBindIPv4 := '';
    FPendingCommands := 0;
  finally FCritSec.Leave; end;
  if FWSAStarted then begin WSACleanup; FWSAStarted := False; end;
  FreeAndNil(FTLSCredentials);FUseTLS:=False;
end;

function TWebRemoteServer.AcceptRequestRate: Boolean;
var Tick: UInt64;
begin
  Tick := GetTickCount64;
  if Tick - FRequestEpoch >= 1000 then begin FRequestEpoch := Tick; FRequests := 0; end;
  Result := FRequests < MaximumRequestsPerSecond;
  if Result then Inc(FRequests);
end;

function TWebRemoteServer.QueueCommand(const Cmd: string): Boolean;
var Tick: UInt64; Generation: Cardinal;
begin
  Result := False;
  if not Running or not IsRemoteCommandAllowed(Cmd) then Exit;
  Tick := GetTickCount64;
  if Tick - FCommandEpoch >= 1000 then begin FCommandEpoch := Tick; FCommands := 0; end;
  if FCommands >= MaximumCommandsPerSecond then Exit;
  if InterlockedIncrement(FPendingCommands) > MaximumQueuedCommands then
  begin InterlockedDecrement(FPendingCommands); Exit; end;
  Generation := FGeneration;
  try
    var ExecCmd := Cmd;
    TThread.Queue(FThread, TThreadProcedure(procedure
      begin
        try
          if Running and (Generation = FGeneration) and Assigned(FOnCommand) then FOnCommand(ExecCmd);
        finally InterlockedDecrement(FPendingCommands); end;
      end));
    Inc(FCommands); Result := True;
  except
    InterlockedDecrement(FPendingCommands);
  end;
end;

procedure TWebRemoteServer.ServerLoop;
var ClientSock: TSocket; Timeout, DrainRounds: Integer; DrainBuffer: array[0..2047] of Byte;
begin
  while Running do
  begin
    ClientSock := accept(FListenSock, nil, nil);
    if ClientSock = INVALID_SOCKET then Break;
    FCritSec.Enter;
    try FClientSock := ClientSock; finally FCritSec.Leave; end;
    try
      Timeout := 350;
      if (setsockopt(ClientSock, SOL_SOCKET, SO_RCVTIMEO, PAnsiChar(@Timeout), SizeOf(Timeout)) <> SOCKET_ERROR) and
         (setsockopt(ClientSock, SOL_SOCKET, SO_SNDTIMEO, PAnsiChar(@Timeout), SizeOf(Timeout)) <> SOCKET_ERROR) then
        try
          if Running then
          begin
            if FUseTLS then FTLSClient:=TRemoteTLSConnection.Create(ClientSock,FTLSCredentials);
            HandleClient(ClientSock);
          end;
        except { malformed client cannot terminate the listener } end;
    finally
      FreeAndNil(FTLSClient);
      FCritSec.Enter;
      try FClientSock := INVALID_SOCKET; finally FCritSec.Leave; end;
      // Graceful close: closing with unread request bytes makes Windows send RST,
      // which can discard the already-sent 400/413 response at the client.
      shutdown(ClientSock, SD_SEND);
      Timeout := 50;
      if setsockopt(ClientSock, SOL_SOCKET, SO_RCVTIMEO, PAnsiChar(@Timeout), SizeOf(Timeout)) <> SOCKET_ERROR then
        for DrainRounds := 1 to 4 do
          if recv(ClientSock, DrainBuffer[0], SizeOf(DrainBuffer), 0) <= 0 then Break;
      closesocket(ClientSock);
    end;
  end;
  InterlockedExchange(FRunning, 0);
end;

function JsonEscape(const S: string): string;
begin
  Result := '';
  for var C in S do
    case C of
      '"': Result := Result + '\"';
      '\': Result := Result + '\\';
      #0..#31: Result := Result + '\u' + IntToHex(Ord(C), 4);
    else Result := Result + C;
    end;
end;

function TWebRemoteServer.BuildStatusJson: UTF8String;
var Title, State: string; PosMs, DurMs: Int64; Vol: Integer; Muted: Boolean;
begin
  FCritSec.Enter;
  try
    Title := FCachedTitle; State := FCachedState;
    PosMs := FCachedPosMs; DurMs := FCachedDurMs; Vol := FCachedVol; Muted := FCachedMuted;
  finally FCritSec.Leave; end;
  Result := UTF8Encode(Format(
    '{"title":"%s","state":"%s","position":%d,"duration":%d,"volume":%d,"muted":%s}',
    [JsonEscape(Title), JsonEscape(State), PosMs, DurMs, Vol, LowerCase(BoolToStr(Muted, True))]));
end;

function TWebRemoteServer.BuildHtmlPage(const ScriptNonce: string): UTF8String;
begin
  // This public shell contains no session token, media title, URL or credentials.
  // The owner pairs via a URL fragment (not transmitted in HTTP) or a typed code.
  Result := UTF8Encode(
    '<!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">' +
    '<title>VLC Modern Remote</title><style>' +
    'body{margin:0;font-family:Segoe UI,sans-serif;background:#111827;color:#f3f4f6;display:flex;flex-direction:column;align-items:center;padding:24px;}' +
    '.card{background:#1f2937;border:1px solid #374151;border-radius:16px;padding:20px;max-width:420px;width:100%;box-shadow:0 10px 25px rgba(0,0,0,.4);}' +
    'h1{margin:0 0 6px;font-size:20px;color:#38bdf8;text-align:center;}#title{text-align:center;font-size:14px;color:#d1d5db;margin-bottom:16px;word-break:break-word;}' +
    '.grid{display:grid;grid-template-columns:repeat(3,1fr);gap:10px;}button{background:#374151;color:#fff;border:none;border-radius:10px;padding:14px 8px;font-size:15px;font-weight:600;cursor:pointer;}' +
    'button:active{background:#0284c7}.primary{background:#0284c7;grid-column:span 3}input{box-sizing:border-box;width:100%;margin:8px 0;padding:10px}#pair{margin-bottom:12px}</style></head><body>' +
    '<div class="card"><h1>VLC Modern Remote</h1><a id="companion" href="/client/">Open the phone / TV companion</a><div id="title">Enter the pairing code shown by the player.</div>' +
    '<div id="pair"><input id="code" type="password" maxlength="64" autocomplete="off" aria-label="Pairing code"><button id="pairButton">Pair</button></div>' +
    '<div class="grid"><button class="primary" data-cmd="playpause">Play / Pause</button>' +
    '<button data-cmd="prev">Prev</button><button data-cmd="stop">Stop</button><button data-cmd="next">Next</button>' +
    '<button data-cmd="back10">-10s</button><button data-cmd="fullscreen">Fullscreen</button><button data-cmd="fwd10">+10s</button>' +
    '<button data-cmd="voldown">Vol -</button><button data-cmd="mute">Mute</button><button data-cmd="volup">Vol +</button></div></div>' +
    '<script nonce="' + ScriptNonce + '">' +
    'let token="";const title=document.getElementById("title"),pair=document.getElementById("pair"),code=document.getElementById("code");' +
    'const fragment=location.hash.slice(1);if(/^[a-f0-9]{64}$/i.test(fragment)){token=fragment.toLowerCase();history.replaceState(null,"","/");}' +
    'document.getElementById("companion").addEventListener("click",e=>{e.preventDefault();location.assign("/client/"+(token?"#"+token:""));});' +
    'function request(path,method){return fetch(path,{method:method,cache:"no-store",credentials:"omit",headers:{"X-VLC-Remote":token}}).then(r=>{if(!r.ok)throw Error("Pairing failed or request limited");return r.json();});}' +
    'function refresh(){if(!token)return;request("/api/status","GET").then(d=>{pair.hidden=true;title.textContent=d.title+" ("+d.state+" | Vol "+d.volume+"%)";}).catch(()=>{pair.hidden=false;title.textContent="Pair again using the current code from the player.";});}' +
    'document.getElementById("pairButton").addEventListener("click",()=>{if(/^[a-f0-9]{64}$/i.test(code.value)){token=code.value.toLowerCase();code.value="";refresh();}});' +
    'document.querySelectorAll("[data-cmd]").forEach(b=>b.addEventListener("click",()=>{if(token)request("/api/cmd?c="+b.dataset.cmd,"POST").then(refresh).catch(()=>{title.textContent="Command was not accepted. Try again.";});}));' +
    'refresh();setInterval(refresh,1500);</script></body></html>');
end;

procedure TWebRemoteServer.SendResponse(ClientSock: TSocket;
  const Status, ContentType: string; const Body: UTF8String; const ScriptNonce: string);
var Header: string; Response: UTF8String; Sent, N: Integer; Deadline: UInt64;
begin
  Header := 'HTTP/1.1 ' + Status + #13#10 + 'Content-Type: ' + ContentType + #13#10 +
    'Content-Length: ' + IntToStr(Length(Body)) + #13#10 +
    'Cache-Control: no-store'#13#10'Connection: close'#13#10 +
    'X-Content-Type-Options: nosniff'#13#10'X-Frame-Options: DENY'#13#10 +
    'Referrer-Policy: no-referrer'#13#10'Cross-Origin-Resource-Policy: same-origin'#13#10;
  if ScriptNonce <> '' then
    Header := Header + 'Content-Security-Policy: default-src ''none''; script-src ''self'' ''nonce-' + ScriptNonce +
      '''; style-src ''self'' ''unsafe-inline''; connect-src ''self'' https: http:; img-src ''self'' data:; '+
      'media-src ''self'' https: http: blob:; worker-src ''self'' blob:; manifest-src ''self''; '+
      'base-uri ''none''; form-action ''self''; frame-ancestors ''none'''#13#10;
  Response := UTF8Encode(Header + #13#10) + Body;
  Sent := 0; Deadline := GetTickCount64 + 1000;
  while Running and (Sent < Length(Response)) and (GetTickCount64 <= Deadline) do
  begin
    N := SendBytes(ClientSock, PAnsiChar(Response) + Sent, Length(Response) - Sent);
    if N <= 0 then Exit;
    Inc(Sent, N);
  end;
end;

procedure TWebRemoteServer.HandleClient(ClientSock: TSocket);
var Buffer: array[0..2047] of AnsiChar; N, HeaderEnd, Colon: Integer;
    Raw, Chunk: AnsiString; Request, Path, Method, Host, Token, Origin, FetchSite: string;
    ContentLength: string; Lines, Parts: TArray<string>; Deadline: UInt64;
    HostSeen, TokenSeen, OriginSeen, FetchSeen, LengthSeen: Boolean;
  procedure Deny(const Status: string = '403 Forbidden');
  begin SendResponse(ClientSock, Status, 'application/json; charset=utf-8', '{"ok":false}'); end;
begin
  Raw := ''; Deadline := GetTickCount64 + 1500;
  repeat
    N := ReceiveBytes(ClientSock, @Buffer[0], SizeOf(Buffer));
    if (N <= 0) or not Running then Exit;
    SetString(Chunk, PAnsiChar(@Buffer[0]), N); Raw := Raw + Chunk;
    if (Length(Raw) > MaximumHeaderBytes) or (GetTickCount64 > Deadline) then
    begin Deny('413 Payload Too Large'); Exit; end;
    HeaderEnd := Pos(AnsiString(#13#10#13#10), Raw);
  until HeaderEnd > 0;
  // No bodies or pipelining are required by this fixed command protocol.
  if Length(Raw) <> HeaderEnd + 3 then begin Deny('400 Bad Request'); Exit; end;
  Request := string(Copy(Raw, 1, HeaderEnd - 1));
  Lines := Request.Split([#13#10]);
  if (Length(Lines) < 2) or (Length(Lines) > MaximumHeaderLines) or
     (Length(Lines[0]) > 1024) then begin Deny('400 Bad Request'); Exit; end;
  for var Line in Lines do
    for var C in Line do
      if ((C < #32) and (C <> #9)) or (C > #126) then
      begin Deny('400 Bad Request'); Exit; end;
  Parts := Lines[0].Split([' ']);
  if (Length(Parts) <> 3) or ((Parts[2] <> 'HTTP/1.1') and (Parts[2] <> 'HTTP/1.0')) then
  begin Deny('400 Bad Request'); Exit; end;
  Method := Parts[0]; Path := Parts[1];
  Host := ''; Token := ''; Origin := ''; FetchSite := ''; ContentLength := '';
  HostSeen := False; TokenSeen := False; OriginSeen := False; FetchSeen := False; LengthSeen := False;
  for var I := 1 to High(Lines) do
  begin
    var Line := Lines[I]; Colon := Pos(':', Line);
    if (Colon <= 1) or CharInSet(Line[1], [' ', #9]) then begin Deny('400 Bad Request'); Exit; end;
    var Name := LowerCase(Copy(Line, 1, Colon - 1));
    for var C in Name do
      if not CharInSet(C, ['a'..'z', '0'..'9', '-']) then begin Deny('400 Bad Request'); Exit; end;
    var Value := Trim(Copy(Line, Colon + 1, MaxInt));
    if Name = 'host' then
    begin if HostSeen then begin Deny('400 Bad Request'); Exit; end; HostSeen := True; Host := LowerCase(Value); end
    else if Name = 'x-vlc-remote' then
    begin if TokenSeen then begin Deny('400 Bad Request'); Exit; end; TokenSeen := True; Token := Value; end
    else if Name = 'origin' then
    begin if OriginSeen then begin Deny('400 Bad Request'); Exit; end; OriginSeen := True; Origin := Value; end
    else if Name = 'sec-fetch-site' then
    begin if FetchSeen then begin Deny('400 Bad Request'); Exit; end; FetchSeen := True; FetchSite := Value; end
    else if Name = 'content-length' then
    begin if LengthSeen then begin Deny('400 Bad Request'); Exit; end; LengthSeen := True; ContentLength := Value; end
    else if (Name = 'transfer-encoding') or (Name = 'expect') then begin Deny('400 Bad Request'); Exit; end;
  end;
  if not HostSeen or ((Host <> FBindIPv4 + ':' + IntToStr(FPort)) and
    not ((FBindIPv4 = '127.0.0.1') and (Host = 'localhost:' + IntToStr(FPort)))) then begin Deny; Exit; end;
  if LengthSeen and (ContentLength <> '0') then begin Deny('413 Payload Too Large'); Exit; end;
  if OriginSeen and (Origin <> Scheme+'://' + Host) then begin Deny; Exit; end;
  if not AcceptRequestRate then begin Deny('429 Too Many Requests'); Exit; end;
  if (Method='GET') and ((Path='/client') or StartsStr('/client/',Path)) then
  begin
    var Asset:UTF8String;var AssetType:string;
    if not ReadRemoteClientAsset(Path,Asset,AssetType) then begin Deny('404 Not Found');Exit;end;
    var Nonce:=RandomNonce(16);
    if Nonce='' then begin Deny('503 Service Unavailable');Exit;end;
    SendResponse(ClientSock,'200 OK',AssetType,Asset,Nonce);Exit;
  end;
  if (Method = 'GET') and (Path = '/') then
  begin
    var Nonce := RandomNonce(16);
    if Nonce = '' then begin Deny('503 Service Unavailable'); Exit; end;
    SendResponse(ClientSock, '200 OK', 'text/html; charset=utf-8', BuildHtmlPage(Nonce), Nonce);
    Exit;
  end;
  if FetchSeen and (FetchSite <> 'same-origin') and (FetchSite <> 'none') then begin Deny; Exit; end;
  if not TokenSeen or not TokensEqual(Token, FToken) then begin Deny; Exit; end;
  if (Method = 'GET') and (Path = '/api/status') then
    SendResponse(ClientSock, '200 OK', 'application/json; charset=utf-8', BuildStatusJson)
  else if (Method = 'POST') and StartsStr('/api/cmd?c=', Path) then
  begin
    var Cmd := Copy(Path, Length('/api/cmd?c=') + 1, MaxInt);
    if not IsRemoteCommandAllowed(Cmd) then begin Deny; Exit; end;
    if not QueueCommand(Cmd) then begin Deny('429 Too Many Requests'); Exit; end;
    SendResponse(ClientSock, '200 OK', 'application/json; charset=utf-8', '{"ok":true}');
  end
  else Deny;
end;

end.
