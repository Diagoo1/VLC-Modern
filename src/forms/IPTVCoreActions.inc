{ Core commands use existing menus and dialogs; they allocate no background work
  until the user opens the library or starts an explicit synchronization. }

function TFrmIPTV.ViewerHistorySection:string;
begin
  if FCoreProfile='' then
    try FCoreProfile:=IPTVActiveProfile; except FCoreProfile:='default'; end;
  Result:='RecentChannels';
  if FCoreProfile<>'default' then Result:=Result+'.'+FCoreProfile;
end;

procedure TFrmIPTV.OpenIndexedLibraryEntry(const Entry:TLibraryEntry;
  const StillCurrent:TFunc<Boolean>;const OnDispatched:TProc<Boolean>);
begin OpenLibraryEntry(Entry,StillCurrent,OnDispatched); end;

// The picture of a title when it is already in memory.
function TFrmIPTV.EntryPicture(const Entry: TLibraryEntry): TGPImage;
begin
  Result := nil;
  if FLogoCache=nil then Exit;
  if (Entry.Artwork<>'') and FLogoCache.TryGetValue(Entry.Artwork,Result) and (Result<>nil) then Exit;
  for var URL in Entry.ArtworkCandidates do
    if FLogoCache.TryGetValue(URL,Result) and (Result<>nil) then Exit;
  if Entry.SourceKey=CurrentSourceKey then
    for var Item in FChannels do
      if (Item.LogoUrl<>'') and (Item.Name=Entry.Title) and FLogoCache.TryGetValue(Item.LogoUrl,Result) and
         (Result<>nil) then Exit;
  Result := nil;
end;

function LibraryKindGlyph(const Entry: TLibraryEntry): TUiGlyph;
begin
  Result := ugTV;
  if Entry.Radio then Result := ugMusic
  else if Entry.Kind='Movies / VOD' then Result := ugFilm
  else if Entry.Kind='Series' then Result := ugMovies;
end;

function LibraryModeTitle(Mode: TLibraryMode): string;
begin
  case Mode of
    lmFavorites: Result := Translate('Favorites');
    lmRecentlyAdded: Result := Translate('Latest');
    lmContinueWatching: Result := Translate('Continue watching');
    lmRadio: Result := Translate('Radio');
    lmWatchlist: Result := Translate('Watchlist');
    lmHistory: Result := Translate('History');
    lmUnwatched: Result := Translate('Unwatched');
    lmRecommendations: Result := Translate('Local suggestions');
  else Result := IPTVText('Library','المكتبة');
  end;
end;

procedure TFrmIPTV.BrowseLibraryPage(Mode:TLibraryMode;const Search:string;Offset:Integer);
begin
  QueryCachedLibrary(SavedLibraryScopes,Search,Mode,
    procedure(Answer:TLibraryResult)
    begin
      if not Visible then Exit;
      if Answer.ErrorText<>'' then begin PlayerMessage(Answer.ErrorText); Exit; end;
      var Rows: TArray<TLibraryEntry> := nil;
      var Cards: TArray<TProfileBoard.TCard> := nil;
      for var Entry in Answer.Entries do
        if PermitPolicyCategory(Entry.SourceKey,Entry.CategoryKey) then
        begin
          var ID,Name:string;
          if not LibraryProfileInfo(Entry.SourceKey,ID,Name) then Continue;
          Rows := Rows+[Entry];
          var Card := Default(TProfileBoard.TCard);
          Card.Name := Entry.Title;
          Card.Kind := Name;
          if Trim(Entry.Group)<>'' then Card.Kind := Trim(Entry.Group)+'   ·   '+Name;
          if (Mode=lmHistory) and (Entry.LastPlayedUTC>0) then
            Card.Kind := Card.Kind+'   ·   '+FormatDateTime('ddddd hh:nn',UnixToDateTime(Entry.LastPlayedUTC,False));
          Card.Glyph := LibraryKindGlyph(Entry);
          Card.Logo := EntryPicture(Entry);
          Cards := Cards+[Card];
        end;
      var NextIndex:=-1; var PreviousIndex:=-1;
      var Turn := Default(TProfileBoard.TCard);
      Turn.Plain := True;
      if Answer.HasMore then
      begin NextIndex:=Length(Cards); Turn.Glyph:=ugNext; Turn.Name:=Translate('Next page'); Cards:=Cards+[Turn]; end;
      if Offset>0 then
      begin PreviousIndex:=Length(Cards); Turn.Glyph:=ugBack; Turn.Name:=Translate('Previous page'); Cards:=Cards+[Turn]; end;
      var Note:=Translate('Press a title to play it.');
      if Length(Cards)=0 then Note:='';
      var Empty:=Translate('What you open from this source appears here.');
      if Mode=lmRecentlyAdded then Empty:=Translate('Titles your source adds appear here.');
      var Dots:=False;
      var Choice:=ChooseTitle(Self,LibraryModeTitle(Mode),Note,Empty,Cards,Dots);
      if Choice<0 then Exit;
      if Choice=NextIndex then BrowseLibraryPage(Mode,Search,Answer.NextOffset)
      else if Choice=PreviousIndex then BrowseLibraryPage(Mode,Search,Max(0,Offset-150))
      else if Dots then ChooseLibraryEntryAction(Rows[Choice])
      else if Choice<Length(Rows) then OpenLibraryEntry(Rows[Choice]);
    end,Offset);
end;

procedure TFrmIPTV.ChooseLibraryEntryAction(const Entry:TLibraryEntry);
begin
  if not PermitPolicyCategory(Entry.SourceKey,Entry.CategoryKey) then Exit;
  if FCoreProfile='' then FCoreProfile:=IPTVActiveProfile;
  var Options:=TArray<string>.Create(
    IPTVText('Play / open series','تشغيل / فتح المسلسل'),
    IPTVText('Toggle favorite','إضافة / إزالة من المفضلة'),
    IPTVText('Toggle watchlist','إضافة / إزالة من قائمة المشاهدة'),
    IPTVText('Toggle watched','تبديل شاهدته / لم أشاهده'),
    IPTVText('Next unwatched episode','الحلقة التالية غير المشاهدة'),
    IPTVText('Verified alternatives','بدائل موثقة الهوية'),
    IPTVText('Download this title','تنزيل هذا العنوان'));
  LibraryEntryAction(Entry,PlayerChooseSubtitle(Options,Entry.Title));
end;

procedure TFrmIPTV.LibraryEntryAction(const Entry:TLibraryEntry;Choice:Integer);
begin
  if Choice<0 then Exit;
  if FCoreProfile='' then FCoreProfile:=IPTVActiveProfile;
  if not PermitPolicyCategory(Entry.SourceKey,Entry.CategoryKey) then Exit;
  try
    var Accepted:=True;
    case Choice of
      0: OpenLibraryEntry(Entry);
      1: Accepted:=QueueIPTVFavorite(FCoreProfile,Entry.ItemKey,not Entry.Favorite);
      2: Accepted:=QueueIPTVWatchlist(FCoreProfile,Entry.ItemKey,not Entry.Watchlist);
      3: Accepted:=QueueIPTVWatched(FCoreProfile,Entry.ItemKey,not Entry.Watched);
      4: FindIndexedRelated(Entry,True);
      5: FindIndexedRelated(Entry,False);
      6: QueueIndexedDownload(Entry);
    end;
    if Choice in [1,2,3] then
    begin
      if not Accepted then
      begin PlayerMessage(IPTVText('The save queue is busy. Your change was not accepted. Try again shortly.',
        'طابور الحفظ مشغول ولم يُقبل التغيير. حاول مرة أخرى بعد قليل.')); Exit; end;
      Inc(FFavoritesEpoch); RefreshAfterStateWrite;
    end;
  except
    PlayerMessage(IPTVText('The library action could not be completed. Your previous saved state was retained.',
      'تعذر إتمام إجراء المكتبة. احتُفظ بالحالة المحفوظة السابقة.'));
  end;
end;

procedure TFrmIPTV.OpenLibraryEntry(const Entry:TLibraryEntry;
  const StillCurrent:TFunc<Boolean>;const OnDispatched:TProc<Boolean>);
begin
  // The optional guard belongs to a controller-driven open (for example Up Next).
  // OnDispatched acknowledges an issued request, not successful native playback.
  if Assigned(StillCurrent) and not StillCurrent() then
  begin if Assigned(OnDispatched) then OnDispatched(False);Exit;end;
  if not PermitPolicyCategory(Entry.SourceKey,Entry.CategoryKey) then
  begin if Assigned(OnDispatched) then OnDispatched(False);Exit;end;
  Inc(FLibraryOpenSerial);
  var Alive: TFunc<Boolean> := FLogoWindowAlive; var Serial:=FLibraryOpenSerial;
  var Task:=ScheduleIPTVTask('library-open:'+Entry.ItemKey+':'+TGUID.NewGuid.ToString,tpPlayback,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Locator:=Default(TLibraryLocator); var Current:=Default(TLibraryEntry);
      var Found:=False; var Playable:=False; var ResolutionFailed:=False;
      try Found:=ReadVerifiedLibraryLocator(Entry,Current,Locator,
        function:Boolean begin Result:=Cancel.Cancelled; end);
        if Found and (Current.Kind='Live TV') and StartsText('xtream/live/',Current.ProviderID) then
        begin
          try
            Locator.URL:=ResolveStoredXtreamLiveURL(Locator.URL,Current.ProviderID,
              function:Boolean begin Result:=Cancel.Cancelled; end);
            ResolutionFailed:=Locator.URL='';
          except ResolutionFailed:=True; end;
        end;
        if Found and not ResolutionFailed then Playable:=IsLibraryPlaybackReference(Locator.URL);
      except end;
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        var Dispatched:=False;
        try
          if not Alive() or (Serial<>FLibraryOpenSerial) or not Assigned(FrmMain) then Exit;
          if Cancel.Cancelled then Exit;
          // Recheck after the locator lookup; Stop/profile change/manual playback
          // during that second asynchronous stage must cancel automatic opens.
          if Assigned(StillCurrent) and not StillCurrent() then Exit;
          if ResolutionFailed then
          begin
            PlayerMessage(IPTVText('The provider could not prepare this live format. Check source options or account access.',
              'تعذر تجهيز صيغة البث لدى المزود. تحقق من إعدادات المصدر وصلاحية الاشتراك.'));
            Exit;
          end;
          if not Found then
          begin
            if (Current.ItemKey<>'') and not LibraryEntryStillMatches(Entry,Current) then
              PlayerMessage(IPTVText('The provider changed this title. Search the library again before playing it.',
                'غيّر المزود بيانات العنصر. أعد البحث في المكتبة قبل تشغيله.'))
            else if not Assigned(StillCurrent) then
            begin OpenLibraryEntryLegacy(Entry);Dispatched:=True;end;
            Exit;
          end;
          if not PermitPolicyCategory(Current.SourceKey,Current.CategoryKey) then Exit;
          if StartsText('stalker-title://',Locator.URL) or StartsText('xtream-series://',Locator.URL) then
          begin
            // Automatic next-episode playback only accepts an exact episode URL.
            if Assigned(StillCurrent) then Exit;
            if Entry.SourceKey<>CurrentSourceKey then
            begin OpenLibraryEntryLegacy(Current);Dispatched:=True;Exit;end;
            // Parent series need not fit in the 2,000-row compatibility window.
            // The detail loader captures values, so this temporary row is safe to free.
            var Channel:=TIPTVChannel.Create;
            try
              Channel.Name:=Current.Title; Channel.Group:=Current.Group;
              Channel.StreamUrl:=Locator.URL; Channel.MediaKind:=Current.Kind;
              Channel.ProviderID:=Current.ProviderID; Channel.FavoriteKey:=Current.ItemKey;
              Channel.HistoryKey:=Current.ItemKey;
              Channel.LogoUrl:=Entry.Artwork; Channel.ArtworkPrimary:=Entry.Artwork;
              Channel.ArtworkCandidates:=Copy(Entry.ArtworkCandidates);
              Channel.Rating:=Entry.Rating; Channel.RatingSource:=Entry.RatingSource;
              Channel.Synopsis:=Entry.Synopsis; Channel.Capabilities:=Entry.Capabilities;
              Channel.SeriesKey:=Current.SeriesKey;
              var Delimiter:=Pos(#0,Current.CategoryKey);
              if Delimiter>0 then Channel.ProviderCategoryID:=Copy(Current.CategoryKey,Delimiter+1,MaxInt);
              PlayStalkerTitle(Channel);Dispatched:=True;
            finally Channel.Free; end;
            Exit;
          end;
          if StartsText('stalker-cached://',Locator.URL) then
          begin
            if not Assigned(StillCurrent) then
            begin OpenLibraryEntryLegacy(Entry);Dispatched:=True;end;
            Exit;
          end;
          var ResumeKey:=''; if Current.Kind<>'Live TV' then ResumeKey:=Current.ItemKey;
          if StartsText('stalker-cmd://',Locator.URL) then
          begin
            if (Locator.Portal='') or (Locator.MAC='') then
            begin
              if not Assigned(StillCurrent) then
              begin OpenLibraryEntryLegacy(Entry);Dispatched:=True;end;
              Exit;
            end;
            if not BindIPTVConnectionAccount(Current.SourceKey,IPTVProviderAccountIdentity(Locator.Portal,Locator.MAC)) then
            begin PlayerMessage('The provider account budget could not be verified. Reopen the source profile.'); Exit; end;
            FrmMain.TrackIndexedIPTVPlayback(Current);
            FrmMain.WatchStalkerChannel(Locator.Portal,Locator.MAC,
              TNetEncoding.URL.Decode(Copy(Locator.URL,Length('stalker-cmd://')+1,MaxInt)),
              Current.Title,ResumeKey,False,Current.SourceKey,Current.CategoryKey);
            Dispatched:=True;
          end
          else if Playable then
          begin
            var Options:=TStringList.Create;
            try
              for var Option in Locator.Options do Options.Add(Option);
              if StartsText('xtream/',Current.ProviderID) then
              begin
                var Account:=IPTVConnectionAccountIdentity(Current.SourceKey);
                if Account='' then Account:=IPTVStoredPlaybackAccountIdentity(Locator.URL,Current.ProviderID,Locator.Portal,Locator.MAC);
                if (Account='') or not BindIPTVConnectionAccount(Current.SourceKey,Account) then
                begin PlayerMessage('Reopen this source profile to verify its account connection budget.'); Exit; end;
              end;
              FrmMain.TrackIndexedIPTVPlayback(Current);
              FrmMain.WatchPlaylistStream(Locator.URL,Current.Title,Options,ResumeKey,
                Current.SourceKey,Current.CategoryKey,Current.Kind<>'Live TV');
              Dispatched:=True;
            finally Options.Free; end;
          end
          else
          begin
            if not Assigned(StillCurrent) then
            begin OpenLibraryEntryLegacy(Entry);Dispatched:=True;end;
            Exit;
          end;
          if not KeepOpenDuringPlayback then Close;
        finally
          try
            if Dispatched and Found and (Current.ItemKey<>'') then RememberIndexedEntry(Current);
          finally
            if Assigned(OnDispatched) then OnDispatched(Dispatched);
          end;
        end;
      end));
    end);
  if Task=nil then
  begin
    if Assigned(OnDispatched) then OnDispatched(False);
    PlayerMessage(IPTVText('Background queue is busy. Try again shortly.','طابور المهام مشغول. حاول مرة أخرى بعد قليل.'));
  end;
end;

procedure TFrmIPTV.SyncCurrentLibrary(Quiet:Boolean);
begin
  if (FLibrarySyncToken<>nil) and not FLibrarySyncToken.Cancelled then
  begin PlayerMessage(IPTVText('A source synchronization is already running.','مزامنة المصدر قيد التشغيل بالفعل.')); Exit; end;
  var Source:=FLastM3USource; var MAC:=''; var Scope:=CurrentSourceKey;
  var ForcePlaylist:=not FXtreamTyped;
  if FStalkerPortal<>'' then begin Source:=FStalkerPortal; MAC:=FStalkerMAC; ForcePlaylist:=False; end;
  if (Source='') or (Scope='') then
  begin PlayerMessage(IPTVText('Open a source first.','افتح مصدرًا أولًا.')); Exit; end;
  var Alive: TFunc<Boolean> := FLogoWindowAlive;
  FCoreStatus:=IPTVText('Synchronizing library in batches of 250...','تجري مزامنة المكتبة على دفعات من ٢٥٠ عنصرًا...');
  FLibrarySyncToken:=ScheduleIPTVTask('library-sync:'+Scope,tpBackground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var LastNotice:UInt64:=0;
      var LastEmptySearchRefresh:UInt64:=0;
      var Answer:=Default(TIPTVCatalogSyncResult);
      try Answer:=SyncLibrarySource(Scope,Source,MAC,
        function:Boolean begin Result:=Cancel.Cancelled; end,
        procedure(Count:Int64)
        begin
          var Tick:=GetTickCount64;
          if Tick-LastNotice<1000 then Exit; LastNotice:=Tick;
          TThread.Queue(nil,TThreadProcedure(procedure
          begin
            if Alive() and (FLibrarySyncToken=Cancel) and (Scope=CurrentSourceKey) then
            begin
              FCoreStatus:=Format(IPTVText('Indexed %d entries...','تمت فهرسة %d عنصر...'),[Count]);
              // Partial index pages become usable during the import, independently of posters.
              if not FIndexedAvailable then RefreshIndexedCatalog(False)
              else if ForcePlaylist and FFilteredChannels.Virtual and
                (FIndexedQuery.Search<>'') and not FIndexedCounting and
                (FIndexedCount.CachedCount=0) and
                (Tick-LastEmptySearchRefresh>=5000) then
              begin
                LastEmptySearchRefresh:=Tick;
                RefreshIndexedCatalog(False);
              end;
            end;
          end));
        end,ForcePlaylist);
      except Answer.Complete:=False; Answer.Error:='Source synchronization could not finish.'; end;
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if not Alive() or (FLibrarySyncToken<>Cancel) then Exit;
        FLibrarySyncToken:=nil;
        if Scope<>CurrentSourceKey then Exit;
        if Answer.Complete then FCoreStatus:=Format(IPTVText('Source index complete: %d entries.','اكتملت فهرسة المصدر: %d عنصر.'),[Answer.Count])
        else if Answer.Cancelled then FCoreStatus:=IPTVText('Synchronization cancelled. Existing favorites and progress were preserved.',
          'أُلغيت المزامنة. احتُفظ بالمفضلة وتقدم المشاهدة.')
        else FCoreStatus:=IPTVText('Synchronization remains partial: ','المزامنة غير مكتملة: ')+Answer.Error;
        RefreshIndexedCatalog(False);
        if Visible and not Quiet then PlayerMessage(FCoreStatus);
      end));
    end);
  if FLibrarySyncToken=nil then FCoreStatus:=IPTVText('Background queue is busy.','طابور المهام مشغول.');
end;

procedure TFrmIPTV.ChangeLibraryUser;
begin
  var Alive: TFunc<Boolean> := FLogoWindowAlive;
  var Work:=ScheduleIPTVTask('catalog:'+UIntToStr(NativeUInt(Self))+':profiles:'+TGUID.NewGuid.ToString,tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Profiles:TArray<TLibraryProfile>:=nil; var OK:=False;
      try Profiles:=TLibraryIndex.Profiles; OK:=True; except end;
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if not Alive() or Cancel.Cancelled then Exit;
        if not OK then begin PlayerMessage(IPTVText('Viewer profiles are unavailable.','ملفات المشاهدة غير متاحة.')); Exit; end;
        var Names:TArray<string>; SetLength(Names,Length(Profiles)+1);
        for var I:=0 to High(Profiles) do Names[I]:=Profiles[I].Name;
        Names[High(Names)]:=IPTVText('Create viewer profile...','إنشاء ملف مشاهد...');
        var Choice:=PlayerChooseSubtitle(Names,IPTVText('Viewer profile','ملف المشاهد'));
        if Choice<0 then Exit;
        var Profile:=''; var Name:='';
        if Choice=High(Names) then
        begin
          if not PlayerInput(IPTVText('New viewer','مشاهد جديد'),IPTVText('Name','الاسم'),Name) then Exit;
          if Trim(Name)='' then Exit;
        end
        else if Choice<Length(Profiles) then Profile:=Profiles[Choice].ID else Exit;
        if Assigned(FrmMain) then FrmMain.mnuStopClick(nil);
        Inc(FLibraryOpenSerial); Inc(FLibraryQuerySerial);
        var Change:=ScheduleIPTVTask('catalog:'+UIntToStr(NativeUInt(Self))+':profile-change:'+TGUID.NewGuid.ToString,tpForeground,
          procedure(const ChangeCancel:IIPTVCancelToken)
          begin
            var Changed:=False;
            try
              if not FlushIPTVUserState(1500) then raise EAbort.Create('State pending');
              if ChangeCancel.Cancelled then Exit;
              if Profile='' then Profile:=TLibraryIndex.CreateProfile(Name);
              TLibraryIndex.SetActiveProfile(Profile); CacheIPTVActiveProfile(Profile); Changed:=True;
            except end;
            TThread.Queue(nil,TThreadProcedure(procedure
            begin
              if not Alive() then Exit;
              if not Changed then begin PlayerMessage(IPTVText('The viewer profile could not be changed.','تعذر تغيير ملف المشاهد.')); Exit; end;
              FCoreProfile:=Profile; FRecentChannels.Clear;
              var History:=TAppSettings.Create(GetIniPath);
              try FRecentChannels.CommaText:=History.ReadString(ViewerHistorySection,'Keys',''); finally History.Free; end;
              LoadFavorites; RebuildCategories; FilterChannels;
            end));
          end);
        if Change=nil then PlayerMessage(IPTVText('The background queue is busy.','طابور الخلفية مشغول.'));
      end));
    end);
  if Work=nil then PlayerMessage(IPTVText('The background queue is busy.','طابور الخلفية مشغول.'));
end;

procedure TFrmIPTV.CoreLibraryAction(Code:Integer);
begin
  case Code of
    30: SyncCurrentLibrary;
    31: begin if FLibrarySyncToken<>nil then FLibrarySyncToken.Cancel; end;
    32: BrowseLibraryPage(lmSearch,'',0);
    33: ShowCachedCollection(lmWatchlist);
    34: ShowCachedCollection(lmHistory);
    35: ShowCachedCollection(lmUnwatched);
    36: ShowCachedCollection(lmRecommendations);
    37: ChangeLibraryUser;
    38:
      begin
        var State:=IPTVUserStateStatus;
        PlayerMessage(FCoreStatus+sLineBreak+Format('Pending state writes: %d; writing: %d',[State.Pending,Ord(State.Writing)])+sLineBreak+State.LastError);
      end;
    40: if Assigned(FrmMain) then FrmMain.ShowIPTVPlaybackDiagnostics;
    41: if Assigned(FrmMain) then FrmMain.AddIPTVBookmark;
    42: if Assigned(FrmMain) then FrmMain.ShowIPTVBookmarks;
    43: if Assigned(FrmMain) then FrmMain.SaveIPTVTrackPreferences;
    44: ConfigureSourceConnections;
    45: ConfigureStalkerDevice;
    46: ConfigureEPGMapping;
    47: ImportExtraEPG;
    48: ExportCompleteLibrary;
    49: RestoreCompleteLibrary;
    50: ScheduleSelectedRecording;
    51: if Assigned(FrmMain) then FrmMain.ShowIPTVRecordingJobs;
    52: ConfigureDownloadRate;
    53: CorrectMetadataMatch;
    54: ShowMetadataExtras;
    55: AddSelectedMultiview;
    56: if Assigned(FrmMain) then FrmMain.ShowRecurringRecordingRules;
    57: if Assigned(FrmMain) then FrmMain.ShowEPGRecordingRules;
    58: ToggleCatalogChannelGrouping;
  end;
end;
