{ Completion adapters: no service owns a form, and every asynchronous result
  is checked against both the form lifetime and the current playback ticket. }

procedure TFrmMain.ApplySafeSessionPreferences;
begin
  if not PlayerSafeMode then Exit;
  FSettings.StartFullscreen:=False; FSettings.AutoPlayNext:=False;
  FSettings.Transform:=0; FSettings.NativeHDRMode:=0;
  FSettings.PreservePitch:=False; FSettings.EqualizerTwoPass:=False;
  FSettings.ReplayPreamp:=0; FSettings.ReplayDefault:=0;
  FSettings.AfterPlayback:=0; FSettings.AudioDeviceID:='';
  FSettings.AudioOutput:=0; FSettings.VideoOutput:=0; FSettings.Hardware:=0;
  FSettings.Normalize:=False; FSettings.Compressor:=False;
  FSettings.Spatializer:=False; FSettings.Widener:=False; FSettings.Equalizer:=False;
  FSettings.VoiceClarifier:=False; FSettings.NightMode:=False;
  FSettings.HeadphoneSurround:=False; FSettings.KaraokeMode:=False;
  FSettings.AudioPassthrough:=False; FSettings.ReplayGain:=0;
  FSettings.VideoAdjust:=False; FSettings.Lut3DPath:='';
  FSettings.ShaderInvert:=False; FSettings.ShaderSharpen:=False;
  FSettings.ShaderEdgeDetect:=False; FSettings.ShaderFilmGrain:=False;
  FSettings.ShaderDenoise:=False; FSettings.ShaderSepia:=False;
  FSettings.ShaderPosterize:=False; FSettings.ShaderAnaglyph:=False;
  FSettings.Sharpen:=0; FSettings.Deband:=0;
end;

function TFrmMain.TryLighterPlatformPlayback:Boolean;
begin
  Result:=False;
  if FClosing or FPlatformRenewing or (FMediaPlayer=nil) or
    (FPlatformMedia.StableID='') or FPlatformMedia.IsLive or
    not (libvlc_media_player_get_state(FMediaPlayer) in [libvlc_Playing,libvlc_Paused,libvlc_Buffering]) then Exit;
  var Policy:TPlatformPlaybackPolicy;
  if not TryLighterPlatformPolicy(FPlatformMedia.Formats,CurrentPlatformPolicy,
    FPlatformMedia.Height,FPlatformMedia.FPS,Policy) then Exit;
  if not FPlatformRecoveryBudget.TryBegin(FPlatformMedia.StableID,GetTickCount64) then Exit;
  var Previous:=FPlatformMedia; var Request:=FPlatformRequest; var Alive: TFunc<Boolean> := FPremiumAlive;
  FPlatformRenewing:=True;
  ShowOSD('Preparing a lower source rendition while keeping your position...');
  try
    TYtDlpResolver.RefreshPlaybackAsync(Previous,Policy,
      procedure(const Media:TPlatformResolvedMedia;const ErrorText:string;Success:Boolean)
      begin
        if not Alive() then Exit;
        if Request<>FPlatformRequest then Exit;
        FPlatformRecoveryBudget.Complete(Previous.StableID);
        FPlatformRenewing:=False;
        if not Success or (Media.StableID<>Previous.StableID) then
        begin ShowOSD('The lighter rendition could not be prepared. Current playback was retained.'); Exit; end;
        FPlatformRestoreMS:=Max(Int64(0),libvlc_media_player_get_time(FMediaPlayer));
        FPlatformRestoreURL:=Previous.OriginalURL;
        FPlatformRestorePause:=libvlc_media_player_get_state(FMediaPlayer)=libvlc_Paused;
        FPlatformOverride.AssignPolicy(Previous.OriginalURL,Policy);
        PlayResolvedPlatform(Media);
      end);
    Result:=True;
  except
    FPlatformRecoveryBudget.Complete(Previous.StableID);
    FPlatformRenewing:=False;
    ShowOSD('The lighter rendition request could not be started.');
  end;
end;

procedure TFrmMain.RestoreRecoverySession;
begin
  var Alive: TFunc<Boolean> := FPremiumAlive; var Request:=FPlatformRequest;
  var Work:=ScheduleIPTVTask('premium:recover-session',tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Session:TRecoverySession;
      var Found:=ReadRecoverySession(Session);
      if Found and not Session.Source.Contains('://') then Found:=FileExists(Session.Source);
      if Found and Session.Source.Contains('://') then Found:=TYtDlpResolver.IsSupportedSiteUrl(Session.Source);
      TThread.Queue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled or (Request<>FPlatformRequest) then Exit;
          if not Found then begin PlayerMessage('No readable saved local/online session is available.'); Exit; end;
          // Showing a filename/title never exposes a protected stream URL.
          var LabelText:=ExtractFileName(Session.Source);
          if Session.Source.Contains('://') then LabelText:='Previous online video';
          var Choice:=PlayerChooseSubtitle(['Reopen at '+FormatTime(Session.PositionMS),
            'Discard saved session'],LabelText);
          if not Alive() or (Request<>FPlatformRequest) or (Choice<0) then Exit;
          if Choice=1 then
          begin
            ScheduleIPTVTask('premium:session-save',tpForeground,
              procedure(const Token:IIPTVCancelToken)
              begin if not Token.Cancelled then ClearRecoverySession; end);
            Exit;
          end;
          if Session.Source.Contains('://') then
          begin
            FPlatformRestoreURL:=Session.Source; FPlatformRestoreMS:=Session.PositionMS;
            FPlatformRestorePause:=Session.Paused;
            PlayFile(Session.Source);
          end
          else
          begin
            PlayFile(Session.Source);
            if SameText(FCurrentFile,Session.Source) then
            begin FPendingResume:=Session.PositionMS; FDeferredPause:=Session.Paused; end;
          end;
        end));
    end);
  if Work=nil then ShowOSD('Session recovery could not be queued.');
end;

procedure TFrmMain.ShowStorageMode;
begin
  PlayerMessage(PlayerStorageDescription+#13#10+#13#10+
    'Data: '+PlayerDataPath('')+#13#10+'Cache: '+PlayerCachePath('')+#13#10+#13#10+
    'To opt into portable storage, close the player and create an empty VLCModern.portable.ini beside the executable in a writable folder. '+
    'This selects a separate settings store on the next launch; it does not silently move or overwrite an existing profile. '+
    'Protected credentials need to be entered again on a different Windows account or PC.'+#13#10+#13#10+
    'Start with /safe or --safe-mode for a temporary safe session.');
end;

procedure TFrmMain.ConfigureSeriesSkip;
begin
  if (FSeriesSkipKey='') or (FMediaPlayer=nil) then
  begin ShowOSD('Open a local episode with a recognizable series/season/episode filename first.'); Exit; end;
  var Key:=FSeriesSkipKey; var Request:=FPlatformRequest; var Rule:=FSeriesSkip;
  var Choice:=PlayerChooseSubtitle(['Use current position as the end of this series intro',
    'Set this series ending duration','Clear this series skip rule'],'Series playback markers');
  if (Choice<0) or (Request<>FPlatformRequest) then Exit;
  case Choice of
    0: begin Rule.IntroStartMS:=0;Rule.IntroEndMS:=libvlc_media_player_get_time(FMediaPlayer);end;
    1: begin
      var Seconds:=IntToStr(Rule.OutroDurationMS div 1000); var Value:Integer;
      if not PlayerInput('Series ending','Seconds before the end (0 disables, maximum 600):',Seconds,True) or
        not TryStrToInt(Seconds,Value) or (Value<0) or (Value>600) then Exit;
      Rule.OutroDurationMS:=Int64(Value)*1000;Rule.OutroTailMS:=0;
    end;
    2: Rule:=Default(TSeriesSkipRule);
  end;
  if (Request<>FPlatformRequest) then Exit;
  if not ValidSeriesSkipRule(Rule,libvlc_media_player_get_length(FMediaPlayer)) then
  begin ShowOSD('The markers must leave at least half the episode playable.'); Exit; end;
  if SaveSeriesSkipRule(Key,Rule) then
  begin
    FSeriesSkip:=Rule; FOpeningSkipped:=True;
    ShowOSD('Series markers saved for episodes in this folder.');
  end
  else ShowOSD('The series rule could not be saved.');
end;

procedure TFrmMain.WMAppCommand(var Msg:TMessage);
begin
  if FClosing then begin Msg.Result:=0; Exit; end;
  var Command:=(NativeUInt(Msg.LParam) shr 16) and $0FFF;
  case Command of
    // Mouse side buttons (XBUTTON1/2 arrive as browser back/forward).
    1, 2: if not HandleExtraMouseButton(Command = 2) then begin inherited DefaultHandler(Msg); Exit; end;
    11: mnuNextClick(nil);
    12: mnuPreviousClick(nil);
    13: mnuStopClick(nil);
    14: mnuPlayPauseClick(nil);
    46: if (FMediaPlayer<>nil) and (libvlc_media_player_get_state(FMediaPlayer)<>libvlc_Playing) then mnuPlayPauseClick(nil);
    47: if (FMediaPlayer<>nil) and (libvlc_media_player_get_state(FMediaPlayer)=libvlc_Playing) then mnuPlayPauseClick(nil);
  else inherited DefaultHandler(Msg); Exit;
  end;
  Msg.Result:=1;
end;
