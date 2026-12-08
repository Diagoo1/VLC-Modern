unit IPTVHLSStage;

interface

uses System.SysUtils;

type
  IIPTVHLSStage=interface
    ['{5C4C3F27-03A4-438B-9272-B296AC2DD2D5}']
    function LocalPlaylist:string;
    function DurationMilliseconds:Int64;
    function NetworkBytes:Int64;
    function HasEndList:Boolean;
    function ReloadDelayMS:Cardinal;
    function StallTimeoutMS:Cardinal;
    // A single owning worker refreshes live input. The child reads only the
    // atomically published local files. Do not call Refresh concurrently.
    function Refresh(out ErrorCode:string):Boolean;
    // Call only after all consumers have joined and the verified output has
    // committed. A checkpoint stage otherwise survives pause/process failure.
    procedure DiscardCheckpoint;
  end;

// No connection lease is acquired here: the caller holds exactly one account
// lease throughout staging, remux/probe and final join. Keep Stage alive until
// every consumer has exited. Its destructor removes only its owned directory.
function StageIPTVHLSVOD(const URL,Directory:string;
  const Options:TArray<string>;const Cancel:TFunc<Boolean>;
  const Throttle:TProc<Integer>;const Progress:TProc<Int64,Int64>;
  out Stage:IIPTVHLSStage;out ErrorCode:string):Boolean;
function StageIPTVHLSLive(const URL,Directory:string;
  const Options:TArray<string>;const Cancel:TFunc<Boolean>;
  out Stage:IIPTVHLSStage;out ErrorCode:string):Boolean;
function StageIPTVHLSVODCheckpoint(const URL,Directory,Identity:string;
  const Options:TArray<string>;const Cancel:TFunc<Boolean>;
  const Throttle:TProc<Integer>;const Progress:TProc<Int64,Int64>;
  out Stage:IIPTVHLSStage;out ErrorCode:string):Boolean;
function DiscardIPTVHLSCheckpoint(const Directory,Identity:string):Boolean;

implementation

uses IPTVSecrets, Winapi.Windows, System.Classes, System.IOUtils, System.Math,
  System.Hash, System.StrUtils, System.RegularExpressions, System.JSON,
  System.Generics.Collections, System.Net.HttpClient, System.Net.URLClient,
  IPTVCatalogSupport, IPTVHLSPlaylist, IPTVHLSCrypto, IPTVHLSMapGuard, PlaylistSource;
{$IFDEF QA_HOOK}var QASite:string;{$ENDIF}

const ManifestLimit=1024*1024; ResourceLimit=4096;
  SegmentLimit:Int64=64*Int64(1024)*1024;
  VODLimit:Int64=16*Int64(1024)*1024*1024;
  LiveLimit:Int64=256*Int64(1024)*1024;
  StorageReserve:Int64=32*Int64(1024)*1024;

type
  EHLSStage=class(Exception);
  THLSCachedResource=record Name,SHA256:string;Bytes:Int64;Generation:Integer;end;
  THLSLiveWindow=record FirstSequence,LastSequence:Int64;end;
  THLSStage=class;
  THLSOutput=class(TStream)
  private
    FTarget:TStream;FOwner:THLSStage;FLimit:Int64;
  public
    constructor Create(Target:TStream;Owner:THLSStage;Limit:Int64);
    function Read(var Buffer;Count:Longint):Longint;override;
    function Write(const Buffer;Count:Longint):Longint;override;
    function Seek(const Offset:Int64;Origin:TSeekOrigin):Int64;override;
  end;
  THLSStage=class(TInterfacedObject,IIPTVHLSStage)
  private
    FURL,FDirectory,FLocalPlaylist:string;
    FHTTP:THTTPClient;FLease:THandle;
    FCancel:TFunc<Boolean>;FThrottle:TProc<Integer>;FProgress:TProc<Int64,Int64>;
    FResources:TDictionary<string,THLSCachedResource>;
    FKeys:TDictionary<string,TBytes>;
    FActive,FProcessed,FSelections:TDictionary<string,string>;
    FLiveWindows:TDictionary<string,THLSLiveWindow>;
    FMapGuard:TIPTVHLSMapGuard;
    FGeneration,FPlaylistCount:Integer;
    FNetworkBytes,FCacheBytes,FDurationMS:Int64;
    FLive,FEndList,FCheckpoint,FDiscardCheckpoint,FDirectoryOwned:Boolean;
    FIdentity:string;FReloadMS,FStallMS:Cardinal;FStarted:UInt64;
    procedure Check;
    procedure Received(Count:Integer);
    procedure OnReceive(const Sender:TObject;AContentLength,AReadCount:Int64;var Abort:Boolean);
    function Get(const Address:string;Destination:TStream;Limit:Int64;
      const Range:TIPTVHLSRange;out FinalAddress:string):IHTTPResponse;
    function FetchManifest(const Address:string):TIPTVHLSPlaylist;
    function FetchKey(const Address:string):TBytes;
    function StageResource(const Address:string;const Range:TIPTVHLSRange;
      const Key:TIPTVHLSKey;const Epoch:string):string;
    function StagePlaylist(const Address:string;Depth:Integer):string;
    procedure Publish(const Name,Text:string);
    procedure ClearKeys;
    procedure Prune;
    procedure SaveCheckpoint;
    procedure LoadCheckpoint;
  public
    constructor Create(const URL,Directory:string;const Options:TArray<string>;
      const Cancel:TFunc<Boolean>;const Throttle:TProc<Integer>;
      const Progress:TProc<Int64,Int64>;Live:Boolean;const Identity:string='');
    destructor Destroy;override;
    function LocalPlaylist:string;
    function DurationMilliseconds:Int64;
    function NetworkBytes:Int64;
    function HasEndList:Boolean;
    function ReloadDelayMS:Cardinal;
    function StallTimeoutMS:Cardinal;
    function Refresh(out ErrorCode:string):Boolean;
    procedure DiscardCheckpoint;
  end;

function HLSSecurityDescriptor(Text:PWideChar;Revision:DWORD;out Descriptor:Pointer;Size:Pointer):BOOL;stdcall;
  external advapi32 name 'ConvertStringSecurityDescriptorToSecurityDescriptorW';
function HLSSidText(SID:PSID;out Text:PWideChar):BOOL;stdcall;
  external advapi32 name 'ConvertSidToStringSidW';

function OwnerSID:string;
begin
  Result:='';var Token:THandle;
  if not OpenProcessToken(GetCurrentProcess,TOKEN_QUERY,Token) then RaiseLastOSError;
  try
    var Required:DWORD:=0;GetTokenInformation(Token,TokenUser,nil,0,Required);
    if (Required=0) or (Required>65536) then raise EHLSStage.Create('hls-user-token-invalid');
    var Data:TBytes;SetLength(Data,Required);
    if not GetTokenInformation(Token,TokenUser,@Data[0],Required,Required) then RaiseLastOSError;
    var Text:PWideChar:=nil;
    if not HLSSidText(PTokenUser(@Data[0]).User.Sid,Text) then RaiseLastOSError;
    try Result:=Text;finally LocalFree(HLOCAL(Text));end;
  finally CloseHandle(Token);end;
end;

procedure CheckDirectory(const Directory:string);
begin
  var Current:=TPath.GetFullPath(Directory);
  while Current<>'' do
  begin
    var Attr:=GetFileAttributes(PChar(Current));
    if (Attr=INVALID_FILE_ATTRIBUTES) or ((Attr and FILE_ATTRIBUTE_DIRECTORY)=0) or
      ((Attr and FILE_ATTRIBUTE_REPARSE_POINT)<>0) then raise EHLSStage.Create('hls-unsafe-stage-directory');
    var Parent:=ExtractFileDir(Current);
    if (Parent='') or SameText(Parent,Current) then Break;
    // ExtractFileDir(C:\folder) returns C:\; keep the root slash intact.
    Current:=Parent;
  end;
end;

constructor THLSOutput.Create(Target:TStream;Owner:THLSStage;Limit:Int64);
begin inherited Create;FTarget:=Target;FOwner:=Owner;FLimit:=Limit;end;
function THLSOutput.Read(var Buffer;Count:Longint):Longint;
begin Result:=FTarget.Read(Buffer,Count);end;
function THLSOutput.Seek(const Offset:Int64;Origin:TSeekOrigin):Int64;
begin Result:=FTarget.Seek(Offset,Origin);end;
function THLSOutput.Write(const Buffer;Count:Longint):Longint;
begin
  FOwner.Check;
  if (Count<0) or (FTarget.Position>FLimit-Count) then raise EHLSStage.Create('hls-resource-limit');
  FOwner.Received(Count);Result:=FTarget.Write(Buffer,Count);
end;

constructor THLSStage.Create(const URL,Directory:string;const Options:TArray<string>;
  const Cancel:TFunc<Boolean>;const Throttle:TProc<Integer>;
  const Progress:TProc<Int64,Int64>;Live:Boolean;const Identity:string);
begin
  inherited Create;FLease:=INVALID_HANDLE_VALUE;
  FURL:=IPTVHLSReference(URL,URL);FCancel:=Cancel;FThrottle:=Throttle;FProgress:=Progress;
  FLive:=Live;FStarted:=GetTickCount64;FReloadMS:=2000;FStallMS:=20000;
  if (Identity<>'') and ((Length(Identity)>4096) or Live) then raise EHLSStage.Create('hls-checkpoint-identity-invalid');
  FCheckpoint:=Identity<>'';if FCheckpoint then FIdentity:=LowerCase(THashSHA2.GetHashString(Identity));
  FResources:=TDictionary<string,THLSCachedResource>.Create;
  FKeys:=TDictionary<string,TBytes>.Create;FActive:=TDictionary<string,string>.Create;
  FProcessed:=TDictionary<string,string>.Create;FSelections:=TDictionary<string,string>.Create;
  FLiveWindows:=TDictionary<string,THLSLiveWindow>.Create;
  FMapGuard:=TIPTVHLSMapGuard.Create;
  if not TPath.IsPathRooted(Directory) then raise EHLSStage.Create('hls-stage-needs-absolute-directory');
  CheckDirectory(Directory);
  var ID:=TGUID.NewGuid.ToString.Replace('{','').Replace('}','').Replace('-','');
  var NewDirectory:=TPath.Combine(Directory,'hls-stage-'+LowerCase(ID));
  if FCheckpoint then NewDirectory:=TPath.Combine(Directory,'hls-resume-'+FIdentity);
  var Descriptor:Pointer:=nil;
  var SDDL:='D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OICI;FA;;;'+OwnerSID+')';
  if not HLSSecurityDescriptor(PChar(SDDL),1,Descriptor,nil) then RaiseLastOSError;
  try
    var SA:TSecurityAttributes;SA.nLength:=SizeOf(SA);SA.lpSecurityDescriptor:=Descriptor;SA.bInheritHandle:=False;
    var Created:=Winapi.Windows.CreateDirectory(PChar(NewDirectory),@SA);
    if not Created and (not FCheckpoint or (GetLastError<>ERROR_ALREADY_EXISTS)) then RaiseLastOSError;
    FDirectory:=NewDirectory;
    FDirectoryOwned:=Created;
  finally LocalFree(HLOCAL(Descriptor));end;
  CheckDirectory(FDirectory);
  FLease:=CreateFile(PChar(TPath.Combine(FDirectory,'.lease')),GENERIC_READ or GENERIC_WRITE,
    0,nil,OPEN_ALWAYS,FILE_ATTRIBUTE_HIDDEN,0);
  if FLease=INVALID_HANDLE_VALUE then RaiseLastOSError;
  if FCheckpoint then
  begin
    if not FDirectoryOwned then LoadCheckpoint else SaveCheckpoint;
    FDirectoryOwned:=True;
  end;
  FHTTP:=THTTPClient.Create;FHTTP.HandleRedirects:=False;
  FHTTP.ConnectionTimeout:=5000;FHTTP.ResponseTimeout:=10000;
  FHTTP.UserAgent:='VLCModern-HLS/1';FHTTP.OnReceiveData:=OnReceive;
  for var Option in Options do
  begin
    if (Length(Option)>4096) or TRegEx.IsMatch(Option,'[\x00-\x1f\x7f]') then
      raise EHLSStage.Create('hls-invalid-playback-option');
    if StartsText(':http-user-agent=',Option) then FHTTP.UserAgent:=Copy(Option,18,MaxInt)
    else if StartsText(':http-referrer=',Option) then FHTTP.CustomHeaders['Referer']:=Copy(Option,16,MaxInt);
  end;
end;

destructor THLSStage.Destroy;
begin
  if FHTTP<>nil then begin FHTTP.OnReceiveData:=nil;FHTTP.Free;end;
  if FCheckpoint and FDirectoryOwned and not FDiscardCheckpoint then
    try SaveCheckpoint;except end;
  ClearKeys;FKeys.Free;FResources.Free;FActive.Free;FProcessed.Free;FSelections.Free;FLiveWindows.Free;FMapGuard.Free;
  if FLease<>INVALID_HANDLE_VALUE then CloseHandle(FLease);
  if (FDirectory<>'') and FDirectoryOwned and (not FCheckpoint or FDiscardCheckpoint) then
  begin
    // This is the exact random directory created by this instance. No recursive
    // deletion, traversal or deletion of a caller's directory is performed.
    try
      var Search:TSearchRec;
      if FindFirst(TPath.Combine(FDirectory,'*'),faAnyFile,Search)=0 then
      try
        repeat
          if (Search.Attr and (faDirectory or faSymLink))=0 then
            if (Search.Name='.lease') or (Search.Name='.checkpoint') or (Search.Name='.checkpoint.tmp') or TRegEx.IsMatch(Search.Name,
              '\A[0-9a-f]{64}\.(?:bin|m3u8|part|clear|pending)\z') then
              System.SysUtils.DeleteFile(TPath.Combine(FDirectory,Search.Name));
        until FindNext(Search)<>0;
      finally System.SysUtils.FindClose(Search);end;
      RemoveDir(FDirectory);
    except end;
  end;
  inherited;
end;

procedure THLSStage.Check;
begin
  if Assigned(FCancel) and FCancel() then raise EAbort.Create('hls-paused');
  if GetTickCount64-FStarted>24*UInt64(60)*60*1000 then raise EHLSStage.Create('hls-session-deadline');
end;

procedure THLSStage.Received(Count:Integer);
begin
  if (not FLive) and (FNetworkBytes>VODLimit-Count) then raise EHLSStage.Create('hls-total-byte-limit');
  if Assigned(FThrottle) then FThrottle(Count);
  Inc(FNetworkBytes,Count);
  if Assigned(FProgress) then FProgress(FNetworkBytes,-1);
end;

procedure THLSStage.OnReceive(const Sender:TObject;AContentLength,AReadCount:Int64;var Abort:Boolean);
begin
  Abort:=(Assigned(FCancel) and FCancel()) or
    (GetTickCount64-FStarted>24*UInt64(60)*60*1000);
end;

function THLSStage.Get(const Address:string;Destination:TStream;Limit:Int64;
  const Range:TIPTVHLSRange;out FinalAddress:string):IHTTPResponse;
begin
  Result:=nil;Check;FinalAddress:=Address;
  var Headers:TNetHeaders:=[TNameValuePair.Create('Accept-Encoding','identity')];
  if Range.Count>0 then
  begin
    Limit:=Min(Limit,Range.Count);
    Headers:=Headers+[TNameValuePair.Create('Range','bytes='+IntToStr(Range.Offset)+'-'+IntToStr(Range.Offset+Range.Count-1))];
  end;
  // Small redirect/error bodies may be larger than a 16-byte AES key/range.
  // They remain bounded and are discarded; the final response must fit Limit.
  var Output:=THLSOutput.Create(Destination,Self,Max(Limit,Int64(65536)));
  try
    for var Redirect:=0 to 3 do
    begin
      var Isolated:THTTPClient:=nil;var Client:=FHTTP;
      try
        if not IsSameHTTPOrigin(FURL,FinalAddress) then
        begin
          // A fresh cookie jar has no provider custom headers, including on
          // redirects. Signed query components are never invented/copied.
          Isolated:=THTTPClient.Create;Client:=Isolated;
          Client.HandleRedirects:=False;Client.ConnectionTimeout:=5000;Client.ResponseTimeout:=10000;
          Client.UserAgent:='VLCModern-HLS/1';Client.OnReceiveData:=OnReceive;
        end;
        Result:=Client.Get(FinalAddress,Output,Headers);Check;
      finally if Isolated<>nil then begin Isolated.OnReceiveData:=nil;Isolated.Free;end;end;
      if (Result.StatusCode<>301) and (Result.StatusCode<>302) and (Result.StatusCode<>303) and
        (Result.StatusCode<>307) and (Result.StatusCode<>308) then Break;
      if Redirect=3 then raise EHLSStage.Create('hls-redirect-limit');
      var Next:=IPTVHLSReference(FinalAddress,Result.HeaderValue['Location']);
      if Next=FinalAddress then raise EHLSStage.Create('hls-redirect-loop');
      FinalAddress:=Next;Destination.Size:=0;Destination.Position:=0;
    end;
    if (Result.StatusCode=401) or (Result.StatusCode=403) then raise EHLSStage.Create('hls-auth-expired');
    var Status:=200;if Range.Count>0 then Status:=206;
    if (Result.StatusCode<>Status) or (Destination.Size=0) or (Destination.Size>Limit) or
      ((Result.ContentLength>=0) and (Result.ContentLength<>Destination.Size)) then
      raise EHLSStage.Create('hls-resource-http-failed');
    if (Result.HeaderValue['Content-Encoding']<>'') and
      not SameText(Result.HeaderValue['Content-Encoding'],'identity') then
      raise EHLSStage.Create('hls-unexpected-content-encoding');
    if Range.Count>0 then
    begin
      var M:=TRegEx.Match(Result.HeaderValue['Content-Range'],'\Abytes ([0-9]+)-([0-9]+)/([0-9]+|\*)\z');
      if not M.Success or (Destination.Size<>Range.Count) or
        (StrToInt64Def(M.Groups[1].Value,-1)<>Range.Offset) or
        (StrToInt64Def(M.Groups[2].Value,-1)<>Range.Offset+Range.Count-1) or
        ((M.Groups[3].Value<>'*') and (StrToInt64Def(M.Groups[3].Value,-1)<Range.Offset+Range.Count)) then
        raise EHLSStage.Create('hls-range-response-mismatch');
    end;
  finally
    Output.Free;
  end;
end;

function THLSStage.FetchManifest(const Address:string):TIPTVHLSPlaylist;
begin
  {$IFDEF QA_HOOK}QASite:='fetchmanifest';{$ENDIF}
  Check;var Buffer:=TMemoryStream.Create;
  try
    var Range:=Default(TIPTVHLSRange);Range.Count:=-1;
    var FinalAddress:string;Get(Address,Buffer,ManifestLimit,Range,FinalAddress);
    var Bytes:TBytes;SetLength(Bytes,Buffer.Size);Buffer.Position:=0;Buffer.ReadBuffer(Bytes[0],Length(Bytes));
    var Encoding:=TUTF8Encoding.Create(False);var Text:string;
    try Text:=Encoding.GetString(Bytes);finally Encoding.Free;end;
    var Error:string;
    if not ParseIPTVHLSPlaylist(Text,FinalAddress,Result,Error) then raise EHLSStage.Create(Error);
  finally Buffer.Free;end;
end;

function THLSStage.FetchKey(const Address:string):TBytes;
begin
  if FKeys.TryGetValue(Address,Result) then Exit;
  if FKeys.Count>=64 then raise EHLSStage.Create('hls-key-rotation-limit');
  var Buffer:=TMemoryStream.Create;
  try
    var Range:=Default(TIPTVHLSRange);Range.Count:=-1;
    var FinalAddress:string;Get(Address,Buffer,16,Range,FinalAddress);
    if Buffer.Size<>16 then raise EHLSStage.Create('hls-aes-key-length');
    SetLength(Result,16);Buffer.Position:=0;Buffer.ReadBuffer(Result[0],16);
    FKeys.Add(Address,Result);
  finally
    if Buffer.Size>0 then SecureZeroMemory(Buffer.Memory,Buffer.Size);
    Buffer.Free;
  end;
end;

procedure THLSStage.ClearKeys;
begin
  if FKeys=nil then Exit;
  for var Pair in FKeys do
    if Length(Pair.Value)>0 then SecureZeroMemory(@Pair.Value[0],Length(Pair.Value));
  FKeys.Clear;
end;

function THLSStage.StageResource(const Address:string;const Range:TIPTVHLSRange;
  const Key:TIPTVHLSKey;const Epoch:string):string;
begin
  {$IFDEF QA_HOOK}QASite:='resource';{$ENDIF}
  Check;
  var Secret:TBytes:=nil;var KeyIdentity:='clear';
  if Key.AES128 then
  begin
    Secret:=FetchKey(Key.URL);
    var KeyHash := THashSHA2.Create;
    KeyHash.Update(Secret);
    KeyHash.Update(Key.IV);
    KeyIdentity := KeyHash.HashAsString;
  end;
  var ID:=LowerCase(THashSHA2.GetHashString(Address+#10+IntToStr(Range.Offset)+':'+
    IntToStr(Range.Count)+#10+KeyIdentity+#10+Epoch));
  var Cached:THLSCachedResource;
  if FResources.TryGetValue(ID,Cached) then
  begin
    Cached.Generation:=FGeneration;FResources.AddOrSetValue(ID,Cached);Exit(Cached.Name);
  end;
  if FResources.Count>=ResourceLimit then raise EHLSStage.Create('hls-resource-count-limit');
  var CacheLimit:=VODLimit;if FLive then CacheLimit:=LiveLimit;
  var FreeBytes,VolumeBytes:Int64;
  if not GetDiskFreeSpaceEx(PChar(FDirectory),FreeBytes,VolumeBytes,nil) or (FreeBytes<=StorageReserve) then
    raise EHLSStage.Create('hls-storage-low');
  // Encrypted resources temporarily need ciphertext and plaintext, each <=64MiB.
  var Limit:=Min(SegmentLimit,Min(CacheLimit-FCacheBytes,(FreeBytes-StorageReserve) div 2));
  if (Limit<1) or ((Range.Count>0) and (Range.Count>Limit)) then raise EHLSStage.Create('hls-stage-storage-limit');
  var Temp:=TPath.Combine(FDirectory,ID+'.part');var Clear:=TPath.Combine(FDirectory,ID+'.clear');
  Result:=ID+'.bin';var Final:=TPath.Combine(FDirectory,Result);
  try
    var Output:=TFileStream.Create(Temp,fmCreate);
    try
      var FinalAddress:string;Get(Address,Output,Limit,Range,FinalAddress);
      if not FlushFileBuffers(Output.Handle) then RaiseLastOSError;
    finally Output.Free;end;
    if Key.AES128 then
    begin
      DecryptIPTVAES128File(Temp,Clear,Secret,Key.IV,FCancel);
      if not System.SysUtils.DeleteFile(Temp) then raise EHLSStage.Create('hls-ciphertext-cleanup-failed');
      if not MoveFileEx(PChar(Clear),PChar(Temp),MOVEFILE_WRITE_THROUGH) then RaiseLastOSError;
    end;
    Check;
    Cached.Bytes:=TFile.GetSize(Temp);
    if (Cached.Bytes<=0) or (Cached.Bytes>Limit) then raise EHLSStage.Create('hls-empty-resource');
    var HashInput:=TFileStream.Create(Temp,fmOpenRead or fmShareDenyWrite);
    try
      var Hash:=THashSHA2.Create;var Block:TBytes;SetLength(Block,65536);
      while HashInput.Position<HashInput.Size do
      begin Check;var N:=HashInput.Read(Block[0],Length(Block));if N<=0 then raise EHLSStage.Create('hls-resource-read-failed');Hash.Update(Block[0],N);end;
      Cached.SHA256:=LowerCase(Hash.HashAsString);
    finally HashInput.Free;end;
    if not MoveFileEx(PChar(Temp),PChar(Final),MOVEFILE_WRITE_THROUGH) then RaiseLastOSError;
    Cached.Name:=Result;Cached.Generation:=FGeneration;
    FResources.Add(ID,Cached);Inc(FCacheBytes,Cached.Bytes);
    if FCheckpoint and (FResources.Count mod 16=0) then SaveCheckpoint;
  finally
    System.SysUtils.DeleteFile(Temp);System.SysUtils.DeleteFile(Clear);
    // The key cache owns and zeroes Secret after this refresh. No key file is
    // ever created, and no crypto protocol is exposed to the child process.
    Secret:=nil;
  end;
end;

procedure THLSStage.Publish(const Name,Text:string);
begin
  {$IFDEF QA_HOOK}QASite:='publish';{$ENDIF}
  Check;var Path:=TPath.Combine(FDirectory,Name);
  var Temporary:=ChangeFileExt(Path,'.pending');
  var Bytes:=TEncoding.UTF8.GetBytes(Text);
  if (Length(Bytes)=0) or (Length(Bytes)>ManifestLimit) then raise EHLSStage.Create('hls-local-manifest-limit');
  try
    {$IFDEF QA_HOOK}QASite:='publish-create';{$ENDIF}
    var Output:=TFileStream.Create(Temporary,fmCreate);
    try
      Output.WriteBuffer(Bytes[0],Length(Bytes));
      if not FlushFileBuffers(Output.Handle) then RaiseLastOSError;
    finally Output.Free;end;
    // FFmpeg opens a local playlist briefly. Bounded retry handles a reader
    // that has not requested delete sharing without exposing a partial file.
    // Windows reports a replace over a file another process holds open without
    // delete sharing as either a sharing violation or access denied.
    for var Attempt:=0 to 50 do
    begin
      Check;
      {$IFDEF QA_HOOK}QASite:='publish-move'+IntToStr(Attempt);{$ENDIF}
      if MoveFileEx(PChar(Temporary),PChar(Path),MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then Exit;
      var Code:=GetLastError;
      if (Code<>ERROR_SHARING_VIOLATION) and (Code<>ERROR_ACCESS_DENIED) then RaiseLastOSError;
      if (Attempt>=10) and FileExists(Path) then
      begin
        // A long-lived reader (FFmpeg keeps its input playlist open without
        // delete sharing) forbids replacement; reload opens the path again, so
        // rewrite it in place with a single write, then trim any stale tail.
        var Live:=TFileStream.Create(Path,fmOpenReadWrite or fmShareDenyNone);
        try
          Live.WriteBuffer(Bytes[0],Length(Bytes));Live.Size:=Length(Bytes);
          FlushFileBuffers(Live.Handle);
        finally Live.Free;end;
        Exit;
      end;
      if Attempt=50 then RaiseLastOSError;
      Sleep(20);
    end;
  finally System.SysUtils.DeleteFile(Temporary);end;
end;

function THLSStage.StagePlaylist(const Address:string;Depth:Integer):string;
begin
  Check;
  if (Depth>4) or FActive.ContainsKey(Address) then raise EHLSStage.Create('hls-playlist-cycle-or-depth');
  if FProcessed.TryGetValue(Address,Result) then Exit;
  Inc(FPlaylistCount);if FPlaylistCount>12 then raise EHLSStage.Create('hls-playlist-count-limit');
  FActive.Add(Address,'');
  try
    var P:=FetchManifest(Address);
    Result:=LowerCase(THashSHA2.GetHashString(Address))+'.m3u8';
    var Lines:=TStringList.Create;
    try
      Lines.LineBreak:=#10;Lines.Add('#EXTM3U');Lines.Add('#EXT-X-VERSION:7');
      if P.Independent then Lines.Add('#EXT-X-INDEPENDENT-SEGMENTS');
      if P.Master then
      begin
        var Selected:=0;
        for var I:=1 to High(P.Variants) do
          if (FLive and (P.Variants[I].Bandwidth<P.Variants[Selected].Bandwidth)) or
            ((not FLive) and (P.Variants[I].Bandwidth>P.Variants[Selected].Bandwidth)) then Selected:=I;
        var V:=P.Variants[Selected];
        var MainName:=StagePlaylist(V.URL,Depth+1);
        var GroupAttributes:='';
        var Selection:=V.URL;
        for var KindIndex:=0 to 1 do
        begin
          var Kind:='AUDIO';if KindIndex=1 then Kind:='VIDEO';
          var Group:=V.AudioGroup;if Kind='VIDEO' then Group:=V.VideoGroup;
          if Group='' then Continue;
          var Best:=-1;
          for var I:=0 to High(P.Renditions) do
          begin
            var R:=P.Renditions[I];
            if (R.Kind<>Kind) or (R.GroupID<>Group) then Continue;
            if (Best<0) or (R.IsDefault and not P.Renditions[Best].IsDefault) or
              (R.AutoSelect and not P.Renditions[Best].AutoSelect and not P.Renditions[Best].IsDefault) then Best:=I;
          end;
          if Best<0 then raise EHLSStage.Create('hls-rendition-group-missing');
          var R:=P.Renditions[Best];
          // URI-less renditions are already multiplexed in the main stream.
          if R.URL='' then Continue;
          Selection:=Selection+#10+Kind+':'+R.URL;
          var Child:=StagePlaylist(R.URL,Depth+1);
          var SafeGroup:=LowerCase(Kind);
          Lines.Add('#EXT-X-MEDIA:TYPE='+Kind+',GROUP-ID="'+SafeGroup+'",NAME="'+SafeGroup+
            '",DEFAULT=YES,AUTOSELECT=YES,URI="'+Child+'"');
          GroupAttributes:=GroupAttributes+','+Kind+'="'+SafeGroup+'"';
        end;
        var PreviousSelection:string;
        if FSelections.TryGetValue(Address,PreviousSelection) and (PreviousSelection<>Selection) then
          raise EHLSStage.Create('hls-master-selection-changed');
        FSelections.AddOrSetValue(Address,Selection);
        Lines.Add('#EXT-X-STREAM-INF:BANDWIDTH='+IntToStr(V.Bandwidth)+GroupAttributes);
        Lines.Add(MainName);
      end
      else
      begin
        if not FLive and not P.EndList then raise EHLSStage.Create('hls-vod-needs-endlist');
        FEndList:=FEndList and P.EndList;
        FDurationMS:=Max(FDurationMS,P.DurationMS);
        FReloadMS:=Min(FReloadMS,Cardinal(EnsureRange(P.TargetDuration*500,500,5000)));
        FStallMS:=Max(FStallMS,Cardinal(EnsureRange(P.TargetDuration*3000,20000,300000)));
        var First:=0;
        if FLive then
        begin
          // Retain enough complete segments for an ordinary HLS reader to
          // start three target durations from the edge, with a hard row cap.
          var Window:Int64:=0;First:=Length(P.Segments);
          while (First>0) and ((Window<4*Int64(P.TargetDuration)*1000) or (Length(P.Segments)-First<4)) do
          begin Dec(First);Inc(Window,P.Segments[First].DurationMS);end;
          var Previous:THLSLiveWindow;
          if FLiveWindows.TryGetValue(Address,Previous) then
          begin
            if (P.Segments[0].Sequence<Previous.FirstSequence) or
              (P.Segments[High(P.Segments)].Sequence<Previous.LastSequence) then
              raise EHLSStage.Create('hls-live-sequence-regressed');
            if P.Segments[0].Sequence>Previous.LastSequence+1 then
              raise EHLSStage.Create('hls-live-window-lost');
            // A delayed refresh must stage every newly announced sequence,
            // even if the ordinary four-target startup tail is now shorter.
            while (First>0) and (P.Segments[First].Sequence>Previous.LastSequence+1) do Dec(First);
          end;
          if Length(P.Segments)-First>64 then raise EHLSStage.Create('hls-live-window-limit');
        end;
        Lines.Add('#EXT-X-TARGETDURATION:'+IntToStr(P.TargetDuration));
        Lines.Add('#EXT-X-MEDIA-SEQUENCE:'+IntToStr(P.Segments[First].Sequence));
        var DSeq:=P.Segments[First].DiscontinuitySequence;
        if P.Segments[First].Discontinuity then Dec(DSeq);
        Lines.Add('#EXT-X-DISCONTINUITY-SEQUENCE:'+IntToStr(DSeq));
        if not FLive then Lines.Add('#EXT-X-PLAYLIST-TYPE:VOD');
        var LastMap:='';
        for var I:=First to High(P.Segments) do
        begin
          var S:=P.Segments[I];
          if S.Gap then raise EHLSStage.Create('hls-source-segment-unavailable');
          if S.Discontinuity then Lines.Add('#EXT-X-DISCONTINUITY');
          if S.MapURL<>'' then
          begin
            var MapName:=StageResource(S.MapURL,S.MapRange,S.MapKey,'map:'+IntToStr(S.DiscontinuitySequence)+':'+IntToStr(S.MapSequence));
            var MapResource:=FResources[ChangeFileExt(MapName,'')];
            FMapGuard.Verify(Address,TPath.Combine(FDirectory,MapName),MapResource.SHA256,FCancel);
            if MapName<>LastMap then
            begin Lines.Add('#EXT-X-MAP:URI="'+MapName+'"');LastMap:=MapName;end;
          end
          else if LastMap<>'' then raise EHLSStage.Create('hls-initialization-map-disappeared');
          var SegmentName:=StageResource(S.URL,S.Range,S.Key,'segment:'+IntToStr(S.Sequence));
          Lines.Add('#EXTINF:'+IntToStr(S.DurationMS div 1000)+'.'+Format('%.3d',[S.DurationMS mod 1000])+',');
          Lines.Add(SegmentName);
        end;
        if P.EndList then Lines.Add('#EXT-X-ENDLIST');
        if FLive then
        begin
          var Window:THLSLiveWindow;
          Window.FirstSequence:=P.Segments[0].Sequence;
          Window.LastSequence:=P.Segments[High(P.Segments)].Sequence;
          FLiveWindows.AddOrSetValue(Address,Window);
        end;
      end;
      Publish(Result,Lines.Text);
    finally Lines.Free;end;
    FProcessed.Add(Address,Result);
  finally FActive.Remove(Address);end;
end;

procedure THLSStage.Prune;
begin
  {$IFDEF QA_HOOK}QASite:='prune';{$ENDIF}
  if not FLive then Exit;
  var Remove:TArray<string>:=nil;
  for var Pair in FResources do
    if (Pair.Value.Generation<FGeneration-2) and
      not FMapGuard.KeepsFile(TPath.Combine(FDirectory,Pair.Value.Name)) then
      if System.SysUtils.DeleteFile(TPath.Combine(FDirectory,Pair.Value.Name)) then
      begin Dec(FCacheBytes,Pair.Value.Bytes);Remove:=Remove+[Pair.Key];end;
  for var ID in Remove do FResources.Remove(ID);
end;

function THLSStage.LocalPlaylist:string;
begin Result:=FLocalPlaylist;end;
function THLSStage.DurationMilliseconds:Int64;
begin Result:=FDurationMS;end;
function THLSStage.NetworkBytes:Int64;
begin Result:=FNetworkBytes;end;
function THLSStage.HasEndList:Boolean;
begin Result:=FEndList;end;
function THLSStage.ReloadDelayMS:Cardinal;
begin Result:=FReloadMS;end;
function THLSStage.StallTimeoutMS:Cardinal;
begin Result:=FStallMS;end;

function THLSStage.Refresh(out ErrorCode:string):Boolean;
begin
  Result:=False;ErrorCode:='';
  try
    Check;Inc(FGeneration);FPlaylistCount:=0;FEndList:=True;FDurationMS:=0;FReloadMS:=5000;
    FActive.Clear;FProcessed.Clear;ClearKeys;Prune;
    var Name:=StagePlaylist(FURL,0);
    FLocalPlaylist:=TPath.Combine(FDirectory,Name);Result:=True;
  except
    on E:EAbort do ErrorCode:='hls-paused';
    on E:EHLSStage do ErrorCode:=E.Message;
    on E:EIPTVHLSMapValidation do ErrorCode:=E.Message;
    on E:Exception do
    begin
      ErrorCode:='hls-stage-failed';
      {$IFDEF QA_HOOK}TFile.AppendAllText(ExtractFilePath(ParamStr(0))+'qa_ts.txt','stage['+QASite+'] '+E.ClassName+': '+E.Message+sLineBreak);{$ENDIF}
    end;
  end;
  ClearKeys;
  if FCheckpoint then
    try SaveCheckpoint;except Result:=False;ErrorCode:='hls-checkpoint-save-failed';end;
end;

procedure THLSStage.DiscardCheckpoint;
begin FDiscardCheckpoint:=True;end;

procedure THLSStage.SaveCheckpoint;
begin
  if not FCheckpoint or (FLease=INVALID_HANDLE_VALUE) then Exit;
  var Root:=TJSONObject.Create;
  try
    Root.AddPair('format','vlc-hls-stage-1');Root.AddPair('identity',FIdentity);
    Root.AddPair('source',LowerCase(THashSHA2.GetHashString(FURL)));
    var Rows:=TJSONArray.Create;Root.AddPair('resources',Rows);
    for var Pair in FResources do
    begin
      var Row:=TJSONObject.Create;Rows.AddElement(Row);Row.AddPair('id',Pair.Key);
      Row.AddPair('bytes',IntToStr(Pair.Value.Bytes));Row.AddPair('sha256',Pair.Value.SHA256);
    end;
    var Data:=ProtectIPTVData(TEncoding.UTF8.GetBytes(Root.ToJSON),True,ManifestLimit);
    if Length(Data)=0 then raise EHLSStage.Create('hls-checkpoint-protection-failed');
    var Temp:=TPath.Combine(FDirectory,'.checkpoint.tmp');
    try
      var Output:=TFileStream.Create(Temp,fmCreate);
      try Output.WriteBuffer(Data[0],Length(Data));if not FlushFileBuffers(Output.Handle) then RaiseLastOSError;
      finally Output.Free;end;
      if not MoveFileEx(PChar(Temp),PChar(TPath.Combine(FDirectory,'.checkpoint')),
        MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then RaiseLastOSError;
    finally System.SysUtils.DeleteFile(Temp);end;
  finally Root.Free;end;
end;

procedure THLSStage.LoadCheckpoint;
begin
  var Path:=TPath.Combine(FDirectory,'.checkpoint');
  if not TFile.Exists(Path) or (TFile.GetSize(Path)>ManifestLimit) then
    raise EHLSStage.Create('hls-checkpoint-unverifiable');
  var Data:=ProtectIPTVData(TFile.ReadAllBytes(Path),False,ManifestLimit);
  var Root:=TJSONObject.ParseJSONValue(TEncoding.UTF8.GetString(Data));
  try
    if not (Root is TJSONObject) or (Root.GetValue<string>('format','')<>'vlc-hls-stage-1') or
      (Root.GetValue<string>('identity','')<>FIdentity) then raise EHLSStage.Create('hls-checkpoint-invalid');
    var Rows:=Root.FindValue('resources');
    if not (Rows is TJSONArray) or (TJSONArray(Rows).Count>ResourceLimit) then raise EHLSStage.Create('hls-checkpoint-invalid');
    // A resolver can renew signed URLs. They are a new resource graph: do not
    // mix old bytes with it. Valid owned cache files are discarded and fetched
    // again; unchanged graphs resume only after every committed SHA verifies.
    var SameSource:=Root.GetValue<string>('source','')=LowerCase(THashSHA2.GetHashString(FURL));
    for var Row in TJSONArray(Rows) do
    begin
      Check;var ID:=Row.GetValue<string>('id','');var SHA:=Row.GetValue<string>('sha256','');
      var Bytes:=StrToInt64Def(Row.GetValue<string>('bytes',''),-1);
      if not TRegEx.IsMatch(ID,'\A[0-9a-f]{64}\z') or not TRegEx.IsMatch(SHA,'\A[0-9a-f]{64}\z') or
        (Bytes<=0) or (Bytes>SegmentLimit) or FResources.ContainsKey(ID) then raise EHLSStage.Create('hls-checkpoint-invalid');
      var Resource:=TPath.Combine(FDirectory,ID+'.bin');
      if not SameSource then begin System.SysUtils.DeleteFile(Resource);Continue;end;
      var Attr:=GetFileAttributes(PChar(Resource));
      if (Attr=INVALID_FILE_ATTRIBUTES) or ((Attr and (FILE_ATTRIBUTE_DIRECTORY or FILE_ATTRIBUTE_REPARSE_POINT))<>0) or
        (TFile.GetSize(Resource)<>Bytes) then raise EHLSStage.Create('hls-checkpoint-file-invalid');
      var Input:=TFileStream.Create(Resource,fmOpenRead or fmShareDenyWrite);
      try
        var Hash:=THashSHA2.Create;var Block:TBytes;SetLength(Block,65536);
        while Input.Position<Input.Size do
        begin Check;var N:=Input.Read(Block[0],Length(Block));if N<=0 then raise EHLSStage.Create('hls-checkpoint-read-failed');Hash.Update(Block[0],N);end;
        if not SameText(Hash.HashAsString,SHA) then raise EHLSStage.Create('hls-checkpoint-integrity-failed');
      finally Input.Free;end;
      var Cached:=Default(THLSCachedResource);Cached.Name:=ID+'.bin';Cached.Bytes:=Bytes;Cached.SHA256:=SHA;
      Inc(FCacheBytes,Bytes);if FCacheBytes>VODLimit then raise EHLSStage.Create('hls-checkpoint-storage-limit');
      FResources.Add(ID,Cached);
    end;
    // Remove only uncommitted owned resources left by a crash between rename
    // and checkpoint. A resume never trusts a file merely because it exists.
    var Search:TSearchRec;var Seen:=0;
    if FindFirst(TPath.Combine(FDirectory,'*'),faAnyFile,Search)=0 then
    try
      repeat
        Inc(Seen);if Seen>ResourceLimit+64 then raise EHLSStage.Create('hls-checkpoint-directory-limit');
        if (Search.Attr and (faDirectory or faSymLink))=0 then
          if TRegEx.IsMatch(Search.Name,'\A[0-9a-f]{64}\.(?:bin|part|clear|pending)\z') then
            if (ExtractFileExt(Search.Name)<>'.bin') or not FResources.ContainsKey(ChangeFileExt(Search.Name,'')) then
              if not System.SysUtils.DeleteFile(TPath.Combine(FDirectory,Search.Name)) then RaiseLastOSError;
      until FindNext(Search)<>0;
    finally System.SysUtils.FindClose(Search);end;
  finally Root.Free;end;
end;

function NewStage(const URL,Directory:string;const Options:TArray<string>;
  const Cancel:TFunc<Boolean>;const Throttle:TProc<Integer>;
  const Progress:TProc<Int64,Int64>;Live:Boolean;
  out Stage:IIPTVHLSStage;out ErrorCode:string):Boolean;
begin
  Result:=False;Stage:=nil;ErrorCode:='';
  try
    Stage:=THLSStage.Create(URL,Directory,Options,Cancel,Throttle,Progress,Live);
    Result:=Stage.Refresh(ErrorCode);
  except
    on E:EAbort do ErrorCode:='hls-paused';
    on E:EHLSStage do ErrorCode:=E.Message;
    on E:Exception do ErrorCode:='hls-stage-failed';
  end;
  if not Result then Stage:=nil;
end;

function StageIPTVHLSVOD(const URL,Directory:string;const Options:TArray<string>;
  const Cancel:TFunc<Boolean>;const Throttle:TProc<Integer>;
  const Progress:TProc<Int64,Int64>;out Stage:IIPTVHLSStage;out ErrorCode:string):Boolean;
begin Result:=NewStage(URL,Directory,Options,Cancel,Throttle,Progress,False,Stage,ErrorCode);end;

function StageIPTVHLSLive(const URL,Directory:string;const Options:TArray<string>;
  const Cancel:TFunc<Boolean>;out Stage:IIPTVHLSStage;out ErrorCode:string):Boolean;
begin Result:=NewStage(URL,Directory,Options,Cancel,nil,nil,True,Stage,ErrorCode);end;

function StageIPTVHLSVODCheckpoint(const URL,Directory,Identity:string;
  const Options:TArray<string>;const Cancel:TFunc<Boolean>;
  const Throttle:TProc<Integer>;const Progress:TProc<Int64,Int64>;
  out Stage:IIPTVHLSStage;out ErrorCode:string):Boolean;
begin
  Result:=False;Stage:=nil;ErrorCode:='';
  if Identity='' then begin ErrorCode:='hls-checkpoint-identity-required';Exit;end;
  try
    Stage:=THLSStage.Create(URL,Directory,Options,Cancel,Throttle,Progress,False,Identity);
    Result:=Stage.Refresh(ErrorCode);
  except
    on E:EAbort do ErrorCode:='hls-paused';
    on E:EHLSStage do ErrorCode:=E.Message;
    on E:Exception do ErrorCode:='hls-stage-failed';
  end;
  if not Result then Stage:=nil;
end;

function DiscardIPTVHLSCheckpoint(const Directory,Identity:string):Boolean;
begin
  Result:=False;if (Identity='') or not TPath.IsPathRooted(Directory) then Exit;
  var Path:=TPath.Combine(Directory,'hls-resume-'+LowerCase(THashSHA2.GetHashString(Identity)));
  if not TDirectory.Exists(Path) then Exit(True);
  try
    CheckDirectory(Path);
    var Handle:=CreateFile(PChar(TPath.Combine(Path,'.lease')),GENERIC_READ or GENERIC_WRITE,
      0,nil,OPEN_EXISTING,FILE_ATTRIBUTE_HIDDEN,0);
    if Handle=INVALID_HANDLE_VALUE then Exit;
    try
      var State:=TPath.Combine(Path,'.checkpoint');
      if not TFile.Exists(State) or (TFile.GetSize(State)>ManifestLimit) then Exit;
      var Bytes:=ProtectIPTVData(TFile.ReadAllBytes(State),False,ManifestLimit);
      var Root:=TJSONObject.ParseJSONValue(TEncoding.UTF8.GetString(Bytes));
      try
        if not (Root is TJSONObject) or (Root.GetValue<string>('format','')<>'vlc-hls-stage-1') or
          (Root.GetValue<string>('identity','')<>LowerCase(THashSHA2.GetHashString(Identity))) then Exit;
      finally Root.Free;end;
      var Search:TSearchRec;var Seen:=0;
      if FindFirst(TPath.Combine(Path,'*'),faAnyFile,Search)=0 then
      try
        repeat
          Inc(Seen);if Seen>ResourceLimit+64 then Exit;
          if (Search.Attr and (faDirectory or faSymLink))=0 then
            if (Search.Name='.checkpoint') or (Search.Name='.checkpoint.tmp') or TRegEx.IsMatch(Search.Name,
              '\A[0-9a-f]{64}\.(?:bin|m3u8|part|clear|pending)\z') then
              if not System.SysUtils.DeleteFile(TPath.Combine(Path,Search.Name)) then Exit;
        until FindNext(Search)<>0;
      finally System.SysUtils.FindClose(Search);end;
    finally CloseHandle(Handle);end;
    System.SysUtils.DeleteFile(TPath.Combine(Path,'.lease'));Result:=RemoveDir(Path);
  except Result:=False;end;
end;

end.
