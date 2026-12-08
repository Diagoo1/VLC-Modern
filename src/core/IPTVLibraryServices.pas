unit IPTVLibraryServices;

interface

uses System.SysUtils, System.IniFiles, IPTVLibraryDB;

type
  TLibraryEntry = IPTVLibraryDB.TLibraryEntry;
  TLibraryMode = IPTVLibraryDB.TLibraryMode;
  TLibraryResult = IPTVLibraryDB.TLibraryResult;
  TLibraryCursor = IPTVLibraryDB.TLibraryCursor;
  TLibraryCatalogQuery = IPTVLibraryDB.TLibraryCatalogQuery;
  TLibraryCatalogPage = IPTVLibraryDB.TLibraryCatalogPage;
  TLibraryCatalogCount = IPTVLibraryDB.TLibraryCatalogCount;
  TLibraryCategory = IPTVLibraryDB.TLibraryCategory;
  TLibraryProfile = IPTVLibraryDB.TLibraryProfile;
  TLibraryBookmark = IPTVLibraryDB.TLibraryBookmark;
  TLibraryTrackPreferences = IPTVLibraryDB.TLibraryTrackPreferences;
  TLibraryIndex = class
  public
    // Save is a partial merge. Only an explicitly complete snapshot retires rows.
    // Read retains the historical 50,000-row cap; new callers must use ReadPage.
    class function Save(const Scope: string; const Entries: TArray<TLibraryEntry>): Boolean; static;
    class function Read(const Scope: string): TArray<TLibraryEntry>; static;
    class function Query(const Scopes: TArray<string>; const Search: string; Mode: TLibraryMode;
      Settings: TCustomIniFile; Limit: Integer; const MayAccess: TFunc<TLibraryEntry, Boolean>): TLibraryResult; static;
    class function SaveSnapshot(const Scope, Kind: string; const Entries: TArray<TLibraryEntry>;
      CompleteSnapshot: Boolean; const Cancel: TFunc<Boolean> = nil): Boolean; static;
    class function ReadPage(const Scope: string; AfterRowID: Int64; Limit: Integer;
      out NextRowID: Int64; const Cancel: TFunc<Boolean> = nil): TArray<TLibraryEntry>; static;
    class function QueryPage(const Scopes: TArray<string>; const Search: string; Mode: TLibraryMode;
      Settings: TCustomIniFile; Limit: Integer; const MayAccess: TFunc<TLibraryEntry, Boolean>;
      const ProfileID: string = 'default'; Offset: Integer = 0;
      const Cancel: TFunc<Boolean> = nil): TLibraryResult; static;
    // All catalog page/count functions are worker APIs. The caller supplies its
    // policy-authorized category snapshot; views must discard stale revisions.
    class function CatalogPage(const Request: TLibraryCatalogQuery;
      const Cancel: TFunc<Boolean> = nil): TLibraryCatalogPage; static;
    class function CatalogCount(const Request: TLibraryCatalogQuery;
      const Cancel: TFunc<Boolean> = nil): TLibraryCatalogCount; static;
    class function CategoryCounts(const Scope, Kind: string;
      const Cancel: TFunc<Boolean> = nil): TArray<TLibraryCategory>; static;
    class function SourceTitlesComplete(const Scope: string;
      const Cancel: TFunc<Boolean> = nil): Boolean; static;
    class function GetState(const ProfileID, ItemKey: string;
      Settings: TCustomIniFile = nil): TLibraryEntry; static;
    class function LoadStates(const ProfileID: string; const Keys: TArray<string>;
      Settings: TCustomIniFile = nil; const Cancel: TFunc<Boolean> = nil): TArray<TLibraryEntry>; static;
    class procedure SetMetadataMatch(const ItemKey: string; TMDBID: Integer; const Kind: string); static;
    class procedure ClearMetadataMatch(const ItemKey: string); static;
    class function MetadataMatch(const ItemKey, Kind: string): Integer; static;
    class function Profiles: TArray<TLibraryProfile>; static;
    class function CreateProfile(const Name: string): string; static;
    class function ActiveProfile: string; static;
    class procedure SetActiveProfile(const ID: string); static;
    class procedure SetFavorite(const ProfileID, ItemKey: string; Value: Boolean); static;
    class procedure SetWatchlist(const ProfileID, ItemKey: string; Value: Boolean); static;
    class procedure SetWatched(const ProfileID, ItemKey: string; Value: Boolean); static;
    class procedure SaveProgress(const ProfileID, ItemKey: string; PositionMS, DurationMS: Int64;
      Completed: Boolean = False); static;
    class procedure RecordView(const ProfileID, ItemKey: string); static;
    class procedure ImportLegacyHistory(Settings: TCustomIniFile; const ProfileID: string); static;
    class function AddBookmark(const ProfileID, ItemKey: string; PositionMS: Int64; const LabelText: string): Int64; static;
    class function Bookmarks(const ProfileID, ItemKey: string): TArray<TLibraryBookmark>; static;
    class procedure DeleteBookmark(const ProfileID: string; BookmarkID: Int64); static;
    class procedure SaveTrackPreferences(const ProfileID, ItemKey: string; const Value: TLibraryTrackPreferences); static;
    class function TrackPreferences(const ProfileID, ItemKey: string): TLibraryTrackPreferences; static;
    class function NextEpisode(const ProfileID, SeriesKey: string; Season, Episode: Integer;
      out Entry: TLibraryEntry; const MayAccess: TFunc<TLibraryEntry, Boolean> = nil): Boolean; static;
    class function Alternatives(const Entry: TLibraryEntry; const Scopes: TArray<string>;
      VerifiedOnly: Boolean = True): TArray<TLibraryEntry>; static;
  end;

const
  lmSearch = IPTVLibraryDB.lmSearch;
  lmFavorites = IPTVLibraryDB.lmFavorites;
  lmRecentlyAdded = IPTVLibraryDB.lmRecentlyAdded;
  lmContinueWatching = IPTVLibraryDB.lmContinueWatching;
  lmRadio = IPTVLibraryDB.lmRadio;
  lmWatchlist = IPTVLibraryDB.lmWatchlist;
  lmHistory = IPTVLibraryDB.lmHistory;
  lmUnwatched = IPTVLibraryDB.lmUnwatched;
  lmRecommendations = IPTVLibraryDB.lmRecommendations;

implementation

uses System.JSON, System.Hash, System.IOUtils, System.Classes, System.Math,
  System.Generics.Collections, PlaylistSource, IPTVChannelPolicy, IPTVSQLite;

const
  LegacyMaxBytes = 8 * 1024 * 1024;
  LegacyMaxRows = 50000;
  MaximumProgressMS = Int64(365) * 24 * 3600000;

function ImportLegacyIndex(Database: TLibraryDatabase; const Scope: string): Boolean;
begin
  Result := True;
  if not ValidLibraryKey(Scope) then raise EArgumentException.Create('Invalid library scope');
  var Marker := 'legacy_index:' + Scope;
  var Status := Database.GetMeta(Marker);
  if Status <> '' then Exit(Status <> 'invalid');
  var Path := TPath.Combine(IPTVCacheDirectory('library-index-v1'), Scope + '.index');
  if not TFile.Exists(Path) then
  begin Database.SetMeta(Marker, 'absent'); Exit; end;
  var Rows := TList<TLibraryEntry>.Create;
  var Parsed: TJSONValue := nil;
  try
    // Originals remain intact. Failed SQLite operations never fall back to JSON.
    try
      if TFile.GetSize(Path) > LegacyMaxBytes then raise EArgumentException.Create('Legacy index exceeds bounds');
      var Bytes := ProtectIPTVData(TFile.ReadAllBytes(Path), False, LegacyMaxBytes);
      if Length(Bytes) = 0 then raise EArgumentException.Create('Legacy index cannot be decrypted');
      Parsed := TJSONObject.ParseJSONValue(TEncoding.UTF8.GetString(Bytes));
      if not (Parsed is TJSONObject) or (Parsed.GetValue<string>('format', '') <> 'iptv-library-1') or
         (Parsed.GetValue<string>('scope', '') <> Scope) then
        raise EArgumentException.Create('Legacy index header is invalid');
      var Items := Parsed.FindValue('items');
      if not (Items is TJSONArray) or (TJSONArray(Items).Count > LegacyMaxRows) or
         not SameText(Parsed.GetValue<string>('hash', ''), THashSHA2.GetHashString(Items.ToJSON)) then
        raise EArgumentException.Create('Legacy index checksum is invalid');
      for var Item in TJSONArray(Items) do
      begin
        Database.Connection.CheckCancelled;
        if not (Item is TJSONObject) then Continue;
        var Row := Default(TLibraryEntry); Row.SourceKey := Scope;
        Row.ItemKey := Item.GetValue<string>('id', '');
        if not ValidLibraryKey(Row.ItemKey) then Continue;
        Row.ProviderID := Item.GetValue<string>('provider', '');
        var ProviderIdentity := Row.ProviderID.ToLowerInvariant;
        if (Pos('://', ProviderIdentity) > 0) or (Pos('username=', ProviderIdentity) > 0) or
           (Pos('password=', ProviderIdentity) > 0) or (Pos('token=', ProviderIdentity) > 0) or
           (Pos('authorization=', ProviderIdentity) > 0) then Continue;
        Row.CategoryKey := Item.GetValue<string>('category', '');
        Row.Kind := Item.GetValue<string>('kind', ''); Row.Title := Item.GetValue<string>('title', '');
        Row.Group := Item.GetValue<string>('group', '');
        Row.AddedUTC := StrToInt64Def(Item.GetValue<string>('added', ''), 0);
        Row.Radio := Item.GetValue<Boolean>('radio', False);
        Row.SeasonNumber := -1; Row.EpisodeNumber := -1;
        if (Trim(Row.Title) = '') or
           not ((Row.Kind = 'Live TV') or (Row.Kind = 'Movies / VOD') or (Row.Kind = 'Series')) or
           (Length(Row.ProviderID) > 8192) or (Length(Row.CategoryKey) > 2048) or
           (Length(Row.Title) > 4096) or (Length(Row.Group) > 2048) then Continue;
        Rows.Add(Row);
      end;
    except
      on E: ESQLiteCancelled do raise;
      on E: Exception do
      begin Database.SetMeta(Marker, 'invalid'); Exit(False); end;
    end;
    try
      Database.SaveSnapshot(Scope, '', Rows.ToArray, False, True);
    except
      on E: ESQLiteError do
      begin
        if (E.Code and $FF) <> 5 then raise;
        Exit(False); // An active source sync will be retried on a later query.
      end;
    end;
    Database.SetMeta(Marker, 'imported');
  finally Parsed.Free; Rows.Free; end;
end;

procedure ImportLegacyHistorySettings(Database: TLibraryDatabase; Settings: TCustomIniFile; const ProfileID: string);
begin
  if Settings=nil then Exit;
  if Database.GetMeta('legacy_recent_order_v1:' + ProfileID)<>'' then Exit;
  var Section := 'RecentChannels';
  if ProfileID<>'default' then Section := Section + '.' + ProfileID;
  var Text := Settings.ReadString(Section, 'Keys', '');
  if Length(Text)>32768 then Exit; // Preserve an invalid original, do not grow a parse buffer.
  var Keys := TStringList.Create;
  try
    Keys.CommaText := Text;
    if Keys.Count>256 then Exit;
    Database.ImportHistoryOrder(ProfileID, Keys.ToStringArray);
  finally Keys.Free; end;
end;

procedure ImportLegacySettings(Database: TLibraryDatabase; Settings: TCustomIniFile; const ProfileID: string);
begin
  ImportLegacyHistorySettings(Database, Settings, ProfileID);
  // Legacy values belong only to default. The receipt prevents later queries
  // from resurrecting deleted favorites or moving progress backwards.
  if (ProfileID <> 'default') or (Settings = nil) or (Database.GetMeta('legacy_user_state') <> '') then Exit;
  var Favorites := TStringList.Create;
  var Positions := TStringList.Create;
  var Remaining := TStringList.Create;
  var Rows := TDictionary<string, TLibraryEntry>.Create;
  try
    Settings.ReadSectionValues('SourceFavoritesV1', Favorites);
    Settings.ReadSectionValues('WatchPosition', Positions);
    Settings.ReadSectionValues('WatchRemaining', Remaining);
    if (Favorites.Count > LegacyMaxRows) or (Positions.Count > LegacyMaxRows) or (Remaining.Count > LegacyMaxRows) then
      raise EArgumentException.Create('Legacy user state exceeds migration bounds');
    for var Index := 0 to Favorites.Count - 1 do
    begin
      var Key := Favorites.Names[Index]; if not ValidLibraryKey(Key) then Continue;
      var Row := Default(TLibraryEntry); Row.ItemKey := Key; Row.Favorite := Favorites.ValueFromIndex[Index] = '1';
      Rows.AddOrSetValue(Key, Row);
    end;
    for var Index := 0 to Positions.Count - 1 do
    begin
      var Key := Positions.Names[Index]; if not ValidLibraryKey(Key) then Continue;
      var Row: TLibraryEntry;
      if not Rows.TryGetValue(Key, Row) then Row := Default(TLibraryEntry);
      Row.ItemKey := Key; Row.PositionMS := EnsureRange(StrToInt64Def(Positions.ValueFromIndex[Index], 0), Int64(0), MaximumProgressMS);
      Rows.AddOrSetValue(Key, Row);
    end;
    for var Index := 0 to Remaining.Count - 1 do
    begin
      var Key := Remaining.Names[Index]; if not ValidLibraryKey(Key) then Continue;
      var Row: TLibraryEntry;
      if not Rows.TryGetValue(Key, Row) then Row := Default(TLibraryEntry);
      Row.ItemKey := Key;
      Row.RemainingMS := EnsureRange(StrToInt64Def(Remaining.ValueFromIndex[Index], 0), Int64(0), MaximumProgressMS);
      Rows.AddOrSetValue(Key, Row);
    end;
    if Rows.Count > LegacyMaxRows then raise EArgumentException.Create('Merged legacy state exceeds migration bounds');
    Database.Connection.SetTimeLimitMS(30000);
    Database.Connection.BeginWrite;
    try
      if Database.GetMeta('legacy_user_state') = '' then
      begin
        var Insert := Database.Connection.Prepare('INSERT OR IGNORE INTO user_state(profile_id,item_key,favorite,position_ms,duration_ms) VALUES(''default'',?1,?2,?3,?4)');
        try
          for var Row in Rows.Values do
          begin
            Insert.BindText(1, Row.ItemKey); Insert.BindInt64(2, Ord(Row.Favorite));
            Insert.BindInt64(3, Row.PositionMS);
            Insert.BindInt64(4, Min(MaximumProgressMS, Row.PositionMS + Row.RemainingMS));
            Insert.Execute; Insert.Reset;
          end;
        finally Insert.Free; end;
        Database.SetMeta('legacy_user_state', 'imported-default-only');
      end;
      Database.Connection.Commit;
    except Database.Connection.Rollback; raise; end;
  finally Rows.Free; Remaining.Free; Positions.Free; Favorites.Free; end;
end;

function AllowedCachedEntry(const Entry: TLibraryEntry): Boolean;
begin
  Result := False;
  if not ValidLibraryKey(Entry.SourceKey) then Exit;
  var Policy := TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'), Entry.SourceKey);
  try Result := not Policy.HasLimits and Policy.MayAccessCached(Entry.CategoryKey);
  finally Policy.Free; end;
end;

class function TLibraryIndex.Save(const Scope: string; const Entries: TArray<TLibraryEntry>): Boolean;
begin Result := SaveSnapshot(Scope, '', Entries, False); end;

class function TLibraryIndex.SaveSnapshot(const Scope, Kind: string;
  const Entries: TArray<TLibraryEntry>; CompleteSnapshot: Boolean; const Cancel: TFunc<Boolean>): Boolean;
begin
  Result := False;
  try
    var Database := TLibraryDatabase.Create(Cancel);
    try
      ImportLegacyIndex(Database, Scope);
      Database.SaveSnapshot(Scope, Kind, Entries, CompleteSnapshot);
      Result := True;
    finally Database.Free; end;
  except
    // Compatibility Boolean reports failure; never writes a JSON replacement.
    on E: Exception do Result := False;
  end;
end;

class function TLibraryIndex.ReadPage(const Scope: string; AfterRowID: Int64; Limit: Integer;
  out NextRowID: Int64; const Cancel: TFunc<Boolean>): TArray<TLibraryEntry>;
begin
  var Database := TLibraryDatabase.Create(Cancel);
  try ImportLegacyIndex(Database, Scope); Result := Database.ReadPage(Scope, AfterRowID, Limit, NextRowID);
  finally Database.Free; end;
end;

class function TLibraryIndex.CatalogPage(const Request: TLibraryCatalogQuery;
  const Cancel: TFunc<Boolean>): TLibraryCatalogPage;
begin
  var Database := TLibraryDatabase.Create(Cancel);
  try Result := Database.CatalogPage(Request); finally Database.Free; end;
end;

class function TLibraryIndex.CatalogCount(const Request: TLibraryCatalogQuery;
  const Cancel: TFunc<Boolean>): TLibraryCatalogCount;
begin
  var Database := TLibraryDatabase.Create(Cancel);
  try Result := Database.CatalogCount(Request); finally Database.Free; end;
end;

class function TLibraryIndex.CategoryCounts(const Scope, Kind: string;
  const Cancel: TFunc<Boolean>): TArray<TLibraryCategory>;
begin
  var Database := TLibraryDatabase.Create(Cancel);
  try Result := Database.CategoryCounts(Scope, Kind); finally Database.Free; end;
end;

class function TLibraryIndex.SourceTitlesComplete(const Scope: string;
  const Cancel: TFunc<Boolean>): Boolean;
begin
  var Database := TLibraryDatabase.Create(Cancel);
  try Result := Database.SourceTitlesComplete(Scope); finally Database.Free; end;
end;

class function TLibraryIndex.Read(const Scope: string): TArray<TLibraryEntry>;
begin
  var Database := TLibraryDatabase.Create;
  var Rows := TList<TLibraryEntry>.Create;
  try
    ImportLegacyIndex(Database, Scope);
    var Cursor: Int64 := 0;
    repeat
      var NextCursor: Int64;
      var Page := Database.ReadPage(Scope, Cursor, Min(512, LegacyMaxRows - Rows.Count), NextCursor);
      Cursor := NextCursor;
      Rows.AddRange(Page);
      if (Length(Page) = 0) or (Rows.Count >= LegacyMaxRows) then Break;
    until False;
    Result := Rows.ToArray;
  finally Rows.Free; Database.Free; end;
end;

class function TLibraryIndex.Query(const Scopes: TArray<string>; const Search: string; Mode: TLibraryMode;
  Settings: TCustomIniFile; Limit: Integer; const MayAccess: TFunc<TLibraryEntry, Boolean>): TLibraryResult;
begin Result := QueryPage(Scopes, Search, Mode, Settings, Limit, MayAccess); end;

class function TLibraryIndex.QueryPage(const Scopes: TArray<string>; const Search: string; Mode: TLibraryMode;
  Settings: TCustomIniFile; Limit: Integer; const MayAccess: TFunc<TLibraryEntry, Boolean>;
  const ProfileID: string; Offset: Integer; const Cancel: TFunc<Boolean>): TLibraryResult;
begin
  Result := Default(TLibraryResult); Result.PartialCoverage := True; Result.Backend := 'SQLite';
  if (Length(Scopes) = 0) or (Length(Scopes) > 64) then Exit;
  try
    var Database := TLibraryDatabase.Create(Cancel);
    var Policies := TObjectDictionary<string, TChannelPolicy>.Create([doOwnsValues]);
    var Allowed := TList<string>.Create;
    var Rows := TList<TLibraryEntry>.Create;
    try
      ImportLegacySettings(Database, Settings, ProfileID);
      var Withheld := False; var LegacyInvalid := False;
      for var Scope in Scopes do
      begin
        if not ValidLibraryKey(Scope) then begin Withheld := True; Continue; end;
        if Policies.ContainsKey(Scope) then Continue;
        var Policy := TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'), Scope);
        Policies.Add(Scope, Policy);
        // Dormant cached rows cannot prove current provider category membership.
        if Policy.HasLimits then begin Withheld := True; Continue; end;
        Allowed.Add(Scope);
        if not ImportLegacyIndex(Database, Scope) then LegacyInvalid := True;
      end;
      Result := Database.QueryPage(Allowed.ToArray, Search, Mode, ProfileID, Limit, Offset);
      for var Row in Result.Entries do
      begin
        var Policy: TChannelPolicy;
        if not Policies.TryGetValue(Row.SourceKey, Policy) then Continue;
        if not Policy.MayAccessCached(Row.CategoryKey) then Continue;
        if Assigned(MayAccess) and not MayAccess(Row) then Continue;
        Rows.Add(Row);
      end;
      Result.Entries := Rows.ToArray; Result.CachedMatches := Rows.Count;
      Result.PartialCoverage := Result.PartialCoverage or Withheld or LegacyInvalid;
      if LegacyInvalid then Result.ErrorText := 'A legacy catalog could not be imported; its original file was retained.';
    finally Rows.Free; Allowed.Free; Policies.Free; Database.Free; end;
  except
    on E: ESQLiteError do begin Result := Default(TLibraryResult); Result.PartialCoverage := True; Result.Backend := 'SQLite'; Result.ErrorText := E.Message; end;
    on E: Exception do begin Result := Default(TLibraryResult); Result.PartialCoverage := True; Result.Backend := 'SQLite'; Result.ErrorText := 'The library operation failed; existing data was retained.'; end;
  end;
end;

class function TLibraryIndex.GetState(const ProfileID, ItemKey: string; Settings: TCustomIniFile): TLibraryEntry;
begin
  var Database := TLibraryDatabase.Create;
  try ImportLegacySettings(Database, Settings, ProfileID); Result := Database.GetState(ProfileID, ItemKey);
  finally Database.Free; end;
end;

class function TLibraryIndex.LoadStates(const ProfileID: string; const Keys: TArray<string>;
  Settings: TCustomIniFile; const Cancel: TFunc<Boolean>): TArray<TLibraryEntry>;
begin
  var Database := TLibraryDatabase.Create(Cancel);
  try ImportLegacySettings(Database, Settings, ProfileID); Result := Database.LoadStates(ProfileID, Keys);
  finally Database.Free; end;
end;

class function TLibraryIndex.Profiles: TArray<TLibraryProfile>;
begin var D := TLibraryDatabase.Create; try Result := D.Profiles; finally D.Free; end; end;

class procedure TLibraryIndex.SetMetadataMatch(const ItemKey: string; TMDBID: Integer; const Kind: string);
begin var D := TLibraryDatabase.Create; try D.SetMetadataMatch(ItemKey, TMDBID, Kind); finally D.Free; end; end;

class procedure TLibraryIndex.ClearMetadataMatch(const ItemKey: string);
begin var D := TLibraryDatabase.Create; try D.ClearMetadataMatch(ItemKey); finally D.Free; end; end;

class function TLibraryIndex.MetadataMatch(const ItemKey, Kind: string): Integer;
begin var D := TLibraryDatabase.Create; try Result := D.MetadataMatch(ItemKey, Kind); finally D.Free; end; end;

class function TLibraryIndex.CreateProfile(const Name: string): string;
begin var D := TLibraryDatabase.Create; try Result := D.CreateProfile(Name); finally D.Free; end; end;

class function TLibraryIndex.ActiveProfile: string;
begin var D := TLibraryDatabase.Create; try Result := D.ActiveProfile; finally D.Free; end; end;

class procedure TLibraryIndex.SetActiveProfile(const ID: string);
begin var D := TLibraryDatabase.Create; try D.SetActiveProfile(ID); finally D.Free; end; end;

class procedure TLibraryIndex.SetFavorite(const ProfileID, ItemKey: string; Value: Boolean);
begin var D := TLibraryDatabase.Create; try D.SetFavorite(ProfileID, ItemKey, Value); finally D.Free; end; end;

class procedure TLibraryIndex.SetWatchlist(const ProfileID, ItemKey: string; Value: Boolean);
begin var D := TLibraryDatabase.Create; try D.SetWatchlist(ProfileID, ItemKey, Value); finally D.Free; end; end;

class procedure TLibraryIndex.SetWatched(const ProfileID, ItemKey: string; Value: Boolean);
begin var D := TLibraryDatabase.Create; try D.SetWatched(ProfileID, ItemKey, Value); finally D.Free; end; end;

class procedure TLibraryIndex.SaveProgress(const ProfileID, ItemKey: string; PositionMS, DurationMS: Int64; Completed: Boolean);
begin var D := TLibraryDatabase.Create; try D.SaveProgress(ProfileID, ItemKey, PositionMS, DurationMS, Completed); finally D.Free; end; end;

class procedure TLibraryIndex.ImportLegacyHistory(Settings: TCustomIniFile; const ProfileID: string);
begin
  var Database := TLibraryDatabase.Create;
  try ImportLegacyHistorySettings(Database, Settings, ProfileID); finally Database.Free; end;
end;

class procedure TLibraryIndex.RecordView(const ProfileID, ItemKey: string);
begin var D := TLibraryDatabase.Create; try D.RecordView(ProfileID, ItemKey); finally D.Free; end; end;

class function TLibraryIndex.AddBookmark(const ProfileID, ItemKey: string; PositionMS: Int64; const LabelText: string): Int64;
begin var D := TLibraryDatabase.Create; try Result := D.AddBookmark(ProfileID, ItemKey, PositionMS, LabelText); finally D.Free; end; end;

class function TLibraryIndex.Bookmarks(const ProfileID, ItemKey: string): TArray<TLibraryBookmark>;
begin var D := TLibraryDatabase.Create; try Result := D.Bookmarks(ProfileID, ItemKey); finally D.Free; end; end;

class procedure TLibraryIndex.DeleteBookmark(const ProfileID: string; BookmarkID: Int64);
begin var D := TLibraryDatabase.Create; try D.DeleteBookmark(ProfileID, BookmarkID); finally D.Free; end; end;

class procedure TLibraryIndex.SaveTrackPreferences(const ProfileID, ItemKey: string; const Value: TLibraryTrackPreferences);
begin var D := TLibraryDatabase.Create; try D.SaveTrackPreferences(ProfileID, ItemKey, Value); finally D.Free; end; end;

class function TLibraryIndex.TrackPreferences(const ProfileID, ItemKey: string): TLibraryTrackPreferences;
begin var D := TLibraryDatabase.Create; try Result := D.TrackPreferences(ProfileID, ItemKey); finally D.Free; end; end;

class function TLibraryIndex.NextEpisode(const ProfileID, SeriesKey: string; Season, Episode: Integer;
  out Entry: TLibraryEntry; const MayAccess: TFunc<TLibraryEntry, Boolean>): Boolean;
begin
  var D := TLibraryDatabase.Create;
  try
    Result := D.NextEpisode(ProfileID, SeriesKey, Season, Episode, Entry);
    if Result then Result := AllowedCachedEntry(Entry);
    if Result and Assigned(MayAccess) then Result := MayAccess(Entry);
    if not Result then Entry := Default(TLibraryEntry);
  finally D.Free; end;
end;

class function TLibraryIndex.Alternatives(const Entry: TLibraryEntry; const Scopes: TArray<string>;
  VerifiedOnly: Boolean): TArray<TLibraryEntry>;
begin
  var D := TLibraryDatabase.Create;
  var Rows := TList<TLibraryEntry>.Create;
  try
    for var Row in D.Alternatives(Entry, Scopes, VerifiedOnly) do
      if AllowedCachedEntry(Row) then Rows.Add(Row);
    Result := Rows.ToArray;
  finally Rows.Free; D.Free; end;
end;

end.
