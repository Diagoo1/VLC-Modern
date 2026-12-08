{ Optional local library/lookup adapters; SQL and filesystem scans stay off VCL. }

procedure TFrmMain.ScanLocalLibrary;
begin
  var Folder:='';
  if not PlayerChooseFolder('Choose the folder to index (no automatic disk scan)',Folder) then Exit;
  IndexLocalFolder(Folder);
end;

procedure TFrmMain.IndexLocalFolder(const Folder:string;Quiet:Boolean);
begin
  if FLocalScanTask<>nil then FLocalScanTask.Cancel;
  Inc(FLocalScanGeneration);var Generation:=FLocalScanGeneration;
  FLocalScanBusy:=True;
  var Alive: TFunc<Boolean> := FPremiumAlive;
  if not Quiet then ShowOSD('Indexing selected folder in the background...');
  FLocalScanTask:=ScheduleIPTVTask('premium:local-scan',tpBackground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Report:=Default(TLocalScanResult);
      try
        var LocalCatalog:=TLocalMediaLibrary.Create(function:Boolean begin Result:=Cancel.Cancelled; end);
        try Report:=LocalCatalog.ScanFolder(Folder); finally LocalCatalog.Free; end;
      except Report.Error:='The local library could not be opened. Check storage and SQLite runtime.'; end;
      TThread.Queue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or (Generation<>FLocalScanGeneration) then Exit;
          FLocalScanBusy:=False;
          if Cancel.Cancelled then Exit;
          FWatchLastStatus:=Format('Indexed %d media files: %d changed, %d unchanged, %d unavailable. %s',
            [Report.Seen,Report.Updated,Report.Unchanged,Report.Removed,Report.Error]);
          if not Quiet then ShowOSD(FWatchLastStatus);
        end));
    end);
  if FLocalScanTask=nil then
  begin
    FLocalScanBusy:=False;
    if not Quiet then ShowOSD('Indexing could not be queued. Try again when the current task finishes.');
  end;
end;

procedure TFrmMain.BrowseLocalLibrary(Filter:TLocalLibraryFilter; const Query:string; Offset:Integer);
begin
  if FLocalLibraryTask<>nil then FLocalLibraryTask.Cancel;
  Inc(FLocalBrowseGeneration); var Generation:=FLocalBrowseGeneration; var Alive: TFunc<Boolean> := FPremiumAlive;
  FLocalLibraryTask:=ScheduleIPTVTask('premium:local-page',tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Page:=Default(TLocalLibraryPage); var ErrorText:='';
      try
        var LocalCatalog:=TLocalMediaLibrary.Create(function:Boolean begin Result:=Cancel.Cancelled; end);
        try Page:=LocalCatalog.ReadPage(Filter,Query,Offset); finally LocalCatalog.Free; end;
      except ErrorText:='The local catalog could not be read. Retry or index a folder first.'; end;
      TThread.Queue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled or (Generation<>FLocalBrowseGeneration) then Exit;
          if ErrorText<>'' then begin ShowOSD(ErrorText); Exit; end;
          var Labels:TArray<string>:= ['Search...','All media','Favorites','Continue watching','Unwatched','Recently watched',
            'Previous page','Next page'];
          for var Row in Page.Items do
          begin
            var LabelText:=Row.Title;
            if Row.Year>0 then LabelText:=LabelText+' ('+IntToStr(Row.Year)+')';
            if Row.Episode>0 then LabelText:=LabelText+Format(' S%.2d E%.2d',[Row.Season,Row.Episode]);
            if Row.Favorite then LabelText:='* '+LabelText;
            Labels:=Labels+[LabelText];
          end;
          var Pick:=PlayerChooseSubtitle(Labels,Format('Local library: %d items | page %d',
            [Page.Count,Page.Offset div 150+1]));
          if not Alive() or (Pick<0) or (Generation<>FLocalBrowseGeneration) then Exit;
          case Pick of
            0: begin var Search:=Query;
              if PlayerInput('Local library','Search title:',Search) then BrowseLocalLibrary(Filter,Search,0); end;
            1: BrowseLocalLibrary(lfAll,Query,0);
            2: BrowseLocalLibrary(lfFavorites,Query,0);
            3: BrowseLocalLibrary(lfContinue,Query,0);
            4: BrowseLocalLibrary(lfUnwatched,Query,0);
            5: BrowseLocalLibrary(lfRecent,Query,0);
            6: BrowseLocalLibrary(Filter,Query,Max(0,Offset-150));
            7: if Int64(Offset)+Length(Page.Items)<Page.Count then BrowseLocalLibrary(Filter,Query,Offset+150);
          else
            var Item:=Page.Items[Pick-8];
            var Action:=PlayerChooseSubtitle(['Play / resume','Toggle favorite','Toggle watched'],Item.Title);
            if not Alive() or (Generation<>FLocalBrowseGeneration) or (Action<0) then Exit;
            if Action=0 then begin PlayFile(Item.Path); Exit; end;
            var Work:=ScheduleIPTVTask('',tpForeground,
              procedure(const ChangeCancel:IIPTVCancelToken)
              begin
                var LocalCatalog:=TLocalMediaLibrary.Create(function:Boolean begin Result:=ChangeCancel.Cancelled; end);
                try
                  if Action=1 then LocalCatalog.SetFavorite(Item.Key,not Item.Favorite)
                  else LocalCatalog.SetWatched(Item.Key,not Item.Watched);
                finally LocalCatalog.Free; end;
                TThread.Queue(nil,TThreadProcedure(procedure
                  begin if Alive() and not ChangeCancel.Cancelled then BrowseLocalLibrary(Filter,Query,Offset); end));
              end);
            if Work=nil then ShowOSD('The library change could not be queued.');
          end;
        end));
    end);
  if FLocalLibraryTask=nil then ShowOSD('The library is busy. Try again.');
end;

procedure TFrmMain.ToggleLocalFavorite;
begin
  var Path:=FCurrentFile; var Alive: TFunc<Boolean> := FPremiumAlive;
  if (Path='') or Path.Contains('://') then begin ShowOSD('Open a file indexed in the local library first.'); Exit; end;
  var Work:=ScheduleIPTVTask('',tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Found:=False;
      var LocalCatalog:=TLocalMediaLibrary.Create(function:Boolean begin Result:=Cancel.Cancelled; end);
      try
        var Item:TLocalLibraryItem;
        Found:=LocalCatalog.Find(Path,Item);
        if Found then LocalCatalog.SetFavorite(Item.Key,not Item.Favorite);
      finally LocalCatalog.Free; end;
      TThread.Queue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled then Exit;
          if Found then ShowOSD('Local favorite updated.') else ShowOSD('Index this file''s folder in the local library first.');
        end));
    end);
  if Work=nil then ShowOSD('The favorite change could not be queued.');
end;

procedure TFrmMain.ConfigureMediaServices;
const Names:array[0..3] of string=('OpenSubtitlesKey','OpenSubtitlesToken','TMDBToken','TranslationKey');
begin
  var Choice:=PlayerChooseSubtitle(['OpenSubtitles API key','OpenSubtitles account token',
    'TMDB read access token','Google Cloud Translation API key'],'Optional media services');
  if Choice<0 then Exit;
  var Value:='';
  if not PlayerInput('Service credential','Enter the credential. An empty value clears the saved credential.',Value,True,True) then Exit;
  WriteMediaServiceSecret(Names[Choice],Value);
  ShowOSD('Credential saved for the current Windows user. Services run only when requested.');
end;

procedure TFrmMain.LookupCurrentMedia;
begin
  var Request:=FPlatformRequest;
  var Path:=FCurrentFile;
  if Path='' then Exit;
  // Check the credential before asking four questions the lookup cannot use.
  var Token:=ReadMediaServiceSecret('TMDBToken');
  if Token='' then begin ShowOSD('Configure a TMDB read access token in Media service credentials.'); Exit; end;
  var Parsed:=ParseMediaName(Path);
  if Path.Contains('://') then Parsed.Title:=FPlatformMedia.Title;
  var Title:=Parsed.Title;
  if not PlayerInput('Media lookup','Movie or series title:',Title) or (Trim(Title)='') then Exit;
  var YearText:=IntToStr(Parsed.Year);
  if not PlayerInput('Media lookup','Release year (or 0 when supplying a TMDB ID next):',YearText,True) then Exit;
  var Year:Integer;
  if not TryStrToInt(YearText,Year) or (Year<0) or (Year>2100) then begin ShowOSD('Invalid release year.'); Exit; end;
  var Kind:=PlayerChooseSubtitle(['Movie','Series'],'Media kind'); if Kind<0 then Exit;
  var Query:=Default(TMetadataQuery);
  Query.Title:=Trim(Title); Query.Year:=Year; Query.Kind:=TMetadataKind(Kind); Query.Language:='en';
  if PlayerIsArabic then Query.Language:='ar';
  if Year=0 then
  begin
    var IDText:='';
    if not PlayerInput('Media lookup','TMDB ID:',IDText,True) then Exit;
    if not TryStrToInt(Trim(IDText),Query.TMDBID) or (Query.TMDBID<=0) then
    begin ShowOSD('Enter a release year or a valid TMDB ID.'); Exit; end;
  end;
  if FClosing or (Request<>FPlatformRequest) then Exit;
  var Alive: TFunc<Boolean> := FPremiumAlive;
  if FLocalLookupTask<>nil then FLocalLookupTask.Cancel;
  ShowOSD('Looking up media information...');
  FLocalLookupTask:=ScheduleIPTVTask('premium:lookup',tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      if Cancel.Cancelled then Exit;
      var Data:TMetadataSnapshot;
      var Found:=False;
      try Found:=ResolveMetadata(Query,Token,Data); except Found:=False; end;
      if Cancel.Cancelled then Exit;
      var Summary:='No unambiguous metadata match was found. Check title, year, or TMDB ID.';
      if Found then
      begin
        Summary:=Data.Title+' ('+IntToStr(Data.Year)+')'+#13#10+Data.Genres+#13#10+Data.Overview+#13#10+
          'Cast: '+Data.Cast+#13#10+'Director: '+Data.Directors;
        if not Path.Contains('://') and TFile.Exists(PlayerDataPath('library'+PathDelim+'local-media.sqlite')) then
        try
          var LocalCatalog:=TLocalMediaLibrary.Create(function:Boolean begin Result:=Cancel.Cancelled; end);
          try
            var Item:TLocalLibraryItem;
            if LocalCatalog.Find(Path,Item) then
            begin
              var JSON:=TJSONObject.Create;
              try
                JSON.AddPair('tmdb_id',TJSONNumber.Create(Data.ID));
                JSON.AddPair('title',Data.Title); JSON.AddPair('overview',Copy(Data.Overview,1,6000));
                JSON.AddPair('poster_path',Data.PosterPath);
                LocalCatalog.StoreMetadata(Item.Key,JSON.ToJSON);
              finally JSON.Free; end;
            end;
          finally LocalCatalog.Free; end;
        except { Metadata display does not depend on an optional disk-cache write. } end;
      end;
      TThread.Queue(nil,TThreadProcedure(procedure
        begin if Alive() and not Cancel.Cancelled and (Request=FPlatformRequest) then PlayerMessage(Summary); end));
    end);
  if FLocalLookupTask=nil then ShowOSD('The metadata request could not be queued.');
end;

function TFrmMain.QueueLocalNextEpisode:Boolean;
begin
  Result:=False;
  var Path:=FCurrentFile;
  if Path.Contains('://') or (Path='') or (FActiveIPTVPolicy.Scope<>'') or
    not ParseMediaName(Path).IsEpisode then Exit;
  if FLocalNextPending then Exit(True);
  if FLocalNextGeneration=FPlatformRequest then Exit;
  FLocalNextGeneration:=FPlatformRequest;
  var Request:=FPlatformRequest; var Alive: TFunc<Boolean> := FPremiumAlive;
  FLocalNextPending:=True;
  FLocalNextTask:=ScheduleIPTVTask('premium:next-episode',tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Next:='';
      try Next:=FindNextLocalEpisode(Path,function:Boolean begin Result:=Cancel.Cancelled; end); except end;
      TThread.Queue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled or (Request<>FPlatformRequest) then Exit;
          FLocalNextPending:=False;
          if Next<>'' then PlayFile(Next) else ShowOSD('No unique next episode was found in this folder.');
        end));
    end);
  Result:=FLocalNextTask<>nil;
  if not Result then FLocalNextPending:=False;
end;

procedure TFrmMain.ChooseMatchingAudio;
begin
  var Path:=FCurrentFile; var Request:=FPlatformRequest; var Alive: TFunc<Boolean> := FPremiumAlive;
  if (Path='') or Path.Contains('://') then Exit;
  var Language:=FSettings.AudioLanguage;
  var Work:=ScheduleIPTVTask('',tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Paths:=FindMatchingExternalAudio(Path,Language,function:Boolean begin Result:=Cancel.Cancelled; end);
      TThread.Queue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled or (Request<>FPlatformRequest) then Exit;
          if Length(Paths)=0 then begin ShowOSD('No matching external audio file was found beside this video.'); Exit; end;
          var Labels:TArray<string>; for var Audio in Paths do Labels:=Labels+[ExtractFileName(Audio)];
          var Pick:=PlayerChooseSubtitle(Labels,'Matching external audio');
          if not Alive() or Cancel.Cancelled then Exit;
          if (Pick>=0) and (Pick<Length(Paths)) and (Request=FPlatformRequest) then LoadAudioFile(Paths[Pick]);
        end));
    end);
  if Work=nil then ShowOSD('The audio search could not be queued.');
end;

procedure TFrmMain.CreateLighterCopy;
begin
  if (FCurrentFile='') or FCurrentFile.Contains('://') then
  begin ShowOSD('Open a local video file first.'); Exit; end;
  if MediaPathNeedsBackgroundIO(FCurrentFile) then
  begin ShowOSD('Copy the network video to local storage before creating a lighter copy.'); Exit; end;
  if not FileExists(FCurrentFile) then
  begin ShowOSD('Open a local video file first.'); Exit; end;
  var Source:=FCurrentFile;
  var Pick:=PlayerChooseSubtitle(['1080p H.264 copy','720p H.264 copy','480p H.264 copy'],
    'Create a separate lighter file (conversion may take time)');
  if Pick<0 then Exit;
  if FrmConvert=nil then FrmConvert:=TFrmConvert.Create(Self);
  if FrmConvert.IsConverting then begin FrmConvert.Show; Exit; end;
  FrmConvert.SetSourceFile(Source);
  var Height:Cardinal:=1080; if Pick=1 then Height:=720 else if Pick=2 then Height:=480;
  FrmConvert.SelectLighterCopy(Height);
  FrmConvert.ShowModal;
end;

procedure TFrmMain.ConfigureDualSubtitleOffsets;
begin
  var PrimaryText:=IntToStr(FPrimarySubOffset); var SecondaryText:=IntToStr(FSecondarySubOffset);
  if not PlayerInput('Dual subtitle timing','Primary subtitle offset in milliseconds:',PrimaryText,True) then Exit;
  if not PlayerInput('Dual subtitle timing','Secondary subtitle offset in milliseconds:',SecondaryText,True) then Exit;
  var Primary,Secondary:Int64;
  if not TryStrToInt64(PrimaryText,Primary) or not TryStrToInt64(SecondaryText,Secondary) or
    (Primary < -600000) or (Primary > 600000) or (Secondary < -600000) or (Secondary > 600000) then
  begin ShowOSD('Each offset must be within -600000 to 600000 milliseconds.'); Exit; end;
  FPrimarySubOffset:=Primary; FSecondarySubOffset:=Secondary;
  if FSecondarySubtitlePath<>'' then LoadSecondarySubtitleFile(FSecondarySubtitlePath)
  else ShowOSD('Offsets saved for the next dual subtitle merge.');
end;
