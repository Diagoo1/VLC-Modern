{ On-demand disk timeshift. The main decoder reads the local ring, while one
  provider lease belongs to the ingest session. No additional origin stream. }

procedure TFrmMain.StartLocalTimeShift(ForceHLS:Boolean);
begin
  OnSeekBarLeave(nil);
  if FActiveRendererIndex>=0 then
  begin ShowOSD('Select local display before starting local timeshift.');Exit;end;
  if FTimeShiftSession<>nil then
  begin ShowOSD('Timeshift is already buffering this channel.'); Exit; end;
  if (FTimeShiftDraining<>nil) and not FTimeShiftDraining.InputStopped then
  begin ShowOSD('Waiting for the previous timeshift connection to close.'); Exit; end;
  FTimeShiftDraining:=nil;
  var Finite:=FIPTVResumeKey<>'';
  FIPTVFiniteMedia.TryGetValue(FActiveIPTVPolicyKey,Finite);
  if not IPTVSubsystemReady or (FMediaPlayer=nil) or (FIPTVConnection=nil) or
    (FActiveIPTVPolicy.Scope='') or Finite or
    not (IsHTTPReference(FCurrentFile) or IsIPTVMuxNetworkSource(FCurrentFile)) or
    not EnforceIPTVPolicy then
  begin ShowOSD('Local timeshift requires a playing IPTV live channel with HTTP/HLS, UDP/RTP or RTSP input.'); Exit; end;
  if not Assigned(libvlc_media_new_callbacks) then
  begin ShowOSD('This LibVLC runtime does not support the local timeshift input.'); Exit; end;
  var Options:TArray<string>; var Stored:TStringList;
  if FPlaylistOptions.TryGetValue(FCurrentFile,Stored) then Options:=Stored.ToStringArray;
  var Source:=FCurrentFile; var Lease:=FIPTVConnection;
  // Join the origin decoder before handing the ONE account lease to ingestion.
  if FGPUShaderActive then
  begin
    libvlc_media_player_stop(FMediaPlayer);
    libvlc_video_set_callbacks(FMediaPlayer,nil,nil,nil,nil);
    libvlc_video_set_format_callbacks(FMediaPlayer,nil,nil);
    FGPUShaderActive:=False;
    if FGPUShader<>nil then begin FGPUShader.Flags:=[];FGPUShader.ReleaseDevice;end;
    if mnuGPUAnime4K<>nil then mnuGPUAnime4K.Checked:=False;
    if mnuGPUCAS<>nil then mnuGPUCAS.Checked:=False;
    if mnuGPUDeband<>nil then mnuGPUDeband.Checked:=False;
    if mnuGPUACES<>nil then mnuGPUACES.Checked:=False;
    if mnuGPUCRT<>nil then mnuGPUCRT.Checked:=False;
    libvlc_media_player_set_hwnd(FMediaPlayer,Pointer(pnlVideo.Handle));
  end
  else libvlc_media_player_stop(FMediaPlayer);
  libvlc_media_player_set_media(FMediaPlayer,nil);
  if FCurrentMedia<>nil then begin libvlc_media_release(FCurrentMedia); FCurrentMedia:=nil; end;
  FIPTVRecoveryActive:=False;
  if FIPTVRecovery<>nil then FIPTVRecovery.StopSession;
  FPendingResume:=0; FPendingSeek:=-1;
  try
    FTimeShiftSession:=StartIPTVTimeShift(Source,PlayerDataPath('timeshift'),Options,Lease,256*Int64(1024)*1024,ForceHLS);
    FIPTVConnection:=nil; FTimeShiftWaiting:=True; FTimeShiftExpired:=False;
    var Descriptor:=Default(TMediaDescriptor); Descriptor.Kind:=msTimeshift;
    Descriptor.Location:='timeshift:local'; Descriptor.SourceID:=FActiveIPTVPolicy.Scope;
    Descriptor.OriginalLocation:=Source; Descriptor.IsLive:=True;
    FPlaybackSession.BeginRequest(Descriptor,False);
    ShowOSD('Buffering local timeshift (up to 256 MiB on disk)...');
  except
    on E:Exception do
    begin
      FIPTVConnection:=nil;
      ShowOSD('Timeshift could not start: '+RedactIPTVDiagnostic(E.Message));
    end;
  end;
end;

procedure TFrmMain.SeekLocalTimeShift(DelayMS:Int64;Relative:Boolean);
begin
  if (FTimeShiftSession=nil) or (FMediaPlayer=nil) or not EnforceIPTVPolicy then Exit;
  var State:=FTimeShiftSession.Snapshot;
  if not State.CanSeek then begin ShowOSD('The timeshift window is still buffering.'); Exit; end;
  var WasPaused:=libvlc_media_player_get_state(FMediaPlayer)=libvlc_Paused;
  if Relative and (FTimeShiftPlayback<>nil) then DelayMS:=TimeShiftDelayMS+DelayMS;
  DelayMS:=EnsureRange(DelayMS,Int64(0),State.WindowMilliseconds);
  FPendingResume:=0; FPendingSeek:=-1;
  // Cancel reads BEFORE stop; VLC stop may otherwise wait for fresh source data.
  if FTimeShiftPlayback<>nil then FTimeShiftPlayback.Cancel;
  libvlc_media_player_stop(FMediaPlayer);
  libvlc_media_player_set_media(FMediaPlayer,nil);
  if FCurrentMedia<>nil then begin libvlc_media_release(FCurrentMedia); FCurrentMedia:=nil; end;
  FTimeShiftPlayback:=nil;
  try
    FTimeShiftPlayback:=FTimeShiftSession.CreatePlayback(FVlcInstance,DelayMS);
    FCurrentMedia:=FTimeShiftPlayback.Media;
    libvlc_media_retain(FCurrentMedia); // Independent of the wrapper and native player refs.
    FSettings.ApplyMedia(FCurrentMedia,True,'',FCurrentFile);
    libvlc_media_player_set_hwnd(FMediaPlayer,Pointer(pnlVideo.Handle));
    libvlc_media_player_set_media(FMediaPlayer,FCurrentMedia);
    if libvlc_media_player_play(FMediaPlayer)<>0 then raise EInvalidOpException.Create('Local playback could not start');
    // Apply after the replacement input reaches Playing, using the same
    // deferred-pause owner as ordinary resumed playback.
    FDeferredPause:=WasPaused;
    FTimeShiftWaiting:=False; FTimeShiftExpired:=False; FPlaybackFailed:=False;
    FPlaybackStarted:=False;
    if DelayMS=0 then ShowOSD('Timeshift: live edge')
    else ShowOSD('Timeshift: '+FormatTime(DelayMS)+' behind live');
  except
    on E:Exception do
    begin StopLocalTimeShift; ShowOSD('Timeshift playback: '+RedactIPTVDiagnostic(E.Message)); end;
  end;
end;

procedure TFrmMain.StopLocalTimeShift;
begin
  OnSeekBarLeave(nil);
  if FTimeShiftSession<>nil then FDeferredPause:=False;
  FTimeShiftWaiting:=False; FTimeShiftExpired:=False;
  if FTimeShiftPlayback<>nil then
  begin
    FTimeShiftPlayback.Cancel;
    if FMediaPlayer<>nil then
    begin libvlc_media_player_stop(FMediaPlayer); libvlc_media_player_set_media(FMediaPlayer,nil); end;
    if FCurrentMedia<>nil then begin libvlc_media_release(FCurrentMedia); FCurrentMedia:=nil; end;
    FTimeShiftPlayback:=nil;
  end;
  if FTimeShiftSession<>nil then
  begin
    FTimeShiftSession.Cancel;
    FTimeShiftDraining:=FTimeShiftSession;
    FTimeShiftSession:=nil;
  end;
end;

function TFrmMain.PollLocalTimeShift:Boolean;
begin
  Result:=False;
  if (FTimeShiftDraining<>nil) and FTimeShiftDraining.InputStopped then FTimeShiftDraining:=nil;
  if (FTimeShiftDraining=nil) and Assigned(FTimeShiftDeferredOpen) then
  begin
    var Action:=FTimeShiftDeferredOpen;
    FTimeShiftDeferredOpen:=nil;
    if not GAppClosing and not FClosing and (FTimeShiftDeferredRequest=FPlatformRequest) then
    begin
      Action();
      Exit(True);
    end;
  end;
  if FTimeShiftSession=nil then Exit;
  var State:=FTimeShiftSession.Snapshot;
  if FTimeShiftWaiting then
  begin
    Result:=True;
    if State.CanSeek then SeekLocalTimeShift(0,False)
    else if State.Finished then
    begin
      var Reason:=State.ErrorCode;
      StopLocalTimeShift; ShowOSD('This source did not supply a supported MPEG-TS timeshift stream.'+
        IfThen(Reason<>'',' ('+RedactIPTVDiagnostic(Reason)+')',''));
    end;
    Exit;
  end;
  if State.Finished and (State.ErrorCode<>'') and not FTimeShiftExpired then
  begin
    // Ingest died after playback started: say why instead of silently idling.
    var Reason:=State.ErrorCode;
    {$IFDEF QA_HOOK}TFile.AppendAllText(ExtractFilePath(ParamStr(0))+'qa_ts.txt','ended '+Reason+sLineBreak);{$ENDIF}
    StopLocalTimeShift;
    ShowOSD('Timeshift input ended: '+RedactIPTVDiagnostic(Reason));
    Exit(True);
  end;
  if FTimeShiftExpired then Exit(True);
  if (FTimeShiftPlayback<>nil) and FTimeShiftPlayback.WindowExpired then
  begin
    FTimeShiftExpired:=True; Result:=True;
    FTimeShiftPlayback.Cancel;
    libvlc_media_player_stop(FMediaPlayer);
    ShowOSD('The paused position has left the disk buffer. Choose Timeshift: return to live.');
  end;
end;

function TFrmMain.TimeShiftDelayMS:Int64;
begin
  Result:=0;
  if FTimeShiftPlayback=nil then Exit;
  var PlayerMS:Int64:=-1;
  if (FMediaPlayer<>nil) and (libvlc_media_player_get_state(FMediaPlayer) in [libvlc_Playing,libvlc_Paused]) then
    PlayerMS:=libvlc_media_player_get_time(FMediaPlayer);
  Result:=FTimeShiftPlayback.DelayMilliseconds(PlayerMS);
end;

procedure TFrmMain.ShowLocalTimeShiftStatus;
begin
  if FTimeShiftSession=nil then begin ShowOSD('Local timeshift is not active.'); Exit; end;
  var State:=FTimeShiftSession.Snapshot; var Delay:Int64:=0;
  if FTimeShiftPlayback<>nil then Delay:=TimeShiftDelayMS;
  PlayerMessage(Format('Timeshift window: %s\nBehind live: %s\nDisk buffer: %d MiB / 256 MiB',
    [FormatTime(State.WindowMilliseconds),FormatTime(Delay),State.BufferedBytes div (1024*1024)]).Replace('\n',sLineBreak));
end;


procedure TFrmMain.OpenIPTVMultiview(Index:Integer;const Scope,ItemKey,Category,URL,Title,Portal,MAC:string;
  const Options:TArray<string>);
begin
  if FClosing or not IPTVSubsystemReady then Exit;
  var Device:=ReadPlaybackDeviceProfile;
  if Device.ConstrainedResources then
  begin ShowOSD('Multiview is disabled on this low-resource device to protect normal playback.'); Exit; end;
  if not EnsurePlaybackEngine then Exit;
  var Policy:=TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),Scope);
  try if not Policy.MayAccess(Category) then Exit; finally Policy.Free; end;
  if (FMediaPlayer<>nil) and (libvlc_media_player_get_state(FMediaPlayer) in
    [libvlc_Playing,libvlc_Paused,libvlc_Buffering,libvlc_Opening]) then mnuStopClick(nil);
  if FMultiviewWindow=nil then FMultiviewWindow:=TFrmIPTVMultiview.CreateForPlayer(Self,FVlcInstance);
  var ErrorText:string;
  if not FMultiviewWindow.AddChannel(Index,Scope,ItemKey,Category,URL,Title,Portal,MAC,Options,ErrorText) then
    ShowOSD('Multiview: '+RedactIPTVDiagnostic(ErrorText));
end;


function TFrmMain.PrepareIPTVArchiveProbe(const Scope,Category:string):IIPTVConnectionLease;
begin
  Result:=nil;
  if FClosing or not IPTVSubsystemReady then Exit;
  if (FMultiviewWindow<>nil) and not FMultiviewWindow.Idle then
  begin ShowOSD('Close multiview before playing an archived programme.');Exit;end;
  var Policy:=TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),Scope);
  try if not Policy.MayAccess(Category) then Exit;finally Policy.Free;end;
  if FActiveIPTVPolicy.Scope=Scope then mnuStopClick(nil);
  Result:=TryAcquireIPTVConnection(Scope,'archive-probe-'+TGUID.NewGuid.ToString);
  if Result=nil then ShowOSD('The source connection limit is in use. Try again after the active job closes.');
end;
