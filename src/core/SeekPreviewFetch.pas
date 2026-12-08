unit SeekPreviewFetch;

interface

uses System.SysUtils, SeekPreviewModel;

function SeekPreviewOrigin(const URL:string):string;
function SeekPreviewAssetKey(const Locator:string;const Track:TSeekPreviewTrack):string;
// Worker-only. A returned URL is the final response location, used to resolve
// relative image references after a permitted redirect. Errors contain no URL.
function FetchSeekPreviewAsset(const Locator:string;const Track:TSeekPreviewTrack;
  MaximumBytes:Integer;const Cancel:TFunc<Boolean>;out Data:TBytes;
  out FinalLocation,ErrorCode:string):Boolean;
function SeekPreviewLocalIdentity(const Path:string;out Identity:string):Boolean;

implementation

uses Winapi.Windows, System.Classes, System.Net.HttpClient, System.Net.URLClient,
  System.Hash, System.StrUtils, System.IOUtils, SeekPreviewManifest, SeekPreviewCache,
  HTTPReceiveAdapter;

type
  ESeekPreviewFetch=class(Exception);
  TSeekPreviewBytes=class(TMemoryStream)
  private
    FLimit:Integer;FDeadline:UInt64;FCancel:TFunc<Boolean>;
  public
    constructor Create(Limit:Integer;Deadline:UInt64;const Cancel:TFunc<Boolean>);
    procedure Check;
    function Write(const Buffer;Count:Longint):Longint;override;
  end;

constructor TSeekPreviewBytes.Create(Limit:Integer;Deadline:UInt64;const Cancel:TFunc<Boolean>);
begin inherited Create;FLimit:=Limit;FDeadline:=Deadline;FCancel:=Cancel;end;
procedure TSeekPreviewBytes.Check;
begin
  if Assigned(FCancel) and FCancel() then raise ESeekPreviewFetch.Create('cancelled');
  if GetTickCount64>=FDeadline then raise ESeekPreviewFetch.Create('timeout');
end;
function TSeekPreviewBytes.Write(const Buffer;Count:Longint):Longint;
begin
  Check;
  if (Count<0) or (Size>FLimit-Int64(Count)) then raise ESeekPreviewFetch.Create('byte-limit');
  Result:=inherited Write(Buffer,Count);
end;

function SeekPreviewOrigin(const URL:string):string;
var URI:TURI;Port:Integer;
begin
  Result:='';
  if not ValidSeekPreviewURL(URL) then Exit;
  try
    URI:=TURI.Create(URL);Port:=URI.Port;
    if Port<=0 then if SameText(URI.Scheme,'https') then Port:=443 else Port:=80;
    Result:=LowerCase(URI.Scheme)+'://'+LowerCase(URI.Host)+':'+IntToStr(Port);
  except Result:='';end;
end;

function SafeHeader(const Name,Value:string):Boolean;
begin
  Result:=False;
  if (Name='') or (Length(Name)>128) or (Length(Value)>8192) then Exit;
  for var C in Name do if not CharInSet(C,['A'..'Z','a'..'z','0'..'9','-']) then Exit;
  for var C in Value do if (C<' ') or (C=#127) then Exit;
  if MatchText(Name,['Host','Connection','Content-Length','Transfer-Encoding','Range',
    'Proxy-Authorization','Proxy-Connection','Accept-Encoding','Expect','Upgrade']) or
    StartsText('Proxy-',Name) then Exit;
  Result:=True;
end;

function SeekPreviewAssetKey(const Locator:string;const Track:TSeekPreviewTrack):string;
var Seed:string;
begin
  Seed:='seek-preview-asset-v1'+#0+Locator+#0+Track.HeaderOrigin+#0+Track.UserAgent+#0+Track.Referrer;
  for var Header in Track.Headers do Seed:=Seed+#0+Header.Name+#0+Header.Value;
  Result:=THashSHA2.GetHashString(Seed);
end;

function SafeLocalParents(const Path:string):Boolean;
var Current,Parent,RootPath:string;Attributes:DWORD;
begin
  Result:=False;
  try
    Current:=TPath.GetFullPath(Path);RootPath:=ExcludeTrailingPathDelimiter(TPath.GetPathRoot(Current));
    for var Depth:=0 to 63 do
    begin
      Attributes:=GetFileAttributes(PChar(Current));
      if (Attributes=INVALID_FILE_ATTRIBUTES) or ((Attributes and FILE_ATTRIBUTE_REPARSE_POINT)<>0) then Exit;
      if SameText(ExcludeTrailingPathDelimiter(Current),RootPath) then Exit(True);
      Parent:=ExcludeTrailingPathDelimiter(ExtractFileDir(Current));
      if (Parent='') or SameText(Parent,Current) then Exit(True);
      Current:=Parent;
    end;
  except Result:=False;end;
end;

function SeekPreviewLocalIdentity(const Path:string;out Identity:string):Boolean;
var Handle:THandle;Info:TByHandleFileInformation;FileSize,Modified,Index:UInt64;
begin
  Result:=False;Identity:='';
  if (Path='') or (Length(Path)>32700) or Path.Contains(#0) or Path.Contains('://') then Exit;
  if not SafeLocalParents(Path) then Exit;
  Handle:=CreateFile(PChar(Path),FILE_READ_ATTRIBUTES,FILE_SHARE_READ or FILE_SHARE_WRITE or FILE_SHARE_DELETE,
    nil,OPEN_EXISTING,FILE_FLAG_OPEN_REPARSE_POINT,0);
  if Handle=INVALID_HANDLE_VALUE then Exit;
  try
    if not GetFileInformationByHandle(Handle,Info) or
      ((Info.dwFileAttributes and (FILE_ATTRIBUTE_DIRECTORY or FILE_ATTRIBUTE_REPARSE_POINT))<>0) then Exit;
    FileSize:=(UInt64(Info.nFileSizeHigh) shl 32) or Info.nFileSizeLow;
    Modified:=(UInt64(Info.ftLastWriteTime.dwHighDateTime) shl 32) or Info.ftLastWriteTime.dwLowDateTime;
    Index:=(UInt64(Info.nFileIndexHigh) shl 32) or Info.nFileIndexLow;
    Identity:=THashSHA2.GetHashString(LowerCase(TPath.GetFullPath(Path))+#0+UIntToStr(FileSize)+#0+
      UIntToStr(Modified)+#0+UIntToStr(Info.dwVolumeSerialNumber)+#0+UIntToStr(Index));
    Result:=True;
  finally CloseHandle(Handle);end;
end;

function ReadLocalAsset(const Path:string;MaximumBytes:Integer;Deadline:UInt64;
  const Cancel:TFunc<Boolean>;out Data:TBytes):Boolean;
var Handle:THandle;Info:TByHandleFileInformation;ReadCount,At,Chunk:DWORD;
begin
  Result:=False;Data:=nil;
  if not SafeLocalParents(Path) then Exit;
  Handle:=CreateFile(PChar(Path),GENERIC_READ,FILE_SHARE_READ,nil,OPEN_EXISTING,
    FILE_FLAG_OPEN_REPARSE_POINT or FILE_FLAG_SEQUENTIAL_SCAN,0);
  if Handle=INVALID_HANDLE_VALUE then Exit;
  try
    if not GetFileInformationByHandle(Handle,Info) or
      ((Info.dwFileAttributes and (FILE_ATTRIBUTE_DIRECTORY or FILE_ATTRIBUTE_REPARSE_POINT))<>0) or
      (Info.nFileSizeHigh<>0) or (Info.nFileSizeLow=0) or (Info.nFileSizeLow>Cardinal(MaximumBytes)) then Exit;
    SetLength(Data,Info.nFileSizeLow);At:=0;
    while At<Cardinal(Length(Data)) do
    begin
      if (Assigned(Cancel) and Cancel()) or (GetTickCount64>=Deadline) then Exit;
      Chunk:=Cardinal(Length(Data))-At;if Chunk>65536 then Chunk:=65536;
      if not ReadFile(Handle,Data[At],Chunk,ReadCount,nil) or (ReadCount=0) then Exit;
      Inc(At,ReadCount);
    end;
    Result:=not (Assigned(Cancel) and Cancel());
  finally CloseHandle(Handle);if not Result then Data:=nil;end;
end;

function FetchSeekPreviewAsset(const Locator:string;const Track:TSeekPreviewTrack;
  MaximumBytes:Integer;const Cancel:TFunc<Boolean>;out Data:TBytes;
  out FinalLocation,ErrorCode:string):Boolean;
var Address,Next,CredentialOrigin,BeforeIdentity,AfterIdentity:string;
  Deadline:UInt64;HTTP:THTTPClient;Buffer:TSeekPreviewBytes;Receiver:THTTPReceiveAdapter;
  Response:IHTTPResponse;
begin
  Result:=False;Data:=nil;FinalLocation:='';ErrorCode:='unavailable';
  if (MaximumBytes<1) or (MaximumBytes>SeekPreviewImageByteLimit) or
    (Length(Locator)>32700) or (Length(Track.Headers)>32) then Exit;
  if Assigned(Cancel) and Cancel() then begin ErrorCode:='cancelled';Exit;end;
  Deadline:=GetTickCount64+8000;
  try
    if not ValidSeekPreviewURL(Locator) then
    begin
      if Locator.Contains('://') or Locator.Contains(#0) or not TPath.IsPathRooted(Locator) then Exit;
      if not SeekPreviewLocalIdentity(Locator,BeforeIdentity) or
        not ReadLocalAsset(Locator,MaximumBytes,Deadline,Cancel,Data) or
        not SeekPreviewLocalIdentity(Locator,AfterIdentity) or (BeforeIdentity<>AfterIdentity) then
      begin Data:=nil;Exit;end;
      FinalLocation:=Locator;ErrorCode:='';Exit(True);
    end;
    CredentialOrigin:=SeekPreviewOrigin(Track.HeaderOrigin);
    if Track.HeaderOrigin='' then CredentialOrigin:=SeekPreviewOrigin(Locator);
    Address:=Locator;
    for var Hop:=0 to 3 do
    begin
      HTTP:=nil;Buffer:=nil;Receiver:=nil;
      try
        if (Assigned(Cancel) and Cancel()) or (GetTickCount64>=Deadline) then Exit;
        HTTP:=THTTPClient.Create;HTTP.HandleRedirects:=False;
        HTTP.ConnectionTimeout:=2500;HTTP.ResponseTimeout:=2500;
        HTTP.SecureProtocols:=[THTTPSecureProtocol.TLS12];
        HTTP.UserAgent:='VLCModern-Preview/1';
        HTTP.CustomHeaders['Accept-Encoding']:='identity';
        // A fresh client per hop/image isolates response cookies. Credentials
        // are replayed only to their exact scheme+host+effective-port origin.
        if SeekPreviewOrigin(Address)=CredentialOrigin then
        begin
          if (Track.UserAgent<>'') and SafeHeader('User-Agent',Track.UserAgent) then HTTP.UserAgent:=Track.UserAgent;
          if (Track.Referrer<>'') and SafeHeader('Referer',Track.Referrer) then HTTP.CustomHeaders['Referer']:=Track.Referrer;
          for var Header in Track.Headers do
            if SafeHeader(Header.Name,Header.Value) then HTTP.CustomHeaders[Header.Name]:=Header.Value;
        end;
        Buffer:=TSeekPreviewBytes.Create(MaximumBytes,Deadline,Cancel);
        Receiver:=THTTPReceiveAdapter.Create(
          procedure(const Sender:TObject;ContentLength,ReadCount:Int64;var Abort:Boolean)
          begin
            try Buffer.Check;except Abort:=True;end;
            Abort:=Abort or (ContentLength>MaximumBytes) or (ReadCount>MaximumBytes);
          end);
        HTTP.OnReceiveData:=Receiver.Receive;
        Response:=HTTP.Get(Address,Buffer);Buffer.Check;
        if Response.StatusCode=200 then
        begin
          if (Buffer.Size=0) or (Buffer.Size>MaximumBytes) or
            ((Response.ContentLength>=0) and (Response.ContentLength<>Buffer.Size)) then Exit;
          SetLength(Data,Buffer.Size);Move(Buffer.Memory^,Data[0],Buffer.Size);
          FinalLocation:=Address;ErrorCode:='';Exit(True);
        end;
        if (Hop=3) or ((Response.StatusCode<>301) and (Response.StatusCode<>302) and
          (Response.StatusCode<>303) and (Response.StatusCode<>307) and (Response.StatusCode<>308)) then Exit;
        if not ResolveSeekPreviewURL(Address,Response.HeaderValue['Location'],Next) or
          not ValidSeekPreviewURL(Next) or
          (StartsText('https://',Address) and not StartsText('https://',Next)) then
        begin ErrorCode:='redirect-rejected';Exit;end;
        Address:=Next;
      finally
        Response:=nil;
        if HTTP<>nil then HTTP.OnReceiveData:=nil;
        HTTP.Free;Receiver.Free;Buffer.Free;
      end;
    end;
  except
    on E:ESeekPreviewFetch do ErrorCode:=E.Message;
    on E:Exception do ErrorCode:='request-failed';
  end;
  if Assigned(Cancel) and Cancel() then ErrorCode:='cancelled';
  Data:=nil;
end;

end.
