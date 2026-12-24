{ Shared hover controller. This file performs no network/file reads or decoding. }

function TFrmMain.CurrentSeekPreviewIdentity: string;
var Identity: string;
begin
  Result := '';
  if FCurrentFile = '' then Exit;
  Identity := FCurrentFile;
  if FPlatformMedia.StableID <> '' then Identity := 'platform:' + FPlatformMedia.StableID
  else if FActiveIPTVPolicy.Scope <> '' then
  begin
    Identity := FActiveIPTVPolicy.Scope + #0 + FActiveIPTVPolicyKey + #0 + FIPTVResumeKey;
    if (FActiveIPTVPolicyKey = '') and (FIPTVResumeKey = '') then Identity := Identity + #0 + FCurrentFile;
  end
  else if not FCurrentFile.Contains('://') then Identity := LowerCase(FCurrentFile);
  if (FTimeShiftSession <> nil) and (FPlaybackSession <> nil) then
    Identity := Identity + #0 + 'timeshift:' + UIntToStr(FPlaybackSession.Ticket);
  Result := THashSHA2.GetHashString(FIPTVUserProfile + #0 + Identity);
end;

function TFrmMain.BuildSeekPreviewRequest(TargetMS, DurationMS: Int64): TSeekPreviewRequest;
var Stored: TStringList; Track: TSeekPreviewTrack; MediaURL, Extension: string;
  NativeTracks, NativeTrack: PPlibvlc_media_track_t; NativeCount: Cardinal;
begin
  Result := Default(TSeekPreviewRequest);
  Result.SourceID := CurrentSeekPreviewIdentity;
  Result.MediaPath := FCurrentFile;
  Result.TargetMS := TargetMS;
  Result.DurationMS := DurationMS;
  Result.AudioOnly := FIsAudioOnly or (FPCMContinuity <> nil);
  Result.LowResource := ReadPlaybackDeviceProfile.ConstrainedResources;
  Result.PlaybackBusy := FVideoRecording or FAudioRecording or FVideoExporting or
    (FActiveRendererIndex >= 0) or PlayerSafeMode;
  // A local file's own preview decoder never touches the network or the main
  // player's input: opening/buffering of the main player does not block it.
  if FCurrentFile.Contains('://') or (FTimeShiftSession <> nil) or (FPlatformMedia.StableID <> '') then
    Result.PlaybackBusy := Result.PlaybackBusy or
      (libvlc_media_player_get_state(FMediaPlayer) in [libvlc_Opening, libvlc_Buffering]);
  var Info := CurrentVideoInfo;
  Result.SourceWidth := Info.Width; Result.SourceHeight := Info.Height;
  Result.SourceOrientation := -1; // Unknown metadata cannot certify fallback geometry.
  // Copy already parsed in-memory metadata only. No parse/wait/network call
  // is made by hover; this keeps anamorphic media's preview aspect correct.
  if (FCurrentMedia <> nil) and Assigned(libvlc_media_tracks_get) and
    Assigned(libvlc_media_tracks_release) then
  begin
    NativeTracks := nil;
    NativeCount := libvlc_media_tracks_get(FCurrentMedia, @NativeTracks);
    try
      var SelectedTrack := -1;
      if Assigned(libvlc_video_get_track) then SelectedTrack := libvlc_video_get_track(FMediaPlayer);
      NativeTrack := NativeTracks;
      if NativeTrack <> nil then
        for var I := 1 to Min(NativeCount, Cardinal(64)) do
        begin
          if (NativeTrack^ <> nil) and (NativeTrack^^.i_type = libvlc_track_video) and
            ((SelectedTrack < 0) or (NativeTrack^^.i_id = SelectedTrack)) and
            (NativeTrack^^.u_track <> nil) then
          begin
            var Video := Plibvlc_video_track_t(NativeTrack^^.u_track);
            if (Video^.i_width > 0) and (Video^.i_height > 0) and
              (Video^.i_orientation >= 0) and (Video^.i_orientation <= 7) then
            begin
              Result.SourceWidth := Video^.i_width;
              Result.SourceHeight := Video^.i_height;
              Result.SourceOrientation := Video^.i_orientation;
            end;
            if (Video^.i_sar_num > 0) and (Video^.i_sar_num <= 65536) and
              (Video^.i_sar_den > 0) and (Video^.i_sar_den <= 65536) then
            begin
              Result.SourceSARNum := Video^.i_sar_num;
              Result.SourceSARDen := Video^.i_sar_den;
            end;
            Break;
          end;
          Inc(NativeTrack);
        end;
    finally
      if NativeTracks <> nil then libvlc_media_tracks_release(NativeTracks, NativeCount);
    end;
  end;
  Result.CanSeek := (FMediaPlayer <> nil) and Assigned(libvlc_media_player_is_seekable) and
    (libvlc_media_player_is_seekable(FMediaPlayer) <> 0);
  // A stopped local file is not "seekable" to libvlc, but its frames are.
  if StoppedLocalLength > 0 then Result.CanSeek := True;
  Result.IsLive := DurationMS <= 0;
  if FCurrentFile.Contains('://') then Result.Kind := pskRemote
  else Result.Kind := pskLocal;
  if (FPlaylistOptions <> nil) and FPlaylistOptions.TryGetValue(FCurrentFile, Stored) then
    for var Option in Stored do
    begin
      if StartsText(':http-user-agent=', Option) then Result.UserAgent := Copy(Option, 18, MaxInt)
      else if StartsText(':http-referrer=', Option) then Result.Referrer := Copy(Option, 16, MaxInt);
    end;
  if FPlatformMedia.StableID <> '' then
  begin
    Result.Kind := pskPlatform;
    Result.MediaPath := FPlatformMedia.URL;
    Result.UserAgent := FPlatformMedia.UserAgent;
    Result.Referrer := FPlatformMedia.Referrer;
    Result.IsLive := FPlatformMedia.IsLive;
    Result.CanSeek := Result.CanSeek and FPlatformMedia.IsSeekable;
    Result.AudioOnly := Result.AudioOnly or FPlatformMedia.AudioOnly;
    Result.Tracks := FPlatformMedia.Previews;
  end;
  Result.HeaderOrigin := Result.MediaPath;
  if (FManualSeekTrackSource = Result.SourceID) and (FManualSeekTrack.ManifestURL <> '') then
    Result.Tracks := [FManualSeekTrack] + Result.Tracks;
  if Length(Result.Tracks) > SeekPreviewMaximumTracks then SetLength(Result.Tracks, SeekPreviewMaximumTracks);
  if FTimeShiftSession <> nil then
  begin
    var Session := FTimeShiftSession;
    var Window := Session.Snapshot;
    Result.Kind := pskTimeShift;
    Result.MediaPath := '';
    Result.Tracks := nil;
    Result.IsLive := False;
    Result.CanSeek := Window.CanSeek;
    Result.TargetMS := Window.WindowStartMS + EnsureRange(TargetMS, Int64(0), Max(Int64(0), Window.WindowMilliseconds - 1));
    Result.DurationMS := Window.WindowEndMS;
    Result.MaterializeInput := function(AbsoluteMS: Int64; const Cancel: TFunc<Boolean>): ISeekPreviewInput
      begin Result := Session.CreatePreviewInput(AbsoluteMS, Cancel); end;
    Exit;
  end;
  if ValidSeekPreviewURL(Result.MediaPath) then
  begin
    MediaURL := Result.MediaPath;
    try Extension := LowerCase(ExtractFileExt(TURI.Create(MediaURL).Path));
    except Extension := ''; end;
    if ((Extension = '.m3u8') or (Extension = '.mpd') or
      ((FPlatformMedia.StableID <> '') and StartsText('m3u8', FPlatformMedia.Protocol))) and
      (Length(Result.Tracks) < SeekPreviewMaximumTracks) then
    begin
      Track := Default(TSeekPreviewTrack);
      Track.ID := 'source-manifest'; Track.ManifestURL := MediaURL;
      Track.HeaderOrigin := Result.HeaderOrigin;
      Track.UserAgent := Result.UserAgent; Track.Referrer := Result.Referrer;
      if Extension = '.mpd' then Track.Kind := ptkDASH else Track.Kind := ptkHLS;
      Result.Tracks := Result.Tracks + [Track];
    end;
    Result.NetworkDecodeAllowed := Result.CanSeek and not Result.IsLive and not Result.AudioOnly and
      not PlayerSafeMode and (Extension <> '.m3u8') and (Extension <> '.mpd') and
      not StartsText('m3u8', FPlatformMedia.Protocol);
    if Result.NetworkDecodeAllowed then
    begin
      Result.Film := (Result.Kind = pskRemote) and (FIPTVResumeKey <> '') and (FPlatformBridgeVideo <> nil);
      var Film := Result.Film;
      if Film then
      begin
        var Watched := FPlatformBridgeVideo;
        if (Result.UserAgent = '') and (FSettings.UserAgent <> '') then Result.UserAgent := FSettings.UserAgent;
        Result.Drops := function: Integer begin Result := Watched.Drops; end;
      end;
      var Scope := FActiveIPTVPolicy.Scope;
      var Category := FActiveIPTVPolicy.Category;
      var Owner := 'seek-preview:' + Result.SourceID;
      var Alive: TFunc<Boolean> := FPremiumAlive;
      Result.AcquireNetworkLease := function: IInterface
        begin
          Result := nil;
          if not Assigned(Alive) or not Alive() then Exit;
          if Scope = '' then begin Result := TInterfacedObject.Create; Exit; end;
          var Policy := TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'), Scope);
          try if not Policy.MayAccess(Category) then Exit; finally Policy.Free; end;
          if not Alive() then Exit;
          Result := TryAcquireIPTVConnection(Scope, Owner);
          // Nobody said how many connections this server gives: one more is
          // tried for a picture, and left alone when the server minds.
          if (Result = nil) and Film then
          begin
            var Known := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern_IPTV.ini');
            try if not Known.ValueExists('CoreConnections', Scope) then Result := TInterfacedObject.Create;
            finally Known.Free; end;
          end;
          {$IFDEF QA_HOOK}
          try TFile.AppendAllText(ExtractFilePath(ParamStr(0)) + 'qa_lease.txt',
            Format('lease=%s scope#=%d limit=%d inuse=%d'#13#10, [BoolToStr(Result <> nil, True), Scope.GetHashCode,
              IPTVConnectionLimit(Scope), IPTVConnectionsInUse(Scope)]) + QAIPTVLimitState(Scope) + #13#10);
          except end;
          {$ENDIF}
        end;
    end;
  end;
end;

procedure TFrmMain.ArrangeSeekPreview;
var CardW, CardH: Integer;
begin
  if not FSeekHoverActive or FClosing or (FPreviewWindow = nil) or
    (cardSeekPreview = nil) or not IsWindowVisible(Handle) or IsIconic(Handle) then Exit;
  if (FPlaybackSession = nil) or (FSeekHoverTicket <> FPlaybackSession.Ticket) then
  begin OnSeekBarLeave(nil); Exit; end;
  // Sizes are DPI-scaled and the clock is vertically centred in its band
  // (unscaled 22px rows put the scaled 11pt text low in the bubble).
  var DPI := CurrentPPI;
  lblSeekPreviewTime.AutoSize := False;
  lblSeekPreviewTime.Layout := tlCenter;
  // Owner's original player: a local video shows the full card at once (the
  // last picture of this file stays between hovers); other sources grow to
  // the card when their first picture arrives.
  if FSeekPictureCapable and FSeekLocalVideo and (FSeekRevealDue <> 0) and
     not cardSeekPreview.Visible then
  begin
    var Exact := (FSeekDecoder <> nil) and FSeekDecoder.HasFrame and
      (Abs(FSeekDecoder.ImagePositionMS - FSeekHoverTarget) <= 1500);
    var HasPicture := (FSeekDecoder <> nil) and FSeekDecoder.HasFrame;
    // A sweeping pointer leaves every exact position before its picture is
    // ready; the picture it just passed opens the card, the next one follows.
    if not Exact and HasPicture and (GetTickCount64 - FSeekHoverMoved < 250) then
      Exact := Abs(FSeekDecoder.ImagePositionMS - FSeekHoverTarget) <=
        libvlc_media_player_get_length(FMediaPlayer) div 25;
    // Never show an empty picture card: wait for the exact frame, accept any
    // frame of this file after the short grace, and only after a long silence
    // (decoder unable to open the file) fall back to the time bubble alone.
    if not Exact and ((GetTickCount64 < FSeekRevealDue) or
       (not HasPicture and (GetTickCount64 < FSeekRevealDue + 4000))) then
    begin
      if FSeekRevealTimer = nil then
      begin
        FSeekRevealTimer := TTimer.Create(Self);
        FSeekRevealTimer.OnTimer := SeekRevealTick;
      end;
      FSeekRevealTimer.Interval := 15;
      if GetTickCount64 < FSeekRevealDue then
        FSeekRevealTimer.Interval := Max(Int64(15), Int64(FSeekRevealDue - GetTickCount64));
      FSeekRevealTimer.Enabled := True;
      Exit;
    end;
  end;
  FSeekRevealDue := 0;
  if FSeekRevealTimer <> nil then FSeekRevealTimer.Enabled := False;
  // Pictures of a server come later than the pointer: the card opens with the
  // picture of this place, and from there follows the pointer.
  if not FSeekPictureOpen and (FSeekDecoder <> nil) and FSeekDecoder.HasFrame then
    FSeekPictureOpen := FSeekLocalVideo or (Abs(FSeekDecoder.ImagePositionMS - FSeekHoverTarget) <= 20000);
  if FSeekPictureCapable and FSeekPictureOpen and (FSeekDecoder <> nil) and FSeekDecoder.HasFrame then
  begin
    CardW := MulDiv(192, DPI, 96); CardH := MulDiv(148, DPI, 96);
    imgSeekPreview.SetBounds(MulDiv(8, DPI, 96), MulDiv(8, DPI, 96), MulDiv(176, DPI, 96), MulDiv(99, DPI, 96));
    lblSeekPreviewTime.SetBounds(0, MulDiv(107, DPI, 96), CardW, CardH - MulDiv(107, DPI, 96));
    imgSeekPreview.Visible := True;
  end
  else
  begin
    CardW := MulDiv(92, DPI, 96); CardH := MulDiv(32, DPI, 96);
    imgSeekPreview.Visible := False;
    lblSeekPreviewTime.SetBounds(0, 0, CardW, CardH);
  end;
  var Origin := ClientToScreen(Point(0, 0));
  var Available := Rect(Origin.X + 10, Origin.Y + 10,
    Origin.X + ClientWidth - 10, Origin.Y + ClientHeight - 10);
  if (Available.Width < CardW) or (Available.Height < CardH) then
  begin OnSeekBarLeave(nil); Exit; end;
  var Left := EnsureRange(FSeekHoverPoint.X - CardW div 2, Available.Left, Available.Right - CardW);
  var DockTop := cardBottomDock.ClientToScreen(Point(0, 0)).Y;
  var Top := EnsureRange(DockTop - CardH - 12, Available.Top, Available.Bottom - CardH);
  cardSeekPreview.Visible := True;
  var Bounds := Rect(Left, Top, Left + CardW, Top + CardH);
  if FPreviewWindow.Visible then FPreviewWindow.Arrange(Bounds)
  else FPreviewWindow.Present(Bounds);
end;

procedure TFrmMain.SeekPreviewChanged(Sender: TObject);
begin
  if FSeekHoverActive and not FClosing then ArrangeSeekPreview;
end;

procedure TFrmMain.OnSeekBarHover(Sender: TObject; Pos: Single; ScreenPt: TPoint);
var TotalMS, TargetMS: Int64;
begin
  if FClosing or FCloseAfterPremiumJobs or not FPlaybackStartupReady or
    not IsWindowVisible(Handle) or IsIconic(Handle) or
    (cardSeekPreview = nil) or (FMediaPlayer = nil) or (FPlaybackSession = nil) or
    (FCurrentMedia = nil) then Exit;
  // Nothing is playing after Stop (owner: a preview there makes no sense);
  // a click on the bar still restarts the file at that point.
  if (StoppedLocalLength > 0) or
     (FPlaybackSession.Phase in [ppIdle, ppStopping, ppResolving, ppFailed, ppEnded]) then
  begin OnSeekBarLeave(nil); Exit; end;
  if IsNan(Pos) or IsInfinite(Pos) then Exit;
  Pos := EnsureRange(Pos, Single(0), Single(1));
  TotalMS := libvlc_media_player_get_length(FMediaPlayer);
  if FPCMContinuity <> nil then TotalMS := FPCMContinuity.Snapshot.DurationMS;
  if FTimeShiftSession <> nil then TotalMS := FTimeShiftSession.Snapshot.WindowMilliseconds;
  if TotalMS <= 0 then begin OnSeekBarLeave(nil); Exit; end;
  TargetMS := EnsureRange(Round(Pos * TotalMS), Int64(0), Max(Int64(0), TotalMS - 1));
  FSeekHoverPoint := ScreenPt;
  if Abs(FSeekHoverTarget - TargetMS) > 1500 then FSeekHoverMoved := GetTickCount64;
  FSeekHoverTarget := TargetMS;
  // A fresh hover waits briefly for the exact picture instead of showing an
  // empty card or another position first; moving along a shown card keeps
  // updating it like the original player.
  if not FSeekHoverActive or not cardSeekPreview.Visible then
    // Owner: never open the card with another position's picture first. The
    // exact frame normally arrives in ~50 ms (warm decoder); 1.5 s only bounds
    // a failing decoder.
    if FSeekRevealDue = 0 then FSeekRevealDue := GetTickCount64 + 1500;
  FSeekHoverTicket := FPlaybackSession.Ticket;
  FSeekHoverActive := True;
  if FTimeShiftSession <> nil then lblSeekPreviewTime.Caption := '-' + FormatTime(TotalMS - TargetMS)
  else lblSeekPreviewTime.Caption := FormatTime(TargetMS);
  FSeekPictureCapable := not PlayerSafeMode and not FIsAudioOnly and (FPCMContinuity = nil);
  FSeekLocalVideo := FSeekPictureCapable and (FTimeShiftSession = nil) and
    (FCurrentFile <> '') and not FCurrentFile.Contains('://') and FileExists(FCurrentFile);
  if FSeekPictureCapable then
  begin
    if FSeekDecoder = nil then
    begin
      FSeekDecoder := TSeekPreview.Create(imgSeekPreview);
      FSeekDecoder.OnChanged := SeekPreviewChanged;
    end;
    FSeekDecoder.RequestSource(BuildSeekPreviewRequest(TargetMS, TotalMS));
  end
  else if FSeekDecoder <> nil then FSeekDecoder.Suspend;
  ArrangeSeekPreview;
end;

procedure TFrmMain.SeekRevealTick(Sender: TObject);
begin
  FSeekRevealTimer.Enabled := False;
  if FSeekHoverActive and not FClosing then ArrangeSeekPreview;
end;

procedure TFrmMain.OnSeekBarLeave(Sender: TObject);
begin
  FSeekHoverActive := False;
  FSeekPictureOpen := False;
  FSeekRevealDue := 0;
  if FSeekRevealTimer <> nil then FSeekRevealTimer.Enabled := False;
  if Assigned(cardSeekPreview) then cardSeekPreview.Visible := False;
  if Assigned(FPreviewWindow) then FPreviewWindow.Dismiss;
  // A plain pointer leave keeps the last frame of this source for an instant
  // re-hover; a source/session change (Sender = nil paths) drops it.
  if Assigned(FSeekDecoder) then
    if Sender <> nil then FSeekDecoder.Park else FSeekDecoder.Suspend;
end;

procedure TFrmMain.ConfigureSeekPreview;
begin
  if FClosing or (FCurrentFile = '') then
  begin ShowOSD('Open a video before attaching seek-preview images.'); Exit; end;
  var Choices: TArray<string> := ['Attach a local thumbnail VTT / HLS / DASH file...',
    'Attach a thumbnail VTT / HLS / DASH URL...', 'Use automatic previews for this source',
    'Seek preview status'];
  var Alive: TFunc<Boolean> := FPremiumAlive;
  var SourceID := CurrentSeekPreviewIdentity;
  var Choice := PlayerChooseSubtitle(Choices, 'Seek preview images');
  if not Assigned(Alive) or not Alive() then Exit;
  if FClosing or (Choice < 0) or (CurrentSeekPreviewIdentity <> SourceID) then Exit;
  if Choice = 3 then begin PlayerMessage(SeekPreviewStatus.Replace(';', sLineBreak)); Exit; end;
  if Choice = 2 then
  begin
    FManualSeekTrack := Default(TSeekPreviewTrack); FManualSeekTrackSource := '';
    OnSeekBarLeave(nil); ShowOSD('Automatic seek previews restored.'); Exit;
  end;
  var Address := '';
  if Choice = 0 then
  begin
    var Dialog := TOpenDialog.Create(nil);
    try
      Dialog.Title := Translate('Timed thumbnail track for the current video');
      Dialog.Filter := LocalizeFilter('Timed thumbnail tracks|*.vtt;*.m3u8;*.mpd');
      Dialog.Options := [ofFileMustExist, ofPathMustExist, ofNoChangeDir, ofEnableSizing];
      if not Dialog.Execute then Exit;
      Address := Dialog.FileName;
    finally Dialog.Free; end;
  end
  else if not PlayerInput('Seek preview images', 'Thumbnail VTT / HLS / DASH URL:', Address, True) then Exit;
  if not Alive() then Exit;
  if FClosing or (CurrentSeekPreviewIdentity <> SourceID) then Exit;
  Address := Trim(Address);
  var Extension := LowerCase(ExtractFileExt(Address));
  if Choice = 1 then
  begin
    if not ValidSeekPreviewURL(Address) then
    begin ShowOSD('Use a valid HTTP or HTTPS thumbnail manifest URL.'); Exit; end;
    try Extension := LowerCase(ExtractFileExt(TURI.Create(Address).Path));
    except Extension := ''; end;
  end;
  var Track := Default(TSeekPreviewTrack);
  Track.Kind := ptkWebVTT;
  if Extension = '.m3u8' then Track.Kind := ptkHLS
  else if Extension = '.mpd' then Track.Kind := ptkDASH
  else if Extension <> '.vtt' then
  begin ShowOSD('Choose a timed .vtt, .m3u8 or .mpd thumbnail track.'); Exit; end;
  Track.ID := 'attached-track'; Track.ManifestURL := Address;
  // An explicitly attached external manifest receives no playback credentials.
  Track.HeaderOrigin := Address;
  FManualSeekTrack := Track; FManualSeekTrackSource := SourceID;
  OnSeekBarLeave(nil);
  ShowOSD('Thumbnail track attached for this source. Hover the seek bar to load it.');
end;
