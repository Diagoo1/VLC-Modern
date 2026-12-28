unit IPTVUserStateQueue;

interface

uses System.SysUtils;

type
  TIPTVUserStateQueueStatus = record
    Pending: Integer;
    Writing: Boolean;
    Closing, DurableJournal: Boolean;
    LastError: string;
  end;

// Acceptance does not mean durable storage; inspect Status/Flush at shutdown.
// All updates for a profile/item are serialized and coalesced by submission order.
function QueueIPTVProgress(const ProfileID, ItemKey: string; PositionMS, DurationMS: Int64;
  Completed: Boolean = False): Boolean;
function QueueIPTVFavorite(const ProfileID, ItemKey: string; Value: Boolean): Boolean;
function QueueIPTVWatched(const ProfileID, ItemKey: string; Value: Boolean): Boolean;
function QueueIPTVWatchlist(const ProfileID, ItemKey: string; Value: Boolean): Boolean;
function IPTVUserStateStatus: TIPTVUserStateQueueStatus;
function FlushIPTVUserState(TimeoutMS: Cardinal = 1500): Boolean;
// Call after the last playback submission and before scheduler shutdown. This
// freezes acceptance and returns true only for SQL or a durable DPAPI journal.
function CloseIPTVUserState(TimeoutMS: Cardinal = 1500): Boolean;
// Call after the single-instance/restore lease, before forms and new state writes.
// A false result keeps the original recovery file; startup must stop visibly.
function ReplayIPTVUserStateJournal(const Cancel: TFunc<Boolean> = nil): Boolean;
function IPTVUserStateJournalPath: string;
function ValidateIPTVUserStateJournalFile(const Path: string): Boolean;
// The application must acquire this after its restore/session lease, before
// recovery or any database-writing UI. A second writer must refuse startup.
function AcquireIPTVStateWriterLease: Boolean;
// Release only after every worker/consumer has stopped; also closed at exit.
procedure ReleaseIPTVStateWriterLease;

implementation

uses Winapi.Windows, System.Classes, System.SyncObjs, System.Generics.Collections,
  System.JSON, System.IOUtils, IPTVLibraryDB, IPTVSQLite, IPTVTaskScheduler, PlaylistSource, IPTVSecrets;

const MaximumPendingIdentities = 128;
  MaximumJournalBytes = 256 * 1024;

type
  TPendingState = record
    Delta: TLibraryStateDelta;
    FirstSequence: UInt64;
    FavoriteSequence, WatchlistSequence, WatchedSequence, ProgressSequence: UInt64;
  end;

var
  StateLock: TCriticalSection;
  JournalLock: TCriticalSection;
  IdleEvent: TEvent;
  Pending: TDictionary<string, TPendingState>;
  Running: Boolean;
  Closing, Recovering, RecoveryComplete, JournalDurable: Boolean;
  Sequence, RunnerGeneration: UInt64;
  LastError: string;
  WriterLease: THandle = INVALID_HANDLE_VALUE;

procedure StartLocked; forward;

function IPTVUserStateJournalPath: string;
begin
  Result := LibraryDatabasePath + '.pending-state';
end;

function AcquireIPTVStateWriterLease: Boolean;
begin
  Result := False;
  JournalLock.Enter;
  try
    StateLock.Enter;
    try
      if WriterLease <> INVALID_HANDLE_VALUE then Exit(True);
      try
        var Path := LibraryDatabasePath + '.state-writer.lock';
        TDirectory.CreateDirectory(ExtractFileDir(Path));
        WriterLease := CreateFile(PChar(Path), GENERIC_READ or GENERIC_WRITE, 0,
          nil, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, 0);
        if WriterLease = INVALID_HANDLE_VALUE then
        begin
          var Code := GetLastError;
          if (Code = ERROR_SHARING_VIOLATION) or (Code = ERROR_LOCK_VIOLATION) then
            LastError := 'Another player is using this IPTV library. Close that player before opening this instance.'
          else LastError := 'The IPTV library data directory is not writable. Saved data was not changed.';
          Exit;
        end;
        LastError := ''; Result := True;
      except LastError := 'The IPTV library writer lease could not be acquired. Saved data was not changed.'; end;
    finally StateLock.Leave; end;
  finally JournalLock.Leave; end;
end;

procedure ReleaseIPTVStateWriterLease;
begin
  JournalLock.Enter;
  try
    StateLock.Enter;
    try
      if WriterLease <> INVALID_HANDLE_VALUE then CloseHandle(WriterLease);
      WriterLease := INVALID_HANDLE_VALUE;
    finally StateLock.Leave; end;
  finally JournalLock.Leave; end;
end;

function IsProfile(const Value: string): Boolean;
begin
  if Value = 'default' then Exit(True);
  Result := False;
  if Length(Value) <> 32 then Exit;
  for var C in Value do if not CharInSet(C, ['0'..'9', 'a'..'f']) then Exit;
  Result := True;
end;

function HasDirtyFields(const Row: TPendingState): Boolean;
begin
  Result := (Row.FavoriteSequence <> 0) or (Row.WatchlistSequence <> 0) or
    (Row.WatchedSequence <> 0) or (Row.ProgressSequence <> 0);
end;

function ReadNext(const Failed: TDictionary<string, Boolean>; out Key: string; out Row: TPendingState): Boolean;
begin
  Result := False; Key := ''; Row := Default(TPendingState);
  StateLock.Enter;
  try
    if Pending = nil then Exit;
    for var Pair in Pending do
      if not Failed.ContainsKey(Pair.Key) and
         (not Result or (Pair.Value.FirstSequence < Row.FirstSequence)) then
      begin Key := Pair.Key; Row := Pair.Value; Result := True; end;
  finally StateLock.Leave; end;
end;

procedure MarkSaved(const Key: string; const Saved: TPendingState);
begin
  StateLock.Enter;
  try
    var Current: TPendingState;
    if not Pending.TryGetValue(Key, Current) then Exit;
    // A UI submission arriving during COMMIT remains dirty for the next pass.
    if Current.FavoriteSequence = Saved.FavoriteSequence then Current.FavoriteSequence := 0;
    if Current.WatchlistSequence = Saved.WatchlistSequence then Current.WatchlistSequence := 0;
    if Current.WatchedSequence = Saved.WatchedSequence then Current.WatchedSequence := 0;
    if Current.ProgressSequence = Saved.ProgressSequence then Current.ProgressSequence := 0;
    if not HasDirtyFields(Current) then Pending.Remove(Key)
    else
    begin
      Current.FirstSequence := Sequence;
      Pending.AddOrSetValue(Key, Current);
    end;
    if Pending.Count = 0 then LastError := '';
  finally StateLock.Leave; end;
end;

procedure RunQueue(const Cancel: IIPTVCancelToken; Generation: UInt64);
begin
  var Failed := TDictionary<string, Boolean>.Create;
  try
    var Key: string; var Row: TPendingState;
    while not Cancel.Cancelled and ReadNext(Failed, Key, Row) do
    begin
      Row.Delta.HasFavorite := Row.FavoriteSequence <> 0;
      Row.Delta.HasWatchlist := Row.WatchlistSequence <> 0;
      Row.Delta.HasWatched := Row.WatchedSequence <> 0;
      Row.Delta.HasProgress := Row.ProgressSequence <> 0;
      Row.Delta.ProgressWins := Row.ProgressSequence > Row.WatchedSequence;
      var Saved := False; var ErrorText := '';
      for var Attempt := 0 to 2 do
      begin
        if Cancel.Cancelled then Break;
        try
          var Database := TLibraryDatabase.Create(
            function: Boolean begin Result := Cancel.Cancelled; end);
          try
            Database.Connection.SetTimeLimitMS(1500);
            Database.ApplyState(Row.Delta);
            Saved := True;
          finally Database.Free; end;
        except
          on E: ESQLiteError do ErrorText := E.Message;
          on E: Exception do ErrorText := 'A library state update could not be saved.';
        end;
        if Saved then Break;
        if (Attempt < 2) and Cancel.WaitCancelled(25 shl Attempt) then Break;
      end;
      if Saved then MarkSaved(Key, Row)
      else
      begin
        // Keep the newest value for a future submission/Flush. One bad identity
        // does not block other profiles or spin an unbounded retry loop.
        Failed.AddOrSetValue(Key, True);
        StateLock.Enter;
        try LastError := ErrorText; finally StateLock.Leave; end;
      end;
    end;
  finally
    StateLock.Enter;
    try
      if RunnerGeneration = Generation then
      begin
        Running := False;
        var More := False;
        if Pending <> nil then
          for var Pair in Pending do
            if not Failed.ContainsKey(Pair.Key) then begin More := True; Break; end;
        if More and not Cancel.Cancelled then StartLocked
        else IdleEvent.SetEvent;
      end;
    finally StateLock.Leave; Failed.Free; end;
  end;
end;

procedure StartLocked;
begin
  if Running or (Pending = nil) or (Pending.Count = 0) then Exit;
  Running := True; IdleEvent.ResetEvent;
  Inc(RunnerGeneration);
  var Generation := RunnerGeneration;
  // A new unique key avoids the scheduler's in-flight-key deduplication window
  // between this worker becoming idle and the scheduler removing its old task.
  var Token := ScheduleIPTVTask('library-user-state-' + UIntToStr(Generation), tpPlayback,
    procedure(const Cancel: IIPTVCancelToken)
    begin RunQueue(Cancel, Generation); end);
  if Token = nil then
  begin
    Running := False; LastError := 'The library state queue could not be scheduled.';
    IdleEvent.SetEvent;
  end;
end;

function Submit(const ProfileID, ItemKey: string; Operation: Integer;
  PositionMS, DurationMS: Int64; Value: Boolean): Boolean;
begin
  Result := False;
  if not IsProfile(ProfileID) or not ValidLibraryKey(ItemKey) or
     ((Operation = 0) and ((PositionMS < 0) or (DurationMS < 0) or
       (PositionMS > Int64(365) * 24 * 3600000) or (DurationMS > Int64(365) * 24 * 3600000))) then Exit;
  StateLock.Enter;
  try
    if WriterLease = INVALID_HANDLE_VALUE then
    begin LastError := 'The IPTV library state writer lease is not held.'; Exit; end;
    if Closing or Recovering then
    begin LastError := 'Library state is closing or awaiting recovery.'; Exit; end;
    if not RecoveryComplete then
    begin
      // Existing callers that do not need recovery stay lazy: this is one file
      // existence check, never a synchronous UI database open.
      if TFile.Exists(IPTVUserStateJournalPath) then
      begin LastError := 'Pending library state must be recovered before new changes.'; Exit; end;
      RecoveryComplete := True;
    end;
    if Pending = nil then Pending := TDictionary<string, TPendingState>.Create;
    var Key := ProfileID + #0 + ItemKey;
    var Row: TPendingState;
    if not Pending.TryGetValue(Key, Row) then
    begin
      if Pending.Count >= MaximumPendingIdentities then
      begin LastError := 'The library state queue reached its bounded capacity.'; Exit; end;
      Row := Default(TPendingState); Row.Delta.ProfileID := ProfileID; Row.Delta.ItemKey := ItemKey;
    end;
    if Sequence >= UInt64(High(Int64)) then
    begin LastError := 'The state submission sequence is exhausted.'; Exit; end;
    Inc(Sequence);
    if Row.FirstSequence = 0 then Row.FirstSequence := Sequence;
    case Operation of
      0: begin Row.ProgressSequence := Sequence; Row.Delta.PositionMS := PositionMS;
        Row.Delta.DurationMS := DurationMS; Row.Delta.Completed := Value; end;
      1: begin Row.FavoriteSequence := Sequence; Row.Delta.Favorite := Value; end;
      2: begin Row.WatchedSequence := Sequence; Row.Delta.Watched := Value; end;
      3: begin Row.WatchlistSequence := Sequence; Row.Delta.Watchlist := Value; end;
    end;
    Pending.AddOrSetValue(Key, Row);
    StartLocked;
    // A full worker queue retains this accepted update; Flush/new submission can
    // reschedule it. Status explicitly reports scheduling/persistence failures.
    Result := True;
  finally StateLock.Leave; end;
end;

function QueueIPTVProgress(const ProfileID, ItemKey: string; PositionMS, DurationMS: Int64; Completed: Boolean): Boolean;
begin Result := Submit(ProfileID, ItemKey, 0, PositionMS, DurationMS, Completed); end;
function QueueIPTVFavorite(const ProfileID, ItemKey: string; Value: Boolean): Boolean;
begin Result := Submit(ProfileID, ItemKey, 1, 0, 0, Value); end;
function QueueIPTVWatched(const ProfileID, ItemKey: string; Value: Boolean): Boolean;
begin Result := Submit(ProfileID, ItemKey, 2, 0, 0, Value); end;
function QueueIPTVWatchlist(const ProfileID, ItemKey: string; Value: Boolean): Boolean;
begin Result := Submit(ProfileID, ItemKey, 3, 0, 0, Value); end;

function IPTVUserStateStatus: TIPTVUserStateQueueStatus;
begin
  Result := Default(TIPTVUserStateQueueStatus);
  StateLock.Enter;
  try
    if Pending <> nil then Result.Pending := Pending.Count;
    Result.Writing := Running; Result.LastError := LastError;
    Result.Closing := Closing; Result.DurableJournal := JournalDurable;
  finally StateLock.Leave; end;
end;

function FlushIPTVUserState(TimeoutMS: Cardinal): Boolean;
begin
  StateLock.Enter;
  try
    if (Pending = nil) or (Pending.Count = 0) then Exit(True);
    StartLocked;
  finally StateLock.Leave; end;
  if TimeoutMS > 5000 then TimeoutMS := 5000;
  IdleEvent.WaitFor(TimeoutMS);
  StateLock.Enter;
  try Result := (Pending = nil) or (Pending.Count = 0);
  finally StateLock.Leave; end;
end;

procedure WriteJournal(const Rows: TArray<TPendingState>);
begin
  var Root := TJSONObject.Create;
  var Plain, Encrypted: TBytes;
  try
    Root.AddPair('format', 'iptv-state-pending-v1');
    Root.AddPair('receipt', TGUID.NewGuid.ToString.Replace('{', '').Replace('}', '').Replace('-', '').ToLowerInvariant);
    var Items := TJSONArray.Create; Root.AddPair('items', Items);
    for var Row in Rows do
    begin
      var Item := TJSONObject.Create; Items.AddElement(Item);
      Item.AddPair('profile', Row.Delta.ProfileID); Item.AddPair('item', Row.Delta.ItemKey);
      Item.AddPair('first', TJSONNumber.Create(Int64(Row.FirstSequence)));
      Item.AddPair('favorite_sequence', TJSONNumber.Create(Int64(Row.FavoriteSequence)));
      Item.AddPair('watchlist_sequence', TJSONNumber.Create(Int64(Row.WatchlistSequence)));
      Item.AddPair('watched_sequence', TJSONNumber.Create(Int64(Row.WatchedSequence)));
      Item.AddPair('progress_sequence', TJSONNumber.Create(Int64(Row.ProgressSequence)));
      Item.AddPair('favorite', TJSONNumber.Create(Ord(Row.Delta.Favorite)));
      Item.AddPair('watchlist', TJSONNumber.Create(Ord(Row.Delta.Watchlist)));
      Item.AddPair('watched', TJSONNumber.Create(Ord(Row.Delta.Watched)));
      Item.AddPair('completed', TJSONNumber.Create(Ord(Row.Delta.Completed)));
      Item.AddPair('position', TJSONNumber.Create(Row.Delta.PositionMS));
      Item.AddPair('duration', TJSONNumber.Create(Row.Delta.DurationMS));
    end;
    Plain := TEncoding.UTF8.GetBytes(Root.ToJSON);
    if (Length(Rows) = 0) or (Length(Rows) > MaximumPendingIdentities) or
       (Length(Plain) > MaximumJournalBytes div 2) then
      raise EConvertError.Create('Pending state exceeds recovery bounds');
    Encrypted := ProtectIPTVData(Plain, True, MaximumJournalBytes);
    if (Length(Encrypted) = 0) or (Length(Encrypted) > MaximumJournalBytes) then
      raise EConvertError.Create('Pending state could not be protected');
    var Path := IPTVUserStateJournalPath;
    TDirectory.CreateDirectory(ExtractFileDir(Path));
    var Temp := Path + '.' + TGUID.NewGuid.ToString + '.tmp';
    try
      var FileStream := TFileStream.Create(Temp, fmCreate or fmShareExclusive);
      try
        FileStream.WriteBuffer(Encrypted[0], Length(Encrypted));
        if not FlushFileBuffers(FileStream.Handle) then RaiseLastOSError;
      finally FileStream.Free; end;
      if not MoveFileEx(PChar(Temp), PChar(Path), MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then
        RaiseLastOSError;
    finally
      if TFile.Exists(Temp) then System.SysUtils.DeleteFile(Temp);
    end;
  finally
    if Length(Plain) <> 0 then FillChar(Plain[0], Length(Plain), 0);
    Root.Free;
  end;
end;

function ReadJournalNumber(Row: TJSONObject; const Name: string; Maximum: Int64): Int64;
begin
  var Value := Row.GetValue(Name);
  if not (Value is TJSONNumber) or not TryStrToInt64(Value.Value, Result) or
     (Result < 0) or (Result > Maximum) then
    raise EConvertError.Create('Invalid pending state number');
end;

function ReadJournal(const Path: string; out Receipt: string): TArray<TLibraryStateDelta>;
begin
  Result := nil; Receipt := '';
  var FileStream := TFileStream.Create(Path, fmOpenRead or fmShareDenyWrite);
  var Encrypted, Plain: TBytes;
  try
    if (FileStream.Size <= 0) or (FileStream.Size > MaximumJournalBytes) then
      raise EConvertError.Create('Invalid pending state size');
    SetLength(Encrypted, FileStream.Size); FileStream.ReadBuffer(Encrypted[0], Length(Encrypted));
  finally FileStream.Free; end;
  Plain := ProtectIPTVData(Encrypted, False, MaximumJournalBytes);
  var Root: TJSONValue := nil;
  var Seen := TDictionary<string, Boolean>.Create;
  try
    if (Length(Plain) = 0) or (Length(Plain) > MaximumJournalBytes div 2) then
      raise EConvertError.Create('Pending state cannot be decrypted');
    Root := TJSONObject.ParseJSONValue(TEncoding.UTF8.GetString(Plain));
    if not (Root is TJSONObject) or
       (Root.GetValue<string>('format', '') <> 'iptv-state-pending-v1') then
      raise EConvertError.Create('Invalid pending state format');
    Receipt := Root.GetValue<string>('receipt', '');
    if (Length(Receipt) <> 32) or not IsProfile(Receipt) then
      raise EConvertError.Create('Invalid pending state receipt');
    var Items := Root.FindValue('items');
    if not (Items is TJSONArray) or (TJSONArray(Items).Count = 0) or
       (TJSONArray(Items).Count > MaximumPendingIdentities) then
      raise EConvertError.Create('Pending state row limit');
    SetLength(Result, TJSONArray(Items).Count);
    for var I := 0 to High(Result) do
    begin
      if not (TJSONArray(Items).Items[I] is TJSONObject) then
        raise EConvertError.Create('Invalid pending state row');
      var Row := TJSONObject(TJSONArray(Items).Items[I]);
      var Delta := Default(TLibraryStateDelta);
      Delta.ProfileID := Row.GetValue<string>('profile', '');
      Delta.ItemKey := Row.GetValue<string>('item', '');
      if not IsProfile(Delta.ProfileID) or not ValidLibraryKey(Delta.ItemKey) then
        raise EConvertError.Create('Invalid pending state identity');
      var Key := Delta.ProfileID + #0 + Delta.ItemKey;
      if Seen.ContainsKey(Key) then raise EConvertError.Create('Duplicate pending state identity');
      Seen.Add(Key, True);
      if ReadJournalNumber(Row, 'first', High(Int64)) = 0 then
        raise EConvertError.Create('Invalid pending state order');
      var FavoriteSequence := ReadJournalNumber(Row, 'favorite_sequence', High(Int64));
      var WatchlistSequence := ReadJournalNumber(Row, 'watchlist_sequence', High(Int64));
      var WatchedSequence := ReadJournalNumber(Row, 'watched_sequence', High(Int64));
      var ProgressSequence := ReadJournalNumber(Row, 'progress_sequence', High(Int64));
      Delta.HasFavorite := FavoriteSequence <> 0; Delta.HasWatchlist := WatchlistSequence <> 0;
      Delta.HasWatched := WatchedSequence <> 0; Delta.HasProgress := ProgressSequence <> 0;
      if not (Delta.HasFavorite or Delta.HasWatchlist or Delta.HasWatched or Delta.HasProgress) then
        raise EConvertError.Create('Empty pending state change');
      Delta.ProgressWins := ProgressSequence > WatchedSequence;
      Delta.Favorite := ReadJournalNumber(Row, 'favorite', 1) <> 0;
      Delta.Watchlist := ReadJournalNumber(Row, 'watchlist', 1) <> 0;
      Delta.Watched := ReadJournalNumber(Row, 'watched', 1) <> 0;
      Delta.Completed := ReadJournalNumber(Row, 'completed', 1) <> 0;
      Delta.PositionMS := ReadJournalNumber(Row, 'position', Int64(365) * 24 * 3600000);
      Delta.DurationMS := ReadJournalNumber(Row, 'duration', Int64(365) * 24 * 3600000);
      Result[I] := Delta;
    end;
  finally
    Seen.Free; Root.Free;
    if Length(Plain) <> 0 then FillChar(Plain[0], Length(Plain), 0);
  end;
end;

function ValidateIPTVUserStateJournalFile(const Path: string): Boolean;
begin
  Result := False;
  try
    var Receipt: string;
    var Rows := ReadJournal(Path, Receipt);
    Result := Length(Rows) > 0;
  except Result := False; end;
end;

function ReplayIPTVUserStateJournal(const Cancel: TFunc<Boolean>): Boolean;
begin
  Result := False;
  JournalLock.Enter;
  try
    StateLock.Enter;
    try
      if WriterLease = INVALID_HANDLE_VALUE then
      begin LastError := 'The IPTV library state writer lease is not held.'; Exit; end;
      if Closing or Running or ((Pending <> nil) and (Pending.Count <> 0)) then
      begin LastError := 'State recovery must run before new library work.'; Exit; end;
      Recovering := True; RecoveryComplete := False;
    finally StateLock.Leave; end;
    try
      if TFile.Exists(IPTVUserStateJournalPath) and not SetAsideLockedFile(IPTVUserStateJournalPath) then
      begin
        if Assigned(Cancel) and Cancel() then raise EAbort.Create('State recovery cancelled');
        var Receipt: string;
        var Rows := ReadJournal(IPTVUserStateJournalPath, Receipt);
        var Database := TLibraryDatabase.Create(Cancel);
        try
          Database.Connection.SetTimeLimitMS(15000);
          Database.ApplyStateBatch(Rows, Receipt);
        finally Database.Free; end;
        // Deletion is best-effort only after the atomic receipt commits. If an
        // antivirus lock delays it, the next startup safely recognizes receipt.
        System.SysUtils.DeleteFile(IPTVUserStateJournalPath);
      end;
      StateLock.Enter;
      try RecoveryComplete := True; LastError := ''; Result := True;
      finally StateLock.Leave; end;
    except
      StateLock.Enter;
      try LastError := 'Pending library changes could not be recovered. The recovery file has been kept.';
      finally StateLock.Leave; end;
    end;
    StateLock.Enter;
    try Recovering := False; finally StateLock.Leave; end;
  finally JournalLock.Leave; end;
end;

function CloseIPTVUserState(TimeoutMS: Cardinal): Boolean;
begin
  Result := False;
  JournalLock.Enter;
  try
    StateLock.Enter;
    try
      if WriterLease = INVALID_HANDLE_VALUE then
      begin LastError := 'The IPTV library state writer lease is not held.'; Exit; end;
      if Recovering or (not RecoveryComplete and TFile.Exists(IPTVUserStateJournalPath)) then
      begin LastError := 'Pending state recovery has not completed.'; Exit; end;
      Closing := True;
    finally StateLock.Leave; end;
    if FlushIPTVUserState(TimeoutMS) then Exit(True);
    var Rows: TArray<TPendingState>;
    StateLock.Enter;
    try
      if (Pending = nil) or (Pending.Count = 0) then Exit(True);
      Rows := Pending.Values.ToArray;
    finally StateLock.Leave; end;
    try
      // Closing prevents all newer accepted submissions. A concurrent writer
      // may finish an equal/older generation, which is safe to replay later.
      WriteJournal(Rows);
      StateLock.Enter;
      try JournalDurable := True; LastError := ''; Result := True;
      finally StateLock.Leave; end;
    except
      StateLock.Enter;
      try LastError := 'Pending library changes could not be saved to SQLite or the encrypted recovery journal.';
      finally StateLock.Leave; end;
    end;
  finally JournalLock.Leave; end;
end;

initialization
  // No worker, DLL, file or database from unit initialization. The application
  // explicitly acquires its tiny process lease before recovery/forms.
  StateLock := TCriticalSection.Create;
  JournalLock := TCriticalSection.Create;
  IdleEvent := TEvent.Create(nil, True, True, '');
finalization
  // The DPR joins consumers before finalization. The OS also releases this
  // process-owned handle after abnormal termination; it is never a stale PID.
  ReleaseIPTVStateWriterLease;
  // Root closes before scheduler shutdown. Keep tiny process-lifetime state
  // valid if an OS-level operation outlives that bounded application shutdown.
end.
