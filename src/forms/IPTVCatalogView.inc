function IsCatalogCountSuffix(const Value:string):Boolean;
begin
  Result:=False;
  if Value='…' then Exit(True);
  if (Value='') or (Length(Value)>40) then Exit;
  var S:=Value;
  if S[1]='~' then Delete(S,1,1);
  if (S<>'') and (S[Length(S)]='+') then Delete(S,Length(S),1);
  var Digits:='';
  for var C in S do
    if CharInSet(C,['0'..'9']) then Digits:=Digits+C
    else if not CharInSet(C,[',','.',' ']) and (C<>#$066C) then Exit;
  var Number:Int64;
  Result:=(Digits<>'') and TryStrToInt64(Digits,Number) and (Number>=0);
end;

function ChannelFromLibraryEntry(const Entry:TLibraryEntry;VirtualIndex:Integer;VariantCount:Integer=1):TIPTVChannel;
begin
  Result:=TIPTVChannel.Create;
  try
          Result.Indexed:=True; Result.VirtualIndex:=VirtualIndex; Result.LibraryEntry:=Entry;
          Result.GroupedVariantCount:=Max(1,VariantCount);
          Result.Name:=Entry.Title; Result.Group:=Entry.Group; Result.MediaKind:=Entry.Kind;
          Result.ProviderID:=Entry.ProviderID; Result.FavoriteKey:=Entry.ItemKey; Result.HistoryKey:=Entry.ItemKey;
          Result.IsFavorite:=Entry.Favorite; Result.SeriesKey:=Entry.SeriesKey;
          Result.SeasonNumber:=Entry.SeasonNumber; Result.EpisodeNumber:=Entry.EpisodeNumber;
          Result.ProviderTMDBID:=Entry.TMDBID; Result.ProviderYear:=Entry.Year;
          Result.LogoUrl:=Entry.Artwork; Result.ArtworkPrimary:=Entry.Artwork; Result.ArtworkCandidates:=Copy(Entry.ArtworkCandidates);
          Result.Rating:=Entry.Rating; Result.RatingSource:=Entry.RatingSource; Result.Synopsis:=Entry.Synopsis;
          Result.TvgId:=Entry.TvgID; Result.ContainerExtension:=Entry.ContainerExtension;
          Result.Capabilities:=Entry.Capabilities; Result.PlaybackOptions:=Copy(Entry.PlaybackOptions);
          var Sep:=Pos(#0,Entry.CategoryKey);
          if Sep>0 then Result.ProviderCategoryID:=Copy(Entry.CategoryKey,Sep+1,MaxInt);
  except Result.Free; raise; end;
end;

{ UI adapter for the SQL catalog. The renderer/DFM are unchanged. Only a bounded
  set of page objects exists; missing viewport rows never issue synchronous I/O. }
constructor TIPTVChannelView.Create;
begin inherited; FItems:=TList<TIPTVChannel>.Create; end;
destructor TIPTVChannelView.Destroy;
begin FFetch:=nil; FItems.Free; inherited; end;
function TIPTVChannelView.GetCount:Integer;
begin if FVirtual then Result:=FTotal else Result:=FItems.Count; end;
function TIPTVChannelView.GetItem(Index:Integer):TIPTVChannel;
begin
  if (Index<0) or (Index>=Count) then raise EArgumentOutOfRangeException.Create('Catalog index');
  if FVirtual then Result:=FFetch(Index) else Result:=FItems[Index];
end;
procedure TIPTVChannelView.Clear;
begin FVirtual:=False; FTotal:=0; FFetch:=nil; FItems.Clear; end;
procedure TIPTVChannelView.Add(Value:TIPTVChannel);
begin FItems.Add(Value); end;
procedure TIPTVChannelView.AddRange(const Values:TEnumerable<TIPTVChannel>);
begin FItems.AddRange(Values); end;
procedure TIPTVChannelView.AddRange(const Values:TArray<TIPTVChannel>);
begin FItems.AddRange(Values); end;
procedure TIPTVChannelView.Insert(Index:Integer;Value:TIPTVChannel);
begin FItems.Insert(Index,Value); end;
procedure TIPTVChannelView.Sort(const Comparer:IComparer<TIPTVChannel>);
begin FItems.Sort(Comparer); end;
function TIPTVChannelView.IndexOf(Value:TIPTVChannel):Integer;
begin
  // Value may be an anchor captured before a page was evicted. Compare addresses
  // against live residents first; never dereference the caller's stale pointer.
  Result:=FItems.IndexOf(Value);
  if FVirtual and (Result>=0) then Result:=FItems[Result].VirtualIndex;
end;
function TIPTVChannelView.ToArray:TArray<TIPTVChannel>;
begin Result:=FItems.ToArray; end;
function TIPTVChannelView.GetEnumerator:TList<TIPTVChannel>.TEnumerator;
begin Result:=FItems.GetEnumerator; end;
procedure TIPTVChannelView.SetVirtual(Total:Integer;const Fetch:TFunc<Integer,TIPTVChannel>);
begin if not FVirtual then FItems.Clear; FVirtual:=True; FTotal:=Max(0,Total); FFetch:=Fetch; end;
procedure TIPTVChannelView.SetResidents(const Values:TArray<TIPTVChannel>);
begin FItems.Clear; FItems.AddRange(Values); end;
constructor TIndexedChannelPage.Create;
begin inherited; Rows:=TObjectList<TIPTVChannel>.Create(True); end;
destructor TIndexedChannelPage.Destroy;
begin Rows.Free; inherited; end;

// A copy of the last watched entry: its row leaves with the page of the history.
function TFrmIPTV.KeptFeature:TIPTVChannel;
begin
  Result:=nil;
  if Assigned(FKeptFeature) and (FKeptScope=CurrentSourceKey+#0+FCoreProfile) and ChannelPermitted(FKeptFeature) then
    Result:=FKeptFeature;
end;

// Newest first, each title once. Home shows these at once and asks the library
// behind them, instead of standing still until it has answered.
procedure TFrmIPTV.KeepHomeEntry(const Entry:TLibraryEntry);
begin
  var Scope:=Entry.SourceKey+#0+FCoreProfile;
  if FHomeKeptScope<>Scope then begin FHomeKept:=nil; FHomeKeptScope:=Scope; end;
  var Rows:TArray<TLibraryEntry>:=[Entry];
  for var Row in FHomeKept do
    if (Row.ItemKey<>Entry.ItemKey) and (Length(Rows)<48) then Rows:=Rows+[Row];
  FHomeKept:=Rows;
  var Feature:=ChannelFromLibraryEntry(Entry,0);
  if (FFeaturedChannel<>nil) and (FFeaturedChannel=FKeptFeature) then FFeaturedChannel:=Feature;
  FreeAndNil(FKeptFeature); FKeptFeature:=Feature; FKeptScope:=Scope;
end;

function TFrmIPTV.SeedHome:Boolean;
begin
  Result:=False;
  if (FHomeKeptScope<>CurrentSourceKey+#0+FCoreProfile) or (Length(FHomeKept)=0) then Exit;
  var Slot:=TIndexedChannelPage.Create;
  for var Row in FHomeKept do
    if FChannelPolicy.MayAccessCached(Row.CategoryKey) then
      Slot.Rows.Add(ChannelFromLibraryEntry(Row,Slot.Rows.Count));
  Result:=Slot.Rows.Count>0;
  if not Result then begin Slot.Free; Exit; end;
  Slot.LastUse:=GetTickCount64;
  FIndexedPages.AddOrSetValue(0,Slot);
  FIndexedReplaceFirstPage:=True;
end;

// The library may still be busy writing: what was just played is not lost
// from Home because the answer is older than it.
function TFrmIPTV.WithUnsaved(const Rows:TArray<TLibraryEntry>):TArray<TLibraryEntry>;
begin
  if Length(FHomeUnsaved)=0 then Exit(Rows);
  Result:=nil;
  for var Row in FHomeUnsaved do
    if (Row.SourceKey=CurrentSourceKey) and FChannelPolicy.MayAccessCached(Row.CategoryKey) then Result:=Result+[Row];
  for var Row in Rows do
  begin
    var Twice:=False;
    for var Other in FHomeUnsaved do Twice:=Twice or (Other.ItemKey=Row.ItemKey);
    if not Twice then Result:=Result+[Row];
  end;
end;

procedure TFrmIPTV.ResetIndexedView;
begin
  Inc(FIndexedEpoch); FIndexedCounting:=False; FIndexedSelectionPending:=False;
  FIndexedCountAttempts:=0; FIndexedCountRetryAt:=0;
  if Assigned(FIndexedRetryTimer) then FIndexedRetryTimer.Enabled:=False;
  if Assigned(FIndexedPlaceholder) then FIndexedPlaceholder.Name:=Translate('Loading...');
  CancelIPTVTasks('catalog:'+UIntToStr(NativeUInt(Self))+':view:');
  if Assigned(FFilteredChannels) and FFilteredChannels.Virtual then FFilteredChannels.Clear;
  // No callback retains a row pointer. Selections are looked up by epoch/index/key.
  if Assigned(FIndexedPages) then
  begin
    for var Pair in FIndexedPages do
      for var Ch in Pair.Value.Rows do
      begin
        if Assigned(FArtworkRendered) then FArtworkRendered.Remove(Ch);
        if FFeaturedChannel=Ch then FFeaturedChannel:=nil;
      end;
    FIndexedPages.Clear;
  end;
  if Assigned(FIndexedCursors) then FIndexedCursors.Clear;
  if Assigned(FIndexedPending) then FIndexedPending.Clear;
  if Assigned(FIndexedRetry) then FIndexedRetry.Clear;
  if Assigned(FIndexedFailures) then FIndexedFailures.Clear;
  FIndexedQueryKey:=''; FIndexedAppliedKey:=''; FIndexedReplaceFirstPage:=False;
end;

procedure TFrmIPTV.FreezeHomeSwap;
begin
  if FHomeSwapFrozen or FClosingForm or not HandleAllocated or not Visible or
     not Assigned(FStudioSurface) or not FStudioSurface.Visible then Exit;
  // Freeze the whole window: a frozen surface alone stops clipping and the
  // controls behind it paint through for a frame.
  SendMessage(Handle, WM_SETREDRAW, 0, 0);
  FHomeSwapFrozen := True;
  // Safety: never keep the window frozen if the first page is late or fails.
  if FHomeSwapTimer = nil then
  begin
    FHomeSwapTimer := TTimer.Create(Self);
    FHomeSwapTimer.OnTimer := ThawHomeSwap;
  end;
  FHomeSwapTimer.Enabled := False;
  FHomeSwapTimer.Interval := 500;
  FHomeSwapTimer.Enabled := True;
end;

procedure TFrmIPTV.TryThawHomeSwap;
begin
  if FOpening and not FIndexedCounting and ((FFilteredChannels.Count=0) or FIndexedPages.ContainsKey(0)) then FinishOpening(nil);
  // Paint once the count and the first page agree, never an interim empty grid.
  if FHomeSwapFrozen and not FIndexedCounting and
     ((FFilteredChannels.Count=0) or FIndexedPages.ContainsKey(0)) then ThawHomeSwap(nil);
end;

procedure TFrmIPTV.ThawHomeSwap(Sender:TObject);
begin
  if Assigned(FHomeSwapTimer) then FHomeSwapTimer.Enabled := False;
  if not FHomeSwapFrozen then Exit;
  FHomeSwapFrozen := False;
  if HandleAllocated then
  begin
    SendMessage(Handle, WM_SETREDRAW, 1, 0);
    RedrawWindow(Handle, nil, 0, RDW_ERASE or RDW_FRAME or RDW_INVALIDATE or
      RDW_ALLCHILDREN or RDW_UPDATENOW);
  end;
end;

procedure TFrmIPTV.SoftResetIndexedView;
begin
  // Owner report: Home flickered (hero hidden, cards cleared, posters redrawn)
  // each time the identical Home query was re-applied after a viewing/state
  // write. Keep page 0 resident until its replacement arrives; deeper pages
  // may have shifted, so they are dropped and refetched on demand.
  Inc(FIndexedEpoch); FIndexedCounting:=False; FIndexedSelectionPending:=False;
  FIndexedCountAttempts:=0; FIndexedCountRetryAt:=0;
  if Assigned(FIndexedRetryTimer) then FIndexedRetryTimer.Enabled:=False;
  CancelIPTVTasks('catalog:'+UIntToStr(NativeUInt(Self))+':view:');
  var Drop:=TList<Integer>.Create;
  try
    for var Pair in FIndexedPages do if Pair.Key<>0 then Drop.Add(Pair.Key);
    for var PageKey in Drop do
    begin
      for var Ch in FIndexedPages[PageKey].Rows do
      begin
        if Assigned(FArtworkRendered) then FArtworkRendered.Remove(Ch);
        if FFeaturedChannel=Ch then FFeaturedChannel:=nil;
      end;
      FIndexedPages.Remove(PageKey);
    end;
  finally Drop.Free; end;
  var First:TIndexedChannelPage;
  if FIndexedPages.TryGetValue(0,First) then FFilteredChannels.SetResidents(First.Rows.ToArray);
  FIndexedCursors.Clear; FIndexedPending.Clear; FIndexedRetry.Clear; FIndexedFailures.Clear;
  FIndexedReplaceFirstPage:=True;
end;

procedure TFrmIPTV.ScheduleIndexedRefresh(AutomaticSync:Boolean);
begin
  if FClosingForm or not Assigned(FIndexedRefreshTimer) or not IPTVSubsystemReady then Exit;
  FIndexedRefreshAuto:=FIndexedRefreshAuto or AutomaticSync;
  FIndexedRefreshTimer.Enabled:=False; FIndexedRefreshTimer.Enabled:=True;
end;
procedure TFrmIPTV.IndexedRefreshTick(Sender:TObject);
begin
  FIndexedRefreshTimer.Enabled:=False;
  var Auto:=FIndexedRefreshAuto; FIndexedRefreshAuto:=False;
  if FClosingForm or not IPTVSubsystemReady then Exit;
  // Save only the compatibility preview, and never race it against reconciliation.
  if FLibrarySyncToken=nil then
    if (FSaveTimer<>nil) and FSaveTimer.Enabled then FSaveAgain:=True else PersistLibraryIndex(False);
  RefreshIndexedCatalog(Auto);
end;

procedure TFrmIPTV.RefreshIndexedCatalog(AutomaticSync:Boolean);
begin
  if FClosingForm or not IPTVSubsystemReady then Exit;
  var Scope:=CurrentSourceKey;
  if Scope='' then Exit;
  var Alive: TFunc<Boolean> := FLogoWindowAlive; var Generation:=FPreviewGeneration;
  var Profile:=IPTVActiveProfile; var IniPath:=GetIniPath;
  var Key:='catalog:'+UIntToStr(NativeUInt(Self))+':summary:';
  CancelIPTVTasks(Key);
  var Work:=RequestCatalogCategories(Key+TGUID.NewGuid.ToString,Scope,Alive,
    procedure(Rows:TArray<TLibraryCategory>;TitleComplete:Boolean;ErrorText:string)
    begin
      if (Generation<>FPreviewGeneration) or (Scope<>CurrentSourceKey) or (Profile<>IPTVActiveProfile) then Exit;
      if ErrorText<>'' then begin FCoreStatus:=ErrorText; FinishOpening(nil); Exit; end;
      FIndexedCategories:=Rows; FIndexedScope:=Scope;
      FIndexedAvailable:=(Length(Rows)>0) or TitleComplete;
      // Native provider paging stays usable until the entire title snapshot is ready.
      var CardsReady:=True;
      for var Row in Rows do CardsReady:=CardsReady and Row.CardMetadataReady;
      if FStalkerPortal<>'' then FIndexedAvailable:=TitleComplete and CardsReady;
      if FIndexedAvailable then
      begin
        // Indexed catalogues (Xtream API, synced libraries) keep FChannels
        // empty: the window title is refreshed once the catalogue exists.
        if Assigned(FProfilePicture) then UpdateSidebarProfile;
        RebuildCategories;
        // Count changes invalidate a page snapshot, never reuse an older cursor.
        FIndexedKeepPosition:=FFilteredChannels.Virtual; FIndexedQueryKey:=''; FilterChannels;
      end
      // Home and the favourites read the library even before it is complete.
      else if FSection in [0,4] then begin FIndexedQueryKey:=''; FilterChannels; end;
      if Length(Rows)=0 then FinishOpening(nil); // nothing was watched here yet
      var NeedsSync:=Length(Rows)=0;
      for var Row in Rows do
        // Native-provider episodes are deliberately loaded per series. Their
        // partial state must not repeatedly trigger a full title-catalog sync.
        if (Row.Kind<>'Episode') or (not FXtreamTyped and (FStalkerPortal='')) then
          NeedsSync:=NeedsSync or not Row.Complete or not Row.CardMetadataReady or Row.Stale or
            (Row.LastCompleteUTC<DateTimeToUnix(TTimeZone.Local.ToUniversalTime(Now),True)-3600);
      if AutomaticSync and not FCatalogPreview and not FCachePreparing and (FRequest=nil) and (FStalkerPortal='') and NeedsSync and (FIndexedAutoSyncScope<>Scope) and
         (FLibrarySyncToken=nil) and ((FLastM3USource<>'') or (FStalkerPortal<>'')) then
      begin FIndexedAutoSyncScope:=Scope; SyncCurrentLibrary(True); end;
    end,IniPath,Profile);
  if Work=nil then FCoreStatus:=IPTVText('Catalog refresh is waiting for a background slot.',
    'تحديث الكتالوج ينتظر مكانًا في طابور الخلفية.');
end;

function CatalogCountLabel(const Count:TLibraryCatalogCount):string;
begin
  if Count.TotalCount>=0 then
  begin
    Result:=FormatFloat('#,##0',Count.TotalCount);
    if Count.Stale then Result:='~'+Result;
  end
  else if Count.CachedCount>0 then Result:=FormatFloat('#,##0',Count.CachedCount)+'+'
  else Result:='…';
end;

function TFrmIPTV.IndexedCountCaption(const Kind,Group,Caption:string):string;
begin
  Result:=Caption;
  var Count:TLibraryCatalogCount;
  if FIndexedCounts.TryGetValue(Kind+#9+Group,Count) then Result:=Caption+' ('+CatalogCountLabel(Count)+')';
end;

procedure TFrmIPTV.RebuildIndexedCategories;
  procedure Accumulate(const Key:string;const Row:TLibraryCategory);
  begin
    var Count:TLibraryCatalogCount;
    if not FIndexedCounts.TryGetValue(Key,Count) then
    begin Count:=Default(TLibraryCatalogCount); Count.Complete:=True; end;
    Inc(Count.CachedCount,Row.CachedCount);
    if (Row.TotalCount<0) or (Count.TotalCount<0) then Count.TotalCount:=-1
    else Inc(Count.TotalCount,Row.TotalCount);
    Count.Complete:=Count.Complete and Row.Complete; Count.Stale:=Count.Stale or Row.Stale;
    FIndexedCounts.AddOrSetValue(Key,Count);
  end;
begin
  var FlatSeries:=not FXtreamTyped and (FStalkerPortal='');
  var PreviousID:NativeInt:=2; var PreviousGroup:='';
  if lstCategories.ItemIndex>=0 then PreviousID:=NativeInt(lstCategories.Items.Objects[lstCategories.ItemIndex]);
  if (PreviousID>=6) and (PreviousID-6<FCategories.Count) then PreviousGroup:=FCategories[PreviousID-6];
  var Groups:=TDictionary<string,Int64>.Create;
  try
    FCategories.Clear; FSectionGroups.Clear; FIndexedCounts.Clear;
    FCatalogLive:=0; FCatalogMovies:=0; FCatalogSeries:=0;
    var All:=Default(TLibraryCatalogCount); All.Complete:=True;
    for var Row in FIndexedCategories do
    begin
      if not FChannelPolicy.MayAccessCached(Row.CategoryKey) or ((Row.Kind='Episode') and not FlatSeries) then Continue;
      var DisplayKind:=Row.Kind; if DisplayKind='Episode' then DisplayKind:='Series';
      Accumulate(#9,Row); Accumulate(DisplayKind+#9,Row);
      if Row.Title<>'' then begin Accumulate(#9+Row.Title,Row); Accumulate(DisplayKind+#9+Row.Title,Row); end;
      var N:=Row.CachedCount;
      if Row.TotalCount>=0 then N:=Row.TotalCount;
      N:=Min(N,High(Integer));
      if Row.Kind='Live TV' then Inc(FCatalogLive,Integer(N))
      else if Row.Kind='Movies / VOD' then Inc(FCatalogMovies,Integer(N))
      else if DisplayKind='Series' then Inc(FCatalogSeries,Integer(N));
      Inc(All.CachedCount,Row.CachedCount);
      if (Row.TotalCount<0) or (All.TotalCount<0) then All.TotalCount:=-1
      else Inc(All.TotalCount,Row.TotalCount);
      All.Stale:=All.Stale or Row.Stale; All.Complete:=All.Complete and Row.Complete;
      if Row.Title='' then Continue;
      var Existing:Int64:=0; Groups.TryGetValue(Row.Title,Existing);
      Groups.AddOrSetValue(Row.Title,Existing+N);
      var K:=DisplayKind+#9+Row.Title; var SectionCount:Integer:=0;
      FSectionGroups.TryGetValue(K,SectionCount);
      FSectionGroups.AddOrSetValue(K,Integer(Min(Int64(High(Integer)),SectionCount+N)));
    end;
    for var Pair in Groups do FCategories.AddObject(Pair.Key,TObject(NativeInt(Min(Pair.Value,High(Integer)))));
    FCategories.Sort;
    if Assigned(FLibraryCount) then FLibraryCount.Caption:=CatalogCountLabel(All);
  finally Groups.Free; end;
  lstCategories.Items.BeginUpdate;
  try
    lstCategories.Items.Clear;
    lstCategories.Items.AddObject(Translate('Favorites'),TObject(1));
    lstCategories.Items.AddObject(IndexedCountCaption('','',Translate('All Channels')),TObject(2));
    for var Kind in TArray<string>.Create('Live TV','Movies / VOD','Series') do
    begin
      var ID:=3; if Kind='Movies / VOD' then ID:=4 else if Kind='Series' then ID:=5;
      lstCategories.Items.AddObject(IndexedCountCaption(Kind,'',Translate(Kind)),TObject(NativeInt(ID)));
    end;
    for var I:=0 to FCategories.Count-1 do
      lstCategories.Items.AddObject(IndexedCountCaption('',FCategories[I],FCategories[I]),TObject(NativeInt(I+6)));
  finally lstCategories.Items.EndUpdate; end;
  if PreviousGroup<>'' then
  begin
    var I:=FCategories.IndexOf(PreviousGroup); if I>=0 then PreviousID:=I+6 else PreviousID:=2;
  end;
  if (PreviousID=2) and (FSection in [1,2,3]) then PreviousID:=FSection+2;
  lstCategories.ItemIndex:=lstCategories.Items.IndexOfObject(TObject(PreviousID));
  if lstCategories.ItemIndex<0 then lstCategories.ItemIndex:=1;
  lstCategories.UpdateScroll;
  if Assigned(FVisibleCategories) then FindCategory(nil);
  if Assigned(FStudioSurface) then FStudioSurface.CatalogChanged;
end;

function TFrmIPTV.StartIndexedView:Boolean;
begin
  Result:=False;
  if (not FIndexedAvailable and not ((FSection in [0,4]) and (Length(FIndexedCategories)>0))) or
     (FIndexedScope<>CurrentSourceKey) or not (FSection in [0,1,2,3,4]) or
     // The history is on this computer: Home does not wait for the portal with it.
     (FCatalogPreview and (FSection<>0)) or not IPTVSubsystemReady then Exit;
  Result:=True; UpdateLibraryFilterMode;
  var Query:=Default(TLibraryCatalogQuery);
  Query.Scope:=FIndexedScope; Query.ProfileID:=IPTVActiveProfile;
  FCoreProfile:=Query.ProfileID; Query.Limit:=150; Query.Mode:=lmSearch;
  case FSection of
    1:Query.Kind:='Live TV';
    2:Query.Kind:='Movies / VOD';
    3:Query.Kind:='Series';
    4:Query.Mode:=lmFavorites;
    0:if FHomeFavoritesOnly then Query.Mode:=lmFavorites else Query.Mode:=lmHistory;
  end;
  var FlatSeries:=(FSection=3) and not FXtreamTyped and (FStalkerPortal='');
  if FlatSeries then Query.Kind:='';
  if FRadioOnly then begin Query.Mode:=lmRadio;Query.Kind:='Live TV';end;
  Query.GroupChannels:=FGroupLiveChannels and (Query.Kind='Live TV');
  Query.Search:=Copy(Trim(edtSearch.Text),1,256);
  if Assigned(FSort) and (FSection<>0) then Query.Sort:=FSort.ItemIndex;
  if (FSection=0) and (Query.Search<>'') then Query.Mode:=lmSearch;
  if Assigned(FQuality) and (FQuality.ItemIndex>0) then
    if FRatingMode then Query.MinRating:=9-FQuality.ItemIndex
    else Query.QualityRank:=6-FQuality.ItemIndex;
  var Group:=''; var Category:NativeInt:=2;
  if lstCategories.ItemIndex>=0 then Category:=NativeInt(lstCategories.Items.Objects[lstCategories.ItemIndex]);
  if (Category>=6) and (Category-6<FCategories.Count) then Group:=FCategories[Category-6];
  var Allowed:=TList<string>.Create;
  var Seen:=TDictionary<string,Boolean>.Create;
  try
    for var Row in FIndexedCategories do
      if ((Query.Kind='') or (Row.Kind=Query.Kind)) and
         ((Group='') or (Row.Title=Group)) and
         (not FlatSeries or (Row.Kind='Series') or (Row.Kind='Episode')) and
         ((Row.Kind<>'Episode') or FlatSeries or (FSection in [0,4])) and
         FChannelPolicy.MayAccessCached(Row.CategoryKey) then
        if not Seen.ContainsKey(Row.CategoryKey) then begin Seen.Add(Row.CategoryKey,True); Allowed.Add(Row.CategoryKey); end;
    Query.AllowedCategories:=Allowed.ToArray; Query.RestrictCategories:=True;
    if Allowed.Count=1 then
    begin Query.ExactCategory:=True; Query.CategoryKey:=Allowed[0]; end;
  finally Seen.Free; Allowed.Free; end;
  var K:=Query.Scope+#0+Query.ProfileID+#0+Query.Kind+#0+Group+#0+Query.Search+#0+
    IntToStr(Query.Sort)+#0+IntToStr(Ord(Query.Mode))+#0+FloatToStr(Query.MinRating)+#0+
    IntToStr(Query.QualityRank)+#0+IntToStr(Ord(Query.GroupChannels))+#0+String.Join(#9,Query.AllowedCategories);
  if (K=FIndexedQueryKey) and FFilteredChannels.Virtual and not FPolicyDirty then Exit;
  var KeepPosition:=FIndexedKeepPosition; FIndexedKeepPosition:=False;
  var Anchor:=0; if KeepPosition and Assigned(FStudioSurface) then Anchor:=FStudioSurface.FFirstItem;
  var Soft:=(K=FIndexedAppliedKey) and FFilteredChannels.Virtual and not FPolicyDirty and
    FHomeHistory and (FSection=0) and FIndexedPages.ContainsKey(0);
  // Owner: Home emptied, showed "Loading..." cards and refilled when the
  // library moved from the quick list to the full index. Keep the visible
  // Home painted until the index has its first page, then paint once. The
  // same holds when the history query changes as more catalogue is indexed.
  var PlainHome:=(FSection=0) and (Query.Mode=lmHistory) and (Query.Search='') and
    (Query.MinRating=0) and (Query.QualityRank=0);
  var CanSeed:=PlainHome and not Soft and (Length(FHomeKept)>0) and
    (FHomeKeptScope=CurrentSourceKey+#0+FCoreProfile);
  if PlainHome and not Soft and not CanSeed and
     (FFilteredChannels.Count>0) and (not FFilteredChannels.Virtual or
     ((FIndexedQuery.Mode=lmHistory) and (FIndexedQuery.Search=''))) then FreezeHomeSwap;
  if Soft then begin SoftResetIndexedView; KeepPosition:=True; Anchor:=0; end
  else ResetIndexedView;
  var Seeded:=CanSeed and SeedHome;
  FHomeWhole:=False;
  FPolicyDirty:=False; FIndexedQueryKey:=K; FIndexedAppliedKey:=K; FIndexedQuery:=Query;
  var PreviousCount:=FIndexedCount;
  FIndexedCount:=Default(TLibraryCatalogCount); FIndexedCount.TotalCount:=-1;
  // No-filter counts are already cached independently of image/page requests.
  if (Query.Search='') and (Query.Mode=lmSearch) and (Query.MinRating=0) and (Query.QualityRank=0) then
  begin
    FIndexedCount.TotalCount:=0; FIndexedCount.Complete:=True;
    for var Row in FIndexedCategories do
      if ((Query.Kind='') or (Row.Kind=Query.Kind)) and ((Group='') or (Row.Title=Group)) and
         (not FlatSeries or (Row.Kind='Series') or (Row.Kind='Episode')) and
         FChannelPolicy.MayAccessCached(Row.CategoryKey) then
      begin
        Inc(FIndexedCount.CachedCount,Row.CachedCount);
        if (Row.TotalCount<0) or (FIndexedCount.TotalCount<0) then FIndexedCount.TotalCount:=-1
        else Inc(FIndexedCount.TotalCount,Row.TotalCount);
        FIndexedCount.Complete:=FIndexedCount.Complete and Row.Complete;
        FIndexedCount.Stale:=FIndexedCount.Stale or Row.Stale;
      end;
  end;
  if Query.GroupChannels then
  begin
    // Category summaries count raw provider rows. Keep them visible as raw
    // coverage, but never use them as the grouped virtual row count.
    FIndexedCount.RawCachedCount:=FIndexedCount.CachedCount;
    FIndexedCount.RawTotalCount:=FIndexedCount.TotalCount;
    FIndexedCount.CachedCount:=0;FIndexedCount.TotalCount:=-1;
    FIndexedCount.Grouped:=True;
  end;
  // Soft refresh: keep the visible row count until the fresh count arrives
  // (an interim 0 would blank the Home grid for a frame).
  if Soft then FIndexedCount:=PreviousCount;
  if Seeded then FIndexedCount.CachedCount:=FIndexedPages[0].Rows.Count;
  FHomeHistory:=(FSection=0) and (Query.Search=''); FHomeHistoryDirty:=False;
  if not Soft then FFeaturedChannel:=nil;
  if FHomeHistory and FHomeFavoritesOnly then FFeaturedChannel:=KeptFeature;
  if Seeded then FFeaturedChannel:=FIndexedPages[0].Rows[0];
  if Assigned(FHomeHero) and not Soft then
  begin
    FHomeHero.Hide; FRecentTab.Visible:=FHomeHistory; FFavoriteTab.Visible:=FHomeHistory;
    FRecentTab.IsAccent:=not FHomeFavoritesOnly; FFavoriteTab.IsAccent:=FHomeFavoritesOnly;
    FHomeEmpty.Hide;
  end;
  FIndexedPlaceholder.MediaKind:=Query.Kind; if FlatSeries then FIndexedPlaceholder.MediaKind:='Series';
  FFilteredChannels.SetVirtual(Integer(Min(FIndexedCount.CachedCount,High(Integer))),
    function(Index:Integer):TIPTVChannel begin Result:=IndexedChannelAt(Index); end);
  if Seeded then
  begin FFilteredChannels.SetResidents(FIndexedPages[0].Rows.ToArray); UpdateFeaturedDetails; end;
  FLastAppliedSection:=FSection; FLastAppliedCatIndex:=lstCategories.ItemIndex;
  FIndexedCounting:=True; PublishIndexedCount;
  if Assigned(FStudioSurface) then
  begin FStudioSurface.CatalogChanged(not KeepPosition); if KeepPosition then FStudioSurface.FFirstItem:=EnsureRange(Anchor,0,Max(0,FFilteredChannels.Count-1)); end;
  RequestIndexedCount;
  if FFilteredChannels.Count>0 then RequestIndexedPage(Anchor div 150);
end;

procedure TFrmIPTV.RequestIndexedCount;
begin
  if FClosingForm or not FFilteredChannels.Virtual or (FIndexedCountAttempts>=3) then Exit;
  Inc(FIndexedCountAttempts); FIndexedCountRetryAt:=0; FIndexedCounting:=True;
  var Epoch:=FIndexedEpoch; var Alive: TFunc<Boolean> := FLogoWindowAlive;
  var Query:=FIndexedQuery; var Key:=FIndexedQueryKey;
  var CountClock:=TStopwatch.StartNew;
  var Work:=RequestCatalogCount('catalog:'+UIntToStr(NativeUInt(Self))+':view:count:'+UIntToStr(Epoch),Query,Alive,
    procedure(Answer:TLibraryCatalogCount;ErrorText:string)
    begin
      if (Epoch<>FIndexedEpoch) or not FFilteredChannels.Virtual then Exit;
      FIndexedCounting:=False;
      if ErrorText<>'' then
      begin
        FCoreStatus:=ErrorText;
        if FIndexedCountAttempts<3 then FIndexedCountRetryAt:=GetTickCount64+1500;
        QueueIndexedRetry;
      end
      else FIndexedCount:=Answer;
      if (ErrorText='') and (Answer.CachedCount=0) and FHomeHistory and not FHomeFavoritesOnly and (Query.Mode=lmHistory) and
         (Length(FHomeUnsaved)=0) then KeepHomeShape(0,False);
      if FHomeWhole and FIndexedPages.ContainsKey(0) then
      begin
        FIndexedCount.CachedCount:=FIndexedPages[0].Rows.Count;
        if FIndexedCount.TotalCount>=0 then FIndexedCount.TotalCount:=FIndexedCount.CachedCount;
      end;
      PublishIndexedCount;
      if (ErrorText<>'') and (FIndexedCount.CachedCount=0) then FResultNumber.Caption:='—';
      TryThawHomeSwap; // an empty answer has no page to wait for
      MeasureEvent('catalog_count_ready','catalog'+#9+THashSHA2.GetHashString(Key),
        Integer(CountClock.ElapsedMilliseconds),FFilteredChannels.Count,Ord(ErrorText<>''),'request-to-label-ms');
      if FFilteredChannels.Count>0 then
      begin
        var First:=0; if Assigned(FStudioSurface) then First:=FStudioSurface.FFirstItem;
        RequestIndexedPage(First div 150);
      end;
    end);
  if Work=nil then
  begin
    FIndexedCounting:=False; FCoreStatus:=IPTVText('Catalog query queue is busy.','طابور استعلام الكتالوج مشغول.');
    MeasureEvent('catalog_count_error','catalog'+#9+THashSHA2.GetHashString(Key),0,0,1,'queue-busy');
    if FIndexedCountAttempts<3 then FIndexedCountRetryAt:=GetTickCount64+500;
    QueueIndexedRetry;
  end;
end;

procedure TFrmIPTV.QueueIndexedRetry;
begin
  if FClosingForm or not Assigned(FIndexedRetryTimer) or not FFilteredChannels.Virtual then Exit;
  FIndexedRetryTimer.Enabled:=(FIndexedCountRetryAt>0) or (FIndexedRetry.Count>0);
end;

procedure TFrmIPTV.IndexedRetryTick(Sender:TObject);
begin
  FIndexedRetryTimer.Enabled:=False;
  if FClosingForm or not FFilteredChannels.Virtual or not Showing then Exit;
  if (FIndexedCountRetryAt>0) and (GetTickCount64>=FIndexedCountRetryAt) then RequestIndexedCount;
  var First:=Max(0,lstChannels.TopIndex);
  if Assigned(FStudioSurface) and FStudioSurface.Visible then First:=Max(0,FStudioSurface.FFirstItem);
  var FirstPage:=First div 150;
  var Pages:=FIndexedRetry.Keys.ToArray;
  for var Page in Pages do
    // A failed off-screen request must not keep an idle timer running. A later
    // viewport visit can retry it, up to the same three-attempt generation cap.
    if (Page<FirstPage) or (Page>FirstPage+1) then FIndexedRetry.Remove(Page)
    else if GetTickCount64>=FIndexedRetry[Page] then
    begin FIndexedRetry.Remove(Page); RequestIndexedPage(Page); end;
  QueueIndexedRetry;
end;

procedure TFrmIPTV.IndexedPageFailed(Page:Integer;const ErrorText:string;Delay:Cardinal);
begin
  if Page=0 then begin ThawHomeSwap(nil); FinishOpening(nil); end;
  MeasureEvent('catalog_page_error','catalog'+#9+THashSHA2.GetHashString(FIndexedQueryKey),0,Page,1,'page-unavailable');
  var Failures:=0; FIndexedFailures.TryGetValue(Page,Failures); Inc(Failures);
  // Retry bookkeeping is bounded independently from the row cache.
  if FIndexedFailures.Count>=256 then FIndexedFailures.Clear;
  FIndexedFailures.AddOrSetValue(Page,Failures);
  if Failures<3 then FIndexedRetry.AddOrSetValue(Page,GetTickCount64+Delay)
  else
  begin
    FIndexedRetry.Remove(Page);
    FIndexedPlaceholder.Name:=IPTVText('Could not load catalog. Refresh to retry.','تعذر تحميل الكتالوج. اضغط تحديث لإعادة المحاولة.');
  end;
  if ErrorText<>'' then FCoreStatus:=ErrorText;
  QueueIndexedRetry;
  lstChannels.Invalidate; FLibraryGrid.Invalidate;
  if Assigned(FStudioSurface) then FStudioSurface.Invalidate;
end;

procedure TFrmIPTV.PublishIndexedCount;
begin
  if not FFilteredChannels.Virtual then Exit;
  FFilteredChannels.SetVirtual(Integer(Min(FIndexedCount.CachedCount,High(Integer))),
    function(Index:Integer):TIPTVChannel begin Result:=IndexedChannelAt(Index); end);
  FResultNumber.Caption:=CatalogCountLabel(FIndexedCount);
  if FIndexedCounting and (FIndexedCount.CachedCount=0) then FResultNumber.Caption:='…';
  FResultUnit.Caption:=IPTVText('items','عنصر');
  case FSection of
    1:FResultUnit.Caption:=IPTVText('Channels','قناة');
    2:FResultUnit.Caption:=IPTVText('Movies','فيلم');
    3:FResultUnit.Caption:=IPTVText('Series','مسلسل');
  end;
  if FIndexedCount.Grouped then
  begin
    var Raw:=FIndexedCount.RawTotalCount;var Suffix:='';
    if Raw<0 then begin Raw:=FIndexedCount.RawCachedCount;Suffix:='+';end;
    FResultUnit.Caption:=IPTVText('channels','قناة');
    // The streams behind them are a detail: under the mouse.
    FResultCountCard.Hint:=FormatFloat('#,##0',Raw)+Suffix+IPTVText(' source streams',' مصدر تشغيل');
    FResultCountCard.ShowHint:=True;
  end;
  lblChannelCount.Caption:=FResultNumber.Caption+' '+FResultUnit.Caption;
  lblChannelCount.Hide; FResultBadge.Show; FResultUnit.Show; LayoutResultCount;
  // Indexed catalogues keep FChannels empty: name the source in the title
  // once the first count is published (cheap: only while still generic).
  if Assigned(FProfilePicture) and (Caption=Translate('Streaming Services')) then UpdateSidebarProfile;
  lstChannels.Count:=FFilteredChannels.Count;
  if (lstChannels.ItemIndex<0) and (lstChannels.Count>0) then lstChannels.ItemIndex:=0;
  lstChannels.UpdateScroll; lstChannels.Invalidate;
  if Assigned(FHomeEmpty) then
  begin
    FHomeEmpty.Visible:=FHomeHistory and not FIndexedCounting and (FFilteredChannels.Count=0);
    if FHomeFavoritesOnly then FHomeEmpty.Caption:=Translate('No favorites yet')
    else FHomeEmpty.Caption:=Translate('No recently viewed channels');
  end;
  LayoutLibrary; if Assigned(FLibraryGrid) then FLibraryGrid.Invalidate;
  if Assigned(FStudioSurface) then FStudioSurface.CatalogChanged;
end;

function TFrmIPTV.IndexedChannelAt(Index:Integer):TIPTVChannel;
begin
  Result:=FIndexedPlaceholder;
  var Page:TIndexedChannelPage;
  if FIndexedPages.TryGetValue(Index div 150,Page) then
  begin
    Page.LastUse:=GetTickCount64;
    if Index mod 150<Page.Rows.Count then Result:=Page.Rows[Index mod 150];
  end
  else RequestIndexedPage(Index div 150);
end;

procedure TFrmIPTV.RequestIndexedPage(Page:Integer);
begin
  if FClosingForm or not FFilteredChannels.Virtual or (Page<0) or
     (FIndexedPages.ContainsKey(Page) and not ((Page=0) and FIndexedReplaceFirstPage)) or
     FIndexedPending.ContainsKey(Page) or (FIndexedPending.Count>=2) then Exit;
  var Failures:=0;
  if FIndexedFailures.TryGetValue(Page,Failures) and (Failures>=3) then Exit;
  var RetryAt:UInt64:=0;
  if FIndexedRetry.TryGetValue(Page,RetryAt) and (GetTickCount64<RetryAt) then Exit;
  var Query:=FIndexedQuery; Query.Offset:=Int64(Page)*150;
  FIndexedCursors.TryGetValue(Page,Query.Cursor);
  var Epoch:=FIndexedEpoch; var Alive: TFunc<Boolean> := FLogoWindowAlive;
  FIndexedPending.Add(Page,True);
  var PageClock:=TStopwatch.StartNew;
  var Work:=RequestCatalogPage('catalog:'+UIntToStr(NativeUInt(Self))+':view:page:'+UIntToStr(Epoch)+':'+IntToStr(Page),Query,Alive,
    procedure(Answer:TLibraryCatalogPage)
    begin
      if (Epoch<>FIndexedEpoch) or not FFilteredChannels.Virtual then Exit;
      FIndexedPending.Remove(Page);
      if Answer.ErrorText<>'' then
      begin IndexedPageFailed(Page,Answer.ErrorText,1500); Exit; end;
      FIndexedRetry.Remove(Page); FIndexedFailures.Remove(Page);
      var AtHome:=(Page=0) and FHomeHistory and not FHomeFavoritesOnly and (Query.Mode=lmHistory);
      if AtHome then
      begin
        if Length(FHomeUnsaved)>0 then begin Answer.Entries:=WithUnsaved(Answer.Entries); Answer.VariantCounts:=nil; end;
        FHomeWhole:=not Answer.HasMore;
      end;
      var Slot:=TIndexedChannelPage.Create;
      try
        for var RowIndex:=0 to High(Answer.Entries) do
        begin
          var Variants:=1;
          if RowIndex<Length(Answer.VariantCounts) then Variants:=Answer.VariantCounts[RowIndex];
          Slot.Rows.Add(ChannelFromLibraryEntry(Answer.Entries[RowIndex],Page*150+Slot.Rows.Count,Variants));
        end;
        Slot.LastUse:=GetTickCount64;
        while FIndexedPages.Count>=6 do
        begin
          var Victim:=-1; var Oldest:=High(UInt64);
          var SelectedPage:=lstChannels.ItemIndex div 150;
          for var Pair in FIndexedPages do
            if (Pair.Key<>SelectedPage) and (not FHomeHistory or (Pair.Key<>0)) and (Pair.Value.LastUse<Oldest) then
            begin Victim:=Pair.Key; Oldest:=Pair.Value.LastUse; end;
          if Victim<0 then Break;
          for var Row in FIndexedPages[Victim].Rows do
          begin
            if Assigned(FArtworkRendered) then FArtworkRendered.Remove(Row);
            if FFeaturedChannel=Row then FFeaturedChannel:=nil;
          end;
          FIndexedPages.Remove(Victim);
        end;
        var Replaced:TIndexedChannelPage;
        if FIndexedPages.TryGetValue(Page,Replaced) then
        begin
          // In-place refresh of the visible page: forget the old rows before they are freed.
          for var Row in Replaced.Rows do
          begin
            if Assigned(FArtworkRendered) then FArtworkRendered.Remove(Row);
            if FFeaturedChannel=Row then FFeaturedChannel:=nil;
          end;
          FIndexedPages.Remove(Page);
        end;
        if Page=0 then FIndexedReplaceFirstPage:=False;
        FIndexedPages.AddOrSetValue(Page,Slot); Slot:=nil;
      finally Slot.Free; end;
      if Answer.HasMore then FIndexedCursors.AddOrSetValue(Page+1,Answer.NextCursor);
      // Cursor storage is bounded too. Random seeks fall back to an indexed offset.
      if FIndexedCursors.Count>256 then
      begin FIndexedCursors.Clear; if Answer.HasMore then FIndexedCursors.AddOrSetValue(Page+1,Answer.NextCursor); end;
      var Residents:=TList<TIPTVChannel>.Create;
      try
        for var Pair in FIndexedPages do Residents.AddRange(Pair.Value.Rows);
        FFilteredChannels.SetResidents(Residents.ToArray);
      finally Residents.Free; end;
      if AtHome and (Query.Search='') then
        KeepHomeShape(Length(Answer.Entries),(Length(Answer.Entries)>0) and SameText(Answer.Entries[0].Kind,'Live TV'));
      if FHomeHistory and (Page=0) then
      begin
        var FirstPage:TIndexedChannelPage;
        // Beside the favourites the last watched one stays; a favourite is not it.
        if FHomeFavoritesOnly then FFeaturedChannel:=KeptFeature
        else if FIndexedPages.TryGetValue(0,FirstPage) and (FirstPage.Rows.Count>0) then
        begin
          FFeaturedChannel:=FirstPage.Rows[0];
          FreeAndNil(FKeptFeature); FKeptScope:=CurrentSourceKey+#0+FCoreProfile;
          FKeptFeature:=ChannelFromLibraryEntry(FFeaturedChannel.LibraryEntry,0,FFeaturedChannel.GroupedVariantCount);
          FHomeKept:=Copy(Answer.Entries,0,48); FHomeKeptScope:=FKeptScope;
          FHeroTitle.Caption:=FFeaturedChannel.Name;
          FHomeHero.Show; FHeroPlay.Show; FHeroArt.Show; UpdateFeaturedDetails;
        end
        else if Assigned(FHomeHero) then FHomeHero.Hide; // a soft refresh may empty the history

      end;
      lstChannels.Invalidate; FLibraryGrid.Invalidate;
      if Assigned(FStudioSurface) then FStudioSurface.Invalidate;
      if AtHome and FHomeWhole and (FIndexedCount.CachedCount<>FIndexedPages[0].Rows.Count) then
      begin
        FIndexedCount.CachedCount:=FIndexedPages[0].Rows.Count;
        PublishIndexedCount;
      end;
      if Page=0 then TryThawHomeSwap;
      UpdateChannelInfoPanel; ScheduleArtwork;
      MeasureEvent('catalog_page_ready','catalog'+#9+THashSHA2.GetHashString(FIndexedQueryKey),
        Integer(PageClock.ElapsedMilliseconds),Length(Answer.Entries),FIndexedPages.Count,'request-to-card-data-ms');
    end);
  if Work=nil then
  begin
    FIndexedPending.Remove(Page);
    IndexedPageFailed(Page,IPTVText('Catalog query queue is busy.','طابور استعلام الكتالوج مشغول.'),500);
  end;
end;

procedure TFrmIPTV.HydrateIndexedSelection(Channel:TIPTVChannel);
begin
  if FIndexedSelectionPending or not Channel.Indexed or (Channel.StreamUrl<>'') then Exit;
  FIndexedSelectionPending:=True;
  var Entry:=Channel.LibraryEntry; var Epoch:=FIndexedEpoch; var Index:=Channel.VirtualIndex;
  var Alive: TFunc<Boolean> := FLogoWindowAlive;
  var Work:=ScheduleIPTVTask('catalog:'+UIntToStr(NativeUInt(Self))+':view:selection:'+TGUID.NewGuid.ToString,tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Locator:TLibraryLocator; var Current:TLibraryEntry; var OK:=False;
      try OK:=ReadVerifiedLibraryLocator(Entry,Current,Locator,function:Boolean begin Result:=Cancel.Cancelled; end); except end;
      if Cancel.Cancelled then Exit;
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if not Alive() or (Epoch<>FIndexedEpoch) then Exit;
        FIndexedSelectionPending:=False;
        if not OK or (Index>=FFilteredChannels.Count) then Exit;
        var Ch:=IndexedChannelAt(Index);
        if (Ch=FIndexedPlaceholder) or (Ch.LibraryEntry.ItemKey<>Entry.ItemKey) then Exit;
        Ch.StreamUrl:=Locator.URL; Ch.PlaybackOptions:=Copy(Locator.Options);
        if lstChannels.ItemIndex=Index then UpdateChannelInfoPanel;
      end));
    end);
  if Work=nil then FIndexedSelectionPending:=False;
end;

procedure TFrmIPTV.LoadIndexedFavorites(const Keys:TArray<string>);
begin
  if Length(Keys)=0 then Exit;
  Inc(FFavoritesEpoch); var Epoch:=FFavoritesEpoch;
  var Alive: TFunc<Boolean> := FLogoWindowAlive; var Scope:=CurrentSourceKey; var Profile:=IPTVActiveProfile;
  var IniPath:=GetIniPath;
  var Prefix:='catalog:'+UIntToStr(NativeUInt(Self))+':favorites:'; CancelIPTVTasks(Prefix);
  var Work:=ScheduleIPTVTask(Prefix+UIntToStr(Epoch),tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Values:TArray<TLibraryEntry>:=nil;
      try
        var Ini:=TAppSettings.Create(IniPath);
        try Values:=TLibraryIndex.LoadStates(Profile,Keys,Ini,function:Boolean begin Result:=Cancel.Cancelled; end); finally Ini.Free; end;
      except Exit; end;
      if Cancel.Cancelled then Exit;
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if not Alive() or (Epoch<>FFavoritesEpoch) or (Scope<>CurrentSourceKey) or (Profile<>IPTVActiveProfile) then Exit;
        var ByKey:=TDictionary<string,Boolean>.Create;
        var Changed:=False;
        try
          for var Value in Values do ByKey.AddOrSetValue(Value.ItemKey,Value.Favorite);
          for var Ch in FChannels do
          begin
            var Favorite:Boolean;
            if ByKey.TryGetValue(Ch.FavoriteKey,Favorite) and (Ch.IsFavorite<>Favorite) then
            begin Ch.IsFavorite:=Favorite; Changed:=True; end;
          end;
        finally ByKey.Free; end;
        if Changed and not FFilteredChannels.Virtual then begin RebuildCategories; FilterChannels; end;
      end));
    end);
end;

procedure TFrmIPTV.ExportIndexedM3U;
begin
  var Query:=FIndexedQuery; var Epoch:=FIndexedEpoch;
  if not ExecutePlayerFileDialog(SaveDialogExport) then Exit;
  if not FFilteredChannels.Virtual or (Epoch<>FIndexedEpoch) then
  begin PlayerMessage(IPTVText('The selection changed. Export it again.','تغيّر الاختيار. أعد التصدير.')); Exit; end;
  var Path:=SaveDialogExport.FileName; Query.Limit:=150; Query.Offset:=0;
  Query.Cursor:=Default(TLibraryCursor);
  var Alive: TFunc<Boolean> := FLogoWindowAlive;
  var PolicyRoot:=IPTVCacheDirectory('channel-policy');
  var Work:=ScheduleIPTVTask('catalog:'+UIntToStr(NativeUInt(Self))+':export:'+TGUID.NewGuid.ToString,tpBackground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var OK:=False; var Count:Int64:=0; var Temp:=Path+'.'+TGUID.NewGuid.ToString+'.part';
      try
        var DB:=TLibraryDatabase.Create(function:Boolean begin Result:=Cancel.Cancelled; end);
        var Policy:TChannelPolicy:=nil;
        try
          Policy:=TChannelPolicy.Create(PolicyRoot,Query.Scope);
          var Output:=TStreamWriter.Create(Temp,False,TEncoding.UTF8);
          try
            Output.WriteLine('#EXTM3U');
            repeat
              if Cancel.Cancelled then raise EAbort.Create('Cancelled');
              var Page:=DB.CatalogPage(Query);
              for var Row in Page.Entries do
              begin
                if not Policy.MayAccess(Row.CategoryKey) then raise EAbort.Create('The source was locked');
                var Locator:TLibraryLocator; var Current:TLibraryEntry;
                if not ReadVerifiedLibraryLocator(Row,Current,Locator,function:Boolean begin Result:=Cancel.Cancelled; end) then Continue;
                if not IsHTTPReference(Locator.URL) or TRegEx.IsMatch(Locator.URL,'[\x00-\x1f\x7f]') then Continue;
                var Title:=TRegEx.Replace(Row.Title,'[\x00-\x1f\x7f]',' ');
                var Group:=TRegEx.Replace(Row.Group,'["\x00-\x1f\x7f]',' ');
                Output.WriteLine('#EXTINF:-1 group-title="'+Group+'",'+Title);
                for var Option in Locator.Options do
                  if (StartsText(':http-user-agent=',Option) or StartsText(':http-referrer=',Option)) and
                    not TRegEx.IsMatch(Option,'[\x00-\x1f\x7f]') then Output.WriteLine('#EXTVLCOPT:'+Copy(Option,2,MaxInt));
                Output.WriteLine(Locator.URL); Inc(Count);
                if Output.BaseStream.Size>64*1024*1024 then raise EAbort.Create('Export size limit');
              end;
              if not Page.HasMore then Break;
              Query.Cursor:=Page.NextCursor; Inc(Query.Offset,Length(Page.Entries));
            until False;
            Output.Flush;
          finally Output.Free; end;
          if Cancel.Cancelled or (Count=0) then raise EAbort.Create('No portable entries');
          // Recheck all authorized category keys before publishing a plaintext playlist.
          for var Category in Query.AllowedCategories do
            if not Policy.MayAccess(Category) then raise EAbort.Create('The source was locked');
          OK:=MoveFileEx(PChar(Temp),PChar(Path),MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH);
        finally Policy.Free; DB.Free; end;
      except OK:=False; end;
      if not OK then Winapi.Windows.DeleteFile(PChar(Temp));
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if not Alive() then Exit;
        if OK then PlayerMessage(Format(IPTVText('Exported %d portable streams.','تم تصدير %d رابط تشغيل قابل للنقل.'),[Count]))
        else PlayerMessage(IPTVText('The export could not be completed; the destination was retained.',
          'تعذر إكمال التصدير؛ احتُفظ بالملف السابق.'));
      end));
    end);
  if Work=nil then PlayerMessage(IPTVText('The background queue is busy. Try the export again shortly.',
    'طابور الخلفية مشغول. أعد التصدير بعد قليل.'));
end;

procedure TFrmIPTV.RefreshAfterStateWrite;
begin
  var Alive: TFunc<Boolean> := FLogoWindowAlive; var Scope:=CurrentSourceKey; var Profile:=IPTVActiveProfile;
  var Work:=ScheduleIPTVTask('catalog:'+UIntToStr(NativeUInt(Self))+':state-refresh:'+TGUID.NewGuid.ToString,tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Saved:=FlushIPTVUserState(1500);
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if not Alive() or Cancel.Cancelled or (Scope<>CurrentSourceKey) or (Profile<>IPTVActiveProfile) then Exit;
        if not Saved then FCoreStatus:=IPTVText('The change is still queued; see library status.','التغيير ما زال في طابور الحفظ؛ راجع حالة المكتبة.')
        else begin LoadFavorites; FIndexedQueryKey:=''; RebuildCategories; FilterChannels; RefreshPage; end;
      end));
    end);
end;

procedure TFrmIPTV.FindIndexedRelated(const Entry:TLibraryEntry;NextEpisode:Boolean);
begin
  var Alive: TFunc<Boolean> := FLogoWindowAlive; var Profile:=IPTVActiveProfile;
  var Scopes:=SavedLibraryScopes;
  Inc(FLibraryOpenSerial); var Serial:=FLibraryOpenSerial;
  var Work:=ScheduleIPTVTask('catalog:'+UIntToStr(NativeUInt(Self))+':related:'+TGUID.NewGuid.ToString,tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Answer:TArray<TLibraryEntry>:=nil;
      try
        if NextEpisode then
        begin
          var Next:TLibraryEntry;
          if (Entry.SeriesKey<>'') and TLibraryIndex.NextEpisode(Profile,Entry.SeriesKey,
            Entry.SeasonNumber,Entry.EpisodeNumber,Next) then Answer:=[Next];
        end
        else Answer:=TLibraryIndex.Alternatives(Entry,Scopes,True);
      except end;
      if Cancel.Cancelled then Exit;
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if not Alive() or (Serial<>FLibraryOpenSerial) or (Profile<>IPTVActiveProfile) then Exit;
        if not NextEpisode and (Entry.Kind='Live TV') then
        begin
          // Project the selected channel and verified equivalents into one
          // bounded group. No name/logo heuristic merges unrelated broadcasts.
          var Groups:=GroupIPTVChannelVariants(TArray<TLibraryEntry>.Create(Entry)+Answer,
            function(Candidate:TLibraryEntry):Boolean
            begin Result:=PermitPolicyCategory(Candidate.SourceKey,Candidate.CategoryKey);end);
          Answer:=nil;
          for var Group in Groups do
            if Group.Verified and (Length(Group.Variants)>1) then
              for var Variant in Group.Variants do
                if (Variant.SourceKey=Entry.SourceKey) and (Variant.ItemKey=Entry.ItemKey) then
                begin Answer:=Group.Variants;Break;end;
        end;
        var Rows:=TList<TLibraryEntry>.Create; var Labels:=TList<string>.Create;
        try
          for var Row in Answer do
            if PermitPolicyCategory(Row.SourceKey,Row.CategoryKey) then
            begin
              Rows.Add(Row);
              var Caption:=Row.Title+' — '+Copy(Row.SourceKey,1,8);
              if (Row.SourceKey=Entry.SourceKey) and (Row.ItemKey=Entry.ItemKey) then Caption:=Caption+' | current';
              Labels.Add(Caption);
            end;
          if Rows.Count=0 then
          begin
            if NextEpisode then PlayerMessage(IPTVText('No later permitted indexed episode is available. Open the series to index its seasons.',
              'لا توجد حلقة تالية مسموحة ومفهرسة. افتح المسلسل لفهرسة مواسمه.'))
            else PlayerMessage(IPTVText('No alternative has a verified matching content identity.',
              'لا يوجد بديل مؤكد لهوية المحتوى نفسه.'));
            Exit;
          end;
          if NextEpisode then OpenLibraryEntry(Rows[0])
          else
          begin
            var Choice:=PlayerChooseSubtitle(Labels.ToArray,IPTVText('Verified content variants','نسخ موثقة للمحتوى نفسه'));
            if (Choice>=0) and (Choice<Rows.Count) then OpenLibraryEntry(Rows[Choice]);
          end;
        finally Labels.Free; Rows.Free; end;
      end));
    end);
  if Work=nil then PlayerMessage(IPTVText('The background queue is busy.','طابور الخلفية مشغول.'));
end;

procedure TFrmIPTV.RememberIndexedEntry(const Entry:TLibraryEntry);
begin
  RememberPlayed(Entry,'',nil);
end;

// Whatever was played, from wherever: kept for Home at once, then written. A
// title that is not in the library yet is put there first, or the history
// would have nothing to show for it.
procedure TFrmIPTV.RememberPlayed(const Entry:TLibraryEntry;const Link:string;const Options:TArray<string>);
begin
  if (Entry.ItemKey='') or (Entry.SourceKey='') or (Trim(Entry.Title)='') then Exit;
  KeepHomeEntry(Entry);
  var Waiting:TArray<TLibraryEntry>:=[Entry];
  for var Row in FHomeUnsaved do if (Row.ItemKey<>Entry.ItemKey) and (Length(Waiting)<24) then Waiting:=Waiting+[Row];
  FHomeUnsaved:=Waiting;
  RefreshPage;
  var Portal:=FStalkerPortal; var MAC:=FStalkerMAC;
  var Profile:=IPTVActiveProfile; var Alive: TFunc<Boolean> := FLogoWindowAlive;
  FHomeHistoryDirty:=True;
  var Work:=ScheduleIPTVTask('catalog-viewed:'+Entry.ItemKey+':'+TGUID.NewGuid.ToString,tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Written:=False;
      for var Attempt:=1 to 60 do
      begin
        if Cancel.Cancelled then Exit;
        try
          var DB:=TLibraryDatabase.Create(function:Boolean begin Result:=Cancel.Cancelled; end);
          try
            var Stored:TLibraryEntry;
            if (Link<>'') and not DB.FindItem(Entry.SourceKey,Entry.ItemKey,Profile,Stored) then
            begin
              var Item:=Default(TIPTVCatalogItem); Item.StreamURL:=Link; Item.PlaybackOptions:=Copy(Options);
              var Row:TArray<TLibraryEntry>:=[Entry];
              DB.SaveBatch(Entry.SourceKey,Row,'',True);
              StoreLibraryLocators(DB,Entry.SourceKey,Row,TArray<TIPTVCatalogItem>.Create(Item),Portal,MAC);
            end;
            DB.RecordView(Profile,Entry.ItemKey);
            Written:=True;
          finally DB.Free; end;
        except end; // another writer has the library: again in a moment
        if Written then Break;
        Sleep(500);
      end;
      if not Written then Exit;
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if not Alive() then Exit;
        var Left:TArray<TLibraryEntry>:=nil;
        for var Row in FHomeUnsaved do if Row.ItemKey<>Entry.ItemKey then Left:=Left+[Row];
        FHomeUnsaved:=Left;
        RefreshPage;
        if (Profile<>IPTVActiveProfile) or (Entry.SourceKey<>CurrentSourceKey) then Exit;
        FHomeHistoryDirty:=True; FIndexedQueryKey:='';
        var Listed:=False;
        for var Row in FIndexedCategories do Listed:=Listed or (Row.CategoryKey=Entry.CategoryKey);
        if not Listed then RefreshIndexedCatalog(False)
        else if Visible and (FSection=0) then FilterChannels;
      end));
    end);
end;
