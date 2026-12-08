unit PlatformMediaRuntime;

interface

uses System.SysUtils;

type
  TPlatformRuntimeProgress = reference to procedure(const MessageText: string; Percent: Integer);
  TPlatformRuntimeAsset = record
    Key, Version, URL, SHA256, FileName: string;
    Size: Int64;
    Machine: Word;
    CompatibilityBuild: Boolean;
  end;
  TPlatformHost = record
    Major, Minor, Build, ServicePack: Cardinal;
    Architecture: Word;
  end;

function DetectPlatformHost: TPlatformHost;
function SelectPlatformAssets(const Host: TPlatformHost; out Resolver, JavaScript: TPlatformRuntimeAsset;
  out ErrorText: string): Boolean;
function SelectedPlatformAssets(out Resolver, JavaScript: TPlatformRuntimeAsset;
  out ErrorText: string): Boolean;
function PlatformAssetPath(const Asset: TPlatformRuntimeAsset): string;
function ValidatePlatformAsset(const Path: string; const Asset: TPlatformRuntimeAsset): Boolean;
function FindVerifiedPlatformResolver: string;
function PlatformRuntimeInstalled: Boolean;
function PlatformRuntimeDescription: string;
function EnsurePlatformRuntime(const Cancel: TFunc<Boolean>; const Progress: TPlatformRuntimeProgress;
  out ResolverPath, JavaScriptPath, ErrorText: string): Boolean;
function ImportPlatformRuntimeFolder(const Folder: string; const Cancel: TFunc<Boolean>;
  const Progress: TPlatformRuntimeProgress; out ErrorText: string): Boolean;
function RepairPlatformRuntime(const Cancel: TFunc<Boolean>; const Progress: TPlatformRuntimeProgress;
  out ErrorText: string): Boolean;
function RollbackPlatformRuntime(const Cancel: TFunc<Boolean>; out ErrorText: string): Boolean;
function PlatformRuntimeRollbackAvailable: Boolean;

implementation

uses Winapi.Windows, System.Classes, System.IOUtils, System.Hash,
  System.Net.HttpClient, System.Net.URLClient, PlayerPaths, PlatformRuntimeCatalog;

const
  MachineX86 = $014C;
  MachineX64 = $8664;
  MachineARM64 = $AA64;
  NativeIntel = 0;
  NativeAMD64 = 9;
  NativeARM64 = 12;
  MaxRuntimeDownloadMS = 120000;

{$I PlatformRuntimePins.inc}

type
  TRtlVersionInfo = packed record
    Size, Major, Minor, Build, PlatformID: Cardinal;
    CSDVersion: array[0..127] of WideChar;
    ServicePackMajor, ServicePackMinor, SuiteMask: Word;
    ProductType, Reserved: Byte;
  end;
  TRtlGetVersion = function(var Info: TRtlVersionInfo): LongInt; stdcall;
  TBoundedRuntimeStream = class(TFileStream)
  private
    FMaximum: Int64;
    FDeadline: UInt64;
    FCancel: TFunc<Boolean>;
  public
    constructor Create(const Path: string; Maximum: Int64; Deadline: UInt64; const Cancel: TFunc<Boolean>);
    function Write(const Buffer; Count: LongInt): LongInt; override;
  end;
  TRuntimeDownloadMeter = class
    Cancel: TFunc<Boolean>;
    Progress: TPlatformRuntimeProgress;
    Expected: Int64;
    Deadline: UInt64;
    LastPercent: Integer;
    procedure Receive(const Sender: TObject; ContentLength, ReadCount: Int64; var Abort: Boolean);
  end;

function DetectPlatformHost: TPlatformHost;
var Info: TRtlVersionInfo; Native: TSystemInfo; Query: TRtlGetVersion;
begin
  Result := Default(TPlatformHost);
  ZeroMemory(@Info, SizeOf(Info));
  Info.Size := SizeOf(Info);
  @Query := GetProcAddress(GetModuleHandle('ntdll.dll'), 'RtlGetVersion');
  if Assigned(Query) and (Query(Info) = 0) then
  begin
    Result.Major := Info.Major; Result.Minor := Info.Minor;
    Result.Build := Info.Build; Result.ServicePack := Info.ServicePackMajor;
  end;
  // RtlGetVersion avoids version-lie behavior when an old application manifest
  // runs on Windows 10/11. Failure is explicit, never guessed as modern Windows.
  ZeroMemory(@Native, SizeOf(Native));
  GetNativeSystemInfo(Native);
  Result.Architecture := Native.wProcessorArchitecture;
end;

function SelectPlatformAssets(const Host: TPlatformHost; out Resolver, JavaScript: TPlatformRuntimeAsset;
  out ErrorText: string): Boolean;
begin
  Result := False; ErrorText := '';
  Resolver := Default(TPlatformRuntimeAsset); JavaScript := Default(TPlatformRuntimeAsset);
  if (Host.Major < 6) or ((Host.Major = 6) and (Host.Minor < 1)) then
  begin ErrorText := 'YouTube playback components require Windows 7 SP1 or newer.'; Exit; end;
  if (Host.Major = 6) and (Host.Minor = 1) and (Host.ServicePack < 1) then
  begin ErrorText := 'Install Windows 7 Service Pack 1 before using YouTube playback components.'; Exit; end;
  if (Host.Architecture <> NativeIntel) and (Host.Architecture <> NativeAMD64) and
     (Host.Architecture <> NativeARM64) then
  begin ErrorText := 'No verified YouTube runtime is available for this Windows architecture.'; Exit; end;
  if Host.Major >= 10 then
  begin
    case Host.Architecture of
      NativeAMD64: Resolver := PinnedModernX64;
      NativeARM64: Resolver := PinnedModernARM64;
    else Resolver := PinnedModernX86; end;
  end
  else
  begin
    case Host.Architecture of
      NativeAMD64: Resolver := PinnedWin7X64;
      NativeIntel: Resolver := PinnedWin7X86;
    else ErrorText := 'The Windows 7 compatibility runtime supports x86 and x64 only.'; Exit; end;
  end;
  // One small x86 engine also works on x64 Windows. This avoids the reported
  // QuickJS-NG x64 hang on older Windows; never fall through to Node from PATH.
  JavaScript := PinnedQuickJSX86;
  Result := True;
end;

function SelectedPlatformAssets(out Resolver, JavaScript: TPlatformRuntimeAsset;
  out ErrorText: string): Boolean;
var Host: TPlatformHost;
begin
  Host := DetectPlatformHost;
  Result := SelectPlatformAssets(Host, Resolver, JavaScript, ErrorText);
  if Result and (Host.Major = 6) and (Host.Minor = 1) and
    (GetProcAddress(GetModuleHandle('kernel32.dll'), 'AddDllDirectory') = nil) then
  begin
    Result := False;
    ErrorText := 'Windows 7 needs update KB3063858 (or the servicing update that supersedes it) for the YouTube compatibility runtime.';
  end;
end;

function PlatformAssetPath(const Asset: TPlatformRuntimeAsset): string;
begin
  Result := PlayerDataPath('tools\youtube\' + Asset.Key + '\' + Asset.Version + '\' + Asset.FileName);
end;

function RuntimeRoot: string;
begin
  Result := PlayerDataPath('tools\youtube');
end;

function ValidRuntimeSlot(const Slot: string): Boolean;
begin
  if Slot = 'legacy' then Exit(True);
  Result := Length(Slot) = 32;
  if Result then
    for var C in Slot do
      if not CharInSet(C, ['0'..'9', 'a'..'f']) then Exit(False);
end;

function SlotAssetPath(const Slot: string; const Asset: TPlatformRuntimeAsset): string;
begin
  Result := '';
  if not ValidRuntimeSlot(Slot) then Exit;
  if Slot = 'legacy' then Exit(PlatformAssetPath(Asset));
  Result := TPath.Combine(TPath.Combine(TPath.Combine(RuntimeRoot, 'slots'), Slot), Asset.Key + '.exe');
end;

function ReadRuntimeState(out Active, Previous: string): Boolean;
var Input: TFileStream; Bytes: TBytes; Lines: TStringList;
begin
  Result := False; Active := ''; Previous := '';
  try
    Input := TFileStream.Create(TPath.Combine(RuntimeRoot, 'active.txt'), fmOpenRead or fmShareDenyNone);
    try
      if (Input.Size < 1) or (Input.Size > 256) then Exit;
      SetLength(Bytes, Input.Size); Input.ReadBuffer(Bytes[0], Length(Bytes));
    finally Input.Free; end;
    Lines := TStringList.Create;
    try
      Lines.Text := TEncoding.UTF8.GetString(Bytes);
      if (Lines.Count <> 3) or (Lines[0] <> 'VLC-YOUTUBE-BUNDLE-1') or
        not ValidRuntimeSlot(Lines[1]) or
        ((Lines[2] <> '-') and not ValidRuntimeSlot(Lines[2])) then Exit;
      Active := Lines[1]; if Lines[2] <> '-' then Previous := Lines[2];
      Result := True;
    finally Lines.Free; end;
  except Active := ''; Previous := ''; end;
end;

procedure WriteRuntimeState(const Active, Previous: string);
var Temporary, Backup: string; Output: TFileStream; Bytes: TBytes;
begin
  if not ValidRuntimeSlot(Active) or
    ((Previous <> '') and not ValidRuntimeSlot(Previous)) then
    raise Exception.Create('Invalid YouTube runtime transaction.');
  Backup := Previous; if Backup = '' then Backup := '-';
  Bytes := TEncoding.UTF8.GetBytes('VLC-YOUTUBE-BUNDLE-1'#10 + Active + #10 + Backup + #10);
  Temporary := TPath.Combine(RuntimeRoot, 'active.' + TGUID.NewGuid.ToString + '.tmp');
  try
    Output := TFileStream.Create(Temporary, fmCreate);
    try
      Output.WriteBuffer(Bytes[0], Length(Bytes));
      if not FlushFileBuffers(Output.Handle) then RaiseLastOSError;
    finally Output.Free; end;
    if not MoveFileEx(PChar(Temporary), PChar(TPath.Combine(RuntimeRoot, 'active.txt')),
      MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then RaiseLastOSError;
  finally
    if TFile.Exists(Temporary) then try TFile.Delete(Temporary); except end;
  end;
end;

function VerifiedSlot(const Slot: string; const Resolver, JavaScript: TPlatformRuntimeAsset): Boolean;
begin
  Result := ValidRuntimeSlot(Slot) and
    ValidatePlatformAsset(SlotAssetPath(Slot, Resolver), Resolver) and
    ValidatePlatformAsset(SlotAssetPath(Slot, JavaScript), JavaScript);
end;

function ValidatePlatformAsset(const Path: string; const Asset: TPlatformRuntimeAsset): Boolean;
var Stream: TFileStream; DOS: Word; PEOffset: Integer; Signature: Cardinal; Machine: Word;
begin
  Result := False;
  if not TFile.Exists(Path) then Exit;
  try
    Stream := TFileStream.Create(Path, fmOpenRead or fmShareDenyWrite);
    try
      if (Stream.Size <> Asset.Size) or (Stream.Size < 512) then Exit;
      Stream.ReadBuffer(DOS, SizeOf(DOS));
      if DOS <> $5A4D then Exit;
      Stream.Position := $3C; Stream.ReadBuffer(PEOffset, SizeOf(PEOffset));
      if (PEOffset < 64) or (Int64(PEOffset) > Stream.Size - 26) then Exit;
      Stream.Position := PEOffset; Stream.ReadBuffer(Signature, SizeOf(Signature));
      Stream.ReadBuffer(Machine, SizeOf(Machine));
      if (Signature <> $00004550) or (Machine <> Asset.Machine) then Exit;
      Stream.Position := 0;
      Result := SameText(THashSHA2.GetHashString(Stream), Asset.SHA256);
    finally Stream.Free; end;
  except Result := False; end;
end;

function FindVerifiedPlatformResolver: string;
var Resolver, JavaScript: TPlatformRuntimeAsset; ErrorText, Active, Previous: string;
begin
  Result := '';
  if ApprovedPlatformSelectionPresent then
  begin
    var Approved:TApprovedPlatformRuntime;
    if ResolveApprovedPlatformRuntime(Approved,ErrorText) then Result:=Approved.ResolverPath;
    Exit;
  end;
  if not SelectedPlatformAssets(Resolver, JavaScript, ErrorText) then Exit;
  if ReadRuntimeState(Active, Previous) and VerifiedSlot(Active, Resolver, JavaScript) then
    Exit(SlotAssetPath(Active, Resolver));
  if VerifiedSlot('legacy', Resolver, JavaScript) then Result := PlatformAssetPath(Resolver);
end;

function PlatformRuntimeInstalled: Boolean;
var Resolver, JavaScript: TPlatformRuntimeAsset; ErrorText, Active, Previous: string;
begin
  Result := False;
  if ApprovedPlatformSelectionPresent then Exit(ApprovedPlatformRuntimeDescription<>'');
  if not SelectedPlatformAssets(Resolver, JavaScript, ErrorText) then Exit;
  // Cheap UI indication only. The execution path always re-verifies both files.
  if ReadRuntimeState(Active, Previous) then
    Exit(TFile.Exists(SlotAssetPath(Active, Resolver)) and TFile.Exists(SlotAssetPath(Active, JavaScript)));
  Result := TFile.Exists(PlatformAssetPath(Resolver)) and
    TFile.Exists(PlatformAssetPath(JavaScript));
end;

function PlatformRuntimeDescription: string;
var Resolver, JavaScript: TPlatformRuntimeAsset; ErrorText: string;
begin
  if ApprovedPlatformSelectionPresent then Exit(ApprovedPlatformRuntimeDescription);
  if not SelectedPlatformAssets(Resolver, JavaScript, ErrorText) then Exit(ErrorText);
  if Resolver.CompatibilityBuild then Result := 'Windows 7/8 compatibility build'
  else Result := 'Official yt-dlp';
  Result := Result + ' ' + Resolver.Version + ' + QuickJS-NG ' + JavaScript.Version;
end;

constructor TBoundedRuntimeStream.Create(const Path: string; Maximum: Int64;
  Deadline: UInt64; const Cancel: TFunc<Boolean>);
begin
  inherited Create(Path, fmCreate);
  FMaximum := Maximum; FDeadline := Deadline; FCancel := Cancel;
end;

function TBoundedRuntimeStream.Write(const Buffer; Count: LongInt): LongInt;
begin
  if (Count < 0) or (Position > FMaximum - Count) then
    raise EStreamError.Create('YouTube component exceeded its pinned size.');
  if (GetTickCount64 >= FDeadline) or (Assigned(FCancel) and FCancel()) then
    raise EAbort.Create('YouTube component download cancelled or timed out.');
  Result := inherited Write(Buffer, Count);
end;

procedure TRuntimeDownloadMeter.Receive(const Sender: TObject; ContentLength,
  ReadCount: Int64; var Abort: Boolean);
begin
  Abort := Abort or (ContentLength > Expected) or (ReadCount > Expected) or
    (GetTickCount64 >= Deadline) or (Assigned(Cancel) and Cancel());
  if Abort or (Expected <= 0) then Exit;
  var Percent := Integer(ReadCount * 100 div Expected);
  if (Percent >= LastPercent + 5) or (Percent = 100) then
  begin
    LastPercent := Percent;
    if Assigned(Progress) then Progress('Downloading verified YouTube components', Percent);
  end;
end;

procedure CheckCancelled(const Cancel: TFunc<Boolean>; Deadline: UInt64);
begin
  if (Assigned(Cancel) and Cancel()) or (GetTickCount64 >= Deadline) then
    raise EAbort.Create('YouTube component preparation cancelled or timed out.');
end;

function AllowedRuntimeURL(const URL: string): Boolean;
begin
  Result := False;
  try
    var URI := TURI.Create(URL);
    if not SameText(URI.Scheme, 'https') or (URI.UserName <> '') or (URI.Password <> '') then Exit;
    var Host := LowerCase(URI.Host);
    Result := (Host = 'github.com') or (Host = 'release-assets.githubusercontent.com') or
      (Host = 'objects.githubusercontent.com') or (Host = 'github-releases.githubusercontent.com');
  except Result := False; end;
end;

function EnsureAsset(const Asset: TPlatformRuntimeAsset; const Cancel: TFunc<Boolean>;
  const Progress: TPlatformRuntimeProgress; const OfflineFolder: string = '';
  const Destination: string = ''; const VerifiedSource: string = ''): string;
var LockHandle: THandle; Temp: string; Client: THTTPClient; Meter: TRuntimeDownloadMeter;
  Stream: TBoundedRuntimeStream; Reply: IHTTPResponse; Deadline: UInt64;
  URL, Next, OfflinePath: string; Redirects: Integer;
  OfflineInput: TFileStream; CopyBuffer: array[0..65535] of Byte; Copied: Integer;
begin
  Result := Destination; if Result = '' then Result := PlatformAssetPath(Asset);
  Deadline := GetTickCount64 + MaxRuntimeDownloadMS;
  CheckCancelled(Cancel, Deadline);
  if ValidatePlatformAsset(Result, Asset) then Exit;
  TDirectory.CreateDirectory(TPath.GetDirectoryName(Result));
  // File sharing, not a process-local mutex: two player instances cannot publish
  // or replace the same executable concurrently. Each version has its own path.
  LockHandle := INVALID_HANDLE_VALUE;
  repeat
    LockHandle := CreateFile(PChar(Result + '.install-lock'), GENERIC_READ or GENERIC_WRITE,
      0, nil, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, 0);
    if LockHandle <> INVALID_HANDLE_VALUE then Break;
    var Code := GetLastError;
    if (Code <> ERROR_SHARING_VIOLATION) and (Code <> ERROR_LOCK_VIOLATION) then RaiseLastOSError(Code);
    CheckCancelled(Cancel, Deadline); Sleep(25);
  until False;
  Temp := Result + '.' + TGUID.NewGuid.ToString + '.download';
  Client := nil; Meter := nil;
  try
    if ValidatePlatformAsset(Result, Asset) then Exit;
    OfflinePath := '';
    if OfflineFolder <> '' then OfflinePath := TPath.Combine(OfflineFolder, Asset.Key + '.exe')
    else if (VerifiedSource <> '') and ValidatePlatformAsset(VerifiedSource, Asset) then OfflinePath := VerifiedSource;
    if OfflinePath <> '' then
    begin
      if not ValidatePlatformAsset(OfflinePath, Asset) then
        raise Exception.Create('The offline YouTube component is missing or does not match this release: ' + Asset.Key);
      OfflineInput := TFileStream.Create(OfflinePath, fmOpenRead or fmShareDenyWrite);
      try
        Stream := TBoundedRuntimeStream.Create(Temp, Asset.Size, Deadline, Cancel);
        try
          repeat
            CheckCancelled(Cancel, Deadline);
            Copied := OfflineInput.Read(CopyBuffer, SizeOf(CopyBuffer));
            if Copied = 0 then Break;
            Stream.WriteBuffer(CopyBuffer, Copied);
          until False;
        finally Stream.Free; end;
      finally OfflineInput.Free; end;
    end
    else
    begin
    Client := THTTPClient.Create;
    Client.UserAgent := 'VLCModern/YouTubeRuntime';
    Client.ConnectionTimeout := 8000; Client.ResponseTimeout := 10000;
    Client.SecureProtocols := [THTTPSecureProtocol.TLS12];
    Client.HandleRedirects := False;
    Meter := TRuntimeDownloadMeter.Create;
    Meter.Expected := Asset.Size; Meter.Deadline := Deadline;
    Meter.Cancel := Cancel; Meter.Progress := Progress; Meter.LastPercent := -5;
    Client.OnReceiveData := Meter.Receive;
    URL := Asset.URL; Redirects := 0;
    repeat
      CheckCancelled(Cancel, Deadline);
      if not AllowedRuntimeURL(URL) then raise Exception.Create('YouTube component redirect was not trusted.');
      Stream := TBoundedRuntimeStream.Create(Temp, Asset.Size, Deadline, Cancel);
      try
        Reply := Client.Get(URL, Stream);
        if (Reply = nil) then raise Exception.Create('YouTube component download returned no response.');
        if Reply.StatusCode = 200 then Break;
        if (Reply.StatusCode <> 301) and (Reply.StatusCode <> 302) and
           (Reply.StatusCode <> 303) and (Reply.StatusCode <> 307) and (Reply.StatusCode <> 308) then
          raise Exception.CreateFmt('YouTube component download failed (HTTP %d).', [Reply.StatusCode]);
        Next := Reply.HeaderValue['Location'];
      finally Stream.Free; end;
      Inc(Redirects);
      if (Redirects > 5) or not AllowedRuntimeURL(Next) then
        raise Exception.Create('YouTube component redirect limit or origin check failed.');
      URL := Next;
    until False;
    end;
    CheckCancelled(Cancel, Deadline);
    if Assigned(Progress) then Progress('Verifying YouTube components', 100);
    if not ValidatePlatformAsset(Temp, Asset) then
      raise Exception.Create('YouTube component size, SHA-256, or CPU architecture did not match its pinned release.');
    CheckCancelled(Cancel, Deadline);
    if not MoveFileEx(PChar(Temp), PChar(Result), MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then
      RaiseLastOSError;
  finally
    if Client <> nil then Client.OnReceiveData := nil;
    Client.Free; Meter.Free;
    if TFile.Exists(Temp) then
      try TFile.Delete(Temp); except end;
    CloseHandle(LockHandle);
  end;
end;

function AcquireRuntimeLock(const Cancel: TFunc<Boolean>): THandle;
var Deadline: UInt64; Code: Cardinal;
begin
  TDirectory.CreateDirectory(RuntimeRoot);
  Deadline := GetTickCount64 + MaxRuntimeDownloadMS;
  repeat
    CheckCancelled(Cancel, Deadline);
    Result := CreateFile(PChar(TPath.Combine(RuntimeRoot, 'bundle.install-lock')),
      GENERIC_READ or GENERIC_WRITE, 0, nil, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, 0);
    if Result <> INVALID_HANDLE_VALUE then Exit;
    Code := GetLastError;
    if (Code <> ERROR_SHARING_VIOLATION) and (Code <> ERROR_LOCK_VIOLATION) then RaiseLastOSError(Code);
    Sleep(25);
  until False;
end;

procedure PruneRuntimeSlots(const Active, Previous: string);
var Search: TSearchRec; Folder, Slot: string; Count: Integer;
begin
  // Only complete, old transaction directories are eligible. A running Windows
  // executable cannot be deleted; retain its slot and try at a later repair.
  Folder := TPath.Combine(RuntimeRoot, 'slots'); Count := 0;
  if FindFirst(TPath.Combine(Folder, '*'), faAnyFile, Search) <> 0 then Exit;
  try
    repeat
      Inc(Count); if Count > 64 then Break;
      Slot := Search.Name;
      if (Search.Attr and faDirectory = 0) or (Search.Attr and faSymLink <> 0) or
        not ValidRuntimeSlot(Slot) or (Slot = Active) or (Slot = Previous) or (Slot = 'legacy') then Continue;
      // Do not race a resolver that has obtained a path but not launched yet.
      if (Now - Search.TimeStamp) < (1 / 24) then Continue;
      try TDirectory.Delete(TPath.Combine(Folder, Slot), True); except end;
    until FindNext(Search) <> 0;
  finally System.SysUtils.FindClose(Search); end;
end;

function PrepareRuntimeBundle(const Cancel: TFunc<Boolean>; const Progress: TPlatformRuntimeProgress;
  const OfflineFolder: string; ForceRepair: Boolean;
  out ResolverPath, JavaScriptPath, ErrorText: string): Boolean;
var Resolver, JavaScript: TPlatformRuntimeAsset; LockHandle: THandle;
  Active, Previous, Selected, Stage, Folder, Source: string; Published: Boolean; Deadline: UInt64;
begin
  Result := False; ResolverPath := ''; JavaScriptPath := ''; ErrorText := '';
  LockHandle := INVALID_HANDLE_VALUE; Stage := ''; Folder := ''; Published := False;
  Deadline := GetTickCount64 + 3 * UInt64(MaxRuntimeDownloadMS);
  try
   try
    if not SelectedPlatformAssets(Resolver, JavaScript, ErrorText) then Exit;
    if OfflineFolder <> '' then
    begin
      if not ValidatePlatformAsset(TPath.Combine(OfflineFolder, Resolver.Key + '.exe'), Resolver) or
        not ValidatePlatformAsset(TPath.Combine(OfflineFolder, JavaScript.Key + '.exe'), JavaScript) then
        raise Exception.Create('The offline pack does not contain both pinned components for this Windows version.');
    end;
    LockHandle := AcquireRuntimeLock(Cancel);
    ReadRuntimeState(Active, Previous); Selected := '';
    if VerifiedSlot(Active, Resolver, JavaScript) then Selected := Active
    else if VerifiedSlot(Previous, Resolver, JavaScript) then
    begin
      Selected := Previous;
      // A damaged active installation may fall back only to a fully reverified
      // compatible pin. No PATH, arbitrary local binary or latest-release fallback.
      WriteRuntimeState(Selected, '');
    end
    else if VerifiedSlot('legacy', Resolver, JavaScript) then Selected := 'legacy';
    // Once the current and rollback copies are both verified, repeated repair
    // does not create unlimited identical 20 MiB slots on a small disk.
    if (Selected <> '') and (not ForceRepair or
      ((Selected = Active) and VerifiedSlot(Previous, Resolver, JavaScript))) then
    begin
      ResolverPath := SlotAssetPath(Selected, Resolver);
      JavaScriptPath := SlotAssetPath(Selected, JavaScript);
      Exit(True);
    end;
    Stage := LowerCase(TGUID.NewGuid.ToString.Replace('{', '').Replace('}', '').Replace('-', ''));
    Folder := TPath.GetDirectoryName(SlotAssetPath(Stage, Resolver));
    TDirectory.CreateDirectory(Folder);
    Source := SlotAssetPath(Selected, Resolver);
    if Source = '' then Source := PlatformAssetPath(Resolver);
    ResolverPath := EnsureAsset(Resolver, Cancel, Progress, OfflineFolder, SlotAssetPath(Stage, Resolver), Source);
    Source := SlotAssetPath(Selected, JavaScript);
    if Source = '' then Source := PlatformAssetPath(JavaScript);
    JavaScriptPath := EnsureAsset(JavaScript, Cancel, Progress, OfflineFolder, SlotAssetPath(Stage, JavaScript), Source);
    CheckCancelled(Cancel, Deadline);
    if not VerifiedSlot(Stage, Resolver, JavaScript) then
      raise Exception.Create('The staged YouTube component pair failed verification. The active pair was kept.');
    CheckCancelled(Cancel, Deadline);
    // The only publication point. A crash before this rename leaves the old pair
    // intact; a crash afterwards leaves a complete immutable new pair and rollback.
    WriteRuntimeState(Stage, Selected); Published := True;
    try PruneRuntimeSlots(Stage, Selected); except end;
    Result := True;
  except
    on E: Exception do
    begin ResolverPath := ''; JavaScriptPath := ''; ErrorText := E.Message; end;
   end;
  finally
    if (Stage <> '') and not Published and TDirectory.Exists(Folder) then
      try TDirectory.Delete(Folder, True); except end;
    if LockHandle <> INVALID_HANDLE_VALUE then CloseHandle(LockHandle);
  end;
end;

function EnsurePlatformRuntime(const Cancel: TFunc<Boolean>; const Progress: TPlatformRuntimeProgress;
  out ResolverPath, JavaScriptPath, ErrorText: string): Boolean;
begin
  if ApprovedPlatformSelectionPresent then
  begin
    var Approved:TApprovedPlatformRuntime;
    Result:=ResolveApprovedPlatformRuntime(Approved,ErrorText);
    ResolverPath:=Approved.ResolverPath;JavaScriptPath:=Approved.JavaScriptPath;Exit;
  end;
  Result := PrepareRuntimeBundle(Cancel, Progress, '', False, ResolverPath, JavaScriptPath, ErrorText);
  if not Result then ErrorText := ErrorText +
    ' Check TLS 1.2, trusted root certificates, disk space and internet access, or import a verified offline pack.';
end;

function ImportPlatformRuntimeFolder(const Folder: string; const Cancel: TFunc<Boolean>;
  const Progress: TPlatformRuntimeProgress; out ErrorText: string): Boolean;
var ResolverPath, JavaScriptPath: string;
begin
  if (Folder = '') or not TDirectory.Exists(Folder) then
  begin ErrorText := 'Choose the extracted offline YouTube component folder.'; Exit(False); end;
  Result := PrepareRuntimeBundle(Cancel, Progress, Folder, True, ResolverPath, JavaScriptPath, ErrorText);
end;

function RepairPlatformRuntime(const Cancel: TFunc<Boolean>; const Progress: TPlatformRuntimeProgress;
  out ErrorText: string): Boolean;
var ResolverPath, JavaScriptPath: string;
begin
  Result := PrepareRuntimeBundle(Cancel, Progress, '', True, ResolverPath, JavaScriptPath, ErrorText);
end;

function PlatformRuntimeRollbackAvailable: Boolean;
var Active, Previous, ErrorText: string; Resolver, JavaScript: TPlatformRuntimeAsset;
begin
  // Cheap UI hint. Rollback itself performs full size/PE/SHA-256 verification.
  Result := SelectedPlatformAssets(Resolver, JavaScript, ErrorText) and
    ReadRuntimeState(Active, Previous) and (Previous <> '') and
    TFile.Exists(SlotAssetPath(Previous, Resolver)) and TFile.Exists(SlotAssetPath(Previous, JavaScript));
end;

function RollbackPlatformRuntime(const Cancel: TFunc<Boolean>; out ErrorText: string): Boolean;
var Active, Previous: string; Resolver, JavaScript: TPlatformRuntimeAsset; LockHandle: THandle;
begin
  Result := False; ErrorText := ''; LockHandle := INVALID_HANDLE_VALUE;
  try
    try
      if not SelectedPlatformAssets(Resolver, JavaScript, ErrorText) then Exit;
      LockHandle := AcquireRuntimeLock(Cancel);
      if not ReadRuntimeState(Active, Previous) or not VerifiedSlot(Previous, Resolver, JavaScript) then
        raise Exception.Create('No verified rollback pair is available for the currently approved Windows/CPU pins.');
      if not VerifiedSlot(Active, Resolver, JavaScript) then Active := '';
      WriteRuntimeState(Previous, Active);
      Result := True;
    except on E: Exception do ErrorText := E.Message; end;
  finally
    if LockHandle <> INVALID_HANDLE_VALUE then CloseHandle(LockHandle);
  end;
end;

end.
