{ User-facing integration for the existing IPTV services. Included by IPTVForm.
  Keeps the owner-drawn catalog, DFM, card layout and animation code unchanged. }

function IPTVText(const English, Arabic: string): string;
begin
  if PlayerIsArabic then Result := Arabic else Result := English;
end;

function DownloadPolicyGuard(const Scope, Category: string): TFunc<Boolean>;
begin
  // Each worker owns its closure. No window or channel pointer crosses threads.
  var LastCheck: UInt64 := 0;
  var Allowed := False;
  Result := function: Boolean
  begin
    var Tick := GetTickCount64;
    if (LastCheck=0) or (Tick-LastCheck>=1000) then
    begin
      Allowed := False;
      try
        var Policy := TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),Scope);
        try Allowed := Policy.MayAccess(Category); finally Policy.Free; end;
      except Allowed := False; end;
      LastCheck := Tick;
    end;
    Result := Allowed;
  end;
end;

function SavedProfileScope(Store: TAppSettings; const ID: string; NativeXtream: Boolean = True): string;
begin
  Result := '';
  var Section := 'Profile_'+ID;
  var Kind := Store.ReadString(Section,'Type','');
  var Endpoint := Trim(Store.ReadString(Section,'ServerUrl',''));
  var Login := Trim(Store.ReadString(Section,'UsernameOrMac',''));
  if SameText(Kind,'StalkerMac') then
    Exit(THashSHA2.GetHashString(Endpoint+#0+UpperCase(Login)));
  if SameText(Kind,'Xtream') then
  begin
    Endpoint := Endpoint.TrimRight(['/'])+'/get.php?username='+TNetEncoding.URL.Encode(Login)+
      '&password='+TNetEncoding.URL.Encode(Trim(Store.ReadString(Section,'Password','')))+
      '&type=m3u_plus&output=ts';
    Exit(ScopedPlaylistKey(Endpoint,NativeXtream));
  end;
  if SameText(Kind,'LocalFile') and (Endpoint<>'') then Endpoint := ExpandFileName(Endpoint);
  if SameText(Kind,'M3UUrl') or SameText(Kind,'LocalFile') then
    Exit(ScopedPlaylistKey(Endpoint,False));
  if SameText(Kind,'Demo') then Result := ScopedPlaylistKey('',False);
end;

function TFrmIPTV.SavedLibraryScopes: TArray<string>;
begin
  var Store := TAppSettings.Create(GetIniPath);
  var IDs := TStringList.Create;
  var Scopes := TList<string>.Create;
  try
    Scopes.Add(CurrentSourceKey);
    Store.ReadSection('Profiles',IDs);
    for var ID in IDs do
    begin
      var Scope := SavedProfileScope(Store,ID);
      if (Scope<>'') and (Scopes.IndexOf(Scope)<0) and (Scopes.Count<32) then Scopes.Add(Scope);
      var FallbackScope := SavedProfileScope(Store,ID,False);
      if (FallbackScope<>'') and (Scopes.IndexOf(FallbackScope)<0) and (Scopes.Count<32) then Scopes.Add(FallbackScope);
    end;
    Result := Scopes.ToArray;
  finally Scopes.Free; IDs.Free; Store.Free; end;
end;

function TFrmIPTV.LibraryProfileInfo(const Scope: string; out ID, DisplayName: string): Boolean;
begin
  ID := ''; DisplayName := IPTVText('Current source','المصدر الحالي'); Result := False;
  var Store := TAppSettings.Create(GetIniPath);
  var IDs := TStringList.Create;
  try
    Store.ReadSection('Profiles',IDs);
    for var Candidate in IDs do
      if (SavedProfileScope(Store,Candidate)=Scope) or (SavedProfileScope(Store,Candidate,False)=Scope) then
      begin
        ID := Candidate; DisplayName := Store.ReadString('Profiles',ID,DisplayName);
        Exit(True);
      end;
    Result := Scope=CurrentSourceKey;
  finally IDs.Free; Store.Free; end;
end;

procedure TFrmIPTV.LibraryToolsKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if (Key=Ord('T')) and (ssCtrl in Shift) and (ssShift in Shift) then
  begin Key := 0; ShowLibraryActions(nil); end
  else if (Key=VK_ESCAPE) and not pnlWelcomeHub.Visible then
  begin
    // One step back at a time: the search, an open series, the window.
    Key := 0;
    if edtSearch.Text<>'' then edtSearch.Clear
    else if Assigned(FStudioSurface.FSeriesPane) and FStudioSurface.FSeriesPane.Visible then
    begin
      var Tool := FStudioSurface.FBackTool;
      FStudioSurface.CloseSeriesPane;
      if Tool>=0 then OpenPage(Tool); // back to the page the series came from
    end
    else btnCloseClick(nil);
  end;
end;

class procedure TFrmIPTV.AddLibraryActionItems(Root: TMenuItem; OnClick: TNotifyEvent; GroupLive: Boolean);
  procedure Add(Parent: TMenuItem; Code: Integer; const English, Arabic: string);
  begin
    var Item := TMenuItem.Create(Parent.Owner);
    Item.Caption := IPTVText(English,Arabic); Item.Tag := Code;
    Item.OnClick := OnClick; Parent.Add(Item);
  end;
  function Group(Parent: TMenuItem; const English, Arabic: string): TMenuItem;
  begin
    Result := TMenuItem.Create(Parent.Owner);
    Result.Caption := IPTVText(English,Arabic); Parent.Add(Result);
  end;
var Sub: TMenuItem;
begin
  Sub:=Group(Root,'Library','المكتبة');
  Add(Sub,1,'Search saved library...','بحث في المكتبة المحفوظة...');
  Add(Sub,2,'Favorites across sources...','المفضلة عبر المصادر...');
  Add(Sub,3,'Continue watching movies...','متابعة مشاهدة الأفلام...');
  Add(Sub,4,'Recently added...','المضاف حديثًا...');
  Add(Sub,0,'-','-');
  Add(Sub,32,'Browse indexed library...','تصفح المكتبة المفهرسة...');
  Add(Sub,33,'Watchlist...','قائمة المشاهدة...');
  Add(Sub,34,'Viewing history...','سجل المشاهدة...');
  Add(Sub,35,'Unwatched...','غير المشاهد...');
  Add(Sub,36,'Local suggestions...','اقتراحات محلية...');
  Add(Sub,0,'-','-');
  Add(Sub,5,'Radio / load more stations','الراديو / تحميل محطات إضافية');
  Sub:=Group(Root,'Catch-up and guide','الأرشيف ودليل البرامج');
  Add(Sub,6,'Catch-up for selected channel...','أرشيف القناة المحددة...');
  Add(Sub,7,'Catch-up time zone...','توقيت خادم الأرشيف...');
  Add(Sub,0,'-','-');
  Add(Sub,46,'Map programme guide channel...','ربط القناة بدليل البرامج...');
  Add(Sub,47,'Import extra XMLTV / gzip / XZ guide...','استيراد دليل XMLTV أو gzip أو XZ إضافي...');
  Sub:=Group(Root,'Recording and downloads','التسجيل والتنزيل');
  Add(Sub,50,'Schedule selected live channel...','جدولة تسجيل القناة المحددة...');
  Add(Sub,51,'Recording jobs...','مهام التسجيل...');
  Add(Sub,56,'Recurring recording rules...','قواعد التسجيل المتكرر...');
  Add(Sub,57,'EPG recording rules...','قواعد التسجيل من دليل البرامج...');
  Add(Sub,0,'-','-');
  Add(Sub,10,'Download selected movie...','تنزيل الفيلم المحدد...');
  Add(Sub,11,'Manage downloads...','إدارة التنزيلات...');
  Add(Sub,52,'Download bandwidth limit...','حد سرعة التنزيل...');
  Sub:=Group(Root,'Playback','التشغيل');
  Add(Sub,40,'Playback diagnostics...','تشخيص التشغيل...');
  Add(Sub,41,'Bookmark current playback...','إضافة علامة للمشاهدة الحالية...');
  Add(Sub,42,'Playback bookmarks...','علامات المشاهدة...');
  Add(Sub,43,'Remember audio and subtitle tracks','حفظ مساري الصوت والترجمة');
  Add(Sub,0,'-','-');
  Add(Sub,55,'Add channel to multiview...','إضافة القناة للمشاهدة المتعددة...');
  if GroupLive then Add(Sub,58,'Show every channel variant separately','عرض كل نسخة قناة على حدة')
  else Add(Sub,58,'Group verified channel variants','تجميع نسخ القنوات الموثقة');
  Sub:=Group(Root,'Metadata','بيانات المحتوى');
  Add(Sub,15,'Configure TMDB...','إعداد TMDB...');
  Add(Sub,53,'Correct TMDB match...','تصحيح تطابق TMDB...');
  Add(Sub,54,'Metadata extras...','تفاصيل إضافية للمحتوى...');
  Sub:=Group(Root,'Parental controls','الرقابة الأبوية');
  Add(Sub,20,'Set or change parental PIN...','تعيين أو تغيير الرقم الأبوي...');
  Add(Sub,21,'Unlock source for five minutes...','فتح المصدر لمدة خمس دقائق...');
  Add(Sub,22,'Lock source now','قفل المصدر الآن');
  Add(Sub,0,'-','-');
  Add(Sub,23,'Restrict selected category...','قفل تصنيف العنصر المحدد...');
  Add(Sub,24,'Remove restriction from category...','إزالة قفل تصنيف...');
  Add(Sub,25,'Hide selected category...','إخفاء تصنيف العنصر المحدد...');
  Add(Sub,26,'Unhide a category...','إظهار تصنيف مخفي...');
  Sub:=Group(Root,'Source and maintenance','المصدر والصيانة');
  Add(Sub,30,'Synchronize complete source library...','مزامنة مكتبة المصدر كاملة...');
  Add(Sub,31,'Cancel library synchronization','إلغاء مزامنة المكتبة');
  Add(Sub,38,'Library synchronization status','حالة مزامنة المكتبة');
  Add(Sub,0,'-','-');
  Add(Sub,12,'Export source collection...','تصدير مفضلة وتقدم المصدر...');
  Add(Sub,13,'Import source collection...','استيراد مفضلة وتقدم المصدر...');
  Add(Sub,48,'Back up complete library...','نسخ المكتبة كاملة احتياطيًا...');
  Add(Sub,49,'Restore complete library...','استعادة المكتبة كاملة...');
  Add(Sub,0,'-','-');
  Add(Sub,14,'Subscription information...','معلومات الاشتراك...');
  Add(Sub,44,'Source connection limit...','حد اتصالات المصدر...');
  Add(Sub,45,'Stalker device profile...','بيانات جهاز Stalker...');
  Add(Sub,37,'Switch viewer profile...','تغيير ملف المشاهد...');
end;

procedure TFrmIPTV.RunLibraryAction(Code: Integer);
begin
  var Item := TMenuItem.Create(nil);
  try
    Item.Tag := Code;
    LibraryActionClick(Item);
  finally Item.Free; end;
end;

procedure TFrmIPTV.ShowLibraryActions(Sender: TObject);
begin
  if FClosingForm then Exit;
  var Menu := TPopupMenu(FindComponent('IPTVLibraryActions'));
  if (Menu<>nil) and PlayerMenuJustClosed(Menu.Items) then Exit; // the second press only closes
  ClosePlayerMenus;
  if Menu=nil then
  begin
    Menu := TPopupMenu.Create(Self); Menu.Name := 'IPTVLibraryActions';
    AddLibraryActionItems(Menu.Items, LibraryActionClick, FGroupLiveChannels);
  end;
  if (Sender is TControl) and (GetParentForm(TControl(Sender)) is TForm) then
  begin
    var Anchor := TControl(Sender);
    var X := 0;
    if PlayerIsArabic then X := Anchor.Width;
    ShowPlayerMenu(TForm(GetParentForm(Anchor)),Menu.Items,
      Anchor.ClientToScreen(Point(X,Anchor.Height)),0,nil,PlayerIsArabic);
  end
  else
    ShowPlayerMenu(Self,Menu.Items,ClientToScreen(Point(MulDiv(24,CurrentPPI,96),
      MulDiv(54,CurrentPPI,96))),0,nil,PlayerIsArabic);
end;

procedure TFrmIPTV.ShowCachedCollection(Mode:TLibraryMode);
begin
  if (Mode=lmHistory) and OpenPage(0) then Exit;
  if (Mode=lmRecentlyAdded) and OpenPage(2) then Exit;
  var Search:='';
  if (Mode=lmSearch) and not PlayerInput(IPTVText('Search library','البحث في المكتبة'),
    IPTVText('Title or group','اسم أو تصنيف'),Search) then Exit;
  BrowseLibraryPage(Mode,Search,0);
end;

procedure TFrmIPTV.OpenLibraryEntryLegacy(const Entry: TLibraryEntry);
begin
  if (Entry.ItemKey='') or not PermitPolicyCategory(Entry.SourceKey,Entry.CategoryKey) then Exit;
  if FRequest<>nil then
  begin
    PlayerMessage(IPTVText('Wait for the current source to finish loading.', 'انتظر اكتمال تحميل المصدر الحالي.'));
    Exit;
  end;
  if Entry.SourceKey<>CurrentSourceKey then
  begin
    var ID, Name: string;
    if not LibraryProfileInfo(Entry.SourceKey,ID,Name) or (ID='') then Exit;
    ConnectSavedProfile(ID);
  end;
  FPendingLibraryEntry := Entry;
  FPendingLibraryAttempted := False; FIndexedResolvePending := False;
  FPendingLibraryDeadline := GetTickCount64+120000;
  FPendingLibraryTimer.Enabled := True;
  PendingLibraryTick(nil);
end;

procedure TFrmIPTV.PendingLibraryTick(Sender: TObject);
begin
  if FClosingForm or (FPendingLibraryEntry.ItemKey='') then
  begin FPendingLibraryTimer.Enabled := False; Exit; end;
  if GetTickCount64>=FPendingLibraryDeadline then
  begin
    FPendingLibraryTimer.Enabled := False; FPendingLibraryEntry := Default(TLibraryEntry);
    if Visible then PlayerMessage(IPTVText('The title could not be verified in the current provider catalog.',
      'تعذر التحقق من العنصر في كتالوج المزود الحالي.'));
    Exit;
  end;
  if (FRequest<>nil) or FCatalogPreview or FCachePreparing then Exit;
  var Entry := FPendingLibraryEntry;
  if Entry.SourceKey<>CurrentSourceKey then
  begin FPendingLibraryTimer.Enabled := False; FPendingLibraryEntry := Default(TLibraryEntry); Exit; end;
  if (Entry.Kind='Series') and not FPendingLibraryAttempted then
  begin
    var Locator:TLibraryLocator;
    try
      if ReadLibraryLocator(Entry.SourceKey,Entry.ItemKey,Locator) and
        (StartsText('stalker-title://',Locator.URL) or StartsText('xtream-series://',Locator.URL)) then
      begin
        FPendingLibraryTimer.Enabled:=False; FPendingLibraryEntry:=Default(TLibraryEntry);
        OpenLibraryEntry(Entry); Exit;
      end;
    except end;
  end;
  for var Channel in FChannels do
    if Channel.FavoriteKey=Entry.ItemKey then
    begin
      FPendingLibraryTimer.Enabled := False; FPendingLibraryEntry := Default(TLibraryEntry);
      // A recycled provider ID must not silently play another title.
      if not SameText(Trim(Channel.Name),Trim(Entry.Title)) then
      begin
        PersistLibraryIndex;
        PlayerMessage(IPTVText('The provider changed this title. Search the library again before playing it.',
          'غيّر المزود بيانات هذا العنصر. أعد البحث في المكتبة قبل تشغيله.'));
        Exit;
      end;
      PlayIndexedItem(Entry); Exit;
    end;
  if FPendingLibraryAttempted then
  begin
    if FIndexedResolvePending or (FXtreamPending<>[]) or FRadioPending then Exit;
    if Entry.Radio and (FStalkerPortal<>'') and (FRadioNextPage>0) then
    begin LoadMoreRadio; Exit; end;
    FPendingLibraryDeadline := 0; Exit;
  end;
  FPendingLibraryAttempted := True;
  if FXtreamTyped and ((Entry.Kind='Movies / VOD') or (Entry.Kind='Series')) then
  begin
    var Section := 2; if Entry.Kind='Series' then Section := 3;
    ChangeLibrarySection(FLibrarySections[Section]); RequestSelectedStalkerPage(False); Exit;
  end;
  if (FStalkerPortal<>'') and ((Entry.Kind='Movies / VOD') or (Entry.Kind='Series')) then
  begin
    var Kind := 'vod'; if Entry.Kind='Series' then Kind := 'series';
    if StartsText('vod/',Entry.ProviderID) then Kind := 'vod'
    else if StartsText('series/',Entry.ProviderID) then Kind := 'series';
    var ResolveID := Entry.ProviderID; if Entry.Kind='Series' then ResolveID := '';
    var Category := Entry.CategoryKey;
    var Delimiter := Pos(#0,Category);
    if Delimiter>0 then Category := Copy(Category,Delimiter+1,MaxInt) else Category := '*';
    var Alive: TFunc<Boolean> := FLogoWindowAlive; var Generation := FPreviewGeneration;
    FIndexedResolvePending := True;
    LoadStalkerPage(FStalkerPortal,FStalkerMAC,Kind,Category,Entry.Group,1,
      function: Boolean begin Result := Alive() and (Generation=FPreviewGeneration); end,
      procedure(Content: string; Success: Boolean; Rows, Total, RequestedPage: Integer)
      begin
        TThread.Queue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or (Generation<>FPreviewGeneration) then Exit;
          FIndexedResolvePending := False;
          if FPendingLibraryEntry.ItemKey<>Entry.ItemKey then Exit;
          if Success then
          begin
            var Items := TObjectList<TIPTVChannel>.Create(True);
            try
              var Guide: string; ParseCatalog(Content,Items,Guide); MergeStalkerTitles(Items);
            finally Items.Free; end;
          end;
          PendingLibraryTick(nil);
        end));
      end,nil,ResolveID,nil,Category,Entry.Title);
    Exit;
  end;
  if Entry.Radio and (FStalkerPortal<>'') then
  begin LoadMoreRadio; Exit; end;
  FPendingLibraryDeadline := 0;
end;

// A download that found the provider's only connection busy (a stream was
// playing) waits paused; once the connection is free it starts by itself.
procedure TFrmIPTV.OfflineRetryTick(Sender: TObject);
begin
  if FClosingForm or not Assigned(FOfflineQueue) or FOfflineWorkerRunning then Exit;
  var Waiting := False; var Resumed := False;
  for var Status in FOfflineQueue.Snapshot do
    if (Status.State=oqPaused) and (Status.LastResult=odBusy) and not Status.NeedsAuthorization then
    begin
      Waiting := True;
      if IPTVConnectionsInUse(Status.SourceKey) < IPTVConnectionLimit(Status.SourceKey) then
        Resumed := FOfflineQueue.Resume(Status.ID) or Resumed;
    end;
  if Resumed then StartOfflineWorker
  else if not Waiting then FOfflineRetryTimer.Enabled := False;
end;

procedure TFrmIPTV.StartOfflineWorker;
begin
  if Assigned(FOfflineQueue) then
  begin
    if FOfflineRetryTimer = nil then
    begin
      FOfflineRetryTimer := TTimer.Create(Self);
      FOfflineRetryTimer.Interval := 15000;
      FOfflineRetryTimer.OnTimer := OfflineRetryTick;
    end;
    FOfflineRetryTimer.Enabled := True;
  end;
  if FOfflineWorkerRunning or not Assigned(FOfflineQueue) then Exit;
  var Queue := FOfflineQueue; var Alive: TFunc<Boolean> := FLogoWindowAlive;
  if Assigned(FOfflineThread) then
  begin FOfflineThread.WaitFor; FreeAndNil(FOfflineThread); end;
  FOfflineWorkerRunning := True;
  FOfflineThread := TThread.CreateAnonymousThread(procedure
  begin
    try
      try while Queue.RunNext do ; except end;
    finally
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if not Alive() then Exit;
        FOfflineWorkerRunning := False;
        for var Status in Queue.Snapshot do
          if Status.State=oqQueued then
          begin StartOfflineWorker; Break; end;
        if Assigned(FrmMain) then FrmMain.ShowOSD(IPTVText('Download queue updated', 'تم تحديث طابور التنزيل'));
      end));
    end;
  end);
  FOfflineThread.FreeOnTerminate := False;
  try FOfflineThread.Start;
  except FOfflineWorkerRunning := False; FreeAndNil(FOfflineThread); raise; end;
end;

function OfflineStateLabel(State:TQueueState):string;
begin
  case State of
    oqQueued:Result:='Queued'; oqRunning:Result:='Downloading';
    oqPaused:Result:='Paused'; oqComplete:Result:='Complete';
    oqFailed:Result:='Failed'; oqCancelled:Result:='Cancelled';
  else Result:='Unknown'; end;
end;

procedure TFrmIPTV.OfflineAction(const Row:TQueueStatus;const Entry:TLibraryEntry;Action:Integer);
begin
  if not Assigned(FOfflineQueue) then Exit;
  var Queue:=FOfflineQueue; var Alive: TFunc<Boolean> := FLogoWindowAlive;
  var Job:=Row; var Title:=Entry; // for the work in the background
  if Action=0 then Queue.Pause(Job.ID)
  else if Action=2 then Queue.Cancel(Job.ID)
  else if Action=4 then
  begin
    var Reason:=IPTVText('Direct MP4, MKV and TS are supported. Finite unencrypted HLS supports TS or fMP4 segments, byte ranges and isolated HTTPS CDN requests. Choose the matching output container.',
      'يدعم التنزيل MP4 وMKV وTS، وقوائم HLS المنتهية وغير المشفرة بمقاطع TS أو fMP4 مع نطاقات البايت وخوادم CDN الآمنة. اختر الحاوية المطابقة.');
    if Job.DetailCode='hls-approved-media-tools-required' then
      Reason:=Reason+sLineBreak+IPTVText('This HLS download requires approved FFmpeg and ffprobe components.',
        'يتطلب تنزيل HLS هذا مكوّني FFmpeg وffprobe معتمدين.');
    if Job.NeedsAuthorization then Reason:=Reason+sLineBreak+IPTVText('Choose Resume to authorize this source for the saved job.',
      'اختر الاستئناف للسماح للمصدر بمتابعة المهمة المحفوظة.');
    if (Job.DetailCode='hls-manifest-changed') or (Job.DetailCode='hls-partial-integrity-failed') then
      Reason:=Reason+sLineBreak+IPTVText('The saved partial no longer matches the source. It was kept for inspection.',
        'الجزء المحفوظ لا يطابق المصدر الحالي. تم الاحتفاظ به للفحص.');
    PlayerMessage(Reason);
  end
  else if Action in [1,3] then
  begin
    if (Title.ItemKey='') or not PermitPolicyCategory(Title.SourceKey,Title.CategoryKey) then
    begin PlayerMessage(IPTVText('Reconnect and synchronize the original source, then check parental access.',
      'أعد اتصال ومزامنة المصدر الأصلي وتحقق من صلاحية الوصول الأبوي.')); Exit; end;
    if Action=3 then
    begin
      if (Job.State<>oqComplete) or not FileExists(Job.Destination) then
      begin PlayerMessage(IPTVText('The completed file is not available.','الملف المكتمل غير موجود.')); Exit; end;
      var Options:=TStringList.Create;
      try if Assigned(FrmMain) then FrmMain.WatchPlaylistStream(Job.Destination,Title.Title,Options,
        Title.ItemKey,Title.SourceKey,Title.CategoryKey,True);
      finally Options.Free; end;
    end
    else
    begin
      var ResumeWork:=ScheduleIPTVTask('offline-rebind:'+Job.ID,tpForeground,
        procedure(const ResumeCancel:IIPTVCancelToken)
        begin
          var Current:TLibraryEntry; var Locator:TLibraryLocator; var Valid:=False;
          try Valid:=ReadVerifiedLibraryLocator(Title,Current,Locator,
            function:Boolean begin Result:=ResumeCancel.Cancelled; end); except end;
          TThread.Queue(nil,TThreadProcedure(procedure
          begin
            if not Alive() or ResumeCancel.Cancelled then Exit;
            if not Valid or not PermitPolicyCategory(Current.SourceKey,Current.CategoryKey) then
            begin PlayerMessage(IPTVText('The saved title or playback link changed. Synchronize the source again.',
              'تغيّر العنوان أو رابط التشغيل المحفوظ. أعد مزامنة المصدر.')); Exit; end;
            var Options:=Copy(Locator.Options);
            if StartsText('stalker-cmd://',Locator.URL) then Options:=Options+[':http-user-agent='+StalkerStreamUserAgent];
            var Bound:=Queue.BindResolver(Current.SourceKey,Current.ItemKey,LibraryDownloadResolver(Current),
              True,DownloadPolicyGuard(Current.SourceKey,Current.CategoryKey),Options,Current.CanonicalKey);
            if (Bound>0) and Queue.Resume(Job.ID) then StartOfflineWorker;
          end));
        end);
      if ResumeWork=nil then PlayerMessage(IPTVText('Background queue is busy. Try again shortly.','طابور المهام مشغول. حاول بعد قليل.'));
    end;
  end;
  if Queue.PersistenceError<>'' then PlayerMessage(IPTVText('Download state could not be saved. Check the data directory.',
    'تعذر حفظ حالة التنزيل. تحقق من مجلد البيانات.'));
end;

procedure TFrmIPTV.ShowOfflineManager;
begin
  if not Assigned(FOfflineQueue) then Exit;
  if OpenPage(1) then Exit;
  var Queue:=FOfflineQueue; var Rows:=Queue.Snapshot; var Alive: TFunc<Boolean> := FLogoWindowAlive;
  var Profile:=FCoreProfile; if Profile='' then Profile:='default';
  var Work:=ScheduleIPTVTask('offline-manager:'+TGUID.NewGuid.ToString,tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Entries:TArray<TLibraryEntry>; SetLength(Entries,Length(Rows));
      try
        var DB:=TLibraryDatabase.Create(function:Boolean begin Result:=Cancel.Cancelled; end);
        try
          for var I:=0 to High(Rows) do
          begin
            var Entry:TLibraryEntry;
            if not DB.FindItem(Rows[I].SourceKey,Rows[I].ItemKey,Profile,Entry) or
              not SameText(Trim(Rows[I].Title),Trim(Copy(Entry.Title,1,512))) or
              ((Rows[I].ContentIdentity<>'') and (Rows[I].ContentIdentity<>Entry.CanonicalKey)) then Continue;
            var Policy:=TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),Entry.SourceKey);
            try if Policy.MayAccess(Entry.CategoryKey) then Entries[I]:=Entry; finally Policy.Free; end;
          end;
        finally DB.Free; end;
      except end;
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if not Alive() or Cancel.Cancelled then Exit;
        var Labels:TArray<string>; SetLength(Labels,Length(Rows));
        for var I:=0 to High(Rows) do
        begin
          if Entries[I].ItemKey='' then Labels[I]:=IPTVText('Saved download — source or access unavailable','تنزيل محفوظ — المصدر أو الإذن غير متاح')
          else Labels[I]:=Entries[I].Title;
          Labels[I]:=Labels[I]+' — '+Translate(OfflineStateLabel(Rows[I].State));
          if Rows[I].TotalBytes>0 then Labels[I]:=Labels[I]+' '+IntToStr(Min(Int64(100),(Rows[I].BytesDone*100) div Rows[I].TotalBytes))+'%';
          if Rows[I].BytesPerSecond>0 then Labels[I]:=Labels[I]+' '+IntToStr(Rows[I].BytesPerSecond div 1024)+' KiB/s';
          if Rows[I].TotalSegments>0 then Labels[I]:=Labels[I]+Format(' [%d/%d]',[Rows[I].SegmentsDone,Rows[I].TotalSegments]);
          if Rows[I].DetailCode='hls-approved-media-tools-required' then
          begin
            Labels[I]:=IPTVText('Approved media tools required','يتطلب أدوات وسائط معتمدة');
            if Entries[I].ItemKey<>'' then
              Labels[I]:=Labels[I]+' — '+Entries[I].Title;
          end
          else if Rows[I].LastResult=odUnsupported then
            Labels[I]:=Labels[I]+' — '+IPTVText('Unsupported stream layout','صيغة البث غير مدعومة للتنزيل');
        end;
        var Cards:TArray<TProfileBoard.TCard>; SetLength(Cards,Length(Rows));
        for var I:=0 to High(Rows) do
        begin
          Cards[I]:=Default(TProfileBoard.TCard);
          Cards[I].Name:=Labels[I]; Cards[I].Glyph:=ugDownload; Cards[I].Plain:=True;
          if Entries[I].ItemKey<>'' then
          begin
            Cards[I].Name:=Entries[I].Title;
            Cards[I].Kind:=Labels[I].Replace(Entries[I].Title+' — ','').Replace(' — '+Entries[I].Title,'');
            Cards[I].Logo:=EntryPicture(Entries[I]);
          end;
        end;
        var Dots:=False;
        var Selected:=ChooseTitle(Self,Translate('Downloads'),'',Translate('Films and episodes you download appear here.'),Cards,Dots);
        if (Selected<0) or (Selected>=Length(Rows)) then Exit;
        var Row:=Rows[Selected]; var Entry:=Entries[Selected];
        var Action:=PlayerChooseSubtitle([
          IPTVText('Pause','إيقاف مؤقت'),IPTVText('Resume / retry','استئناف / إعادة المحاولة'),
          IPTVText('Cancel download','إلغاء التنزيل'),IPTVText('Play completed file','تشغيل الملف المكتمل'),
          IPTVText('Download details','تفاصيل التنزيل')],Labels[Selected]);
        OfflineAction(Row,Entry,Action);
      end));
    end);
  if Work=nil then PlayerMessage(IPTVText('Background queue is busy. Try again shortly.','طابور المهام مشغول. حاول بعد قليل.'));
end;

procedure TFrmIPTV.CompleteGuideRequest(const ID: string; FullSchedule, Success: Boolean);
begin
  if FRequestedGuideID<>ID then Exit;
  var Channel := SelectedChannel;
  if (Channel=nil) or (Channel.ProviderID<>ID) or not Visible then
  begin FRequestedGuideID := ''; Exit; end;
  if not FullSchedule then
  begin RequestProviderGuide(Channel,True); Exit; end;
  var Archive := FRequestedGuideArchive; FRequestedGuideID := '';
  if not PermitPolicyCategory(CurrentSourceKey,ChannelCategoryKey(Channel)) then Exit;
  if Archive then begin ChooseArchiveProgramme(False); Exit; end;
  var Description := FProviderGuide.Describe(ID,TTimeZone.Local.ToUniversalTime(Now));
  if not Success or (Description='') then Description := IPTVText('The provider returned no programme guide for this channel.',
    'لم يُرجع المزود دليل برامج لهذه القناة.');
  if Success and (Length(FProviderGuide.ChannelProgrammes(ID))>0) then ShowChannelGuide(True)
  else PlayerMessage(Channel.Name+sLineBreak+sLineBreak+Description);
end;

procedure TFrmIPTV.ChooseArchiveProgramme(RequestIfMissing: Boolean);
begin
  var Channel := SelectedChannel;
  if (Channel=nil) or FCatalogPreview or Channel.Capabilities.Radio or
    not PermitPolicyCategory(CurrentSourceKey,ChannelCategoryKey(Channel)) then Exit;
  if FStalkerPortal<>'' then begin BrowseStalkerArchive; Exit; end;
  if Channel.Capabilities.ArchiveDays<=0 then
  begin PlayerMessage(IPTVText('Catch-up is not available for this channel in this version.', 'أرشيف هذه القناة غير متاح في هذا الإصدار.')); Exit; end;
  var Scope := CurrentSourceKey; var ItemKey := Channel.FavoriteKey;
  var Programmes := FGuide.ChannelProgrammes(Channel.TvgId);
  if Length(Programmes)=0 then Programmes := FProviderGuide.ChannelProgrammes(Channel.ProviderID);
  var Past := TList<TProgramme>.Create;
  var Labels := TList<string>.Create;
  try
    var NowUTC := TTimeZone.Local.ToUniversalTime(Now);
    for var Programme in Programmes do
      if (Programme.EndUTC<=NowUTC) and (Programme.StartUTC>=NowUTC-Channel.Capabilities.ArchiveDays) then
      begin
        Past.Add(Programme);
        Labels.Add(FormatDateTime('dd/mm hh:nn',TTimeZone.Local.ToLocalTime(Programme.StartUTC))+'  '+Programme.Title);
      end;
    if Past.Count=0 then
    begin
      if RequestIfMissing and FXtreamTyped then
      begin
        FRequestedGuideID := Channel.ProviderID; FRequestedGuideArchive := True;
        RequestProviderGuide(Channel,True); Exit;
      end;
      PlayerMessage(IPTVText('No finished programmes are available within this channel archive window. Load a guide containing earlier programmes.',
        'لا توجد برامج منتهية داخل مدة أرشيف القناة. حمّل دليلًا يحتوي على برامج سابقة.')); Exit;
    end;
    var Selection := PlayerChooseSubtitle(Labels.ToArray,Channel.Name);
    if (Selection<0) or (Selection>=Past.Count) then Exit;
    Channel := SelectedChannel;
    if (Scope<>CurrentSourceKey) or (Channel=nil) or (Channel.FavoriteKey<>ItemKey) then Exit;
    var Store := TAppSettings.Create(GetIniPath);
    var Offset: Integer; var Legacy: Boolean;
    try
      Offset := Store.ReadInteger('Catchup','Offset.'+CurrentSourceKey,0);
      Legacy := Store.ReadBool('Catchup','Legacy.'+CurrentSourceKey,False);
    finally Store.Free; end;
    if not PlayArchiveForSelection(DateTimeToUnix(Past[Selection].StartUTC,True),
      DateTimeToUnix(Past[Selection].EndUTC,True),Offset,Legacy) then
      PlayerMessage(IPTVText('The provider does not offer a supported archive URL for this programme.',
        'لا يوفر المزود رابط أرشيف مدعومًا لهذا البرنامج.'));
  finally Labels.Free; Past.Free; end;
end;

procedure TFrmIPTV.ConfigureMetadata;
begin
  var Token := '';
  if not PlayerInput('TMDB',IPTVText('Enter your TMDB API read token. Leave blank to disable metadata.',
    'أدخل رمز القراءة الخاص بحساب TMDB. اتركه فارغًا لتعطيل البيانات الإضافية.'),Token,True,True) then Exit;
  Token := Trim(Token);
  if (Length(Token)>8192) or TRegEx.IsMatch(Token,'[\x00-\x20]') then
  begin PlayerMessage(IPTVText('Invalid TMDB token.','رمز TMDB غير صالح.')); Exit; end;
  var Store := TAppSettings.Create(GetIniPath);
  try
    if Token='' then Store.DeleteKey('Metadata','ProtectedToken')
    else
    begin
      var Bytes := ProtectIPTVData(TEncoding.UTF8.GetBytes(Token),True,16384);
      if Length(Bytes)=0 then raise EWriteError.Create('Token protection failed');
      Store.WriteString('Metadata','ProtectedToken',TNetEncoding.Base64.EncodeBytesToString(Bytes));
    end;
    Store.WriteBool('Metadata','Enabled',Token<>'');
    Store.WriteString('Metadata','Language',IfThen(PlayerIsArabic,'ar','en'));
    Inc(FMetadataSerial); FMetadataPending := False;
    for var Channel in FChannels do Channel.MetadataAfter := 0;
  finally Token := ''; Store.Free; end;
  UpdateChannelInfoPanel;
end;

procedure TFrmIPTV.LibraryActionClick(Sender: TObject);
begin
  ClosePlayerMenus;
  if FClosingForm or not (Sender is TMenuItem) then Exit;
  var Code := TMenuItem(Sender).Tag;
  if Code>=30 then begin CoreLibraryAction(Code); Exit; end;
  case Code of
    1: ShowCachedCollection(lmSearch);
    2: ShowCachedCollection(lmFavorites);
    3: ShowCachedCollection(lmContinueWatching);
    4: ShowCachedCollection(lmRecentlyAdded);
    5:
      begin
        ChangeLibrarySection(FLibrarySections[1]); FRadioOnly := True;
        edtSearch.Clear; FilterChannels; LoadMoreRadio;
      end;
    6: ChooseArchiveProgramme;
    7:
      begin
        var Store := TAppSettings.Create(GetIniPath);
        try
          var Value := IntToStr(Store.ReadInteger('Catchup','Offset.'+CurrentSourceKey,0));
          if not PlayerInput(IPTVText('Catch-up time zone','توقيت خادم الأرشيف'),
            IPTVText('Server UTC offset in minutes, for example 180 for UTC+3.',
            'فرق توقيت الخادم عن UTC بالدقائق؛ مثال: 180 لتوقيت UTC+3.'),Value,True) then Exit;
          var Offset: Integer;
          if not TryStrToInt(Value,Offset) or (Abs(Int64(Offset))>840) then Exit;
          Store.WriteInteger('Catchup','Offset.'+CurrentSourceKey,Offset);
          var Format := PlayerChooseSubtitle(['Xtream REST','Xtream legacy'],IPTVText('Archive URL format','صيغة رابط الأرشيف'));
          if Format>=0 then Store.WriteBool('Catchup','Legacy.'+CurrentSourceKey,Format=1);
        finally Store.Free; end;
      end;
    10:
      begin
        var Directory := PlayerDataPath('downloads');
        // The picker falls back to Documents for a missing folder; propose the app's own.
        try ForceDirectories(Directory); except end;
        if not NativeChooseFolder(IPTVText('Download folder','مجلد التنزيل'),Directory) then Exit;
        if QueueStalkerMovie(Directory) then Exit;
        var Picked:=SelectedChannel;
        if (Picked<>nil) and StartsText('stalker-cached://',Picked.StreamUrl) then
          PlayerMessage(IPTVText('Open this movie once so the portal provides its stream, then download it.',
            'افتح الفيلم مرة واحدة ليعطي البوابة رابط البث، ثم نزّله.'))
        else if QueueSelection(Directory,True)='' then
          PlayerMessage(IPTVText('Select a direct MP4, MKV or TS movie from an unlocked source. Indexed episodes can be downloaded from the library.',
            'اختر فيلم MP4 أو MKV أو TS مباشرًا من مصدر مفتوح. يمكن تنزيل الحلقات المفهرسة من المكتبة.'))
        else StartOfflineWorker;
      end;
    11: ShowOfflineManager;
    12:
      begin
        var Dialog := TSaveDialog.Create(Self);
        try
          Dialog.Title := IPTVText('Export source collection','تصدير مفضلة وتقدم المصدر');
          Dialog.Filter := LocalizeFilter('IPTV collection (*.json)|*.json'); Dialog.DefaultExt := 'json';
          Dialog.Options := Dialog.Options+[ofOverwritePrompt];
          if ExecutePlayerFileDialog(Dialog) then TransferSourceCollection(Dialog.FileName,False,False);
        finally Dialog.Free; end;
      end;
    13:
      begin
        var Dialog := TOpenDialog.Create(Self);
        try
          Dialog.Title := IPTVText('Import source collection','استيراد مفضلة وتقدم المصدر');
          Dialog.Filter := LocalizeFilter('IPTV collection (*.json)|*.json');
          if not ExecutePlayerFileDialog(Dialog) then Exit;
          if not PlayerConfirm(Dialog.Title,IPTVText('Merge favorites and viewing progress into the current source? A rollback copy is saved first.',
            'دمج المفضلة وتقدم المشاهدة مع المصدر الحالي؟ سيتم حفظ نسخة رجوع أولًا.')) then Exit;
          TransferSourceCollection(Dialog.FileName,True,True);
        finally Dialog.Free; end;
      end;
    14: RequestSubscription(procedure(Info: TSubscription; Status: Integer)
      begin
        if not Visible then Exit;
        if Status<>200 then
        begin PlayerMessage(IPTVText('Subscription information is unavailable for this source.', 'معلومات الاشتراك غير متاحة لهذا المصدر.')); Exit; end;
        var Expiry := IPTVText('Unknown','غير معروف');
        if Info.ExpiresUTC>0 then Expiry := FormatDateTime('yyyy-mm-dd',UnixToDateTime(Info.ExpiresUTC,False));
        var Active:string:='?'; var Maximum:string:='?';
        if Info.ActiveConnections>=0 then Active:=IntToStr(Info.ActiveConnections);
        if Info.AllowedConnections>=0 then Maximum:=IntToStr(Info.AllowedConnections);
        var Details:=IPTVText('Status: ','الحالة: ')+Info.Status+sLineBreak+
          IPTVText('Expires: ','الانتهاء: ')+Expiry+sLineBreak+
          IPTVText('Connections: ','الاتصالات: ')+Active+' / '+Maximum;
        if Length(Info.AllowedOutputFormats)>0 then Details:=Details+sLineBreak+
          IPTVText('Available formats: ','الصيغ المتاحة: ')+string.Join(', ',Info.AllowedOutputFormats);
        if Info.ServerTimezone<>'' then Details:=Details+sLineBreak+
          IPTVText('Server timezone: ','توقيت الخادم: ')+Info.ServerTimezone;
        if Info.ServerOffsetKnown then Details:=Details+sLineBreak+
          IPTVText('Server UTC offset (minutes): ','فرق الخادم عن UTC بالدقائق: ')+IntToStr(Info.ServerOffsetMinutes);
        PlayerMessage(Details);
      end);
    15: ConfigureMetadata;
    20:
      begin
        var OldPIN := ''; var NewPIN := ''; var ConfirmPIN := '';
        if not PlayerInput(IPTVText('Parental PIN','الرقم الأبوي'),IPTVText('Current PIN (blank for first setup)','الرقم الحالي (فارغ عند الإعداد لأول مرة)'),OldPIN,True,True) then Exit;
        if not PlayerInput(IPTVText('Parental PIN','الرقم الأبوي'),IPTVText('New PIN: 4 to 12 digits','الرقم الجديد: من ٤ إلى ١٢ رقمًا'),NewPIN,True,True) then Exit;
        if not PlayerInput(IPTVText('Parental PIN','الرقم الأبوي'),IPTVText('Repeat the new PIN','أعد إدخال الرقم الجديد'),ConfirmPIN,True,True) then Exit;
        if (NewPIN<>ConfirmPIN) or not SetPolicyPIN(OldPIN,NewPIN) then
          PlayerMessage(IPTVText('The PIN was not changed. Check the current PIN and matching new values.', 'لم يتغير الرقم. تحقق من الرقم الحالي وتطابق القيم الجديدة.'));
      end;
    21:
      begin
        var PIN := '';
        if PlayerInput(IPTVText('Unlock source','فتح المصدر'),IPTVText('Parental PIN','الرقم الأبوي'),PIN,True,True) and not UnlockPolicy(PIN) then
          PlayerMessage(IPTVText('The PIN was not accepted.','لم يُقبل الرقم الأبوي.'));
      end;
    22: RelockPolicy;
    23..26:
      begin
        var Scope := CurrentSourceKey;
        var SelectedKey := ''; var Current := SelectedChannel;
        if Current<>nil then SelectedKey := Current.FavoriteKey;
        var PIN := '';
        if not PlayerInput(IPTVText('Category policy','سياسة التصنيف'),IPTVText('Parental PIN','الرقم الأبوي'),PIN,True,True) then Exit;
        if Scope<>CurrentSourceKey then Exit;
        if not UnlockPolicy(PIN) then
        begin PlayerMessage(IPTVText('The PIN was not accepted.','لم يُقبل الرقم الأبوي.')); Exit; end;
        try
        var Channel: TIPTVChannel := nil;
        for var Candidate in FChannels do if Candidate.FavoriteKey=SelectedKey then begin Channel := Candidate; Break; end;
        if Code in [24,26] then
        begin
          var Keys := TStringList.Create;
          var Labels := TStringList.Create;
          try
            for var Candidate in FChannels do
            begin
              var Category := ChannelCategoryKey(Candidate);
              if (Category<>'') and (Keys.IndexOf(Category)<0) then
              begin Keys.Add(Category); Labels.Add(Candidate.Group+' — '+ClassifyMediaKind(Candidate)); end;
            end;
            var Selection := PlayerChooseSubtitle(Labels.ToStringArray,IPTVText('Choose a category','اختر تصنيفًا'));
            if (Selection<0) or (Selection>=Keys.Count) or (Scope<>CurrentSourceKey) then Exit;
            var Key := Keys[Selection]; var Delimiter := Pos(#0,Key);
            if Delimiter<=0 then Exit;
            SetCategoryPolicy(Copy(Key,1,Delimiter-1),Copy(Key,Delimiter+1,MaxInt),PIN,Code=26,False);
          finally Labels.Free; Keys.Free; end;
        end
        else if Channel<>nil then
        begin
          var Key := ChannelCategoryKey(Channel); var Delimiter := Pos(#0,Key);
          if Delimiter>0 then SetCategoryPolicy(Copy(Key,1,Delimiter-1),Copy(Key,Delimiter+1,MaxInt),PIN,Code=25,True);
        end;
        finally
          if Scope=CurrentSourceKey then RelockPolicy;
        end;
      end;
  end;
end;

procedure TFrmIPTV.ShowChannelGuide(Provider: Boolean);
begin
  var Channel := SelectedChannel;
  if (Channel=nil) or not PermitPolicyCategory(CurrentSourceKey,ChannelCategoryKey(Channel)) then Exit;
  var Scope := CurrentSourceKey; var Key := Channel.FavoriteKey; var Title := Channel.Name;
  var Programmes: TArray<TProgramme>;
  if Provider then Programmes := FProviderGuide.ChannelProgrammes(Channel.ProviderID)
  else Programmes := FGuide.ChannelProgrammes(Channel.TvgId);
  var Labels := TList<string>.Create;
  try
    for var I := 0 to Min(High(Programmes),999) do
      Labels.Add(FormatDateTime('dd/mm hh:nn',TTimeZone.Local.ToLocalTime(Programmes[I].StartUTC))+
        ' — '+FormatDateTime('hh:nn',TTimeZone.Local.ToLocalTime(Programmes[I].EndUTC))+'  '+Programmes[I].Title);
    if Labels.Count=0 then Exit;
    var Index := PlayerChooseSubtitle(Labels.ToArray,Title);
    if (Index<0) or (Index>=Labels.Count) or (Scope<>CurrentSourceKey) then Exit;
    Channel := SelectedChannel;
    if (Channel=nil) or (Channel.FavoriteKey<>Key) or not PermitPolicyCategory(Scope,ChannelCategoryKey(Channel)) then Exit;
    PlayerMessage(Labels[Index]+sLineBreak+sLineBreak+Programmes[Index].Description);
  finally Labels.Free; end;
end;
