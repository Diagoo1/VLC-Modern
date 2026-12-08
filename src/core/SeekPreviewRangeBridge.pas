unit SeekPreviewRangeBridge;

interface

uses System.SysUtils, SeekPreviewModel;

type
  ISeekPreviewRangeBridge = interface
    ['{A6025603-37B6-4D5E-8FF1-C6FCE1D4B1E1}']
    function URL: string;
    function Identity: string;
    function Healthy: Boolean;
  end;

// Worker-only. An ephemeral loopback endpoint for ONE pre-authorized finite
// resource, never a general URL proxy. The destructor joins its server thread.
function StartSeekPreviewRangeBridge(const Request: TSeekPreviewRequest;
  const Cancel: TFunc<Boolean>; out Bridge: ISeekPreviewRangeBridge;
  out ErrorText: string): Boolean;

implementation

uses IPTVSecrets, Winapi.Windows, Winapi.WinSock2, System.Classes, System.SyncObjs,
  System.Net.HttpClient, System.Net.URLClient, System.StrUtils, System.Math,
  System.Hash, System.RegularExpressions, IPTVCatalogSupport;

const
  RangeChunkBytes = 1024 * 1024;
  RangeTotalBytes = 32 * 1024 * 1024;
  MaximumRangeRequests = 40;
  BridgeLifetimeMS = 10000;

type
  EPreviewRange = class(Exception);
  TPreviewRangeBridge = class;
  TPreviewRangeThread = class(TThread)
  private
    FOwner:TPreviewRangeBridge;
  protected
    procedure Execute;override;
  public
    constructor Create(Owner:TPreviewRangeBridge);
  end;
  TRangeOutput = class(TMemoryStream)
  private
    FOwner: TPreviewRangeBridge;
    FLimit: Int64;
  public
    constructor Create(Owner: TPreviewRangeBridge; Limit: Int64);
    function Write(const Buffer; Count: Longint): Longint; override;
    procedure SetSize(const NewSize:Int64);override;
    procedure Receive(const Sender: TObject; ContentLength, ReadCount: Int64; var Abort: Boolean);
  end;
  TPreviewRangeBridge = class(TInterfacedObject,ISeekPreviewRangeBridge)
  private
    FRequest:TSeekPreviewRequest;
    FCancel:TFunc<Boolean>;
    FStarted:UInt64;
    FStop,FFailed:Integer;
    FWSA:Boolean;
    FListen,FClient:TSocket;
    FThread:TThread;
    FGuard:TCriticalSection;
    FPort:Word;
    FToken,FSource,FTag,FModified,FIdentity:string;
    FLength,FReceived:Int64;
    FRequests:Integer;
    function Stopped:Boolean;
    procedure Check;
    procedure ReadRange(Offset:Int64;Count:Integer;out Data:TBytes;Initial:Boolean=False);
    procedure Run;
    procedure Serve(Socket:TSocket);
    procedure Send(Socket:TSocket;const Data;Count:Integer);
    procedure Reply(Socket:TSocket;const Header:string);
  public
    constructor Create(const Request:TSeekPreviewRequest;const Cancel:TFunc<Boolean>);
    destructor Destroy;override;
    procedure Start;
    function URL:string;
    function Identity:string;
    function Healthy:Boolean;
  end;

function BCryptGenRandom(Handle:Pointer;Buffer:PByte;Length,Flags:ULONG):LongInt;
  stdcall;external 'bcrypt.dll';

function ValidHeader(const Value:string):Boolean;
begin
  Result:=(Length(Value)<=4096) and not Value.Contains(#0) and
    not Value.Contains(#13) and not Value.Contains(#10);
end;

function HTTPOrigin(const Address:string):string;
begin
  Result:='';
  if (Length(Address)>16384) or (Address='') then Exit;
  for var C in Address do if (C<=' ') or (C=#127) or (C='\') then Exit;
  try
    var U:=TURI.Create(Address);var Scheme:=LowerCase(U.Scheme);
    if ((Scheme<>'http') and (Scheme<>'https')) or (U.Host='') or
      (U.UserName<>'') or (U.Password<>'') or (U.Fragment<>'') then Exit;
    var Port:=U.Port;if Port<=0 then if Scheme='https' then Port:=443 else Port:=80;
    Result:=Scheme+'://'+LowerCase(U.Host)+':'+IntToStr(Port);
  except Result:='';end;
end;

constructor TPreviewRangeThread.Create(Owner:TPreviewRangeBridge);
begin
  FOwner:=Owner;
  // A non-suspended owned thread avoids a suspended handle if Start raises.
  // TThread's default FreeOnTerminate is False; only the bridge frees it.
  inherited Create(False);
end;
procedure TPreviewRangeThread.Execute;
begin FOwner.Run;end;

constructor TRangeOutput.Create(Owner:TPreviewRangeBridge;Limit:Int64);
begin inherited Create;FOwner:=Owner;FLimit:=Limit;end;
function TRangeOutput.Write(const Buffer;Count:Longint):Longint;
begin
  FOwner.Check;
  if (Count<0) or (Size>FLimit-Count) or (FOwner.FReceived>RangeTotalBytes-Count) then
    raise EPreviewRange.Create('preview_range_byte_limit');
  Result:=inherited Write(Buffer,Count);Inc(FOwner.FReceived,Result);
end;
procedure TRangeOutput.SetSize(const NewSize:Int64);
begin
  if (NewSize<0) or (NewSize>FLimit) then raise EPreviewRange.Create('preview_range_byte_limit');
  inherited SetSize(NewSize);
end;
procedure TRangeOutput.Receive(const Sender:TObject;ContentLength,ReadCount:Int64;var Abort:Boolean);
begin Abort:=FOwner.Stopped or (ReadCount>FLimit) or (ContentLength>FLimit);end;

constructor TPreviewRangeBridge.Create(const Request:TSeekPreviewRequest;const Cancel:TFunc<Boolean>);
begin
  inherited Create;FRequest:=Request;FCancel:=Cancel;FSource:=Request.MediaPath;
  FListen:=INVALID_SOCKET;FClient:=INVALID_SOCKET;FGuard:=TCriticalSection.Create;
  FStarted:=GetTickCount64;
end;
function TPreviewRangeBridge.Stopped:Boolean;
begin Result:=(TInterlocked.CompareExchange(FStop,0,0)<>0) or
  (GetTickCount64-FStarted>=BridgeLifetimeMS) or (Assigned(FCancel) and FCancel());end;
procedure TPreviewRangeBridge.Check;
begin if Stopped then raise EPreviewRange.Create('preview_range_cancelled');end;
function TPreviewRangeBridge.Healthy:Boolean;
begin Result:=not Stopped and (TInterlocked.CompareExchange(FFailed,0,0)=0);end;
function TPreviewRangeBridge.Identity:string;
begin Result:=FIdentity;end;
function TPreviewRangeBridge.URL:string;
begin Result:='http://127.0.0.1:'+IntToStr(FPort)+'/'+FToken+'/preview.bin';end;

procedure TPreviewRangeBridge.ReadRange(Offset:Int64;Count:Integer;out Data:TBytes;Initial:Boolean);
var Client:THTTPClient;Output:TRangeOutput;Reply:IHTTPResponse;Headers:TNetHeaders;
  Address,Tag,Modified,ContentType:string;First,Last,Total:Int64;
begin
  Data:=nil;Check;
  if (Offset<0) or (Count<1) or (Count>RangeChunkBytes) or (Offset>High(Int64)-Count) then
    raise EPreviewRange.Create('preview_range_invalid');
  Inc(FRequests);if FRequests>MaximumRangeRequests then raise EPreviewRange.Create('preview_range_request_limit');
  Address:=FSource;Client:=nil;Output:=TRangeOutput.Create(Self,Count);
  try
    for var Redirect:=0 to 2 do
    begin
      Check;FreeAndNil(Client);Output.Size:=0;Output.Position:=0;
      Client:=THTTPClient.Create;Client.HandleRedirects:=False;
      Client.SecureProtocols:=[THTTPSecureProtocol.TLS12];
      Client.ConnectionTimeout:=1500;Client.ResponseTimeout:=1500;
      Client.UserAgent:='VLCModern-SeekPreview/1';Client.OnReceiveData:=Output.Receive;
      Headers:=[TNameValuePair.Create('Accept-Encoding','identity'),
        TNameValuePair.Create('Range','bytes='+IntToStr(Offset)+'-'+IntToStr(Offset+Count-1)),
        TNameValuePair.Create('Connection','close')];
      if HTTPOrigin(Address)=HTTPOrigin(FRequest.HeaderOrigin) then
      begin
        if (FRequest.UserAgent<>'') and ValidHeader(FRequest.UserAgent) then Client.UserAgent:=FRequest.UserAgent;
        if (FRequest.Referrer<>'') and ValidHeader(FRequest.Referrer) then
          Headers:=Headers+[TNameValuePair.Create('Referer',FRequest.Referrer)];
        if Length(FRequest.Headers)>16 then raise EPreviewRange.Create('preview_range_headers');
        for var Header in FRequest.Headers do
        begin
          if not ValidHeader(Header.Name) or not ValidHeader(Header.Value) or (Header.Name='') then
            raise EPreviewRange.Create('preview_range_headers');
          for var C in Header.Name do if not CharInSet(C,['A'..'Z','a'..'z','0'..'9','-']) then
            raise EPreviewRange.Create('preview_range_headers');
          if MatchText(Header.Name,['Range','Host','Connection','Content-Length','Transfer-Encoding',
            'Accept-Encoding','Proxy-Authorization','If-Range','If-Match','If-Unmodified-Since','User-Agent','Referer']) then Continue;
          Headers:=Headers+[TNameValuePair.Create(Header.Name,Header.Value)];
        end;
      end;
      if not Initial then
      begin
        if FTag<>'' then Headers:=Headers+[TNameValuePair.Create('If-Match',FTag)]
        else Headers:=Headers+[TNameValuePair.Create('If-Unmodified-Since',FModified)];
      end;
      Reply:=Client.Get(Address,Output,Headers);Check;
      if (Reply.StatusCode<>301) and (Reply.StatusCode<>302) and (Reply.StatusCode<>303) and
        (Reply.StatusCode<>307) and (Reply.StatusCode<>308) then Break;
      if (Redirect=2) or not Initial then raise EPreviewRange.Create('preview_range_redirect');
      var Next:=ResolveCatalogReference(Address,Reply.HeaderValue['Location']);
      if (HTTPOrigin(Next)='') or (StartsText('https:',Address) and not StartsText('https:',Next)) then
        raise EPreviewRange.Create('preview_range_redirect');
      Address:=Next;
    end;
    if Reply.StatusCode<>206 then raise EPreviewRange.Create('preview_range_required');
    if (Reply.HeaderValue['Content-Encoding']<>'') and
      not SameText(Reply.HeaderValue['Content-Encoding'],'identity') then
      raise EPreviewRange.Create('preview_range_encoding');
    var Match:=TRegEx.Match(Reply.HeaderValue['Content-Range'],'\Abytes ([0-9]+)-([0-9]+)/([0-9]+)\z');
    if not Match.Success or not TryStrToInt64(Match.Groups[1].Value,First) or
      not TryStrToInt64(Match.Groups[2].Value,Last) or not TryStrToInt64(Match.Groups[3].Value,Total) or
      (Total<=0) or (Total>Int64(2)*1024*1024*1024*1024) or (First<>Offset) or
      (Last<>Min(Total-1,Offset+Count-1)) or (Last<First) or (Output.Size<>Last-First+1) or
      ((Reply.ContentLength>=0) and (Reply.ContentLength<>Output.Size)) then
      raise EPreviewRange.Create('preview_range_mismatch');
    Tag:=Reply.HeaderValue['ETag'];Modified:=Reply.HeaderValue['Last-Modified'];
    if not ValidHeader(Tag) or not ValidHeader(Modified) then raise EPreviewRange.Create('preview_range_validator');
    if StartsText('W/',Tag) or ((Tag<>'') and not (Tag.StartsWith('"') and Tag.EndsWith('"'))) then Tag:='';
    if Initial then
    begin
      if (Tag='') and (Modified='') then raise EPreviewRange.Create('preview_range_validator_required');
      ContentType:=LowerCase(Reply.HeaderValue['Content-Type']);
      if ContentType.Contains('mpegurl') or ContentType.Contains('dash+xml') or
        ContentType.Contains('text/') or ContentType.Contains('json') or ContentType.Contains('html') then
        raise EPreviewRange.Create('preview_range_finite_container_required');
      FSource:=Address;FLength:=Total;FTag:=Tag;FModified:=Modified;
      FIdentity:=THashSHA2.GetHashString(FSource+#0+IntToStr(FLength)+#0+FTag+#0+FModified);
    end
    else if (Total<>FLength) or ((FTag<>'') and (Tag<>FTag)) or
      ((FTag='') and (Modified<>FModified)) then raise EPreviewRange.Create('preview_range_source_changed');
    SetLength(Data,Output.Size);Output.Position:=0;
    if Length(Data)>0 then Output.ReadBuffer(Data[0],Length(Data));
  finally
    if Client<>nil then Client.OnReceiveData:=nil;
    Client.Free;Output.Free;
  end;
end;

procedure TPreviewRangeBridge.Send(Socket:TSocket;const Data;Count:Integer);
var At:Integer;P:PByte;
begin
  At:=0;P:=@Data;
  while At<Count do
  begin
    Check;
    var Sent:=Winapi.WinSock2.send(Socket,PAnsiChar(NativeUInt(P)+NativeUInt(At))^,Count-At,0);
    if Sent<=0 then raise EPreviewRange.Create('preview_range_client_closed');Inc(At,Sent);
  end;
end;
procedure TPreviewRangeBridge.Reply(Socket:TSocket;const Header:string);
begin var Data:=UTF8String(Header);if Length(Data)>0 then Send(Socket,Data[1],Length(Data));end;

procedure TPreviewRangeBridge.Serve(Socket:TSocket);
var Buffer:array[0..2047] of AnsiChar;RequestText,Line,Range,Host:string;Raw:AnsiString;
  First,Last:Int64;IsHead,RangeSeen,HostSeen:Boolean;
begin
  Raw:='';
  while Pos(#13#10#13#10,string(Raw))=0 do
  begin
    Check;
    var Count:=recv(Socket,Buffer,SizeOf(Buffer),0);if Count<=0 then Exit;
    if Length(Raw)>8192-Count then Exit;
    var Part:AnsiString;SetString(Part,PAnsiChar(@Buffer[0]),Count);Raw:=Raw+Part;
  end;
  RequestText:=string(Raw);var Lines:=RequestText.Split([#13#10]);
  if (Length(Lines)<2) or (Length(Lines)>48) then Exit;
  IsHead:=Lines[0]='HEAD /'+FToken+'/preview.bin HTTP/1.1';
  if not IsHead and (Lines[0]<>'GET /'+FToken+'/preview.bin HTTP/1.1') then Exit;
  Range:='';Host:='';RangeSeen:=False;HostSeen:=False;
  for var I:=1 to Length(Lines)-1 do
  begin
    Line:=Lines[I];if Line='' then Break;
    if CharInSet(Line[1],[' ',#9]) then Exit;
    var Sep:=Pos(':',Line);if Sep<2 then Exit;
    var Name:=LowerCase(Copy(Line,1,Sep-1));var Value:=Trim(Copy(Line,Sep+1,MaxInt));
    if Name='host' then begin if HostSeen then Exit;HostSeen:=True;Host:=Value;end
    else if Name='range' then begin if RangeSeen then Exit;RangeSeen:=True;Range:=Value;end
    else if MatchText(Name,['content-length','transfer-encoding','origin','authorization','cookie']) then Exit;
  end;
  if not HostSeen or (Host<>'127.0.0.1:'+IntToStr(FPort)) then Exit;
  First:=0;Last:=FLength-1;
  if RangeSeen then
  begin
    var M:=TRegEx.Match(Range,'\Abytes=([0-9]+)-([0-9]*)\z');
    if not M.Success or not TryStrToInt64(M.Groups[1].Value,First) or
      ((M.Groups[2].Value<>'') and not TryStrToInt64(M.Groups[2].Value,Last)) or
      (First<0) or (First>=FLength) or (Last<First) then Exit;
    Last:=Min(Last,FLength-1);
  end;
  var Header:='HTTP/1.1 ';
  if RangeSeen then Header:=Header+'206 Partial Content' else Header:=Header+'200 OK';
  Header:=Header+#13#10+'Content-Type: application/octet-stream'+#13#10+
    'Accept-Ranges: bytes'+#13#10+'Content-Length: '+IntToStr(Last-First+1)+#13#10;
  if RangeSeen then Header:=Header+'Content-Range: bytes '+IntToStr(First)+'-'+IntToStr(Last)+'/'+IntToStr(FLength)+#13#10;
  Header:=Header+'Connection: close'+#13#10+'Cache-Control: no-store'+#13#10#13#10;
  Reply(Socket,Header);if IsHead then Exit;
  var Position:=First;
  while Position<=Last do
  begin
    Check;var Bytes:TBytes;
    ReadRange(Position,Integer(Min(Int64(RangeChunkBytes),Last-Position+1)),Bytes);
    if Length(Bytes)=0 then Exit;
    Send(Socket,Bytes[0],Length(Bytes));Inc(Position,Length(Bytes));
  end;
end;

procedure TPreviewRangeBridge.Run;
begin
  while not Stopped do
  begin
    var Client:=accept(FListen,nil,nil);if Client=INVALID_SOCKET then Break;
    FGuard.Enter;try FClient:=Client;finally FGuard.Leave;end;
    try
      var Timeout:Integer:=350;
      if (setsockopt(Client,SOL_SOCKET,SO_RCVTIMEO,PAnsiChar(@Timeout),SizeOf(Timeout))=0) and
        (setsockopt(Client,SOL_SOCKET,SO_SNDTIMEO,PAnsiChar(@Timeout),SizeOf(Timeout))=0) then
      try
        Serve(Client);
      except
        on E:EPreviewRange do
          if E.Message<>'preview_range_client_closed' then TInterlocked.Exchange(FFailed,1);
        on E:Exception do TInterlocked.Exchange(FFailed,1);
      end;
    finally
      FGuard.Enter;try FClient:=INVALID_SOCKET;finally FGuard.Leave;end;
      closesocket(Client);
    end;
    if TInterlocked.CompareExchange(FFailed,0,0)<>0 then Break;
  end;
end;

procedure TPreviewRangeBridge.Start;
var Address:TSockAddrIn;Size,Option:Integer;WSA:TWSAData;Nonce:array[0..23] of Byte;Bytes:TBytes;
begin
  if (HTTPOrigin(FSource)='') or not FRequest.NetworkDecodeAllowed or FRequest.IsLive then
    raise EPreviewRange.Create('preview_range_not_authorized');
  if FRequest.HeaderOrigin='' then FRequest.HeaderOrigin:=FSource;
  ReadRange(0,4096,Bytes,True);Check;
  if BCryptGenRandom(nil,@Nonce[0],SizeOf(Nonce),2)<0 then raise EPreviewRange.Create('preview_range_random');
  FToken:='';for var B in Nonce do FToken:=FToken+LowerCase(IntToHex(B,2));
  SecureZeroMemory(@Nonce[0],SizeOf(Nonce));
  if WSAStartup($0202,WSA)<>0 then raise EPreviewRange.Create('preview_range_socket');FWSA:=True;
  FListen:=socket(AF_INET,SOCK_STREAM,IPPROTO_TCP);
  if FListen=INVALID_SOCKET then raise EPreviewRange.Create('preview_range_socket');
  Option:=1;
  if setsockopt(FListen,SOL_SOCKET,not Integer(SO_REUSEADDR),PAnsiChar(@Option),SizeOf(Option))<>0 then
    raise EPreviewRange.Create('preview_range_socket');
  ZeroMemory(@Address,SizeOf(Address));Address.sin_family:=AF_INET;
  Address.sin_addr.s_addr:=inet_addr('127.0.0.1');Address.sin_port:=0;
  if bind(FListen,PSockAddr(@Address)^,SizeOf(Address))<>0 then raise EPreviewRange.Create('preview_range_socket');
  Size:=SizeOf(Address);
  if getsockname(FListen,PSockAddr(@Address)^,Size)<>0 then raise EPreviewRange.Create('preview_range_socket');
  FPort:=ntohs(Address.sin_port);
  if listen(FListen,2)<>0 then raise EPreviewRange.Create('preview_range_socket');
  FThread:=TPreviewRangeThread.Create(Self);
end;

destructor TPreviewRangeBridge.Destroy;
begin
  TInterlocked.Exchange(FStop,1);
  if FListen<>INVALID_SOCKET then
  begin shutdown(FListen,SD_BOTH);closesocket(FListen);FListen:=INVALID_SOCKET;end;
  if FGuard<>nil then
  begin FGuard.Enter;try if FClient<>INVALID_SOCKET then shutdown(FClient,SD_BOTH);finally FGuard.Leave;end;end;
  if FThread<>nil then begin FThread.WaitFor;FThread.Free;end;
  if FWSA then WSACleanup;
  FCancel:=nil;FRequest:=Default(TSeekPreviewRequest);FGuard.Free;inherited;
end;

function StartSeekPreviewRangeBridge(const Request:TSeekPreviewRequest;
  const Cancel:TFunc<Boolean>;out Bridge:ISeekPreviewRangeBridge;out ErrorText:string):Boolean;
begin
  Result:=False;Bridge:=nil;ErrorText:='preview_range_unavailable';
  var Owner:=TPreviewRangeBridge.Create(Request,Cancel);Bridge:=Owner;
  try
    Owner.Start;Result:=True;ErrorText:='';
  except
    on E:EPreviewRange do begin ErrorText:=E.Message;Bridge:=nil;end;
    on E:Exception do begin ErrorText:='preview_range_unavailable';Bridge:=nil;end;
  end;
end;

end.
