{ Optional provider actions. Provider I/O always runs outside the VCL thread. }

function TFrmIPTV.OpenXtreamArchive(StartUTC,EndUTC:Int64;Offset:Integer;Legacy:Boolean):Boolean;
begin
  Result:=False;
  var Channel:=SelectedChannel;
  if (Channel=nil) or not FXtreamTyped or (FrmMain=nil) or
    not PermitPolicyCategory(CurrentSourceKey,ChannelCategoryKey(Channel)) then Exit;
  var Scope:=CurrentSourceKey;var ItemKey:=Channel.FavoriteKey;var Title:=Channel.Name;
  var Category:=ChannelCategoryKey(Channel);var ID:=Channel.ProviderID;
  var Source:=FLastM3USource;var Days:=Channel.Capabilities.ArchiveDays;
  var Options:=Copy(Channel.PlaybackOptions);var Generation:=FPreviewGeneration;var Alive: TFunc<Boolean> := FLogoWindowAlive;
  var Lease:=FrmMain.PrepareIPTVArchiveProbe(Scope,Category);
  if Lease=nil then Exit;
  if FArchiveTask<>nil then FArchiveTask.Cancel;
  Inc(FArchiveSerial);var Serial:=FArchiveSerial;
  var Formats:=TArray<string>.Create('ts','m3u8','legacy');
  if Legacy then Formats:=TArray<string>.Create('legacy');
  FArchiveTask:=ScheduleIPTVTask('xtream-archive:'+Scope,tpPlayback,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var URL,Reason:string;var Success:=False;
      try
        try
          Success:=ResolveXtreamArchiveURL(Source,ID,Days,StartUTC,EndUTC,
            DateTimeToUnix(TTimeZone.Local.ToUniversalTime(Now),True),Offset,Formats,Options,Lease,URL,Reason,
            function:Boolean begin Result:=Cancel.Cancelled or not Alive();end);
        except Success:=False;end;
      finally Lease:=nil;end; // Origin probe is closed before the main player takes a connection.
      if Cancel.Cancelled or not Alive() then Exit;
      TThread.ForceQueue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled or (Serial<>FArchiveSerial) or
            (Generation<>FPreviewGeneration) or (Scope<>CurrentSourceKey) or (FrmMain=nil) then Exit;
          var Current:=SelectedChannel;
          if (Current=nil) or (Current.FavoriteKey<>ItemKey) or not PermitPolicyCategory(Scope,Category) then Exit;
          if not Success then begin PlayerMessage(IPTVText('No supported archive format was confirmed for this programme.',
            'لم يؤكد المزود صيغة أرشيف مدعومة لهذا البرنامج.'));Exit;end;
          var List:=TStringList.Create;
          try
            List.Add(':network-caching=1500');for var Option in Options do List.Add(Option);
            FrmMain.WatchPlaylistStream(URL,Title,List,'',Scope,Category,True);
          finally List.Free;end;
        end));
    end);
  Result:=FArchiveTask<>nil;
end;

procedure TFrmIPTV.BrowseStalkerArchive;
begin
  var Channel:=SelectedChannel;
  if (Channel=nil) or (FStalkerPortal='') or not StartsText('itv/',Channel.ProviderID) or
    not ChannelPermitted(Channel) then Exit;
  var Scope:=CurrentSourceKey; var ItemKey:=Channel.FavoriteKey;
  var ID:=Copy(Channel.ProviderID,5,MaxInt); var GuideID:=Channel.ProviderID;
  var Category:=ChannelCategoryKey(Channel); var Portal:=FStalkerPortal; var MAC:=FStalkerMAC;
  var Generation:=FPreviewGeneration; var Alive: TFunc<Boolean> := FLogoWindowAlive;
  var Today:=Trunc(TTimeZone.Local.ToUniversalTime(Now));
  var DateText:=FormatDateTime('yyyy-mm-dd',Today-1); var Day:TDateTime;
  if not PlayerInput(IPTVText('Channel archive','أرشيف القناة'),
    IPTVText('UTC date (YYYY-MM-DD):','التاريخ بتوقيت UTC بصيغة YYYY-MM-DD:'),DateText,True) then Exit;
  if not TRegEx.IsMatch(DateText,'\A[0-9]{4}-[0-9]{2}-[0-9]{2}\z') or
    not TryEncodeDate(StrToIntDef(Copy(DateText,1,4),0),StrToIntDef(Copy(DateText,6,2),0),
      StrToIntDef(Copy(DateText,9,2),0),Day) or (Day>Today) or (Day<Today-365) then
  begin PlayerMessage(IPTVText('Enter a valid date within the past year.','أدخل تاريخًا صحيحًا خلال السنة السابقة.')); Exit; end;
  if (Generation<>FPreviewGeneration) or (Scope<>CurrentSourceKey) or
    not PermitPolicyCategory(Scope,Category) then Exit;
  if FArchiveTask<>nil then FArchiveTask.Cancel;
  Inc(FArchiveSerial); var Serial:=FArchiveSerial;
  FArchiveTask:=ScheduleIPTVTask('stalker-archive:'+Scope,tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Items:TArray<TProgramme>; var Success:=False;
      var Stopped:TFunc<Boolean>:=function:Boolean begin Result:=Cancel.Cancelled or not Alive(); end;
      try
        var Content:=ReadStalkerArchiveGuide(Portal,MAC,ID,DateTimeToUnix(Day,True),Stopped);
        var Root:=TJSONObject.ParseJSONValue(Content);
        try Success:=TryParseProviderProgrammes(Root,False,Items,ID); finally Root.Free; end;
      except Success:=False; end;
      if Stopped() then Exit;
      TThread.ForceQueue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled or (Serial<>FArchiveSerial) or
            (Generation<>FPreviewGeneration) or (Scope<>CurrentSourceKey) then Exit;
          var Current:=SelectedChannel;
          if (Current=nil) or (Current.FavoriteKey<>ItemKey) or not PermitPolicyCategory(Scope,Category) then Exit;
          if not Success or (Length(Items)=0) then
          begin PlayerMessage(IPTVText('The provider returned no archived programmes for this day.',
            'لم يُرجع المزود برامج مؤرشفة لهذا اليوم.')); Exit; end;
          FProviderGuide.ReplaceChannel(GuideID,Items);
          var Past:TArray<TProgramme>; var Labels:TArray<string>;
          var Utc:=TTimeZone.Local.ToUniversalTime(Now);
          for var P in Items do
            if (P.StartUTC>=Day) and (P.StartUTC<Day+1) and (P.EndUTC<=Utc) and (P.EndUTC>P.StartUTC) then
            begin Past:=Past+[P]; Labels:=Labels+[FormatDateTime('hh:nn',P.StartUTC)+' UTC  '+P.Title]; end;
          if Length(Past)=0 then begin PlayerMessage(IPTVText('No completed programmes are available.','لا توجد برامج منتهية متاحة.')); Exit; end;
          var Pick:=PlayerChooseSubtitle(Labels,IPTVText('Archived programmes','البرامج المؤرشفة'));
          if (Pick<0) or (Serial<>FArchiveSerial) or (Generation<>FPreviewGeneration) then Exit;
          Current:=SelectedChannel;
          if (Current=nil) or (Current.FavoriteKey<>ItemKey) then Exit;
          PlayArchiveForSelection(DateTimeToUnix(Past[Pick].StartUTC,True),
            DateTimeToUnix(Past[Pick].EndUTC,True), 0);
        end));
    end);
  if FArchiveTask=nil then PlayerMessage(IPTVText('Background queue is busy.','طابور المهام مشغول.'));
end;

procedure TFrmIPTV.AddSelectedMultiview;
begin
  var Channel:=SelectedChannel;
  if (Channel=nil) or FCatalogPreview or (ClassifyMediaKind(Channel)<>'Live TV') or
    not ChannelPermitted(Channel) or (FrmMain=nil) then Exit;
  var Scope:=CurrentSourceKey; var ItemKey:=Channel.FavoriteKey; var Title:=Channel.Name;
  var Category:=ChannelCategoryKey(Channel); var URL:=Channel.StreamUrl;
  var Portal:=FStalkerPortal; var MAC:=FStalkerMAC; var Options:=Copy(Channel.PlaybackOptions);
  var Indexed:=Channel.Indexed; var Entry:=Channel.LibraryEntry; var ProviderID:=Channel.ProviderID;
  var Generation:=FPreviewGeneration; var Profile:=IPTVActiveProfile; var Alive: TFunc<Boolean> := FLogoWindowAlive;
  var Index:=PlayerChooseSubtitle([IPTVText('Tile 1','المربع ١'),IPTVText('Tile 2','المربع ٢'),
    IPTVText('Tile 3','المربع ٣'),IPTVText('Tile 4','المربع ٤')],IPTVText('Add selected channel to multiview','إضافة القناة إلى المشاهدة المتعددة'));
  if (Index<0) or (Generation<>FPreviewGeneration) or (Profile<>IPTVActiveProfile) or
    not PermitPolicyCategory(Scope,Category) then Exit;
  Inc(FLibraryOpenSerial); var Serial:=FLibraryOpenSerial;
  var Work:=ScheduleIPTVTask('multiview-resolve:'+Scope+':'+IntToStr(Index),tpPlayback,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Resolved:=URL; var CurrentOptions:=Options; var CurrentPortal:=Portal; var CurrentMAC:=MAC;
      var Success:=False;
      var Stopped:TFunc<Boolean>:=function:Boolean begin Result:=Cancel.Cancelled or not Alive(); end;
      try
        if Indexed then
        begin
          var Current:TLibraryEntry; var Locator:TLibraryLocator;
          if not ReadVerifiedLibraryLocator(Entry,Current,Locator,Stopped) or
            (Current.Kind<>'Live TV') then Exit;
          Resolved:=Locator.URL;CurrentOptions:=Locator.Options;CurrentPortal:=Locator.Portal;CurrentMAC:=Locator.MAC;
        end;
        var Policy:=TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),Scope);
        try if not Policy.MayAccess(Category) then Exit; finally Policy.Free; end;
        if StartsText('xtream/live/',ProviderID) then
          Resolved:=ResolveStoredXtreamLiveURL(Resolved,ProviderID,Stopped)
        else if StartsText('stalker-cmd://',Resolved) then
        begin
          Resolved:=ResolveStalkerURL(CurrentPortal,CurrentMAC,
            TNetEncoding.URL.Decode(Copy(Resolved,Length('stalker-cmd://')+1,MaxInt)),Stopped);
          CurrentOptions:=CurrentOptions+[':http-user-agent='+StalkerStreamUserAgent];
        end;
        Success:=IsHTTPReference(Resolved);
      except Success:=False; end;
      if Stopped() then Exit;
      TThread.ForceQueue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled or (Generation<>FPreviewGeneration) or
            (Serial<>FLibraryOpenSerial) or (Profile<>IPTVActiveProfile) or (Scope<>CurrentSourceKey) or
            (FrmMain=nil) or not PermitPolicyCategory(Scope,Category) then Exit;
          if not Success then begin PlayerMessage(IPTVText('This channel could not be prepared for multiview.',
            'تعذر تجهيز هذه القناة للمشاهدة المتعددة.')); Exit; end;
          FrmMain.OpenIPTVMultiview(Index,Scope,ItemKey,Category,Resolved,Title,CurrentPortal,CurrentMAC,CurrentOptions);
        end));
    end);
  if Work=nil then PlayerMessage(IPTVText('Background queue is busy.','طابور المهام مشغول.'));
end;

function TFrmIPTV.OpenStalkerArchive(StartUTC,EndUTC:Int64):Boolean;
begin
  Result:=False;
  var Channel:=SelectedChannel;
  if (Channel=nil) or not StartsText('itv/',Channel.ProviderID) or (FStalkerPortal='') or
    not PermitPolicyCategory(CurrentSourceKey,ChannelCategoryKey(Channel)) then Exit;
  var Scope:=CurrentSourceKey; var ItemKey:=Channel.FavoriteKey; var Title:=Channel.Name;
  var Category:=ChannelCategoryKey(Channel); var ID:=Copy(Channel.ProviderID,5,MaxInt);
  var Portal:=FStalkerPortal; var MAC:=FStalkerMAC; var Options:=Copy(Channel.PlaybackOptions);
  var Generation:=FPreviewGeneration; var Alive: TFunc<Boolean> := FLogoWindowAlive;
  if FArchiveTask<>nil then FArchiveTask.Cancel;
  Inc(FArchiveSerial); var Serial:=FArchiveSerial;
  FArchiveTask:=ScheduleIPTVTask('stalker-archive:'+Scope,tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var URL:='';
      try URL:=ResolveStalkerArchiveURL(Portal,MAC,ID,StartUTC,EndUTC,
        function:Boolean begin Result:=Cancel.Cancelled or not Alive(); end); except end;
      if Cancel.Cancelled or not Alive() then Exit;
      TThread.ForceQueue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled or (Serial<>FArchiveSerial) or
            (Generation<>FPreviewGeneration) or (Scope<>CurrentSourceKey) or (FrmMain=nil) then Exit;
          var Current:=SelectedChannel;
          if (Current=nil) or (Current.FavoriteKey<>ItemKey) or not PermitPolicyCategory(Scope,Category) then Exit;
          if URL='' then begin PlayerMessage(IPTVText('This programme is not available from the provider archive.',
            'هذا البرنامج غير متاح من أرشيف المزود.')); Exit; end;
          var List:=TStringList.Create;
          try
            List.Add(':network-caching=1500'); List.Add(':http-user-agent='+StalkerStreamUserAgent);
            for var Option in Options do if not StartsText(':http-user-agent=',Option) then List.Add(Option);
            FrmMain.WatchPlaylistStream(URL,Title,List,'',Scope,Category,True);
          finally List.Free; end;
        end));
    end);
  Result:=FArchiveTask<>nil;
end;
