unit PortableUpdate;

// In-place update of an unpacked (portable) copy: only the files whose SHA-256
// differs from the new release are fetched, straight out of the release ZIP with
// HTTP range requests (central directory -> one range per changed entry). Every
// file is verified against the package's BUILD_MANIFEST.json before anything in
// the program folder is touched; the swap keeps a backup and rolls back on any
// failure. User data (settings, library, cache) is never part of a manifest and
// is never touched. Installed copies keep using the Setup upgrade instead.

interface

uses System.SysUtils, System.Classes;

type
  TPortableUpdateProgress = reference to procedure(Percent: Integer);

  TPortableUpdateResult = record
    Changed, Removed: Integer;
    DownloadedBytes: Int64;
  end;

// Full or Lite, from the local BUILD_MANIFEST.json (falls back to the plugin marker).
function PortableEdition(const AppDir: string): string;
// True for an unpacked copy (not an Inno install) whose folder can be written.
function PortableCanSelfUpdate(const AppDir: string): Boolean;
// Worker-thread call. Raises on any failure; the program folder is then unchanged.
function RunPortableUpdate(const AppDir, ZipURL: string; ZipSize: Int64;
  const Progress: TPortableUpdateProgress): TPortableUpdateResult;
// Startup: removes the previous update's backup once the old process is gone.
procedure CleanupPortableUpdate(const AppDir: string);
// Startup of the relaunched copy (/updated-from=<pid>): wait for the old process
// to exit so the single-instance check does not hand over to it, then clean up.
procedure FinishPortableUpdateStartup;
// Starts the updated copy and returns; the caller then closes the player.
function RelaunchUpdatedPlayer: Boolean;

// Diagnostics: bytes fetched over HTTP by the last RunPortableUpdate.
var PortableUpdateBytesFetched: Int64;

// Exposed for tests: the same update from a local copy of the release ZIP.
function RunPortableUpdateFromFile(const AppDir, ZipFile: string;
  const Progress: TPortableUpdateProgress): TPortableUpdateResult;

implementation

uses Winapi.Windows, System.IOUtils, System.JSON, System.Hash, System.ZLib, System.Math,
  System.Generics.Collections, System.Generics.Defaults, System.Net.HttpClient, System.Net.URLClient;

const
  ManifestName = 'BUILD_MANIFEST.json';
  BackupFolder = 'maintenance\update-backup';
  StageFolder = 'maintenance\update-stage';
  MaxEntryBytes = 300 * 1024 * 1024;

type
  TRangeReader = reference to function(Start, Count: Int64): TBytes;
  // One place for the reader to tell how much of its present range has come.
  TReceived = TArray<TProc<Int64>>;

  TZipEntry = record
    Name: string;
    Method: Word;
    CompSize, Size, Offset, NextOffset: Int64;
  end;

  TManifestFile = record
    Path, Sha: string;
    Bytes: Int64;
  end;

function U16(const B: TBytes; P: Integer): Word; inline;
begin Result := B[P] or (Word(B[P + 1]) shl 8); end;

function U32(const B: TBytes; P: Integer): Cardinal; inline;
begin Result := Cardinal(B[P]) or (Cardinal(B[P + 1]) shl 8) or (Cardinal(B[P + 2]) shl 16) or (Cardinal(B[P + 3]) shl 24); end;

function SafeRelative(const Path: string): Boolean;
begin
  Result := (Path <> '') and not Path.StartsWith('/') and not Path.StartsWith('\') and
    not Path.Contains('..') and not Path.Contains(':') and (Pos(#0, Path) = 0);
end;

function LocalPath(const AppDir, Rel: string): string;
begin
  Result := TPath.Combine(AppDir, Rel.Replace('/', '\'));
end;

function FileSha(const FileName: string): string;
begin
  Result := UpperCase(THashSHA2.GetHashStringFromFile(FileName));
end;

function ReadManifest(const Text: string; out Edition: string): TArray<TManifestFile>;
var Root: TJSONValue; Files: TJSONArray; Item: TJSONValue; F: TManifestFile; L: TList<TManifestFile>;
begin
  Edition := '';
  Root := TJSONObject.ParseJSONValue(Text);
  L := TList<TManifestFile>.Create;
  try
    if not (Root is TJSONObject) or not TJSONObject(Root).TryGetValue<TJSONArray>('files', Files) then
      raise Exception.Create('The update manifest is unreadable.');
    TJSONObject(Root).TryGetValue<string>('edition', Edition);
    for Item in Files do
    begin
      F.Path := Item.GetValue<string>('path', '');
      F.Sha := UpperCase(Item.GetValue<string>('sha256', ''));
      F.Bytes := Item.GetValue<Int64>('bytes', -1);
      if not SafeRelative(F.Path) or (Length(F.Sha) <> 64) or (F.Bytes < 0) or (F.Bytes > MaxEntryBytes) then
        raise Exception.Create('The update manifest has an invalid entry.');
      L.Add(F);
    end;
    if L.Count = 0 then raise Exception.Create('The update manifest is empty.');
    Result := L.ToArray;
  finally L.Free; Root.Free; end;
end;

function PortableEdition(const AppDir: string): string;
var Edition: string;
begin
  Result := '';
  var Man := TPath.Combine(AppDir, ManifestName);
  if TFile.Exists(Man) then
  try
    ReadManifest(TFile.ReadAllText(Man, TEncoding.UTF8), Edition);
    if SameText(Edition, 'Lite') then Result := 'Lite'
    else if SameText(Edition, 'Full') then Result := 'Full';
  except end;
  if Result = '' then
    if TFile.Exists(TPath.Combine(AppDir, 'plugins\.lite-baseline')) then Result := 'Lite'
    else Result := 'Full';
end;

function PortableCanSelfUpdate(const AppDir: string): Boolean;
begin
  Result := False;
  if TFile.Exists(TPath.Combine(AppDir, 'VLCModern.installed.ini')) then Exit;
  var Probe := TPath.Combine(AppDir, '.update-probe-' + IntToStr(GetCurrentProcessId));
  try
    TFile.WriteAllText(Probe, '');
    TFile.Delete(Probe);
    Result := True;
  except
    Result := False;
  end;
end;

// ZIP central directory (no ZIP64: release packages are far below 4 GB).
function ReadCentralDirectory(const Read: TRangeReader; ZipSize: Int64): TArray<TZipEntry>;
var Tail, Dir: TBytes; TailStart, CdOffset, CdSize: Int64; P, I, Count: Integer; E: TZipEntry;
  L: TList<TZipEntry>;
begin
  TailStart := Max(Int64(0), ZipSize - 66000);
  Tail := Read(TailStart, ZipSize - TailStart);
  P := Length(Tail) - 22;
  while (P >= 0) and (U32(Tail, P) <> $06054B50) do Dec(P);
  if P < 0 then raise Exception.Create('The release package has no ZIP directory.');
  Count := U16(Tail, P + 10);
  CdSize := U32(Tail, P + 12);
  CdOffset := U32(Tail, P + 16);
  if (CdOffset + CdSize > ZipSize) or (CdSize > 16 * 1024 * 1024) then
    raise Exception.Create('The release package directory is invalid.');
  if CdOffset >= TailStart then Dir := Copy(Tail, CdOffset - TailStart, CdSize)
  else Dir := Read(CdOffset, CdSize);
  L := TList<TZipEntry>.Create;
  try
    P := 0;
    for I := 1 to Count do
    begin
      if (P + 46 > Length(Dir)) or (U32(Dir, P) <> $02014B50) then
        raise Exception.Create('The release package directory is damaged.');
      E.Method := U16(Dir, P + 10);
      E.CompSize := U32(Dir, P + 20);
      E.Size := U32(Dir, P + 24);
      var NameLen := U16(Dir, P + 28);
      var Skip := NameLen + U16(Dir, P + 30) + U16(Dir, P + 32);
      E.Offset := U32(Dir, P + 42);
      E.Name := TEncoding.UTF8.GetString(Dir, P + 46, NameLen).Replace('\', '/');
      E.NextOffset := CdOffset;
      Inc(P, 46 + Skip);
      if not E.Name.EndsWith('/') then L.Add(E);
    end;
    // The next entry's local header bounds each entry's data (+ data descriptor).
    L.Sort(TComparer<TZipEntry>.Construct(
      function(const A, B: TZipEntry): Integer begin Result := CompareValue(A.Offset, B.Offset); end));
    for I := 0 to L.Count - 2 do
    begin
      E := L[I]; E.NextOffset := L[I + 1].Offset; L[I] := E;
    end;
    Result := L.ToArray;
  finally L.Free; end;
end;

function ExtractEntry(const Read: TRangeReader; const E: TZipEntry): TBytes;
var Raw: TBytes; DataStart: Integer; Src: TBytesStream; Z: TZDecompressionStream;
begin
  if (E.Size > MaxEntryBytes) or (E.CompSize > MaxEntryBytes) then raise Exception.Create('Package entry too large.');
  Raw := Read(E.Offset, E.NextOffset - E.Offset);
  if (Length(Raw) < 30) or (U32(Raw, 0) <> $04034B50) then raise Exception.Create('Package entry header is damaged.');
  DataStart := 30 + U16(Raw, 26) + U16(Raw, 28);
  if DataStart + E.CompSize > Length(Raw) then raise Exception.Create('Package entry is truncated.');
  SetLength(Result, E.Size);
  case E.Method of
    0: if E.Size > 0 then Move(Raw[DataStart], Result[0], E.Size);
    8:
      begin
        Src := TBytesStream.Create(Copy(Raw, DataStart, E.CompSize));
        try
          Z := TZDecompressionStream.Create(Src, -15);
          try
            if E.Size > 0 then Z.ReadBuffer(Result[0], E.Size);
          finally Z.Free; end;
        finally Src.Free; end;
      end;
  else raise Exception.Create('Package entry uses an unsupported compression.');
  end;
end;

function BytesSha(const B: TBytes): string;
var H: THashSHA2;
begin
  H := THashSHA2.Create;
  H.Update(B);
  Result := UpperCase(H.HashAsString);
end;

procedure EnsureDir(const FileName: string);
begin
  TDirectory.CreateDirectory(TPath.GetDirectoryName(FileName));
end;

procedure MoveOrFail(const Src, Dst: string);
begin
  EnsureDir(Dst);
  if not MoveFileEx(PChar(Src), PChar(Dst), MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then
    raise Exception.CreateFmt('Could not replace %s (%s)', [TPath.GetFileName(Dst), SysErrorMessage(GetLastError)]);
end;

function RunUpdate(const AppDir: string; const Read: TRangeReader; ZipSize: Int64;
  const Progress: TPortableUpdateProgress; const Received: TReceived): TPortableUpdateResult;
var Entries: TArray<TZipEntry>; Prefix, NewText, Edition, OldEdition, Stamp, Stage, Backup: string;
  ByName: TDictionary<string, TZipEntry>; NewFiles, OldFiles: TArray<TManifestFile>;
  Needed: TList<TManifestFile>; Obsolete: TList<string>; NewPaths: TDictionary<string, Boolean>;
  E: TZipEntry; F: TManifestFile; Total, Done: Int64; Moved: TList<TPair<string, string>>;
  Installed: TList<string>; ReplacePlugins: Boolean; LocalEdition: string;
begin
  Result := Default(TPortableUpdateResult);
  if Assigned(Progress) then Progress(0);
  Entries := ReadCentralDirectory(Read, ZipSize);
  // Package root = folder holding VLCModern.exe ('' or e.g. 'VLC-Modern/').
  Prefix := #0;
  for E in Entries do
    if SameText(TPath.GetFileName(E.Name.Replace('/', '\')), 'VLCModern.exe') and
      (E.Name.CountChar('/') <= 1) then Prefix := Copy(E.Name, 1, Length(E.Name) - Length('VLCModern.exe'));
  if Prefix = #0 then raise Exception.Create('The release package has no VLCModern.exe.');
  ByName := TDictionary<string, TZipEntry>.Create;
  Needed := TList<TManifestFile>.Create;
  Obsolete := TList<string>.Create;
  NewPaths := TDictionary<string, Boolean>.Create;
  Moved := TList<TPair<string, string>>.Create;
  Installed := TList<string>.Create;
  try
    for E in Entries do
      if E.Name.StartsWith(Prefix, True) then ByName.AddOrSetValue(LowerCase(Copy(E.Name, Length(Prefix) + 1, MaxInt)), E);
    if not ByName.TryGetValue(LowerCase(ManifestName), E) then
      raise Exception.Create('The release package has no manifest.');
    var NewBytes := ExtractEntry(Read, E);
    NewText := TEncoding.UTF8.GetString(NewBytes);
    NewFiles := ReadManifest(NewText, Edition);
    LocalEdition := PortableEdition(AppDir);
    if (Edition <> '') and not SameText(Edition, LocalEdition) then
      raise Exception.Create('The update package is for another edition.');

    var OldManifest := TPath.Combine(AppDir, ManifestName);
    OldFiles := nil;
    if TFile.Exists(OldManifest) then
    try OldFiles := ReadManifest(TFile.ReadAllText(OldManifest, TEncoding.UTF8), OldEdition); except OldFiles := nil; end;

    // Plugins belong to one exact libvlccore build. When the core changes the
    // whole plugin folder is replaced; otherwise a Lite copy keeps the full set
    // its user downloaded (it matches the unchanged core).
    ReplacePlugins := False;
    for F in NewFiles do
      if SameText(F.Path, 'libvlccore.dll') then
        ReplacePlugins := not TFile.Exists(LocalPath(AppDir, F.Path)) or (FileSha(LocalPath(AppDir, F.Path)) <> F.Sha);
    var KeepUserPlugins := SameText(LocalEdition, 'Lite') and not ReplacePlugins and
      not TFile.Exists(TPath.Combine(AppDir, 'plugins\.lite-baseline'));

    Total := 0;
    for F in NewFiles do
    begin
      NewPaths.AddOrSetValue(LowerCase(F.Path), True);
      if SameText(F.Path, ManifestName) then Continue;
      var IsPlugin := F.Path.StartsWith('plugins/', True);
      if IsPlugin and KeepUserPlugins then Continue;
      var Dest := LocalPath(AppDir, F.Path);
      if not (IsPlugin and ReplacePlugins) and TFile.Exists(Dest) and
        (TFile.GetSize(Dest) = F.Bytes) and (FileSha(Dest) = F.Sha) then Continue;
      if not ByName.TryGetValue(LowerCase(F.Path), E) or (E.Size <> F.Bytes) then
        raise Exception.Create('The release package does not match its manifest: ' + F.Path);
      Needed.Add(F);
      Inc(Total, E.CompSize);
    end;
    // Files shipped by the old version and gone from the new one.
    for F in OldFiles do
      if not NewPaths.ContainsKey(LowerCase(F.Path)) and TFile.Exists(LocalPath(AppDir, F.Path)) and
        not (F.Path.StartsWith('plugins/', True) and KeepUserPlugins) then Obsolete.Add(F.Path);

    Stamp := FormatDateTime('yyyymmddhhnnss', Now);
    Stage := TPath.Combine(AppDir, StageFolder + '\' + Stamp);
    Backup := TPath.Combine(AppDir, BackupFolder + '\' + Stamp);
    if TDirectory.Exists(Stage) then TDirectory.Delete(Stage, True);
    try
      // 1. Fetch and verify every changed file into the stage.
      Done := 0;
      // The program file is nearly the whole download: the bar moves within a file too.
      if Assigned(Progress) and (Total > 0) then
        Received[0] := procedure(Bytes: Int64)
          begin Progress(Integer((Done + Min(Bytes, E.CompSize)) * 95 div Total)); end;
      for F in Needed do
      begin
        E := ByName[LowerCase(F.Path)];
        var Data := ExtractEntry(Read, E);
        if (Length(Data) <> F.Bytes) or (BytesSha(Data) <> F.Sha) then
          raise Exception.Create('Downloaded file failed verification: ' + F.Path);
        var Target := LocalPath(Stage, F.Path);
        EnsureDir(Target);
        TFile.WriteAllBytes(Target, Data);
        Inc(Done, E.CompSize);
        if Assigned(Progress) and (Total > 0) then Progress(Integer(Done * 95 div Total));
      end;
      Result.DownloadedBytes := Done;

      // 2. Swap: back up what is replaced (a running EXE/DLL can be renamed), then move in.
      try
        // File by file: a loaded plugin DLL can be renamed, its folder cannot.
        if ReplacePlugins and TDirectory.Exists(TPath.Combine(AppDir, 'plugins')) then
          for var Old in TDirectory.GetFiles(TPath.Combine(AppDir, 'plugins'), '*', TSearchOption.soAllDirectories) do
          begin
            var Rel := Copy(Old, Length(IncludeTrailingPathDelimiter(AppDir)) + 1, MaxInt);
            MoveOrFail(Old, TPath.Combine(Backup, Rel));
            Moved.Add(TPair<string, string>.Create(Old, TPath.Combine(Backup, Rel)));
          end;
        for var Rel in Obsolete do
        begin
          var Dest := LocalPath(AppDir, Rel);
          if not TFile.Exists(Dest) then Continue;
          MoveOrFail(Dest, LocalPath(Backup, Rel));
          Moved.Add(TPair<string, string>.Create(Dest, LocalPath(Backup, Rel)));
        end;
        for F in Needed do
        begin
          var Dest := LocalPath(AppDir, F.Path);
          if TFile.Exists(Dest) then
          begin
            MoveOrFail(Dest, LocalPath(Backup, F.Path));
            Moved.Add(TPair<string, string>.Create(Dest, LocalPath(Backup, F.Path)));
          end;
          MoveOrFail(LocalPath(Stage, F.Path), Dest);
          Installed.Add(Dest);
        end;
        // The manifest goes last: a copy with the new manifest is a complete copy.
        var ManTmp := OldManifest + '.new';
        TFile.WriteAllBytes(ManTmp, NewBytes);
        MoveOrFail(ManTmp, OldManifest);
      except
        // Roll back: remove what was moved in, restore every backup (newest first).
        for var I := Installed.Count - 1 downto 0 do
          if TFile.Exists(Installed[I]) then DeleteFile(PChar(Installed[I]));
        for var I := Moved.Count - 1 downto 0 do
          MoveFileEx(PChar(Moved[I].Value), PChar(Moved[I].Key), MOVEFILE_REPLACE_EXISTING);
        raise;
      end;
      Result.Changed := Needed.Count;
      Result.Removed := Obsolete.Count;
      if Assigned(Progress) then Progress(100);
    finally
      Received[0] := nil;
      if TDirectory.Exists(Stage) then try TDirectory.Delete(Stage, True); except end;
    end;
  finally
    Installed.Free; Moved.Free; NewPaths.Free; Obsolete.Free; Needed.Free; ByName.Free;
  end;
end;

function RunPortableUpdate(const AppDir, ZipURL: string; ZipSize: Int64;
  const Progress: TPortableUpdateProgress): TPortableUpdateResult;
var Client: THTTPClient; Full: TMemoryStream;
begin
  Client := THTTPClient.Create;
  Full := nil;
  PortableUpdateBytesFetched := 0;
  var Received: TReceived;
  SetLength(Received, 1);
  try
    Client.ConnectionTimeout := 10000;
    Client.ResponseTimeout := 30000;
    Client.UserAgent := 'VLC-Modern';
    Client.ReceiveDataCallback :=
      procedure(const Sender: TObject; ContentLength, ReadCount: Int64; var Abort: Boolean)
      begin
        if Assigned(Received[0]) then Received[0](ReadCount);
      end;
    var Read: TRangeReader :=
      function(Start, Count: Int64): TBytes
      var Body: TBytesStream; Response: IHTTPResponse;
      begin
        if (Start < 0) or (Count < 0) or (Start + Count > ZipSize) then raise Exception.Create('Invalid package range.');
        if Count = 0 then Exit(nil);
        if Full <> nil then
        begin
          SetLength(Result, Count);
          Full.Position := Start;
          Full.ReadBuffer(Result[0], Count);
          Exit;
        end;
        Body := TBytesStream.Create;
        try
          Response := Client.Get(ZipURL, Body,
            [TNameValuePair.Create('Range', Format('bytes=%d-%d', [Start, Start + Count - 1]))]);
          if Response.StatusCode = 206 then
          begin
            if Body.Size <> Count then raise Exception.Create('Incomplete package range.');
            Result := Copy(Body.Bytes, 0, Count);
            Inc(PortableUpdateBytesFetched, Count);
          end
          else if (Response.StatusCode = 200) and (Body.Size = ZipSize) then
          begin
            // Server ignored the range: keep the whole package and read from it.
            Inc(PortableUpdateBytesFetched, Body.Size);
            Full := TMemoryStream.Create;
            Full.WriteBuffer(Body.Bytes[0], Body.Size);
            SetLength(Result, Count);
            Full.Position := Start;
            Full.ReadBuffer(Result[0], Count);
          end
          else raise Exception.CreateFmt('Package download failed (HTTP %d).', [Response.StatusCode]);
        finally Body.Free; end;
      end;
    Result := RunUpdate(AppDir, Read, ZipSize, Progress, Received);
  finally
    Full.Free;
    Client.Free;
  end;
end;

function RunPortableUpdateFromFile(const AppDir, ZipFile: string;
  const Progress: TPortableUpdateProgress): TPortableUpdateResult;
var Stream: TFileStream;
begin
  Stream := TFileStream.Create(ZipFile, fmOpenRead or fmShareDenyWrite);
  try
    var Read: TRangeReader :=
      function(Start, Count: Int64): TBytes
      begin
        if (Start < 0) or (Count < 0) or (Start + Count > Stream.Size) then raise Exception.Create('Invalid package range.');
        SetLength(Result, Count);
        Stream.Position := Start;
        if Count > 0 then Stream.ReadBuffer(Result[0], Count);
      end;
    Result := RunUpdate(AppDir, Read, Stream.Size, Progress, [nil]);
  finally Stream.Free; end;
end;

function RelaunchUpdatedPlayer: Boolean;
var SI: TStartupInfo; PI: TProcessInformation; Cmd: string;
begin
  Cmd := Format('"%s" /updated-from=%d', [ParamStr(0), GetCurrentProcessId]);
  UniqueString(Cmd);
  FillChar(SI, SizeOf(SI), 0); SI.cb := SizeOf(SI);
  Result := CreateProcess(nil, PChar(Cmd), nil, nil, False, 0, nil,
    PChar(ExtractFileDir(ParamStr(0))), SI, PI);
  if Result then begin CloseHandle(PI.hThread); CloseHandle(PI.hProcess); end;
end;

procedure FinishPortableUpdateStartup;
const Key = '/updated-from=';
begin
  for var I := 1 to ParamCount do
    if ParamStr(I).StartsWith(Key, True) then
    begin
      var Pid := StrToIntDef(Copy(ParamStr(I), Length(Key) + 1, 12), 0);
      if Pid > 0 then
      begin
        var H := OpenProcess(SYNCHRONIZE, False, DWORD(Pid));
        if H <> 0 then begin WaitForSingleObject(H, 30000); CloseHandle(H); end;
      end;
      CleanupPortableUpdate(ExtractFileDir(ParamStr(0)));
      Exit;
    end;
  // A previous update whose old process was still exiting at the first try.
  if TDirectory.Exists(TPath.Combine(ExtractFileDir(ParamStr(0)), BackupFolder)) then
    CleanupPortableUpdate(ExtractFileDir(ParamStr(0)));
end;

procedure CleanupPortableUpdate(const AppDir: string);
begin
  var Folders: TArray<string> := [BackupFolder, StageFolder];
  for var Folder in Folders do
  begin
    var Path := TPath.Combine(AppDir, Folder);
    if TDirectory.Exists(Path) then
      try TDirectory.Delete(Path, True); except end; // retried at the next start
  end;
end;

end.
