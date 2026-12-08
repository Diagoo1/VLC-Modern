unit PlaybackRuntimeCatalog;

interface

uses System.SysUtils, PlatformMediaRuntime;

type
  TPlaybackRuntimeCandidate = record
    ID, Slot, Version, Source, License, LibVLCPath, CorePath, Folder, ManifestSHA256: string;
    MinimumMajor, MinimumMinor, MinimumBuild: Cardinal;
    Machine: Word;
    Active, Previous: Boolean;
  end;
  TPlaybackRuntimeResolution = (prrBuiltin, prrSelected, prrInvalid, prrCancelled);

// Disk/hash checks belong on workers. Imports select a complete LibVLC 3 pair
// and plugin tree for NEXT STARTUP; the existing loader then checks actual ABI.
function InspectPlaybackRuntimeFolder(const Folder:string;out Candidate:TPlaybackRuntimeCandidate;out ErrorText:string):Boolean;
function ApprovePlaybackRuntimeFolder(const Folder,ExpectedManifestSHA256:string;
  const Cancel:TFunc<Boolean>;const Progress:TPlatformRuntimeProgress;out ErrorText:string):Boolean;
function ListPlaybackRuntimes:TArray<TPlaybackRuntimeCandidate>;
function ActivatePlaybackRuntime(const Slot:string;const Cancel:TFunc<Boolean>;out ErrorText:string):Boolean;
function RollbackPlaybackRuntime(const Cancel:TFunc<Boolean>;out ErrorText:string):Boolean;
function UseBuiltinPlaybackRuntime(const Cancel:TFunc<Boolean>;out ErrorText:string):Boolean;
// Only prrBuiltin permits using the bundled runtime. A corrupt/inaccessible
// selection must never silently turn into a different playback implementation.
function PreparePlaybackRuntime(out Candidate:TPlaybackRuntimeCandidate;out ErrorText:string;
  const Cancel:TFunc<Boolean> = nil):TPlaybackRuntimeResolution;
function ResolvePlaybackRuntime(out Candidate:TPlaybackRuntimeCandidate;out ErrorText:string;
  const Cancel:TFunc<Boolean> = nil):Boolean;
function PlaybackRuntimeSelectionPresent:Boolean;
function PlaybackRuntimeDescription:string;
function VerifiedPlaybackRuntimePath:string;
procedure SetLoadedPlaybackRuntimePath(const Folder:string);
function LoadedPlaybackRuntimePath:string;

implementation

uses Winapi.Windows,System.Classes,System.IOUtils,System.Hash,System.JSON,System.StrUtils,
  System.Generics.Collections,PlayerPaths,IPTVSecrets;

type
  TBundleFile=record Path,Hash:string;Size:Int64;Machine:Word;end;
  TBundleManifest=record Info:TPlaybackRuntimeCandidate;Files:TArray<TBundleFile>;Text:string;end;

var LoadedFolder:string;

const MaximumBundleBytes=Int64(512)*1024*1024;
  MaximumBundleFiles=4096;

function Root:string;
begin Result:=PlayerDataPath('runtime\playback-'+IntToStr(SizeOf(Pointer)*8));end;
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
  for var C in Path do if not CharInSet(C,['a'..'z','A'..'Z','0'..'9','_','-','.','/','@']) then Exit;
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
function Compatible(const Info:TPlaybackRuntimeCandidate):Boolean;
begin
  var Host:=DetectPlatformHost;
  Result:=((Host.Major>Info.MinimumMajor) or ((Host.Major=Info.MinimumMajor) and
    ((Host.Minor>Info.MinimumMinor) or ((Host.Minor=Info.MinimumMinor) and (Host.Build>=Info.MinimumBuild))))) and
    ((Host.Major>6) or (Host.Minor>1) or (Host.ServicePack>=1));
  if SizeOf(Pointer)=8 then Result:=Result and (Info.Machine=$8664)
  else Result:=Result and (Info.Machine=$014c);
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
      var Resolver:=Obj.GetValue<string>('libvlc','');var JavaScript:=Obj.GetValue<string>('libvlccore','');
      if (Resolver<>'libvlc.dll') or (JavaScript<>'libvlccore.dll') then Exit;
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
          Names.ContainsKey(LowerCase(Item.Path)) or MatchText(Item.Path,['playback-runtime.json','approved.dpapi']) then Exit;
        Item.Machine:=Word(Machine);
        if MatchText(ExtractFileExt(Item.Path),['.exe','.dll','.pyd']) and (Item.Machine<>Bundle.Info.Machine) then Exit;
        Inc(Total,Item.Size);if Total>MaximumBundleBytes then Exit;
        if SameText(Item.Path,Resolver) then begin HaveResolver:=Item.Machine=Bundle.Info.Machine;end;
        if SameText(Item.Path,JavaScript) then
          HaveJavaScript:=Item.Machine=Bundle.Info.Machine;
        Names.Add(LowerCase(Item.Path),True);Bundle.Files[Index]:=Item;Inc(Index);
      end;
      if not HaveResolver or not HaveJavaScript then Exit;
      Bundle.Info.Folder:=Folder;Bundle.Info.LibVLCPath:=FilePath(Folder,Resolver);Bundle.Info.CorePath:=FilePath(Folder,JavaScript);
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
        else if not MatchText(Name,['playback-runtime.json','approved.dpapi']) and not Expected.ContainsKey(LowerCase(Name)) then Exit;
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
function InspectPlaybackRuntimeFolder(const Folder:string;out Candidate:TPlaybackRuntimeCandidate;out ErrorText:string):Boolean;
begin
  Result:=False;Candidate:=Default(TPlaybackRuntimeCandidate);ErrorText:='The playback runtime package is invalid.';
  try
    var Bundle:TBundleManifest;
    if not ParseManifest(ReadText(TPath.Combine(Folder,'playback-runtime.json'),2*1024*1024),Folder,Bundle) then Exit;
    Candidate:=Bundle.Info;
    if not Compatible(Candidate) then begin ErrorText:='This LibVLC package does not match this player architecture or Windows version.';Exit;end;
    if not VerifyFiles(Folder,Bundle,nil,False) then begin ErrorText:='A package file does not match its pinned size, architecture or SHA-256.';Exit;end;
    Result:=True;ErrorText:='';
  except ErrorText:='The playback runtime package could not be read or verified.';end;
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
    var Folder:=SlotPath(Slot);var Text:=ReadText(TPath.Combine(Folder,'playback-runtime.json'),2*1024*1024);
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
type
  TVLCFixedVersion=record
    Signature,StructureVersion,FileVersionMS,FileVersionLS,ProductVersionMS,ProductVersionLS,
      FlagsMask,Flags,OS,FileType,FileSubType,DateMS,DateLS:Cardinal;
  end;
  PVLCFixedVersion=^TVLCFixedVersion;
function VLCVersionSize(FileName:PWideChar;var Handle:Cardinal):Cardinal;stdcall;
  external 'version.dll' name 'GetFileVersionInfoSizeW';
function VLCVersionInfo(FileName:PWideChar;Handle,Length:Cardinal;Data:Pointer):BOOL;stdcall;
  external 'version.dll' name 'GetFileVersionInfoW';
function VLCQueryVersion(Block:Pointer;SubBlock:PWideChar;var Value:Pointer;var Length:Cardinal):BOOL;stdcall;
  external 'version.dll' name 'VerQueryValueW';
function ReadVLCVersion(const Path:string;out Version:string):Boolean;
begin
  Result:=False;Version:='';var Handle:Cardinal:=0;var Size:=VLCVersionSize(PChar(Path),Handle);
  if (Size<SizeOf(TVLCFixedVersion)) or (Size>1024*1024) then Exit;
  var Data:TBytes;SetLength(Data,Size);
  if not VLCVersionInfo(PChar(Path),0,Size,@Data[0]) then Exit;
  var Fixed:Pointer:=nil;var Length:Cardinal:=0;
  if not VLCQueryVersion(@Data[0],PChar('\'),Fixed,Length) or (Fixed=nil) or (Length<SizeOf(TVLCFixedVersion)) then Exit;
  var Info:=PVLCFixedVersion(Fixed)^;
  if (Info.Signature<>$FEEF04BD) or (HiWord(Info.FileVersionMS)<>3) then Exit;
  Version:=Format('%d.%d.%d.%d',[HiWord(Info.FileVersionMS),LoWord(Info.FileVersionMS),
    HiWord(Info.FileVersionLS),LoWord(Info.FileVersionLS)]);Result:=True;
end;
function NativeSmoke(var Bundle:TBundleManifest;const Cancel:TFunc<Boolean>):Boolean;
begin
  CheckCancel(Cancel);var A,B:string;
  // Never LoadLibrary into a live process to inspect a different LibVLC build.
  // Resource metadata and all hashes are checked now; the real loader performs
  // export/API validation at the next startup before creating any media player.
  Result:=ReadVLCVersion(Bundle.Info.LibVLCPath,A) and ReadVLCVersion(Bundle.Info.CorePath,B) and (A=B);
  if not Result then Exit;
  var Codec:=False;var Audio:=False;var Video:=False;
  for var Item in Bundle.Files do
  begin
    Codec:=Codec or StartsText('plugins/codec/',Item.Path);
    Audio:=Audio or StartsText('plugins/audio_output/',Item.Path);
    Video:=Video or StartsText('plugins/video_output/',Item.Path);
  end;
  Result:=Codec and Audio and Video;if Result then Bundle.Info.Version:=A;
end;
function PlaybackRuntimeSelectionPresent:Boolean;
begin
  var Active,Previous:string;
  if ReadState(Active,Previous) then Exit(Active<>'builtin');
  // Preserve the distinction between no selection and an unreadable selection.
  var Attributes:=GetFileAttributes(PChar(TPath.Combine(Root,'active.json')));
  if Attributes<>INVALID_FILE_ATTRIBUTES then Exit(True);
  var ErrorCode:=GetLastError;
  Result:=(ErrorCode<>ERROR_FILE_NOT_FOUND) and (ErrorCode<>ERROR_PATH_NOT_FOUND);
end;
function PlaybackRuntimeDescription:string;
begin
  Result:='';var Active,Previous:string;var Bundle:TBundleManifest;
  if ReadState(Active,Previous) and ReadApproved(Active,Bundle) then Result:=Bundle.Info.ID+' '+Bundle.Info.Version;
end;
function PreparePlaybackRuntime(out Candidate:TPlaybackRuntimeCandidate;out ErrorText:string;
  const Cancel:TFunc<Boolean>):TPlaybackRuntimeResolution;
begin
  Result:=prrInvalid;Candidate:=Default(TPlaybackRuntimeCandidate);
  ErrorText:='The selected approved playback runtime is missing, modified or incompatible. Choose an approved version or explicitly restore the bundled runtime.';
  var Active,Previous:string;var Bundle:TBundleManifest;
  try
    CheckCancel(Cancel);
    var Marker:=TPath.Combine(Root,'active.json');var Attributes:=GetFileAttributes(PChar(Marker));
    if Attributes=INVALID_FILE_ATTRIBUTES then
    begin
      var ErrorCode:=GetLastError;
      if (ErrorCode=ERROR_FILE_NOT_FOUND) or (ErrorCode=ERROR_PATH_NOT_FOUND) then
      begin CheckCancel(Cancel);ErrorText:='';Result:=prrBuiltin;end;
      Exit;
    end;
    if ((Attributes and (FILE_ATTRIBUTE_DIRECTORY or FILE_ATTRIBUTE_REPARSE_POINT))<>0) or
      not NoReparse(Root,'active.json') or not ReadState(Active,Previous) then Exit;
    CheckCancel(Cancel);
    if Active='builtin' then begin ErrorText:='';Exit(prrBuiltin);end;
    if not ReadApproved(Active,Bundle) then Exit;
    CheckCancel(Cancel);
    if not VerifyFiles(SlotPath(Active),Bundle,Cancel,True) then Exit;
    CheckCancel(Cancel);Candidate:=Bundle.Info;Candidate.Active:=True;
    Result:=prrSelected;ErrorText:='';
  except
    on E:EAbort do begin Result:=prrCancelled;ErrorText:='Playback runtime verification cancelled.';end;
    on E:Exception do Result:=prrInvalid;
  end;
  if Result<>prrSelected then Candidate:=Default(TPlaybackRuntimeCandidate);
end;
function ResolvePlaybackRuntime(out Candidate:TPlaybackRuntimeCandidate;out ErrorText:string;
  const Cancel:TFunc<Boolean>):Boolean;
begin
  Result:=PreparePlaybackRuntime(Candidate,ErrorText,Cancel)=prrSelected;
end;
function ListPlaybackRuntimes:TArray<TPlaybackRuntimeCandidate>;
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
function ApprovePlaybackRuntimeFolder(const Folder,ExpectedManifestSHA256:string;
  const Cancel:TFunc<Boolean>;const Progress:TPlatformRuntimeProgress;out ErrorText:string):Boolean;
var Lock:THandle;Stage,Slot:string;Published:Boolean;
begin
  Result:=False;ErrorText:='';Lock:=INVALID_HANDLE_VALUE;Stage:='';Published:=False;
  try
    try
      var Candidate:TPlaybackRuntimeCandidate;
      if not InspectPlaybackRuntimeFolder(Folder,Candidate,ErrorText) then Exit;
      if not SameText(Candidate.ManifestSHA256,ExpectedManifestSHA256) then
      begin ErrorText:='The package changed after its approval details were shown.';Exit;end;
      var Bundle:TBundleManifest;
      if not ParseManifest(ReadText(TPath.Combine(Folder,'playback-runtime.json'),2*1024*1024),Folder,Bundle) or
        not SameText(Bundle.Info.ManifestSHA256,ExpectedManifestSHA256) then raise EReadError.Create('Bundle changed');
      Lock:=AcquireLock(Cancel);if Length(ListPlaybackRuntimes)>=16 then raise EInOutError.Create('Version limit');
      Slot:=LowerCase(TGUID.NewGuid.ToString.Replace('{','').Replace('}','').Replace('-',''));Stage:=SlotPath(Slot);ForceDirectories(Stage);
      var Index:=0;
      for var Item in Bundle.Files do
      begin
        CopyFileChecked(FilePath(Folder,Item.Path),FilePath(Stage,Item.Path),Item.Size,Cancel);Inc(Index);
        if Assigned(Progress) then Progress('Staging approved playback runtime',Index*70 div Length(Bundle.Files));
      end;
      AtomicText(TPath.Combine(Stage,'playback-runtime.json'),Bundle.Text);
      var StagedManifest:=Bundle.Text;
      if not ParseManifest(StagedManifest,Stage,Bundle) or not VerifyFiles(Stage,Bundle,Cancel,True) then raise EReadError.Create('Staging verification');
      if Assigned(Progress) then Progress('Checking matching LibVLC 3 pair and plugin metadata',80);
      if not NativeSmoke(Bundle,Cancel) then
      begin ErrorText:='The LibVLC 3 pair or its required plugins do not match. The current runtime was retained.';Exit;end;
      var Receipt:=TJSONObject.Create;
      try
        var Host:=DetectPlatformHost;Receipt.AddPair('manifest_sha256',Bundle.Info.ManifestSHA256);
        Receipt.AddPair('native_version',Bundle.Info.Version);Receipt.AddPair('host_major',TJSONNumber.Create(Host.Major));
        Receipt.AddPair('host_minor',TJSONNumber.Create(Host.Minor));Receipt.AddPair('host_build',TJSONNumber.Create(Host.Build));
        AtomicText(TPath.Combine(Stage,'approved.dpapi'),ProtectIPTVSecret(Receipt.ToJSON));
      finally Receipt.Free;end;
      var Active,Previous:string;if not ReadState(Active,Previous) then Active:='builtin';
      CheckCancel(Cancel);WriteState(Slot,Active);Published:=True;Result:=True;
      if Assigned(Progress) then try Progress('Playback runtime selected for next restart',100);except end;
    except
      on E:EAbort do ErrorText:='Playback runtime import cancelled.';
      on E:Exception do ErrorText:='Playback runtime import failed; the previous version was retained.';
    end;
  finally
    if not Published and (Stage<>'') then try TDirectory.Delete(Stage,True);except end;
    if Lock<>INVALID_HANDLE_VALUE then CloseHandle(Lock);
  end;
end;
function ActivatePlaybackRuntime(const Slot:string;const Cancel:TFunc<Boolean>;out ErrorText:string):Boolean;
var Lock:THandle;
begin
  if Slot='builtin' then Exit(UseBuiltinPlaybackRuntime(Cancel,ErrorText));
  Result:=False;ErrorText:='';Lock:=INVALID_HANDLE_VALUE;
  try
    try
      Lock:=AcquireLock(Cancel);var Bundle:TBundleManifest;
      if not ReadApproved(Slot,Bundle) or not VerifyFiles(SlotPath(Slot),Bundle,Cancel,True) or not NativeSmoke(Bundle,Cancel) then
      begin ErrorText:='This approved runtime version is missing, modified or incompatible.';Exit;end;
      var Active,Previous:string;if not ReadState(Active,Previous) then Active:='builtin';
      CheckCancel(Cancel);if Slot<>Active then WriteState(Slot,Active);Result:=True;
    except ErrorText:='The playback version could not be activated; the existing selection was retained.';end;
  finally if Lock<>INVALID_HANDLE_VALUE then CloseHandle(Lock);end;
end;
function UseBuiltinPlaybackRuntime(const Cancel:TFunc<Boolean>;out ErrorText:string):Boolean;
var Lock:THandle;
begin
  Result:=False;ErrorText:='';Lock:=INVALID_HANDLE_VALUE;
  try
    try
      Lock:=AcquireLock(Cancel);
      var Active,Previous:string;ReadState(Active,Previous);CheckCancel(Cancel);
      if Active<>'builtin' then WriteState('builtin',Active);Result:=True;
    except ErrorText:='The built-in pinned selection could not be restored.';end;
  finally if Lock<>INVALID_HANDLE_VALUE then CloseHandle(Lock);end;
end;
function RollbackPlaybackRuntime(const Cancel:TFunc<Boolean>;out ErrorText:string):Boolean;
begin
  Result:=False;ErrorText:='No previously approved selection is available.';var Active,Previous:string;
  if not ReadState(Active,Previous) or (Previous='') then Exit;
  Result:=ActivatePlaybackRuntime(Previous,Cancel,ErrorText);
end;

function VerifiedPlaybackRuntimePath:string;
begin
  Result:='';var Candidate:TPlaybackRuntimeCandidate;var ErrorText:string;
  case PreparePlaybackRuntime(Candidate,ErrorText) of
    prrSelected:Result:=Candidate.Folder;
    prrInvalid:raise EInOutError.Create(ErrorText);
  end;
end;
procedure SetLoadedPlaybackRuntimePath(const Folder:string);
begin LoadedFolder:=Folder;end;
function LoadedPlaybackRuntimePath:string;
begin Result:=LoadedFolder;end;

end.
