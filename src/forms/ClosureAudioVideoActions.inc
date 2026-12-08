procedure TFrmMain.InitializeClosurePlayback;
begin
  FDecodedFrameUS:=-1;
  if not PlayerSafeMode then FSystemMedia:=StartSystemMediaControls(Handle);
end;

function TFrmMain.PlaybackPositionMS:Int64;
begin
  if FPCMContinuity<>nil then Exit(FPCMContinuity.Snapshot.PositionMS);
  if FDecodedFrameUS>=0 then Exit(FDecodedFrameUS div 1000);
  Result:=0;if FMediaPlayer<>nil then Result:=Max(Int64(0),libvlc_media_player_get_time(FMediaPlayer));
end;

function TFrmMain.PlaybackDurationMS:Int64;
begin
  if FPCMContinuity<>nil then Exit(FPCMContinuity.Snapshot.DurationMS);
  Result:=0;if FMediaPlayer<>nil then Result:=Max(Int64(0),libvlc_media_player_get_length(FMediaPlayer));
end;

procedure TFrmMain.CloseClosurePlayback;
begin
  if FSystemMedia<>nil then FSystemMedia.Cancel;
  FSystemMedia:=nil;
  if FDecoderProbeTask<>nil then FDecoderProbeTask.Cancel;
  FDecoderProbeTask:=nil;
  if FDecoderProbe<>nil then FDecoderProbe.Cancel;
  FDecoderProbe:=nil;
  if FPCMContinuity<>nil then FPCMContinuity.Cancel;
  FPCMContinuity:=nil;FPCMDeferredOpen:=nil;
  FClosureDeferredAction:=nil;
  ClearDecodedFrame(False);FreeAndNil(FDecodedFrameImage);FreeAndNil(FDecodedFramePanel);
  FreeAndNil(FIsolatedPlayer);
end;

function TFrmMain.LeavePCMForAction(const Action:TProc):Boolean;
begin
  Result:=FPCMContinuity<>nil;if not Result then Exit;
  SavePCMPlaybackState;
  var PCM:=FPCMContinuity.Snapshot;var Source:=PCM.Source;
  if Source='' then Source:=FCurrentFile;
  var Open:TProc:=procedure
    begin
      PlayFile(Source);
      if not SameText(FCurrentFile,Source) or (FCurrentMedia=nil) then Exit;
      FPendingResume:=PCM.PositionMS;FDeferredPause:=PCM.Paused;
      FClosureDeferredAction:=Action;FClosureDeferredRequest:=FPlatformRequest;
      FClosureDeferredAt:=GetTickCount64+15000;
    end;
  if not DeferUntilPCMStops(Open) then Open();
  ShowOSD('Returning to ordinary playback to apply this control.');
end;

function TFrmMain.DeferUntilPCMStops(const Action:TProc):Boolean;
begin
  Result:=FPCMContinuity<>nil;if not Result then Exit;
  if FPCMContinuity.Snapshot.Finished then
  begin FPCMContinuity:=nil;FPCMDeferredOpen:=nil;Exit(False);end;
  FPCMDeferredOpen:=Action;FPCMContinuity.Cancel;
end;

procedure TFrmMain.ResumeOrdinaryFromPCM(PositionMS:Int64;Paused:Boolean);
begin
  if FPCMContinuity=nil then Exit;
  var Source:=FPCMContinuity.Snapshot.Source;
  if Source='' then Source:=FCurrentFile;
  ShowOSD('Returning to ordinary playback for seeking or speed/effect controls.');
  var Resume:TProc:=procedure
    begin
      PlayFile(Source);
      if SameText(FCurrentFile,Source) then
      begin FPendingResume:=Max(Int64(0),PositionMS);FDeferredPause:=Paused;end;
    end;
  if not DeferUntilPCMStops(Resume) then Resume();
end;

procedure TFrmMain.ConfigurePCMContinuity;
begin
  if FPCMContinuity<>nil then
  begin
    var State:=FPCMContinuity.Snapshot;
    ResumeOrdinaryFromPCM(State.PositionMS,State.Paused);Exit;
  end;
  if PlayerSafeMode or (FCurrentFile='') or FCurrentFile.Contains('://') or
    MediaPathNeedsBackgroundIO(FCurrentFile) or
    not MatchText(ExtractFileExt(FCurrentFile),['.mp3','.flac','.wav','.m4a','.aac','.ogg','.opus','.wma','.aiff','.aif','.ape','.mka']) then
  begin ShowOSD('Choose a local audio file before starting continuous PCM playback.');Exit;end;
  if FSettings.AudioPassthrough or FSettings.Equalizer or FSettings.Normalize or
    FSettings.Compressor or FSettings.Spatializer or FSettings.Widener or
    FSettings.VoiceClarifier or FSettings.NightMode or FSettings.HeadphoneSurround or
    FSettings.KaraokeMode or (FSettings.ReplayGain<>0) or (FSettings.ChannelMode<>0) or
    ((FMediaPlayer<>nil) and (Abs(libvlc_media_player_get_rate(FMediaPlayer)-1)>0.001)) then
  begin ShowOSD('Continuous PCM uses normal speed without passthrough, DSP, replay gain or channel effects. Disable those options first.');Exit;end;
  var Pick:=PlayerChooseSubtitle(['Gapless (sample-clock transition)','Crossfade 500 ms',
    'Crossfade 1000 ms','Crossfade 2000 ms'],'Continuous audio playlist');
  if FClosing or (Pick<0) then Exit;
  var Source:=FCurrentFile;var NextSource:='';
  FPCMQueuedIndex:=NextPCMPlaylistIndex;
  if FPCMQueuedIndex>=0 then NextSource:=PlaylistMediaPath(FPlaylistPaths[FPCMQueuedIndex]);
  if NextSource.Contains('://') or MediaPathNeedsBackgroundIO(NextSource) then NextSource:='';
  var Fade:Cardinal:=0;
  case Pick of 1:Fade:=500;2:Fade:=1000;3:Fade:=2000;end;
  var Endpoint:=FSettings.AudioDeviceID;
  if (Endpoint<>'') and not IsNativeAudioEndpointID(Endpoint) then
  begin ShowOSD('Choose the Windows default or a native Windows audio endpoint for continuous PCM.');Exit;end;
  var WasMuted:=FMuted;
  mnuStopClick(nil);
  SwitchToAudioMode(Source);
  if FMediaPlayer<>nil then libvlc_media_player_set_media(FMediaPlayer,nil);
  if FCurrentMedia<>nil then begin libvlc_media_release(FCurrentMedia);FCurrentMedia:=nil;end;
  var ErrorText:string;
  if not StartPCMContinuity(Source,NextSource,Endpoint,Fade,False,FPCMContinuity,ErrorText) then
  begin ShowOSD('Continuous audio: '+ErrorText);Exit;end;
  FPCMSource:='';FPCMLastSource:='';FPCMTransitions:=0;FPCMStateAt:=0;
  FPendingVolume:=EnsureRange(modernVolumeSlider.Volume,0,100);
  FMuted:=WasMuted;
  if FMuted then FPCMContinuity.SetVolume(0) else FPCMContinuity.SetVolume(FPendingVolume);
  if modernVolumeSlider.Volume>100 then modernVolumeSlider.Volume:=100;
  ShowOSD('Preparing continuous PCM audio. Decoding and buffering run outside the interface.');
end;

function TFrmMain.NextPCMPlaylistIndex:Integer;
begin
  Result:=-1;
  if (FCurrentPlaylistIndex<0) or (FCurrentPlaylistIndex>=FPlaylistPaths.Count) then Exit;
  if FLoopMode=lmLoopOne then Exit(FCurrentPlaylistIndex);
  if FCurrentPlaylistIndex+1<FPlaylistPaths.Count then Exit(FCurrentPlaylistIndex+1);
  if FLoopMode=lmLoopAll then Result:=0;
end;

procedure TFrmMain.SavePCMPlaybackState;
begin
  if (FPCMContinuity=nil) or not FSettings.SaveHistory then Exit;
  var PCM:=FPCMContinuity.Snapshot;
  if (PCM.Source='') or (PCM.DurationMS<=0) then Exit;
  var Volume:=FPendingVolume;
  // Immutable snapshot; the task never captures or reads the form.
  ScheduleIPTVTask('closure:pcm-state',tpBackground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      if Cancel.Cancelled then Exit;
      var Store:=TPlaybackResumeStore.Create;
      try
        if PCM.PositionMS>=PCM.DurationMS-5000 then Store.DeleteState(PCM.Source)
        else
        begin
          var State:=Default(TFilePlaybackState);State.Position:=PCM.PositionMS;
          State.AudioTrack:=-1;State.SubtitleTrack:=-1;State.Volume:=Volume;State.LastPlayed:=Now;
          Store.SaveState(PCM.Source,State);
        end;
      finally Store.Free;end;
      if Cancel.Cancelled then Exit;
      var Session:=Default(TRecoverySession);Session.Source:=PCM.Source;
      Session.PositionMS:=PCM.PositionMS;Session.Paused:=PCM.Paused;
      WriteRecoverySession(Session);
      if FileExists(PlayerDataPath('library'+PathDelim+'local-media.sqlite')) then
      begin
        var Catalog:=TLocalMediaLibrary.Create(function:Boolean begin Result:=Cancel.Cancelled;end);
        try Catalog.RecordPlayback(PCM.Source,PCM.PositionMS,PCM.DurationMS,'');finally Catalog.Free;end;
      end;
    end);
end;

function TFrmMain.PollPCMContinuity:Boolean;
begin
  Result:=FPCMContinuity<>nil;if not Result then Exit;
  var State:=FPCMContinuity.Snapshot;
  if (GetTickCount64>=FPCMStateAt) or State.Finished then
  begin FPCMStateAt:=GetTickCount64+5000;SavePCMPlaybackState;end;
  if State.Finished then
  begin
    FPCMContinuity:=nil;
    var Open:=FPCMDeferredOpen;FPCMDeferredOpen:=nil;
    FPCMLastSource:=State.Source;
    if Assigned(Open) then begin Open();Exit(True);end;
    SetMediaForeground(False,False,False);
    if btnPlay<>nil then begin btnPlay.IconKind:=ikPlay;btnPlay.Hint:='Play (Space)';end;
    if modernSeekBar<>nil then modernSeekBar.Enabled:=True;
    if State.ErrorCode<>'' then ShowOSD('Continuous audio stopped: '+State.ErrorCode)
    else if not State.Cancelled then ShowOSD('Continuous audio playlist finished.');
    Exit(False);
  end;
  if not State.Ready then Exit;
  SetMediaForeground(not State.Paused,False,False);
  if (State.Source<>'') and (not SameText(FPCMSource,State.Source) or (State.Transitions<>FPCMTransitions)) then
  begin
    if (State.Transitions<>FPCMTransitions) and (FPCMQueuedIndex>=0) and
      (FPCMQueuedIndex<FPlaylistPaths.Count) and
      SameText(PlaylistMediaPath(FPlaylistPaths[FPCMQueuedIndex]),State.Source) then
      FCurrentPlaylistIndex:=FPCMQueuedIndex;
    FPCMTransitions:=State.Transitions;
    FPCMSource:=State.Source;FCurrentFile:=State.Source;
    var Index:=-1;
    if (FCurrentPlaylistIndex>=0) and (FCurrentPlaylistIndex<FPlaylistPaths.Count) and
      SameText(PlaylistMediaPath(FPlaylistPaths[FCurrentPlaylistIndex]),State.Source) then Index:=FCurrentPlaylistIndex
    else for var I:=0 to FPlaylistPaths.Count-1 do
      if SameText(PlaylistMediaPath(FPlaylistPaths[I]),State.Source) then begin Index:=I;Break;end;
    if Index>=0 then begin FCurrentPlaylistIndex:=Index;lstPlaylist.ItemIndex:=Index;end;
    if lblAudioTitle<>nil then lblAudioTitle.Caption:=ChangeFileExt(ExtractFileName(State.Source),'');
    if lblAudioArtist<>nil then lblAudioArtist.Caption:='Continuous PCM';
  end;
  if (State.NextSource='') and (State.Queued=0) then
  begin
    var Index:=NextPCMPlaylistIndex;
    if Index>=0 then
    begin
      var Next:=PlaylistMediaPath(FPlaylistPaths[Index]);
      if not Next.Contains('://') and not MediaPathNeedsBackgroundIO(Next) and FPCMContinuity.QueueNext(Next) then
        FPCMQueuedIndex:=Index;
    end;
  end;
  if btnPlay<>nil then
    if State.Paused then btnPlay.IconKind:=ikPlay else btnPlay.IconKind:=ikPause;
  UpdatePlaybackTimeDisplay(State.PositionMS,State.DurationMS);
  if (modernSeekBar<>nil) and not modernSeekBar.IsDragging then
  begin
    modernSeekBar.Enabled:=State.DurationMS>0;
    if State.DurationMS>0 then modernSeekBar.Position:=EnsureRange(State.PositionMS/State.DurationMS,0.0,1.0);
  end;
  if FWebRemote<>nil then
    FWebRemote.UpdateStatus(ExtractFileName(State.Source),IfThen(State.Paused,'Paused','Playing'),
      State.PositionMS,State.DurationMS,FPendingVolume,FMuted);
end;

procedure TFrmMain.ClearDecodedFrame(SeekNative:Boolean);
begin
  if FReverseFrameJob<>nil then FReverseFrameJob.Cancel;
  FReverseFrameJob:=nil;
  var Position:=FDecodedFrameUS;FDecodedFrameUS:=-1;
  if FDecodedFrameImage<>nil then FDecodedFrameImage.Visible:=False;
  if FDecodedFramePanel<>nil then FDecodedFramePanel.Visible:=False;
  for var Child in FDecodedFrameHiddenVideo do if IsWindow(Child) then ShowWindow(Child,SW_SHOWNA);
  FDecodedFrameHiddenVideo:=nil;
  if SeekNative and (Position>=0) and (FMediaPlayer<>nil) then SeekTo(Position div 1000);
end;

procedure TFrmMain.StepDecodedFrame(Forward:Boolean);
begin
  if FClosing or PlayerSafeMode or (FPCMContinuity<>nil) or (FMediaPlayer=nil) or
    (FCurrentFile='') or FCurrentFile.Contains('://') or MediaPathNeedsBackgroundIO(FCurrentFile) then
  begin ShowOSD('Decoded frame stepping needs a local finite video.');Exit;end;
  if FReverseFrameJob<>nil then FReverseFrameJob.Cancel;
  var Position:=FDecodedFrameUS;
  libvlc_media_player_set_pause(FMediaPlayer,1);
  // First step from LibVLC's own frame: its reported time lags the picture
  // (LibVLC 3), so a small snapshot of the displayed frame lets the worker
  // find the exact frame on screen before stepping (G090).
  var Anchor:='';
  if Position<0 then
  begin
    Position:=Max(Int64(0),libvlc_media_player_get_time(FMediaPlayer))*1000;
    var Snap:=TPath.Combine(TPath.GetTempPath,'vlcm-anchor-'+IntToStr(GetCurrentProcessId)+'-'+IntToStr(GetTickCount64)+'.png');
    if Assigned(libvlc_video_take_snapshot) and
      (libvlc_video_take_snapshot(FMediaPlayer,0,PAnsiChar(UTF8String(Snap)),128,0)=0) and FileExists(Snap) then Anchor:=Snap;
  end;
  FReverseFrameRequest:=FPlatformRequest;
  var ErrorText:string;
  if not StartAdjacentFrame(FCurrentFile,Position,Forward,1920,1080,FReverseFrameJob,ErrorText,Anchor) then
  begin
    if Anchor<>'' then System.SysUtils.DeleteFile(Anchor);
    ShowOSD('Frame stepping: '+ErrorText);
  end;
end;

procedure TFrmMain.ProbeCurrentDecoder;
begin
  if (FCurrentFile='') or FCurrentFile.Contains('://') or MediaPathNeedsBackgroundIO(FCurrentFile) then
  begin ShowOSD('Choose a local file to test its exact codec, bit depth and dimensions.');Exit;end;
  if FDecoderProbeTask<>nil then FDecoderProbeTask.Cancel;
  if FDecoderProbe<>nil then FDecoderProbe.Cancel;
  FDecoderProbe:=nil;
  var Source:=FCurrentFile;var Request:=FPlatformRequest;var Alive: TFunc<Boolean> := FPremiumAlive;
  FDecoderProbeTask:=ScheduleIPTVTask('closure:decoder-probe',tpBackground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Runtime:TMediaToolRuntime;var Info:TMediaToolProbeInfo;var Video:TMediaToolStream;
      var ErrorText:string;var Probe:IDecoderCapabilityProbe:=nil;
      try
        var Cancelled:TFunc<Boolean>:=function:Boolean begin Result:=Cancel.Cancelled or not Alive();end;
        if ResolveMediaToolRuntime(Runtime,ErrorText) and
          ProbeMediaTool(Runtime,Source,Cancelled,Info,ErrorText) and Info.FirstPlayableVideo(Video) and not Cancelled() then
        begin
          var Bits:Integer;
          if not HardwareProbeSourceSupported(Video,Bits) then
            ErrorText:='This exact codec profile, chroma format or sample depth is not covered by the decoder probe.'
          else Probe:=StartDecoderCapabilityProbe(Video.CodecName,Bits,Video.Width,Video.Height);
          if (Probe=nil) and (ErrorText='') then ErrorText:='This codec profile is not supported by the hardware capability probe.';
        end;
        if (Probe=nil) and (ErrorText='') then ErrorText:='No supported video stream was found in this file.';
      except on E:Exception do ErrorText:=RedactIPTVDiagnostic(E.Message);end;
      TThread.Queue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled or (Request<>FPlatformRequest) then
          begin if Probe<>nil then Probe.Cancel;Exit;end;
          FDecoderProbe:=Probe;
          if (Probe=nil) and (ErrorText<>'') then ShowOSD('Decoder probe: '+ErrorText);
        end));
    end);
  if FDecoderProbeTask=nil then ShowOSD('Decoder probe could not be queued.')
  else ShowOSD('Reading the source format and testing the actual hardware decoder in the background.');
end;

procedure TFrmMain.PollClosurePlayback;
begin
  if Assigned(FClosureDeferredAction) and ((FClosureDeferredRequest<>FPlatformRequest) or
    (GetTickCount64>=FClosureDeferredAt)) then FClosureDeferredAction:=nil;
  if FDecoderProbe<>nil then
  begin
    var Probe:=FDecoderProbe.Snapshot;
    if Probe.Finished then
    begin
      FDecoderProbe:=nil;
      if Probe.Supported then ShowOSD(Format('Hardware decoder created: %s, %s %d-bit %dx%d. Playback diagnostics still determine which decoder VLC uses.',
        [Probe.Adapter,Probe.Codec,Probe.Bits,Probe.Width,Probe.Height]))
      else ShowOSD('The requested hardware decoder was not confirmed: '+Probe.ErrorCode);
    end;
  end;
  if FReverseFrameJob<>nil then
  begin
    var State:=FReverseFrameJob.Snapshot;
    if State.Finished then
    begin
      var Pixels:TBytes;
      if (FReverseFrameRequest=FPlatformRequest) and FReverseFrameJob.TakeFrame(Pixels,State) and
        (State.Width>0) and (State.Height>0) and (State.Width<=1920) and (State.Height<=1080) and
        (Int64(Length(Pixels))=Int64(State.Width)*State.Height*4) then
      begin
        if FDecodedFrameImage=nil then
        begin
          // A windowed host is required: LibVLC's child window would paint over a windowless TImage.
          FDecodedFramePanel:=TPanel.Create(Self);FDecodedFramePanel.Parent:=pnlVideo;
          FDecodedFramePanel.Align:=alClient;FDecodedFramePanel.BevelOuter:=bvNone;
          FDecodedFramePanel.ParentBackground:=False;FDecodedFramePanel.Color:=clBlack;FDecodedFramePanel.Caption:='';
          FDecodedFrameImage:=TImage.Create(Self);FDecodedFrameImage.Parent:=FDecodedFramePanel;
          FDecodedFrameImage.Align:=alClient;FDecodedFrameImage.Center:=True;
          FDecodedFrameImage.Proportional:=True;FDecodedFrameImage.Stretch:=True;
        end;
        var Bitmap:=TBitmap.Create;
        try
          Bitmap.PixelFormat:=pf32bit;Bitmap.SetSize(State.Width,State.Height);
          for var Row:=0 to Integer(State.Height)-1 do
            Move(Pixels[Row*Integer(State.Width)*4],Bitmap.ScanLine[Row]^,State.Width*4);
          FDecodedFrameImage.Picture.Assign(Bitmap);
        finally Bitmap.Free;end;
        FDecodedFramePanel.Visible:=True;FDecodedFramePanel.BringToFront;FDecodedFrameImage.Visible:=True;
        if FDecodedFrameHiddenVideo=nil then
        begin
          // LibVLC owns a native child window that paints over VCL siblings; hide it while the decoded frame is shown.
          var Child:=GetWindow(pnlVideo.Handle,GW_CHILD);
          while Child<>0 do
          begin
            if (Child<>FDecodedFramePanel.Handle) and IsWindowVisible(Child) then
            begin SetLength(FDecodedFrameHiddenVideo,Length(FDecodedFrameHiddenVideo)+1);FDecodedFrameHiddenVideo[High(FDecodedFrameHiddenVideo)]:=Child;ShowWindow(Child,SW_HIDE);end;
            Child:=GetWindow(Child,GW_HWNDNEXT);
          end;
        end;
        FDecodedFrameUS:=State.TimestampUS;
        UpdatePlaybackTimeDisplay(State.TimestampUS div 1000,libvlc_media_player_get_length(FMediaPlayer));
      end
      else if not State.Cancelled and (State.ErrorCode<>'') then ShowOSD('Frame stepping: '+State.ErrorCode);
      FReverseFrameJob:=nil;
    end;
  end;
  PollSystemMediaControls;
end;

procedure TFrmMain.PollSystemMediaControls;
begin
  if FSystemMedia=nil then Exit;
  var Command:TSystemMediaCommand;
  for var I:=0 to 7 do
  begin
    if not FSystemMedia.Poll(Command) then Break;
    var Playing:=(FMediaPlayer<>nil) and (libvlc_media_player_get_state(FMediaPlayer)=libvlc_Playing);
    if FPCMContinuity<>nil then Playing:=not FPCMContinuity.Snapshot.Paused;
    case Command.Command of
      1: if not Playing then mnuPlayPauseClick(nil);
      2: if Playing then mnuPlayPauseClick(nil);
      3: mnuStopClick(nil);
      4: mnuNextClick(nil);
      5: mnuPreviousClick(nil);
      6: SeekTo(Command.PositionMS);
    end;
    if FClosing then Exit;
  end;
  if GetTickCount64<FSystemMediaAt then Exit;
  FSystemMediaAt:=GetTickCount64+500;
  var Update:=Default(TSystemMediaUpdate);
  Update.CanNext:=FPlaylistPaths.Count>1;Update.CanPrevious:=Update.CanNext;
  if FPCMContinuity<>nil then
  begin
    var PCM:=FPCMContinuity.Snapshot;
    Update.Title:=ChangeFileExt(ExtractFileName(PCM.Source),'');
    Update.PositionMS:=PCM.PositionMS;Update.DurationMS:=PCM.DurationMS;
    if PCM.Paused then Update.State:=2 else Update.State:=1;
    Update.CanSeek:=PCM.DurationMS>0;
  end
  else if (FMediaPlayer<>nil) and (FCurrentMedia<>nil) then
  begin
    Update.Title:=LibVLCNetworkSafeTitle(LibVLCMetadataText(FCurrentMedia,Ord(libvlc_meta_Title)),FCurrentFile);
    if FPlatformMedia.Title<>'' then Update.Title:=FPlatformMedia.Title;
    Update.Artist:=LibVLCMetadataText(FCurrentMedia,Ord(libvlc_meta_Artist));
    Update.Album:=LibVLCMetadataText(FCurrentMedia,Ord(libvlc_meta_Album));
    if Update.Title='' then Update.Title:=FPlatformMedia.Title;
    if Update.Title='' then
      if FCurrentFile.Contains('://') then Update.Title:='Network media'
      else Update.Title:=ChangeFileExt(ExtractFileName(FCurrentFile),'');
    var Art:=LibVLCMetadataText(FCurrentMedia,Ord(libvlc_meta_ArtworkURL));
    if StartsText('file:///',Art) then Art:=TNetEncoding.URL.Decode(Copy(Art,9,MaxInt)).Replace('/',PathDelim);
    if not Art.Contains('://') and not MediaPathNeedsBackgroundIO(Art) then Update.ArtworkPath:=Art;
    Update.PositionMS:=Max(Int64(0),libvlc_media_player_get_time(FMediaPlayer));
    Update.DurationMS:=Max(Int64(0),libvlc_media_player_get_length(FMediaPlayer));
    if FDecodedFrameUS>=0 then Update.PositionMS:=FDecodedFrameUS div 1000;
    case libvlc_media_player_get_state(FMediaPlayer) of
      libvlc_Playing:Update.State:=1;libvlc_Paused:Update.State:=2;
      libvlc_Opening,libvlc_Buffering:Update.State:=3;
    end;
    Update.CanSeek:=(Update.DurationMS>0) and (libvlc_media_player_is_seekable(FMediaPlayer)<>0);
  end;
  FSystemMedia.Update(Update);
end;

procedure TFrmMain.ShowSystemMediaStatus;
begin
  if FSystemMedia=nil then begin ShowOSD('System media integration is disabled for this session.');Exit;end;
  var Status:=FSystemMedia.Status;
  if Status.Available and (Status.ErrorCode='') then ShowOSD('Windows media controls, metadata, artwork and timeline are connected.')
  else if Status.Available then ShowOSD('Windows media controls are connected; the latest update reported: '+Status.ErrorCode)
  else ShowOSD('Windows media controls are unavailable on this system: '+Status.ErrorCode+'. Standard media keys remain available.');
end;

procedure TFrmMain.OpenIsolatedPlayback;
begin
  if PlayerSafeMode or (FCurrentFile='') or FCurrentFile.Contains('://') then
  begin ShowOSD('Open a local media file for the isolated decoder profile.');Exit;end;
  if (FIsolatedPlayer<>nil) and not FIsolatedPlayer.IsIdle then
  begin FIsolatedPlayer.Show;FIsolatedPlayer.BringToFront;Exit;end;
  if FPCMContinuity<>nil then
  begin
    if DeferUntilPCMStops(procedure begin OpenIsolatedPlayback;end) then Exit;
  end;
  var Directory:=ExtractFileDir(LibVLCLoadedPath);
  if (Directory='') or not TDirectory.Exists(TPath.Combine(Directory,'plugins')) then
  begin
    ShowOSD('Install and select a complete matching LibVLC runtime in Optional component versions, then restart before isolated playback.');
    Exit;
  end;
  var Source:=FCurrentFile;
  mnuStopClick(nil);
  FreeAndNil(FIsolatedPlayer);
  FIsolatedPlayer:=TFrmIsolatedPlayer.CreateForSource(Self,Directory,Source);
  FIsolatedPlayer.Show;
end;
