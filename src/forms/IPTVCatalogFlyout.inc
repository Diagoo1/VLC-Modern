{ The flyout uses the same worker-only SQL controller as the main catalog.
  Count is independent of the resident pages. Four owned pages retain at most
  600 DTO-backed rows; missing rows paint a placeholder and never read SQL. }

procedure TFrmIPTV.InitializeFlyoutCatalog;
begin
  FFlyoutChannels:=TIPTVChannelView.Create;
  FFlyoutPages:=TObjectDictionary<Integer,TIndexedChannelPage>.Create([doOwnsValues]);
  FFlyoutCursors:=TDictionary<Integer,TLibraryCursor>.Create;
  FFlyoutPending:=TDictionary<Integer,Boolean>.Create;
  FFlyoutRetry:=TDictionary<Integer,UInt64>.Create;
  FFlyoutAttempts:=TDictionary<Integer,Integer>.Create;
  FFlyoutPlaceholder:=TIPTVChannel.Create;
  FFlyoutPlaceholder.VirtualIndex:=-1;
  FFlyoutPlaceholder.Name:=Translate('Loading...');
  FFlyoutTimer:=TTimer.Create(Self);
  FFlyoutTimer.Enabled:=False;
  FFlyoutTimer.Interval:=75;
  FFlyoutTimer.OnTimer:=FlyoutCatalogTick;
end;

procedure TFrmIPTV.ResetFlyoutCatalog;
begin
  Inc(FFlyoutEpoch);
  FFlyoutCounting:=False; FFlyoutSearchPending:=False; FFlyoutCountRetryAt:=0;
  FFlyoutFailed:=False; FFlyoutCountAttempts:=0;
  if Assigned(FFlyoutTimer) then FFlyoutTimer.Enabled:=False;
  CancelIPTVTasks('catalog:'+UIntToStr(NativeUInt(Self))+':flyout:');
  if Assigned(FFlyoutChannels) then FFlyoutChannels.Clear;
  if Assigned(FFlyoutPages) then FFlyoutPages.Clear;
  if Assigned(FFlyoutCursors) then FFlyoutCursors.Clear;
  if Assigned(FFlyoutPending) then FFlyoutPending.Clear;
  if Assigned(FFlyoutRetry) then FFlyoutRetry.Clear;
  if Assigned(FFlyoutAttempts) then FFlyoutAttempts.Clear;
  if Assigned(FFlyoutPlaceholder) then FFlyoutPlaceholder.Name:=Translate('Loading...');
  FFlyoutQuery:=Default(TLibraryCatalogQuery);
end;

procedure TFrmIPTV.DestroyFlyoutCatalog;
begin
  ResetFlyoutCatalog;
  FreeAndNil(FFlyoutTimer);
  FreeAndNil(FFlyoutChannels);
  FreeAndNil(FFlyoutPages);
  FreeAndNil(FFlyoutCursors);
  FreeAndNil(FFlyoutPending);
  FreeAndNil(FFlyoutRetry);
  FreeAndNil(FFlyoutAttempts);
  FreeAndNil(FFlyoutPlaceholder);
end;

function TFrmIPTV.FlyoutCaption:string;
begin
  Result:=Translate('All Channels');
  if Assigned(FChannelFlyout) and (FChannelFlyout.Tag in [2,3]) then
    Result:=FLibrarySections[FChannelFlyout.Tag].Caption;
end;

function TFrmIPTV.CanUseIndexedFlyout:Boolean;
begin
  // A partial native Stalker page is not an authoritative catalog. The summary
  // controller sets FIndexedAvailable only after its title snapshot completes.
  Result:=not FClosingForm and IPTVSubsystemReady and not FCatalogPreview and
    FIndexedAvailable and (FIndexedScope=CurrentSourceKey);
end;

function TFrmIPTV.IndexedFlyoutCurrent(Epoch:Cardinal):Boolean;
begin
  Result:=not FClosingForm and (Epoch=FFlyoutEpoch) and Assigned(FFlyoutChannels) and
    FFlyoutChannels.Virtual and Assigned(FChannelFlyout) and FChannelFlyout.Visible and
    (FFlyoutQuery.Scope=CurrentSourceKey) and
    (FFlyoutQuery.ProfileID=IPTVActiveProfile) and IPTVSubsystemReady;
end;

procedure TFrmIPTV.CloseChannelFlyout(Sender:TObject);
begin
  if not Assigned(FChannelFlyout) then Exit;
  FChannelFlyout.Hide;
  FFlyoutCategoryMode:=False; FFlyoutCatIDs:=nil; FFlyoutCatText:=nil; FFlyoutCatSig:='';
  ResetFlyoutCatalog;
  FFlyoutSearch.Clear;
  FFlyoutHotIndex:=-1;
  FChannelFlyoutList.Count:=0;
  for var Index:=Low(FSectionArrows) to High(FSectionArrows) do
    if Assigned(FSectionArrows[Index]) then FSectionArrows[Index].IsActive:=False;
end;

procedure TFrmIPTV.FilterFlyout(Sender:TObject);
begin
  if FClosingForm or not Assigned(FChannelFlyout) or not FChannelFlyout.Visible then Exit;
  RefreshChannelPolicy;
  FFlyoutHotIndex:=-1;
  FChannelFlyoutList.Count:=0;
  ResetFlyoutCatalog;
  FChannelFlyoutTitle.Caption:=FlyoutCaption;
  if FFlyoutCategoryMode then
  begin
    // Category rows mirror the rail; the timer picks up categories and count
    // tags that arrive after the flyout opened (Stalker loads them async).
    SyncFlyoutCategories(True);
    FFlyoutTimer.Interval:=400; FFlyoutTimer.Enabled:=True;
    Exit;
  end;
  if CanUseIndexedFlyout then
  begin
    if Sender=FFlyoutSearch then
    begin
      // Fast typing cancels the old generation immediately. Only the most
      // recent text is submitted after the short, non-blocking debounce.
      FFlyoutSearchPending:=True;
      FChannelFlyoutTitle.Caption:=FlyoutCaption+' (…)';
      FFlyoutTimer.Interval:=75; FFlyoutTimer.Enabled:=True;
    end
    else StartIndexedFlyout;
    Exit;
  end;
  var Kind:='';
  if FChannelFlyout.Tag=2 then Kind:='Movies / VOD';
  if FChannelFlyout.Tag=3 then Kind:='Series';
  var Query:=Copy(Trim(FFlyoutSearch.Text),1,256);
  for var Channel in FChannels do
    if ChannelPermitted(Channel) and ((Kind='') or (ClassifyMediaKind(Channel)=Kind)) and
       ((Query='') or ContainsText(Channel.Name,Query) or ContainsText(Channel.Group,Query)) then
      FFlyoutChannels.Add(Channel);
  FChannelFlyoutList.Count:=FFlyoutChannels.Count;
  if FChannelFlyoutList.Count>0 then FChannelFlyoutList.ItemIndex:=0;
  FChannelFlyoutList.UpdateScroll;
  FChannelFlyoutList.Invalidate;
end;

procedure TFrmIPTV.StartIndexedFlyout;
begin
  if not CanUseIndexedFlyout then Exit;
  var Query:=Default(TLibraryCatalogQuery);
  Query.Scope:=CurrentSourceKey; Query.ProfileID:=IPTVActiveProfile;
  Query.Limit:=150; Query.Mode:=lmSearch;
  Query.Search:=Copy(Trim(FFlyoutSearch.Text),1,256);
  if FChannelFlyout.Tag=1 then Query.Kind:='Live TV';
  if FChannelFlyout.Tag=2 then Query.Kind:='Movies / VOD';
  if FChannelFlyout.Tag=3 then Query.Kind:='Series';
  var FlatSeries:=(FChannelFlyout.Tag=3) and not FXtreamTyped and (FStalkerPortal='');
  if FlatSeries then Query.Kind:='';
  Query.GroupChannels:=FGroupLiveChannels and (Query.Kind='Live TV');
  FFlyoutCount:=Default(TLibraryCatalogCount);
  FFlyoutCount.Complete:=True;
  if Query.Search<>'' then FFlyoutCount.TotalCount:=-1;
  var Allowed:=TList<string>.Create;
  var Seen:=TDictionary<string,Boolean>.Create;
  try
    for var Row in FIndexedCategories do
      if ((Query.Kind='') or (Row.Kind=Query.Kind)) and
         (not FlatSeries or (Row.Kind='Series') or (Row.Kind='Episode')) and
         FChannelPolicy.MayAccessCached(Row.CategoryKey) then
      begin
        if not Seen.ContainsKey(Row.CategoryKey) then
        begin Seen.Add(Row.CategoryKey,True); Allowed.Add(Row.CategoryKey); end;
        if Query.Search='' then
        begin
          Inc(FFlyoutCount.CachedCount,Row.CachedCount);
          if (Row.TotalCount<0) or (FFlyoutCount.TotalCount<0) then FFlyoutCount.TotalCount:=-1
          else Inc(FFlyoutCount.TotalCount,Row.TotalCount);
          FFlyoutCount.Complete:=FFlyoutCount.Complete and Row.Complete;
          FFlyoutCount.Stale:=FFlyoutCount.Stale or Row.Stale;
        end;
      end;
    Query.AllowedCategories:=Allowed.ToArray;
    Query.RestrictCategories:=True;
    if Length(Query.AllowedCategories)=1 then
    begin Query.ExactCategory:=True; Query.CategoryKey:=Query.AllowedCategories[0]; end;
  finally Seen.Free; Allowed.Free; end;
  if Query.GroupChannels then
  begin
    FFlyoutCount.RawCachedCount:=FFlyoutCount.CachedCount;
    FFlyoutCount.RawTotalCount:=FFlyoutCount.TotalCount;
    FFlyoutCount.CachedCount:=0;FFlyoutCount.TotalCount:=-1;FFlyoutCount.Grouped:=True;
  end;
  FFlyoutQuery:=Query;
  FFlyoutPlaceholder.MediaKind:=Query.Kind;
  if FlatSeries then FFlyoutPlaceholder.MediaKind:='Series';
  FFlyoutChannels.SetVirtual(Integer(Min(FFlyoutCount.CachedCount,High(Integer))),
    function(Index:Integer):TIPTVChannel begin Result:=IndexedFlyoutChannelAt(Index); end);
  FFlyoutCounting:=True;
  PublishIndexedFlyoutCount;
  RequestIndexedFlyoutCount;
  RequestVisibleFlyoutPages;
end;

procedure TFrmIPTV.PublishIndexedFlyoutCount;
begin
  if not FFlyoutChannels.Virtual then Exit;
  var Selection:=FChannelFlyoutList.ItemIndex;
  var Top:=FChannelFlyoutList.TopIndex;
  FFlyoutChannels.SetVirtual(Integer(Min(FFlyoutCount.CachedCount,High(Integer))),
    function(Index:Integer):TIPTVChannel begin Result:=IndexedFlyoutChannelAt(Index); end);
  FChannelFlyoutList.Count:=FFlyoutChannels.Count;
  if FChannelFlyoutList.Count>0 then
  begin
    FChannelFlyoutList.ItemIndex:=EnsureRange(Selection,0,FChannelFlyoutList.Count-1);
    FChannelFlyoutList.TopIndex:=EnsureRange(Top,0,FChannelFlyoutList.Count-1);
  end;
  var Caption:=CatalogCountLabel(FFlyoutCount);
  if FFlyoutCount.Grouped then
  begin
    var Raw:=FFlyoutCount.RawTotalCount;var Suffix:='';
    if Raw<0 then begin Raw:=FFlyoutCount.RawCachedCount;Suffix:='+';end;
    Caption:=Caption+IPTVText(' channels / ',' قناة / ')+FormatFloat('#,##0',Raw)+Suffix+IPTVText(' streams',' مصدر');
  end;
  if FFlyoutCounting and (FFlyoutCount.CachedCount=0) then Caption:='…';
  if FFlyoutFailed then Caption:=IPTVText('Unavailable','غير متاح');
  FChannelFlyoutTitle.Caption:=FlyoutCaption+' ('+Caption+')';
  FChannelFlyoutList.UpdateScroll;
  FChannelFlyoutList.Invalidate;
end;

procedure TFrmIPTV.QueueFlyoutRetry;
begin
  if FClosingForm or not Assigned(FFlyoutTimer) or FFlyoutSearchPending or
     not Assigned(FChannelFlyout) or not FChannelFlyout.Visible then Exit;
  PruneFlyoutRetries;
  if FFlyoutFailed then begin FFlyoutTimer.Enabled:=False; Exit; end;
  if (FFlyoutCountRetryAt>0) or (FFlyoutRetry.Count>0) then
  begin FFlyoutTimer.Interval:=250; FFlyoutTimer.Enabled:=True; end
  else FFlyoutTimer.Enabled:=False;
end;

function TFrmIPTV.FlyoutPageVisible(Page:Integer):Boolean;
begin
  Result:=False;
  if not Assigned(FChannelFlyoutList) or not Assigned(FFlyoutChannels) or
     not Assigned(FChannelFlyout) or not FChannelFlyout.Visible then Exit;
  if FFlyoutChannels.Count=0 then Exit((Page=0) and FFlyoutCounting);
  var First:=EnsureRange(FChannelFlyoutList.TopIndex,0,FFlyoutChannels.Count-1);
  var Last:=Min(FFlyoutChannels.Count-1,First+
    Max(1,FChannelFlyoutList.ClientHeight div Max(1,FChannelFlyoutList.ItemHeight)));
  Result:=(Page>=First div 150) and (Page<=Last div 150);
end;

procedure TFrmIPTV.PruneFlyoutRetries;
begin
  for var Page in FFlyoutRetry.Keys.ToArray do
    if not FlyoutPageVisible(Page) then
    begin FFlyoutRetry.Remove(Page); FFlyoutAttempts.Remove(Page); end;
end;

procedure TFrmIPTV.FailFlyoutCatalog(const ErrorText:string);
begin
  FFlyoutFailed:=True; FFlyoutCounting:=False; FFlyoutCountRetryAt:=0;
  FFlyoutRetry.Clear; FFlyoutTimer.Enabled:=False;
  FCoreStatus:=ErrorText;
  FFlyoutPlaceholder.Name:=IPTVText('Catalog unavailable. Refresh or change the search to retry.',
    'الكتالوج غير متاح. حدّث المكتبة أو غيّر البحث للمحاولة من جديد.');
  PublishIndexedFlyoutCount;
end;

procedure TFrmIPTV.FlyoutCatalogTick(Sender:TObject);
begin
  FFlyoutTimer.Enabled:=False;
  if FClosingForm or not FChannelFlyout.Visible then Exit;
  if FFlyoutCategoryMode then
  begin
    SyncFlyoutCategories(False);
    FFlyoutTimer.Interval:=400; FFlyoutTimer.Enabled:=True;
    Exit;
  end;
  if FFlyoutSearchPending then
  begin FFlyoutSearchPending:=False; FilterFlyout(nil); Exit; end;
  if FFlyoutFailed or not IndexedFlyoutCurrent(FFlyoutEpoch) then Exit;
  if (FFlyoutCountRetryAt>0) and (GetTickCount64>=FFlyoutCountRetryAt) then
    RequestIndexedFlyoutCount;
  RequestVisibleFlyoutPages;
  QueueFlyoutRetry;
end;

procedure TFrmIPTV.RequestIndexedFlyoutCount;
begin
  var Epoch:=FFlyoutEpoch;
  if FFlyoutFailed or not IndexedFlyoutCurrent(Epoch) then Exit;
  if FFlyoutCountAttempts>=3 then Exit;
  Inc(FFlyoutCountAttempts);
  FFlyoutCounting:=True; FFlyoutCountRetryAt:=0;
  var Query:=FFlyoutQuery; var Alive: TFunc<Boolean> := FLogoWindowAlive;
  var Work:=RequestCatalogCount('catalog:'+UIntToStr(NativeUInt(Self))+':flyout:count:'+UIntToStr(Epoch),Query,Alive,
    procedure(Answer:TLibraryCatalogCount;ErrorText:string)
    begin
      if not IndexedFlyoutCurrent(Epoch) then Exit;
      FFlyoutCounting:=False;
      if ErrorText='' then FFlyoutCount:=Answer
      else
      begin
        FCoreStatus:=ErrorText; FFlyoutCount.Stale:=True;
        if FFlyoutCountAttempts>=3 then begin FailFlyoutCatalog(ErrorText); Exit; end;
        FFlyoutCountRetryAt:=GetTickCount64+3000;
      end;
      PublishIndexedFlyoutCount;
      RequestVisibleFlyoutPages;
      QueueFlyoutRetry;
    end);
  if Work=nil then
  begin
    FFlyoutCounting:=False; FFlyoutCountRetryAt:=GetTickCount64+1000;
    FCoreStatus:=IPTVText('Catalog query queue is busy.','طابور استعلام الكتالوج مشغول.');
    if FFlyoutCountAttempts>=3 then begin FailFlyoutCatalog(FCoreStatus); Exit; end;
    QueueFlyoutRetry;
  end;
end;

procedure TFrmIPTV.RequestVisibleFlyoutPages;
begin
  if FFlyoutFailed or not IndexedFlyoutCurrent(FFlyoutEpoch) then Exit;
  PruneFlyoutRetries;
  if FFlyoutChannels.Count=0 then
  begin if FFlyoutCounting then RequestIndexedFlyoutPage(0); Exit; end;
  var First:=EnsureRange(FChannelFlyoutList.TopIndex,0,FFlyoutChannels.Count-1);
  var Last:=Min(FFlyoutChannels.Count-1,First+
    Max(1,FChannelFlyoutList.ClientHeight div Max(1,FChannelFlyoutList.ItemHeight)));
  RequestIndexedFlyoutPage(First div 150);
  if Last div 150<>First div 150 then RequestIndexedFlyoutPage(Last div 150);
end;

function TFrmIPTV.IndexedFlyoutChannelAt(Index:Integer):TIPTVChannel;
begin
  Result:=FFlyoutPlaceholder;
  var Page:TIndexedChannelPage;
  if FFlyoutPages.TryGetValue(Index div 150,Page) then
  begin
    Page.LastUse:=GetTickCount64;
    if Index mod 150<Page.Rows.Count then Result:=Page.Rows[Index mod 150];
  end
  else RequestIndexedFlyoutPage(Index div 150);
end;

procedure TFrmIPTV.RequestIndexedFlyoutPage(Page:Integer);
begin
  var Epoch:=FFlyoutEpoch;
  if FFlyoutFailed or not IndexedFlyoutCurrent(Epoch) or (Page<0) or FFlyoutPages.ContainsKey(Page) or
     FFlyoutPending.ContainsKey(Page) or (FFlyoutPending.Count>=2) then Exit;
  if not FlyoutPageVisible(Page) then Exit;
  var RetryAt:UInt64:=0;
  if FFlyoutRetry.TryGetValue(Page,RetryAt) and (GetTickCount64<RetryAt) then Exit;
  var Query:=FFlyoutQuery; Query.Offset:=Int64(Page)*150;
  FFlyoutCursors.TryGetValue(Page,Query.Cursor);
  var Alive: TFunc<Boolean> := FLogoWindowAlive;
  var Attempts:=0; FFlyoutAttempts.TryGetValue(Page,Attempts);
  if Attempts>=3 then Exit;
  Inc(Attempts); FFlyoutAttempts.AddOrSetValue(Page,Attempts);
  FFlyoutPending.Add(Page,True);
  var Work:=RequestCatalogPage('catalog:'+UIntToStr(NativeUInt(Self))+':flyout:page:'+
    UIntToStr(Epoch)+':'+IntToStr(Page),Query,Alive,
    procedure(Answer:TLibraryCatalogPage)
    begin
      if not IndexedFlyoutCurrent(Epoch) then Exit;
      FFlyoutPending.Remove(Page);
      if Answer.ErrorText<>'' then
      begin
        if not FlyoutPageVisible(Page) then
        begin FFlyoutAttempts.Remove(Page); FFlyoutRetry.Remove(Page); QueueFlyoutRetry; Exit; end;
        if Attempts>=3 then begin FailFlyoutCatalog(Answer.ErrorText); Exit; end;
        if FFlyoutRetry.Count>=16 then FFlyoutRetry.Clear;
        FFlyoutRetry.AddOrSetValue(Page,GetTickCount64+1500);
        FCoreStatus:=Answer.ErrorText; QueueFlyoutRetry; Exit;
      end;
      FFlyoutRetry.Remove(Page);
      FFlyoutAttempts.Remove(Page);
      var Slot:=TIndexedChannelPage.Create;
      try
        for var RowIndex:=0 to High(Answer.Entries) do
        begin
          var Variants:=1;if RowIndex<Length(Answer.VariantCounts) then Variants:=Answer.VariantCounts[RowIndex];
          Slot.Rows.Add(ChannelFromLibraryEntry(Answer.Entries[RowIndex],Page*150+Slot.Rows.Count,Variants));
        end;
        Slot.LastUse:=GetTickCount64;
        while FFlyoutPages.Count>=4 do
        begin
          var Victim:=-1; var Oldest:=High(UInt64);
          var SelectedPage:=FChannelFlyoutList.ItemIndex div 150;
          var VisiblePage:=FChannelFlyoutList.TopIndex div 150;
          for var Pair in FFlyoutPages do
            if (Pair.Key<>SelectedPage) and (Pair.Key<>VisiblePage) and (Pair.Value.LastUse<Oldest) then
            begin Victim:=Pair.Key; Oldest:=Pair.Value.LastUse; end;
          // There are only two pinned pages, so a full four-page cache always
          // has an eviction candidate. Never grow it because a row is selected.
          if Victim<0 then Exit;
          FFlyoutPages.Remove(Victim);
        end;
        FFlyoutPages.AddOrSetValue(Page,Slot); Slot:=nil;
      finally Slot.Free; end;
      if Answer.HasMore then FFlyoutCursors.AddOrSetValue(Page+1,Answer.NextCursor);
      if FFlyoutCursors.Count>64 then
      begin
        FFlyoutCursors.Clear;
        if Answer.HasMore then FFlyoutCursors.AddOrSetValue(Page+1,Answer.NextCursor);
      end;
      var Residents:=TList<TIPTVChannel>.Create;
      try
        for var Pair in FFlyoutPages do Residents.AddRange(Pair.Value.Rows);
        FFlyoutChannels.SetResidents(Residents.ToArray);
      finally Residents.Free; end;
      // A fast page can appear while the independent count is still running.
      // Its temporary lower bound never masquerades as a complete provider total.
      if FFlyoutCounting and (Int64(Page)*150+Length(Answer.Entries)>FFlyoutCount.CachedCount) then
      begin
        FFlyoutCount.CachedCount:=Int64(Page)*150+Length(Answer.Entries);
        FFlyoutCount.TotalCount:=-1; FFlyoutCount.Complete:=False;
        PublishIndexedFlyoutCount;
      end;
      FChannelFlyoutList.Invalidate;
      RequestVisibleFlyoutPages;
      QueueFlyoutRetry;
    end);
  if Work=nil then
  begin
    FFlyoutPending.Remove(Page);
    if Attempts>=3 then
    begin FailFlyoutCatalog(IPTVText('Catalog query queue is busy.','طابور استعلام الكتالوج مشغول.')); Exit; end;
    if FFlyoutRetry.Count>=16 then FFlyoutRetry.Clear;
    FFlyoutRetry.AddOrSetValue(Page,GetTickCount64+250);
    QueueFlyoutRetry;
  end;
end;

procedure TFrmIPTV.SyncFlyoutCategories(Force:Boolean);
begin
  if not FFlyoutCategoryMode or not Assigned(FVisibleCategories) then Exit;
  var Query:=Copy(Trim(FFlyoutSearch.Text),1,256);
  var Sig:=Query+#1+IntToStr(FVisibleCategories.ItemIndex)+#1+FVisibleCategories.Items.Text;
  if not Force and (Sig=FFlyoutCatSig) then Exit;
  FFlyoutCatSig:=Sig;
  var Selected:TObject:=nil;
  var Index:=FChannelFlyoutList.ItemIndex;
  if not Force and (Index>=0) and (Index<Length(FFlyoutCatIDs)) then Selected:=FFlyoutCatIDs[Index];
  if (Selected=nil) and (FVisibleCategories.ItemIndex>=0) then
    Selected:=FVisibleCategories.Items.Objects[FVisibleCategories.ItemIndex];
  var Top:=FChannelFlyoutList.TopIndex;
  var Count:=0;
  var Current:=FVisibleCategories.ItemIndex;
  FFlyoutCatCurrent:=-1;
  SetLength(FFlyoutCatIDs,FVisibleCategories.Items.Count);
  SetLength(FFlyoutCatText,FVisibleCategories.Items.Count);
  for var Row:=0 to FVisibleCategories.Items.Count-1 do
  begin
    var Text:=FVisibleCategories.Items[Row];
    if (Query='') or ContainsText(Text,Query) then
    begin
      if Row=Current then FFlyoutCatCurrent:=Count;
      FFlyoutCatIDs[Count]:=FVisibleCategories.Items.Objects[Row];
      FFlyoutCatText[Count]:=Text;
      Inc(Count);
    end;
  end;
  SetLength(FFlyoutCatIDs,Count);
  SetLength(FFlyoutCatText,Count);
  FChannelFlyoutList.Count:=Count;
  if Count>0 then
  begin
    var Pick:=0;
    for var I:=0 to Count-1 do
      if FFlyoutCatIDs[I]=Selected then begin Pick:=I; Break; end;
    FChannelFlyoutList.ItemIndex:=Pick;
    if not Force then FChannelFlyoutList.TopIndex:=EnsureRange(Top,0,Count-1);
  end;
  var Caption:=FLibrarySections[FChannelFlyout.Tag].Caption;
  FChannelFlyoutTitle.Caption:=Caption+' ('+FormatFloat('#,##0',Count)+')';
  FChannelFlyoutList.UpdateScroll;
  FChannelFlyoutList.Invalidate;
end;

procedure TFrmIPTV.ChooseFlyoutCategory(Index:Integer);
begin
  if (Index<0) or (Index>=Length(FFlyoutCatIDs)) then Exit;
  var ID:=FFlyoutCatIDs[Index];
  CloseChannelFlyout(nil);
  var Row:=FVisibleCategories.Items.IndexOfObject(ID);
  if Row<0 then Exit;
  FVisibleCategories.ItemIndex:=Row;
  ChooseVisibleCategory(nil);
  if Assigned(FStudioSurface) then FStudioSurface.CatalogChanged(True);
end;

procedure TFrmIPTV.FlyoutMouseUp(Sender:TObject;Button:TMouseButton;Shift:TShiftState;X,Y:Integer);
begin
  if not FFlyoutCategoryMode or (Button<>mbLeft) then Exit;
  var Index:=FChannelFlyoutList.ItemAtPos(Point(X,Y),True);
  if Index>=0 then ChooseFlyoutCategory(Index);
end;

procedure TFrmIPTV.PlayFlyoutChannel(Sender:TObject);
begin
  if FFlyoutCategoryMode then
  begin
    ChooseFlyoutCategory(FChannelFlyoutList.ItemIndex);
    Exit;
  end;
  var Index:=FChannelFlyoutList.ItemIndex;
  if (Index<0) or (Index>=FFlyoutChannels.Count) then Exit;
  var Channel:=FFlyoutChannels[Index];
  if (Channel=nil) or (Channel=FFlyoutPlaceholder) then Exit;
  if Channel.Indexed then
  begin
    // Close frees page owners. Copy the managed DTO before closing; the verified
    // resolver owns that value and rechecks source identity/category policy.
    var Entry:=Channel.LibraryEntry;var Grouped:=Channel.GroupedVariantCount>1;
    CloseChannelFlyout(nil);
    if Grouped then FindIndexedRelated(Entry,False) else OpenLibraryEntry(Entry);
  end
  else
  begin
    // Compatibility rows belong to FChannels, not the flyout's resident list.
    CloseChannelFlyout(nil);
    PlayChannel(Channel);
  end;
end;
