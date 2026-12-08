procedure TFrmMain.RefreshLocalLibrary;
begin
  var Alive: TFunc<Boolean> := FPremiumAlive;
  var Work:=ScheduleIPTVTask('premium:registered-folders',tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Folders:TArray<string>:=nil;
      var Catalog:=TLocalMediaLibrary.Create(function:Boolean begin Result:=Cancel.Cancelled; end);
      try Folders:=Catalog.RegisteredFolders; finally Catalog.Free; end;
      TThread.Queue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled then Exit;
          if Length(Folders)=0 then begin ShowOSD('Index a chosen folder first.'); Exit; end;
          var Choice:=PlayerChooseSubtitle(Folders,'Refresh an indexed folder (unchanged identities keep their metadata)');
          if Alive() and (Choice>=0) and (Choice<Length(Folders)) then IndexLocalFolder(Folders[Choice]);
        end));
    end);
  if Work=nil then ShowOSD('Folder refresh could not be queued.');
end;

procedure TFrmMain.IndexNetworkFolder;
begin
  var Folder:='\\server\share';
  if not PlayerInput('Network library','Enter a UNC folder already accessible to your Windows account:',Folder,True) then Exit;
  Folder:=Trim(Folder);
  if not StartsStr('\\',Folder) or StartsStr('\\?\',Folder) or StartsStr('\\.\',Folder) or
    (Length(Folder)>2048) or Folder.Contains(#0) or Folder.Contains('://') then
  begin ShowOSD('Use a normal UNC path such as \\server\share.'); Exit; end;
  // Existing Windows share credentials are used. No network discovery,
  // subnet scan, embedded password or background credential prompt is added.
  IndexLocalFolder(Folder);
end;

procedure TFrmMain.ManageSmartPlaylists;
begin
  var Alive: TFunc<Boolean> := FPremiumAlive;
  var Work:=ScheduleIPTVTask('premium:smart-lists',tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Rules:TArray<TLocalSmartRule>:=nil; var ErrorText:='';
      try
        var Catalog:=TLocalMediaLibrary.Create(function:Boolean begin Result:=Cancel.Cancelled; end);
        try Rules:=Catalog.SmartRules; finally Catalog.Free; end;
      except ErrorText:='Smart playlists could not be read.'; end;
      TThread.Queue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled then Exit;
          if ErrorText<>'' then begin ShowOSD(ErrorText); Exit; end;
          var Labels:TArray<string>:= ['Create a smart playlist...'];
          for var Rule in Rules do Labels:=Labels+[Rule.Name];
          var Choice:=PlayerChooseSubtitle(Labels,'Smart playlists (saved rules, no duplicate media)');
          if not Alive() or (Choice<0) then Exit;
          if Choice=0 then begin EditSmartPlaylist(Default(TLocalSmartRule)); Exit; end;
          var Rule:=Rules[Choice-1];
          var Action:=PlayerChooseSubtitle(['Open','Edit rule','Delete rule'],Rule.Name);
          if not Alive() then Exit;
          case Action of
            0: BrowseSmartPlaylist(Rule);
            1: EditSmartPlaylist(Rule);
            2:
              begin
                var DeleteTask:=ScheduleIPTVTask('',tpForeground,
                  procedure(const Token:IIPTVCancelToken)
                  begin
                    var Catalog:=TLocalMediaLibrary.Create(function:Boolean begin Result:=Token.Cancelled; end);
                    try Catalog.DeleteSmartRule(Rule.ID); finally Catalog.Free; end;
                    TThread.Queue(nil,TThreadProcedure(procedure begin if Alive() and not Token.Cancelled then ManageSmartPlaylists; end));
                  end);
                if DeleteTask=nil then ShowOSD('The rule deletion could not be queued.');
              end;
          end;
        end));
    end);
  if Work=nil then ShowOSD('Smart playlists could not be queued.');
end;

procedure TFrmMain.EditSmartPlaylist(const Existing:TLocalSmartRule);
begin
  var Rule:=Existing;
  if not PlayerInput('Smart playlist','Playlist name:',Rule.Name) or (Trim(Rule.Name)='') then Exit;
  if not PlayerInput('Smart playlist','Title contains (empty means all titles):',Rule.Query,True) then Exit;
  var Choice:=PlayerChooseSubtitle(['All','Favorites','Continue watching','Unwatched','Recently watched'],'Playback condition');
  if Choice<0 then Exit; Rule.Filter:=TLocalLibraryFilter(Choice);
  Choice:=PlayerChooseSubtitle(['All media','Movies / non-episodes','Episodes'],'Media kind');
  if Choice<0 then Exit; Rule.Kind:=Choice;
  var Year:=IntToStr(Rule.MinYear);
  if not PlayerInput('Smart playlist','Minimum year (0 = any):',Year,True) or
    not TryStrToInt(Year,Rule.MinYear) then Exit;
  Year:=IntToStr(Rule.MaxYear);
  if not PlayerInput('Smart playlist','Maximum year (0 = any):',Year,True) or
    not TryStrToInt(Year,Rule.MaxYear) then Exit;
  var Alive: TFunc<Boolean> := FPremiumAlive;
  var Work:=ScheduleIPTVTask('',tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Saved:=False;
      try
        var Catalog:=TLocalMediaLibrary.Create(function:Boolean begin Result:=Cancel.Cancelled; end);
        try Catalog.SaveSmartRule(Rule); Saved:=True; finally Catalog.Free; end;
      except end;
      TThread.Queue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled then Exit;
          if Saved then ManageSmartPlaylists
          else ShowOSD('Invalid rule, unavailable storage or the 32-playlist limit was reached.');
        end));
    end);
  if Work=nil then ShowOSD('The playlist rule could not be queued.');
end;

procedure TFrmMain.BrowseSmartPlaylist(const Rule:TLocalSmartRule;Offset:Integer);
begin
  if FLocalLibraryTask<>nil then FLocalLibraryTask.Cancel;
  Inc(FLocalBrowseGeneration); var Generation:=FLocalBrowseGeneration; var Alive: TFunc<Boolean> := FPremiumAlive;
  FLocalLibraryTask:=ScheduleIPTVTask('premium:local-page',tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Page:=Default(TLocalLibraryPage); var ErrorText:='';
      try
        var Catalog:=TLocalMediaLibrary.Create(function:Boolean begin Result:=Cancel.Cancelled; end);
        try Page:=Catalog.ReadSmartPage(Rule,Offset); finally Catalog.Free; end;
      except ErrorText:='The smart playlist could not be read.'; end;
      TThread.Queue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled or (Generation<>FLocalBrowseGeneration) then Exit;
          if ErrorText<>'' then begin ShowOSD(ErrorText); Exit; end;
          var Labels:TArray<string>:= ['Previous page','Next page'];
          for var Item in Page.Items do Labels:=Labels+[Item.Title+' — '+ExtractFileName(Item.Path)];
          var Choice:=PlayerChooseSubtitle(Labels,Format('%s: %d items | page %d',[Rule.Name,Page.Count,Page.Offset div 150+1]));
          if not Alive() or (Generation<>FLocalBrowseGeneration) or (Choice<0) then Exit;
          case Choice of
            0: BrowseSmartPlaylist(Rule,Max(0,Offset-150));
            1: if Int64(Offset)+Length(Page.Items)<Page.Count then BrowseSmartPlaylist(Rule,Offset+150);
          else if Choice-2<Length(Page.Items) then PlayFile(Page.Items[Choice-2].Path);
          end;
        end));
    end);
  if FLocalLibraryTask=nil then ShowOSD('The smart playlist page could not be queued.');
end;
