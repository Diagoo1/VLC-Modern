unit IPTVLibraryBackup;

interface

uses System.SysUtils;

// A native folder backup avoids an extra archive runtime and never copies an
// open SQLite main file without its WAL. Credentials remain Windows-user bound.
function ExportIPTVLibraryBackup(const ParentDirectory:string;
  const Cancel:TFunc<Boolean>=nil):string;
function ValidateIPTVLibraryBackup(const Directory:string):Boolean;
procedure StageIPTVLibraryRestore(const Directory:string);
// Call after the single-instance broker and before any form/database opens.
function ApplyPendingIPTVLibraryRestore(out Status:string):Boolean;
// Background recording reads metadata only. Hold the same lifetime read
// lease without restoring a backup or acquiring the user-state writer lease.
// Pending recovery belongs to a normal application startup, not a DVR worker.
function AcquireIPTVLibraryReadSession(out Status:string):Boolean;
// Release only after every database/recording consumer has stopped.
procedure ReleaseIPTVLibrarySession;

implementation

uses Winapi.Windows, System.Classes, System.IOUtils, System.JSON,
  System.Hash, System.RegularExpressions, System.IniFiles,
  IPTVLibraryDB, IPTVSQLite, PlaylistSource, SettingsStore, PlayerPaths, IPTVUserStateQueue;

const MaxSettingsBytes=16*1024*1024;
  MaxBackupFiles=261;
  DatabaseName='library.sqlite3'; SettingsName='settings.dpapi';
  ManifestName='manifest.json';

var LibrarySession:THandle=INVALID_HANDLE_VALUE;

procedure ReleaseIPTVLibrarySession;
begin
  if LibrarySession<>INVALID_HANDLE_VALUE then CloseHandle(LibrarySession);
  LibrarySession:=INVALID_HANDLE_VALUE;
end;

function StatePath(const Name:string):string;
begin
  var QA:=GetEnvironmentVariable('VLC_IPTV_QA_CACHE_ROOT');
  if QA<>'' then
  begin
    if not TPath.IsPathRooted(QA) or (GetEnvironmentVariable('VLC_SETTINGS_TEST_ID')='') then
      raise EArgumentException.Create('Isolated backup test directory required');
    Exit(TPath.Combine(QA,Name));
  end;
  Result:=ExpandFileName(PlayerDataPath(Name));
end;

function LibrarySessionLockPath:string;
begin
  // Beside the library database (library folder), not beside the executable.
  if GetEnvironmentVariable('VLC_IPTV_QA_CACHE_ROOT')<>'' then Exit(StatePath('iptv-library-session.lock'));
  Result:=TPath.Combine(ExtractFileDir(LibraryDatabasePath),'iptv-library-session.lock');
end;

function AcquireIPTVLibraryReadSession(out Status:string):Boolean;
begin
  Result:=False;Status:='';
  if LibrarySession<>INVALID_HANDLE_VALUE then Exit(True);
  var Handle:=INVALID_HANDLE_VALUE;
  try
    try
      var Pending:=StatePath('iptv-restore.pending');var Rollback:=StatePath('iptv-restore.rollback');
      if TFile.Exists(Pending) or TFile.Exists(Rollback) then
      begin Status:='The IPTV library requires recovery in the main application.';Exit;end;
      var Path:=LibrarySessionLockPath;
      TDirectory.CreateDirectory(ExtractFileDir(Path));
      Handle:=CreateFile(PChar(Path),GENERIC_READ,FILE_SHARE_READ,nil,OPEN_ALWAYS,FILE_ATTRIBUTE_NORMAL,0);
      if Handle=INVALID_HANDLE_VALUE then
      begin Status:='The IPTV library is being restored or is unavailable.';Exit;end;
      if TFile.Exists(Pending) or TFile.Exists(Rollback) then
      begin Status:='The IPTV library requires recovery in the main application.';Exit;end;
      LibrarySession:=Handle;Handle:=INVALID_HANDLE_VALUE;Result:=True;
    except Status:='The IPTV library is unavailable for background recording.';end;
  finally if Handle<>INVALID_HANDLE_VALUE then CloseHandle(Handle);end;
end;

procedure FlushOwnedFile(const Path:string);
begin
  var Stream:=TFileStream.Create(Path,fmOpenReadWrite or fmShareDenyWrite);
  try if not FlushFileBuffers(Stream.Handle) then RaiseLastOSError;
  finally Stream.Free; end;
end;

procedure WriteAtomicText(const Path,Text:string);
begin
  TDirectory.CreateDirectory(ExtractFileDir(Path));
  var Temp:=Path+'.tmp-'+TGUID.NewGuid.ToString;
  try
    TFile.WriteAllText(Temp,Text,TEncoding.UTF8); FlushOwnedFile(Temp);
    if not MoveFileEx(PChar(Temp),PChar(Path),MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then RaiseLastOSError;
  finally if TFile.Exists(Temp) then TFile.Delete(Temp); end;
end;

procedure CheckCancelled(const Cancel:TFunc<Boolean>);
begin if Assigned(Cancel) and Cancel() then raise EAbort.Create('Backup cancelled'); end;

function FileHash(const Path:string;const Cancel:TFunc<Boolean>=nil):string;
begin
  var Stream:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
  try
    var Hash:=THashSHA2.Create; var Buffer:TBytes; SetLength(Buffer,65536);
    while True do
    begin
      CheckCancelled(Cancel);
      var Count:=Stream.Read(Buffer[0],Length(Buffer)); if Count=0 then Break;
      Hash.Update(Buffer,Cardinal(Count));
    end;
    Result:=Hash.HashAsString;
  finally Stream.Free; end;
end;

function AllowedFile(const Name:string):Boolean;
begin
  Result:=(Name=DatabaseName) or (Name=SettingsName) or
    (Name='downloads.state') or (Name='recordings.state') or (Name='pending-user-state.dpapi') or
    TRegEx.IsMatch(Name,'\Apolicy_[0-9a-fA-F]{64}\.policy\z');
end;

function DestinationFor(const Name:string):string;
begin
  if Name=DatabaseName then Exit(LibraryDatabasePath);
  if Name='pending-user-state.dpapi' then Exit(IPTVUserStateJournalPath);
  if Name='downloads.state' then Exit(TPath.Combine(IPTVCacheDirectory('offline-queue-v1'),'queue.state'));
  if Name='recordings.state' then Exit(TPath.Combine(IPTVCacheDirectory('recording-jobs-v1'),'jobs.state'));
  if Name.StartsWith('policy_') then Exit(TPath.Combine(IPTVCacheDirectory('channel-policy'),Copy(Name,8,MaxInt)));
  raise EArgumentException.Create('Unsupported backup entry');
end;

const EmptySettingsSnapshot = 'VLCModern:empty-iptv-settings:v1';

function SettingsSnapshotBytes:TBytes;
begin
  var Settings:=TAppSettings.Create(StatePath('VLCModern_IPTV.ini'));
  try
    var Snapshot:=Settings.Snapshot;
    if Snapshot='' then Snapshot:=EmptySettingsSnapshot;
    Result:=ProtectIPTVData(TEncoding.UTF8.GetBytes(Snapshot),True,MaxSettingsBytes);
    if Length(Result)=0 then raise EConvertError.Create('Settings backup protection failed');
  finally Settings.Free; end;
end;

function ReadSettings(const Path:string):string;
begin
  if not TFile.Exists(Path) or (TFile.GetSize(Path)>MaxSettingsBytes) then
    raise EArgumentException.Create('Invalid settings backup');
  var Clear:=ProtectIPTVData(TFile.ReadAllBytes(Path),False,MaxSettingsBytes);
  if Length(Clear)=0 then raise EConvertError.Create('Use the Windows account that created this backup');
  Result:=TEncoding.UTF8.GetString(Clear);
  if Result=EmptySettingsSnapshot then Exit('');
  var Lines:=TStringList.Create; var Memory:=TMemIniFile.Create('');
  try
    Lines.Text:=Result; Memory.SetStrings(Lines); Memory.ReadSections(Lines);
    if (Lines.Count=0) or (Lines.Count>4096) then raise EConvertError.Create('Invalid settings sections');
  finally Memory.Free; Lines.Free; end;
end;

procedure CopyBounded(const Source,Destination:string;MaxSize:Int64);
begin
  if not TFile.Exists(Source) or (TFile.GetSize(Source)>MaxSize) then
    raise EArgumentException.Create('Backup file exceeds bounds');
  TDirectory.CreateDirectory(ExtractFileDir(Destination));
  TFile.Copy(Source,Destination,False);
  FlushOwnedFile(Destination);
end;

function ExportIPTVLibraryBackup(const ParentDirectory:string;const Cancel:TFunc<Boolean>):string;
begin
  if not TPath.IsPathRooted(ParentDirectory) then raise EArgumentException.Create('Absolute backup directory required');
  Result:=TPath.Combine(ParentDirectory,'IPTV-backup-'+FormatDateTime('yyyymmdd-hhnnss',Now)+'-'+TGUID.NewGuid.ToString);
  TDirectory.CreateDirectory(Result);
  var Files:=TJSONObject.Create; var Manifest:=TJSONObject.Create;
  try
   try
    var DB:=TLibraryDatabase.Create(Cancel);
    try DB.Connection.BackupTo(TPath.Combine(Result,DatabaseName),Cancel); finally DB.Free; end;
    TFile.WriteAllBytes(TPath.Combine(Result,SettingsName),SettingsSnapshotBytes);
    for var Name in TArray<string>.Create('downloads.state','recordings.state','pending-user-state.dpapi') do
    begin
      var Source:=DestinationFor(Name);
      if TFile.Exists(Source) then CopyBounded(Source,TPath.Combine(Result,Name),2*1024*1024);
    end;
    var Policies:=IPTVCacheDirectory('channel-policy');
    if TDirectory.Exists(Policies) then
    begin
      var Count:=0;
      for var Source in TDirectory.GetFiles(Policies,'*.policy') do
      begin
        CheckCancelled(Cancel); Inc(Count);
        if Count>256 then raise EArgumentException.Create('Too many source policies for one backup');
        var Name:='policy_'+ExtractFileName(Source);
        if not AllowedFile(Name) then raise EArgumentException.Create('Invalid source policy filename');
        CopyBounded(Source,TPath.Combine(Result,Name),1024*1024);
      end;
    end;
    for var Path in TDirectory.GetFiles(Result) do
    begin FlushOwnedFile(Path); Files.AddPair(ExtractFileName(Path),FileHash(Path,Cancel)); end;
    Manifest.AddPair('format','iptv-library-backup'); Manifest.AddPair('version',TJSONNumber.Create(1));
    Manifest.AddPair('credentials','windows-current-user-dpapi');
    Manifest.AddPair('files',Files); Files:=nil;
    WriteAtomicText(TPath.Combine(Result,ManifestName),Manifest.ToJSON);
  except
    // The completion manifest is written last. An interrupted folder is never
    // treated as a restorable backup, and the live database is untouched.
    if TFile.Exists(TPath.Combine(Result,ManifestName)) then TFile.Delete(TPath.Combine(Result,ManifestName));
    raise;
   end;
  finally Files.Free; Manifest.Free; end;
end;

function ValidateIPTVLibraryBackup(const Directory:string):Boolean;
begin
  Result:=False;
  if not TPath.IsPathRooted(Directory) then Exit;
  for var Suffix in TArray<string>.Create('-wal','-shm','-journal') do
    if TFile.Exists(TPath.Combine(Directory,DatabaseName)+Suffix) then Exit;
  var ManifestPath:=TPath.Combine(Directory,ManifestName);
  if not TFile.Exists(ManifestPath) or (TFile.GetSize(ManifestPath)>128*1024) then Exit;
  var Root:=TJSONObject.ParseJSONValue(TFile.ReadAllText(ManifestPath,TEncoding.UTF8));
  try
    if not (Root is TJSONObject) or (Root.GetValue<string>('format','')<>'iptv-library-backup') or
      (Root.GetValue<Integer>('version',0)<>1) then Exit;
    var Files:=Root.FindValue('files');
    if not (Files is TJSONObject) or (TJSONObject(Files).Count<2) or (TJSONObject(Files).Count>MaxBackupFiles) then Exit;
    if (TJSONObject(Files).GetValue(DatabaseName)=nil) or (TJSONObject(Files).GetValue(SettingsName)=nil) then Exit;
    for var Pair in TJSONObject(Files) do
    begin
      var Name:=Pair.JsonString.Value; if not AllowedFile(Name) then Exit;
      var Path:=TPath.Combine(Directory,Name);
      if not TFile.Exists(Path) or ((GetFileAttributes(PChar(Path)) and FILE_ATTRIBUTE_REPARSE_POINT)<>0) then Exit;
      var Limit:Int64:=2*1024*1024;
      if Name=DatabaseName then Limit:=Int64(2)*1024*1024*1024;
      if Name=SettingsName then Limit:=MaxSettingsBytes;
      if Name='pending-user-state.dpapi' then Limit:=256*1024;
      if (TFile.GetSize(Path)>Limit) or not SameText(FileHash(Path),Pair.JsonValue.Value) then Exit;
      if (Name='pending-user-state.dpapi') and not ValidateIPTVUserStateJournalFile(Path) then Exit;
    end;
    ReadSettings(TPath.Combine(Directory,SettingsName));
    var DB:=TSQLiteConnection.Create(TPath.Combine(Directory,DatabaseName),nil,True);
    try
      DB.SetTimeLimitMS(120000);
      if DB.ScalarInt64('PRAGMA application_id')<>1229997142 then Exit;
      // Version 1 upgrades transactionally when first opened by the library.
      var SchemaVersion:=DB.ScalarInt64('PRAGMA user_version');
      if (SchemaVersion<1) or (SchemaVersion>LibrarySchemaVersion) then Exit;
      if DB.ScalarInt64('SELECT count(*) FROM sqlite_master WHERE type IN (''trigger'',''view'')')<>0 then Exit;
      if DB.ScalarText('PRAGMA quick_check')<>'ok' then Exit;
      var Query:=DB.Prepare('PRAGMA foreign_key_check');
      try if Query.Step then Exit; finally Query.Free; end;
      // Require the expected data tables. SQLite objects are never executed as
      // application scripts during restore.
      if DB.ScalarInt64('SELECT count(*) FROM sqlite_master WHERE type=''table'' AND name IN (''items'',''profiles'',''user_state'',''library_meta'')')<>4 then Exit;
      if SchemaVersion>=2 then
      begin
        if DB.ScalarInt64('SELECT count(*) FROM sqlite_master WHERE type=''table'' AND name=''catalog_counts''')<>1 then Exit;
        if DB.ScalarInt64('SELECT count(*) FROM sqlite_master WHERE type=''table'' AND name IN (''library_legacy_history'',''retired_legacy_history'')')<>2 then Exit;
        if DB.ScalarInt64('SELECT count(*) FROM pragma_table_info(''items'') WHERE name IN (''artwork_payload'',''artwork_digest'',''tvg_id'',''rating_milli'',''quality_rank'',''synopsis'',''rating_source'',''container_extension'')')<>8 then Exit;
      end;
    finally DB.Free; end;
    Result:=True;
  finally Root.Free; end;
end;

procedure CopyBackup(const Source,Target:string);
begin
  TDirectory.CreateDirectory(Target);
  var Root:=TJSONObject.ParseJSONValue(TFile.ReadAllText(TPath.Combine(Source,ManifestName),TEncoding.UTF8));
  try
    for var Pair in TJSONObject(Root.FindValue('files')) do
      CopyBounded(TPath.Combine(Source,Pair.JsonString.Value),TPath.Combine(Target,Pair.JsonString.Value),Int64(2)*1024*1024*1024);
    CopyBounded(TPath.Combine(Source,ManifestName),TPath.Combine(Target,ManifestName),128*1024);
  finally Root.Free; end;
end;

procedure StageIPTVLibraryRestore(const Directory:string);
begin
  if not ValidateIPTVLibraryBackup(Directory) then raise EConvertError.Create('Invalid or incompatible IPTV backup');
  var Stage:=StatePath('iptv-restore-stage-'+TGUID.NewGuid.ToString);
  CopyBackup(Directory,Stage);
  if not ValidateIPTVLibraryBackup(Stage) then raise EConvertError.Create('Staged backup validation failed');
  WriteAtomicText(StatePath('iptv-restore.pending'),Stage);
end;

procedure InstallBackup(const Directory:string;SkipCheckpoint:Boolean=False);
begin
  var Root:=TJSONObject.ParseJSONValue(TFile.ReadAllText(TPath.Combine(Directory,ManifestName),TEncoding.UTF8));
  try
    // Only run before database consumers exist. Checkpoint and close a previous
    // WAL before an atomic main-file replacement; never merge two WAL histories.
    if TFile.Exists(LibraryDatabasePath) and not SkipCheckpoint then
    begin
      var Existing:=TSQLiteConnection.Create(LibraryDatabasePath);
      try Existing.Checkpoint; finally Existing.Free; end;
    end;
    for var Suffix in TArray<string>.Create('-wal','-shm','-journal') do
      if TFile.Exists(LibraryDatabasePath+Suffix) then TFile.Delete(LibraryDatabasePath+Suffix);
    // Quarantine owned optional files absent from the incoming snapshot. Never
    // delete the corresponding downloaded videos or recorded media files.
    for var Name in TArray<string>.Create('downloads.state','recordings.state','pending-user-state.dpapi') do
      if (TJSONObject(Root.FindValue('files')).GetValue(Name)=nil) and TFile.Exists(DestinationFor(Name)) then
        TFile.Move(DestinationFor(Name),DestinationFor(Name)+'.restore-old-'+TGUID.NewGuid.ToString);
    var PolicyDirectory:=IPTVCacheDirectory('channel-policy');
    if TDirectory.Exists(PolicyDirectory) then
      for var PolicyPath in TDirectory.GetFiles(PolicyDirectory,'*.policy') do
      begin
        var Name:='policy_'+ExtractFileName(PolicyPath);
        if AllowedFile(Name) and (TJSONObject(Root.FindValue('files')).GetValue(Name)=nil) then
          TFile.Move(PolicyPath,PolicyPath+'.restore-old-'+TGUID.NewGuid.ToString);
      end;
    for var Pair in TJSONObject(Root.FindValue('files')) do
    begin
      var Name:=Pair.JsonString.Value; if Name=SettingsName then Continue;
      var Destination:=DestinationFor(Name); var Temp:=Destination+'.restore-'+TGUID.NewGuid.ToString;
      CopyBounded(TPath.Combine(Directory,Name),Temp,Int64(2)*1024*1024*1024);
      if not MoveFileEx(PChar(Temp),PChar(Destination),MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then RaiseLastOSError;
    end;
    var Settings:=TAppSettings.Create(StatePath('VLCModern_IPTV.ini'));
    try Settings.Restore(ReadSettings(TPath.Combine(Directory,SettingsName)),True); finally Settings.Free; end;
  finally Root.Free; end;
end;

function ReadControlFile(const Path:string):string;
begin
  if TFile.GetSize(Path)>65536 then raise EConvertError.Create('Invalid restore control file');
  Result:=Trim(TFile.ReadAllText(Path,TEncoding.UTF8));
end;

procedure WriteRestoreJournal(const Path,Mode,Directory,Quarantine:string);
begin
  var Root:=TJSONObject.Create;
  try
    Root.AddPair('version',TJSONNumber.Create(1)); Root.AddPair('mode',Mode);
    Root.AddPair('directory',Directory); Root.AddPair('quarantine',Quarantine);
    WriteAtomicText(Path,Root.ToJSON);
  finally Root.Free; end;
end;

function QuarantineUnreadableDatabase:string;
begin
  Result:=StatePath('IPTV-corrupt-quarantine-'+TGUID.NewGuid.ToString);
  TDirectory.CreateDirectory(Result);
  for var Suffix in TArray<string>.Create('','-wal','-shm','-journal') do
    if TFile.Exists(LibraryDatabasePath+Suffix) then
      CopyBounded(LibraryDatabasePath+Suffix,TPath.Combine(Result,DatabaseName+Suffix),Int64(2)*1024*1024*1024);
  TFile.WriteAllBytes(TPath.Combine(Result,SettingsName),SettingsSnapshotBytes);
  FlushOwnedFile(TPath.Combine(Result,SettingsName));
  for var Name in TArray<string>.Create('downloads.state','recordings.state','pending-user-state.dpapi') do
    if TFile.Exists(DestinationFor(Name)) then
      CopyBounded(DestinationFor(Name),TPath.Combine(Result,Name),2*1024*1024);
  var PolicyDirectory:=IPTVCacheDirectory('channel-policy');
  if TDirectory.Exists(PolicyDirectory) then
  begin
    var Count:=0;
    for var Path in TDirectory.GetFiles(PolicyDirectory,'*.policy') do
    begin
      Inc(Count); if Count>256 then raise EArgumentException.Create('Too many source policies for quarantine');
      var Name:='policy_'+ExtractFileName(Path);
      if not AllowedFile(Name) then raise EArgumentException.Create('Invalid source policy filename');
      CopyBounded(Path,TPath.Combine(Result,Name),1024*1024);
    end;
  end;
end;

function ApplyPendingIPTVLibraryRestore(out Status:string):Boolean;
begin
  Result:=True; Status:='';
  var Pending:=StatePath('iptv-restore.pending'); var Journal:=StatePath('iptv-restore.rollback');
  var Restoring:=TFile.Exists(Pending) or TFile.Exists(Journal);
  // Keep a shared lifetime lease even when SingleInstance is disabled. A second
  // process must never replace the database underneath an active player.
  ReleaseIPTVLibrarySession;
  var SessionPath:=LibrarySessionLockPath;
  try
    TDirectory.CreateDirectory(ExtractFileDir(SessionPath));
    if Restoring then LibrarySession:=CreateFile(PChar(SessionPath),GENERIC_READ or GENERIC_WRITE,0,nil,OPEN_ALWAYS,FILE_ATTRIBUTE_NORMAL,0)
    else LibrarySession:=CreateFile(PChar(SessionPath),GENERIC_READ,FILE_SHARE_READ,nil,OPEN_ALWAYS,FILE_ATTRIBUTE_NORMAL,0);
  except Status:='The IPTV data directory is unavailable. The saved data was not changed.'; Exit(False); end;
  if LibrarySession=INVALID_HANDLE_VALUE then
  begin
    Status:='The IPTV data directory is unavailable or in use. Close other player instances before restoring. The saved data was not changed.';
    Exit(False);
  end;
 try
  try
    // A restore staged after the shared lease was acquired belongs to a later
    // startup. Never mutate data while holding only a reader/session lease.
    if not Restoring then Exit;
    if TFile.Exists(Journal) then
    begin
      var Recovery:=TJSONObject.ParseJSONValue(ReadControlFile(Journal));
      try
        if not (Recovery is TJSONObject) or (Recovery.GetValue<Integer>('version',0)<>1) then
          raise EConvertError.Create('Invalid restore journal');
        var Directory:=Recovery.GetValue<string>('directory','');
        if not ValidateIPTVLibraryBackup(Directory) then raise EConvertError.Create('Restore recovery copy is invalid');
        var Mode:=Recovery.GetValue<string>('mode','');
        if Mode='forward' then
        begin
          InstallBackup(Directory,True);
          if TFile.Exists(Pending) then TFile.Delete(Pending);
          Status:='An interrupted IPTV recovery was completed. The unreadable previous database remains quarantined.';
        end
        else if Mode='rollback' then
        begin
          InstallBackup(Directory,True);
          if TFile.Exists(Pending) then TFile.Move(Pending,Pending+'.failed-'+TGUID.NewGuid.ToString);
          Status:='An interrupted IPTV restore was rolled back. The previous library was recovered.';
        end
        else raise EConvertError.Create('Unknown restore journal mode');
        TFile.Delete(Journal);
      finally Recovery.Free; end;
      Exit;
    end;
    if not TFile.Exists(Pending) then Exit;
    var Stage:=ReadControlFile(Pending);
    if not ValidateIPTVLibraryBackup(Stage) then raise EConvertError.Create('Pending IPTV backup is invalid');
    var Rollback:=''; var Quarantine:='';
    try Rollback:=ExportIPTVLibraryBackup(StatePath('IPTV-restore-history'));
    except
      on E:ESQLiteError do
        if (E.Code and $FF) in [11,26] then
        begin
          // An exception can leave the managed result set to the incomplete backup folder.
          Rollback:='';
          Quarantine:=QuarantineUnreadableDatabase;
        end
        else raise;
    end;
    if Rollback<>'' then WriteRestoreJournal(Journal,'rollback',Rollback,'')
    else WriteRestoreJournal(Journal,'forward',Stage,Quarantine);
    try
      InstallBackup(Stage,Rollback='');
      TFile.Delete(Pending); TFile.Delete(Journal);
      Status:='IPTV library restored. Downloads and recordings require source authorization.';
      if Rollback<>'' then Status:=Status+' The previous library is in IPTV-restore-history.'
      else Status:=Status+' The unreadable previous database was retained in quarantine.';
    except
      if Rollback<>'' then
      begin
        InstallBackup(Rollback,True);
        if TFile.Exists(Journal) then TFile.Delete(Journal);
        if TFile.Exists(Pending) then TFile.Move(Pending,Pending+'.failed-'+TGUID.NewGuid.ToString);
      end;
      raise;
    end;
  except
    Result:=False;
    Status:='IPTV restore could not complete. The recovery files were retained; no playback engine was started.';
  end;
 finally
   if Restoring then
   begin
     CloseHandle(LibrarySession);
     LibrarySession:=CreateFile(PChar(SessionPath),GENERIC_READ,FILE_SHARE_READ,nil,OPEN_ALWAYS,FILE_ATTRIBUTE_NORMAL,0);
     if LibrarySession=INVALID_HANDLE_VALUE then
     begin Result:=False; Status:='Another player is restoring the IPTV library. Reopen this player after it finishes.'; end;
   end;
 end;
end;

initialization
finalization
  ReleaseIPTVLibrarySession;

end.
