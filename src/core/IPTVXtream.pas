unit IPTVXtream;

interface

uses System.SysUtils, System.Classes, System.JSON, System.Net.HttpClient, IPTVProviders;

type
  TXtreamSection = (xsLive, xsMovies, xsSeries);
  TXtreamReply = (xrOK, xrUnsupported, xrUnauthorized, xrInvalid, xrUnavailable);

function FetchXtreamCatalog(Client: THTTPClient; const Base, User, Password: string;
  Section: TXtreamSection; Categories: Boolean; out Rows: TJSONArray): TXtreamReply;
// Row ownership remains with the parser and is valid only during Publish.
// A raised exception / non-OK result invalidates the entire staged snapshot.
function ReadXtreamArrayStream(Stream:TStream; const Publish:TProc<TJSONObject>;
  const Cancel:TFunc<Boolean> = nil):Int64;
function StreamXtreamCatalog(Client:THTTPClient; const Connection:TProviderConnection;
  Section:TXtreamSection; Categories:Boolean; const TempDirectory:string;
  const Publish:TProc<TJSONObject>; const Cancel:TFunc<Boolean> = nil):TXtreamReply;
function FetchXtreamAccount(Client:THTTPClient; const Connection:TProviderConnection;
  out Account:TProviderAccount; const Cancel:TFunc<Boolean> = nil):TXtreamReply;
// These are worker APIs: account probing is bounded, cached and coalesced.
// Warm manifests can apply a changed preference without a network request.
function CachedXtreamLiveOutput(const Connection:TProviderConnection):string;
function PrepareXtreamLiveOutput(Client:THTTPClient; var Connection:TProviderConnection;
  const Cancel:TFunc<Boolean> = nil):TXtreamReply;
function DownloadProviderFile(Client:THTTPClient; const URL,TempDirectory:string;
  const Cancel:TFunc<Boolean>; out FileName:string):Integer;

implementation

uses System.Net.URLClient, System.NetEncoding, System.IOUtils, System.Math,
  System.Hash, System.SyncObjs, System.Generics.Collections, Winapi.Windows;

const
  CatalogActions: array[TXtreamSection] of string =
    ('get_live_streams', 'get_vod_streams', 'get_series');
  CategoryActions: array[TXtreamSection] of string =
    ('get_live_categories', 'get_vod_categories', 'get_series_categories');
  MaxResponseBytes = 32 * 1024 * 1024;

type
  EProviderCancelled = class(EAbort);
  EProviderDenied = class(EConvertError);
  TProviderFileStream = class(TFileStream)
  private
    FCancel:TFunc<Boolean>;
  public
    constructor Create(const FileName:string; const Cancel:TFunc<Boolean>);
    function Write(const Buffer; Count:Longint):Longint; override;
    procedure Receive(const Sender:TObject; AContentLength,AReadCount:Int64; var Abort:Boolean);
  end;
  TXtreamResponseStream = class(TMemoryStream)
  private
    FMaximum:Int64;
    FCancel:TFunc<Boolean>;
    FDeadline:UInt64;
    procedure CheckCurrent;
  public
    constructor Create(Maximum:Int64 = MaxResponseBytes;
      const Cancel:TFunc<Boolean> = nil; Deadline:UInt64 = 0);
    function Write(const Buffer; Count: Longint): Longint; override;
    procedure Receive(const Sender:TObject; AContentLength,AReadCount:Int64; var Abort:Boolean);
  end;
  TXtreamAccountCache = record
    Account:TProviderAccount;
    Reply:TXtreamReply;
    ExpiresTick:UInt64;
  end;

var AccountLock:TCriticalSection;
  AccountRequests:array[0..15] of TCriticalSection;
  Accounts:TDictionary<string,TXtreamAccountCache>;

constructor TXtreamResponseStream.Create(Maximum:Int64; const Cancel:TFunc<Boolean>; Deadline:UInt64);
begin inherited Create; FMaximum := Maximum; FCancel := Cancel; FDeadline := Deadline; end;

procedure TXtreamResponseStream.CheckCurrent;
begin
  if Assigned(FCancel) and FCancel() then raise EProviderCancelled.Create('Account request cancelled.');
  if (FDeadline<>0) and (GetTickCount64>=FDeadline) then
    raise EStreamError.Create('Account request time limit exceeded.');
end;

procedure TXtreamResponseStream.Receive(const Sender:TObject; AContentLength,AReadCount:Int64; var Abort:Boolean);
begin
  Abort := (Assigned(FCancel) and FCancel()) or
    ((FDeadline<>0) and (GetTickCount64>=FDeadline)) or
    (AContentLength>FMaximum) or (AReadCount>FMaximum);
end;

function TXtreamResponseStream.Write(const Buffer; Count: Longint): Longint;
begin
  CheckCurrent;
  if (Count < 0) or (Position + Count > FMaximum) then
    raise EStreamError.Create('Xtream response size limit exceeded.');
  Result := inherited Write(Buffer, Count);
end;

constructor TProviderFileStream.Create(const FileName:string; const Cancel:TFunc<Boolean>);
begin
  inherited Create(FileName,fmCreate or fmShareExclusive);
  FCancel := Cancel;
end;

function TProviderFileStream.Write(const Buffer; Count:Longint):Longint;
begin
  if Assigned(FCancel) and FCancel() then raise EProviderCancelled.Create('Catalog request cancelled.');
  if (Count<0) or (Position+Count>512*Int64(1024)*1024) then
    raise EStreamError.Create('Provider response size limit exceeded.');
  Result := inherited Write(Buffer,Count);
end;

procedure TProviderFileStream.Receive(const Sender:TObject; AContentLength,AReadCount:Int64; var Abort:Boolean);
begin
  Abort := (Assigned(FCancel) and FCancel()) or
    (AContentLength>512*Int64(1024)*1024) or (AReadCount>512*Int64(1024)*1024);
end;

function DownloadProviderFile(Client:THTTPClient; const URL,TempDirectory:string;
  const Cancel:TFunc<Boolean>; out FileName:string):Integer;
var Data:TProviderFileStream;
begin
  FileName := ''; Result := 0;
  if Assigned(Cancel) and Cancel() then raise EProviderCancelled.Create('Catalog request cancelled.');
  var URI := TURI.Create(URL);
  if not (SameText(URI.Scheme,'http') or SameText(URI.Scheme,'https')) or
    (URI.Host='') or (URI.Username<>'') or (URI.Password<>'') then
    raise EArgumentException.Create('Invalid provider URL.');
  TDirectory.CreateDirectory(TempDirectory);
  var Path := TPath.Combine(TempDirectory,TGUID.NewGuid.ToString+'.part');
  try
    Data := TProviderFileStream.Create(Path,Cancel);
    try
      Client.HandleRedirects := False; // Never forward account credentials to another origin.
      Client.OnReceiveData := Data.Receive;
      try Result := Client.Get(URL,Data).StatusCode;
      finally Client.OnReceiveData := nil; end;
      if Assigned(Cancel) and Cancel() then raise EProviderCancelled.Create('Catalog request cancelled.');
      if Result=200 then FileName := Path;
    finally Data.Free; end;
  finally
    if (FileName='') and TFile.Exists(Path) then TFile.Delete(Path);
  end;
end;

function ReadXtreamArrayStream(Stream:TStream; const Publish:TProc<TJSONObject>;
  const Cancel:TFunc<Boolean>):Int64;
var Reader:TStreamReader; Builder:TStringBuilder; C,Depth:Integer;
  Quoted,Escaped:Boolean; Value:TJSONValue;
  procedure CheckCancel;
  begin
    if Assigned(Cancel) and Cancel() then raise EProviderCancelled.Create('Catalog request cancelled.');
  end;
  function NextNonSpace:Integer;
  begin
    repeat Result := Reader.Read; until not (Result in [9,10,13,32]);
  end;
  function ReadObject(First:Integer):TJSONValue;
  begin
    Builder.Clear; Builder.Append(Char(First)); Depth := 1; Quoted := False; Escaped := False;
    while Depth>0 do
    begin
      C := Reader.Read; if C<0 then raise EConvertError.Create('Incomplete provider JSON.');
      Builder.Append(Char(C));
      if Builder.Length>262144 then raise EConvertError.Create('Provider row size limit exceeded.');
      if Builder.Length mod 4096=0 then CheckCancel;
      if Quoted then
      begin
        if Escaped then Escaped := False
        else if C=92 then Escaped := True
        else if C=34 then Quoted := False;
      end
      else
      begin
        if C=34 then Quoted := True
        else if (C=123) or (C=91) then Inc(Depth)
        else if (C=125) or (C=93) then Dec(Depth);
        if Depth>32 then raise EConvertError.Create('Provider JSON nesting limit exceeded.');
      end;
    end;
    Result := TJSONObject.ParseJSONValue(Builder.ToString);
    if not (Result is TJSONObject) then
    begin Result.Free; raise EConvertError.Create('Invalid provider JSON row.'); end;
  end;
begin
  Result := 0;
  Reader := TStreamReader.Create(Stream,TEncoding.UTF8,True,65536);
  Builder := TStringBuilder.Create;
  try
    CheckCancel; C := NextNonSpace;
    if C=123 then
    begin
      Value := ReadObject(C);
      try
        if ProviderAuthExpired(Value) then raise EProviderDenied.Create('Source authorization failed.');
      finally Value.Free; end;
      raise EConvertError.Create('Provider did not return a catalog array.');
    end;
    if C<>91 then raise EConvertError.Create('Invalid provider catalog.');
    C := NextNonSpace;
    if C<>93 then
      while True do
      begin
        CheckCancel;
        if C<>123 then raise EConvertError.Create('Provider catalog row is not an object.');
        Value := ReadObject(C);
        try if Assigned(Publish) then Publish(TJSONObject(Value));
        finally Value.Free; end;
        Inc(Result);
        if Result>1000000 then raise EConvertError.Create('Provider catalog row limit exceeded.');
        C := NextNonSpace;
        if C=93 then Break;
        if C<>44 then raise EConvertError.Create('Invalid provider catalog separator.');
        C := NextNonSpace; // a trailing comma is deliberately rejected
      end;
    if NextNonSpace<>-1 then raise EConvertError.Create('Trailing provider JSON data.');
    CheckCancel;
  finally Builder.Free; Reader.Free; end;
end;

function StreamXtreamCatalog(Client:THTTPClient; const Connection:TProviderConnection;
  Section:TXtreamSection; Categories:Boolean; const TempDirectory:string;
  const Publish:TProc<TJSONObject>; const Cancel:TFunc<Boolean>):TXtreamReply;
var Path,Action:string; Data:TFileStream; Status:Integer;
begin
  Result := xrUnavailable; Path := '';
  try
    try
      if Categories then Action := CategoryActions[Section] else Action := CatalogActions[Section];
      Status := DownloadProviderFile(Client,Connection.APIURL(Action),TempDirectory,Cancel,Path);
      case Status of
        401,403: Exit(xrUnauthorized);
        404,405,410,501: Exit(xrUnsupported);
        200: ;
      else Exit; end;
      Data := TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
      try
        ReadXtreamArrayStream(Data,Publish,Cancel);
        Result := xrOK;
      finally Data.Free; end;
    except
      on E:EProviderDenied do Result := xrUnauthorized;
      on E:EConvertError do Result := xrInvalid;
      on E:Exception do Result := xrUnavailable;
    end;
  finally
    if (Path<>'') and TFile.Exists(Path) then TFile.Delete(Path);
  end;
end;

function AccountKey(const Connection:TProviderConnection):string;
begin
  Result := THashSHA2.GetHashString(Connection.BaseURL+#0+Connection.Username+#0+Connection.Password);
end;

function ReadAccountCache(const Key:string; out Cached:TXtreamAccountCache):Boolean;
begin
  AccountLock.Enter;
  try Result := Accounts.TryGetValue(Key,Cached) and (Cached.ExpiresTick>GetTickCount64);
  finally AccountLock.Leave; end;
end;

procedure CacheAccount(const Key:string; const Account:TProviderAccount; Reply:TXtreamReply);
var Cached:TXtreamAccountCache; OldestKey:string; Oldest:UInt64;
begin
  Cached := Default(TXtreamAccountCache); Cached.Account := Account; Cached.Reply := Reply;
  if Reply=xrOK then Cached.ExpiresTick := GetTickCount64+10*60*1000
  else Cached.ExpiresTick := GetTickCount64+30*1000;
  AccountLock.Enter;
  try
    if not Accounts.ContainsKey(Key) and (Accounts.Count>=64) then
    begin
      Oldest := High(UInt64); OldestKey := '';
      for var Pair in Accounts do
        if Pair.Value.ExpiresTick<Oldest then
        begin Oldest := Pair.Value.ExpiresTick; OldestKey := Pair.Key; end;
      if OldestKey<>'' then Accounts.Remove(OldestKey);
    end;
    Accounts.AddOrSetValue(Key,Cached);
  finally AccountLock.Leave; end;
end;

function FetchXtreamAccount(Client:THTTPClient; const Connection:TProviderConnection;
  out Account:TProviderAccount; const Cancel:TFunc<Boolean>):TXtreamReply;
var Data:TXtreamResponseStream; Root:TJSONValue; Bytes:UTF8String;
begin
  Account := Default(TProviderAccount); Result := xrUnavailable;
  var Deadline := GetTickCount64+12000;
  Data := TXtreamResponseStream.Create(256*1024,Cancel,Deadline);
  var OldConnect := Client.ConnectionTimeout; var OldResponse := Client.ResponseTimeout;
  var OldReceive:TReceiveDataEvent := Client.OnReceiveData;
  var OldRedirects := Client.HandleRedirects;
  try
    Client.HandleRedirects := False;
    Client.OnReceiveData := Data.Receive;
    for var Action in TArray<string>.Create('get_account_info','','get_profile') do
    begin
      if Assigned(Cancel) and Cancel() then raise EProviderCancelled.Create('Account request cancelled.');
      if GetTickCount64>=Deadline then Break;
      var Remaining := Integer(Deadline-GetTickCount64);
      Client.ConnectionTimeout := Min(3000,Max(1,Remaining));
      Client.ResponseTimeout := Min(5000,Max(1,Remaining));
      Data.Size := 0; Data.Position := 0;
      try
        var Status := Client.Get(Connection.APIURL(Action),Data).StatusCode;
        Data.CheckCurrent;
        if (Status=401) or (Status=403) then
        begin Result := xrUnauthorized; Break; end;
        if Status<>200 then
        begin
          if (Status=404) or (Status=405) or (Status=410) or (Status=501) then Result := xrUnsupported
          else Result := xrUnavailable;
          Continue;
        end;
        SetString(Bytes,PAnsiChar(Data.Memory),Data.Size);
        if ProviderAuthFailureBody(UTF8ToString(Bytes)) then
        begin Result := xrUnauthorized; Break; end;
        Root := TJSONObject.ParseJSONValue(UTF8ToString(Bytes));
        try
          if ProviderAuthExpired(Root) then
          begin Result := xrUnauthorized; Break; end;
          Account := ParseProviderAccount(Root);
          if not Account.Available or not Account.AuthorizationKnown then
          begin Result := xrInvalid; Continue; end;
          if not Account.Authorized then Result := xrUnauthorized else Result := xrOK;
          Break;
        finally Root.Free; end;
      except
        on E:EProviderCancelled do raise;
        on E:Exception do Result := xrUnavailable;
      end;
    end;
    if Assigned(Cancel) and Cancel() then raise EProviderCancelled.Create('Account request cancelled.');
    CacheAccount(AccountKey(Connection),Account,Result);
  finally
    Client.ConnectionTimeout := OldConnect; Client.ResponseTimeout := OldResponse;
    Client.OnReceiveData := OldReceive; Client.HandleRedirects := OldRedirects;
    Data.Free;
  end;
end;

function CachedXtreamLiveOutput(const Connection:TProviderConnection):string;
var Cached:TXtreamAccountCache; Formats:TArray<string>;
begin
  Formats := nil;
  if ReadAccountCache(AccountKey(Connection),Cached) and (Cached.Reply=xrOK) then
    Formats := Cached.Account.AllowedOutputFormats;
  Result := SelectXtreamLiveFormat(Formats,GetXtreamOutputPreference(Connection.OriginalSource));
end;

function PrepareXtreamLiveOutput(Client:THTTPClient; var Connection:TProviderConnection;
  const Cancel:TFunc<Boolean>):TXtreamReply;
var Cached:TXtreamAccountCache; Account:TProviderAccount;
begin
  var Key := AccountKey(Connection);
  var Lock := AccountRequests[StrToInt('$'+Copy(Key,1,2)) mod Length(AccountRequests)];
  var Deadline := GetTickCount64+15000;
  while not Lock.TryEnter do
  begin
    if Assigned(Cancel) and Cancel() then raise EProviderCancelled.Create('Account request cancelled.');
    if GetTickCount64>=Deadline then
    begin Connection.OutputFormat := CachedXtreamLiveOutput(Connection); Exit(xrUnavailable); end;
    Sleep(25);
  end;
  try
    if Assigned(Cancel) and Cancel() then raise EProviderCancelled.Create('Account request cancelled.');
    if ReadAccountCache(Key,Cached) then Result := Cached.Reply
    else Result := FetchXtreamAccount(Client,Connection,Account,Cancel);
    Connection.OutputFormat := CachedXtreamLiveOutput(Connection);
  finally Lock.Leave; end;
end;

function FetchXtreamCatalog(Client: THTTPClient; const Base, User, Password: string;
  Section: TXtreamSection; Categories: Boolean; out Rows: TJSONArray): TXtreamReply;
var
  Action: string;
  Endpoint: TURI;
  Data: TXtreamResponseStream;
  Reply: IHTTPResponse;
  Root: TJSONValue;
  Bytes: UTF8String;
begin
  Rows := nil;
  Result := xrInvalid;
  Endpoint := TURI.Create(Base);
  if not (SameText(Endpoint.Scheme, 'http') or SameText(Endpoint.Scheme, 'https')) or
     (Endpoint.Host = '') or (Endpoint.Username <> '') or (Endpoint.Password <> '') or
     (Endpoint.Query <> '') or (Endpoint.Fragment <> '') then Exit;
  if Categories then Action := CategoryActions[Section]
  else Action := CatalogActions[Section];
  Data := TXtreamResponseStream.Create;
  try
    try
      Reply := Client.Get(Base.TrimRight(['/']) + '/player_api.php?username=' +
        TNetEncoding.URL.Encode(User) + '&password=' + TNetEncoding.URL.Encode(Password) +
        '&action=' + Action, Data);
      case Reply.StatusCode of
        401, 403: Exit(xrUnauthorized);
        404, 405, 410, 501: Exit(xrUnsupported);
        200: ;
      else
        Exit(xrUnavailable);
      end;
      SetString(Bytes, PAnsiChar(Data.Memory), Data.Size);
      Root := TJSONObject.ParseJSONValue(UTF8ToString(Bytes));
      if Root is TJSONArray then
      begin
        Rows := TJSONArray(Root);
        Exit(xrOK);
      end;
      try
        if ProviderAuthExpired(Root) then
          Exit(xrUnauthorized);
      finally
        Root.Free;
      end;
    except
      Result := xrUnavailable;
    end;
  finally
    Data.Free;
  end;
end;

initialization
  AccountLock := TCriticalSection.Create;
  Accounts := TDictionary<string,TXtreamAccountCache>.Create;
  for var I := Low(AccountRequests) to High(AccountRequests) do AccountRequests[I] := TCriticalSection.Create;
finalization
  for var I := Low(AccountRequests) to High(AccountRequests) do AccountRequests[I].Free;
  Accounts.Free;
  AccountLock.Free;
end.

