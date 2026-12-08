{ IPTV runtime integration. Uses the existing player and timer; no extra player,
  timer, connection or decoding thread is created for monitoring. }

procedure TFrmMain.EndStalkerPulse;
begin
  if Assigned(FStalkerPulseClose) then FStalkerPulseClose();
  FStalkerPulseClose:=nil; FStalkerPulseCurrent:=nil;
end;

procedure TFrmMain.BeginStalkerPulse;
begin
  EndStalkerPulse;
  // Both closures share an independent, refcounted capture. Workers read only
  // this atomic flag, never a form field or a VCL object after destruction.
  var Active:Integer:=1;
  FStalkerPulseCurrent:=function:Boolean
    begin Result:=InterlockedCompareExchange(Active,0,0)<>0; end;
  FStalkerPulseClose:=procedure
    begin InterlockedExchange(Active,0); end;
end;

procedure TFrmMain.PulseStalkerSession(State:libvlc_state_t);
begin
  if not IPTVSubsystemReady or not (State in [libvlc_Playing,libvlc_Paused]) or
     not Assigned(FStalkerPulseCurrent) or (FStalkerPlaybackGeneration<>FPlatformRequest) then Exit;
  var Source:TStalkerPlaylistSource;
  if FStalkerSources.TryGetValue(FStalkerPlaylistKey,Source) then
    PulseStalkerPlayback(Source.Portal,Source.MAC,FStalkerPulseCurrent);
end;

function TFrmMain.PrepareIPTVPlayback(const PolicyKey, ItemKey: string;NetworkStream:Boolean): Boolean;
begin
  Result := True;
  var Policy := Default(TIPTVPolicyReference);
  if not FIPTVPolicyRefs.TryGetValue(PolicyKey,Policy) and
    (PolicyKey=FActiveIPTVPolicyKey) then Policy := FActiveIPTVPolicy;
  if (Policy.Scope='') or not NetworkStream then
  begin
    if FIPTVRecovery<>nil then FIPTVRecovery.StopSession;
    FIPTVConnection := nil;
    FIPTVRecoveryActive := False;
    Exit;
  end;
  if not IPTVSubsystemReady then
  begin ShowOSD('Open the IPTV library before playing this source.'); Exit(False); end;
  var Settings:=TAppSettings.Create(ExtractFilePath(ParamStr(0))+'VLCModern_IPTV.ini');
  try
    var ConnLimit:=Settings.ReadInteger('CoreConnections',Policy.Scope,1);
    {$IFDEF QA_HOOK}
    ConnLimit:=StrToIntDef(GetEnvironmentVariable('VLC_QA_IPTV_CONNECTIONS'),ConnLimit);
    {$ENDIF}
    SetIPTVConnectionLimit(Policy.Scope,ConnLimit);
  finally Settings.Free; end;
  var Lease := TryAcquireIPTVConnection(Policy.Scope,'main-player');
  if Lease=nil then
  begin
    ShowOSD('The source connection limit is in use. Pause its download or recording first.');
    Exit(False);
  end;
  FIPTVConnection := Lease;
  if FIPTVRecovery=nil then FIPTVRecovery := TPlaybackRecovery.Create;
  var Identity := ItemKey;
  if Identity='' then Identity := PolicyKey;
  var Finite := ItemKey<>'';
  var StoredFinite: Boolean;
  if FIPTVFiniteMedia.TryGetValue(PolicyKey,StoredFinite) then Finite := StoredFinite;
  FIPTVRecovery.StartSession(Policy.Scope,Identity,not Finite,
    FStalkerSources.ContainsKey(PolicyKey));
  FIPTVRecoveryActive := True;
  FIPTVRecoverySampleAt := 0;
end;

function TFrmMain.PollIPTVRecovery(State: libvlc_state_t): Boolean;
begin
  Result := False;
  if not FIPTVRecoveryActive or (FIPTVRecovery=nil) or (FMediaPlayer=nil) then Exit;
  var Tick := GetTickCount64;
  if Tick<FIPTVRecoverySampleAt then
    Exit(State in [libvlc_Error,libvlc_Ended]);
  FIPTVRecoverySampleAt := Tick+1000;
  var Sample := Default(TPlaybackSample);
  Sample.Tick := Tick;
  case State of
    libvlc_Opening: Sample.State := psOpening;
    libvlc_Buffering: Sample.State := psBuffering;
    libvlc_Playing: Sample.State := psPlaying;
    libvlc_Paused: Sample.State := psPaused;
    libvlc_Stopped: Sample.State := psStopped;
    libvlc_Ended: Sample.State := psEnded;
    libvlc_Error: Sample.State := psError;
    else Sample.State := psIdle;
  end;
  Sample.PositionMS := libvlc_media_player_get_time(FMediaPlayer);
  Sample.DurationMS := libvlc_media_player_get_length(FMediaPlayer);
  if (FCurrentMedia<>nil) and Assigned(libvlc_media_get_stats) then
  begin
    var Stats := Default(TLibVLCMediaStats);
    Sample.StatsAvailable := libvlc_media_get_stats(FCurrentMedia,@Stats)<>0;
    if Sample.StatsAvailable then
    begin
      Sample.ReadBytes := Cardinal(Stats.ReadBytes);
      Sample.DemuxBytes := Cardinal(Stats.DemuxReadBytes);
      Sample.DecodedVideo := Cardinal(Stats.DecodedVideo);
      Sample.DecodedAudio := Cardinal(Stats.DecodedAudio);
      Sample.DisplayedFrames := Cardinal(Stats.DisplayedPictures);
      Sample.LostFrames := Cardinal(Stats.LostPictures);
      Sample.VideoExpected := Stats.DecodedVideo>0;
    end;
  end;
  var Decision := FIPTVRecovery.Observe(Sample);
  case Decision.Action of
    raWait: Result := True;
    raRetry,raRefreshLink:
      begin
        if not EnforceIPTVPolicy then Exit(True);
        ShowOSD(Format('Reconnecting stream (%d/6)...',[Decision.Attempt]));
        if (Decision.Action=raRefreshLink) and
          (FCurrentPlaylistIndex>=0) and (FCurrentPlaylistIndex<FPlaylistPaths.Count) then
          PlayMediaAtIndex(FCurrentPlaylistIndex)
        else RestartCurrentMedia;
        Result := True;
      end;
    raOfferAlternative,raStop:
      begin
        // Keep the redacted diagnostic snapshot when the stream is stopped.
        FIPTVLastDiagnostic := FIPTVRecovery.DiagnosticsJSON;
        if TryAutomaticIPTVFailover then Exit(True);
        mnuStopClick(nil);
        ShowOSD('Stream recovery stopped after six attempts. Choose a verified alternative in IPTV library tools.');
        Result := True;
      end;
  end;
end;

procedure TFrmMain.ShowIPTVPlaybackDiagnostics;
begin
  var Report := FIPTVLastDiagnostic;
  if FIPTVRecoveryActive and (FIPTVRecovery<>nil) then Report := FIPTVRecovery.DiagnosticsJSON;
  if Report='' then Report := '{"active":false,"attempts":0}';
  var Counts := IPTVTaskCounts;
  PlayerMessage(Report+sLineBreak+Format('Background workers: %d; running: %d; queued: %d; failed: %d',
    [Counts.Workers,Counts.Running,Counts.Pending,Counts.Failed]));
end;

procedure TFrmMain.AddIPTVBookmark;
begin
  if not IPTVSubsystemReady or (FIPTVResumeKey='') or (FMediaPlayer=nil) or not EnforceIPTVPolicy then
  begin PlayerMessage('Play an indexed movie or episode before adding a bookmark.'); Exit; end;
  var Position := libvlc_media_player_get_time(FMediaPlayer);
  if Position < 0 then Exit;
  var Caption := FormatTime(Position);
  var Profile := FIPTVUserProfile; var ItemKey := FIPTVResumeKey; var Request := FPlatformRequest;
  if not PlayerInput('Playback bookmark', 'Label', Caption) then Exit;
  if (Request <> FPlatformRequest) or not EnforceIPTVPolicy then Exit;
  var Work := ScheduleIPTVTask('bookmark-add:' + UIntToStr(GetTickCount64), tpForeground,
    procedure(const Cancel: IIPTVCancelToken)
    begin
      var Saved := False;
      try
        var Database := TLibraryDatabase.Create(function: Boolean begin Result := Cancel.Cancelled; end);
        try
          Database.Connection.SetTimeLimitMS(2000);
          Database.AddBookmark(Profile, ItemKey, Position, Caption);
          Saved := True;
        finally Database.Free; end;
      except end;
      if Cancel.Cancelled then Exit;
      TThread.ForceQueue(nil, TThreadProcedure(procedure
        begin
          if GAppClosing then Exit;
          if Cancel.Cancelled or (Request <> FPlatformRequest) then Exit;
          if Saved then ShowOSD('Playback bookmark saved')
          else ShowOSD('The bookmark could not be saved.');
        end));
    end);
  if Work = nil then ShowOSD('The library is busy; the bookmark was not queued.');
end;

procedure TFrmMain.ShowIPTVBookmarks;
begin
  if not IPTVSubsystemReady or (FIPTVResumeKey='') or (FMediaPlayer=nil) or not EnforceIPTVPolicy then Exit;
  var Profile := FIPTVUserProfile; var ItemKey := FIPTVResumeKey; var Request := FPlatformRequest;
  var Work := ScheduleIPTVTask('bookmarks:' + ItemKey, tpForeground,
    procedure(const Cancel: IIPTVCancelToken)
    begin
      var Rows: TArray<TLibraryBookmark>;
      var Loaded := False;
      try
        var Database := TLibraryDatabase.Create(function: Boolean begin Result := Cancel.Cancelled; end);
        try Rows := Database.Bookmarks(Profile, ItemKey); Loaded := True;
        finally Database.Free; end;
      except end;
      if Cancel.Cancelled then Exit;
      TThread.ForceQueue(nil, TThreadProcedure(procedure
        begin
          if GAppClosing then Exit;
          if Cancel.Cancelled or (Request <> FPlatformRequest) or not EnforceIPTVPolicy then Exit;
          if not Loaded then begin PlayerMessage('The bookmarks could not be loaded.'); Exit; end;
          if Length(Rows)=0 then begin PlayerMessage('This title has no saved bookmarks.'); Exit; end;
          var Labels: TArray<string>; SetLength(Labels, Length(Rows));
          for var I := 0 to High(Rows) do Labels[I] := FormatTime(Rows[I].PositionMS) + ' — ' + Rows[I].LabelText;
          var Selected := PlayerChooseSubtitle(Labels, 'Playback bookmarks');
          if (Selected<0) or (Selected>=Length(Rows)) or (Request<>FPlatformRequest) or not EnforceIPTVPolicy then Exit;
          var Action := PlayerChooseSubtitle(['Go to bookmark','Delete bookmark'], 'Playback bookmark');
          if (Request<>FPlatformRequest) or not EnforceIPTVPolicy then Exit;
          if Action=0 then SeekTo(Rows[Selected].PositionMS)
          else if Action=1 then
          begin
            var ID := Rows[Selected].ID;
            var RemoveWork := ScheduleIPTVTask('bookmark-delete:' + IntToStr(ID), tpForeground,
              procedure(const RemoveCancel: IIPTVCancelToken)
              begin
                var Removed := False;
                try
                  var Database := TLibraryDatabase.Create(function: Boolean begin Result := RemoveCancel.Cancelled; end);
                  try Database.DeleteBookmark(Profile, ID); Removed := True; finally Database.Free; end;
                except end;
                if RemoveCancel.Cancelled then Exit;
                TThread.ForceQueue(nil, TThreadProcedure(procedure
                  begin
                    if GAppClosing then Exit;
                    if RemoveCancel.Cancelled or (Request<>FPlatformRequest) then Exit;
                    if Removed then ShowOSD('Bookmark deleted') else ShowOSD('The bookmark could not be deleted.');
                  end));
              end);
            if RemoveWork=nil then ShowOSD('The library is busy; the bookmark was kept.');
          end;
        end));
    end);
  if Work=nil then ShowOSD('The library is busy. Please try again shortly.');
end;

procedure TFrmMain.SaveIPTVTrackPreferences;
begin
  if not IPTVSubsystemReady or (FIPTVResumeKey='') or (FMediaPlayer=nil) or not EnforceIPTVPolicy then Exit;
  if FIPTVTrackSavePending then
  begin ShowOSD('The previous track selection is still being saved.'); Exit; end;
  var Preferences := Default(TLibraryTrackPreferences);
  Preferences.AudioTrack := -1; Preferences.SubtitleTrack := -1;
  if Assigned(libvlc_audio_get_track) then Preferences.AudioTrack := libvlc_audio_get_track(FMediaPlayer);
  if Assigned(libvlc_video_get_spu) then Preferences.SubtitleTrack := libvlc_video_get_spu(FMediaPlayer);
  Preferences.SubtitlesDisabled := Preferences.SubtitleTrack < 0;
  var Profile := FIPTVUserProfile; var ItemKey := FIPTVResumeKey; var Request := FPlatformRequest;
  FIPTVTrackSavePending := True;
  var Work := ScheduleIPTVTask('track-save:' + ItemKey, tpForeground,
    procedure(const Cancel: IIPTVCancelToken)
    begin
      var Saved := False;
      try
        var Database := TLibraryDatabase.Create(function: Boolean begin Result := Cancel.Cancelled; end);
        try Database.SaveTrackPreferences(Profile, ItemKey, Preferences); Saved := True;
        finally Database.Free; end;
      except end;
      if Cancel.Cancelled then Exit;
      TThread.ForceQueue(nil, TThreadProcedure(procedure
        begin
          if GAppClosing then Exit;
          FIPTVTrackSavePending := False;
          if Cancel.Cancelled or (Request<>FPlatformRequest) then Exit;
          if Saved then
          begin
            FIPTVTrackAudio := Preferences.AudioTrack;
            FIPTVTrackSubtitle := Preferences.SubtitleTrack;
            FIPTVSubtitlesDisabled := Preferences.SubtitlesDisabled;
            ShowOSD('Audio and subtitle selection saved for this title and viewer');
          end
          else ShowOSD('The track selection could not be saved.');
        end));
    end);
  if Work=nil then
  begin FIPTVTrackSavePending := False; ShowOSD('The library is busy; track selection was not queued.'); end;
end;

procedure TFrmMain.RestoreIPTVTrackPreferences;
begin
  if not IPTVSubsystemReady or not FIPTVStateReady or FIPTVTracksApplied or
    (FIPTVResumeKey='') or (FMediaPlayer=nil) then Exit;
  if libvlc_media_player_get_time(FMediaPlayer)<1000 then Exit;
  if not EnforceIPTVPolicy then Exit;
  FIPTVTracksApplied := True;
  // State arrived on the worker. A delayed result must not change tracks after
  // the viewer has already spent time controlling the new playback session.
  if libvlc_media_player_get_time(FMediaPlayer)>5000 then Exit;
  if (FIPTVTrackAudio>=0) and Assigned(libvlc_audio_set_track) then
    libvlc_audio_set_track(FMediaPlayer, FIPTVTrackAudio);
  if Assigned(libvlc_video_set_spu) and
    (FIPTVSubtitlesDisabled or (FIPTVTrackSubtitle>=0)) then
    libvlc_video_set_spu(FMediaPlayer, FIPTVTrackSubtitle);
end;

function TFrmMain.StartIPTVNextEpisode:Boolean;
begin
  Result:=False;
  if not IPTVSubsystemReady or not FSettings.AutoPlayNext or (FIPTVResumeKey='') or (FIPTVUserProfile='') or
    (FActiveIPTVPolicy.Scope='') then Exit;
  if FIPTVNextPending then Exit(True);
  // A movie, missing index entry or final episode falls through the existing
  // loop/after-playback logic on the next tick, without another database lookup.
  if FIPTVNextLookupGeneration=FPlatformRequest then Exit;
  SavePlaybackPosition;
  var Profile:=FIPTVUserProfile;var Request:=FPlatformRequest;
  var CurrentKey:=FIPTVResumeKey;var Scope:=FActiveIPTVPolicy.Scope;
  FIPTVNextPending:=True;FIPTVNextLookupGeneration:=Request;
  var Work:=ScheduleIPTVTask('next-episode:'+CurrentKey+':'+UIntToStr(Request),tpPlayback,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Entry,Next:TLibraryEntry;var Found:=False;
      try
        var Database:=TLibraryDatabase.Create(function:Boolean begin Result:=Cancel.Cancelled;end);
        try
          // GetState contains viewer state only. FindItem supplies the exact
          // catalog identity/episode coordinates via an indexed SQL lookup.
          if Database.FindItem(Scope,CurrentKey,Profile,Entry) and
            (Entry.Kind='Episode') and (Entry.SeriesKey<>'') then
          begin
            Found:=Database.NextEpisode(Profile,Entry.SeriesKey,Entry.SeasonNumber,Entry.EpisodeNumber,Next);
            if Found then Found:=Next.SourceKey=Scope;
            if Found then
            begin
              var Policy:=TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),Next.SourceKey);
              try Found:=Policy.MayAccess(Next.CategoryKey);finally Policy.Free;end;
            end;
          end;
        finally Database.Free;end;
      except Found:=False;end;
      if Cancel.Cancelled then Exit;
      TThread.ForceQueue(nil,
        TThreadProcedure(procedure
        begin
          if GAppClosing or (Request<>FPlatformRequest) or (CurrentKey<>FIPTVResumeKey) then Exit;
          if Cancel.Cancelled then begin FIPTVNextPending:=False;Exit;end;
          if not EnforceIPTVPolicy then begin mnuStopClick(nil);Exit;end;
          if not Found then begin FIPTVNextPending:=False;Exit;end;
          if FrmIPTV=nil then FrmIPTV:=TFrmIPTV.Create(Self);
          FrmIPTV.OpenIndexedLibraryEntry(Next,
            function:Boolean
            begin
              Result:=not GAppClosing and (Request=FPlatformRequest) and
                (CurrentKey=FIPTVResumeKey) and FIPTVNextPending;
            end,
            procedure(Dispatched:Boolean)
            begin
              if GAppClosing or not FIPTVNextPending then Exit;
              // An unrelated manual request owns its own completion now.
              if not Dispatched and (Request<>FPlatformRequest) then Exit;
              FIPTVNextPending:=False;FIPTVNextLookupGeneration:=FPlatformRequest;
              // Direct PlayFile clears pending when it commits the next source.
              // A portal request is only dispatched here: its existing timer
              // handles resolution, Stop cancellation and native start failure.
              if Dispatched and (FStalkerRequest<>nil) then
              begin FIPTVAutoplayPortalPending:=True;Exit;end;
              if not Dispatched or (FIPTVResumeKey=CurrentKey) then mnuStopClick(nil);
            end);
        end));
    end);
  Result:=Work<>nil;
  if not Result then FIPTVNextPending:=False;
end;
