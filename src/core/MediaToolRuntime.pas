unit MediaToolRuntime;

interface

uses System.SysUtils;

type
  TMediaToolDocument=record
    Name,SHA256:string;Bytes:Int64;
  end;
  TMediaToolRuntime = record
    ID, Slot, Version, Source, License, FFmpegPath, FFprobePath: string;
    ManifestSHA256, FFmpegSHA256, FFprobeSHA256: string;
    FFmpegBytes, FFprobeBytes: Int64;
    Machine: Word;
    MinimumMajor, MinimumMinor, MinimumBuild: Cardinal;
    Active, Previous: Boolean;
    RequiresSSE2:Boolean;
    Documents:TArray<TMediaToolDocument>;
  end;
  TMediaToolRuntimeProgress = reference to procedure(const Phase: string; Percent: Integer);

// All I/O/hash/native checks are worker-only. No PATH or arbitrary latest lookup.
function InspectMediaToolFolder(const Folder: string; out Candidate: TMediaToolRuntime;
  out ErrorText: string): Boolean;
// ExpectedManifestSHA256 is the exact candidate shown in the explicit approval UI.
function ApproveMediaToolFolder(const Folder, ExpectedManifestSHA256: string;
  const Cancel: TFunc<Boolean>; const Progress: TMediaToolRuntimeProgress;
  out ErrorText: string): Boolean;
function ResolveMediaToolRuntime(out Runtime: TMediaToolRuntime; out ErrorText: string): Boolean;
function ListMediaToolRuntimes: TArray<TMediaToolRuntime>;
function ActivateMediaToolRuntime(const Slot: string; const Cancel: TFunc<Boolean>;
  out ErrorText: string): Boolean;
function RollbackMediaToolRuntime(const Cancel: TFunc<Boolean>; out ErrorText: string): Boolean;
function MediaToolRuntimeInstalled: Boolean;

implementation

uses Winapi.Windows, System.Classes, System.IOUtils, System.JSON, System.Hash,
  System.StrUtils, PlayerPaths, PlatformMediaRuntime, MediaToolProcess, IPTVSecrets;

function Root: string;
begin Result:=PlayerDataPath('tools\media-tools'); end;

function ValidSlot(const Value:string):Boolean;
begin
  Result:=Length(Value)=32;
  if Result then for var C in Value do if not CharInSet(C,['a'..'f','0'..'9']) then Exit(False);
end;

function SlotPath(const Slot:string):string;
begin
  if not ValidSlot(Slot) then raise EArgumentException.Create('Invalid media runtime slot');
  Result:=TPath.Combine(TPath.Combine(Root,'slots'),Slot);
end;

function ReadBounded(const Path:string;Limit:Integer):string;
var Input:TFileStream; Bytes:TBytes;
begin
  Input:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
  try
    if (Input.Size<1) or (Input.Size>Limit) then raise EReadError.Create('Invalid media runtime metadata size');
    SetLength(Bytes,Integer(Input.Size));Input.ReadBuffer(Bytes[0],Length(Bytes));
    Result:=TEncoding.UTF8.GetString(Bytes).Trim([#$FEFF,#13,#10,' ']);
  finally Input.Free; end;
end;

procedure CheckCancel(const Cancel:TFunc<Boolean>);
begin if Assigned(Cancel) and Cancel() then raise EAbort.Create('Cancelled'); end;

function HashValid(const Hash:string):Boolean;
begin
  Result:=Length(Hash)=64;
  if Result then for var C in Hash do if not CharInSet(C,['a'..'f','A'..'F','0'..'9']) then Exit(False);
end;

function ValidDocumentName(const Name:string):Boolean;
begin
  Result:=False;
  if (Length(Name)<5) or (Length(Name)>100) or not SameText(ExtractFileExt(Name),'.txt') then Exit;
  for var C in Name do if not CharInSet(C,['a'..'z','A'..'Z','0'..'9','-','_','.']) then Exit;
  var Stem:=UpperCase(Name.Split(['.'])[0]);
  if (Stem='CON') or (Stem='PRN') or (Stem='AUX') or (Stem='NUL') or
    ((Length(Stem)=4) and (StartsText('COM',Stem) or StartsText('LPT',Stem)) and
    CharInSet(Stem[4],['1'..'9'])) or (Pos('..',Name)>0) then Exit;
  Result:=True;
end;

function ParseManifest(const Text,Folder:string;out Candidate:TMediaToolRuntime):Boolean;
var JSON:TJSONValue;
begin
  Result:=False;Candidate:=Default(TMediaToolRuntime);JSON:=nil;
  try
    try
    JSON:=TJSONObject.ParseJSONValue(Text);
    if not (JSON is TJSONObject) then Exit;
    var Obj:=TJSONObject(JSON);
    if Obj.GetValue<Integer>('schema',0)<>1 then Exit;
    Candidate.ID:=Obj.GetValue<string>('id','');Candidate.Version:=Obj.GetValue<string>('version','');
    Candidate.Source:=Obj.GetValue<string>('source','');Candidate.License:=Obj.GetValue<string>('license','');
    if (Length(Candidate.ID)<1) or (Length(Candidate.ID)>80) or (Length(Candidate.Version)>128) or
      (Candidate.Version='') or (Length(Candidate.Source)>512) or (Length(Candidate.License)>256) or
      (Candidate.Source='') or (Candidate.License='') then Exit;
    for var C in Candidate.ID do if not CharInSet(C,['a'..'z','A'..'Z','0'..'9','-','_','.']) then Exit;
    var Machine:=Obj.GetValue<Integer>('machine',0);
    if (Machine<>$014C) and (Machine<>$8664) and (Machine<>$AA64) then Exit;
    Candidate.Machine:=Word(Machine);
    Candidate.MinimumMajor:=Obj.GetValue<Cardinal>('minimum_windows_major',10);
    Candidate.MinimumMinor:=Obj.GetValue<Cardinal>('minimum_windows_minor',0);
    Candidate.MinimumBuild:=Obj.GetValue<Cardinal>('minimum_windows_build',0);
    Candidate.RequiresSSE2:=Obj.GetValue<Boolean>('requires_sse2',False);
    Candidate.FFmpegSHA256:=Obj.GetValue<string>('ffmpeg_sha256','');
    Candidate.FFprobeSHA256:=Obj.GetValue<string>('ffprobe_sha256','');
    Candidate.FFmpegBytes:=Obj.GetValue<Int64>('ffmpeg_bytes',0);Candidate.FFprobeBytes:=Obj.GetValue<Int64>('ffprobe_bytes',0);
    if not HashValid(Candidate.FFmpegSHA256) or not HashValid(Candidate.FFprobeSHA256) or
      (Candidate.FFmpegBytes<512) or (Candidate.FFmpegBytes>256*1024*1024) or
      (Candidate.FFprobeBytes<512) or (Candidate.FFprobeBytes>256*1024*1024) or
      ((Candidate.Machine<>$014C) and (Candidate.Machine<>$8664) and (Candidate.Machine<>$AA64)) or
      (Candidate.MinimumMajor<6) or (Candidate.MinimumMajor>20) or
      ((Candidate.MinimumMajor=6) and (Candidate.MinimumMinor<1)) or (Candidate.MinimumMinor>99) then Exit;
    var Documents:=Obj.GetValue('documents');var TotalDocumentBytes:=Int64(0);
    if Documents<>nil then
    begin
      if not (Documents is TJSONArray) or (TJSONArray(Documents).Count>32) then Exit;
      for var Row in TJSONArray(Documents) do
      begin
        if not (Row is TJSONObject) then Exit;
        var Document:=Default(TMediaToolDocument);
        Document.Name:=TJSONObject(Row).GetValue<string>('path','');
        Document.SHA256:=TJSONObject(Row).GetValue<string>('sha256','');
        Document.Bytes:=TJSONObject(Row).GetValue<Int64>('size',0);
        if not ValidDocumentName(Document.Name) or not HashValid(Document.SHA256) or
          (Document.Bytes<1) or (Document.Bytes>1024*1024) then Exit;
        Inc(TotalDocumentBytes,Document.Bytes);if TotalDocumentBytes>4*1024*1024 then Exit;
        for var Existing in Candidate.Documents do if SameText(Existing.Name,Document.Name) then Exit;
        Candidate.Documents:=Candidate.Documents+[Document];
      end;
    end;
    Candidate.FFmpegPath:=TPath.Combine(Folder,'ffmpeg.exe');Candidate.FFprobePath:=TPath.Combine(Folder,'ffprobe.exe');
    Result:=True;
    except Result:=False;end;
  finally JSON.Free;end;
end;

function Compatible(const Candidate:TMediaToolRuntime):Boolean;
begin
  var Host:=DetectPlatformHost;
  Result:=((Host.Major>Candidate.MinimumMajor) or
    ((Host.Major=Candidate.MinimumMajor) and ((Host.Minor>Candidate.MinimumMinor) or
    ((Host.Minor=Candidate.MinimumMinor) and (Host.Build>=Candidate.MinimumBuild))))) and
    ((Host.Major>6) or (Host.Minor>1) or (Host.ServicePack>=1));
  if not Result then Exit;
  if Candidate.RequiresSSE2 and not IsProcessorFeaturePresent(10) then Exit(False);
  case Host.Architecture of
    0: Result:=Candidate.Machine=$014C;
    9: Result:=(Candidate.Machine=$014C) or (Candidate.Machine=$8664);
    12: Result:=(Candidate.Machine=$014C) or (Candidate.Machine=$AA64);
  else Result:=False;
  end;
end;

function VerifyFiles(const Candidate:TMediaToolRuntime):Boolean;
begin
  var Asset:=Default(TPlatformRuntimeAsset);Asset.Machine:=Candidate.Machine;
  Asset.Size:=Candidate.FFmpegBytes;Asset.SHA256:=Candidate.FFmpegSHA256;
  Result:=ValidatePlatformAsset(Candidate.FFmpegPath,Asset);
  if not Result then Exit;
  Asset.Size:=Candidate.FFprobeBytes;Asset.SHA256:=Candidate.FFprobeSHA256;
  Result:=ValidatePlatformAsset(Candidate.FFprobePath,Asset);
  if not Result then Exit;
  for var Document in Candidate.Documents do
  begin
    var Path:=TPath.Combine(ExtractFileDir(Candidate.FFmpegPath),Document.Name);
    var Attributes:=GetFileAttributes(PChar(Path));
    if (Attributes=INVALID_FILE_ATTRIBUTES) or
      ((Attributes and (FILE_ATTRIBUTE_DIRECTORY or FILE_ATTRIBUTE_REPARSE_POINT))<>0) then Exit(False);
    var Input:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
    try
      if (Input.Size<>Document.Bytes) or not SameText(THashSHA2.GetHashString(Input),Document.SHA256) then Exit(False);
    finally Input.Free;end;
  end;
end;

function InspectMediaToolFolder(const Folder:string;out Candidate:TMediaToolRuntime;out ErrorText:string):Boolean;
begin
  Result:=False;ErrorText:='';Candidate:=Default(TMediaToolRuntime);
  try
    var Text:=ReadBounded(TPath.Combine(Folder,'media-tools.json'),16384);
    if not ParseManifest(Text,Folder,Candidate) then
    begin ErrorText:='The offline media-tools manifest is invalid.';Exit;end;
    Candidate.ManifestSHA256:=THashSHA2.GetHashString(Text);
    if not Compatible(Candidate) then
    begin ErrorText:='This media-tools package is not approved for this Windows version or CPU architecture.';Exit;end;
    if not VerifyFiles(Candidate) then
    begin ErrorText:='The media-tools file sizes, PE architecture or SHA-256 do not match the manifest.';Exit;end;
    Result:=True;
  except ErrorText:='The offline media-tools folder could not be read.';end;
end;

function VersionToken(const Text,Prefix:string):string;
begin
  Result:='';
  if not StartsStr(Prefix,Text) then Exit;
  var Tail:=Copy(Text,Length(Prefix)+1,256);var At:=Pos(' ',Tail);
  if At<1 then At:=Pos(#13,Tail);if At<1 then At:=Pos(#10,Tail);
  if At>0 then Result:=Copy(Tail,1,At-1);
  if Length(Result)>128 then Result:='';
end;

function NativeSmoke(var Candidate:TMediaToolRuntime;const Cancel:TFunc<Boolean>):Boolean;
begin
  Result:=False;CheckCancel(Cancel);
  var Options:=DefaultMediaToolRunOptions(15000);Options.CaptureOutput:=True;Options.MaximumOutputBytes:=65536;
  var Run:TMediaToolRunResult;
  if not RunMediaToolProcess(Candidate.FFmpegPath,['-hide_banner','-version'],'',Options,Cancel,nil,Run) then Exit;
  var A:=VersionToken(Run.Output,'ffmpeg version ');
  if not RunMediaToolProcess(Candidate.FFprobePath,['-hide_banner','-version'],'',Options,Cancel,nil,Run) then Exit;
  var B:=VersionToken(Run.Output,'ffprobe version ');
  if (A='') or (B='') or (A<>B) then Exit;
  Candidate.Version:=A;Result:=True;
end;

function ReadState(out Active,Previous:string):Boolean;
begin
  Active:='';Previous:='';Result:=False;
  try
    var JSON:=TJSONObject.ParseJSONValue(ReadBounded(TPath.Combine(Root,'active.json'),2048));
    try
      if not (JSON is TJSONObject) then Exit;
      if TJSONObject(JSON).GetValue<Integer>('schema',0)<>1 then Exit;
      Active:=TJSONObject(JSON).GetValue<string>('active','');Previous:=TJSONObject(JSON).GetValue<string>('previous','');
      Result:=ValidSlot(Active) and ((Previous='') or ValidSlot(Previous));
      if not Result then begin Active:='';Previous:='';end;
    finally JSON.Free;end;
  except Active:='';Previous:='';end;
end;

procedure AtomicText(const Path,Text:string);
begin
  var Temporary:=Path+'.'+TGUID.NewGuid.ToString+'.pending';
  try
    var Bytes:=TEncoding.UTF8.GetBytes(Text);var Output:=TFileStream.Create(Temporary,fmCreate);
    try
      if Length(Bytes)>0 then Output.WriteBuffer(Bytes[0],Length(Bytes));
      if not FlushFileBuffers(Output.Handle) then RaiseLastOSError;
    finally Output.Free;end;
    if not MoveFileEx(PChar(Temporary),PChar(Path),MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then RaiseLastOSError;
  finally System.SysUtils.DeleteFile(Temporary);end;
end;

procedure WriteState(const Active,Previous:string);
begin
  if not ValidSlot(Active) or ((Previous<>'') and not ValidSlot(Previous)) then
    raise EArgumentException.Create('Invalid media runtime selection');
  var JSON:=TJSONObject.Create;
  try
    JSON.AddPair('schema',TJSONNumber.Create(1));JSON.AddPair('active',Active);JSON.AddPair('previous',Previous);
    AtomicText(TPath.Combine(Root,'active.json'),JSON.ToJSON);
  finally JSON.Free;end;
end;

function AcquireInstallLock(const Cancel:TFunc<Boolean>):THandle;
begin
  ForceDirectories(Root);var UntilTick:=GetTickCount64+10000;
  repeat
    CheckCancel(Cancel);
    Result:=CreateFile(PChar(TPath.Combine(Root,'install.lock')),GENERIC_READ or GENERIC_WRITE,0,nil,OPEN_ALWAYS,FILE_ATTRIBUTE_NORMAL,0);
    if Result<>INVALID_HANDLE_VALUE then Exit;
    if (GetLastError<>ERROR_SHARING_VIOLATION) or (GetTickCount64>=UntilTick) then
      raise EInOutError.Create('Media runtime installation is busy');
    Sleep(25);
  until False;
end;

procedure CopyChecked(const Source,Destination:string;Size:Int64;const Cancel:TFunc<Boolean>);
begin
  var Input:=TFileStream.Create(Source,fmOpenRead or fmShareDenyWrite);
  try
    if Input.Size<>Size then raise EReadError.Create('Media runtime source changed');
    var Output:=TFileStream.Create(Destination,fmCreate);var Buffer:array[0..65535]of Byte;
    try
      var Copied:=Int64(0);
      repeat
        CheckCancel(Cancel);var Count:=Input.Read(Buffer,SizeOf(Buffer));if Count=0 then Break;
        Inc(Copied,Count);if Copied>Size then raise EReadError.Create('Media runtime source changed');
        Output.WriteBuffer(Buffer,Count);
      until False;
      if Copied<>Size then raise EReadError.Create('Media runtime source incomplete');
      if not FlushFileBuffers(Output.Handle) then RaiseLastOSError;
    finally Output.Free;end;
  finally Input.Free;end;
end;

function ReadApprovedSlot(const Slot:string;out Runtime:TMediaToolRuntime):Boolean;
begin
  Result:=False;Runtime:=Default(TMediaToolRuntime);
  if not ValidSlot(Slot) then Exit;
  try
    var Folder:=SlotPath(Slot);var Sealed:=ReadBounded(TPath.Combine(Folder,'approved.dpapi'),65536);
    if not IsProtectedIPTVSecret(Sealed) then Exit;
    var Receipt:=TJSONObject.ParseJSONValue(UnprotectIPTVSecret(Sealed));
    try
      if not (Receipt is TJSONObject) then Exit;
      var Obj:=TJSONObject(Receipt);var Text:=ReadBounded(TPath.Combine(Folder,'media-tools.json'),16384);
      if Obj.GetValue<string>('manifest_sha256','')<>THashSHA2.GetHashString(Text) then Exit;
      if not ParseManifest(Text,Folder,Runtime) then Exit;
      Runtime.Version:=Obj.GetValue<string>('native_version','');
      Runtime.ManifestSHA256:=THashSHA2.GetHashString(Text);Runtime.Slot:=Slot;
      Result:=(Runtime.Version<>'') and (Length(Runtime.Version)<=128) and Compatible(Runtime);
    finally Receipt.Free;end;
  except Result:=False;end;
end;

function ResolveMediaToolRuntime(out Runtime:TMediaToolRuntime;out ErrorText:string):Boolean;
begin
  Runtime:=Default(TMediaToolRuntime);ErrorText:='Approved FFmpeg and ffprobe components are not installed.';
  var Active,Previous:string;
  Result:=ReadState(Active,Previous) and ReadApprovedSlot(Active,Runtime) and VerifyFiles(Runtime);
  if Result then begin Runtime.Active:=True;ErrorText:='';end;
end;

function MediaToolRuntimeInstalled:Boolean;
begin
  var Active,Previous:string;var Runtime:TMediaToolRuntime;
  Result:=ReadState(Active,Previous) and ReadApprovedSlot(Active,Runtime) and
    FileExists(Runtime.FFmpegPath) and FileExists(Runtime.FFprobePath);
end;

function ListMediaToolRuntimes:TArray<TMediaToolRuntime>;
begin
  Result:=nil;var Active,Previous:string;ReadState(Active,Previous);
  var Folder:=TPath.Combine(Root,'slots');if not TDirectory.Exists(Folder) then Exit;
  var Search:TSearchRec;
  if FindFirst(TPath.Combine(Folder,'*'),faDirectory,Search)<>0 then Exit;
  try
    repeat
      if Length(Result)>=16 then Break;
      if (Search.Attr and faDirectory)=0 then Continue;
      var Item:TMediaToolRuntime;if not ReadApprovedSlot(Search.Name,Item) then Continue;
      Item.Active:=Item.Slot=Active;Item.Previous:=Item.Slot=Previous;Result:=Result+[Item];
    until FindNext(Search)<>0;
  finally System.SysUtils.FindClose(Search);end;
end;

function ApproveMediaToolFolder(const Folder,ExpectedManifestSHA256:string;
  const Cancel:TFunc<Boolean>;const Progress:TMediaToolRuntimeProgress;out ErrorText:string):Boolean;
var Guard:THandle;Stage,Slot,Active,Previous:string;Published:Boolean;
begin
  Result:=False;ErrorText:='';Guard:=INVALID_HANDLE_VALUE;Stage:='';Published:=False;
  try
    try
      var Candidate:TMediaToolRuntime;
      if not InspectMediaToolFolder(Folder,Candidate,ErrorText) then Exit;
      if not SameText(Candidate.ManifestSHA256,ExpectedManifestSHA256) then
      begin ErrorText:='The package changed since its approval details were shown.';Exit;end;
      Guard:=AcquireInstallLock(Cancel);
      if Length(ListMediaToolRuntimes)>=16 then raise EInOutError.Create('Media runtime version limit reached');
      if Assigned(Progress) then Progress('Verifying and staging approved media tools',10);
      Slot:=LowerCase(TGUID.NewGuid.ToString.Replace('{','').Replace('}','').Replace('-',''));
      Stage:=SlotPath(Slot);ForceDirectories(Stage);
      CopyChecked(Candidate.FFmpegPath,TPath.Combine(Stage,'ffmpeg.exe'),Candidate.FFmpegBytes,Cancel);
      CopyChecked(Candidate.FFprobePath,TPath.Combine(Stage,'ffprobe.exe'),Candidate.FFprobeBytes,Cancel);
      for var Document in Candidate.Documents do
        CopyChecked(TPath.Combine(Folder,Document.Name),TPath.Combine(Stage,Document.Name),Document.Bytes,Cancel);
      var Manifest:=ReadBounded(TPath.Combine(Folder,'media-tools.json'),16384);
      if not SameText(THashSHA2.GetHashString(Manifest),ExpectedManifestSHA256) then raise EReadError.Create('Manifest changed');
      AtomicText(TPath.Combine(Stage,'media-tools.json'),Manifest);
      Candidate.FFmpegPath:=TPath.Combine(Stage,'ffmpeg.exe');Candidate.FFprobePath:=TPath.Combine(Stage,'ffprobe.exe');
      if not VerifyFiles(Candidate) then raise EReadError.Create('Staged media tools failed verification');
      if Assigned(Progress) then Progress('Checking native tool startup on this Windows host',70);
      if not NativeSmoke(Candidate,Cancel) then
      begin ErrorText:='The staged FFmpeg/ffprobe pair could not run on this Windows host. The previous runtime was kept.';Exit;end;
      var Receipt:=TJSONObject.Create;
      try
        var Host:=DetectPlatformHost;
        Receipt.AddPair('manifest_sha256',Candidate.ManifestSHA256);Receipt.AddPair('native_version',Candidate.Version);
        Receipt.AddPair('approved_host_major',TJSONNumber.Create(Host.Major));Receipt.AddPair('approved_host_minor',TJSONNumber.Create(Host.Minor));
        Receipt.AddPair('approved_host_build',TJSONNumber.Create(Host.Build));
        AtomicText(TPath.Combine(Stage,'approved.dpapi'),ProtectIPTVSecret(Receipt.ToJSON));
      finally Receipt.Free;end;
      ReadState(Active,Previous);CheckCancel(Cancel);
      WriteState(Slot,Active);Published:=True;Result:=True;
      if Assigned(Progress) then try Progress('Approved media tools activated',100);except end;
    except
      on E:EAbort do ErrorText:='Media-tools installation cancelled.';
      on E:Exception do ErrorText:='Media-tools staging or approval failed; the previous active runtime was retained.';
    end;
  finally
    if not Published and (Stage<>'') then try TDirectory.Delete(Stage,True);except end;
    if Guard<>INVALID_HANDLE_VALUE then CloseHandle(Guard);
  end;
end;

function ActivateMediaToolRuntime(const Slot:string;const Cancel:TFunc<Boolean>;out ErrorText:string):Boolean;
var Guard:THandle;
begin
  Result:=False;ErrorText:='';Guard:=INVALID_HANDLE_VALUE;
  try
    try
      Guard:=AcquireInstallLock(Cancel);var Candidate:TMediaToolRuntime;
      if not ReadApprovedSlot(Slot,Candidate) or not VerifyFiles(Candidate) or not NativeSmoke(Candidate,Cancel) then
      begin ErrorText:='This approved version is missing, modified or incompatible with this Windows host.';Exit;end;
      var Active,Previous:string;ReadState(Active,Previous);CheckCancel(Cancel);
      if Slot<>Active then WriteState(Slot,Active);Result:=True;
    except ErrorText:='The runtime version could not be activated; the previous active selection was retained.';end;
  finally if Guard<>INVALID_HANDLE_VALUE then CloseHandle(Guard);end;
end;

function RollbackMediaToolRuntime(const Cancel:TFunc<Boolean>;out ErrorText:string):Boolean;
begin
  var Active,Previous:string;Result:=False;ErrorText:='No previously approved media runtime is available.';
  if not ReadState(Active,Previous) or (Previous='') then Exit;
  Result:=ActivateMediaToolRuntime(Previous,Cancel,ErrorText);
end;

end.
