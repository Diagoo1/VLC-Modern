{ Lifecycle boundary for optional IPTV storage. All SQL below runs in workers;
  the core player owns only request generations and small current-item values. }

procedure TFrmMain.RunWithIPTV(const Action: TProc);
begin
  if GAppClosing or FClosing or not Assigned(Action) then Exit;
  if IPTVSubsystemReady then
  begin
    try Action();
    except PlayerMessage('The IPTV view could not be opened. Local playback remains available.'); end;
    Exit;
  end;
  FIPTVAfterInit := Action;
  if FIPTVInitTask <> nil then Exit;
  ShowOSD('Preparing IPTV library...');
  FIPTVInitTask := ScheduleIPTVTask('iptv-subsystem-initialize', tpForeground,
    procedure(const Cancel: IIPTVCancelToken)
    begin
      var Available := EnsureIPTVSubsystemReady(
        function: Boolean begin Result := Cancel.Cancelled; end);
      var ErrorText := IPTVSubsystemError;
      var Notice := IPTVSubsystemNotice;
      if Cancel.Cancelled then Exit;
      TThread.ForceQueue(nil,
        TThreadProcedure(procedure
        begin
          if GAppClosing then Exit;
          if Cancel.Cancelled or FClosing then Exit;
          FIPTVInitTask := nil;
          var Next := FIPTVAfterInit;
          FIPTVAfterInit := nil;
          if not Available then
          begin
            if ErrorText = '' then ErrorText := 'The IPTV library is unavailable.';
            PlayerMessage(ErrorText + sLineBreak + 'Local and online media playback remain available.');
            Exit;
          end;
          if Notice <> '' then PlayerMessage(Notice);
          if Assigned(Next) then
            try Next();
            except PlayerMessage('The IPTV view could not be opened. Local playback remains available.'); end;
        end));
    end);
  if FIPTVInitTask = nil then
  begin
    FIPTVAfterInit := nil;
    ShowOSD('The IPTV library is busy. Please open it again shortly.');
  end;
end;

// The saved position, ready before the link is: the film then opens there
// instead of starting at its beginning and jumping.
procedure TFrmMain.ReadResumeAhead(const ItemKey: string);
begin
  FResumeAheadKey := ''; FResumeAheadMS := 0;
  if (ItemKey = '') or not IPTVSubsystemReady or not FSettings.SaveHistory then Exit;
  var Profile := IPTVActiveProfile;
  var Request := FPlatformRequest;
  ScheduleIPTVTask('playback-ahead:' + UIntToStr(Request), tpPlayback,
    procedure(const Cancel: IIPTVCancelToken)
    begin
      var State := Default(TLibraryEntry);
      try
        var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern_IPTV.ini');
        try State := TLibraryIndex.GetState(Profile, ItemKey, Store);
        finally Store.Free; end;
      except Exit; end;
      if Cancel.Cancelled then Exit;
      TThread.ForceQueue(nil,
        TThreadProcedure(procedure
        begin
          if GAppClosing or FClosing or (Request <> FPlatformRequest) then Exit;
          FResumeAheadKey := ItemKey;
          FResumeAheadMS := State.PositionMS;
        end));
    end);
end;

procedure TFrmMain.LoadIPTVPlaybackState;
begin
  if FIPTVStateTask <> nil then FIPTVStateTask.Cancel;
  FIPTVStateTask := nil;
  FIPTVStateReady := False;
  FIPTVStateWriteWarning := False;
  FIPTVCachedRemaining := 0;
  FIPTVTrackAudio := -1; FIPTVTrackSubtitle := -1;
  FIPTVSubtitlesDisabled := False;
  if (FIPTVResumeKey = '') or not IPTVSubsystemReady then Exit;
  var ItemKey := FIPTVResumeKey;
  var Profile := FIPTVUserProfile;
  var Request := FPlatformRequest;
  var SeekSerial := FSeekSerial;
  var RestorePosition := FSettings.SaveHistory;
  FIPTVStateTask := ScheduleIPTVTask('playback-state:' + UIntToStr(Request), tpPlayback,
    procedure(const Cancel: IIPTVCancelToken)
    begin
      var State := Default(TLibraryEntry);
      var Tracks := Default(TLibraryTrackPreferences);
      Tracks.AudioTrack := -1; Tracks.SubtitleTrack := -1;
      var Loaded := False;
      try
        if Cancel.Cancelled then Exit;
        var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern_IPTV.ini');
        try State := TLibraryIndex.GetState(Profile, ItemKey, Store);
        finally Store.Free; end;
        if Cancel.Cancelled then Exit;
        Tracks := TLibraryIndex.TrackPreferences(Profile, ItemKey);
        Loaded := True;
      except end;
      if Cancel.Cancelled then Exit;
      TThread.ForceQueue(nil,
        TThreadProcedure(procedure
        begin
          if GAppClosing then Exit;
          if Cancel.Cancelled or FClosing or (Request <> FPlatformRequest) or
            (ItemKey <> FIPTVResumeKey) or (Profile <> FIPTVUserProfile) or
            (Profile <> IPTVActiveProfile) then Exit;
          FIPTVStateTask := nil;
          // A failed read must not overwrite an unknown previous resume position.
          FIPTVStateReady := Loaded;
          if not Loaded then
          begin ShowOSD('Saved viewing state is unavailable for this playback session.'); Exit; end;
          FIPTVCachedRemaining := State.RemainingMS;
          FIPTVTrackAudio := Tracks.AudioTrack;
          FIPTVTrackSubtitle := Tracks.SubtitleTrack;
          FIPTVSubtitlesDisabled := Tracks.SubtitlesDisabled;
          // Opened at its place already (FMediaStartMS).
          if RestorePosition and (FMediaStartMS = 0) and (SeekSerial = FSeekSerial) and (FMediaPlayer <> nil) and
            (libvlc_media_player_get_time(FMediaPlayer) < 5000) then
            FPendingResume := State.PositionMS;
        end));
    end);
  if FIPTVStateTask = nil then
    ShowOSD('Saved viewing state could not be loaded while the library is busy.');
end;
