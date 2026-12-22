unit PlatformStreamBridge;

// Loopback bridge for ONE online media file (a YouTube DASH video or audio track).
// LibVLC 3 reads HTTP with a single open-ended "Range: bytes=N-" request, which
// googlevideo throttles to roughly real-time speed (measured 0.7 MB/s against
// 4.8 MB/s for bounded ranges), so start-up and seeking can stall for many
// seconds. VLC reads http://127.0.0.1:<port>/<random token>/media instead and the
// bridge fetches the upstream file in bounded chunks (the way yt-dlp downloads).
//
// - Never blocks the caller: the listener opens instantly; the upstream is first
//   contacted when VLC connects.
// - Serves only its own random path, only GET/HEAD, only Host 127.0.0.1:<port>.
// - Release never waits on the network: worker threads share a ref-counted core,
//   are told to stop, and finish on their own.

interface

uses System.SysUtils;

type
  IPlatformStreamBridge = interface
    ['{5E0C8C55-0B57-4E60-9B0B-3E2D7D1C9A41}']
    function URL: string;
  end;

// True when the URL is a finite googlevideo media file the bridge should carry.
// TikTok media also needs a Cookie header, which LibVLC 3 cannot send.
function PlatformStreamNeedsBridge(const MediaURL, Protocol: string; IsLive: Boolean;
  const Cookie: string = ''): Boolean;
function StartPlatformStreamBridge(const MediaURL, UserAgent, Referrer: string;
  out Bridge: IPlatformStreamBridge; const Cookie: string = ''): Boolean;

implementation

uses Winapi.Windows, Winapi.WinSock2, System.Classes, System.Threading, System.SyncObjs, System.Math,
  System.StrUtils, System.RegularExpressions, System.Net.URLClient, System.Net.HttpClient,
  System.Generics.Collections;

const
  FirstChunk = 512 * 1024;        // fast first bytes after a start or a seek
  NextChunk = 4 * 1024 * 1024;    // then large bounded requests (not throttled)
  MaxTotal = Int64(64) * 1024 * 1024 * 1024;

type
  EBridge = class(Exception);

  IBridgeCore = interface
    ['{A1F2B8E4-7A3C-4C3D-8E1F-2B9C6D7E5F10}']
  end;

  TBridgeCore = class(TInterfacedObject, IBridgeCore)
  public
    Stop: Integer;
    Listen: TSocket;
    Port: Word;
    Token, Source, Agent, Referrer, Cookie: string;
    Guard: TCriticalSection;
    Clients: TList<TSocket>;
    Length_: Int64; // -1 until the first upstream reply
    constructor Create;
    destructor Destroy; override;
    function Stopped: Boolean;
    procedure Fetch(Offset: Int64; Count: Integer; out Data: TBytes);
    procedure Serve(S: TSocket);
    procedure SendAll(S: TSocket; P: PByte; Count: Integer);
  end;

  TBridgeThread = class(TThread)
  private
    FCore: IBridgeCore;
    FObj: TBridgeCore;
    FSocket: TSocket; // INVALID_SOCKET = listener thread
  protected
    procedure Execute; override;
  public
    constructor Create(const Core: TBridgeCore; Socket: TSocket);
  end;

  TBridge = class(TInterfacedObject, IPlatformStreamBridge)
  private
    FCore: TBridgeCore;
    FCoreRef: IBridgeCore;
  public
    constructor Create(Core: TBridgeCore);
    destructor Destroy; override;
    function URL: string;
  end;

  TChunkSink = class(TMemoryStream)
  public
    Core: TBridgeCore;
    Limit: Int64;
    Deadline: UInt64;
    function Write(const Buffer; Count: Longint): Longint; override;
    procedure Receive(const Sender: TObject; ContentLength, ReadCount: Int64; var Abort: Boolean);
  end;

var
  WSAReady: Integer = 0;

function BCryptGenRandom(Handle: Pointer; Buffer: PByte; Length, Flags: ULONG): LongInt;
  stdcall; external 'bcrypt.dll';

var LogGuard: TCriticalSection;
procedure BridgeLog(const Text: string);
// Opt-in (VLCM_PLATFORM_TRACE): events and byte offsets only, never URLs.
begin
  var F := GetEnvironmentVariable('VLCM_PLATFORM_TRACE');
  if F = '' then Exit;
  LogGuard.Enter;
  try
    try
      var L := TStreamWriter.Create(F + '.bridge.log', True, TEncoding.UTF8);
      try L.WriteLine(FormatDateTime('hh:nn:ss.zzz', Now) + ' ' + Text); finally L.Free; end;
    except end;
  finally LogGuard.Leave; end;
end;

function ValidHeader(const Value: string): Boolean;
begin
  Result := (Length(Value) <= 4096) and not Value.Contains(#0) and
    not Value.Contains(#13) and not Value.Contains(#10);
end;

function GoogleVideoHost(const Address: string): Boolean;
begin
  try
    var U := TURI.Create(Address);
    var H := LowerCase(U.Host);
    Result := SameText(U.Scheme, 'https') and (U.UserName = '') and
      ((H = 'googlevideo.com') or EndsText('.googlevideo.com', H));
  except Result := False; end;
end;

function TikTokHost(const Address: string): Boolean;
begin
  Result := False;
  try
    var U := TURI.Create(Address);
    var H := LowerCase(U.Host);
    if not SameText(U.Scheme, 'https') or (U.UserName <> '') then Exit;
    for var D in ['tiktok.com', 'tiktokcdn.com', 'tiktokcdn-us.com', 'tiktokv.com'] do
      if (H = D) or EndsText('.' + D, H) then Exit(True);
  except Result := False; end;
end;

function AllowedHost(const Address: string): Boolean;
begin
  Result := GoogleVideoHost(Address) or TikTokHost(Address);
end;

function PlatformStreamNeedsBridge(const MediaURL, Protocol: string; IsLive: Boolean;
  const Cookie: string): Boolean;
begin
  Result := not IsLive and ((Protocol = '') or SameText(Protocol, 'https') or SameText(Protocol, 'http')) and
    ((GoogleVideoHost(MediaURL) and not ContainsText(MediaURL, '/manifest/')) or
     ((Cookie <> '') and TikTokHost(MediaURL)));
end;

{ TChunkSink }

function TChunkSink.Write(const Buffer; Count: Longint): Longint;
begin
  if Core.Stopped then raise EBridge.Create('stopped');
  if (Count < 0) or (Size > Limit - Count) then raise EBridge.Create('chunk too large');
  Result := inherited Write(Buffer, Count);
end;

procedure TChunkSink.Receive(const Sender: TObject; ContentLength, ReadCount: Int64; var Abort: Boolean);
begin
  // googlevideo now and then stalls one request for 5-18 s while a fresh one is
  // fast: a chunk that misses its deadline is dropped and requested again.
  Abort := Core.Stopped or (ReadCount > Limit) or (GetTickCount64 > Deadline);
end;

{ TBridgeCore }

constructor TBridgeCore.Create;
begin
  inherited Create;
  Listen := INVALID_SOCKET;
  Guard := TCriticalSection.Create;
  Clients := TList<TSocket>.Create;
  Length_ := -1;
end;

destructor TBridgeCore.Destroy;
begin
  if Listen <> INVALID_SOCKET then closesocket(Listen);
  Clients.Free;
  Guard.Free;
  inherited;
end;

function TBridgeCore.Stopped: Boolean;
begin
  Result := TInterlocked.CompareExchange(Stop, 0, 0) <> 0;
end;

procedure TBridgeCore.Fetch(Offset: Int64; Count: Integer; out Data: TBytes);
// One bounded upstream range, validated, with retries and up to 3 redirects.
var Reply: IHTTPResponse;
begin
  Data := nil;
  const Attempts = 6;
  for var Attempt := 0 to Attempts - 1 do
  begin
    if Stopped then raise EBridge.Create('stopped');
    var Began := GetTickCount64;
    var Client := THTTPClient.Create;
    var Sink := TChunkSink.Create;
    try
      Sink.Core := Self; Sink.Limit := Count;
      // healthy chunks arrive at 3-15 MB/s; about 2 MB/s minimum, never under
      // 1.5 s. The last attempt is lenient (slow but working connections).
      Sink.Deadline := GetTickCount64 + UInt64(IfThen(Attempt = Attempts - 1, 30000, 1500 + Count div 2000));
      Client.HandleRedirects := False;
      Client.SecureProtocols := [THTTPSecureProtocol.TLS12, THTTPSecureProtocol.TLS13];
      Client.ConnectionTimeout := 5000;
      Client.ResponseTimeout := IfThen(Attempt = Attempts - 1, 15000, 2500);
      Client.OnReceiveData := Sink.Receive;
      if Agent <> '' then Client.UserAgent := Agent;
      try
        var Address: string;
        Guard.Enter; try Address := Source; finally Guard.Leave; end;
        for var Hop := 0 to 3 do
        begin
          Sink.Size := 0;
          var Headers: TNetHeaders := [TNameValuePair.Create('Accept-Encoding', 'identity'),
            TNameValuePair.Create('Range', 'bytes=' + IntToStr(Offset) + '-' + IntToStr(Offset + Count - 1))];
          if Referrer <> '' then Headers := Headers + [TNameValuePair.Create('Referer', Referrer)];
          if Cookie <> '' then Headers := Headers + [TNameValuePair.Create('Cookie', Cookie)];
          Reply := Client.Get(Address, Sink, Headers);
          if Stopped then raise EBridge.Create('stopped');
          if not MatchText(IntToStr(Reply.StatusCode), ['301', '302', '303', '307', '308']) then Break;
          if Hop = 3 then raise EBridge.Create('too many redirects');
          var Next := Reply.HeaderValue['Location'];
          if not AllowedHost(Next) then raise EBridge.Create('redirect refused');
          Address := Next;
          Guard.Enter; try Source := Next; finally Guard.Leave; end; // later chunks go straight there
        end;
        if Reply.StatusCode <> 206 then raise EBridge.Create('upstream ' + IntToStr(Reply.StatusCode));
        var M := TRegEx.Match(Reply.HeaderValue['Content-Range'], '\Abytes ([0-9]+)-([0-9]+)/([0-9]+)\z');
        var First, Last, Total: Int64;
        if not M.Success or not TryStrToInt64(M.Groups[1].Value, First) or
          not TryStrToInt64(M.Groups[2].Value, Last) or not TryStrToInt64(M.Groups[3].Value, Total) or
          (First <> Offset) or (Last < First) or (Total <= 0) or (Total > MaxTotal) or
          (Sink.Size <> Last - First + 1) then raise EBridge.Create('bad range reply');
        Guard.Enter;
        try
          if Length_ < 0 then Length_ := Total
          else if Length_ <> Total then raise EBridge.Create('source changed');
        finally Guard.Leave; end;
        BridgeLog(Format('%s fetch %d+%d ok %d ms', [Token.Substring(0, 6), Offset, Count, GetTickCount64 - Began]));
        SetLength(Data, Sink.Size);
        if Sink.Size > 0 then Move(Sink.Memory^, Data[0], Sink.Size);
        Exit;
      except
        on E: Exception do
        begin
          BridgeLog(Format('%s fetch %d+%d failed (try %d): %s', [Token.Substring(0, 6), Offset, Count, Attempt, E.Message]));
          if Stopped or (Attempt = Attempts - 1) or E.Message.StartsWith('source changed') then raise;
        end;
      end;
    finally
      Client.OnReceiveData := nil;
      Client.Free; Sink.Free;
    end;
  end;
end;

procedure TBridgeCore.SendAll(S: TSocket; P: PByte; Count: Integer);
// The socket has a short send timeout; a paused player simply stops reading, so
// timeouts are retried until the client goes away or the bridge stops.
begin
  var At := 0;
  while At < Count do
  begin
    if Stopped then raise EBridge.Create('stopped');
    var Sent := send(S, PAnsiChar(NativeUInt(P) + NativeUInt(At))^, Count - At, 0);
    if Sent > 0 then Inc(At, Sent)
    else if (Sent = SOCKET_ERROR) and (WSAGetLastError = WSAETIMEDOUT) then Continue
    else raise EBridge.Create('client closed');
  end;
end;

procedure TBridgeCore.Serve(S: TSocket);
var Buffer: array[0..2047] of AnsiChar; Raw: AnsiString;
begin
  Raw := '';
  var Waited := 0;
  while Pos(#13#10#13#10, string(Raw)) = 0 do
  begin
    if Stopped then Exit;
    var N := recv(S, Buffer, SizeOf(Buffer), 0);
    if N = SOCKET_ERROR then
    begin
      if (WSAGetLastError = WSAETIMEDOUT) and (Waited < 20) then begin Inc(Waited); Continue; end;
      Exit;
    end;
    if N <= 0 then Exit;
    if Length(Raw) > 8192 - N then Exit;
    var Part: AnsiString; SetString(Part, PAnsiChar(@Buffer[0]), N); Raw := Raw + Part;
  end;
  var Lines := string(Raw).Split([#13#10]);
  if Length(Lines) < 2 then Exit;
  var IsHead := Lines[0] = 'HEAD /' + Token + '/media HTTP/1.1';
  if not IsHead and (Lines[0] <> 'GET /' + Token + '/media HTTP/1.1') then Exit;
  var Range := ''; var Host := ''; var RangeSeen := False;
  for var I := 1 to High(Lines) do
  begin
    var L := Lines[I]; if L = '' then Break;
    var Sep := Pos(':', L); if Sep < 2 then Exit;
    var Name := LowerCase(Trim(Copy(L, 1, Sep - 1))); var Value := Trim(Copy(L, Sep + 1, MaxInt));
    if Name = 'host' then Host := Value
    else if Name = 'range' then begin Range := Value; RangeSeen := True; end;
  end;
  if Host <> '127.0.0.1:' + IntToStr(Port) then Exit;
  var First: Int64 := 0; var Last: Int64 := -1;
  BridgeLog(Format('%s request %s', [Token.Substring(0, 6), IfThen(RangeSeen, Range, 'no range')]));
  if RangeSeen then
  begin
    var M := TRegEx.Match(Range, '\Abytes=([0-9]+)-([0-9]*)\z');
    if not M.Success or not TryStrToInt64(M.Groups[1].Value, First) then Exit;
    if (M.Groups[2].Value <> '') and not TryStrToInt64(M.Groups[2].Value, Last) then Exit;
  end;
  // The first chunk also tells the total length.
  var Total: Int64;
  Guard.Enter; try Total := Length_; finally Guard.Leave; end;
  if (Total >= 0) and (First >= Total) then
  begin
    var H := 'HTTP/1.1 416 Range Not Satisfiable'#13#10'Content-Range: bytes */' + IntToStr(Total) +
      #13#10'Content-Length: 0'#13#10'Connection: close'#13#10#13#10;
    var U := UTF8String(H); SendAll(S, PByte(PAnsiChar(U)), Length(U)); Exit;
  end;
  var Data: TBytes;
  var Want := FirstChunk;
  if (Last >= First) and (Last - First + 1 < Want) then Want := Integer(Last - First + 1);
  try
    Fetch(First, Want, Data);
  except
    if not Stopped then
    begin
      var H := 'HTTP/1.1 502 Bad Gateway'#13#10'Content-Length: 0'#13#10'Connection: close'#13#10#13#10;
      var U := UTF8String(H); try SendAll(S, PByte(PAnsiChar(U)), Length(U)); except end;
    end;
    Exit;
  end;
  Guard.Enter; try Total := Length_; finally Guard.Leave; end;
  if (Last < 0) or (Last >= Total) then Last := Total - 1;
  var Header := 'HTTP/1.1 ';
  if RangeSeen then Header := Header + '206 Partial Content' else Header := Header + '200 OK';
  Header := Header + #13#10'Content-Type: application/octet-stream'#13#10'Accept-Ranges: bytes'#13#10 +
    'Content-Length: ' + IntToStr(Last - First + 1) + #13#10;
  if RangeSeen then Header := Header + 'Content-Range: bytes ' + IntToStr(First) + '-' + IntToStr(Last) + '/' + IntToStr(Total) + #13#10;
  Header := Header + 'Connection: close'#13#10'Cache-Control: no-store'#13#10#13#10;
  var U := UTF8String(Header); SendAll(S, PByte(PAnsiChar(U)), Length(U));
  if IsHead then Exit;
  // Read ahead: the next chunk downloads while the current one is sent.
  var Pos_ := First;
  var Ahead: IFuture<TBytes> := nil;
  try
    while True do
    begin
      var N := Min(Int64(Length(Data)), Last - Pos_ + 1);
      var NextPos := Pos_ + N;
      if NextPos <= Last then
      begin
        var At := NextPos; var Cnt := Integer(Min(Int64(NextChunk), Last - NextPos + 1));
        Ahead := TTask.Future<TBytes>(function: TBytes begin Fetch(At, Cnt, Result); end);
      end
      else Ahead := nil;
      if N > 0 then SendAll(S, @Data[0], Integer(N));
      Pos_ := NextPos;
      if Ahead = nil then Break;
      try Data := Ahead.Value; except on E: EAggregateException do raise EBridge.Create(E.InnerExceptions[0].Message); end;
      Ahead := nil;
      if Length(Data) = 0 then Break;
    end;
  finally
    if Ahead <> nil then try Ahead.Wait; except end; // Fetch honours Stopped
  end;
end;

{ TBridgeThread }

constructor TBridgeThread.Create(const Core: TBridgeCore; Socket: TSocket);
begin
  FObj := Core; FCore := Core; FSocket := Socket;
  FreeOnTerminate := True;
  inherited Create(False);
end;

procedure TBridgeThread.Execute;
begin
  try
    if FSocket = INVALID_SOCKET then
    begin
      // listener: one worker thread per VLC connection (VLC reconnects on seek)
      while not FObj.Stopped do
      begin
        var C := accept(FObj.Listen, nil, nil);
        if C = INVALID_SOCKET then begin BridgeLog(FObj.Token.Substring(0, 6) + ' listener ended ' + IntToStr(WSAGetLastError)); Break; end;
        if FObj.Stopped then begin closesocket(C); Break; end;
        TBridgeThread.Create(FObj, C);
      end;
    end
    else
    begin
      var T: Integer := 500;
      setsockopt(FSocket, SOL_SOCKET, SO_RCVTIMEO, PAnsiChar(@T), SizeOf(T));
      setsockopt(FSocket, SOL_SOCKET, SO_SNDTIMEO, PAnsiChar(@T), SizeOf(T));
      FObj.Guard.Enter; try FObj.Clients.Add(FSocket); finally FObj.Guard.Leave; end;
      try
        try FObj.Serve(FSocket); except on E: Exception do BridgeLog(FObj.Token.Substring(0, 6) + ' connection ended: ' + E.Message); end;
      finally
        FObj.Guard.Enter; try FObj.Clients.Remove(FSocket); finally FObj.Guard.Leave; end;
        shutdown(FSocket, SD_BOTH); closesocket(FSocket);
      end;
    end;
  finally
    FCore := nil; // last reference may free the core here
  end;
end;

{ TBridge }

constructor TBridge.Create(Core: TBridgeCore);
begin
  inherited Create;
  FCore := Core; FCoreRef := Core;
end;

destructor TBridge.Destroy;
begin
  // Signal and unblock; never wait on the network.
  BridgeLog(FCore.Token.Substring(0, 6) + ' released');
  TInterlocked.Exchange(FCore.Stop, 1);
  FCore.Guard.Enter;
  try
    if FCore.Listen <> INVALID_SOCKET then
    begin
      shutdown(FCore.Listen, SD_BOTH); closesocket(FCore.Listen); FCore.Listen := INVALID_SOCKET;
    end;
    for var C in FCore.Clients do shutdown(C, SD_BOTH);
  finally FCore.Guard.Leave; end;
  FCoreRef := nil;
  inherited;
end;

function TBridge.URL: string;
begin
  Result := 'http://127.0.0.1:' + IntToStr(FCore.Port) + '/' + FCore.Token + '/media';
end;

function StartPlatformStreamBridge(const MediaURL, UserAgent, Referrer: string;
  out Bridge: IPlatformStreamBridge; const Cookie: string): Boolean;
begin
  Result := False; Bridge := nil;
  if not AllowedHost(MediaURL) or not ValidHeader(UserAgent) or not ValidHeader(Referrer) or
    not ValidHeader(Cookie) or ((Cookie <> '') and not TikTokHost(MediaURL)) then Exit;
  if TInterlocked.CompareExchange(WSAReady, 1, 0) = 0 then
  begin
    var WSA: TWSAData;
    if WSAStartup($0202, WSA) <> 0 then begin TInterlocked.Exchange(WSAReady, 0); Exit; end;
  end;
  var Core := TBridgeCore.Create;
  var Keep: IBridgeCore := Core; // freed on any failure below
  Core.Source := MediaURL; Core.Agent := UserAgent; Core.Referrer := Referrer; Core.Cookie := Cookie;
  var Nonce: array[0..15] of Byte;
  if BCryptGenRandom(nil, @Nonce[0], SizeOf(Nonce), 2) < 0 then Exit;
  for var B in Nonce do Core.Token := Core.Token + LowerCase(IntToHex(B, 2));
  Core.Listen := socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if Core.Listen = INVALID_SOCKET then Exit;
  var Opt: Integer := 1;
  setsockopt(Core.Listen, SOL_SOCKET, not Integer(SO_REUSEADDR), PAnsiChar(@Opt), SizeOf(Opt)); // exclusive
  var A: TSockAddrIn; ZeroMemory(@A, SizeOf(A));
  A.sin_family := AF_INET; A.sin_addr.s_addr := inet_addr('127.0.0.1'); A.sin_port := 0;
  if bind(Core.Listen, PSockAddr(@A)^, SizeOf(A)) <> 0 then Exit;
  var L: Integer := SizeOf(A);
  if getsockname(Core.Listen, PSockAddr(@A)^, L) <> 0 then Exit;
  Core.Port := ntohs(A.sin_port);
  if listen(Core.Listen, 8) <> 0 then Exit;
  Bridge := TBridge.Create(Core);
  TBridgeThread.Create(Core, INVALID_SOCKET);
  BridgeLog(Core.Token.Substring(0, 6) + ' started');
  Result := True;
end;

initialization
  LogGuard := TCriticalSection.Create;
finalization
  LogGuard.Free;
end.
