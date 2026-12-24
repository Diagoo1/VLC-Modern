procedure TFrmIPTV.IndexSeriesEpisodes(const Content,Title,TitleKey,Category,Scope,Portal,MAC,Stamp,ProviderSeriesKey:string;IsXtream:Boolean;const Poster:string);
begin
  var Work:=ScheduleIPTVTask('series-index:'+Scope+':'+THashSHA2.GetHashString(TitleKey),tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Root:=TJSONObject.ParseJSONValue(Content);
      var DB:TLibraryDatabase:=nil;
      var Rows:=TList<TLibraryEntry>.Create; var Items:=TList<TIPTVCatalogItem>.Create;
      try
        if (Root=nil) or not (Root.FindValue('js.data') is TJSONArray) then Exit;
        DB:=TLibraryDatabase.Create(function:Boolean begin Result:=Cancel.Cancelled; end);
        var Grouping:=ProviderSeriesKey;
        if Grouping='' then
        begin
          if IsXtream then Grouping:='xtream/series/'+Copy(TitleKey,Length('xtream-series://')+1,MaxInt)
          else Grouping:=Copy(TitleKey,Length('stalker-title://')+1,MaxInt);
        end;
        var SeriesKey:=THashSHA2.GetHashString(Scope+#0+Grouping);
        var ParentProvider:='';
        if IsXtream then ParentProvider:='xtream/series/'+Copy(TitleKey,Length('xtream-series://')+1,MaxInt)
        else ParentProvider:=Copy(TitleKey,Length('stalker-title://')+1,MaxInt);
        var Parent:TLibraryEntry;
        if DB.FindItem(Scope,ScopedItemKey(Scope,'Series',ParentProvider,TitleKey),'default',Parent) and
          (Parent.SeriesKey<>'') then SeriesKey:=Parent.SeriesKey;
        var Seasons:=TJSONArray(Root.FindValue('js.data'));
        for var S:=0 to Seasons.Count-1 do
        begin
          var Season:=Seasons.Items[S]; var Numbers:=Season.FindValue('series');
          if not (Numbers is TJSONArray) then Continue;
          var Streams:=Season.FindValue('stream_urls'); var IDs:=Season.FindValue('episode_ids');
          var SeasonID:=ProviderJSONText(Season,'id',IntToStr(S));
          var SeasonNumber:=StrToIntDef(SeasonID,S+1);
          for var E:=0 to TJSONArray(Numbers).Count-1 do
          begin
            if Cancel.Cancelled then Exit;
            var Number:=TJSONArray(Numbers).Items[E].Value;
            var Row:=Default(TLibraryEntry); var Item:=Default(TIPTVCatalogItem);
            Row.SourceKey:=Scope; Row.Kind:='Episode'; Row.CategoryKey:=Category;
            Row.TMDBID:=Parent.TMDBID; Row.Year:=Parent.Year;
            // An episode wears the poster of its series.
            Row.Artwork:=Poster; if Row.Artwork='' then Row.Artwork:=Parent.Artwork;
            if Row.Artwork<>'' then Row.ArtworkCandidates:=[Row.Artwork];
            Row.SeriesKey:=SeriesKey; Row.SeasonNumber:=SeasonNumber; Row.EpisodeNumber:=StrToIntDef(Number,E+1);
            Row.Title:=Copy(Title+' — S'+IntToStr(SeasonNumber)+' E'+Number,1,1024); Row.Group:=Copy(Title,1,512);
            if IsXtream then
            begin
              if not (Streams is TJSONArray) or not (IDs is TJSONArray) or
                (E>=TJSONArray(Streams).Count) or (E>=TJSONArray(IDs).Count) then Continue;
              var ID:=TJSONArray(IDs).Items[E].Value;
              Row.ItemKey:=ScopedItemKey(Scope,'Episode','xtream/series/'+TitleKey+'/'+ID,'');
              Row.ProviderID:='xtream/episode/'+ID;
              Item.StreamURL:=TJSONArray(Streams).Items[E].Value;
            end
            else
            begin
              // Preserve the existing Stalker episode resume identity exactly.
              var SeasonKey:=Stamp+'/'+TitleKey+'/'+SeasonID;
              Row.ItemKey:=THashSHA2.GetHashString(SeasonKey+'/'+Number);
              Row.ProviderID:='stalker/episode/'+THashSHA2.GetHashString(TitleKey+#0+SeasonID+#0+Number);
              var Command:=ProviderJSONText(Season,'cmd'); if Command='' then Continue;
              Item.StreamURL:='stalker-cmd://'+TNetEncoding.URL.Encode('episode:'+Number+':'+Command);
            end;
            Rows.Add(Row); Items.Add(Item);
            if Rows.Count=250 then
            begin
              DB.SaveBatch(Scope,Rows.ToArray);
              StoreLibraryLocators(DB,Scope,Rows.ToArray,Items.ToArray,Portal,MAC);
              Rows.Clear; Items.Clear;
            end;
          end;
        end;
        if Rows.Count>0 then
        begin DB.SaveBatch(Scope,Rows.ToArray); StoreLibraryLocators(DB,Scope,Rows.ToArray,Items.ToArray,Portal,MAC); end;
      finally Items.Free; Rows.Free; DB.Free; Root.Free; end;
    end);
  if Work=nil then FCoreStatus:=IPTVText('Episode indexing could not start. Reopen the series after current tasks finish.',
    'لم تبدأ فهرسة الحلقات. أعد فتح المسلسل بعد انتهاء المهام الحالية.');
end;

function LibraryDownloadResolver(const Expected:TLibraryEntry):TFunc<string>;
begin
  Result:=function:string
  begin
    Result:='';
    var Current:TLibraryEntry; var Locator:TLibraryLocator;
    if not ReadVerifiedLibraryLocator(Expected,Current,Locator) then Exit;
    var Policy:=TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),Current.SourceKey);
    try if not Policy.MayAccess(Current.CategoryKey) then Exit; finally Policy.Free; end;
    if StartsText('stalker-cmd://',Locator.URL) then
      Result:=ResolveStalkerURL(Locator.Portal,Locator.MAC,
        TNetEncoding.URL.Decode(Copy(Locator.URL,Length('stalker-cmd://')+1,MaxInt)))
    else if IsHTTPReference(Locator.URL) then Result:=Locator.URL;
  end;
end;

procedure TFrmIPTV.QueueIndexedDownload(const Entry:TLibraryEntry);
begin
  if not ((Entry.Kind='Movies / VOD') or (Entry.Kind='Episode')) or
    not PermitPolicyCategory(Entry.SourceKey,Entry.CategoryKey) then Exit;
  var Directory:=PlayerDataPath('downloads');
  // The picker falls back to Documents for a missing folder; propose the app's own.
  try ForceDirectories(Directory); except end;
  var Profile:=IPTVActiveProfile; var Generation:=FPreviewGeneration;
  if not NativeChooseFolder(IPTVText('Download folder','مجلد التنزيل'),Directory) then Exit;
  if (Profile<>IPTVActiveProfile) or (Generation<>FPreviewGeneration) or
    not PermitPolicyCategory(Entry.SourceKey,Entry.CategoryKey) then Exit;
  var Alive: TFunc<Boolean> := FLogoWindowAlive; var Queue:=FOfflineQueue;
  var Work:=ScheduleIPTVTask('download-prepare:'+Entry.ItemKey+':'+TGUID.NewGuid.ToString,tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Locator:TLibraryLocator; var Current:TLibraryEntry; var Found:=False;
      try Found:=ReadVerifiedLibraryLocator(Entry,Current,Locator,
        function:Boolean begin Result:=Cancel.Cancelled; end); except end;
      if Cancel.Cancelled then Exit;
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if not Alive() or (Profile<>IPTVActiveProfile) or (Generation<>FPreviewGeneration) then Exit;
        if not Found then
        begin PlayerMessage(IPTVText('Synchronize or open this title first.','زامن المصدر أو افتح العنوان أولًا.')); Exit; end;
        if not PermitPolicyCategory(Current.SourceKey,Current.CategoryKey) then Exit;
        var RawExt:=ExtractFileExt(Locator.URL.Split(['?','#'],2)[0]);
        var Ext:='';
        if RawExt<>'' then Ext:=NormalizeOfflineExtension(RawExt);
        if SameText(RawExt,'.m3u8') then
        begin
          var Container:=PlayerChooseSubtitle(['MPEG-TS segments (.ts)','Fragmented MP4 segments (.mp4)'],
            IPTVText('HLS archive container','حاوية أرشيف HLS'));
          if Container<0 then Exit;
          if Container=0 then Ext:='ts' else Ext:='mp4';
        end;
        if Ext='' then
        begin
          var Choice:=PlayerChooseSubtitle(['MP4','MKV','MPEG-TS'],IPTVText('Provider file format','صيغة ملف المزود'));
          if (Choice<0) or (Choice>2) then Exit;
          var Formats:=TArray<string>.Create('mp4','mkv','ts'); Ext:=Formats[Choice];
        end;
        if not Alive() or (Profile<>IPTVActiveProfile) or (Generation<>FPreviewGeneration) or
          not PermitPolicyCategory(Current.SourceKey,Current.CategoryKey) then Exit;
        var Job:=Default(TOfflineJob); Job.SourceKey:=Current.SourceKey; Job.ItemKey:=Current.ItemKey;
        Job.Title:=Copy(Current.Title,1,512); Job.Directory:=Directory; Job.Authorized:=True; Job.ContainerExtension:=Ext;
        Job.ContentIdentity:=Current.CanonicalKey; Job.PlaybackOptions:=Locator.Options;
        if StartsText('stalker-cmd://',Locator.URL) then Job.PlaybackOptions:=Job.PlaybackOptions+[':http-user-agent='+StalkerStreamUserAgent];
        if Current.Kind='Episode' then Job.Kind:=omEpisode else Job.Kind:=omMovie;
        var Guard:=DownloadPolicyGuard(Current.SourceKey,Current.CategoryKey);
        var SaveTask:=ScheduleIPTVTask('download-enqueue:'+Current.ItemKey+':'+TGUID.NewGuid.ToString,tpForeground,
          procedure(const SaveCancel:IIPTVCancelToken)
          begin
            var ID:='';
            try
              if not SaveCancel.Cancelled and (Profile=IPTVActiveProfile) and Guard() then
                ID:=Queue.Enqueue(Job,LibraryDownloadResolver(Current),Guard);
            except end;
            TThread.Queue(nil,TThreadProcedure(procedure
            begin
              if not Alive() then Exit;
              if ID='' then PlayerMessage(IPTVText('The download could not be queued.','تعذرت إضافة التنزيل إلى الطابور.'))
              else StartOfflineWorker;
            end));
          end);
        if SaveTask=nil then PlayerMessage(IPTVText('Background queue is busy.','طابور المهام مشغول.'));
      end));
    end);
  if Work=nil then PlayerMessage(IPTVText('Background queue is busy.','طابور المهام مشغول.'));
end;

// A Stalker movie in the browsed catalog has only a portal command; the real
// tokenized link is created by the portal (create_link) when the download starts.
function TFrmIPTV.QueueStalkerMovie(const Directory:string):Boolean;
begin
  Result:=False;
  var Ch:=SelectedChannel;
  if (Ch=nil) or (Ch.FavoriteKey='') or FCatalogPreview or (ClassifyMediaKind(Ch)<>'Movies / VOD') or
    not StartsText('stalker-cmd://vod:',Ch.StreamUrl) or (FStalkerPortal='') or (FStalkerMAC='') then Exit;
  Result:=True;
  var Command:=TNetEncoding.URL.Decode(Copy(Ch.StreamUrl,Length('stalker-cmd://')+1,MaxInt));
  var Ext:='';
  var M:=TRegEx.Match(Command,'\.(mp4|mkv|ts|avi|mpg|m4v)(?:[?#\s]|$)',[roIgnoreCase]);
  if M.Success then Ext:=NormalizeOfflineExtension('.'+M.Groups[1].Value);
  if Ext='' then
  begin
    var Choice:=PlayerChooseSubtitle(['MP4','MKV','MPEG-TS'],IPTVText('Provider file format','صيغة ملف المزود'));
    if (Choice<0) or (Choice>2) then Exit;
    var Formats:=TArray<string>.Create('mp4','mkv','ts'); Ext:=Formats[Choice];
  end;
  QueueStalkerDownload(Directory,FStalkerPortal,FStalkerMAC,Command,Ch.Name,Ch.FavoriteKey,
    CurrentSourceKey,ChannelCategoryKey(Ch),Ext,Copy(Ch.PlaybackOptions));
end;

// The movie playing in the main window (Live TV > IPTV library tools while a
// Stalker movie plays): download that title, not the library selection.
function TFrmIPTV.DownloadPlayingStalker(const Portal,MAC,Command,Title,ItemKey,Scope,Category:string):Boolean;
begin
  Result:=(Portal<>'') and (MAC<>'') and StartsText('vod:',Command) and (ItemKey<>'');
  if not Result then Exit;
  var Directory:=PlayerDataPath('downloads');
  try ForceDirectories(Directory); except end;
  if not NativeChooseFolder(IPTVText('Download folder','مجلد التنزيل'),Directory) then Exit;
  var Ext:='';
  var M:=TRegEx.Match(Command,'\.(mp4|mkv|ts|avi|mpg|m4v)(?:[?#\s]|$)',[roIgnoreCase]);
  if M.Success then Ext:=NormalizeOfflineExtension('.'+M.Groups[1].Value);
  if Ext='' then
  begin
    var Choice:=PlayerChooseSubtitle(['MP4','MKV','MPEG-TS'],IPTVText('Provider file format','صيغة ملف المزود'));
    if (Choice<0) or (Choice>2) then Exit;
    var Formats:=TArray<string>.Create('mp4','mkv','ts'); Ext:=Formats[Choice];
  end;
  QueueStalkerDownload(Directory,Portal,MAC,Command,Title,ItemKey,Scope,Category,Ext,nil);
end;

procedure TFrmIPTV.QueueStalkerDownload(const Directory,Portal,MAC,Command,Title,ItemKey,Scope,Category,Ext:string;
  const Options:TArray<string>);
begin
  if not PermitPolicyCategory(Scope,Category) then
  begin PlayerMessage(IPTVText('This title is locked for downloads.','هذا العنوان مقفل للتنزيل.')); Exit; end;
  var Job:=Default(TOfflineJob); Job.SourceKey:=Scope; Job.ItemKey:=ItemKey;
  Job.Title:=Copy(Title,1,512); Job.Directory:=Directory; Job.Authorized:=True; Job.Kind:=omMovie;
  Job.ContainerExtension:=Ext;
  Job.PlaybackOptions:=Options+[':http-user-agent='+StalkerStreamUserAgent];
  var PolicyScope:=Scope; var PolicyCategory:=Category;
  var LinkPortal:=Portal; var LinkMAC:=MAC; var LinkCommand:=Command;
  var Resolver:TFunc<string>:=function:string
    begin
      Result:='';
      var Policy:=TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),PolicyScope);
      try if not Policy.MayAccess(PolicyCategory) then Exit; finally Policy.Free; end;
      Result:=ResolveStalkerURL(LinkPortal,LinkMAC,LinkCommand,nil);
    end;
  var Guard:=DownloadPolicyGuard(Scope,Category);
  var Alive: TFunc<Boolean> := FLogoWindowAlive; var Queue:=FOfflineQueue; var Profile:=IPTVActiveProfile;
  var SaveTask:=ScheduleIPTVTask('download-enqueue:'+Job.ItemKey+':'+TGUID.NewGuid.ToString,tpForeground,
    procedure(const SaveCancel:IIPTVCancelToken)
    begin
      var ID:='';
      try
        if not SaveCancel.Cancelled and (Profile=IPTVActiveProfile) and Guard() then
          ID:=Queue.Enqueue(Job,Resolver,Guard);
      except end;
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if not Alive() then Exit;
        if ID='' then PlayerMessage(IPTVText('The download could not be queued.','تعذرت إضافة التنزيل إلى الطابور.'))
        else
        begin
          StartOfflineWorker;
          PlayerMessage(IPTVText('The movie was added to the download queue (Library tools > Manage downloads).',
            'تمت إضافة الفيلم إلى طابور التنزيل (أدوات المكتبة > مدير التنزيلات).'));
        end;
      end));
    end);
  if SaveTask=nil then PlayerMessage(IPTVText('Background queue is busy.','طابور المهام مشغول.'));
end;

procedure TFrmIPTV.ConfigureSourceConnections;
begin
  var Scope:=CurrentSourceKey; if Scope='' then Exit;
  var Source:=FLastM3USource; var Generation:=FPreviewGeneration;
  var Connection:TProviderConnection;
  var Xtream:=FXtreamTyped and TryParseXtreamSource(Source,Connection);
  var CurrentLimit:=IPTVConnectionLimit(Scope); var IniPath:=GetIniPath;
  var Alive: TFunc<Boolean> := FLogoWindowAlive;
  var Task:=ScheduleIPTVTask('source-options-read:'+TGUID.NewGuid.ToString,tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Preference:='auto'; var Loaded:=True;
      try if Xtream then Preference:=GetXtreamOutputPreference(Source); except Loaded:=False; end;
      if Cancel.Cancelled then Exit;
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if not Alive() or (Generation<>FPreviewGeneration) or (Scope<>CurrentSourceKey) then Exit;
        if not Loaded then
        begin PlayerMessage(IPTVText('Could not read source options.','تعذرت قراءة إعدادات المصدر.')); Exit; end;
        var Limit:=IntToStr(CurrentLimit);
        if not PlayerInput(IPTVText('Source connection limit','حد اتصالات المصدر'),
          IPTVText('Use the number allowed by your subscription (1–8). Playback, downloads and recordings share this limit.',
            'اكتب العدد المسموح به في اشتراكك (١–٨). التشغيل والتنزيل والتسجيل يشتركون في هذا الحد.'),Limit,True) then Exit;
        var Value:Integer;
        if not TryStrToInt(Limit,Value) or (Value<1) or (Value>8) then Exit;
        if not Alive() or (Generation<>FPreviewGeneration) or (Scope<>CurrentSourceKey) then Exit;
        var SelectedFormat:=Preference;
        if Xtream then
        begin
          var Choice:=PlayerChooseSubtitle(TArray<string>.Create(
            IPTVText('Automatic — use a format allowed by the provider','تلقائي — صيغة يسمح بها المزود'),
            IPTVText('MPEG-TS (.ts)','MPEG-TS (.ts)'),
            IPTVText('HLS (.m3u8)','HLS (.m3u8)')),
            IPTVText('Live stream format — current: ','صيغة البث المباشر — الحالي: ')+Preference);
          if Choice<0 then Exit;
          case Choice of 0:SelectedFormat:='auto'; 1:SelectedFormat:='ts'; 2:SelectedFormat:='m3u8'; else Exit; end;
        end;
        if not Alive() or (Generation<>FPreviewGeneration) or (Scope<>CurrentSourceKey) then Exit;
        var SaveTask:=ScheduleIPTVTask('source-options-save:'+TGUID.NewGuid.ToString,tpForeground,
          procedure(const SaveCancel:IIPTVCancelToken)
          begin
            if SaveCancel.Cancelled then Exit;
            var Saved:=False;
            try
              var Store:=TAppSettings.Create(IniPath);
              try Store.WriteInteger('CoreConnections',Scope,Value); finally Store.Free; end;
              if Xtream then SetXtreamOutputPreference(Source,SelectedFormat);
              SetIPTVConnectionLimit(Scope,Value); Saved:=True;
            except end;
            TThread.Queue(nil,TThreadProcedure(procedure
            begin
              if not Alive() or (Generation<>FPreviewGeneration) or (Scope<>CurrentSourceKey) then Exit;
              if not Saved then
              begin PlayerMessage(IPTVText('Could not save source options.','تعذر حفظ إعدادات المصدر.')); Exit; end;
              if Xtream and (Preference<>SelectedFormat) then
              begin
                FIndexedAutoSyncScope:='';
                btnRefreshClick(nil);
              end;
            end));
          end);
        if SaveTask=nil then PlayerMessage(IPTVText('Background queue is busy.','طابور المهام مشغول.'));
      end));
    end);
  if Task=nil then PlayerMessage(IPTVText('Background queue is busy.','طابور المهام مشغول.'));
end;

procedure TFrmIPTV.ConfigureDownloadRate;
begin
  var Text:=IntToStr(IPTVDownloadBandwidth div 1024);
  if not PlayerInput(IPTVText('Download speed','سرعة التنزيل'),
    IPTVText('Maximum KiB/s; 0 means unlimited. A nonzero minimum is 16 KiB/s.',
      'أقصى سرعة KiB/s؛ صفر يعني بدون حد. أقل حد موجب ١٦ KiB/s.'),Text,True) then Exit;
  var Rate:Int64;
  if not TryStrToInt64(Text,Rate) or (Rate<0) or (Rate>1024*1024) then Exit;
  SetIPTVDownloadBandwidth(Rate*1024);
  var Store:=TAppSettings.Create(GetIniPath);
  try Store.WriteString('CoreDownloads','KiBPerSecond',IntToStr(Rate)); finally Store.Free; end;
end;

procedure TFrmIPTV.ExportCompleteLibrary;
begin
  var Parent:=PlayerDataPath('backups');
  if not PlayerChooseFolder(IPTVText('Backup location','مكان النسخ الاحتياطي'),Parent) then Exit;
  var Alive: TFunc<Boolean> := FLogoWindowAlive;
  var Task:=ScheduleIPTVTask('library-backup:'+TGUID.NewGuid.ToString,tpBackground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Path:=''; var Success:=False;
      try
        if not FlushIPTVUserState(1500) then raise EAbort.Create('State writes are pending');
        Path:=ExportIPTVLibraryBackup(Parent,function:Boolean begin Result:=Cancel.Cancelled; end);
        Success:=True;
      except end;
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if not Alive() then Exit;
        if Success then PlayerMessage(IPTVText('Backup created at: ','تم إنشاء النسخة في: ')+Path+sLineBreak+
          IPTVText('Credentials can be restored by this Windows account. Media files are kept in their existing folders.',
            'تُستعاد بيانات الاتصال بواسطة حساب ويندوز الحالي. ملفات الوسائط تظل في مجلداتها.'))
        else PlayerMessage(IPTVText('The backup was not completed. Retry after library writes finish and check free disk space.',
          'لم يكتمل النسخ. أعد المحاولة بعد انتهاء تحديثات المكتبة وتحقق من مساحة القرص.'));
      end));
    end);
  if Task=nil then PlayerMessage(IPTVText('Background queue is busy.','طابور المهام مشغول.'));
end;

procedure TFrmIPTV.RestoreCompleteLibrary;
begin
  var Directory:=PlayerDataPath('backups');
  if not PlayerChooseFolder(IPTVText('Choose a complete IPTV backup folder','اختر مجلد نسخة IPTV كاملة'),Directory) then Exit;
  var Alive: TFunc<Boolean> := FLogoWindowAlive;
  var Task:=ScheduleIPTVTask('library-restore-stage',tpBackground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Success:=False;
      try if not Cancel.Cancelled then begin StageIPTVLibraryRestore(Directory); Success:=True; end; except end;
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if not Alive() then Exit;
        if Success then PlayerMessage(IPTVText('The backup was validated and staged. Close and reopen the player to apply it. A recovery copy of the current library will be kept.',
          'تم التحقق من النسخة وتجهيزها. أغلق البرنامج وافتحه لتطبيق الاستعادة. ستُحفظ نسخة رجوع من المكتبة الحالية.'))
        else PlayerMessage(IPTVText('This backup could not be validated. Use the same Windows account that created it; the current library was not changed.',
          'تعذر التحقق من النسخة. استخدم حساب ويندوز الذي أنشأها؛ المكتبة الحالية لم تتغير.'));
      end));
    end);
  if Task=nil then PlayerMessage(IPTVText('Background queue is busy.','طابور المهام مشغول.'));
end;

procedure TFrmIPTV.ScheduleSelectedRecording;
begin
  var Channel:=SelectedChannel;
  if (Channel=nil) or (ClassifyMediaKind(Channel)<>'Live TV') or
    not ChannelPermitted(Channel) or not Assigned(FrmMain) then Exit;
  var Scope:=CurrentSourceKey; var Key:=Channel.FavoriteKey; var Title:=Channel.Name;
  var Category:=ChannelCategoryKey(Channel); var Portal:=FStalkerPortal; var MAC:=FStalkerMAC;
  var Item:=Default(TIPTVCatalogItem); Item.Name:=Title; Item.StreamURL:=Channel.StreamUrl;
  Item.MediaKind:=ClassifyMediaKind(Channel); Item.Group:=Channel.Group; Item.CategoryID:=Channel.ProviderCategoryID;
  Item.ProviderID:=Channel.ProviderID; Item.PlaybackOptions:=Channel.PlaybackOptions;
  Item.Capabilities:=Channel.Capabilities;
  var Entry:=CatalogLibraryEntry(Scope,Item); Entry.ItemKey:=Key; Entry.CategoryKey:=Category;
  var Indexed:=Channel.Indexed;
  if Indexed then Entry:=Channel.LibraryEntry;
  var Profile:=IPTVActiveProfile; var Generation:=FPreviewGeneration;
  var Alive: TFunc<Boolean> := FLogoWindowAlive;
  var GuideChannelID:=Channel.TvgId;
  var Programmes:=FGuide.ChannelProgrammes(GuideChannelID);
  if Length(Programmes)=0 then
  begin GuideChannelID:=Channel.ProviderID;Programmes:=FProviderGuide.ChannelProgrammes(GuideChannelID);end;
  var ProgrammeTitle:='';
  var NowUTC:=TTimeZone.Local.ToUniversalTime(Now);
  var Future:=TList<TProgramme>.Create; var Labels:=TList<string>.Create;
  try
    for var Programme in Programmes do
      if (Programme.EndUTC>NowUTC) and (Future.Count<200) then
      begin
        Future.Add(Programme);
        Labels.Add(FormatDateTime('dd/mm hh:nn',TTimeZone.Local.ToLocalTime(Programme.StartUTC))+' — '+Programme.Title);
      end;
    Labels.Add(IPTVText('Start now for a chosen duration...','ابدأ الآن لمدة تختارها...'));
    var Choice:=PlayerChooseSubtitle(Labels.ToArray,IPTVText('Schedule recording','جدولة التسجيل'));
    if Choice<0 then Exit;
    var Plan:=Default(TRecordingPlan);
    Plan.SourceKey:=Scope; Plan.ItemKey:=Key; Plan.Title:=Title;
    Plan.StartUTC:=DateTimeToUnix(NowUTC,True);
    if Choice<Future.Count then
    begin
      var Programme:=Future[Choice]; ProgrammeTitle:=Programme.Title;
      Plan.StartUTC:=Max(Plan.StartUTC,DateTimeToUnix(Programme.StartUTC,True));
      Plan.EndUTC:=DateTimeToUnix(Programme.EndUTC,True);
      Plan.Title:=Title+' — '+Programme.Title;
      Plan.BroadcastKey:=THashSHA2.GetHashString(Plan.ItemKey+#0+IntToStr(DateTimeToUnix(Programme.StartUTC,True))+#0+Programme.EpisodeID);
      // Explicit episode identifiers only; no title-based series guesses.
      if Programme.EpisodeID<>'' then Plan.SeriesKey:=THashSHA2.GetHashString(Programme.EpisodeSystem+#0+Programme.EpisodeID);
    end
    else
    begin
      var Duration:='60';
      if not PlayerInput(IPTVText('Recording duration','مدة التسجيل'),IPTVText('Minutes (1–360)','الدقائق (١–٣٦٠)'),Duration,True) then Exit;
      var Minutes:=StrToIntDef(Duration,0); if (Minutes<1) or (Minutes>360) then Exit;
      Plan.EndUTC:=Plan.StartUTC+Int64(Minutes)*60;
    end;
    Plan.Directory:=PlayerDataPath('recordings');
    if not NativeChooseFolder(IPTVText('Recording folder','مجلد التسجيل'),Plan.Directory) then Exit;
    if not PermitPolicyCategory(Plan.SourceKey,Category) then Exit;
    Plan.Authorized:=True;
    var Work:=ScheduleIPTVTask('recording-index:'+Plan.ItemKey+':'+TGUID.NewGuid.ToString,tpForeground,
      procedure(const Cancel:IIPTVCancelToken)
      begin
        var Success:=False;
        try
          if Indexed then
          begin
            // A page DTO is already authoritative; it may intentionally have no
            // hydrated URL. Never replace its committed row with that placeholder.
            var Current:TLibraryEntry; var Locator:TLibraryLocator;
            Success:=ReadVerifiedLibraryLocator(Entry,Current,Locator,
              function:Boolean begin Result:=Cancel.Cancelled; end);
          end
          else
          begin
            var DB:=TLibraryDatabase.Create(function:Boolean begin Result:=Cancel.Cancelled; end);
            try
              DB.SaveBatch(Scope,[Entry]); StoreLibraryLocators(DB,Scope,[Entry],[Item],Portal,MAC);
              Success:=True;
            finally DB.Free; end;
          end;
        except end;
        TThread.Queue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or not Assigned(FrmMain) then Exit;
          if Cancel.Cancelled or (Profile<>IPTVActiveProfile) or (Generation<>FPreviewGeneration) then Exit;
          if Success and PermitPolicyCategory(Scope,Category) then
            FrmMain.ConfigureIPTVRecording(Plan,Entry,GuideChannelID,ProgrammeTitle,Programmes)
          else PlayerMessage(IPTVText('The recording could not be scheduled.','تعذرت جدولة التسجيل.'));
        end));
      end);
    if Work=nil then PlayerMessage(IPTVText('Background queue is busy.','طابور المهام مشغول.'));
  finally Labels.Free; Future.Free; end;
end;

procedure TFrmIPTV.TransferSourceCollection(const Path:string;Importing,ApplyPositions:Boolean);
begin
  var Scope:=CurrentSourceKey;
  if FCoreProfile='' then FCoreProfile:=IPTVActiveProfile;
  var Profile:=FCoreProfile; var Alive: TFunc<Boolean> := FLogoWindowAlive;
  var Kind:='M3UUrl';
  if FStalkerPortal<>'' then Kind:='StalkerMac'
  else if FXtreamTyped then Kind:='Xtream'
  else if not IsHTTPReference(FLastM3USource) then Kind:='LocalFile';
  var Work:=ScheduleIPTVTask('source-collection:'+TGUID.NewGuid.ToString,tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Success:=False;
      if FlushIPTVUserState(1500) and not Cancel.Cancelled then
      begin
        if Importing then Success:=ImportIndexedSourceCollection(Scope,Profile,Path,ApplyPositions,
          function:Boolean begin Result:=Cancel.Cancelled; end)
        else Success:=ExportIndexedSourceCollection(Scope,Profile,Kind,Path,
          function:Boolean begin Result:=Cancel.Cancelled; end);
      end;
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if not Alive() then Exit;
        if Success then
        begin
          if Importing and (Scope=CurrentSourceKey) and (Profile=FCoreProfile) then
          begin LoadFavorites; RebuildCategories; FilterChannels; end;
          PlayerMessage(IPTVText('The current viewer collection was saved or imported successfully.',
            'تم حفظ أو استيراد مجموعة المشاهد المحدد بنجاح.'));
        end
        else PlayerMessage(IPTVText('The collection transfer did not complete. Check the source identity, completed state writes and file location. Existing SQLite changes were rolled back on failure.',
          'لم تكتمل العملية. تحقق من هوية المصدر وانتهاء الحفظ ومكان الملف. أي تعديلات SQLite غير مكتملة تم التراجع عنها.'));
      end));
    end);
  if Work=nil then PlayerMessage(IPTVText('Background queue is busy. Try again shortly.','طابور المهام مشغول. حاول بعد قليل.'));
end;
