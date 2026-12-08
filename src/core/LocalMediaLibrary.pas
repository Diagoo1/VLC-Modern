unit LocalMediaLibrary;

interface

uses System.SysUtils, IPTVSQLite;

const
  LocalLibrarySchemaSQL =
    'CREATE TABLE IF NOT EXISTS local_roots(root_key TEXT PRIMARY KEY,path TEXT NOT NULL,last_complete INTEGER NOT NULL DEFAULT 0);'+
    'CREATE TABLE IF NOT EXISTS local_items(path_key TEXT PRIMARY KEY,path TEXT NOT NULL,root_key TEXT NOT NULL,file_key TEXT NOT NULL,'+
    'title TEXT NOT NULL,year INTEGER NOT NULL,season INTEGER NOT NULL,episode INTEGER NOT NULL,'+
    'bytes INTEGER NOT NULL,modified INTEGER NOT NULL,generation TEXT NOT NULL,available INTEGER NOT NULL DEFAULT 1,'+
    'favorite INTEGER NOT NULL DEFAULT 0,watched INTEGER NOT NULL DEFAULT 0,position_ms INTEGER NOT NULL DEFAULT 0,'+
    'duration_ms INTEGER NOT NULL DEFAULT 0,last_played INTEGER NOT NULL DEFAULT 0,metadata TEXT NOT NULL DEFAULT '''');'+
    'CREATE INDEX IF NOT EXISTS local_items_title ON local_items(available,title COLLATE NOCASE,path);'+
    'CREATE INDEX IF NOT EXISTS local_items_root ON local_items(root_key,generation);'+
    'CREATE INDEX IF NOT EXISTS local_items_history ON local_items(available,last_played DESC,path);'+
    'CREATE INDEX IF NOT EXISTS local_items_key ON local_items(file_key);';
  LocalSmartSchemaSQL =
    'CREATE TABLE IF NOT EXISTS local_smart_lists(id TEXT PRIMARY KEY,name TEXT NOT NULL,filter INTEGER NOT NULL,query TEXT NOT NULL,'+
    'kind INTEGER NOT NULL,min_year INTEGER NOT NULL,max_year INTEGER NOT NULL);'+
    'CREATE INDEX IF NOT EXISTS local_items_year ON local_items(available,year,title COLLATE NOCASE,path);';
  LocalLibraryTouchSQL = 'UPDATE local_items SET generation=?1,available=1 WHERE path_key=?2 AND root_key=?3 AND file_key=?4';
  LocalLibraryUpsertSQL =
    'INSERT INTO local_items(path_key,path,root_key,file_key,title,year,season,episode,bytes,modified,generation)'+
    ' VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11) ON CONFLICT(path_key) DO UPDATE SET '+
    'path=excluded.path,root_key=excluded.root_key,file_key=excluded.file_key,title=excluded.title,year=excluded.year,'+
    'season=excluded.season,episode=excluded.episode,bytes=excluded.bytes,modified=excluded.modified,'+
    'generation=excluded.generation,available=1,'+
    'favorite=CASE WHEN local_items.file_key=excluded.file_key THEN local_items.favorite ELSE 0 END,'+
    'watched=CASE WHEN local_items.file_key=excluded.file_key THEN local_items.watched ELSE 0 END,'+
    'position_ms=CASE WHEN local_items.file_key=excluded.file_key THEN local_items.position_ms ELSE 0 END,'+
    'duration_ms=CASE WHEN local_items.file_key=excluded.file_key THEN local_items.duration_ms ELSE 0 END,'+
    'last_played=CASE WHEN local_items.file_key=excluded.file_key THEN local_items.last_played ELSE 0 END,'+
    'metadata=CASE WHEN local_items.file_key=excluded.file_key THEN local_items.metadata ELSE '''' END';
  LocalLibraryMarkMissingSQL = 'UPDATE local_items SET available=0 WHERE root_key=?1 AND generation<>?2 AND available=1';
  LocalLibraryPlaybackSQL = 'UPDATE local_items SET position_ms=?1,duration_ms=?2,last_played=?3,'+
    'watched=CASE WHEN ?2>0 AND ?1>=?2-5000 THEN 1 ELSE watched END '+
    'WHERE path_key=?4 AND file_key=?5 AND available=1';

type
  TLocalLibraryFilter = (lfAll, lfFavorites, lfContinue, lfUnwatched, lfRecent);
  TLocalSmartRule = record
    ID, Name, Query: string;
    Filter: TLocalLibraryFilter;
    Kind, MinYear, MaxYear: Integer; // 0 all, 1 movies/non-episodes, 2 episodes
  end;
  TLocalLibraryItem = record
    Path, Key, Title, Metadata: string;
    Year, Season, Episode: Integer;
    Bytes, Modified, PositionMS, DurationMS: Int64;
    Favorite, Watched: Boolean;
  end;
  TLocalLibraryPage = record
    Count: Int64;
    Offset: Integer;
    Items: TArray<TLocalLibraryItem>;
  end;
  TLocalScanResult = record
    Seen, Updated, Unchanged, Removed: Integer;
    Complete, Cancelled, Limited: Boolean;
    Error: string;
  end;
  // Construct/use/free on one background worker. No global connection or startup scan.
  TLocalMediaLibrary = class
  private
    FDB: TSQLiteConnection;
    FCancel: TFunc<Boolean>;
    FDatabasePath: string;
    procedure EnsureSchema;
  public
    constructor Create(const Cancelled: TFunc<Boolean> = nil; const DatabasePath: string = '');
    destructor Destroy; override;
    function ScanFolder(const Folder: string): TLocalScanResult;
    function ReadPage(Filter: TLocalLibraryFilter; const Search: string;
      Offset: Integer; PageSize: Integer = 150): TLocalLibraryPage;
    function RegisteredFolders: TArray<string>;
    function SmartRules: TArray<TLocalSmartRule>;
    function SaveSmartRule(const Rule: TLocalSmartRule): string;
    procedure DeleteSmartRule(const ID: string);
    function ReadSmartPage(const Rule: TLocalSmartRule; Offset: Integer; PageSize: Integer=150):TLocalLibraryPage;
    procedure SetFavorite(const Key: string; Value: Boolean);
    procedure SetWatched(const Key: string; Value: Boolean);
    procedure RecordPlayback(const Path: string; PositionMS, DurationMS: Int64;
      const ExpectedFileKey: string = '');
    procedure StoreMetadata(const Key, JSON: string);
    function Find(const Path: string; out Item: TLocalLibraryItem): Boolean;
  end;

implementation

uses Winapi.Windows, System.Classes, System.IOUtils, System.Hash, System.Math,
  System.DateUtils, System.StrUtils, System.Generics.Collections, PlayerPaths, MediaIdentity, MediaWorkCoordinator;

constructor TLocalMediaLibrary.Create(const Cancelled: TFunc<Boolean>; const DatabasePath: string);
begin
  inherited Create;
  FCancel:=Cancelled;
  FDatabasePath:=DatabasePath;
  if FDatabasePath='' then FDatabasePath:=PlayerDataPath('library'+PathDelim+'local-media.sqlite');
  FDatabasePath:=TPath.GetFullPath(FDatabasePath);
  ForceDirectories(ExtractFileDir(FDatabasePath));
  FDB:=TSQLiteConnection.Create(FDatabasePath,Cancelled);
  EnsureSchema;
  FDB.Exec(LocalSmartSchemaSQL);
end;

destructor TLocalMediaLibrary.Destroy;
begin FDB.Free; inherited; end;

procedure TLocalMediaLibrary.EnsureSchema;
var Mutex:THandle; Acquired,Legacy,HasKey:Boolean;
  procedure Inspect;
  begin
    Legacy:=False; HasKey:=False;
    var Columns:=FDB.Prepare('PRAGMA table_info(local_items)');
    try
      while Columns.Step do
      begin
        Legacy:=True;
        if Columns.ColumnText(1)='path_key' then HasKey:=True;
      end;
    finally Columns.Free; end;
  end;
begin
  Inspect;
  if HasKey then Exit;
  Mutex:=CreateMutex(nil,False,PChar('Local\VLCModern.LocalScan.'+
    THashSHA2.GetHashString(NormalizedMediaPath(FDatabasePath))));
  if Mutex=0 then RaiseLastOSError;
  Acquired:=False;
  try
    var Wait:=WaitForSingleObject(Mutex,5000);
    Acquired:=(Wait=WAIT_OBJECT_0) or (Wait=WAIT_ABANDONED);
    if not Acquired then raise Exception.Create('The local catalog is being initialized. Retry shortly.');
    Inspect;
    if HasKey then Exit;
    FDB.SetTimeLimitMS(300000);
    FDB.BeginWrite;
    try
      if Legacy then FDB.Exec('ALTER TABLE local_items RENAME TO local_items_before_path_keys');
      FDB.Exec(LocalLibrarySchemaSQL);
      if Legacy then
      begin
        // Preserve previous local state and collapse casing-only duplicates.
        // The current available identity wins; matching duplicates merge flags.
        var ReadRows:=FDB.Prepare('SELECT path,root_key,file_key,title,year,season,episode,bytes,modified,'+
          'generation,available,favorite,watched,position_ms,duration_ms,last_played,metadata '+
          'FROM local_items_before_path_keys ORDER BY available DESC,last_played DESC,path');
        var WriteRow:TSQLiteStatement:=nil;
        try
          WriteRow:=FDB.Prepare('INSERT INTO local_items(path_key,path,root_key,file_key,title,year,season,episode,bytes,modified,'+
            'generation,available,favorite,watched,position_ms,duration_ms,last_played,metadata) '+
            'VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15,?16,?17,?18) '+
            'ON CONFLICT(path_key) DO UPDATE SET favorite=MAX(local_items.favorite,excluded.favorite),'+
            'watched=MAX(local_items.watched,excluded.watched),available=MAX(local_items.available,excluded.available),'+
            'metadata=CASE WHEN local_items.metadata='''' THEN excluded.metadata ELSE local_items.metadata END '+
            'WHERE local_items.file_key=excluded.file_key');
          while ReadRows.Step do
          begin
            WriteRow.BindText(1,NormalizedMediaPath(ReadRows.ColumnText(0)));
            for var I:=0 to 16 do
              if I in [0,1,2,3,9,16] then WriteRow.BindText(I+2,ReadRows.ColumnText(I))
              else WriteRow.BindInt64(I+2,ReadRows.ColumnInt64(I));
            WriteRow.Execute; WriteRow.Reset;
          end;
        finally WriteRow.Free; ReadRows.Free; end;
        FDB.Exec('DROP TABLE local_items_before_path_keys');
        // The renamed old table retained index names until it was dropped.
        FDB.Exec(LocalLibrarySchemaSQL);
      end;
      FDB.Exec('PRAGMA user_version=2');
      FDB.Commit;
    except FDB.Rollback; raise; end;
  finally
    FDB.SetTimeLimitMS(15000);
    if Acquired then ReleaseMutex(Mutex);
    CloseHandle(Mutex);
  end;
end;

function TLocalMediaLibrary.ScanFolder(const Folder: string): TLocalScanResult;
var Count, InBatch, ChangedCount, UnchangedCount: Integer; ScanFailed, Limited: Boolean;
    Root, RootKey, Generation: string; Stmt, Touch: TSQLiteStatement; ResultError: string;
    Deadline: UInt64;
  procedure Visit(const Directory: string; Depth: Integer);
  var Search: TSearchRec; NextError: Integer;
    function Finished: Boolean;
    begin
      NextError:=FindNext(Search);
      Result:=NextError<>0;
    end;
  begin
    if Assigned(FCancel) and FCancel() then raise EAbort.Create('Scan cancelled');
    if Depth>32 then begin ScanFailed:=True; Exit; end;
    var Attributes:=GetFileAttributes(PChar(Directory));
    if (Attributes=INVALID_FILE_ATTRIBUTES) or ((Attributes and FILE_ATTRIBUTE_REPARSE_POINT)<>0) then
    begin ScanFailed:=True; Exit; end;
    var Error:=FindFirst(IncludeTrailingPathDelimiter(Directory)+'*',faAnyFile,Search);
    if Error<>0 then
    begin
      if (Error<>ERROR_FILE_NOT_FOUND) and (Error<>ERROR_NO_MORE_FILES) then ScanFailed:=True;
      Exit;
    end;
    try
      repeat
        if Assigned(FCancel) and FCancel() then raise EAbort.Create('Scan cancelled');
        if GetTickCount64>=Deadline then begin Limited:=True; Exit; end;
        if (Search.Name='.') or (Search.Name='..') then Continue;
        var Full:=IncludeTrailingPathDelimiter(Directory)+Search.Name;
        var Attr:=GetFileAttributes(PChar(Full));
        if Attr=INVALID_FILE_ATTRIBUTES then begin ScanFailed:=True; Continue; end;
        if (Attr and FILE_ATTRIBUTE_REPARSE_POINT)<>0 then Continue;
        if (Attr and FILE_ATTRIBUTE_DIRECTORY)<>0 then Visit(Full,Depth+1)
        else if IsLocalMediaExtension(ExtractFileExt(Search.Name)) then
        begin
          if Count>=500000 then begin Limited:=True; Exit; end;
          var Stamp:=Int64(Search.FindData.ftLastWriteTime.dwHighDateTime) shl 32 or
            Search.FindData.ftLastWriteTime.dwLowDateTime;
          // Yield only at transaction boundaries. A waiting scan never keeps
          // a SQLite writer lock while foreground playback is under pressure.
          if (InBatch=0) and MediaWorkShouldYield(mwIndexing) then
          begin
            var YieldUntil:=GetTickCount64+2000;
            while MediaWorkShouldYield(mwIndexing) and (GetTickCount64<YieldUntil) do
            begin
              if Assigned(FCancel) and FCancel() then raise EAbort.Create('Scan cancelled');
              Sleep(50);
            end;
          end;
          var PathKey:=NormalizedMediaPath(Full);
          var FileKey:=MediaFileKey(Full,Search.Size,Stamp);
          if InBatch=0 then FDB.BeginWrite;
          Touch.BindText(1,Generation); Touch.BindText(2,PathKey);
          Touch.BindText(3,RootKey); Touch.BindText(4,FileKey);
          Touch.Execute; Touch.Reset;
          if FDB.Changes<>0 then Inc(UnchangedCount)
          else
          begin
            var Name:=ParseMediaName(Search.Name);
            Stmt.BindText(1,PathKey); Stmt.BindText(2,Full); Stmt.BindText(3,RootKey);
            Stmt.BindText(4,FileKey); Stmt.BindText(5,Name.Title); Stmt.BindInt64(6,Name.Year);
            Stmt.BindInt64(7,Name.Season); Stmt.BindInt64(8,Name.Episode);
            Stmt.BindInt64(9,Search.Size); Stmt.BindInt64(10,Stamp); Stmt.BindText(11,Generation);
            Stmt.Execute; Stmt.Reset; Inc(ChangedCount);
          end;
          Inc(Count); Inc(InBatch);
          if InBatch>=250 then begin FDB.Commit; InBatch:=0; end;
        end;
        if Limited then Exit;
      until Finished;
      if NextError<>ERROR_NO_MORE_FILES then ScanFailed:=True;
    finally System.SysUtils.FindClose(Search); end;
  end;
begin
  Result:=Default(TLocalScanResult);
  var WorkLease:IMediaWorkLease;
  if not TryAcquireMediaWork(mwIndexing,WorkLease) then
  begin Result.Error:='Another media indexing job is active.'; Exit; end;
  Root:=TPath.GetFullPath(Folder);
  while (Length(Root)>Length(TPath.GetPathRoot(Root))) and
    CharInSet(Root[Length(Root)],['\','/']) do Delete(Root,Length(Root),1);
  if not DirectoryExists(Root) then begin Result.Error:='The selected folder is unavailable.'; Exit; end;
  var RootPathKey:=NormalizedMediaPath(Root);
  RootKey:=THashSHA2.GetHashString(RootPathKey);
  // Root registration and complete generations share one per-database lock.
  // A parent/child pair cannot both pass the overlap check in other processes.
  var Mutex:=CreateMutex(nil,False,PChar('Local\VLCModern.LocalScan.'+
    THashSHA2.GetHashString(NormalizedMediaPath(FDatabasePath))));
  if Mutex=0 then RaiseLastOSError;
  var Acquired:=False;
  try
    var Wait:=WaitForSingleObject(Mutex,0);
    Acquired:=(Wait=WAIT_OBJECT_0) or (Wait=WAIT_ABANDONED);
    if not Acquired then begin Result.Error:='Another folder is already being indexed in this local catalog.'; Exit; end;
    var Roots:=FDB.Prepare('SELECT path FROM local_roots');
    try
      var RootCount:=0; var Registered:=False;
      while Roots.Step do
      begin
        Inc(RootCount);
        if RootCount>4096 then begin Result.Error:='The local catalog root limit was reached.'; Exit; end;
        var Existing:=NormalizedMediaPath(Roots.ColumnText(0));
        if Existing=RootPathKey then begin Registered:=True; Continue; end;
        if StartsText(IncludeTrailingPathDelimiter(Existing),RootPathKey) or
          StartsText(IncludeTrailingPathDelimiter(RootPathKey),Existing) then
        begin Result.Error:='This folder overlaps an indexed folder. Refresh the existing parent folder instead.'; Exit; end;
      end;
      if (RootCount>=4096) and not Registered then
      begin Result.Error:='The local catalog root limit was reached.'; Exit; end;
    finally Roots.Free; end;
    var ID:TGUID; if CreateGUID(ID)<>0 then raise Exception.Create('Cannot create scan identity');
    Generation:=GUIDToString(ID); Count:=0; InBatch:=0; ChangedCount:=0; UnchangedCount:=0; ScanFailed:=False; Limited:=False;
    Deadline:=GetTickCount64+300000;
    FDB.SetTimeLimitMS(300000);
    Stmt:=FDB.Prepare('INSERT INTO local_roots(root_key,path) VALUES(?1,?2) ON CONFLICT(root_key) DO NOTHING');
    try Stmt.BindText(1,RootKey); Stmt.BindText(2,Root); Stmt.Execute; finally Stmt.Free; end;
    Stmt:=FDB.Prepare(LocalLibraryUpsertSQL); Touch:=nil;
    try
      Touch:=FDB.Prepare(LocalLibraryTouchSQL);
      try
        Visit(Root,0);
        if InBatch>0 then begin FDB.Commit; InBatch:=0; end;
        Result.Complete:=not ScanFailed and not Limited;
        if Result.Complete then
        begin
          FDB.BeginWrite;
          var Missing:=FDB.Prepare(LocalLibraryMarkMissingSQL);
          try Missing.BindText(1,RootKey); Missing.BindText(2,Generation); Missing.Execute; Result.Removed:=FDB.Changes; finally Missing.Free; end;
          var Complete:=FDB.Prepare('UPDATE local_roots SET last_complete=?1 WHERE root_key=?2');
          try Complete.BindInt64(1,DateTimeToUnix(Now,False)); Complete.BindText(2,RootKey); Complete.Execute;
          finally Complete.Free; end;
          FDB.Commit;
        end;
      except
        on E:EAbort do begin Result.Complete:=False; Result.Cancelled:=True; FDB.Rollback; end;
        on E:ESQLiteCancelled do
        begin
          Result.Complete:=False; Result.Cancelled:=Assigned(FCancel) and FCancel();
          Limited:=not Result.Cancelled; FDB.Rollback;
        end;
        on E:Exception do begin Result.Complete:=False; ResultError:='Indexing stopped; previous completed data was retained.'; FDB.Rollback; end;
      end;
      Result.Seen:=Count-InBatch; Result.Limited:=Limited;
      if Result.Complete then
      begin Result.Updated:=ChangedCount; Result.Unchanged:=UnchangedCount; end;
      if ScanFailed then Result.Error:='Some folders could not be read; missing files were not retired.'
      else if Limited then Result.Error:='The scan reached its file or time limit. It did not retire missing files; choose a smaller folder.'
      else Result.Error:=ResultError;
    finally Touch.Free; Stmt.Free; end;
  finally
    if Acquired then ReleaseMutex(Mutex);
    CloseHandle(Mutex);
  end;
end;

function ReadItem(Stmt: TSQLiteStatement): TLocalLibraryItem;
begin
  Result:=Default(TLocalLibraryItem);
  Result.Path:=Stmt.ColumnText(0); Result.Key:=Stmt.ColumnText(1); Result.Title:=Stmt.ColumnText(2);
  Result.Year:=Stmt.ColumnInt64(3); Result.Season:=Stmt.ColumnInt64(4); Result.Episode:=Stmt.ColumnInt64(5);
  Result.Bytes:=Stmt.ColumnInt64(6); Result.Modified:=Stmt.ColumnInt64(7);
  Result.Favorite:=Stmt.ColumnInt64(8)<>0; Result.Watched:=Stmt.ColumnInt64(9)<>0;
  Result.PositionMS:=Stmt.ColumnInt64(10); Result.DurationMS:=Stmt.ColumnInt64(11);
  Result.Metadata:=Stmt.ColumnText(12);
end;

const Fields='path,file_key,title,year,season,episode,bytes,modified,favorite,watched,position_ms,duration_ms,metadata';

function TLocalMediaLibrary.ReadPage(Filter:TLocalLibraryFilter; const Search:string;
  Offset,PageSize:Integer):TLocalLibraryPage;
begin
  var Rule:=Default(TLocalSmartRule); Rule.Filter:=Filter; Rule.Query:=Search;
  Result:=ReadSmartPage(Rule,Offset,PageSize);
end;

function TLocalMediaLibrary.ReadSmartPage(const Rule:TLocalSmartRule;
  Offset,PageSize:Integer):TLocalLibraryPage;
  procedure BindRule(Stmt:TSQLiteStatement);
  begin
    Stmt.BindText(1,Copy(Trim(Rule.Query),1,256));
    Stmt.BindInt64(4,EnsureRange(Rule.MinYear,0,2100));
    Stmt.BindInt64(5,EnsureRange(Rule.MaxYear,0,2100));
  end;
begin
  var Filter:=Rule.Filter;
  Result:=Default(TLocalLibraryPage);
  Offset:=EnsureRange(Offset,0,500000); PageSize:=EnsureRange(PageSize,1,150);
  var Where:='available=1';
  case Filter of
    lfFavorites: Where:=Where+' AND favorite=1';
    lfContinue: Where:=Where+' AND watched=0 AND position_ms>15000 AND duration_ms>position_ms+5000';
    lfUnwatched: Where:=Where+' AND watched=0';
    lfRecent: Where:=Where+' AND last_played>0';
  end;
  Where:=Where+' AND (?1='''' OR instr(lower(title),lower(?1))>0)'+
    ' AND (?4=0 OR year>=?4) AND (?5=0 OR year<=?5)';
  if Rule.Kind=1 then Where:=Where+' AND episode=0'
  else if Rule.Kind=2 then Where:=Where+' AND episode>0';
  FDB.SetTimeLimitMS(750);
  FDB.BeginRead;
  try
    var Count:=FDB.Prepare('SELECT COUNT(*) FROM local_items WHERE '+Where);
    try
      BindRule(Count);
      if Count.Step then Result.Count:=Count.ColumnInt64(0);
    finally Count.Free; end;
    var Order:='title COLLATE NOCASE,path';
    if Filter in [lfRecent,lfContinue] then Order:='last_played DESC,path';
    var Stmt:=FDB.Prepare('SELECT '+Fields+' FROM local_items WHERE '+Where+
      ' ORDER BY '+Order+' LIMIT ?2 OFFSET ?3');
    var Rows:=TList<TLocalLibraryItem>.Create;
    try
      BindRule(Stmt);
      Stmt.BindInt64(2,PageSize); Stmt.BindInt64(3,Offset);
      while Stmt.Step do Rows.Add(ReadItem(Stmt));
      Result.Offset:=Offset; Result.Items:=Rows.ToArray;
    finally Rows.Free; Stmt.Free; end;
    FDB.Commit;
  except FDB.Rollback; raise; end;
end;

function TLocalMediaLibrary.Find(const Path:string; out Item:TLocalLibraryItem):Boolean;
begin
  Item:=Default(TLocalLibraryItem); Result:=False;
  var Key:string; var Size,Modified:Int64;
  if not ReadMediaFileIdentity(Path,Key,Size,Modified) then Exit;
  FDB.SetTimeLimitMS(750);
  var Stmt:=FDB.Prepare('SELECT '+Fields+' FROM local_items WHERE path_key=?1 AND file_key=?2 AND available=1');
  try
    Stmt.BindText(1,NormalizedMediaPath(Path)); Stmt.BindText(2,Key); Result:=Stmt.Step;
    if Result then Item:=ReadItem(Stmt);
  finally Stmt.Free; end;
end;

procedure TLocalMediaLibrary.SetFavorite(const Key:string; Value:Boolean);
begin
  FDB.SetTimeLimitMS(750);
  var S:=FDB.Prepare('UPDATE local_items SET favorite=?1 WHERE file_key=?2');
  try S.BindInt64(1,Ord(Value)); S.BindText(2,Key); S.Execute; finally S.Free; end;
end;

procedure TLocalMediaLibrary.SetWatched(const Key:string; Value:Boolean);
begin
  FDB.SetTimeLimitMS(750);
  var S:=FDB.Prepare('UPDATE local_items SET watched=?1 WHERE file_key=?2');
  try S.BindInt64(1,Ord(Value)); S.BindText(2,Key); S.Execute; finally S.Free; end;
end;

procedure TLocalMediaLibrary.RecordPlayback(const Path:string; PositionMS,DurationMS:Int64;
  const ExpectedFileKey:string);
begin
  if Path.Contains('://') then Exit;
  var Key:string; var Size,Modified:Int64;
  if not ReadMediaFileIdentity(Path,Key,Size,Modified) or
    ((ExpectedFileKey<>'') and (ExpectedFileKey<>Key)) then Exit;
  FDB.SetTimeLimitMS(750);
  var S:=FDB.Prepare(LocalLibraryPlaybackSQL);
  try
    S.BindInt64(1,Max(Int64(0),PositionMS)); S.BindInt64(2,Max(Int64(0),DurationMS));
    S.BindInt64(3,DateTimeToUnix(Now,False)); S.BindText(4,NormalizedMediaPath(Path)); S.BindText(5,Key); S.Execute;
  finally S.Free; end;
end;

procedure TLocalMediaLibrary.StoreMetadata(const Key,JSON:string);
begin
  if Length(JSON)>16384 then raise EArgumentException.Create('Metadata is too large');
  FDB.SetTimeLimitMS(750);
  var S:=FDB.Prepare('UPDATE local_items SET metadata=?1 WHERE file_key=?2 AND available=1');
  try S.BindText(1,JSON); S.BindText(2,Key); S.Execute; finally S.Free; end;
end;

function TLocalMediaLibrary.RegisteredFolders:TArray<string>;
begin
  Result:=nil; FDB.SetTimeLimitMS(750);
  var Stmt:=FDB.Prepare('SELECT path FROM local_roots ORDER BY path LIMIT 4096');
  try while Stmt.Step do Result:=Result+[Stmt.ColumnText(0)]; finally Stmt.Free; end;
end;

function TLocalMediaLibrary.SmartRules:TArray<TLocalSmartRule>;
begin
  Result:=nil; FDB.SetTimeLimitMS(750);
  var Stmt:=FDB.Prepare('SELECT id,name,filter,query,kind,min_year,max_year FROM local_smart_lists ORDER BY name COLLATE NOCASE,id LIMIT 32');
  try
    while Stmt.Step do
    begin
      var Rule:=Default(TLocalSmartRule);
      Rule.ID:=Stmt.ColumnText(0); Rule.Name:=Stmt.ColumnText(1);
      Rule.Filter:=TLocalLibraryFilter(EnsureRange(Stmt.ColumnInt64(2),Int64(0),Int64(Ord(High(TLocalLibraryFilter)))));
      Rule.Query:=Stmt.ColumnText(3); Rule.Kind:=EnsureRange(Stmt.ColumnInt64(4),Int64(0),Int64(2));
      Rule.MinYear:=EnsureRange(Stmt.ColumnInt64(5),Int64(0),Int64(2100));
      Rule.MaxYear:=EnsureRange(Stmt.ColumnInt64(6),Int64(0),Int64(2100));
      Result:=Result+[Rule];
    end;
  finally Stmt.Free; end;
end;

function TLocalMediaLibrary.SaveSmartRule(const Rule:TLocalSmartRule):string;
begin
  if (Trim(Rule.Name)='') or (Length(Rule.Name)>120) or (Length(Rule.Query)>256) or
    (Length(Rule.ID)>64) or (Ord(Rule.Filter)<0) or (Ord(Rule.Filter)>Ord(High(TLocalLibraryFilter))) or
    (Rule.Kind<0) or (Rule.Kind>2) or (Rule.MinYear<0) or (Rule.MinYear>2100) or
    (Rule.MaxYear<0) or (Rule.MaxYear>2100) or
    ((Rule.MaxYear>0) and (Rule.MaxYear<Rule.MinYear)) then
    raise EArgumentException.Create('Invalid smart playlist rule');
  Result:=Rule.ID;
  if Result='' then Result:=TGUID.NewGuid.ToString;
  FDB.SetTimeLimitMS(1500); FDB.BeginWrite;
  try
    var Existing:=FDB.Prepare('SELECT 1 FROM local_smart_lists WHERE id=?1');
    var Found:=False;
    try Existing.BindText(1,Result); Found:=Existing.Step; finally Existing.Free; end;
    if not Found and (FDB.ScalarInt64('SELECT COUNT(*) FROM local_smart_lists')>=32) then
      raise EInvalidOperation.Create('The smart playlist limit is 32');
    var Stmt:=FDB.Prepare('INSERT INTO local_smart_lists(id,name,filter,query,kind,min_year,max_year) '+
      'VALUES(?1,?2,?3,?4,?5,?6,?7) ON CONFLICT(id) DO UPDATE SET name=excluded.name,filter=excluded.filter,'+
      'query=excluded.query,kind=excluded.kind,min_year=excluded.min_year,max_year=excluded.max_year');
    try
      Stmt.BindText(1,Result); Stmt.BindText(2,Trim(Rule.Name)); Stmt.BindInt64(3,Ord(Rule.Filter));
      Stmt.BindText(4,Trim(Rule.Query)); Stmt.BindInt64(5,Rule.Kind);
      Stmt.BindInt64(6,Rule.MinYear); Stmt.BindInt64(7,Rule.MaxYear); Stmt.Execute;
    finally Stmt.Free; end;
    FDB.Commit;
  except FDB.Rollback; raise; end;
end;

procedure TLocalMediaLibrary.DeleteSmartRule(const ID:string);
begin
  FDB.SetTimeLimitMS(750);
  var Stmt:=FDB.Prepare('DELETE FROM local_smart_lists WHERE id=?1');
  try Stmt.BindText(1,ID); Stmt.Execute; finally Stmt.Free; end;
end;

end.
