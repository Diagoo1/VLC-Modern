unit IPTVLibraryRuntime;

interface

uses System.SysUtils, PlaylistSource, IPTVLibraryDB;

type
  TLibraryLocator = record
    SourceKey, ItemKey, URL, Portal, MAC: string;
    Title, Kind, ProviderID, CanonicalKey: string;
    ProviderTMDBID: Integer;
    Options: TArray<string>;
  end;

// Playback only. Download/probe/archive code must keep its own HTTP restrictions.
function IsLibraryPlaybackReference(const Value:string):Boolean;
function CatalogLibraryEntry(const Scope:string; const Item:TIPTVCatalogItem):TLibraryEntry;
procedure StoreLibraryLocators(Database:TLibraryDatabase; const Scope:string;
  const Entries:TArray<TLibraryEntry>; const Items:TArray<TIPTVCatalogItem>;
  const Portal:string=''; const MAC:string='');
function ReadLibraryLocator(const Scope,ItemKey:string; out Locator:TLibraryLocator;
  const Cancel:TFunc<Boolean>=nil):Boolean;
function LibraryEntryStillMatches(const Expected,Current:TLibraryEntry):Boolean;
function ReadVerifiedLibraryLocator(const Expected:TLibraryEntry;
  out Current:TLibraryEntry;out Locator:TLibraryLocator;
  const Cancel:TFunc<Boolean>=nil):Boolean;
function SyncLibrarySource(const Scope,Source,MAC:string;
  const Cancel:TFunc<Boolean>; const Progress:TProc<Int64>=nil;
  ForcePlaylist:Boolean=False):TIPTVCatalogSyncResult;
// Background maintenance: drops orphaned playback pages and, only when most of
// the file is free space, compacts it. Never call from the VCL thread.
procedure CompactIPTVLibraryStorage;

implementation

uses System.Classes, System.JSON, System.StrUtils, System.NetEncoding,
  System.Hash, System.RegularExpressions, System.Math, System.IOUtils, IPTVCatalogSupport, IPTVProviders, IPTVSQLite;

const MaxLocatorPageBytes=512*1024;
  MaxLocatorClearBytes=384*1024; // Base64 + DPAPI must fit SQLite's 1 MiB value bound.

procedure EnsureLocatorSchema(Database:TLibraryDatabase);
begin
  if Database.Connection.ScalarInt64('SELECT COUNT(*) FROM sqlite_master WHERE type=''table'' AND name IN (''locator_pages'',''playback_locators'')')=2 then Exit;
  Database.Connection.Exec(
    'CREATE TABLE IF NOT EXISTS locator_pages(page_key TEXT PRIMARY KEY,source_key TEXT NOT NULL,payload TEXT NOT NULL);'+
    'CREATE TABLE IF NOT EXISTS playback_locators(item_key TEXT PRIMARY KEY,source_key TEXT NOT NULL,page_key TEXT NOT NULL,ordinal INTEGER NOT NULL);'+
    'CREATE INDEX IF NOT EXISTS locators_page ON playback_locators(page_key);');
end;

function IsLibraryPlaybackReference(const Value:string):Boolean;
begin
  Result:=False;
  if (Value='') or (Length(Value)>16384) then Exit;
  for var C in Value do if (Ord(C)<32) or (Ord(C)=127) then Exit;
  var Separator:=Pos('://',Value);
  if Separator=0 then Exit(FileExists(Value));
  // Preserve protocols accepted by the native player's existing Open dialog.
  // URI spaces must be encoded; local filesystem paths may contain spaces.
  for var C in Value do if C=' ' then Exit;
  var Scheme:=LowerCase(Copy(Value,1,Separator-1));
  Result:=MatchText(Scheme,['http','https','rtsp','rtmp','mms','mmsh',
    'udp','rtp','srt','ftp','file']) and (Length(Value)>Separator+2);
end;

function CatalogLibraryEntry(const Scope:string; const Item:TIPTVCatalogItem):TLibraryEntry;
begin
  Result := Default(TLibraryEntry);
  Result.SourceKey := Scope;
  Result.Kind := Item.MediaKind;
  if Result.Kind='' then
  begin
    var Path := LowerCase(Item.StreamURL.Split(['?','#'],2)[0]);
    if ContainsText(Path,'/series/') or ContainsText(Item.Group,'series') or
      TRegEx.IsMatch(Item.Name,'S\d{1,2}\s*E\d{1,3}',[roIgnoreCase]) then Result.Kind := 'Series'
    else if ContainsText(Path,'/movie/') or EndsText('.mp4',Path) or
      EndsText('.mkv',Path) or ContainsText(Item.Group,'vod') or ContainsText(Item.Group,'movie') then
      Result.Kind := 'Movies / VOD'
    else Result.Kind := 'Live TV';
  end;
  Result.ItemKey := ScopedItemKey(Scope,Result.Kind,Item.ProviderID,Item.StreamURL);
  Result.ProviderID := Item.ProviderID;
  if ContainsText(Result.ProviderID,'://') or ContainsText(Result.ProviderID,'password=') or
    ContainsText(Result.ProviderID,'token=') then Result.ProviderID:='opaque/'+THashSHA2.GetHashString(Result.ProviderID);
  Result.Title := Copy(Item.Name,1,1024); Result.Group := Copy(Item.Group,1,512);
  Result.Artwork := Item.Artwork; Result.ArtworkCandidates := Copy(Item.ArtworkCandidates,0,5);
  Result.TvgID := Copy(Item.TvgID,1,512); Result.Synopsis := Copy(Item.Synopsis,1,4096);
  Result.Rating := Item.Rating; Result.RatingSource := Copy(Item.RatingSource,1,128);
  Result.ContainerExtension := Copy(Item.ContainerExtension,1,32);
  Result.Capabilities := Item.Capabilities; Result.PlaybackOptions := Copy(Item.PlaybackOptions,0,16);
  Result.QualityRank := 1;
  var Quality := TRegEx.Match(Item.Name,
    '(?<![A-Z0-9])(4K|UHD|2160P?|FHD|1080[PI]?|HD|720P?|SD|[45]80[PI]?|576[PI]?)(?![A-Z0-9])',[roIgnoreCase]);
  while Quality.Success do
  begin
    var Tag := UpperCase(Quality.Value); var Rank := 2;
    if (Tag='4K') or (Tag='UHD') or StartsText('2160',Tag) then Rank := 5
    else if (Tag='FHD') or StartsText('1080',Tag) then Rank := 4
    else if (Tag='HD') or StartsText('720',Tag) then Rank := 3;
    Result.QualityRank := Max(Result.QualityRank,Rank); Quality := Quality.NextMatch;
  end;
  Result.AddedUTC := Item.Capabilities.AddedUTC; Result.Radio := Item.Capabilities.Radio;
  Result.SeasonNumber := -1; Result.EpisodeNumber := -1;
  Result.TMDBID:=Item.TMDBID; Result.Year:=Item.Year;
  if Item.SeriesKey<>'' then Result.SeriesKey:=THashSHA2.GetHashString(Scope+#0+Item.SeriesKey);
  if Item.SeasonNumber>=0 then Result.SeasonNumber:=Item.SeasonNumber;
  if Item.EpisodeNumber>0 then Result.EpisodeNumber:=Item.EpisodeNumber;
  var Category := Item.CategoryID;
  if (Category='') and not StartsStr('xtream/',Item.ProviderID) and
    not StartsStr('itv/',Item.ProviderID) and not StartsStr('vod/',Item.ProviderID) and
    not StartsStr('series/',Item.ProviderID) and not StartsStr('radio/',Item.ProviderID) then Category := Item.Group;
  if Category<>'' then Result.CategoryKey := Result.Kind+#0+Category;
  // Keep the existing scoped item key and category binding while enriching an
  // explicitly numbered flat playlist episode for history/Up Next.
  if (Result.SeriesKey<>'') and (Result.EpisodeNumber>0) and (Result.SeasonNumber>=0) then Result.Kind:='Episode';
end;

procedure StoreLibraryLocators(Database:TLibraryDatabase;const Scope:string;
  const Entries:TArray<TLibraryEntry>;const Items:TArray<TIPTVCatalogItem>;
  const Portal,MAC:string);
begin
  if (Length(Entries)=0) then Exit;
  if (Length(Entries)<>Length(Items)) or (Length(Entries)>512) then
    raise EArgumentException.Create('Invalid locator batch');
  EnsureLocatorSchema(Database);
  var Root := TJSONObject.Create;
  try
    Root.AddPair('version',TJSONNumber.Create(1));
    Root.AddPair('source',Scope); Root.AddPair('portal',Portal); Root.AddPair('mac',MAC);
    var Rows := TJSONArray.Create; Root.AddPair('rows',Rows);
    for var I:=0 to High(Entries) do
    begin
      if Entries[I].SourceKey<>Scope then raise EArgumentException.Create('Locator scope mismatch');
      var Row := TJSONObject.Create; Rows.AddElement(Row);
      Row.AddPair('key',Entries[I].ItemKey); Row.AddPair('url',Items[I].StreamURL);
      Row.AddPair('title',Entries[I].Title); Row.AddPair('kind',Entries[I].Kind);
      Row.AddPair('provider',Entries[I].ProviderID);
      Row.AddPair('tmdb',TJSONNumber.Create(Entries[I].TMDBID));
      var Options := TJSONArray.Create; Row.AddPair('options',Options);
      for var Option in Items[I].PlaybackOptions do
        if StartsText(':http-user-agent=',Option) or StartsText(':http-referrer=',Option) then
          Options.Add(Option);
    end;
    var Clear := TEncoding.UTF8.GetBytes(Root.ToJSON);
    if Length(Clear)>MaxLocatorClearBytes then
    begin
      if Length(Entries)=1 then raise EArgumentException.Create('Playback locator exceeds the page budget');
      var Half:=Length(Entries) div 2;
      StoreLibraryLocators(Database,Scope,Copy(Entries,0,Half),Copy(Items,0,Half),Portal,MAC);
      StoreLibraryLocators(Database,Scope,Copy(Entries,Half,Length(Entries)-Half),
        Copy(Items,Half,Length(Items)-Half),Portal,MAC);
      Exit;
    end;
    var ProtectedBytes := ProtectIPTVData(Clear,True,MaxLocatorPageBytes);
    if Length(ProtectedBytes)=0 then raise EConvertError.Create('Playback locator protection failed');
    var Hash := THashSHA2.Create;
    Hash.Update(ProtectedBytes);
    var Page := Hash.HashAsString;
    var Payload := TNetEncoding.Base64.EncodeBytesToString(ProtectedBytes);
    Database.Connection.BeginWrite;
    try
      var Insert := Database.Connection.Prepare('INSERT OR IGNORE INTO locator_pages VALUES(?1,?2,?3)');
      try Insert.BindText(1,Page); Insert.BindText(2,Scope); Insert.BindText(3,Payload); Insert.Execute;
      finally Insert.Free; end;
      Insert := Database.Connection.Prepare('INSERT INTO playback_locators VALUES(?1,?2,?3,?4) '+
        'ON CONFLICT(item_key) DO UPDATE SET page_key=excluded.page_key,ordinal=excluded.ordinal WHERE playback_locators.source_key=excluded.source_key');
      try
        for var I:=0 to High(Entries) do
        begin
          Insert.BindText(1,Entries[I].ItemKey); Insert.BindText(2,Scope);
          Insert.BindText(3,Page); Insert.BindInt64(4,I); Insert.Execute; Insert.Reset;
        end;
      finally Insert.Free; end;
      // Each batch is sealed into a new page; the pages these items used before
      // are orphaned now. Drop them in the same transaction so repeated syncs
      // (or ones that never complete) do not grow the database without bound.
      var Prune := Database.Connection.Prepare('DELETE FROM locator_pages WHERE source_key=?1 AND page_key<>?2 '+
        'AND NOT EXISTS(SELECT 1 FROM playback_locators l WHERE l.page_key=locator_pages.page_key)');
      try Prune.BindText(1,Scope); Prune.BindText(2,Page); Prune.Execute;
      finally Prune.Free; end;
      if Database.Connection.ScalarInt64('SELECT EXISTS(SELECT 1 FROM library_legacy_history LIMIT 1)')<>0 then
      begin
        // Old RecentChannels used SHA256(stream URL). Match the exact URL as a
        // full catalog streams in, including titles outside the preview window.
        // Keep the original legacy key so the same historical URL can still be
        // recognized in another playlist; no guessed title matching is used.
        var LegacyKeys,CurrentKeys:TArray<string>;
        SetLength(LegacyKeys,Length(Entries)); SetLength(CurrentKeys,Length(Entries));
        for var I:=0 to High(Entries) do
        begin
          if Items[I].StreamURL<>'' then LegacyKeys[I]:=THashSHA2.GetHashString(Items[I].StreamURL);
          CurrentKeys[I]:=Entries[I].ItemKey;
        end;
        Database.MapLegacyHistoryBatch(LegacyKeys,CurrentKeys);
      end;
      Database.Connection.Commit;
    except Database.Connection.Rollback; raise; end;
  finally Root.Free; end;
end;

function ReadLibraryLocator(const Scope,ItemKey:string;out Locator:TLibraryLocator;
  const Cancel:TFunc<Boolean>):Boolean;
begin
  Result := False; Locator := Default(TLibraryLocator);
  var Database := TLibraryDatabase.Create(Cancel);
  try
    EnsureLocatorSchema(Database);
    var Query := Database.Connection.Prepare('SELECT p.payload,l.ordinal,i.title,i.kind,i.provider_id,i.provider_tmdb_id,i.canonical_key FROM playback_locators l '+
      'JOIN locator_pages p ON p.page_key=l.page_key AND p.source_key=l.source_key '+
      'JOIN items i ON i.item_key=l.item_key AND i.source_key=l.source_key '+
      'WHERE l.source_key=?1 AND l.item_key=?2 AND i.missing=0');
    try
      Query.BindText(1,Scope); Query.BindText(2,ItemKey);
      if not Query.Step then Exit;
      var Payload := Query.ColumnText(0); var Index := Query.ColumnInt64(1);
      if Length(Payload)>MaxLocatorPageBytes*2 then Exit;
      var Bytes := ProtectIPTVData(TNetEncoding.Base64.DecodeStringToBytes(Payload),False,MaxLocatorPageBytes);
      if Length(Bytes)=0 then Exit;
      var Root := TJSONObject.ParseJSONValue(TEncoding.UTF8.GetString(Bytes));
      try
        if not (Root is TJSONObject) or (Root.GetValue<string>('source','')<>Scope) then Exit;
        var Rows := Root.FindValue('rows');
        if not (Rows is TJSONArray) or (Index<0) or (Index>=TJSONArray(Rows).Count) then Exit;
        var Row := TJSONArray(Rows).Items[Integer(Index)];
        if Row.GetValue<string>('key','')<>ItemKey then Exit;
        // A committed metadata batch can precede its locator batch. Never pair
        // a recycled provider ID with an older sealed playback URL.
        Locator.Title:=Row.GetValue<string>('title','');
        Locator.Kind:=Row.GetValue<string>('kind','');
        Locator.ProviderID:=Row.GetValue<string>('provider','');
        Locator.ProviderTMDBID:=Row.GetValue<Integer>('tmdb',0);
        Locator.CanonicalKey:=Query.ColumnText(6);
        if (Locator.Title<>Query.ColumnText(2)) or (Locator.Kind<>Query.ColumnText(3)) or
          (Locator.ProviderID<>Query.ColumnText(4)) or (Locator.ProviderTMDBID<>Query.ColumnInt64(5)) then Exit;
        Locator.SourceKey := Scope; Locator.ItemKey := ItemKey;
        Locator.URL := Row.GetValue<string>('url','');
        Locator.Portal := Root.GetValue<string>('portal',''); Locator.MAC := Root.GetValue<string>('mac','');
        var Options := Row.FindValue('options');
        if Options is TJSONArray then
        begin
          SetLength(Locator.Options,TJSONArray(Options).Count);
          if Length(Locator.Options)>16 then Exit;
          for var I:=0 to High(Locator.Options) do Locator.Options[I] := TJSONArray(Options).Items[I].Value;
        end;
        Result := Locator.URL<>'';
      finally Root.Free; end;
    finally Query.Free; end;
  finally Database.Free; end;
end;

function LibraryEntryStillMatches(const Expected,Current:TLibraryEntry):Boolean;
begin
  Result:=(Expected.SourceKey=Current.SourceKey) and (Expected.ItemKey=Current.ItemKey) and
    (Expected.Kind=Current.Kind) and SameText(Trim(Expected.Title),Trim(Current.Title)) and
    not Current.Missing;
  if Result and (Expected.CanonicalKey<>'') and (Current.CanonicalKey<>'') and
    (Expected.IdentityConfidence>=2) and (Current.IdentityConfidence>=2) then
    Result:=Expected.CanonicalKey=Current.CanonicalKey;
end;

function ReadVerifiedLibraryLocator(const Expected:TLibraryEntry;
  out Current:TLibraryEntry;out Locator:TLibraryLocator;const Cancel:TFunc<Boolean>):Boolean;
begin
  Result:=False; Current:=Default(TLibraryEntry); Locator:=Default(TLibraryLocator);
  if not ReadLibraryLocator(Expected.SourceKey,Expected.ItemKey,Locator,Cancel) then Exit;
  var Database:=TLibraryDatabase.Create(Cancel);
  try
    if not Database.FindItem(Expected.SourceKey,Expected.ItemKey,'default',Current) or
      not LibraryEntryStillMatches(Expected,Current) then Exit;
  finally Database.Free; end;
  Result:=(Current.Title=Locator.Title) and (Current.Kind=Locator.Kind) and
    (Current.ProviderID=Locator.ProviderID) and (Current.CanonicalKey=Locator.CanonicalKey);
end;

procedure CompactIPTVLibraryStorage;
begin
  try
    if not TFile.Exists(LibraryDatabasePath) then Exit;
    var Database := TLibraryDatabase.Create(nil);
    try
      EnsureLocatorSchema(Database);
      Database.Connection.SetTimeLimitMS(120000);
      Database.Connection.BeginWrite;
      try
        Database.Connection.Exec('DELETE FROM locator_pages WHERE NOT EXISTS(SELECT 1 FROM playback_locators l WHERE l.page_key=locator_pages.page_key)');
        Database.Connection.Commit;
      except Database.Connection.Rollback; raise; end;
      var PageSize := Database.Connection.ScalarInt64('PRAGMA page_size');
      var Pages := Database.Connection.ScalarInt64('PRAGMA page_count');
      var Free := Database.Connection.ScalarInt64('PRAGMA freelist_count');
      // Rewrite the file only when it would shrink by 32 MB and by a third.
      if (Free * PageSize >= 32 * 1024 * 1024) and (Free * 3 >= Pages) then
      begin
        Database.Connection.Exec('VACUUM');
        Database.Connection.Exec('PRAGMA wal_checkpoint(TRUNCATE)');
      end;
    finally
      Database.Free;
    end;
  except
    // Maintenance is best effort; a busy or locked library is left as is.
  end;
end;

function SyncLibrarySource(const Scope,Source,MAC:string;
  const Cancel:TFunc<Boolean>;const Progress:TProc<Int64>;ForcePlaylist:Boolean):TIPTVCatalogSyncResult;
begin
  Result := Default(TIPTVCatalogSyncResult);
  var Database := TLibraryDatabase.Create(Cancel);
  var Token := ''; var Count:Int64 := 0;
  try
    Token := Database.BeginSnapshot(Scope,'');
    var Portal := ''; if MAC<>'' then Portal := Source;
    Result := SyncProviderCatalog(Source,MAC,'all',
      procedure(Batch:TArray<TIPTVCatalogItem>)
      begin
        var Rows:TArray<TLibraryEntry>; SetLength(Rows,Length(Batch));
        for var I:=0 to High(Batch) do Rows[I] := CatalogLibraryEntry(Scope,Batch[I]);
        // Commit bounded metadata batches; only successful EOF reconciles absence.
        Database.SaveBatch(Scope,Rows,Token);
        StoreLibraryLocators(Database,Scope,Rows,Batch,Portal,MAC);
        Inc(Count,Length(Rows)); if Assigned(Progress) then Progress(Count);
      end,Cancel,ForcePlaylist);
    if Assigned(Cancel) and Cancel() then begin Result.Complete := False; Result.Cancelled := True; end;
    // Episodes are imported lazily when a series is opened. A provider title
    // snapshot must not invalidate those separate, previously known records.
    if (MAC<>'') or Result.NativeXtream then
    begin
      var KeepSQL:='UPDATE items SET seen_token=?1 WHERE source_key=?2 AND (kind=''Episode''';
      if MAC<>'' then KeepSQL:=KeepSQL+' OR radio=1';
      KeepSQL:=KeepSQL+')';
      var KeepEpisodes := Database.Connection.Prepare(KeepSQL);
      try KeepEpisodes.BindText(1,Token); KeepEpisodes.BindText(2,Scope); KeepEpisodes.Execute;
      finally KeepEpisodes.Free; end;
    end;
    if (MAC<>'') or Result.NativeXtream then
      Database.FinishSnapshot(Scope,'',Token,Result.Complete,['Episode'])
    else Database.FinishSnapshot(Scope,'',Token,Result.Complete);
    Token := '';
    if Result.Complete then
      Database.Connection.Exec('DELETE FROM locator_pages WHERE NOT EXISTS(SELECT 1 FROM playback_locators l WHERE l.page_key=locator_pages.page_key)');
  except
    on E:ESQLiteError do
    begin
      Result.Complete := False;
      Result.Cancelled := Assigned(Cancel) and Cancel();
      if (E.Code and $FF)=13 then
        Result.Error := 'The library storage limit or disk capacity was reached. The unfinished batch was rolled back; existing user state and previous counts were retained.'
      else Result.Error := 'Library synchronization did not complete; existing user state was preserved.';
    end;
    on E:Exception do
    begin
      Result.Complete := False;
      Result.Cancelled := Assigned(Cancel) and Cancel();
      Result.Error := 'Library synchronization did not complete; existing user state was preserved.';
    end;
  end;
  Database.Free;
  // Cancellation also interrupts SQL. Release the run with a fresh, uncancelled
  // connection so a cancelled update can immediately be retried.
  if Token<>'' then
  begin
    Database := nil;
    try
      Database := TLibraryDatabase.Create;
      Database.FinishSnapshot(Scope,'',Token,False);
    except end;
    Database.Free;
  end;
  Result.Count := Count;
end;

end.
