// Hashing a complete optional runtime is worker work. The UI may show and accept
// input while this runs; only a verified selection reaches LoadLibVLC.
procedure TFrmMain.BeginPlaybackRuntimeInitialization;
begin
  if FPlaybackRuntimePending or IsLibVLCLoaded then Exit;
  Inc(FPlaybackRuntimeGeneration);var Generation:=FPlaybackRuntimeGeneration;
  var Alive: TFunc<Boolean> := FPremiumAlive;FPlaybackRuntimePending:=True;FPlaybackStartupReady:=False;
  FPlaybackRuntimeTask:=ScheduleIPTVTask('closure:playback-runtime-start',tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Candidate:TPlaybackRuntimeCandidate;
      var Folder:='';var Plugins:='';var ErrorText:='';var Ready:=False;
      var Resolution:=prrInvalid;
      try
        Resolution:=PreparePlaybackRuntime(Candidate,ErrorText,
          function:Boolean begin Result:=Cancel.Cancelled;end);
        if Resolution=prrCancelled then Exit;
        if Resolution=prrSelected then
        begin Folder:=Candidate.Folder;Plugins:=TPath.Combine(Folder,'plugins');Ready:=True;end
        else if Resolution=prrBuiltin then
        begin
          // Legacy pending plugins belong only to the built-in engine.
          // An invalid explicit selection must never fall back to them.
          ApplyPendingComponents;
          Plugins:=PlaybackPluginsPath;Ready:=True;
        end;
      except Ready:=False;ErrorText:='The playback components could not be prepared.';end;
      if Cancel.Cancelled then Exit;
      if Ready and not PlayerSafeMode then
        StartPlaybackWarmUp(Folder,Plugins,
          procedure
          begin
            TThread.Queue(nil,TThreadProcedure(procedure
              begin if Alive() and not FClosing then PreparePlaybackEngine;end));
          end);
      TThread.Queue(nil,
        TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled or FClosing or
            (Generation<>FPlaybackRuntimeGeneration) then Exit;
          FPlaybackRuntimeTask:=nil;FPlaybackRuntimePending:=False;
          if Ready then
          begin
            SetLibVLCPluginPath(Plugins);
            Ready:=LoadLibVLC(Folder);
            if not Ready then ErrorText:=LibVLCLoadError;
          end;
          if not Ready then
          begin
            FPlaybackDeferredOpen:=nil;
            PlayerMessage('The playback engine is unavailable. Open Tools > Media library and playback > '+
              'Diagnostics and system > Optional component versions, import a complete matching LibVLC 3 package, then restart. '+ErrorText);
            Exit;
          end;
          SetLoadedPlaybackRuntimePath(Folder);FPlaybackStartupReady:=True;
          var Deferred:=FPlaybackDeferredOpen;FPlaybackDeferredOpen:=nil;
          if Assigned(Deferred) then Deferred();
          if Alive() and not FClosing then QueueInitialPlayback;
        end));
    end);
  if FPlaybackRuntimeTask=nil then
  begin
    FPlaybackRuntimePending:=False;
    ShowOSD('The playback component check could not be queued.');
  end;
end;

// Nothing was opened with the player: create the engine while the user is still
// choosing a film instead of after the choice.
procedure TFrmMain.PreparePlaybackEngine;
begin
  if FPlaybackStartupReady and (FMediaPlayer=nil) and (FPlaylistPaths.Count=0) then EnsurePlaybackEngine;
end;

procedure TFrmMain.QueueInitialPlayback;
begin
  if FInitialPlaybackScheduled or not FPlaybackStartupReady or not FShownOnce or
    PlayerSafeMode or FClosing then Exit;
  FInitialPlaybackScheduled:=True;
  if (FPlaylistPaths.Count=0) and not FSettings.StartFullscreen then Exit;
  var Alive: TFunc<Boolean> := FPremiumAlive;var Request:=FPlatformRequest;
  TThread.ForceQueue(nil,
    TThreadProcedure(procedure
    begin
      if not Alive() or GAppClosing or FClosing or (Request<>FPlatformRequest) or
        not IsWindowVisible(Handle) then Exit;
      if (FCurrentMedia=nil) and (FPlaylistPaths.Count>0) then
      begin
        if FInitialSubtitlePath<>'' then
        begin
          var Options: TStringList;
          var Path:=FPlaylistPaths[0];
          if not FPlaylistOptions.TryGetValue(Path,Options) then
          begin
            Options:=TStringList.Create;
            FPlaylistOptions.Add(Path,Options);
          end;
          Options.Add(':sub-file='+FInitialSubtitlePath);
        end;
        PlayMediaAtIndex(0);
        if (FCurrentMedia<>nil) and (FInitialSubtitlePath<>'') then
          FPrimarySubtitlePath:=FInitialSubtitlePath;
        if (FCurrentMedia<>nil) and (FInitialSeekMS>0) then
        begin
          FPendingResume:=0;
          SeekTo(FInitialSeekMS);
        end;
      end;
      FInitialSeekMS:=0;
      FInitialSubtitlePath:='';
      if Alive() and not FClosing and FSettings.StartFullscreen and not FIsFullscreen then
        mnuFullscreenClick(nil);
    end));
end;
