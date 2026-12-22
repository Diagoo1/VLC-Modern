{ Provider, XMLTV and explicit metadata actions; included by IPTVForm. }

function ReadConfiguredMetadata(out Token,Language:string):Boolean;
var Store:TAppSettings;
begin
  Token := GetEnvironmentVariable('VLC_IPTV_TMDB_READ_TOKEN');
  Language := GetEnvironmentVariable('VLC_IPTV_TMDB_LANGUAGE');
  Store := TAppSettings.Create(ExtractFilePath(ParamStr(0))+'VLCModern_IPTV.ini');
  try
    Result := Store.ReadBool('Metadata','Enabled',GetEnvironmentVariable('VLC_IPTV_TMDB_ENABLED')='1');
    Language := Store.ReadString('Metadata','Language',Language);
    var ProtectedValue := Store.ReadString('Metadata','ProtectedToken','');
    if ProtectedValue<>'' then
    begin
      Token := '';
      try Token := TEncoding.UTF8.GetString(ProtectIPTVData(TNetEncoding.Base64.DecodeStringToBytes(ProtectedValue),False,16384));
      except Token := ''; end;
    end;
    Result := Result and (Token<>'');
    if Language='' then Language := IfThen(PlayerIsArabic,'ar','en');
  finally Store.Free; end;
end;

procedure TFrmIPTV.ConfigureStalkerDevice;
begin
  if (FStalkerPortal='') or (FStalkerMAC='') then
  begin PlayerMessage(IPTVText('Open a Stalker source first.','افتح مصدر Stalker أولًا.')); Exit; end;
  var Profile := StalkerProfileFor(FStalkerPortal,FStalkerMAC);
  var Title := IPTVText('Provider device profile','بيانات الجهاز لدى المزود');
  if not PlayerInput(Title,IPTVText('API endpoint (blank for automatic discovery)','عنوان واجهة المزود (فارغ للاكتشاف التلقائي)'),Profile.Endpoint,True) then Exit;
  if not PlayerInput(Title,IPTVText('Provider login, if required','اسم الدخول لدى المزود، إن كان مطلوبًا'),Profile.Login,True) then Exit;
  if not PlayerInput(Title,IPTVText('Provider password, if required','كلمة مرور المزود، إن كانت مطلوبة'),Profile.Password,True,True) then Exit;
  if not PlayerInput(Title,IPTVText('Serial supplied by your provider','الرقم التسلسلي الذي أعطاك إياه المزود'),Profile.Serial,True) then Exit;
  if not PlayerInput(Title,IPTVText('Device ID supplied by your provider','معرّف الجهاز الذي أعطاك إياه المزود'),Profile.DeviceID,True) then Exit;
  if not PlayerInput(Title,IPTVText('Second device ID, if required','معرّف الجهاز الثاني، إن كان مطلوبًا'),Profile.DeviceID2,True) then Exit;
  if not PlayerInput(Title,IPTVText('Signature supplied by your provider','التوقيع الذي أعطاك إياه المزود'),Profile.Signature,True,True) then Exit;
  if (Profile.Endpoint<>'') and not IsSameHTTPOrigin(FStalkerPortal,Profile.Endpoint) then
  begin PlayerMessage(IPTVText('Use an API endpoint on the same provider host.','استخدم واجهة على نفس خادم المزود.')); Exit; end;
  try
    ConfigureStalkerProfile(FStalkerPortal,FStalkerMAC,Profile);
    var Store := TAppSettings.Create(GetIniPath);
    try
      var Section := StalkerDeviceSection(FStalkerPortal,FStalkerMAC);
      // These named keys are transparently protected by TAppSettings.
      Store.WriteString(Section,'Endpoint',Profile.Endpoint);
      Store.WriteString(Section,'Login',Profile.Login);
      Store.WriteString(Section,'Password',Profile.Password);
      Store.WriteString(Section,'Serial',Profile.Serial);
      Store.WriteString(Section,'DeviceID',Profile.DeviceID);
      Store.WriteString(Section,'DeviceID2',Profile.DeviceID2);
      Store.WriteString(Section,'Signature',Profile.Signature);
    finally Store.Free; end;
    FCoreStatus := IPTVText('Provider profile saved; it will be used for the next request.','تم حفظ بيانات الجهاز؛ ستُستخدم في الطلب التالي.');
    PlayerMessage(FCoreStatus);
  except PlayerMessage(IPTVText('The provider profile could not be saved.','تعذر حفظ بيانات الجهاز.')); end;
end;

procedure TFrmIPTV.ConfigureEPGMapping;
begin
  var Channel := SelectedChannel;
  if (Channel=nil) or not ChannelPermitted(Channel) then Exit;
  var ChannelID := Channel.TvgID; if ChannelID='' then ChannelID := Channel.ProviderID;
  if ChannelID='' then
  begin PlayerMessage(IPTVText('This channel has no stable guide identity.','لا يوجد معرّف ثابت لدليل هذه القناة.')); Exit; end;
  var Scope := CurrentSourceKey; var Generation := FPreviewGeneration; var Alive: TFunc<Boolean> := FLogoWindowAlive;
  var ChannelKey := Channel.FavoriteKey;
  var Task := ScheduleIPTVTask('epg-mapping-list:'+TGUID.NewGuid.ToString,tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Feeds:TArray<string> := nil; var Labels:TArray<string> := nil; var OK := False;
      try
        var DB := IPTVLibraryDB.TLibraryDatabase.Create(function:Boolean begin Result := Cancel.Cancelled or not Alive(); end);
        try
          // Ensure the guide schema exists even before the first import.
          var Store := TEPGStore.Create; Store.Free;
          var S := DB.Connection.Prepare('SELECT feed,priority FROM epg_feeds WHERE scope=? AND active_generation<>'''' ORDER BY priority,feed LIMIT 64');
          try
            S.BindText(1,Scope);
            Labels := [IPTVText('Restore automatic matching','استعادة المطابقة التلقائية')]; Feeds := [''];
            while S.Step do
            begin
              var Feed := S.ColumnText(0); Feeds := Feeds+[Feed];
              if Feed='provider' then Labels := Labels+[IPTVText('Provider guide','دليل المزود')]
              else Labels := Labels+['XMLTV '+Copy(Feed,1,12)];
            end;
          finally S.Free; end;
          OK := True;
        finally DB.Free; end;
      except end;
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if not Alive() or (Generation<>FPreviewGeneration) or (Scope<>CurrentSourceKey) then Exit;
        if not OK then begin PlayerMessage(IPTVText('Guide settings are unavailable.','إعدادات الدليل غير متاحة.')); Exit; end;
        var Choice := PlayerChooseSubtitle(Labels,IPTVText('Choose programme guide','اختر دليل البرامج'));
        if (Choice<0) or (Choice>=Length(Feeds)) then Exit;
        var Feed := Feeds[Choice]; var MappedID := ChannelID; var ShiftText: string := '0'; var Shift := 0;
        if Feed<>'' then
        begin
          if not PlayerInput('XMLTV',IPTVText('Channel ID in this guide','معرّف القناة في هذا الدليل'),MappedID,True) then Exit;
          if not PlayerInput('XMLTV',IPTVText('Time shift in minutes (positive moves programmes later)','فرق التوقيت بالدقائق (الموجب يؤخر البرامج)'),ShiftText,True) then Exit;
          if (MappedID='') or not TryStrToInt(ShiftText,Shift) or (Abs(Int64(Shift))>1440) then
          begin PlayerMessage(IPTVText('Invalid channel ID or time shift.','معرّف القناة أو فرق التوقيت غير صالح.')); Exit; end;
        end;
        var SaveTask := ScheduleIPTVTask('epg-mapping-save:'+TGUID.NewGuid.ToString,tpForeground,
          procedure(const SaveCancel:IIPTVCancelToken)
          begin
            var Saved := False; var Items:TArray<TProgramme> := nil;
            try
              var Store := TEPGStore.Create(function:Boolean begin Result := SaveCancel.Cancelled or not Alive(); end);
              try
                if Feed='' then Store.ClearMapping(Scope,ChannelID)
                else Store.SetMapping(Scope,ChannelID,Feed,MappedID,Shift);
                var Stamp := DateTimeToUnix(TTimeZone.Local.ToUniversalTime(Now),True);
                Items := Store.Query(Scope,ChannelID,Stamp-7*86400,Stamp+14*86400); Saved := True;
              finally Store.Free; end;
            except end;
            TThread.Queue(nil,TThreadProcedure(procedure
            begin
              if not Alive() or (Generation<>FPreviewGeneration) or (Scope<>CurrentSourceKey) then Exit;
              if Saved then
              begin
                for var C in FChannels do if C.FavoriteKey=ChannelKey then
                begin if C.TvgID='' then C.TvgID := ChannelID; Break; end;
                FGuide.ReplaceChannel(ChannelID,Items);
                FCoreStatus := IPTVText('Guide mapping saved.','تم حفظ ربط دليل البرامج.');
                UpdateChannelInfoPanel; UpdateFeaturedDetails;
              end
              else FCoreStatus := IPTVText('Guide mapping could not be saved.','تعذر حفظ ربط الدليل.');
              PlayerMessage(FCoreStatus);
            end));
          end);
        if SaveTask=nil then PlayerMessage(IPTVText('The task queue is busy. Try again.','قائمة المهام مشغولة. حاول مرة أخرى.'));
      end));
    end);
  if Task=nil then PlayerMessage(IPTVText('The task queue is busy. Try again.','قائمة المهام مشغولة. حاول مرة أخرى.'));
end;

procedure TFrmIPTV.ImportExtraEPG;
begin
  var Dialog := TOpenDialog.Create(Self); var FileName:string;
  try
    Dialog.Title := IPTVText('Add XMLTV programme guide','إضافة دليل برامج XMLTV');
    Dialog.Filter := LocalizeFilter('XMLTV / gzip / XZ|*.xml;*.xmltv;*.gz;*.xz|All files|*.*');
    Dialog.Options := [ofFileMustExist,ofPathMustExist,ofEnableSizing];
    if not Dialog.Execute then Exit; FileName := Dialog.FileName;
  finally Dialog.Free; end;
  var Scope := CurrentSourceKey; var Generation := FPreviewGeneration; var Alive: TFunc<Boolean> := FLogoWindowAlive;
  var Feed := THashSHA2.GetHashString(ExpandFileName(FileName));
  var ChannelID := ''; var Channel := SelectedChannel;
  if Channel<>nil then begin ChannelID := Channel.TvgID; if ChannelID='' then ChannelID := Channel.ProviderID; end;
  FCoreStatus := IPTVText('Importing programme guide...','جارٍ استيراد دليل البرامج...');
  var Task := ScheduleIPTVTask('epg-extra:'+Scope+':'+Feed,tpBackground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Count := 0; var OK := False; var Items:TArray<TProgramme> := nil;
      try
        var Store := TEPGStore.Create(function:Boolean begin Result := Cancel.Cancelled or not Alive(); end);
        try
          Count := Store.ImportXMLTVFile(Scope,Feed,FileName,100);
          try RememberIPTVGuideSource(Scope,Feed,FileName,100);except end;
          var Stamp := DateTimeToUnix(TTimeZone.Local.ToUniversalTime(Now),True);
          if ChannelID<>'' then Items := Store.Query(Scope,ChannelID,Stamp-7*86400,Stamp+14*86400);
          OK := True;
        finally Store.Free; end;
      except end;
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if not Alive() or (Generation<>FPreviewGeneration) or (Scope<>CurrentSourceKey) then Exit;
        if OK then
        begin
          if ChannelID<>'' then FGuide.ReplaceChannel(ChannelID,Items);
          FCoreStatus := Format(IPTVText('Imported %d programmes.','تم استيراد %d برنامجًا.'),[Count]);
          UpdateChannelInfoPanel; UpdateFeaturedDetails;
        end
        else FCoreStatus := IPTVText('The guide could not be imported. The previous guide remains available.',
          'تعذر استيراد الدليل. الدليل السابق ما زال متاحًا.');
        PlayerMessage(FCoreStatus);
      end));
    end);
  if Task=nil then FCoreStatus := IPTVText('The task queue is busy. Try again.','قائمة المهام مشغولة. حاول مرة أخرى.');
end;

procedure TFrmIPTV.CorrectMetadataMatch;
begin
  var Channel := SelectedChannel;
  if (Channel=nil) or not ChannelPermitted(Channel) then Exit;
  var Kind := ClassifyMediaKind(Channel); if Kind='Live TV' then Exit;
  var Key := Channel.FavoriteKey; if Key='' then Exit;
  var Scope:=CurrentSourceKey; var Category:=ChannelCategoryKey(Channel);
  var Profile:=IPTVActiveProfile; var Generation:=FPreviewGeneration;
  var IDText := IntToStr(Channel.Metadata.ID); var ID:Integer;
  if not PlayerInput('TMDB',IPTVText('Correct TMDB title ID (0 removes your correction)',
    'معرّف العنوان الصحيح على TMDB (صفر يلغي التصحيح)'),IDText,True) then Exit;
  if not TryStrToInt(IDText,ID) or (ID<0) then
  begin PlayerMessage(IPTVText('Invalid TMDB title ID.','معرّف TMDB غير صالح.')); Exit; end;
  if (Generation<>FPreviewGeneration) or (Profile<>IPTVActiveProfile) or
    not PermitPolicyCategory(Scope,Category) then Exit;
  var Token,Language:string; var Fetch := ReadConfiguredMetadata(Token,Language) and (ID>0);
  var Query := Default(TMetadataQuery); Query.TMDBID := ID; Query.Language := Language;
  if Kind='Series' then Query.Kind := mkSeries else Query.Kind := mkMovie;
  var Alive: TFunc<Boolean> := FLogoWindowAlive;
  var Task := ScheduleIPTVTask('metadata-correction:'+TGUID.NewGuid.ToString,tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Saved := False; var Matched := False; var Details:TMetadataSnapshot;
      try
        if Cancel.Cancelled or not Alive() then Exit;
        if ID=0 then TLibraryIndex.ClearMetadataMatch(Key) else TLibraryIndex.SetMetadataMatch(Key,ID,Kind);
        Saved := True;
        if Fetch and not Cancel.Cancelled then Matched := ResolveMetadata(Query,Token,Details);
      except end;
      Token := '';
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if not Alive() or (Generation<>FPreviewGeneration) or (Profile<>IPTVActiveProfile) then Exit;
        if Saved then
        begin
          Inc(FMetadataSerial); FMetadataPending := False;
          var Targets:=FChannels.ToArray;
          if FFilteredChannels.Virtual then Targets:=Targets+FFilteredChannels.ToArray;
          if Assigned(FFlyoutChannels) and FFlyoutChannels.Virtual then Targets:=Targets+FFlyoutChannels.ToArray;
          for var C in Targets do if C.FavoriteKey=Key then
          begin
            C.Metadata := Default(TMetadataSnapshot); C.MetadataAfter := 0;
            if Matched then
            begin
              C.Metadata := Details; C.Synopsis := Details.Overview;
              if Details.HasRating then begin C.Rating := Details.Rating; C.RatingSource := 'TMDB'; end;
              if (C.LogoUrl='') and TRegEx.IsMatch(Details.PosterPath,'^/[A-Za-z0-9._-]+$') then
              begin
                C.LogoUrl:='https://image.tmdb.org/t/p/w342'+Details.PosterPath;
                C.ArtworkPrimary:=C.LogoUrl; C.ArtworkCandidates:=[C.LogoUrl];
              end;
              if C.Indexed then
              begin
                C.LibraryEntry.Synopsis:=C.Synopsis; C.LibraryEntry.Rating:=C.Rating; C.LibraryEntry.RatingSource:=C.RatingSource;
                C.LibraryEntry.Artwork:=C.ArtworkPrimary; C.LibraryEntry.ArtworkCandidates:=Copy(C.ArtworkCandidates);
              end;
            end;
          end;
          FCoreStatus := IPTVText('Metadata correction saved.','تم حفظ تصحيح البيانات.');
          UpdateChannelInfoPanel; ScheduleArtwork;
          if Assigned(FStudioSurface) then FStudioSurface.Invalidate;
          if ID=0 then ScheduleIndexedRefresh(False);
        end
        else FCoreStatus := IPTVText('Metadata correction could not be saved.','تعذر حفظ تصحيح البيانات.');
        PlayerMessage(FCoreStatus);
      end));
    end);
  if Task=nil then PlayerMessage(IPTVText('The task queue is busy. Try again.','قائمة المهام مشغولة. حاول مرة أخرى.'));
end;

procedure TFrmIPTV.ShowMetadataExtras;
begin
  var Token,Language:string;
  if not ReadConfiguredMetadata(Token,Language) then
  begin ConfigureMetadata; if not ReadConfiguredMetadata(Token,Language) then Exit; end;
  var Choice := PlayerChooseSubtitle([
    IPTVText('Episode details','تفاصيل حلقة'),IPTVText('Actor biography and titles','سيرة ممثل وأعماله'),
    IPTVText('Trending movies','الأفلام الرائجة'),IPTVText('Trending series','المسلسلات الرائجة')],'TMDB');
  if Choice<0 then Exit;
  var Query := Default(TMetadataExtraQuery); Query.Language := Language;
  var Channel := SelectedChannel; if (Channel<>nil) and (ClassifyMediaKind(Channel)='Series') then Query.Kind := mkSeries;
  var Text := ''; var N:Integer;
  case Choice of
    0:
      begin
        Query.Extra := meEpisode; Query.Kind := mkSeries;
        if Channel<>nil then Text := IntToStr(Channel.Metadata.ID);
        if not PlayerInput('TMDB',IPTVText('TV series TMDB ID','معرّف المسلسل على TMDB'),Text,True) then Exit;
        if not TryStrToInt(Text,N) or (N<=0) then Exit; Query.ID := N;
        Text := '1'; if not PlayerInput('TMDB',IPTVText('Season number','رقم الموسم'),Text,True) then Exit;
        if not TryStrToInt(Text,N) or (N<0) or (N>10000) then Exit; Query.Season := N;
        Text := '1'; if not PlayerInput('TMDB',IPTVText('Episode number','رقم الحلقة'),Text,True) then Exit;
        if not TryStrToInt(Text,N) or (N<=0) or (N>100000) then Exit; Query.Episode := N;
      end;
    1:
      begin
        Query.Extra := meActor;
        if not PlayerInput('TMDB',IPTVText('Actor TMDB ID','معرّف الممثل على TMDB'),Text,True) then Exit;
        if not TryStrToInt(Text,N) or (N<=0) then Exit; Query.ID := N;
      end;
    2: begin Query.Extra := meTrending; Query.Kind := mkMovie; end;
    3: begin Query.Extra := meTrending; Query.Kind := mkSeries; end;
  else Exit; end;
  var Alive: TFunc<Boolean> := FLogoWindowAlive; var Generation := FPreviewGeneration;
  var Task := ScheduleIPTVTask('metadata-extra:'+TGUID.NewGuid.ToString,tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Snapshot:TMetadataExtraSnapshot; var OK := False;
      try if not Cancel.Cancelled and Alive() then OK := ResolveMetadataExtra(Query,Token,Snapshot); except end;
      Token := '';
      TThread.Queue(nil,TThreadProcedure(procedure
      begin
        if not Alive() or (Generation<>FPreviewGeneration) then Exit;
        if not OK then begin PlayerMessage(IPTVText('Metadata is unavailable.','البيانات الإضافية غير متاحة.')); Exit; end;
        var Description := Snapshot.Name;
        if Snapshot.Description<>'' then Description := Description+sLineBreak+sLineBreak+Copy(Snapshot.Description,1,6000);
        for var Item in Snapshot.Items do Description := Description+sLineBreak+Item.Title+'  (TMDB '+IntToStr(Item.ID)+')';
        if Description='' then Description := IPTVText('No additional metadata was returned.','لم تُرجع الخدمة بيانات إضافية.');
        PlayerMessage(Description);
      end));
    end);
  if Task=nil then PlayerMessage(IPTVText('The task queue is busy. Try again.','قائمة المهام مشغولة. حاول مرة أخرى.'));
end;
