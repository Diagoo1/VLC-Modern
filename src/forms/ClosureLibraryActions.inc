procedure TFrmMain.InitializeClosureCore;
begin
  FWatchPending:=TStringList.Create;
  FWatchPending.CaseSensitive:=False;
  FWatchPending.Duplicates:=dupIgnore;
  FWatchPending.Sorted:=True;
  RestoreLibraryMonitoring;
end;

procedure TFrmMain.CloseClosureCore;
begin
  if FAutomaticSegmentTask<>nil then FAutomaticSegmentTask.Cancel;
  if FAutomaticSegmentLoad<>nil then FAutomaticSegmentLoad.Cancel;
  FAutomaticSegmentTask:=nil;FAutomaticSegmentLoad:=nil;
  Inc(FWatchGeneration);
  if FWatchRestoreTask<>nil then FWatchRestoreTask.Cancel;
  if FNetworkDiscoveryTask<>nil then FNetworkDiscoveryTask.Cancel;
  FWatchRestoreTask:=nil;FNetworkDiscoveryTask:=nil;
  if FLibraryWatch<>nil then FLibraryWatch.Cancel;
  FLibraryWatch:=nil;
  FreeAndNil(FWatchPending);
end;

procedure TFrmMain.RestoreLibraryMonitoring;
begin
  if FWatchRestoreTask<>nil then FWatchRestoreTask.Cancel;
  Inc(FWatchGeneration);var Generation:=FWatchGeneration;var Alive: TFunc<Boolean> := FPremiumAlive;
  FWatchRestoreTask:=ScheduleIPTVTask('closure:watch-config',tpBackground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Monitor:ILibraryWatchService:=nil;
      try
        var Settings:=TAppSettings.Create(PlayerDataPath('VLCModern.ini'));
        var Roots:TArray<string>:=nil;
        try
          if Settings.ReadBool('LibraryWatch','Enabled',False) then
          begin
            var Count:=EnsureRange(Settings.ReadInteger('LibraryWatch','Count',0),0,32);
            for var I:=0 to Count-1 do
            begin
              var Folder:=Settings.ReadString('LibraryWatch','Folder'+IntToStr(I),'');
              if Folder<>'' then Roots:=Roots+[Folder];
            end;
          end;
        finally Settings.Free;end;
        if (Length(Roots)>0) and not Cancel.Cancelled then Monitor:=StartLibraryWatch(Roots);
      except Monitor:=nil;end;
      TThread.Queue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled or (Generation<>FWatchGeneration) then
          begin if Monitor<>nil then Monitor.Cancel;Exit;end;
          if FLibraryWatch<>nil then FLibraryWatch.Cancel;
          FLibraryWatch:=Monitor;
        end));
    end);
end;

procedure TFrmMain.ConfigureLibraryMonitoring;
begin
  var Choices:TArray<string>:= ['Monitor indexed folders automatically','Stop automatic monitoring','Monitoring status'];
  var Choice:=PlayerChooseSubtitle(Choices,'Automatic library updates');
  if FClosing or (Choice<0) then Exit;
  if Choice=2 then
  begin
    if FLibraryWatch=nil then ShowOSD('Automatic library monitoring is off.')
    else ShowOSD(FLibraryWatch.Snapshot+' '+FWatchLastStatus);
    Exit;
  end;
  if Choice=1 then
  begin
    Inc(FWatchGeneration);
    if FWatchRestoreTask<>nil then FWatchRestoreTask.Cancel;
    if FLibraryWatch<>nil then FLibraryWatch.Cancel;
    FLibraryWatch:=nil;if FWatchPending<>nil then FWatchPending.Clear;
    var Settings:=TAppSettings.Create(PlayerDataPath('VLCModern.ini'));
    try Settings.WriteBool('LibraryWatch','Enabled',False);finally Settings.Free;end;
    ShowOSD('Automatic library monitoring stopped.');Exit;
  end;
  Inc(FWatchGeneration);var Generation:=FWatchGeneration;
  if FWatchRestoreTask<>nil then FWatchRestoreTask.Cancel;
  var Alive: TFunc<Boolean> := FPremiumAlive;
  var Task:=ScheduleIPTVTask('closure:watch-roots',tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Roots:TArray<string>:=nil;
      try
        var Catalog:=TLocalMediaLibrary.Create(function:Boolean begin Result:=Cancel.Cancelled;end);
        try Roots:=Catalog.RegisteredFolders;finally Catalog.Free;end;
      except end;
      TThread.Queue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled or (Generation<>FWatchGeneration) then Exit;
          if Length(Roots)=0 then begin ShowOSD('Index a chosen folder before enabling monitoring.');Exit;end;
          var Labels:TArray<string>:= ['All indexed folders (up to 32)'];
          Labels:=Labels+Roots;
          var Selected:=PlayerChooseSubtitle(Labels,'Folders to monitor');
          if not Alive() or Cancel.Cancelled or (Generation<>FWatchGeneration) or
            (Selected<0) or (Selected>Length(Roots)) then Exit;
          if Selected>0 then Roots:=TArray<string>.Create(Roots[Selected-1]);
          if Length(Roots)>32 then
          begin ShowOSD('Choose one folder: automatic monitoring has a 32-root resource limit.');Exit;end;
          var Settings:=TAppSettings.Create(PlayerDataPath('VLCModern.ini'));
          try
            Settings.WriteBool('LibraryWatch','Enabled',False);
            Settings.WriteInteger('LibraryWatch','Count',Length(Roots));
            for var I:=0 to High(Roots) do Settings.WriteString('LibraryWatch','Folder'+IntToStr(I),Roots[I]);
            Settings.WriteBool('LibraryWatch','Enabled',True);
          finally Settings.Free;end;
          RestoreLibraryMonitoring;
          ShowOSD('Folder changes will refresh the library in the background.');
        end));
    end);
  if Task=nil then ShowOSD('Folder configuration could not be queued.');
end;

procedure TFrmMain.PollClosureCore;
begin
  if FClosing or (FWatchPending=nil) then Exit;
  if (FLibraryWatch<>nil) and (GetTickCount64>=FWatchPollAt) then
  begin
    FWatchPollAt:=GetTickCount64+1000;
    for var Folder in FLibraryWatch.TakeDirtyRoots do
      if FWatchPending.Count<32 then FWatchPending.Add(Folder);
  end;
  if (FWatchPending.Count>0) and not FLocalScanBusy and not MediaWorkShouldYield(mwIndexing) then
  begin
    var Folder:=FWatchPending[0];FWatchPending.Delete(0);
    IndexLocalFolder(Folder,True);
    if not FLocalScanBusy then FWatchPending.Add(Folder);
  end;
end;

procedure TFrmMain.DiscoverNetworkLibrary;
begin
  if FNetworkDiscoveryTask<>nil then FNetworkDiscoveryTask.Cancel;
  var Alive: TFunc<Boolean> := FPremiumAlive;
  ShowOSD('Discovering network folders visible to your Windows account...');
  FNetworkDiscoveryTask:=ScheduleIPTVTask('closure:network-discovery',tpBackground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Locations:TArray<TNetworkLibraryLocation>:=nil;var ErrorText:='';
      try Locations:=DiscoverNetworkLibraries(function:Boolean begin Result:=Cancel.Cancelled;end);
      except ErrorText:='The Windows network provider could not enumerate folders. You can enter an accessible UNC path manually.';end;
      TThread.Queue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled then Exit;
          if ErrorText<>'' then ShowOSD(ErrorText);
          var Labels:TArray<string>:= ['Enter an accessible UNC path manually...'];
          for var Location in Locations do Labels:=Labels+[Location.Name];
          var Choice:=PlayerChooseSubtitle(Labels,'Network libraries');
          if not Alive() or (Choice<0) then Exit;
          if Choice=0 then begin IndexNetworkFolder;Exit;end;
          if Choice>Length(Locations) then Exit;
          var Folder:=Locations[Choice-1].Path;
          if Locations[Choice-1].Container then
            if not PlayerInput('Network library','Choose the accessible share/folder to index:',Folder,True) then Exit;
          if Alive() and StartsStr('\\',Folder) and not StartsStr('\\?\',Folder) and
            not StartsStr('\\.\',Folder) and (Length(Folder)<=2048) and not Folder.Contains(#0) then
            IndexLocalFolder(Folder);
        end));
    end);
  if FNetworkDiscoveryTask=nil then ShowOSD('Network discovery could not be queued.');
end;
