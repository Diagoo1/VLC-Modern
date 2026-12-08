function TFrmMain.AudioEffectsPermitted:Boolean;
begin Result:=not PlayerSafeMode and not FSettings.AudioPassthrough and (FPCMContinuity=nil); end;

procedure TFrmMain.InitializeAudioRouting;
begin
  FAudioRoute.Request(FSettings.AudioDeviceID,GetTickCount64);
  try FAudioDevices:=CreateAudioDeviceMonitor; except FAudioDevices:=nil; end;
  if PlayerSafeMode then Exit;
  var Profile:TAudioDeviceProfile;
  if LoadAudioDeviceProfile(FSettings.AudioDeviceID,adUnknown,PlayerDataPath('VLCModern.ini'),Profile) then
  begin
    if FSettings.AudioDeviceID='' then Profile.Audio.AudioPassthrough:=False;
    FActiveAudioProfile:=Profile; FAudioProfileActive:=True;
    ApplyAudioDeviceProfile(Profile,FSettings);
    FAudioProfileDelay:=Profile.DelayUS; FAudioProfilePending:=True;
  end;
end;

function TFrmMain.AudioDeviceChoices:TArray<TAudioDeviceInfo>;
begin
  Result:=nil;
  if FSettings.AudioOutput in [0,1] then
  begin
    if FAudioDevices<>nil then Result:=FAudioDevices.Snapshot.Devices;
    Exit;
  end;
  // Legacy output modules do not use Core Audio endpoint identifiers. Enumerate
  // their own list only on explicit menu/cycle requests; never in a UI timer.
  if (FMediaPlayer=nil) or not Assigned(libvlc_audio_output_device_enum) or
    not Assigned(libvlc_audio_output_device_list_release) then Exit;
  var Head:=libvlc_audio_output_device_enum(FMediaPlayer);
  try
    var Current:=Head; var Count:=0;
    while (Current<>nil) and (Count<64) do
    begin
      var Device:=Default(TAudioDeviceInfo);
      if Current^.psz_device<>nil then Device.ID:=UTF8ToString(Current^.psz_device);
      if Current^.psz_description<>nil then Device.Name:=UTF8ToString(Current^.psz_description);
      if Device.Name='' then Device.Name:='Audio device';
      Result:=Result+[Device]; Inc(Count); Current:=Current^.p_next;
    end;
  finally if Head<>nil then libvlc_audio_output_device_list_release(Head); end;
end;

procedure TFrmMain.SelectAudioDevice(const DeviceID,Caption:string);
begin
  if LeavePCMForAction(procedure begin SelectAudioDevice(DeviceID,Caption);end) then Exit;
  if (Length(DeviceID)>4096) or (FMediaPlayer=nil) or
    not Assigned(libvlc_audio_output_device_set) then Exit;
  for var C in DeviceID do if C<#32 then Exit;
  var Profile:TAudioDeviceProfile; var Kind:=adUnknown;
  if FAudioDevices<>nil then Kind:=FAudioDevices.Snapshot.KindOf(DeviceID);
  var HaveProfile:=not PlayerSafeMode and
    LoadAudioDeviceProfile(DeviceID,Kind,PlayerDataPath('VLCModern.ini'),Profile);
  var Previous:=FSettings;
  FAudioProfilePending:=False; FActiveAudioProfile:=Default(TAudioDeviceProfile);
  var Volume:=libvlc_audio_get_volume(FMediaPlayer);
  if Volume<0 then Volume:=tbVolume.Position;
  var Baseline:=CaptureAudioDeviceProfile(FAudioGlobalSettings,Volume,
    libvlc_audio_get_delay(FMediaPlayer),Kind);
  Baseline.Audio.AudioPassthrough:=False;
  ApplyAudioDeviceProfile(Baseline,FSettings);
  if DeviceID='' then Profile.Audio.AudioPassthrough:=False;
  FAudioProfileActive:=HaveProfile;
  FAudioPCMOverride:=not HaveProfile or (DeviceID='');
  if HaveProfile then
  begin FActiveAudioProfile:=Profile; ApplyAudioDeviceProfile(Profile,FSettings); end;
  ApplySafeSessionPreferences;
  FSettings.AudioDeviceID:=DeviceID;
  var Store:=TAppSettings.Create(PlayerDataPath('VLCModern.ini'));
  try Store.WriteString('Audio','DeviceID',DeviceID); finally Store.Free; end;
  FAudioRoute.Request(DeviceID,GetTickCount64); FAudioRouteNotice:=True;
  var Encoded:=UTF8Encode(DeviceID);
  if Encoded='' then libvlc_audio_output_device_set(FMediaPlayer,nil,nil)
  else libvlc_audio_output_device_set(FMediaPlayer,nil,PAnsiChar(Encoded));
  if not AudioEffectsPermitted and Assigned(libvlc_media_player_set_equalizer) then
    libvlc_media_player_set_equalizer(FMediaPlayer,nil);
  FAudioProfileDelay:=Baseline.DelayUS;
  if HaveProfile then FAudioProfileDelay:=Profile.DelayUS;
  FAudioProfilePending:=True;
  if not AudioSettingsEquivalent(Previous,FSettings) and
      (libvlc_media_player_get_state(FMediaPlayer) in [libvlc_Playing,libvlc_Paused]) then
    begin
      var Position:=Max(Int64(0),libvlc_media_player_get_time(FMediaPlayer));
      var Paused:=libvlc_media_player_get_state(FMediaPlayer)=libvlc_Paused;
      var Platform:=FPlatformMedia.OriginalURL<>'';
      var CanSeek:=libvlc_media_player_is_seekable(FMediaPlayer)<>0;
      RestartCurrentMedia;
      if not Platform then
      begin if CanSeek then FPendingResume:=Position; FDeferredPause:=Paused; end;
    end;
  ShowOSD('Audio output requested: '+Caption);
end;

procedure TFrmMain.PollAudioRouting(State:libvlc_state_t);
begin
  if (FMediaPlayer=nil) or (GetTickCount64<FAudioRouteAt) then Exit;
  FAudioRouteAt:=GetTickCount64+1000;
  var Snapshot:=Default(TAudioDeviceSnapshot);
  if FAudioDevices<>nil then Snapshot:=FAudioDevices.Snapshot;
  var Actual:string; var Known:=TryGetLibVLCAudioDevice(FMediaPlayer,Actual);
  var Playing:=State in [libvlc_Playing,libvlc_Paused];
  // Follow a changed Windows default only if that route was explicitly chosen.
  // Never replace a saved USB/Bluetooth preference with a different endpoint ID.
  if Playing and (FSettings.AudioDeviceID='') and FAudioNativeEndpoints and
    Snapshot.Ready and not Snapshot.Truncated and (Snapshot.DefaultID<>'') and
    (FAudioLastDefault<>'') and (Snapshot.DefaultID<>FAudioLastDefault) then
  begin
    if FSettings.AudioPassthrough then SelectAudioDevice('','Windows default')
    else libvlc_audio_output_device_set(FMediaPlayer,nil,nil);
    FAudioRoute.Request('',GetTickCount64);
  end;
  if Snapshot.Ready and not Snapshot.Truncated then FAudioLastDefault:=Snapshot.DefaultID;
  case FAudioRoute.Observe(Snapshot,Actual,Known,FAudioNativeEndpoints,
    Playing,GetTickCount64) of
    araConfirmed:
      if FAudioRouteNotice then
      begin FAudioRouteNotice:=False; ShowOSD('Audio output confirmed by the playback engine.'); end;
    araRequestUnconfirmed:
      if FAudioRouteNotice then
      begin FAudioRouteNotice:=False; ShowOSD('Audio output was requested; this runtime has not confirmed the device.'); end;
    araFallbackToDefault:
      begin
        if Assigned(libvlc_audio_output_device_set) then
          libvlc_audio_output_device_set(FMediaPlayer,nil,nil);
        // A disappeared digital receiver does not authorize bitstream on the
        // replacement headphones. Override only this session, preserving prefs.
        FAudioPCMOverride:=True;
        if FSettings.AudioPassthrough then
        begin
          FSettings.AudioPassthrough:=False;
          var Position:=Max(Int64(0),libvlc_media_player_get_time(FMediaPlayer));
          var Paused:=State=libvlc_Paused; var Platform:=FPlatformMedia.OriginalURL<>'';
          var CanSeek:=libvlc_media_player_is_seekable(FMediaPlayer)<>0;
          RestartCurrentMedia;
          if not Platform then
          begin if CanSeek then FPendingResume:=Position; FDeferredPause:=Paused; end;
        end;
        FAudioRouteNotice:=True;
        ShowOSD('The selected audio device disconnected. Windows default was requested; your saved device preference was retained.');
      end;
  end;
  Playing:=libvlc_media_player_get_state(FMediaPlayer) in [libvlc_Playing,libvlc_Paused];
  if FAudioProfilePending and Playing then
  begin
    FAudioProfilePending:=False;
    libvlc_audio_set_volume(FMediaPlayer,FSettings.StartupVolume);
    libvlc_audio_set_delay(FMediaPlayer,FAudioProfileDelay); FAudioDelayPending:=False;
    tbVolume.Position:=FSettings.StartupVolume;
    if (FActiveAudioProfile.HasEqualizerBands or FSettings.Equalizer) and (FrmEffects=nil) and AudioEffectsPermitted then
      FrmEffects:=TFrmEffects.Create(Self);
    if Assigned(FrmEffects) then
    begin
      if FActiveAudioProfile.HasEqualizerBands and AudioEffectsPermitted then
      begin
        if not FrmEffects.ApplyProfileEQ(FActiveAudioProfile.EqualizerPreamp,FActiveAudioProfile.EqualizerBands,FSettings.Equalizer) then
        begin
          FrmEffects.RestoreSavedEQ(False);
          ShowOSD('This audio profile EQ could not be applied; the old curve was detached.');
        end;
      end
      else FrmEffects.RestoreSavedEQ(FSettings.Equalizer and AudioEffectsPermitted);
    end;
  end;
  if FAudioDelayPending and Playing then
  begin
    FAudioDelayPending:=False;
    if FAudioProfileActive then libvlc_audio_set_delay(FMediaPlayer,FAudioProfileDelay);
  end;
end;

procedure TFrmMain.SaveCurrentAudioProfile;
begin
  if PlayerSafeMode then begin ShowOSD('Leave safe mode before saving an audio profile.'); Exit; end;
  if FMediaPlayer=nil then Exit;
  if FAudioRoute.FallbackActive then
  begin ShowOSD('Choose the current output explicitly before saving a profile for it.'); Exit; end;
  var Kind:=adUnknown;
  var ID:=FSettings.AudioDeviceID;
  if FAudioDevices<>nil then
  begin
    var Snapshot:=FAudioDevices.Snapshot;
    var ObservedID:=ID; if ObservedID='' then ObservedID:=Snapshot.DefaultID;
    Kind:=Snapshot.KindOf(ObservedID);
  end;
  var Request:=FPlatformRequest; var Alive: TFunc<Boolean> := FPremiumAlive;
  var Choice:=PlayerChooseSubtitle(['This output only','This output and its speaker/headphone category'],
    'Save current audio profile');
  if not Alive() or (Choice<0) or (Request<>FPlatformRequest) or
    FAudioRoute.FallbackActive or (ID<>FSettings.AudioDeviceID) or (FMediaPlayer=nil) then Exit;
  var Volume:=libvlc_audio_get_volume(FMediaPlayer);
  if Volume<0 then Volume:=tbVolume.Position;
  var Profile:=CaptureAudioDeviceProfile(FSettings,Volume,
    libvlc_audio_get_delay(FMediaPlayer),Kind);
  if ID='' then Profile.Audio.AudioPassthrough:=False;
  if Assigned(FrmEffects) then
  begin
    Profile.Audio.Equalizer:=FrmEffects.chkEnableEQ.Checked;
    Profile.HasEqualizerBands:=FrmEffects.CaptureProfileEQ(Profile.EqualizerPreamp,Profile.EqualizerBands);
  end;
  if SaveAudioDeviceProfile(ID,Profile,PlayerDataPath('VLCModern.ini'),Choice=1) then
  begin
    FActiveAudioProfile:=Profile; FAudioProfileActive:=True;
    ShowOSD('Device volume, delay and audio processing profile saved.');
  end
  else ShowOSD('The audio profile could not be saved.');
end;

procedure TFrmMain.CheckVideoStall(const Sample:TPlaybackPerformanceSample;Tick:UInt64);
begin
  // Only a video that was really moving can freeze; cover art and stills never arm.
  var Normal:=Sample.Playing and not Sample.Buffering and not Sample.Seeking and Sample.HasVideo and
    Sample.StatsValid and (Sample.FrameRate>=1) and (Sample.MediaTimeMS>0);
  if not Normal or (Sample.DisplayedPictures<FStallDisplayed) or (Sample.MediaTimeMS<FStallMediaMS) then
  begin
    FStallSeconds:=0;
    if not Normal then FStallArmed:=FStallArmed and Sample.Playing;
    FStallDisplayed:=Sample.DisplayedPictures; FStallMediaMS:=Sample.MediaTimeMS; Exit;
  end;
  var Shown:=Sample.DisplayedPictures-FStallDisplayed;
  var Advanced:=Sample.MediaTimeMS-FStallMediaMS;
  FStallDisplayed:=Sample.DisplayedPictures; FStallMediaMS:=Sample.MediaTimeMS;
  if Shown>=Max(2,Round(Sample.FrameRate/3)) then begin FStallArmed:=True; FStallSeconds:=0; Exit; end;
  if not FStallArmed or (Shown>0) or (Advanced<600) then begin FStallSeconds:=0; Exit; end;
  Inc(FStallSeconds);
  if FStallSeconds<3 then Exit;
  FStallSeconds:=0;
  // First freeze: re-seek in place, which flushes the stuck video decoder.
  // A second freeze soon after on network VOD reopens the stream there.
  if (FStallFixedAt<>0) and (Tick-FStallFixedAt<30000) and CurrentNetworkVOD and
     ReopenNetworkAt(Sample.MediaTimeMS) then
  begin FStallFixedAt:=0; Exit; end;
  FStallFixedAt:=Tick;
  libvlc_media_player_set_time(FMediaPlayer,Sample.MediaTimeMS);
  ShowOSD('Video picture stalled - refreshing at the current position.');
end;

procedure TFrmMain.PollPlaybackPerformance(State:libvlc_state_t);
begin
  var Tick:=GetTickCount64;
  if Tick<FPerformanceAt then Exit;
  FPerformanceAt:=Tick+1000;
  if (FMediaExportJob<>nil) and not FMediaExportJob.Finished and FMediaExportJob.Deferred then
  begin
    if not FExportDeferredNotice then
      ShowOSD('Image export is paused to protect playback. Tools > Media library and playback > Video and decoding > Cancel image export stops it.');
    FExportDeferredNotice:=True;
  end
  else FExportDeferredNotice:=False;
  var Video:=CurrentVideoInfo;
  var Source:=FCurrentFile;
  if FPlatformMedia.StableID<>'' then Source:='platform:'+FPlatformMedia.StableID;
  if Source<>FPerformanceSource then
  begin
    FPerformanceSource:=Source; FPerformance.Reset(Tick); FOptionalSuspendUntil:=0;
    FStallArmed:=False; FStallSeconds:=0; FStallFixedAt:=0; FStallDisplayed:=0; FStallMediaMS:=0;
  end;
  var Sample:=Default(TPlaybackPerformanceSample);
  Sample.AtTick:=Tick; Sample.Playing:=State=libvlc_Playing;
  Sample.Buffering:=State in [libvlc_Opening,libvlc_Buffering];
  Sample.HasVideo:=(Video.Width>0) and (Video.Height>0);
  Sample.Seeking:=(FPendingSeek>=0) or (FPendingResume<>0);
  Sample.MediaTimeMS:=libvlc_media_player_get_time(FMediaPlayer);
  if (FCurrentMedia<>nil) and Assigned(libvlc_media_get_stats) then
  begin
    var Stats:=Default(TLibVLCMediaStats);
    Sample.StatsValid:=libvlc_media_get_stats(FCurrentMedia,@Stats)<>0;
    if Sample.StatsValid then
    begin
      Sample.DecodedVideo:=Stats.DecodedVideo;
      Sample.DisplayedPictures:=Stats.DisplayedPictures; Sample.LostPictures:=Stats.LostPictures;
    end;
  end;
  // Frame-rate reference only at normal speed (fast playback may skip by design).
  if Assigned(libvlc_media_player_get_fps) and Assigned(libvlc_media_player_get_rate) and
     (Abs(libvlc_media_player_get_rate(FMediaPlayer)-1)<0.01) then
  begin
    Sample.FrameRate:=libvlc_media_player_get_fps(FMediaPlayer);
    // Separate platform video+audio reports 0 from LibVLC; the resolved
    // rendition's rate is authoritative there.
    if (Sample.FrameRate<1) and (FPlatformMedia.StableID<>'') then Sample.FrameRate:=FPlatformMedia.FPS;
  end;
  // A lighter rendition already being prepared must not consume the next
  // downgrade attempt (it would be refused and the quota lost).
  CheckVideoStall(Sample,Tick);
  var PerfAction:=FPerformance.Observe(Sample,(FPlatformMedia.StableID<>'') and not FPlatformMedia.IsLive and
    not FPlatformRenewing);
  {$IFDEF QA_HOOK}
  if GetEnvironmentVariable('VLC_PERF_TRACE')<>'' then
  try
    TFile.AppendAllText(GetEnvironmentVariable('VLC_PERF_TRACE'),Format(
      '%d state=%d buf=%s dec=%d disp=%d lost=%d t=%d fps=%.2f h=%d action=%d ratio=%.3f renew=%s'+sLineBreak,
      [Tick,Ord(State),BoolToStr(Sample.Buffering,True),Sample.DecodedVideo,Sample.DisplayedPictures,
       Sample.LostPictures,Sample.MediaTimeMS,Sample.FrameRate,FPlatformMedia.Height,Ord(PerfAction),
       FPerformance.LastDropRatio,BoolToStr(FPlatformRenewing,True)]));
  except end;
  {$ENDIF}
  case PerfAction of
    paSuspendOptional:
      begin
        FOptionalSuspendUntil:=Tick+15000;
        if FSeekDecoder<>nil then FSeekDecoder.Suspend;
        ShowOSD('Sustained dropped frames detected. Optional background media work is temporarily paused.');
      end;
    paLowerSource: if TryLighterPlatformPlayback then FPerformance.Discontinuity(Tick);
  end;
  if FPerformance.UnderPressure and Sample.Playing then FOptionalSuspendUntil:=Tick+15000;
  // Warm the local seek-preview decoder once playback has settled, so the very
  // first hover on the bar shows a picture instead of waiting for a file open.
  if FSeekWarmSource<>Source then
  begin
    if State<>libvlc_Playing then FSeekWarmAt:=0
    else if FSeekWarmAt=0 then FSeekWarmAt:=Tick+600
    else if (Tick>=FSeekWarmAt) and (Tick>=FOptionalSuspendUntil) and not FSeekHoverActive then
    begin
      FSeekWarmSource:=Source; FSeekWarmAt:=0;
      var TotalMS:=libvlc_media_player_get_length(FMediaPlayer);
      if (FCurrentFile<>'') and not FCurrentFile.Contains('://') and not PlayerSafeMode and
         not FIsAudioOnly and (FPCMContinuity=nil) and (FTimeShiftSession=nil) and
         (FPlaybackSession<>nil) and (FCurrentMedia<>nil) and (TotalMS>0) and (Sample.MediaTimeMS>=0) then
      begin
        if FSeekDecoder=nil then
        begin
          FSeekDecoder:=TSeekPreview.Create(imgSeekPreview);
          FSeekDecoder.OnChanged:=SeekPreviewChanged;
        end;
        FSeekDecoder.RequestSource(BuildSeekPreviewRequest(
          EnsureRange(Sample.MediaTimeMS,Int64(0),TotalMS-1),TotalMS));
      end;
    end;
  end;
  SetMediaForeground(State in [libvlc_Playing,libvlc_Opening,libvlc_Buffering],
    (Video.Width>1920) or (Video.Height>1080),Sample.Buffering or (Tick<FOptionalSuspendUntil));
end;

procedure TFrmMain.ConfigureNativeHDR;
begin
  var Choice:=PlayerChooseSubtitle(['Native automatic HDR / SDR','Prefer native SDR tone mapping (supported runtime only)'],
    'Native video output');
  if Choice<0 then Exit;
  if Choice=1 then
  begin
    var Reason:string;
    if not NativeSDROutputAvailable(LibVLCLoadedVersion,ReadPlaybackDeviceProfile,Reason) then
    begin PlayerMessage(Reason); Exit; end;
    if FGPUShaderActive then DisableGPUShaderPipeline(True);
  end;
  var Store:=TAppSettings.Create(PlayerDataPath('VLCModern.ini'));
  try Store.WriteInteger('Video','NativeHDRMode',Choice); finally Store.Free; end;
  ReloadPlayerPreferences;
  ShowOSD('Native output preference saved. It applies on the next media open; unsupported runtimes retain automatic output.');
end;
