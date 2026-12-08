unit PlatformRuntimeCatalog;

interface

uses System.SysUtils, PlatformMediaRuntime;

type
  TApprovedPlatformRuntime = record
    ID, Slot, Version, Source, License, ResolverPath, JavaScriptPath, ManifestSHA256: string;
    MinimumMajor, MinimumMinor, MinimumBuild: Cardinal;
    Machine: Word;
    Active, Previous: Boolean;
    NativeSelfTest:Boolean;
  end;

// Disk/hash/native operations belong on workers. An external manifest is never
// executable until the user approves its exact digest and native startup passes.
function InspectPlatformRuntimeFolder(const Folder:string;out Candidate:TApprovedPlatformRuntime;out ErrorText:string):Boolean;
function ApprovePlatformRuntimeFolder(const Folder,ExpectedManifestSHA256:string;
  const Cancel:TFunc<Boolean>;const Progress:TPlatformRuntimeProgress;out ErrorText:string):Boolean;
function ListApprovedPlatformRuntimes:TArray<TApprovedPlatformRuntime>;
function ActivateApprovedPlatformRuntime(const Slot:string;const Cancel:TFunc<Boolean>;out ErrorText:string):Boolean;
function RollbackApprovedPlatformRuntime(const Cancel:TFunc<Boolean>;out ErrorText:string):Boolean;
function UseBuiltinPlatformRuntime(const Cancel:TFunc<Boolean>;out ErrorText:string):Boolean;
function ResolveApprovedPlatformRuntime(out Candidate:TApprovedPlatformRuntime;out ErrorText:string):Boolean;
function ApprovedPlatformSelectionPresent:Boolean;
function ApprovedPlatformRuntimeDescription:string;

implementation

uses Winapi.Windows,System.Classes,System.IOUtils,System.Hash,System.JSON,System.StrUtils,
  System.Generics.Collections,PlayerPaths,MediaToolProcess,IPTVSecrets;

type
  TBundleFile=record Path,Hash:string;Size:Int64;Machine:Word;end;
  TBundleManifest=record Info:TApprovedPlatformRuntime;Files:TArray<TBundleFile>;Text:string;end;

const MaximumBundleBytes=Int64(512)*1024*1024;
  MaximumBundleFiles=4096;

function Root:string;
begin Result:=PlayerDataPath('tools\youtube-approved');end;
function ValidSlot(const Slot:string):Boolean;
begin
  Result:=Length(Slot)=32;
  if Result then for var C in Slot do if not CharInSet(C,['a'..'f','0'..'9']) then Exit(False);
end;
function SlotPath(const Slot:string):string;
begin
  if not ValidSlot(Slot) then raise EArgumentException.Create('Invalid runtime slot');
  Result:=TPath.Combine(TPath.Combine(Root,'slots'),Slot);
end;
function ValidHash(const Hash:string):Boolean;
begin
  Result:=Length(Hash)=64;
  if Result then for var C in Hash do if not CharInSet(C,['a'..'f','A'..'F','0'..'9']) then Exit(False);
end;
function ValidRelativePath(const Path:string):Boolean;
begin
  Result:=False;
  if (Path='') or (Length(Path)>220) or Path.StartsWith('/') or Path.Contains('\') then Exit;
  for var C in Path do if not CharInSet(C,['a'..'z','A'..'Z','0'..'9','_','-','.','/']) then Exit;
  for var Segment in Path.Split(['/']) do
  begin
    if (Segment='') or (Segment='.') or (Segment='..') or Segment.EndsWith('.') then Exit;
    var Stem:=UpperCase(Segment.Split(['.'])[0]);
    if MatchText(Stem,['CON','PRN','AUX','NUL','COM1','COM2','COM3','COM4','COM5','COM6','COM7','COM8','COM9',
      'LPT1','LPT2','LPT3','LPT4','LPT5','LPT6','LPT7','LPT8','LPT9']) then Exit;
  end;
  Result:=True;
end;
function FilePath(const Folder,Relative:string):string;
begin
  if not ValidRelativePath(Relative) then raise EArgumentException.Create('Invalid bundle path');
  Result:=TPath.Combine(Folder,Relative.Replace('/','\'));
end;
function ReadText(const Path:string;Limit:Integer):string;
begin
  var Input:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
  try
    if (Input.Size<1) or (Input.Size>Limit) then raise EReadError.Create('Bundle metadata size');
    var Data:TBytes;SetLength(Data,Integer(Input.Size));Input.ReadBuffer(Data[0],Length(Data));
    Result:=TEncoding.UTF8.GetString(Data).Trim([#$FEFF,#13,#10,' ']);
  finally Input.Free;end;
end;
procedure CheckCancel(const Cancel:TFunc<Boolean>);
begin if Assigned(Cancel) and Cancel() then raise EAbort.Create('Cancelled');end;
function Compatible(const Info:TApprovedPlatformRuntime):Boolean;
begin
  var Host:=DetectPlatformHost;
  Result:=((Host.Major>Info.MinimumMajor) or ((Host.Major=Info.MinimumMajor) and
    ((Host.Minor>Info.MinimumMinor) or ((Host.Minor=Info.MinimumMinor) and (Host.Build>=Info.MinimumBuild))))) and
    ((Host.Major>6) or (Host.Minor>1) or (Host.ServicePack>=1));
  if not Result then Exit;
  if (Host.Major=6) and (Host.Minor=1) and
    (GetProcAddress(GetModuleHandle('kernel32.dll'),'AddDllDirectory')=nil) then Exit(False);
  case Host.Architecture of
    0: Result:=Info.Machine=$014c;
    9: Result:=(Info.Machine=$014c) or (Info.Machine=$8664);
    12: Result:=(Info.Machine=$014c) or (Info.Machine=$AA64);
  else Result:=False;end;
end;
function ParseManifest(const Text,Folder:string;out Bundle:TBundleManifest):Boolean;
var JSON:TJSONValue;Names:TDictionary<string,Boolean>;
begin
  Result:=False;Bundle:=Default(TBundleManifest);JSON:=nil;Names:=nil;
  try
    try
      JSON:=TJSONObject.ParseJSONValue(Text);if not (JSON is TJSONObject) then Exit;
      var Obj:=TJSONObject(JSON);if Obj.GetValue<Integer>('schema',0)<>1 then Exit;
      Bundle.Info.ID:=Obj.GetValue<string>('id','');Bundle.Info.Version:=Obj.GetValue<string>('version','');
      Bundle.Info.Source:=Obj.GetValue<string>('source','');Bundle.Info.License:=Obj.GetValue<string>('license','');
      Bundle.Info.NativeSelfTest:=Obj.GetValue<Boolean>('native_self_test',False);
      if (Bundle.Info.ID='') or (Length(Bundle.Info.ID)>80) or (Bundle.Info.Version='') or
        (Length(Bundle.Info.Version)>128) or (Bundle.Info.Source='') or (Length(Bundle.Info.Source)>512) or
        (Bundle.Info.License='') or (Length(Bundle.Info.License)>256) then Exit;
      for var C in Bundle.Info.ID do if not CharInSet(C,['a'..'z','A'..'Z','0'..'9','_','-','.']) then Exit;
      var Machine:=Obj.GetValue<Integer>('machine',0);
      if (Machine<>$014c) and (Machine<>$8664) and (Machine<>$AA64) then Exit;
      Bundle.Info.Machine:=Word(Machine);
      Bundle.Info.MinimumMajor:=Obj.GetValue<Cardinal>('minimum_windows_major',10);
      Bundle.Info.MinimumMinor:=Obj.GetValue<Cardinal>('minimum_windows_minor',0);
      Bundle.Info.MinimumBuild:=Obj.GetValue<Cardinal>('minimum_windows_build',0);
      if (Bundle.Info.MinimumMajor<6) or (Bundle.Info.MinimumMajor>20) or (Bundle.Info.MinimumMinor>99) or
        ((Bundle.Info.MinimumMajor=6) and (Bundle.Info.MinimumMinor<1)) then Exit;
      var Resolver:=Obj.GetValue<string>('resolver','');var JavaScript:=Obj.GetValue<string>('javascript','');
      if not ValidRelativePath(Resolver) or not ValidRelativePath(JavaScript) or SameText(Resolver,JavaScript) then Exit;
      var Value:=Obj.GetValue('files');if not (Value is TJSONArray) then Exit;
      var Rows:=TJSONArray(Value);if (Rows.Count<2) or (Rows.Count>MaximumBundleFiles) then Exit;
      SetLength(Bundle.Files,Rows.Count);Names:=TDictionary<string,Boolean>.Create;
      var Index:=0;var Total:=Int64(0);var HaveResolver:=False;var HaveJavaScript:=False;
      for var Row in Rows do
      begin
        if not (Row is TJSONObject) then Exit;
        var Item:=Default(TBundleFile);var Entry:=TJSONObject(Row);
        Item.Path:=Entry.GetValue<string>('path','');Item.Hash:=Entry.GetValue<string>('sha256','');
        Item.Size:=Entry.GetValue<Int64>('size',-1);Machine:=Entry.GetValue<Integer>('machine',0);
        if not ValidRelativePath(Item.Path) or not ValidHash(Item.Hash) or (Item.Size<0) or
          (Item.Size>256*1024*1024) or ((Machine<>0) and (Machine<>$014c) and (Machine<>$8664) and (Machine<>$AA64)) or
          Names.ContainsKey(LowerCase(Item.Path)) or MatchText(Item.Path,['platform-runtime.json','approved.dpapi']) then Exit;
        Item.Machine:=Word(Machine);
        if MatchText(ExtractFileExt(Item.Path),['.exe','.dll','.pyd']) and (Item.Machine=0) then Exit;
        Inc(Total,Item.Size);if Total>MaximumBundleBytes then Exit;
        if SameText(Item.Path,Resolver) then begin HaveResolver:=Item.Machine=Bundle.Info.Machine;end;
        if SameText(Item.Path,JavaScript) then
          HaveJavaScript:=(Item.Machine=$014c) or (Item.Machine=Bundle.Info.Machine);
        Names.Add(LowerCase(Item.Path),True);Bundle.Files[Index]:=Item;Inc(Index);
      end;
      if not HaveResolver or not HaveJavaScript then Exit;
      Bundle.Info.ResolverPath:=FilePath(Folder,Resolver);Bundle.Info.JavaScriptPath:=FilePath(Folder,JavaScript);
      Bundle.Info.ManifestSHA256:=THashSHA2.GetHashString(Text);Bundle.Text:=Text;Result:=True;
    except Result:=False;end;
  finally Names.Free;JSON.Free;if not Result then Bundle:=Default(TBundleManifest);end;
end;
function NoReparse(const Folder,Relative:string):Boolean;
begin
  var Path:=Folder;var Attr:=GetFileAttributes(PChar(Path));
  Result:=(Attr<>INVALID_FILE_ATTRIBUTES) and ((Attr and FILE_ATTRIBUTE_REPARSE_POINT)=0);
  if not Result then Exit;
  for var Segment in Relative.Split(['/']) do
  begin
    Path:=TPath.Combine(Path,Segment);Attr:=GetFileAttributes(PChar(Path));
    if (Attr=INVALID_FILE_ATTRIBUTES) or ((Attr and FILE_ATTRIBUTE_REPARSE_POINT)<>0) then Exit(False);
  end;
end;
function VerifyFiles(const Folder:string;const Bundle:TBundleManifest;const Cancel:TFunc<Boolean>;Exact:Boolean):Boolean;
var Expected:TDictionary<string,Boolean>;
  function Scan(const Relative:string):Boolean;
  var Search:TSearchRec;
  begin
    Result:=False;var Path:=Folder;if Relative<>'' then Path:=FilePath(Folder,Relative);
    if FindFirst(TPath.Combine(Path,'*'),faAnyFile,Search)<>0 then Exit;
    try
      repeat
        if (Search.Name='.') or (Search.Name='..') then Continue;
        CheckCancel(Cancel);if (Search.FindData.dwFileAttributes and FILE_ATTRIBUTE_REPARSE_POINT)<>0 then Exit;
        var Name:=Search.Name;if Relative<>'' then Name:=Relative+'/'+Name;
        if (Search.Attr and faDirectory)<>0 then
        begin if not Scan(Name) then Exit;end
        else if not MatchText(Name,['platform-runtime.json','approved.dpapi']) and not Expected.ContainsKey(LowerCase(Name)) then Exit;
      until FindNext(Search)<>0;
      Result:=True;
    finally System.SysUtils.FindClose(Search);end;
  end;
begin
  Result:=False;Expected:=TDictionary<string,Boolean>.Create;
  try
    for var Item in Bundle.Files do
    begin
      CheckCancel(Cancel);if not NoReparse(Folder,Item.Path) then Exit;
      var Path:=FilePath(Folder,Item.Path);var Asset:=Default(TPlatformRuntimeAsset);
      if Item.Machine<>0 then
      begin
        Asset.Size:=Item.Size;Asset.SHA256:=Item.Hash;Asset.Machine:=Item.Machine;
        if not ValidatePlatformAsset(Path,Asset) then Exit;
      end
      else
      begin
        var Stream:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
        try if (Stream.Size<>Item.Size) or not SameText(THashSHA2.GetHashString(Stream),Item.Hash) then Exit;
        finally Stream.Free;end;
      end;
      Expected.Add(LowerCase(Item.Path),True);
    end;
    Result:=not Exact or Scan('');
  finally Expected.Free;end;
end;
function InspectPlatformRuntimeFolder(const Folder:string;out Candidate:TApprovedPlatformRuntime;out ErrorText:string):Boolean;
begin
  Result:=False;Candidate:=Default(TApprovedPlatformRuntime);ErrorText:='The platform runtime package is invalid.';
  try
    var Bundle:TBundleManifest;
    if not ParseManifest(ReadText(TPath.Combine(Folder,'platform-runtime.json'),2*1024*1024),Folder,Bundle) then Exit;
    Candidate:=Bundle.Info;
    if not Compatible(Candidate) then begin ErrorText:='This platform runtime is incompatible with the Windows version, service pack, secure-loader update or CPU architecture. Windows 7 requires SP1 and KB2533623/KB3063858 or a superseding update.';Exit;end;
    if not VerifyFiles(Folder,Bundle,nil,False) then begin ErrorText:='A package file does not match its pinned size, architecture or SHA-256.';Exit;end;
    Result:=True;ErrorText:='';
  except ErrorText:='The platform runtime package could not be read or verified.';end;
end;
function ReadState(out Active,Previous:string):Boolean;
begin
  Result:=False;Active:='';Previous:='';
  try
    var JSON:=TJSONObject.ParseJSONValue(ReadText(TPath.Combine(Root,'active.json'),2048));
    try
      if not (JSON is TJSONObject) then Exit;
      if TJSONObject(JSON).GetValue<Integer>('schema',0)<>1 then Exit;
      Active:=TJSONObject(JSON).GetValue<string>('active','');Previous:=TJSONObject(JSON).GetValue<string>('previous','');
      Result:=(ValidSlot(Active) or (Active='builtin')) and ((Previous='') or ValidSlot(Previous) or (Previous='builtin'));
    finally JSON.Free;end;
  except Result:=False;end;
  if not Result then begin Active:='';Previous:='';end;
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
  if not (ValidSlot(Active) or (Active='builtin')) or
    not ((Previous='') or ValidSlot(Previous) or (Previous='builtin')) then raise EArgumentException.Create('Invalid runtime state');
  var JSON:=TJSONObject.Create;
  try JSON.AddPair('schema',TJSONNumber.Create(1));JSON.AddPair('active',Active);JSON.AddPair('previous',Previous);
    AtomicText(TPath.Combine(Root,'active.json'),JSON.ToJSON);
  finally JSON.Free;end;
end;
function AcquireLock(const Cancel:TFunc<Boolean>):THandle;
begin
  ForceDirectories(Root);var Deadline:=GetTickCount64+10000;
  repeat
    CheckCancel(Cancel);Result:=CreateFile(PChar(TPath.Combine(Root,'install.lock')),GENERIC_READ or GENERIC_WRITE,0,nil,
      OPEN_ALWAYS,FILE_ATTRIBUTE_NORMAL,0);
    if Result<>INVALID_HANDLE_VALUE then Exit;
    if (GetLastError<>ERROR_SHARING_VIOLATION) or (GetTickCount64>=Deadline) then raise EInOutError.Create('Runtime install busy');
    Sleep(25);
  until False;
end;
function ReadApproved(const Slot:string;out Bundle:TBundleManifest):Boolean;
begin
  Result:=False;Bundle:=Default(TBundleManifest);if not ValidSlot(Slot) then Exit;
  try
    var Folder:=SlotPath(Slot);var Text:=ReadText(TPath.Combine(Folder,'platform-runtime.json'),2*1024*1024);
    var Sealed:=ReadText(TPath.Combine(Folder,'approved.dpapi'),65536);if not IsProtectedIPTVSecret(Sealed) then Exit;
    var Receipt:=TJSONObject.ParseJSONValue(UnprotectIPTVSecret(Sealed));
    try
      if not (Receipt is TJSONObject) then Exit;
      if not SameText(TJSONObject(Receipt).GetValue<string>('manifest_sha256',''),THashSHA2.GetHashString(Text)) then Exit;
      if not ParseManifest(Text,Folder,Bundle) or not Compatible(Bundle.Info) then Exit;
      var NativeVersion:=TJSONObject(Receipt).GetValue<string>('native_version','');
      if (NativeVersion='') or (Length(NativeVersion)>128) then Exit;
      Bundle.Info.Version:=NativeVersion;Bundle.Info.Slot:=Slot;Result:=True;
    finally Receipt.Free;end;
  except Result:=False;end;
end;
function NativeSmoke(var Bundle:TBundleManifest;const Cancel:TFunc<Boolean>):Boolean;
begin
  Result:=False;CheckCancel(Cancel);var Options:=DefaultMediaToolRunOptions(20000);
  Options.CaptureOutput:=True;Options.MaximumOutputBytes:=65536;var Run:TMediaToolRunResult;
  if not RunMediaToolProcess(Bundle.Info.ResolverPath,['--ignore-config','--version'],'',Options,Cancel,nil,Run) then Exit;
  var Version:=Trim(Run.Output);if (Version='') or (Length(Version)>128) then Exit;
  for var C in Version do if not CharInSet(C,['a'..'z','A'..'Z','0'..'9','_','-','.','+']) then Exit;
  if Bundle.Info.NativeSelfTest and
    (not RunMediaToolProcess(Bundle.Info.ResolverPath,['--vlc-runtime-selftest'],'',Options,Cancel,nil,Run) or
    (Trim(Run.Output)<>'vlc-youtube-selftest-ok')) then Exit;
  if not RunMediaToolProcess(Bundle.Info.JavaScriptPath,['-e','print("vlc-runtime-ok")'],'',Options,Cancel,nil,Run) or
    (Trim(Run.Output)<>'vlc-runtime-ok') then Exit;
  Bundle.Info.Version:=Version;Result:=True;
end;
function ApprovedPlatformSelectionPresent:Boolean;
begin
  var Active,Previous:string;Result:=ReadState(Active,Previous) and (Active<>'builtin');
end;
function ApprovedPlatformRuntimeDescription:string;
begin
  Result:='';var Active,Previous:string;var Bundle:TBundleManifest;
  if ReadState(Active,Previous) and ReadApproved(Active,Bundle) then Result:=Bundle.Info.ID+' '+Bundle.Info.Version;
end;
function ResolveApprovedPlatformRuntime(out Candidate:TApprovedPlatformRuntime;out ErrorText:string):Boolean;
begin
  Result:=False;Candidate:=Default(TApprovedPlatformRuntime);ErrorText:='The selected approved platform runtime is missing, modified or incompatible.';
  var Active,Previous:string;var Bundle:TBundleManifest;
  try
    if not ReadState(Active,Previous) or not ReadApproved(Active,Bundle) then Exit;
    if not VerifyFiles(SlotPath(Active),Bundle,nil,True) then Exit;
    Candidate:=Bundle.Info;Candidate.Active:=True;Result:=True;ErrorText:='';
  except Result:=False;end;
end;
function ListApprovedPlatformRuntimes:TArray<TApprovedPlatformRuntime>;
begin
  Result:=nil;var Active,Previous:string;ReadState(Active,Previous);
  var Search:TSearchRec;var Folder:=TPath.Combine(Root,'slots');
  if FindFirst(TPath.Combine(Folder,'*'),faDirectory,Search)<>0 then Exit;
  try
    repeat
      if Length(Result)>=16 then Break;
      if (Search.Attr and faDirectory)=0 then Continue;
      var Bundle:TBundleManifest;if not ReadApproved(Search.Name,Bundle) then Continue;
      Bundle.Info.Active:=Bundle.Info.Slot=Active;Bundle.Info.Previous:=Bundle.Info.Slot=Previous;
      Result:=Result+[Bundle.Info];
    until FindNext(Search)<>0;
  finally System.SysUtils.FindClose(Search);end;
end;
procedure CopyFileChecked(const Source,Destination:string;Size:Int64;const Cancel:TFunc<Boolean>);
begin
  ForceDirectories(ExtractFileDir(Destination));var Input:=TFileStream.Create(Source,fmOpenRead or fmShareDenyWrite);
  try
    if Input.Size<>Size then raise EReadError.Create('Bundle file changed');
    var Output:=TFileStream.Create(Destination,fmCreate);var Buffer:array[0..65535]of Byte;var Copied:=Int64(0);
    try
      repeat
        CheckCancel(Cancel);var Count:=Input.Read(Buffer,SizeOf(Buffer));if Count=0 then Break;
        Inc(Copied,Count);if Copied>Size then raise EReadError.Create('Bundle file grew');Output.WriteBuffer(Buffer,Count);
      until False;
      if Copied<>Size then raise EReadError.Create('Bundle file truncated');
      if not FlushFileBuffers(Output.Handle) then RaiseLastOSError;
    finally Output.Free;end;
  finally Input.Free;end;
end;
function ApprovePlatformRuntimeFolder(const Folder,ExpectedManifestSHA256:string;
  const Cancel:TFunc<Boolean>;const Progress:TPlatformRuntimeProgress;out ErrorText:string):Boolean;
var Lock:THandle;Stage,Slot:string;Published:Boolean;
begin
  Result:=False;ErrorText:='';Lock:=INVALID_HANDLE_VALUE;Stage:='';Published:=False;
  try
    try
      var Candidate:TApprovedPlatformRuntime;
      if not InspectPlatformRuntimeFolder(Folder,Candidate,ErrorText) then Exit;
      if not SameText(Candidate.ManifestSHA256,ExpectedManifestSHA256) then
      begin ErrorText:='The package changed after its approval details were shown.';Exit;end;
      var Bundle:TBundleManifest;
      if not ParseManifest(ReadText(TPath.Combine(Folder,'platform-runtime.json'),2*1024*1024),Folder,Bundle) or
        not SameText(Bundle.Info.ManifestSHA256,ExpectedManifestSHA256) then raise EReadError.Create('Bundle changed');
      Lock:=AcquireLock(Cancel);if Length(ListApprovedPlatformRuntimes)>=16 then raise EInOutError.Create('Version limit');
      Slot:=LowerCase(TGUID.NewGuid.ToString.Replace('{','').Replace('}','').Replace('-',''));Stage:=SlotPath(Slot);ForceDirectories(Stage);
      var Index:=0;
      for var Item in Bundle.Files do
      begin
        CopyFileChecked(FilePath(Folder,Item.Path),FilePath(Stage,Item.Path),Item.Size,Cancel);Inc(Index);
        if Assigned(Progress) then Progress('Staging approved platform runtime',Index*70 div Length(Bundle.Files));
      end;
      AtomicText(TPath.Combine(Stage,'platform-runtime.json'),Bundle.Text);
      var StagedManifest:=Bundle.Text;
      if not ParseManifest(StagedManifest,Stage,Bundle) or not VerifyFiles(Stage,Bundle,Cancel,True) then raise EReadError.Create('Staging verification');
      if Assigned(Progress) then Progress('Checking runtime startup on this Windows host',80);
      if not NativeSmoke(Bundle,Cancel) then
      begin ErrorText:='The staged runtime failed startup/dependency checks. Windows 7 SP1 requires the secure-loader update KB2533623/KB3063858 and Universal CRT KB2999226 or superseding updates. The current version was retained.';Exit;end;
      var Receipt:=TJSONObject.Create;
      try
        var Host:=DetectPlatformHost;Receipt.AddPair('manifest_sha256',Bundle.Info.ManifestSHA256);
        Receipt.AddPair('native_version',Bundle.Info.Version);Receipt.AddPair('host_major',TJSONNumber.Create(Host.Major));
        Receipt.AddPair('host_minor',TJSONNumber.Create(Host.Minor));Receipt.AddPair('host_build',TJSONNumber.Create(Host.Build));
        AtomicText(TPath.Combine(Stage,'approved.dpapi'),ProtectIPTVSecret(Receipt.ToJSON));
      finally Receipt.Free;end;
      var Active,Previous:string;if not ReadState(Active,Previous) then Active:='builtin';
      CheckCancel(Cancel);WriteState(Slot,Active);Published:=True;Result:=True;
      if Assigned(Progress) then try Progress('Approved platform version activated',100);except end;
    except
      on E:EAbort do ErrorText:='Platform runtime import cancelled.';
      on E:Exception do ErrorText:='Platform runtime import failed; the previous version was retained.';
    end;
  finally
    if not Published and (Stage<>'') then try TDirectory.Delete(Stage,True);except end;
    if Lock<>INVALID_HANDLE_VALUE then CloseHandle(Lock);
  end;
end;
function ActivateApprovedPlatformRuntime(const Slot:string;const Cancel:TFunc<Boolean>;out ErrorText:string):Boolean;
var Lock:THandle;
begin
  if Slot='builtin' then Exit(UseBuiltinPlatformRuntime(Cancel,ErrorText));
  Result:=False;ErrorText:='';Lock:=INVALID_HANDLE_VALUE;
  try
    try
      Lock:=AcquireLock(Cancel);var Bundle:TBundleManifest;
      if not ReadApproved(Slot,Bundle) or not VerifyFiles(SlotPath(Slot),Bundle,Cancel,True) or not NativeSmoke(Bundle,Cancel) then
      begin ErrorText:='This approved runtime version is missing, modified or incompatible.';Exit;end;
      var Active,Previous:string;if not ReadState(Active,Previous) then Active:='builtin';
      CheckCancel(Cancel);if Slot<>Active then WriteState(Slot,Active);Result:=True;
    except ErrorText:='The platform version could not be activated; the existing selection was retained.';end;
  finally if Lock<>INVALID_HANDLE_VALUE then CloseHandle(Lock);end;
end;
function UseBuiltinPlatformRuntime(const Cancel:TFunc<Boolean>;out ErrorText:string):Boolean;
var Lock:THandle;
begin
  Result:=False;ErrorText:='';Lock:=INVALID_HANDLE_VALUE;
  try
    try
      Lock:=AcquireLock(Cancel);var Resolver,JavaScript:TPlatformRuntimeAsset;
      if not SelectedPlatformAssets(Resolver,JavaScript,ErrorText) then Exit;
      var Active,Previous:string;ReadState(Active,Previous);CheckCancel(Cancel);
      if Active<>'builtin' then WriteState('builtin',Active);Result:=True;
    except ErrorText:='The built-in pinned selection could not be restored.';end;
  finally if Lock<>INVALID_HANDLE_VALUE then CloseHandle(Lock);end;
end;
function RollbackApprovedPlatformRuntime(const Cancel:TFunc<Boolean>;out ErrorText:string):Boolean;
begin
  Result:=False;ErrorText:='No previously approved selection is available.';var Active,Previous:string;
  if not ReadState(Active,Previous) or (Previous='') then Exit;
  Result:=ActivateApprovedPlatformRuntime(Previous,Cancel,ErrorText);
end;

end.
