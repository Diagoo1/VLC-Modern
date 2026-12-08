unit IPTVSourceCollection;

interface

uses System.SysUtils;

// The v1 portable format contains scoped favorites and resume positions only.
// Full library backup is the separate path for watched/watchlist/track metadata.
function ExportIndexedSourceCollection(const Scope, Profile, Kind, Path: string;
  const Cancel: TFunc<Boolean> = nil): Boolean;
function ImportIndexedSourceCollection(const Scope, Profile, Path: string;
  ApplyPositions: Boolean; const Cancel: TFunc<Boolean> = nil): Boolean;

implementation

uses Winapi.Windows, System.Classes, System.IOUtils, System.DateUtils,
  System.Generics.Collections, IPTVSQLite, IPTVLibraryDB, IPTVSourceArchive;

const
  CollectionMaxBytes = 8 * 1024 * 1024;
  CollectionMaxRows = 50000;
  CollectionPageSize = 256;
  CollectionMaximumTimeMS = Int64(365) * 24 * 3600000;
  // CROSS JOIN fixes the small profile-state set as the outer loop. It avoids
  // scanning all provider titles just to export a handful of favorites.
  CollectionReadSQL =
    'SELECT u.item_key,u.favorite,u.position_ms,u.duration_ms,u.last_played ' +
    'FROM user_state u CROSS JOIN items i ON i.item_key=u.item_key ' +
    'WHERE u.profile_id=?1 AND i.source_key=?2 AND u.item_key>?3 ' +
    'AND (u.favorite<>0 OR u.position_ms>0 OR u.duration_ms>0 OR u.last_played>0) ' +
    'ORDER BY u.item_key LIMIT ?4';
  CollectionFavoriteSQL =
    'INSERT INTO user_state(profile_id,item_key,favorite) ' +
    'SELECT ?1,i.item_key,1 FROM items i WHERE i.source_key=?2 AND i.item_key=?3 ' +
    'ON CONFLICT(profile_id,item_key) DO UPDATE SET favorite=1';
  CollectionProgressSQL =
    'INSERT INTO user_state(profile_id,item_key,position_ms,duration_ms,last_played) ' +
    'SELECT ?1,i.item_key,?4,?5,CASE WHEN ?4>0 THEN ?7 ELSE 0 END ' +
    'FROM items i WHERE i.source_key=?2 AND i.item_key=?3 ' +
    'ON CONFLICT(profile_id,item_key) DO UPDATE SET position_ms=excluded.position_ms,' +
    'duration_ms=CASE WHEN ?6 THEN excluded.duration_ms ELSE max(user_state.duration_ms,excluded.position_ms) END,' +
    'last_played=CASE WHEN ?4>0 THEN ?7 ELSE user_state.last_played END,' +
    'watched=CASE WHEN ?4>0 THEN 0 ELSE user_state.watched END';

function ValidProfileID(const Value: string): Boolean;
begin
  if Value = 'default' then Exit(True);
  Result := False;
  if Length(Value) <> 32 then Exit;
  for var C in Value do if not CharInSet(C, ['0'..'9', 'a'..'f']) then Exit;
  Result := True;
end;

function SafeArchivePath(const Path: string): Boolean;
begin
  Result := False;
  if (Path = '') or (Pos(#0, Path) <> 0) or not TPath.IsPathRooted(Path) then Exit;
  var Expanded := ExpandFileName(Path);
  var DatabasePath := LibraryDatabasePath;
  for var Reserved in TArray<string>.Create('', '-wal', '-shm', '-journal', '.pending-state') do
    if SameText(Expanded, DatabasePath + Reserved) then Exit;
  Result := True;
end;

procedure CheckOwner(Database: TLibraryDatabase; const Scope, Profile: string);
begin
  if not ValidLibraryKey(Scope) or not ValidProfileID(Profile) then
    raise EArgumentException.Create('Invalid collection identity');
  if not Database.SourceExists(Scope) then
    raise EArgumentException.Create('Collection source is not indexed');
  var Query := Database.Connection.Prepare('SELECT 1 FROM profiles WHERE profile_id=?1');
  try
    Query.BindText(1, Profile);
    if not Query.Step then raise EArgumentException.Create('Collection profile does not exist');
  finally Query.Free; end;
end;

function ReadCurrentState(Database: TLibraryDatabase; const Scope, Profile, Kind: string): TSourceState;
begin
  Result := Default(TSourceState); Result.SourceID := Scope; Result.Kind := Kind;
  var Favorites := TList<string>.Create;
  var Positions := TList<TPair<string, Int64>>.Create;
  var Remaining := TList<TPair<string, Int64>>.Create;
  var Query := Database.Connection.Prepare(CollectionReadSQL);
  try
    var Cursor := ''; var TotalRows := 0; var EstimatedBytes: Int64 := 1024;
    repeat
      Query.BindText(1, Profile); Query.BindText(2, Scope); Query.BindText(3, Cursor);
      Query.BindInt64(4, CollectionPageSize);
      var PageRows := 0;
      while Query.Step do
      begin
        Database.Connection.CheckCancelled;
        Inc(PageRows); Inc(TotalRows);
        if TotalRows > CollectionMaxRows then raise EConvertError.Create('Collection row limit');
        Cursor := Query.ColumnText(0);
        if Query.ColumnInt64(1) <> 0 then
        begin Favorites.Add(Cursor); Inc(EstimatedBytes, 68); end;
        var Position := Query.ColumnInt64(2); var Duration := Query.ColumnInt64(3);
        if (Position > 0) or (Duration > 0) or (Query.ColumnInt64(4) > 0) then
        begin
          if (Position < 0) or (Duration < 0) or (Position > CollectionMaximumTimeMS) or
             (Duration > CollectionMaximumTimeMS) then raise EConvertError.Create('Invalid stored collection time');
          Positions.Add(TPair<string, Int64>.Create(Cursor, Position));
          var Rest: Int64 := 0;
          if Duration > Position then Rest := Duration - Position;
          Remaining.Add(TPair<string, Int64>.Create(Cursor, Rest));
          // Includes punctuation and the largest supported decimal value.
          Inc(EstimatedBytes, 176);
        end;
        if EstimatedBytes > CollectionMaxBytes then raise EConvertError.Create('Collection size limit');
      end;
      Query.Reset;
      if PageRows < CollectionPageSize then Break;
    until False;
    Result.Favorites := Favorites.ToArray;
    Result.Progress := Positions.ToArray;
    Result.Remaining := Remaining.ToArray;
  finally Query.Free; Remaining.Free; Positions.Free; Favorites.Free; end;
end;

procedure SaveDurableArchive(const Path: string; const State: TSourceState);
begin
  TSourceArchive.Save(Path, [State]);
  var FileStream := TFileStream.Create(Path, fmOpenReadWrite or fmShareDenyWrite);
  try if not FlushFileBuffers(FileStream.Handle) then RaiseLastOSError;
  finally FileStream.Free; end;
end;

function ExportIndexedSourceCollection(const Scope, Profile, Kind, Path: string;
  const Cancel: TFunc<Boolean>): Boolean;
begin
  Result := False;
  try
    if not SafeArchivePath(Path) then Exit;
    var Database := TLibraryDatabase.Create(Cancel);
    try
      Database.Connection.SetTimeLimitMS(15000);
      Database.Connection.BeginRead;
      var State: TSourceState;
      try
        CheckOwner(Database, Scope, Profile);
        State := ReadCurrentState(Database, Scope, Profile, Kind);
        Database.Connection.Commit;
      except Database.Connection.Rollback; raise; end;
      Database.Connection.CheckCancelled;
      SaveDurableArchive(Path, State);
      Result := True;
    finally Database.Free; end;
  except Result := False; end;
end;

function ImportIndexedSourceCollection(const Scope, Profile, Path: string;
  ApplyPositions: Boolean; const Cancel: TFunc<Boolean>): Boolean;
begin
  Result := False;
  try
    if not SafeArchivePath(Path) or not SafeArchivePath(Path + '.local-rollback') or
       not ValidLibraryKey(Scope) or not ValidProfileID(Profile) then Exit;
    if Assigned(Cancel) and Cancel() then Exit;
    var Incoming := TSourceArchive.Read(Path);
    var Found := -1;
    for var I := 0 to High(Incoming) do
      if SameText(Incoming[I].SourceID, Scope) then begin Found := I; Break; end;
    if Found < 0 then Exit;
    var State := Incoming[Found];
    if (Length(State.Favorites) > CollectionMaxRows) or
       (Length(State.Progress) > CollectionMaxRows) or
       (Length(State.Remaining) > CollectionMaxRows) then Exit;
    var Remaining := TDictionary<string, Int64>.Create;
    try
      for var Pair in State.Remaining do
      begin
        if (Pair.Value < 0) or (Pair.Value > CollectionMaximumTimeMS) then
          raise EConvertError.Create('Invalid collection remaining time');
        if Remaining.ContainsKey(Pair.Key.ToLowerInvariant) then
          raise EConvertError.Create('Duplicate collection remaining identity');
        Remaining.Add(Pair.Key.ToLowerInvariant, Pair.Value);
      end;
      var SeenPositions := TDictionary<string, Boolean>.Create;
      try
        for var Pair in State.Progress do
        begin
          if (Pair.Value < 0) or (Pair.Value > CollectionMaximumTimeMS) then
            raise EConvertError.Create('Invalid collection position');
          var Key := Pair.Key.ToLowerInvariant;
          if SeenPositions.ContainsKey(Key) then raise EConvertError.Create('Duplicate collection position identity');
          SeenPositions.Add(Key, True);
          var Rest: Int64;
          if Remaining.TryGetValue(Key, Rest) and (Rest > CollectionMaximumTimeMS - Pair.Value) then
            raise EConvertError.Create('Collection duration exceeds bounds');
        end;
      finally SeenPositions.Free; end;
      var Database := TLibraryDatabase.Create(Cancel);
      try
        Database.Connection.SetTimeLimitMS(15000);
        Database.Connection.BeginWrite;
        try
          CheckOwner(Database, Scope, Profile);
          // Acquire the writer transaction before taking the rollback snapshot,
          // so another queued update cannot change it between read and import.
          var Before := ReadCurrentState(Database, Scope, Profile, State.Kind);
          SaveDurableArchive(Path + '.local-rollback', Before);
          Database.Connection.CheckCancelled;
          var Favorite := Database.Connection.Prepare(CollectionFavoriteSQL);
          try
            for var Key in State.Favorites do
            begin
              Favorite.BindText(1, Profile); Favorite.BindText(2, Scope);
              Favorite.BindText(3, Key.ToLowerInvariant); Favorite.Execute; Favorite.Reset;
            end;
          finally Favorite.Free; end;
          if ApplyPositions then
          begin
            var Progress := Database.Connection.Prepare(CollectionProgressSQL);
            try
              for var Pair in State.Progress do
              begin
                var Key := Pair.Key.ToLowerInvariant; var Rest: Int64 := 0;
                var HasRemaining := Remaining.TryGetValue(Key, Rest);
                Progress.BindText(1, Profile); Progress.BindText(2, Scope); Progress.BindText(3, Key);
                Progress.BindInt64(4, Pair.Value); Progress.BindInt64(5, Pair.Value + Rest);
                Progress.BindInt64(6, Ord(HasRemaining));
                Progress.BindInt64(7, DateTimeToUnix(Now, False));
                Progress.Execute; Progress.Reset;
              end;
            finally Progress.Free; end;
          end;
          Database.Connection.Commit; Result := True;
        except Database.Connection.Rollback; raise; end;
      finally Database.Free; end;
    finally Remaining.Free; end;
  except Result := False; end;
end;

end.
