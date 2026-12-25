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
//
// Films of a TV portal use the same listener in another way (StartFilmBridge).
// Such servers answer the link of a film with a redirect to an address that
// works ONCE. LibVLC keeps that address and asks it again for every seek, gets
// an error, and stands still. Here every request starts from the link itself,
// one connection at a time, and a dropped connection goes on at the same byte.
//
// Channels (StartLiveBridge): a server that keeps ending the connection is asked
// again before the player runs dry, and the repeated part is left out.

interface

uses System.SysUtils;

type
  // Asks the provider for a new link of the same channel; runs in a worker thread.
  TBridgeNewLink = reference to function(const Cancel: TFunc<Boolean>): string;

  IPlatformStreamBridge = interface
    ['{5E0C8C55-0B57-4E60-9B0B-3E2D7D1C9A41}']
    function URL: string;
    // The link of a film no longer answers (it ran out): a new one is needed.
    function LinkFailed: Boolean;
    // How often the server ended a film's connection before its time.
    function Drops: Integer;
  end;

// True when the URL is a finite googlevideo media file the bridge should carry.
// TikTok media also needs a Cookie header, which LibVLC 3 cannot send.
function PlatformStreamNeedsBridge(const MediaURL, Protocol: string; IsLive: Boolean;
  const Cookie: string = ''): Boolean;
function StartPlatformStreamBridge(const MediaURL, UserAgent, Referrer: string;
  out Bridge: IPlatformStreamBridge; const Cookie: string = ''): Boolean;
// The caller decides that the address is a film: a finite HTTP file.
function StartFilmBridge(const MediaURL, UserAgent, Referrer: string; out Bridge: IPlatformStreamBridge): Boolean;
// The caller decides that the address is a channel. NewLink may be nil: the same address is asked again.
function StartLiveBridge(const MediaURL, UserAgent, Referrer: string; const NewLink: TBridgeNewLink;
  out Bridge: IPlatformStreamBridge): Boolean;

implementation

uses Winapi.Windows, Winapi.WinHTTP, Winapi.WinSock2, System.Classes, System.Threading, System.SyncObjs, System.Math,
  System.StrUtils, System.RegularExpressions, System.Net.URLClient, System.Net.HttpClient,
  System.Generics.Collections;

const
  FirstChunk = 512 * 1024;        // fast first bytes after a start or a seek
  NextChunk = 4 * 1024 * 1024;    // then large bounded requests (not throttled)
  HeadRoom = 1024 * 1024;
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
    Film, Live: Boolean;
    NewLink: TBridgeNewLink;
    Session, Active: HINTERNET; // the one connection a film may use
    HeadKind: string;
    Head: TBytes; // the beginning of a film: the player comes back to it while opening
    Failed, Cut: Integer;
    ActiveTurn: Integer; // whose connection it is
    Turn: Integer; // the newest request; an older one gives up its connection
    constructor Create;
    destructor Destroy; override;
    function Stopped: Boolean;
    procedure Fetch(Offset: Int64; Count: Integer; out Data: TBytes);
    procedure Serve(S: TSocket);
    procedure SendAll(S: TSocket; P: PByte; Count: Integer);
    procedure SendText(S: TSocket; const Text: string);
    procedure CloseActive(Mine: HINTERNET = nil; MyTurn: Integer = 0; OnlyTurn: Integer = 0);
    function OpenFilm(Position: Int64; MyTurn: Integer; out Request, Connection: HINTERNET;
      out Status: Integer; out Total: Int64; out Kind: string): Boolean;
    procedure ServeLive(S: TSocket; IsHead: Boolean);
    procedure ServeFilm(S: TSocket; First, Last: Int64; RangeSeen, IsHead: Boolean);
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
    function LinkFailed: Boolean;
    function Drops: Integer;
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
  CloseActive;
  if Session <> nil then WinHttpCloseHandle(Session);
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
// A player that has enough, or is paused, takes nothing for a while. A send that
// runs into its timeout may have handed over a part without saying how much:
// sending again repeated that part and broke the picture. So nothing waits inside
// send: it takes what fits now, and the waiting is done before it.
begin
  var NoWait: u_long := 1;
  if ioctlsocket(S, FIONBIO, NoWait) <> 0 then raise EBridge.Create('client closed');
  var At := 0;
  while At < Count do
  begin
    if Stopped then raise EBridge.Create('stopped');
    var Sent := send(S, PAnsiChar(NativeUInt(P) + NativeUInt(At))^, Count - At, 0);
    if Sent > 0 then begin Inc(At, Sent); Continue; end;
    if (Sent <> SOCKET_ERROR) or (WSAGetLastError <> WSAEWOULDBLOCK) then raise EBridge.Create('client closed');
    var Room: TFDSet; FD_ZERO(Room); _FD_SET(S, Room);
    var Wait: TTimeVal; Wait.tv_sec := 0; Wait.tv_usec := 250000;
    if select(0, nil, @Room, nil, @Wait) = SOCKET_ERROR then raise EBridge.Create('client closed');
  end;
end;

procedure TBridgeCore.SendText(S: TSocket; const Text: string);
begin
  var U := UTF8String(Text);
  SendAll(S, PByte(PAnsiChar(U)), Length(U));
end;

// Whoever takes the handle out of Active closes it, so it is closed once.
// Closing it also ends a read that waits in another thread.
// Windows gives the number of a closed handle to the next one: an old request
// that ends late must not close the new one, so the turn is compared too.
procedure TBridgeCore.CloseActive(Mine: HINTERNET; MyTurn, OnlyTurn: Integer);
begin
  var Handle: HINTERNET := nil;
  Guard.Enter;
  try
    if ((Mine = nil) and ((OnlyTurn = 0) or (ActiveTurn = OnlyTurn))) or ((Mine <> nil) and (Active = Mine) and (ActiveTurn = MyTurn)) then begin Handle := Active; Active := nil; end;
  finally Guard.Leave; end;
  if Handle <> nil then WinHttpCloseHandle(Handle);
end;

function HeaderText(Request: HINTERNET; What: DWORD): string;
begin
  Result := '';
  var Size: DWORD := 0;
  WinHttpQueryHeaders(Request, What, nil, nil, Size, nil);
  if (GetLastError <> ERROR_INSUFFICIENT_BUFFER) or (Size > 65536) then Exit;
  SetLength(Result, Size div SizeOf(Char));
  if WinHttpQueryHeaders(Request, What, nil, PChar(Result), Size, nil) then SetLength(Result, Size div SizeOf(Char))
  else Result := '';
end;

// Asks for everything from Position on, always beginning at the link itself.
function TBridgeCore.OpenFilm(Position: Int64; MyTurn: Integer; out Request, Connection: HINTERNET;
  out Status: Integer; out Total: Int64; out Kind: string): Boolean;
begin
  Result := False;
  Request := nil; Connection := nil; Status := 0; Total := -1; Kind := '';
  var Address := Source;
  for var Hop := 0 to 5 do
  begin
    var Parts: TURLComponents;
    FillChar(Parts, SizeOf(Parts), 0);
    Parts.dwStructSize := SizeOf(Parts);
    Parts.dwHostNameLength := DWORD(-1); Parts.dwUrlPathLength := DWORD(-1); Parts.dwExtraInfoLength := DWORD(-1);
    if not WinHttpCrackUrl(PChar(Address), Length(Address), 0, Parts) then Exit;
    var Host: string; SetString(Host, Parts.lpszHostName, Parts.dwHostNameLength);
    var Path: string; SetString(Path, Parts.lpszUrlPath, Parts.dwUrlPathLength + Parts.dwExtraInfoLength);
    if Pos('#', Path) > 0 then SetLength(Path, Pos('#', Path) - 1);
    if not Path.StartsWith('/') then Path := '/' + Path;
    var Secure := StartsText('https:', Address);
    Connection := WinHttpConnect(Session, PChar(Host), Parts.nPort, 0);
    if Connection = nil then Exit;
    Request := WinHttpOpenRequest(Connection, 'GET', PChar(Path), nil, nil, nil,
      WINHTTP_FLAG_ESCAPE_DISABLE or IfThen(Secure, Integer(WINHTTP_FLAG_SECURE), 0));
    if Request = nil then begin WinHttpCloseHandle(Connection); Connection := nil; Exit; end;
    Guard.Enter;
    try
      if Stopped or (Turn <> MyTurn) then
      begin
        WinHttpCloseHandle(Request); WinHttpCloseHandle(Connection);
        Request := nil; Connection := nil;
        Exit;
      end;
      Active := Request;
      ActiveTurn := MyTurn;
    finally Guard.Leave; end;
    var Off: DWORD := WINHTTP_DISABLE_REDIRECTS;
    WinHttpSetOption(Request, WINHTTP_OPTION_DISABLE_FEATURE, @Off, SizeOf(Off));
    var Headers := 'Accept: */*'#13#10'Range: bytes=' + IntToStr(Position) + '-'#13#10;
    if Referrer <> '' then Headers := Headers + 'Referer: ' + Referrer + #13#10;
    var Next := '';
    if WinHttpSendRequest(Request, PChar(Headers), Length(Headers), nil, 0, 0, 0) and
      WinHttpReceiveResponse(Request, nil) then
    begin
      Status := StrToIntDef(HeaderText(Request, WINHTTP_QUERY_STATUS_CODE), 0);
      if MatchText(IntToStr(Status), ['301', '302', '303', '307', '308']) then
        Next := HeaderText(Request, WINHTTP_QUERY_LOCATION)
      else
      begin
        Kind := HeaderText(Request, WINHTTP_QUERY_CONTENT_TYPE);
        var Size := StrToInt64Def(HeaderText(Request, WINHTTP_QUERY_CONTENT_LENGTH), -1);
        if Status = 206 then
        begin
          var M := TRegEx.Match(HeaderText(Request, WINHTTP_QUERY_CONTENT_RANGE), '\Abytes ([0-9]+)-[0-9]+/([0-9]+)\z');
          Result := M.Success and (StrToInt64Def(M.Groups[1].Value, -1) = Position);
          if Result then Total := StrToInt64Def(M.Groups[2].Value, -1)
          else Result := Live;
        end
        else if Status = 200 then
        begin
          // No ranges here: only the beginning can be served.
          Total := Size;
          Result := Position = 0;
        end;
        if Result then Exit;
      end;
    end;
    CloseActive(Request, MyTurn);
    WinHttpCloseHandle(Connection);
    Request := nil; Connection := nil;
    if Next = '' then Exit;
    if Next.StartsWith('//') then Next := Copy(Address, 1, Pos(':', Address)) + Next
    else if Next.StartsWith('/') then Next := Copy(Address, 1, PosEx('/', Address + '/', Pos('://', Address) + 3) - 1) + Next;
    if not StartsText('http://', Next) and not StartsText('https://', Next) then Exit;
    Address := Next;
  end;
end;

procedure TBridgeCore.ServeFilm(S: TSocket; First, Last: Int64; RangeSeen, IsHead: Boolean);

  function ClientGone: Boolean;
  begin
    var Ready: TFDSet; FD_ZERO(Ready); _FD_SET(S, Ready);
    var Now_: TTimeVal; Now_.tv_sec := 0; Now_.tv_usec := 0;
    if select(0, @Ready, nil, nil, @Now_) <= 0 then Exit(False);
    var One: AnsiChar;
    Result := recv(S, One, 1, MSG_PEEK) <= 0;
  end;

var
  Request, Connection: HINTERNET;
  Status: Integer; Total: Int64; Kind: string;
begin
  var MyTurn := TInterlocked.Increment(Turn);
  CloseActive;
  var Position := First;
  var Answered := False;
  var Fails := 0;
  var Buffer: TBytes; SetLength(Buffer, 128 * 1024);
  // What is known already goes out at once; the server is asked for the rest.
  if RangeSeen and not IsHead then
  begin
    var Known: TBytes := nil;
    Guard.Enter;
    try
      if (Length_ > 0) and (First < Length(Head)) then
      begin
        Known := Copy(Head, Integer(First), MaxInt);
        Total := Length_;
      end;
    finally Guard.Leave; end;
    if Known <> nil then
    begin
      if (Last < 0) or (Last >= Total) then Last := Total - 1;
      SendText(S, 'HTTP/1.1 206 Partial Content'#13#10'Accept-Ranges: bytes'#13#10'Content-Range: bytes ' +
        IntToStr(First) + '-' + IntToStr(Last) + '/' + IntToStr(Total) + #13#10'Content-Length: ' +
        IntToStr(Last - First + 1) + IfThen(HeadKind <> '', #13#10'Content-Type: ' + HeadKind) +
        #13#10'Connection: close'#13#10'Cache-Control: no-store'#13#10#13#10);
      Answered := True;
      var Count := Integer(Min(Int64(Length(Known)), Last - First + 1));
      SendAll(S, @Known[0], Count);
      Inc(Position, Count);
      if Position > Last then Exit;
    end;
  end;
  while not Stopped and (Turn = MyTurn) and not ClientGone do
  begin
    var Began := GetTickCount64;
    var Opened := OpenFilm(Position, MyTurn, Request, Connection, Status, Total, Kind);
    BridgeLog(Format('%s film %d status %d in %d ms', [Token.Substring(0, 6), Position, Status, GetTickCount64 - Began]));
    if Stopped or (Turn <> MyTurn) then
    begin
      if Opened then begin CloseActive(Request, MyTurn); WinHttpCloseHandle(Connection); end;
      Exit;
    end;
    if Opened then
    try
      // A playlist names its parts relative to its own address: not for here.
      if not Answered and ContainsText(Kind, 'mpegurl') then
      begin
        SendText(S, 'HTTP/1.1 302 Found'#13#10'Location: ' + Source + #13#10'Content-Length: 0'#13#10'Connection: close'#13#10#13#10);
        Exit;
      end;
      Guard.Enter;
      try
        if Length_ < 0 then Length_ := Total
        else if (Total >= 0) and (Length_ <> Total) then Exit; // another file
      finally Guard.Leave; end;
      if not Answered then
      begin
        if (Total >= 0) and ((Last < 0) or (Last >= Total)) then Last := Total - 1;
        var Header := 'HTTP/1.1 200 OK';
        if RangeSeen and (Status = 206) then
          Header := 'HTTP/1.1 206 Partial Content'#13#10'Content-Range: bytes ' + IntToStr(First) + '-' +
            IntToStr(Last) + '/' + IntToStr(Total);
        if (Kind <> '') and ValidHeader(Kind) then Header := Header + #13#10'Content-Type: ' + Kind;
        if Status = 206 then Header := Header + #13#10'Accept-Ranges: bytes';
        if Total >= 0 then Header := Header + #13#10'Content-Length: ' + IntToStr(Last - First + 1);
        SendText(S, Header + #13#10'Connection: close'#13#10'Cache-Control: no-store'#13#10#13#10);
        Answered := True;
        if IsHead then Exit;
      end;
      var From := Position;
      while (Last < 0) or (Position <= Last) do
      begin
        var Got: DWORD := 0;
        if not WinHttpReadData(Request, Buffer[0], Length(Buffer), @Got) or (Got = 0) then Break;
        if (Last >= 0) and (Got > Last - Position + 1) then Got := Last - Position + 1;
        if Status = 206 then
        begin
          Guard.Enter;
          try
            if (Position = Length(Head)) and (Position < HeadRoom) then
            begin
              SetLength(Head, Position + Got);
              Move(Buffer[0], Head[Position], Got);
              if ValidHeader(Kind) then HeadKind := Kind;
            end;
          finally Guard.Leave; end;
        end;
        SendAll(S, @Buffer[0], Got);
        Inc(Position, Got);
      end;
      // Without a length the end is wherever the server ends.
      if (Last < 0) or (Position > Last) then Exit;
      if Position - From > 512 * 1024 then Fails := 0;
    finally
      CloseActive(Request, MyTurn);
      WinHttpCloseHandle(Connection);
    end;
    Inc(Fails);
    TInterlocked.Increment(Cut);
    if not Answered and (Fails >= 4) then
    begin
      // The player asks by itself then, and reports what it gets.
      if First = 0 then
        SendText(S, 'HTTP/1.1 302 Found'#13#10'Location: ' + Source + #13#10'Content-Length: 0'#13#10'Connection: close'#13#10#13#10)
      else
      begin
        TInterlocked.Exchange(Failed, 1);
        SendText(S, 'HTTP/1.1 502 Bad Gateway'#13#10'Content-Length: 0'#13#10'Connection: close'#13#10#13#10);
      end;
      Exit;
    end;
    if Fails >= 8 then begin TInterlocked.Exchange(Failed, 1); Exit; end;
    // The server may still count the connection just closed.
    var Until_ := GetTickCount64 + UInt64(Min(3000, 150 shl Fails));
    while not Stopped and (Turn = MyTurn) and (GetTickCount64 < Until_) and not ClientGone do Sleep(30);
  end;
end;

type
  // What the reader has fetched and the player has not taken yet.
  TLiveFeed = class
  public
    Guard: TCriticalSection;
    Parts: TQueue<TBytes>;
    Waiting: Int64;
    Done, Broken: Boolean;
    constructor Create;
    destructor Destroy; override;
    procedure Put(const Data: TBytes);
    function Take(out Data: TBytes): Boolean;
    function Size: Int64;
    function IsBroken: Boolean;
    procedure Finish(Failed: Boolean);
  end;

  // Joins the connections of one channel: a server that hangs up sends the last
  // seconds again on the next connection; what was already sent is left out.
  TLiveJoiner = class
  private
    FCarry: TBytes;
    FPID: Integer;             // the stream that carries the clock
    FLast, FOpenClock: Int64;
    FOther: Integer; // clock values of this connection that came with other content than before
    FSameStart: Boolean;
    FSent: TDictionary<Int64, Cardinal>; // clock values already passed on, and what their packets held
    FAfter, FSkip: Integer;    // packets since the last clock value
    FJoining, FTrimming, FSynced, FOpenSeen: Boolean;
    FJoinBytes: Int64;
    FContent: Int64; FBase: UInt64;
  public
    Plain: Boolean;            // not a transport stream: passed on untouched
    constructor Create;
    destructor Destroy; override;
    procedure NewConnection;
    function Feed(const Data: TBytes; Count: Integer): TBytes;
    function LeadMS: Int64;    // how far the received content is ahead of the clock on the wall
  end;

const
  ClockWrap = Int64(1) shl 33;
  ClockSecond = 90000;
  LiveRoom = 32 * 1024 * 1024;

constructor TLiveFeed.Create;
begin inherited; Guard := TCriticalSection.Create; Parts := TQueue<TBytes>.Create; end;

destructor TLiveFeed.Destroy;
begin Parts.Free; Guard.Free; inherited; end;

procedure TLiveFeed.Put(const Data: TBytes);
begin
  if Data = nil then Exit;
  Guard.Enter; try Parts.Enqueue(Data); Inc(Waiting, Length(Data)); finally Guard.Leave; end;
end;

function TLiveFeed.Take(out Data: TBytes): Boolean;
begin
  Data := nil;
  Guard.Enter;
  try
    Result := not Broken and ((Parts.Count > 0) or not Done);
    if Result and (Parts.Count > 0) then begin Data := Parts.Dequeue; Dec(Waiting, Length(Data)); end;
  finally Guard.Leave; end;
end;

function TLiveFeed.Size: Int64;
begin Guard.Enter; try Result := Waiting; finally Guard.Leave; end; end;

function TLiveFeed.IsBroken: Boolean;
begin Guard.Enter; try Result := Broken; finally Guard.Leave; end; end;

procedure TLiveFeed.Finish(Failed: Boolean);
begin Guard.Enter; try Done := True; if Failed then Broken := True; finally Guard.Leave; end; end;

constructor TLiveJoiner.Create;
begin inherited; FPID := -1; FLast := -1; FSent := TDictionary<Int64, Cardinal>.Create; end;

destructor TLiveJoiner.Destroy;
begin FSent.Free; inherited; end;

procedure TLiveJoiner.NewConnection;
begin
  FCarry := nil; FSynced := False; FTrimming := False; FOpenSeen := False; FSkip := 0; FJoinBytes := 0; FOther := 0;
  FJoining := FLast >= 0;
end;

function TLiveJoiner.LeadMS: Int64;
begin
  if FBase = 0 then Exit(0);
  Result := FContent div 90 - Int64(GetTickCount64 - FBase);
end;

function TLiveJoiner.Feed(const Data: TBytes; Count: Integer): TBytes;

  // A minus B on a clock that starts over every 26 hours.
  function Ahead(A, B: Int64): Int64;
  begin
    Result := (A - B) and (ClockWrap - 1);
    if Result >= ClockWrap div 2 then Dec(Result, ClockWrap);
  end;

  // The content of a packet without its running number.
  function Mark(Position: Integer): Cardinal;
  begin
    Result := 2166136261;
    for var I := Position + 4 to Position + 187 do Result := Cardinal((UInt64(Result xor FCarry[I]) * 16777619) and $FFFFFFFF);
  end;

begin
  Result := nil;
  if Count <= 0 then Exit;
  if Plain then Exit(Copy(Data, 0, Count));
  var Old := Length(FCarry);
  SetLength(FCarry, Old + Count);
  Move(Data[0], FCarry[Old], Count);
  var At := 0; var Size := Length(FCarry); var Used := 0;
  SetLength(Result, Size);
  while True do
  begin
    if not FSynced then
    begin
      while (At + 376 < Size) and not ((FCarry[At] = $47) and (FCarry[At + 188] = $47) and (FCarry[At + 376] = $47)) do Inc(At);
      if At + 376 >= Size then
      begin
        if (FLast < 0) and (Used = 0) and (Size > 8192) then
        begin Plain := True; Result := FCarry; FCarry := nil; Exit; end;
        Break;
      end;
      FSynced := True;
    end;
    if At + 188 > Size then Break;
    if FCarry[At] <> $47 then begin FSynced := False; Continue; end;
    var Clock: Int64 := -1;
    if (FCarry[At + 3] and $20 <> 0) and (FCarry[At + 4] >= 7) and (FCarry[At + 5] and $10 <> 0) then
    begin
      var PID := ((FCarry[At + 1] and $1F) shl 8) or FCarry[At + 2];
      if FPID < 0 then FPID := PID;
      if PID = FPID then
        Clock := (Int64(FCarry[At + 6]) shl 25) or (Int64(FCarry[At + 7]) shl 17) or (Int64(FCarry[At + 8]) shl 9) or
          (Int64(FCarry[At + 9]) shl 1) or (FCarry[At + 10] shr 7);
    end;
    if (Clock >= 0) and not FOpenSeen then
    begin
      FOpenSeen := True;
      FSameStart := FJoining and (Abs(Ahead(Clock, FOpenClock)) < ClockSecond);
      FOpenClock := Clock;
      if FJoining then
      begin
        var Behind := Ahead(FLast, Clock);
        FTrimming := (Behind >= 0) and (Behind <= 120 * ClockSecond);
        FJoining := FTrimming;
      end;
    end;
    var Pass := not FJoining;
    if FJoining then
    begin
      Inc(FJoinBytes, 188);
      if FTrimming and (Clock >= 0) and (Ahead(Clock, FLast) >= 0) then
      begin
        FJoining := False;
        if Clock = FLast then FSkip := FAfter // this one and those after it are sent already
        else Pass := True;
      end
      else if FTrimming and (Clock >= 0) and FSameStart then
      begin
        // A server that counts from the start again on every connection only
        // looks as if it repeated itself: the same start, but other content.
        var Before: Cardinal;
        if FSent.TryGetValue(Clock, Before) and (Before = Mark(At)) then Dec(FOther) else Inc(FOther);
        if FOther >= 3 then begin FJoining := False; Pass := True; end;
      end
      else if not FOpenSeen and (FJoinBytes > 4 * 1024 * 1024) then
      begin FJoining := False; FPID := -1; Pass := True; end;
    end
    else if FSkip > 0 then begin Dec(FSkip); Pass := False; end;
    if Pass then
    begin
      Move(FCarry[At], Result[Used], 188); Inc(Used, 188);
      Inc(FAfter);
      if Clock >= 0 then
      begin
        if FBase = 0 then FBase := GetTickCount64;
        if FLast >= 0 then
        begin
          var Step := Ahead(Clock, FLast);
          if (Step > 0) and (Step < 10 * ClockSecond) then Inc(FContent, Step);
        end;
        FLast := Clock; FAfter := 0;
        if FSent.Count > 6000 then
          for var Old_ in FSent.Keys.ToArray do
            if Ahead(Clock, Old_) > 130 * ClockSecond then FSent.Remove(Old_);
        FSent.AddOrSetValue(Clock, Mark(At));
        // Behind the wall clock the player has waited, so counting starts here.
        if LeadMS < 0 then FBase := GetTickCount64 - UInt64(FContent div 90);
      end;
    end;
    Inc(At, 188);
  end;
  SetLength(Result, Used);
  FCarry := Copy(FCarry, At, MaxInt);
end;

// A channel. Some servers end the connection every half minute; a new one starts
// with the last seconds again. The next connection is made while the player still
// has a reserve, and the player sees one stream without a break.
procedure TBridgeCore.ServeLive(S: TSocket; IsHead: Boolean);

  function ClientGone: Boolean;
  begin
    var Ready: TFDSet; FD_ZERO(Ready); _FD_SET(S, Ready);
    var Now_: TTimeVal; Now_.tv_sec := 0; Now_.tv_usec := 0;
    if select(0, @Ready, nil, nil, @Now_) <= 0 then Exit(False);
    var One: AnsiChar;
    Result := recv(S, One, 1, MSG_PEEK) <= 0;
  end;

  procedure Redirect;
  begin
    SendText(S, 'HTTP/1.1 302 Found'#13#10'Location: ' + Source + #13#10'Content-Length: 0'#13#10'Connection: close'#13#10#13#10);
  end;

var
  Request, Connection: HINTERNET;
  Status: Integer; Total: Int64; Kind: string;
begin
  var MyTurn := TInterlocked.Increment(Turn);
  CloseActive;
  var Feed := TLiveFeed.Create;
  var Join := TLiveJoiner.Create;
  var Sender: TThread := nil;
  var Over: TFunc<Boolean> := function: Boolean begin Result := Stopped or (Turn <> MyTurn) or Feed.IsBroken; end;
  try
    var Buffer: TBytes; SetLength(Buffer, 128 * 1024);
    var Fails := 0;
    while not Over() and not ClientGone do
    begin
      // The same link normally answers again; the portal is asked only when it does not.
      if (Fails > 0) and Assigned(NewLink) then
      begin
        var Fresh := '';
        try Fresh := NewLink(Over); except end;
        if Over() then Break;
        if Fresh <> '' then Source := Fresh;
      end;
      var Began := GetTickCount64;
      var Opened := OpenFilm(0, MyTurn, Request, Connection, Status, Total, Kind);
      BridgeLog(Format('%s live status %d in %d ms, lead %d', [Token.Substring(0, 6), Status, GetTickCount64 - Began, Join.LeadMS]));
      var Passed: Int64 := 0;
      if Opened then
      try
        if Over() then Break;
        if Sender = nil then
        begin
          // A playlist or a finished file is not for here.
          if ContainsText(Kind, 'mpegurl') or (Total >= 0) then begin Redirect; Exit; end;
          SendText(S, 'HTTP/1.1 200 OK' + IfThen((Kind <> '') and ValidHeader(Kind), #13#10'Content-Type: ' + Kind) +
            #13#10'Connection: close'#13#10'Cache-Control: no-store'#13#10#13#10);
          if IsHead then Exit;
          Sender := TThread.CreateAnonymousThread(
            procedure
            begin
              try
                var Part: TBytes;
                while Feed.Take(Part) do
                  if Part = nil then Sleep(10) else SendAll(S, @Part[0], Length(Part));
              except
                Feed.Finish(True);
                CloseActive(nil, 0, MyTurn);
              end;
            end);
          Sender.FreeOnTerminate := False;
          Sender.Start;
        end;
        Join.NewConnection;
        while not Over() and not ClientGone do
        begin
          // Paused: the player takes nothing for now.
          if Feed.Size > LiveRoom then begin Sleep(50); Continue; end;
          var Ready, Got: DWORD; Ready := 0; Got := 0;
          if not WinHttpQueryDataAvailable(Request, @Ready) or (Ready = 0) then Break;
          if not WinHttpReadData(Request, Buffer[0], Min(Ready, DWORD(Length(Buffer))), @Got) or (Got = 0) then Break;
          var Part := Join.Feed(Buffer, Got);
          Inc(Passed, Length(Part));
          Feed.Put(Part);
        end;
      finally
        CloseActive(Request, MyTurn);
        WinHttpCloseHandle(Connection);
      end;
      if Over() or Join.Plain then Break;
      BridgeLog(Format('%s live ended, %d new bytes, lead %d', [Token.Substring(0, 6), Passed, Join.LeadMS]));
      TInterlocked.Increment(Cut);
      var Until_: UInt64 := GetTickCount64;
      if Passed > 256 * 1024 then
      begin
        Fails := 0;
        // A short pause spares the server, and the reserve that is left outlasts a
        // connection that fails or ends before it has caught up.
        var Lead := Join.LeadMS;
        Inc(Until_, UInt64(Max(150, Lead - Max(Int64(20000), Lead div 2))));
      end
      else
      begin
        Inc(Fails);
        if (Sender = nil) and (Fails >= 2) then begin Redirect; Exit; end; // the player reports what it gets
        if Fails >= 6 then Break;
        Inc(Until_, UInt64(Min(4000, 250 shl Fails)));
      end;
      while not Over() and (GetTickCount64 < Until_) and not ClientGone do Sleep(30);
    end;
  finally
    Feed.Finish(Stopped or (Turn <> MyTurn));
    if Sender <> nil then begin Sender.WaitFor; Sender.Free; end;
    Over := nil;
    Join.Free; Feed.Free;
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
  if Live then begin ServeLive(S, IsHead); Exit; end;
  if Film then begin ServeFilm(S, First, Last, RangeSeen, IsHead); Exit; end;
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
  FCore.CloseActive;
  FCoreRef := nil;
  inherited;
end;

function TBridge.URL: string;
begin
  Result := 'http://127.0.0.1:' + IntToStr(FCore.Port) + '/' + FCore.Token + '/media';
end;

function TBridge.Drops: Integer;
begin
  Result := FCore.Cut;
end;

function TBridge.LinkFailed: Boolean;
begin
  Result := TInterlocked.CompareExchange(FCore.Failed, 0, 0) <> 0;
end;

function StartBridge(const MediaURL, UserAgent, Referrer, Cookie: string; Film: Boolean;
  out Bridge: IPlatformStreamBridge; Live: Boolean = False; const NewLink: TBridgeNewLink = nil): Boolean;
begin
  Result := False; Bridge := nil;
  if TInterlocked.CompareExchange(WSAReady, 1, 0) = 0 then
  begin
    var WSA: TWSAData;
    if WSAStartup($0202, WSA) <> 0 then begin TInterlocked.Exchange(WSAReady, 0); Exit; end;
  end;
  var Core := TBridgeCore.Create;
  var Keep: IBridgeCore := Core; // freed on any failure below
  Core.Source := MediaURL; Core.Agent := UserAgent; Core.Referrer := Referrer; Core.Cookie := Cookie;
  Core.Film := Film; Core.Live := Live; Core.NewLink := NewLink;
  if Film then
  begin
    Core.Session := WinHttpOpen(PChar(UserAgent), WINHTTP_ACCESS_TYPE_DEFAULT_PROXY, nil, nil, 0);
    if Core.Session = nil then Exit;
    WinHttpSetTimeouts(Core.Session, 8000, 8000, 10000, 12000);
    var Safe: DWORD := WINHTTP_FLAG_SECURE_PROTOCOL_TLS1_2;
    WinHttpSetOption(Core.Session, WINHTTP_OPTION_SECURE_PROTOCOLS, @Safe, SizeOf(Safe));
  end;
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

function StartPlatformStreamBridge(const MediaURL, UserAgent, Referrer: string;
  out Bridge: IPlatformStreamBridge; const Cookie: string): Boolean;
begin
  Bridge := nil;
  Result := AllowedHost(MediaURL) and ValidHeader(UserAgent) and ValidHeader(Referrer) and
    ValidHeader(Cookie) and ((Cookie = '') or TikTokHost(MediaURL)) and
    StartBridge(MediaURL, UserAgent, Referrer, Cookie, False, Bridge);
end;

function StartFilmBridge(const MediaURL, UserAgent, Referrer: string; out Bridge: IPlatformStreamBridge): Boolean;
begin
  Bridge := nil;
  Result := TRegEx.IsMatch(MediaURL, '\A(?i:https?)://[^/@\s]+/\S*\z') and ValidHeader(MediaURL) and
    ValidHeader(UserAgent) and ValidHeader(Referrer) and
    StartBridge(MediaURL, UserAgent, Referrer, '', True, Bridge);
end;

function StartLiveBridge(const MediaURL, UserAgent, Referrer: string; const NewLink: TBridgeNewLink;
  out Bridge: IPlatformStreamBridge): Boolean;
begin
  Bridge := nil;
  Result := TRegEx.IsMatch(MediaURL, '\A(?i:https?)://[^/@\s]+/\S*\z') and ValidHeader(MediaURL) and
    ValidHeader(UserAgent) and ValidHeader(Referrer) and
    StartBridge(MediaURL, UserAgent, Referrer, '', True, Bridge, True, NewLink);
end;

initialization
  LogGuard := TCriticalSection.Create;
finalization
  LogGuard.Free;
end.
