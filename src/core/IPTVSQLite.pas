unit IPTVSQLite;

interface

uses System.SysUtils, System.Generics.Collections;

const
  SQLiteDatabaseBudgetBytes: Int64 = Int64(2) * 1024 * 1024 * 1024;
  SQLiteConnectionCacheKiB = 2048;
  SQLiteBusyTimeoutMS = 200;

type
  ESQLiteError = class(Exception)
  private
    FCode: Integer;
  public
    constructor CreateCode(Code: Integer; const Operation: string);
    property Code: Integer read FCode;
  end;
  ESQLiteUnavailable = class(ESQLiteError);
  ESQLiteCancelled = class(ESQLiteError);
  TSQLiteStatement = class;
  TSQLiteConnection = class
  private
    FHandle: Pointer;
    FThreadID: Cardinal;
    FCancel: TFunc<Boolean>;
    FDeadline: UInt64;
    FStatements: TList<TSQLiteStatement>;
    FInTransaction: Boolean;
    FReadOnly: Boolean;
    FFileName: string;
    procedure CheckOwner;
    procedure CheckResult(Code: Integer; const Operation: string);
  public
    constructor Create(const FileName: string; const Cancel: TFunc<Boolean> = nil;
      ReadOnly: Boolean = False; ConfigureJournal: Boolean = True);
    destructor Destroy; override;
    procedure Exec(const SQL: string);
    function Prepare(const SQL: string): TSQLiteStatement;
    function ScalarInt64(const SQL: string): Int64;
    function ScalarText(const SQL: string): string;
    procedure BeginRead;
    procedure BeginWrite;
    procedure Commit;
    procedure Rollback;
    procedure Checkpoint;
    procedure ConfigureStorage;
    procedure BackupTo(const AbsoluteFileName: string; const Cancel: TFunc<Boolean> = nil);
    procedure SetTimeLimitMS(TimeoutMS: Cardinal);
    procedure CheckCancelled;
    function Changes: Integer;
    property InTransaction: Boolean read FInTransaction;
    property ReadOnly: Boolean read FReadOnly;
  end;
  TSQLiteStatement = class
  private
    FDatabase: TSQLiteConnection;
    FHandle: Pointer;
    FHasRow: Boolean;
    constructor Create(Database: TSQLiteConnection; const SQL: string);
    procedure CheckColumn(Index: Integer);
  public
    destructor Destroy; override;
    procedure BindText(Index: Integer; const Value: string);
    procedure BindInt64(Index: Integer; Value: Int64);
    procedure BindNull(Index: Integer);
    function Step: Boolean;
    procedure Execute;
    procedure Reset;
    function ColumnText(Index: Integer): string;
    function ColumnInt64(Index: Integer): Int64;
    function ColumnIsNull(Index: Integer): Boolean;
  end;

function SQLiteAvailable(out Description: string): Boolean;
function SQLiteVersion: string;
function SQLiteRuntimePath: string;

implementation

uses Winapi.Windows, System.Classes, System.SyncObjs, System.IOUtils, System.Hash;

const
  SQLITE_OK = 0;
  SQLITE_ROW = 100;
  SQLITE_DONE = 101;
  SQLITE_INTERRUPT = 9;
  SQLITE_MISUSE = 21;
  SQLITE_NULL = 5;
  SQLITE_OPEN_READONLY = $00000001;
  SQLITE_OPEN_READWRITE = $00000002;
  SQLITE_OPEN_CREATE = $00000004;
  SQLITE_OPEN_FULLMUTEX = $00010000;
  SQLITE_OPEN_PRIVATECACHE = $00040000;
  SQLITE_LIMIT_LENGTH = 0;
  SQLITE_LIMIT_SQL_LENGTH = 1;
  SQLITE_LIMIT_COLUMN = 2;
  SQLITE_LIMIT_VARIABLE_NUMBER = 9;
  MinimumSQLiteVersion = 3024000;
  {$IFDEF WIN64}
  BundledSQLiteSHA256 = '4b59d3cded9dc1608544160f3b4b10ac974c6ac0d6ffc23064e5f4c8dbd05aea';
  {$ELSE}
  BundledSQLiteSHA256 = 'bcdd589d95be8ff0fe38e3e610ed585d8bf6393ad69224e7ef6adbbb9bf913e2';
  {$ENDIF}

type
  TProgressCallback = function(Context: Pointer): Integer; cdecl;
  TSQLiteAPI = record
    Open: function(Name: PAnsiChar; out Database: Pointer; Flags: Integer; VFS: PAnsiChar): Integer; cdecl;
    Close: function(Database: Pointer): Integer; cdecl;
    Exec: function(Database: Pointer; SQL: PAnsiChar; Callback, Arg, Error: Pointer): Integer; cdecl;
    Prepare: function(Database: Pointer; SQL: PAnsiChar; Bytes: Integer; out Statement: Pointer; Tail: Pointer): Integer; cdecl;
    Finalize: function(Statement: Pointer): Integer; cdecl;
    Step: function(Statement: Pointer): Integer; cdecl;
    Reset: function(Statement: Pointer): Integer; cdecl;
    ClearBindings: function(Statement: Pointer): Integer; cdecl;
    BindText: function(Statement: Pointer; Index: Integer; Text: PAnsiChar; Bytes: Integer; DisposeCallback: Pointer): Integer; cdecl;
    BindInt64: function(Statement: Pointer; Index: Integer; Value: Int64): Integer; cdecl;
    BindNull: function(Statement: Pointer; Index: Integer): Integer; cdecl;
    ColumnText: function(Statement: Pointer; Index: Integer): PAnsiChar; cdecl;
    ColumnBytes: function(Statement: Pointer; Index: Integer): Integer; cdecl;
    ColumnInt64: function(Statement: Pointer; Index: Integer): Int64; cdecl;
    ColumnType: function(Statement: Pointer; Index: Integer): Integer; cdecl;
    ColumnCount: function(Statement: Pointer): Integer; cdecl;
    BusyTimeout: function(Database: Pointer; Milliseconds: Integer): Integer; cdecl;
    Progress: procedure(Database: Pointer; Operations: Integer; Callback: TProgressCallback; Context: Pointer); cdecl;
    Limit: function(Database: Pointer; LimitID, Value: Integer): Integer; cdecl;
    Changes: function(Database: Pointer): Integer; cdecl;
    VersionNumber: function: Integer; cdecl;
    VersionText: function: PAnsiChar; cdecl;
    Threadsafe: function: Integer; cdecl;
    BackupInit: function(Destination: Pointer; DestinationName: PAnsiChar;
      Source: Pointer; SourceName: PAnsiChar): Pointer; cdecl;
    BackupStep: function(Backup: Pointer; Pages: Integer): Integer; cdecl;
    BackupFinish: function(Backup: Pointer): Integer; cdecl;
  end;

var
  API: TSQLiteAPI;
  LibraryHandle: HMODULE;
  LoadLock: TCriticalSection;
  LoadAttempted: Boolean;
  LoadDescription: string;
  LoadedPath: string;

constructor ESQLiteError.CreateCode(Code: Integer; const Operation: string);
begin
  FCode := Code;
  // Do not include bound values, SQL text, paths or account information.
  inherited Create(Format('SQLite error %d during %s.', [Code, Operation]));
end;

function LoadCandidate(const Path: string; VerifyBundledHash: Boolean): Boolean;
var Module: HMODULE; Candidate: TSQLiteAPI;
  function MachineMatches:Boolean;
  begin
    Result:=False;
    var Input:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
    try
      if Input.Size<256 then Exit;
      var Magic:Word;Input.ReadBuffer(Magic,SizeOf(Magic));if Magic<>$5A4D then Exit;
      Input.Position:=$3C;var Offset:Cardinal;Input.ReadBuffer(Offset,SizeOf(Offset));
      if (Offset<64) or (Int64(Offset)>Input.Size-6) then Exit;
      Input.Position:=Offset;var Signature:Cardinal;var Machine:Word;
      Input.ReadBuffer(Signature,SizeOf(Signature));Input.ReadBuffer(Machine,SizeOf(Machine));
      {$IFDEF WIN64}
      Result:=(Signature=$00004550) and (Machine=$8664);
      {$ELSE}
      Result:=(Signature=$00004550) and (Machine=$014C);
      {$ENDIF}
    finally Input.Free;end;
  end;
  function Address(const Name: AnsiString): Pointer;
  begin
    Result := GetProcAddress(Module, PAnsiChar(Name));
    if Result = nil then raise ESQLiteUnavailable.CreateCode(SQLITE_MISUSE, 'library API validation');
  end;
begin
  Result := False;
  if not TPath.IsPathRooted(Path) or not TFile.Exists(Path) then Exit;
  try if not MachineMatches then Exit;except Exit;end;
  if VerifyBundledHash then
    try
      if not SameText(THashSHA2.GetHashStringFromFile(Path), BundledSQLiteSHA256) then Exit;
    except Exit; end;
  // Only explicit absolute application/system paths are accepted. Never search PATH.
  Module := LoadLibraryEx(PChar(Path), 0, LOAD_WITH_ALTERED_SEARCH_PATH);
  if Module = 0 then Exit;
  try
   try
    Candidate := Default(TSQLiteAPI);
    @Candidate.Open := Address('sqlite3_open_v2');
    @Candidate.Close := Address('sqlite3_close_v2');
    @Candidate.Exec := Address('sqlite3_exec');
    @Candidate.Prepare := Address('sqlite3_prepare_v2');
    @Candidate.Finalize := Address('sqlite3_finalize');
    @Candidate.Step := Address('sqlite3_step');
    @Candidate.Reset := Address('sqlite3_reset');
    @Candidate.ClearBindings := Address('sqlite3_clear_bindings');
    @Candidate.BindText := Address('sqlite3_bind_text');
    @Candidate.BindInt64 := Address('sqlite3_bind_int64');
    @Candidate.BindNull := Address('sqlite3_bind_null');
    @Candidate.ColumnText := Address('sqlite3_column_text');
    @Candidate.ColumnBytes := Address('sqlite3_column_bytes');
    @Candidate.ColumnInt64 := Address('sqlite3_column_int64');
    @Candidate.ColumnType := Address('sqlite3_column_type');
    @Candidate.ColumnCount := Address('sqlite3_column_count');
    @Candidate.BusyTimeout := Address('sqlite3_busy_timeout');
    @Candidate.Progress := Address('sqlite3_progress_handler');
    @Candidate.Limit := Address('sqlite3_limit');
    @Candidate.Changes := Address('sqlite3_changes');
    @Candidate.VersionNumber := Address('sqlite3_libversion_number');
    @Candidate.VersionText := Address('sqlite3_libversion');
    @Candidate.Threadsafe := Address('sqlite3_threadsafe');
    @Candidate.BackupInit := Address('sqlite3_backup_init');
    @Candidate.BackupStep := Address('sqlite3_backup_step');
    @Candidate.BackupFinish := Address('sqlite3_backup_finish');
    if (Candidate.VersionNumber() < MinimumSQLiteVersion) or (Candidate.Threadsafe() = 0) then Exit;
    API := Candidate;
    LibraryHandle := Module;
    Module := 0;
    LoadDescription := string(UTF8String(API.VersionText()));
    LoadedPath := Path;
    Result := True;
  except
    Result := False;
   end;
  finally if Module <> 0 then FreeLibrary(Module); end;
end;

function SQLiteAvailable(out Description: string): Boolean;
var SystemPath: array[0..MAX_PATH] of Char;
begin
  LoadLock.Enter;
  try
    if not LoadAttempted then
    begin
      LoadAttempted := True;
      LoadDescription := 'A compatible SQLite runtime is unavailable.';
      var Root := ExtractFilePath(ExpandFileName(ParamStr(0)));
      if not LoadCandidate(TPath.Combine(Root, 'runtime\sqlite\sqlite3.dll'), True) and
         not LoadCandidate(TPath.Combine(Root, 'sqlite3.dll'), True) then
      begin
        var Count := GetSystemDirectory(@SystemPath[0], Length(SystemPath));
        if (Count > 0) and (Count < Cardinal(Length(SystemPath))) then
          LoadCandidate(TPath.Combine(string(PChar(@SystemPath[0])), 'winsqlite3.dll'), False);
      end;
    end;
    Result := LibraryHandle <> 0;
    Description := LoadDescription;
  finally LoadLock.Leave; end;
end;

function SQLiteVersion: string;
begin
  if not SQLiteAvailable(Result) then Result := '';
end;

function SQLiteRuntimePath: string;
var Description: string;
begin
  Result := '';
  if SQLiteAvailable(Description) then Result := LoadedPath;
end;

function ProgressCallback(Context: Pointer): Integer; cdecl;
begin
  Result := 0;
  try TSQLiteConnection(Context).CheckCancelled;
  except Result := 1; end;
end;

constructor TSQLiteConnection.Create(const FileName: string;
  const Cancel: TFunc<Boolean>; ReadOnly, ConfigureJournal: Boolean);
var Description: string; Flags: Integer;
begin
  inherited Create;
  FThreadID := GetCurrentThreadID;
  FCancel := Cancel;
  FReadOnly := ReadOnly;
  FFileName := ExpandFileName(FileName);
  FStatements := TList<TSQLiteStatement>.Create;
  if not SQLiteAvailable(Description) then
    raise ESQLiteUnavailable.CreateCode(SQLITE_MISUSE, 'runtime loading');
  if (FileName = '') or not TPath.IsPathRooted(FileName) or (Pos(#0, FileName) > 0) then
    raise ESQLiteError.CreateCode(SQLITE_MISUSE, 'absolute database path validation');
  if not ReadOnly then TDirectory.CreateDirectory(ExtractFileDir(FileName));
  var Name := UTF8String(FileName);
  Flags := SQLITE_OPEN_FULLMUTEX or SQLITE_OPEN_PRIVATECACHE;
  if ReadOnly then Flags := Flags or SQLITE_OPEN_READONLY
  else Flags := Flags or SQLITE_OPEN_READWRITE or SQLITE_OPEN_CREATE;
  CheckResult(API.Open(PAnsiChar(Name), FHandle, Flags, nil), 'database open');
  CheckResult(API.BusyTimeout(FHandle, SQLiteBusyTimeoutMS), 'busy timeout');
  API.Limit(FHandle, SQLITE_LIMIT_LENGTH, 1024 * 1024);
  API.Limit(FHandle, SQLITE_LIMIT_SQL_LENGTH, 256 * 1024);
  API.Limit(FHandle, SQLITE_LIMIT_COLUMN, 256);
  API.Limit(FHandle, SQLITE_LIMIT_VARIABLE_NUMBER, 999);
  API.Progress(FHandle, 2000, ProgressCallback, Self);
  SetTimeLimitMS(15000);
  Exec('PRAGMA foreign_keys=ON; PRAGMA trusted_schema=OFF; PRAGMA cache_size=-2048;' +
    'PRAGMA mmap_size=0; PRAGMA temp_store=FILE; PRAGMA threads=1;');
  if not ReadOnly and ConfigureJournal then ConfigureStorage;
end;

procedure TSQLiteConnection.ConfigureStorage;
begin
  if FReadOnly then raise ESQLiteError.CreateCode(SQLITE_MISUSE, 'read-only storage configuration');
  Exec('PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL;' +
    'PRAGMA wal_autocheckpoint=256; PRAGMA journal_size_limit=4194304;');
  var PageSize := ScalarInt64('PRAGMA page_size');
  if (PageSize < 512) or (PageSize > 65536) then
    raise ESQLiteError.CreateCode(SQLITE_MISUSE, 'database page size validation');
  Exec('PRAGMA max_page_count=' + IntToStr(SQLiteDatabaseBudgetBytes div PageSize));
end;

destructor TSQLiteConnection.Destroy;
begin
  if Assigned(FStatements) then
  begin
    while FStatements.Count > 0 do FStatements.Last.Free;
    FStatements.Free;
  end;
  if FHandle <> nil then
  begin
    API.Progress(FHandle, 0, nil, nil);
    // close_v2 rolls back an unfinished transaction; never commit in a destructor.
    API.Close(FHandle);
    FHandle := nil;
  end;
  inherited;
end;

procedure TSQLiteConnection.CheckOwner;
begin
  if (FHandle = nil) or (GetCurrentThreadID <> FThreadID) then
    raise ESQLiteError.CreateCode(SQLITE_MISUSE, 'connection thread ownership');
end;

procedure TSQLiteConnection.CheckCancelled;
begin
  if ((FDeadline <> 0) and (GetTickCount64 >= FDeadline)) or
     (Assigned(FCancel) and FCancel()) then
    raise ESQLiteCancelled.CreateCode(SQLITE_INTERRUPT, 'cancelled operation');
end;

procedure TSQLiteConnection.SetTimeLimitMS(TimeoutMS: Cardinal);
begin
  CheckOwner;
  if TimeoutMS = 0 then FDeadline := 0
  else
  begin
    if TimeoutMS > 300000 then TimeoutMS := 300000;
    FDeadline := GetTickCount64 + TimeoutMS;
  end;
end;

procedure TSQLiteConnection.CheckResult(Code: Integer; const Operation: string);
begin
  if Code = SQLITE_OK then Exit;
  if (Code and $FF) = SQLITE_INTERRUPT then
    raise ESQLiteCancelled.CreateCode(Code, Operation);
  raise ESQLiteError.CreateCode(Code, Operation);
end;

procedure TSQLiteConnection.Exec(const SQL: string);
begin
  CheckOwner;
  CheckCancelled;
  var Text := UTF8String(SQL);
  CheckResult(API.Exec(FHandle, PAnsiChar(Text), nil, nil, nil), 'statement execution');
end;

function TSQLiteConnection.Prepare(const SQL: string): TSQLiteStatement;
begin
  CheckOwner;
  CheckCancelled;
  Result := TSQLiteStatement.Create(Self, SQL);
end;

function TSQLiteConnection.ScalarInt64(const SQL: string): Int64;
begin
  var Statement := Prepare(SQL);
  try
    Result := 0;
    if Statement.Step then Result := Statement.ColumnInt64(0);
  finally Statement.Free; end;
end;

function TSQLiteConnection.ScalarText(const SQL: string): string;
begin
  var Statement := Prepare(SQL);
  try
    Result := '';
    if Statement.Step then Result := Statement.ColumnText(0);
  finally Statement.Free; end;
end;

procedure TSQLiteConnection.BeginRead;
begin
  if FInTransaction then raise ESQLiteError.CreateCode(SQLITE_MISUSE, 'read transaction start');
  Exec('BEGIN');
  FInTransaction := True;
end;

procedure TSQLiteConnection.BeginWrite;
begin
  if FInTransaction or FReadOnly then
    raise ESQLiteError.CreateCode(SQLITE_MISUSE, 'transaction start');
  Exec('BEGIN IMMEDIATE');
  FInTransaction := True;
end;

procedure TSQLiteConnection.Commit;
begin
  if not FInTransaction then raise ESQLiteError.CreateCode(SQLITE_MISUSE, 'transaction commit');
  Exec('COMMIT');
  FInTransaction := False;
end;

procedure TSQLiteConnection.Rollback;
begin
  CheckOwner;
  if not FInTransaction then Exit;
  // Cancellation must never prevent rollback of the transaction that was cancelled.
  API.Progress(FHandle, 0, nil, nil);
  try
    var SQL: UTF8String := 'ROLLBACK';
    var Code := API.Exec(FHandle, PAnsiChar(SQL), nil, nil, nil);
    FInTransaction := False;
    // SQLITE_INTERRUPT may already have rolled the transaction back.
    if (Code <> SQLITE_OK) and (Code <> 1) then CheckResult(Code, 'transaction rollback');
  finally API.Progress(FHandle, 2000, ProgressCallback, Self); end;
end;

procedure TSQLiteConnection.Checkpoint;
begin
  if not FInTransaction and not FReadOnly then Exec('PRAGMA wal_checkpoint(PASSIVE)');
end;

procedure TSQLiteConnection.BackupTo(const AbsoluteFileName: string; const Cancel: TFunc<Boolean>);
var Destination, Backup: Pointer; Completed: Boolean; SQL, Name: UTF8String;
begin
  CheckOwner;
  if FInTransaction or not TPath.IsPathRooted(AbsoluteFileName) or
     (Pos(#0, AbsoluteFileName) > 0) or
     SameText(ExpandFileName(AbsoluteFileName), FFileName) or TFile.Exists(AbsoluteFileName) then
    raise ESQLiteError.CreateCode(SQLITE_MISUSE, 'backup destination validation');
  TDirectory.CreateDirectory(ExtractFileDir(AbsoluteFileName));
  Destination := nil; Backup := nil; Completed := False;
  SetTimeLimitMS(300000);
  try
    Name := UTF8String(AbsoluteFileName);
    CheckResult(API.Open(PAnsiChar(Name), Destination,
      SQLITE_OPEN_READWRITE or SQLITE_OPEN_CREATE or SQLITE_OPEN_FULLMUTEX or SQLITE_OPEN_PRIVATECACHE, nil), 'backup destination open');
    CheckResult(API.BusyTimeout(Destination, 200), 'backup timeout');
    API.Progress(Destination, 2000, ProgressCallback, Self);
    SQL := 'PRAGMA cache_size=-2048; PRAGMA synchronous=FULL; PRAGMA journal_mode=DELETE;';
    CheckResult(API.Exec(Destination, PAnsiChar(SQL), nil, nil, nil), 'backup destination settings');
    Backup := API.BackupInit(Destination, 'main', FHandle, 'main');
    if Backup = nil then raise ESQLiteError.CreateCode(1, 'backup initialization');
    var BusyAttempts := 0;
    while True do
    begin
      CheckCancelled;
      if Assigned(Cancel) and Cancel() then raise ESQLiteCancelled.CreateCode(SQLITE_INTERRUPT, 'backup cancellation');
      var Code := API.BackupStep(Backup, 128);
      if Code = SQLITE_DONE then Break;
      if (Code = 5) or (Code = 6) then
      begin
        Inc(BusyAttempts);
        if BusyAttempts > 4 then CheckResult(Code, 'backup source contention');
        // Worker-only API; bounded retry never waits indefinitely on another writer.
        Sleep(25);
      end
      else begin BusyAttempts := 0; CheckResult(Code, 'backup page copy'); end;
    end;
    var FinishCode := API.BackupFinish(Backup); Backup := nil;
    CheckResult(FinishCode, 'backup completion');
    // Produce one closed, self-contained file, even when the source uses WAL.
    SQL := 'PRAGMA journal_mode=DELETE;';
    CheckResult(API.Exec(Destination, PAnsiChar(SQL), nil, nil, nil), 'backup journal closure');
    CheckResult(API.Close(Destination), 'backup close'); Destination := nil;
    Completed := True;
  finally
    if Backup <> nil then API.BackupFinish(Backup);
    if Destination <> nil then API.Close(Destination);
    SetTimeLimitMS(15000);
    if not Completed then
      try
        if TFile.Exists(AbsoluteFileName) then TFile.Delete(AbsoluteFileName);
        if TFile.Exists(AbsoluteFileName + '-wal') then TFile.Delete(AbsoluteFileName + '-wal');
        if TFile.Exists(AbsoluteFileName + '-shm') then TFile.Delete(AbsoluteFileName + '-shm');
        if TFile.Exists(AbsoluteFileName + '-journal') then TFile.Delete(AbsoluteFileName + '-journal');
      except end;
  end;
end;

function TSQLiteConnection.Changes: Integer;
begin
  CheckOwner;
  Result := API.Changes(FHandle);
end;

constructor TSQLiteStatement.Create(Database: TSQLiteConnection; const SQL: string);
begin
  inherited Create;
  FDatabase := Database;
  FDatabase.CheckOwner;
  var Text := UTF8String(SQL);
  FDatabase.CheckResult(API.Prepare(FDatabase.FHandle, PAnsiChar(Text), Length(Text), FHandle, nil), 'statement preparation');
  if FHandle = nil then raise ESQLiteError.CreateCode(SQLITE_MISUSE, 'empty prepared statement');
  FDatabase.FStatements.Add(Self);
end;

destructor TSQLiteStatement.Destroy;
begin
  if FHandle <> nil then API.Finalize(FHandle);
  if FDatabase <> nil then FDatabase.FStatements.Remove(Self);
  inherited;
end;

procedure TSQLiteStatement.BindText(Index: Integer; const Value: string);
begin
  FDatabase.CheckOwner;
  var Text := UTF8String(Value);
  var Bytes := Length(Text);
  // A nil pointer is SQL NULL, including for a zero byte count. Preserve empty TEXT.
  if Bytes = 0 then Text := #0;
  // SQLITE_TRANSIENT copies the bytes before the Delphi UTF8String is released.
  FDatabase.CheckResult(API.BindText(FHandle, Index, PAnsiChar(Text), Bytes, Pointer(NativeInt(-1))), 'text binding');
end;

procedure TSQLiteStatement.BindInt64(Index: Integer; Value: Int64);
begin
  FDatabase.CheckOwner;
  FDatabase.CheckResult(API.BindInt64(FHandle, Index, Value), 'integer binding');
end;

procedure TSQLiteStatement.BindNull(Index: Integer);
begin
  FDatabase.CheckOwner;
  FDatabase.CheckResult(API.BindNull(FHandle, Index), 'null binding');
end;

function TSQLiteStatement.Step: Boolean;
begin
  FDatabase.CheckOwner;
  FDatabase.CheckCancelled;
  var Code := API.Step(FHandle);
  FHasRow := Code = SQLITE_ROW;
  if (Code <> SQLITE_ROW) and (Code <> SQLITE_DONE) then
    FDatabase.CheckResult(Code, 'query step');
  Result := FHasRow;
end;

procedure TSQLiteStatement.Execute;
begin
  if Step then raise ESQLiteError.CreateCode(SQLITE_MISUSE, 'non-query result');
end;

procedure TSQLiteStatement.Reset;
begin
  FDatabase.CheckOwner;
  API.Reset(FHandle); // The prior step error was already reported at its source.
  FDatabase.CheckResult(API.ClearBindings(FHandle), 'binding reset');
  FHasRow := False;
end;

procedure TSQLiteStatement.CheckColumn(Index: Integer);
begin
  FDatabase.CheckOwner;
  if not FHasRow or (Index < 0) or (Index >= API.ColumnCount(FHandle)) then
    raise ESQLiteError.CreateCode(SQLITE_MISUSE, 'column access');
end;

function TSQLiteStatement.ColumnText(Index: Integer): string;
begin
  CheckColumn(Index);
  var Text := API.ColumnText(FHandle, Index);
  var Bytes := API.ColumnBytes(FHandle, Index);
  var Encoded: UTF8String;
  if (Text = nil) or (Bytes = 0) then Exit('');
  SetString(Encoded, Text, Bytes);
  Result := string(Encoded);
end;

function TSQLiteStatement.ColumnInt64(Index: Integer): Int64;
begin
  CheckColumn(Index);
  Result := API.ColumnInt64(FHandle, Index);
end;

function TSQLiteStatement.ColumnIsNull(Index: Integer): Boolean;
begin
  CheckColumn(Index);
  Result := API.ColumnType(FHandle, Index) = SQLITE_NULL;
end;

initialization
  LoadLock := TCriticalSection.Create;
finalization
  // Keep the module mapped until process exit: other units may still own workers.
  // The tiny process-lifetime lock follows the same lifetime as the loaded API.
end.
