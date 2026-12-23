{ Audio extras: notification-area mini controller, synced lyrics (.lrc), track tag editor.
  Included by MainForm.pas (implementation). Settings: [Interface] MiniPlayerMode (0 off, 1 bar, 2 taskbar),
  TrayMinimize (0/1), [Audio] ShowLyrics (default 1). }

const
  TagLabels: array[0..5] of string = ('Title', 'Artist', 'Album', 'Genre', 'Year', 'Track');
  TagMetaIds: array[0..5] of Integer = (0, 1, 4, 2, 8, 5);

procedure TFrmMain.InstallAudioExtras;
begin
  if Assigned(mnuView) then
  begin
    var Sep := TMenuItem.Create(Self); Sep.Caption := '-';
    mnuView.Add(Sep);
    FTrayItem := NewFeatureItem(Self, 'Mini Player', 0, nil);
    mnuView.Add(FTrayItem);
    var Captions: array[0..2] of string;
    Captions[0] := 'Off';
    Captions[1] := 'Bar Above the Taskbar';
    Captions[2] := 'Inside the Taskbar (Windows 10/11)';
    SetLength(FMiniModeItems, 3);
    for var M in [2, 1, 0] do
    begin
      var Mi := NewFeatureItem(Self, Captions[M], 0, FeatureMiniModeClick);
      Mi.Tag := M;
      Mi.RadioItem := True;
      Mi.GroupIndex := 77;
      if (M = 2) and not TaskbarWidgetSupported then Mi.Enabled := False;
      FMiniModeItems[M] := Mi;
      FTrayItem.Add(Mi);
    end;
    var Sep2 := TMenuItem.Create(Self); Sep2.Caption := '-';
    FTrayItem.Add(Sep2);
    FTrayMinItem := NewFeatureItem(Self, 'Minimize to the Mini Player', 0, FeatureTrayMinClick);
    FTrayItem.Add(FTrayMinItem);
    var Sep3 := TMenuItem.Create(Self); Sep3.Caption := '-';
    FTrayItem.Add(Sep3);
    FBarsLightItem := NewFeatureItem(Self, 'Level Bars: Light (simulated motion, almost no CPU)', 0, FeatureBarsModeClick);
    FBarsLightItem.Tag := 0; FBarsLightItem.RadioItem := True; FBarsLightItem.GroupIndex := 78;
    FTrayItem.Add(FBarsLightItem);
    FBarsRealItem := NewFeatureItem(Self, 'Level Bars: Realistic (follows the sound, uses a little more CPU)', 0, FeatureBarsModeClick);
    FBarsRealItem.Tag := 1; FBarsRealItem.RadioItem := True; FBarsRealItem.GroupIndex := 78;
    FTrayItem.Add(FBarsRealItem);
  end;
  if Assigned(mnuView) then
  begin
    var Screens := NewFeatureItem(Self, 'Audio Screen', 0, nil);
    mnuView.Add(Screens);
    FAudioScreen := EnsureRange(FeatureReadInt('AudioScreen', 0), 0, Ord(High(TAudioScreen)));
    for var I := 0 to Ord(High(TAudioScreen)) do
    begin
      var Item := NewFeatureItem(Self, AudioScreenNames[TAudioScreen(I)], 0, FeatureAudioScreenClick);
      Item.Tag := I; Item.RadioItem := True; Item.GroupIndex := 79;
      Item.Checked := I = FAudioScreen;
      Screens.Add(Item);
    end;
  end;
  InstallDockThemes;
  if Assigned(mnuAudio) then
  begin
    var Sep := TMenuItem.Create(Self); Sep.Caption := '-';
    mnuAudio.Add(Sep);
    var Sub := NewFeatureItem(Self, 'Lyrics', 0, nil);
    FLyricsItem := NewFeatureItem(Self, 'Show Synced Lyrics (.lrc)', 0, FeatureLyricsToggleClick);
    Sub.Add(FLyricsItem);
    Sub.Add(NewFeatureItem(Self, 'Load Lyrics File...', 0, FeatureLyricsLoadClick));
    mnuAudio.Add(Sub);
    mnuAudio.Add(NewFeatureItem(Self, 'Edit Track Info...', 0, FeatureEditTagsClick));
  end;
  // Default: inside the taskbar on Windows 10/11, the bar above the taskbar elsewhere.
  var DefMode := 1; if TaskbarWidgetSupported then DefMode := 2;
  FMiniMode := EnsureRange(FeatureReadInt('MiniPlayerMode', DefMode), 0, 2);
  if (FMiniMode = 2) and not TaskbarWidgetSupported then FMiniMode := 1;
  FTrayWanted := FMiniMode <> 0;
  FMiniBarsReal := FeatureReadInt('MiniPlayerRealBars', 0) = 1;
  FTrayMinimize := FeatureReadInt('TrayMinimize', 0) = 1;
  var Store := FeatureStore;
  try FLyricsWanted := Store.ReadInteger('Audio', 'ShowLyrics', 1) = 1;
  finally Store.Free; end;
  FLyricIndex := -2;
  if FTrayWanted then StartTrayController;
  UpdateAudioExtrasChecks;
  InstallListenBrainz;
end;

procedure TFrmMain.UpdateAudioExtrasChecks;
begin
  for var I := 0 to High(FMiniModeItems) do
    if Assigned(FMiniModeItems[I]) then FMiniModeItems[I].Checked := I = FMiniMode;
  if Assigned(FTrayMinItem) then
  begin
    FTrayMinItem.Checked := FTrayMinimize;
    FTrayMinItem.Enabled := FTrayWanted;
  end;
  if Assigned(FLyricsItem) then FLyricsItem.Checked := FLyricsWanted;
  if Assigned(FBarsLightItem) then
  begin
    FBarsLightItem.Checked := not FMiniBarsReal; FBarsRealItem.Checked := FMiniBarsReal;
    FBarsLightItem.Enabled := FMiniMode = 2; FBarsRealItem.Enabled := FMiniMode = 2;
  end;
end;

{ ---------- tray mini controller ---------- }

procedure TFrmMain.RestoreFromMiniController;
begin
  if WindowState = wsMinimized then WindowState := wsNormal;
  Show;
  if IsIconic(Handle) then ShowWindow(Handle, SW_RESTORE);
  BringToFront;
  SetForegroundWindow(Handle);
end;

procedure TFrmMain.StartTrayController;
var Callbacks: TTrayCallbacks;
begin
  if FTrayCtl <> nil then Exit;
  var Alive: TFunc<Boolean> := FPremiumAlive;
  Callbacks.PlayPause := procedure begin if Alive() and not FClosing then mnuPlayPauseClick(nil); end;
  Callbacks.Next := procedure begin if Alive() and not FClosing then mnuNextClick(nil); end;
  Callbacks.Previous := procedure begin if Alive() and not FClosing then mnuPreviousClick(nil); end;
  Callbacks.Restore := procedure begin if Alive() and not FClosing then RestoreFromMiniController; end;
  Callbacks.ToggleMute := procedure begin if Alive() and not FClosing then OnModernMuteClick(nil); end;
  if FMiniBarsReal then
  Callbacks.Level := function: Single
    begin
      Result := 0;
      if not Alive() or FClosing or (FMediaPlayer = nil) then Exit;
      if FAudioMeter = nil then FAudioMeter := TProcessAudioMeter.Create;
      Result := FAudioMeter.Sample; // this process' output peak, after the equalizer
    end;
  Callbacks.Seek := procedure(Ms: Int64) begin if Alive() and not FClosing then SeekTo(Ms); end;
  Callbacks.SetVolume := procedure(V: Integer)
    begin
      if not Alive() or FClosing then Exit;
      var Cur := 100;
      if Assigned(modernVolumeSlider) then Cur := modernVolumeSlider.Volume;
      if V <> Cur then AdjustVolume(V - Cur);
    end;
  Callbacks.Menu := procedure(P: TPoint)
    begin
      if not Alive() or FClosing then Exit;
      if FTrayCtlMenu = nil then
      begin
        FTrayCtlMenu := TPopupMenu.Create(Self);
        var Add := procedure(const Caption: string; Handler: TNotifyEvent)
          begin
            var Mi := TMenuItem.Create(FTrayCtlMenu);
            Mi.Caption := Translate(Caption);
            Mi.OnClick := Handler;
            FTrayCtlMenu.Items.Add(Mi);
          end;
        Add('Open player', TrayOpenPlayerClick);
        Add('Play/Pause', mnuPlayPauseClick);
        Add('Previous', mnuPreviousClick);
        Add('Next', mnuNextClick);
        Add('Stop', mnuStopClick);
        Add('-', nil);
        Add('Shuffle Playlist', btnShuffleClick);
        Add('Repeat', OnModernRepeatClick);
        FTrayRepeatItem := FTrayCtlMenu.Items[FTrayCtlMenu.Items.Count - 1];
        Add('-', nil);
        Add('Exit', mnuExitClick);
      end;
      case FLoopMode of
        lmLoopAll: FTrayRepeatItem.Caption := Translate('Repeat: All');
        lmLoopOne: FTrayRepeatItem.Caption := Translate('Repeat: Current Track');
      else FTrayRepeatItem.Caption := Translate('Repeat: Off');
      end;
      FTrayRepeatItem.Checked := FLoopMode <> lmOff;
      ShowPlayerMenu(Self, FTrayCtlMenu.Items, P);
    end;
  FTrayCtl := TTrayController.Create(Callbacks, FMiniMode);
end;

procedure TFrmMain.TrayOpenPlayerClick(Sender: TObject);
begin
  RestoreFromMiniController;
end;

procedure TFrmMain.StopTrayController;
begin
  FreeAndNil(FTrayCtl);
  // A window hidden into the controller must never stay unreachable.
  if not Visible and not FClosing then RestoreFromMiniController;
end;

// The chosen audio screen covers the classic card while music plays in the main
// window; the floating and mini players keep their own look.
procedure TFrmMain.UpdateAudioStage;
begin
  // Below this height every choice uses the classic strip: cover, names, bars.
  var Wanted := FIsAudioOnly and (FAudioScreen > 0) and not FFloatingPlayback and
    Assigned(cardAudioMode) and cardAudioMode.Visible and
    (pnlVideoContainer.ClientHeight >= MulDiv(230, CurrentPPI, 96));
  if not Wanted then
  begin
    if FAudioStage <> nil then FAudioStage.Deactivate;
    Exit;
  end;
  if FAudioStage = nil then
  begin
    FAudioStage := TAudioStage.Create(Self);
    FAudioStage.Parent := pnlVideoContainer;
    FAudioStage.Level := function: Single begin Result := FSignalLevel; end;
    FAudioStage.Lyric :=
      function: string
      begin
        Result := '';
        if (lblAudioLyric <> nil) and FLyricsWanted and (Length(FLyrics) > 0) then
          Result := lblAudioLyric.Caption;
      end;
    // Same mouse behaviour as the video surface: pause, full screen, menu, drag.
    FAudioStage.OnClick := pnlVideoClick;
    FAudioStage.OnDblClick := pnlVideoDblClick;
    FAudioStage.OnMouseDown := pnlVideoMouseDown;
    FAudioStage.OnMouseMove := pnlVideoMouseMove;
    FAudioStage.OnMouseUp := pnlVideoMouseUp;
  end;
  FAudioStage.SetBounds(0, 0, pnlVideoContainer.ClientWidth, pnlVideoContainer.ClientHeight);
  var Album := '';
  if FCurrentMedia <> nil then
    Album := LibVLCMetadataText(FCurrentMedia, Ord(libvlc_meta_Album));
  FAudioStage.SetTrack(lblAudioTitle.Caption, lblAudioArtist.Caption, Album, FCoverFile,
    PlayerUIFont, PlayerIsArabic);
  FAudioStage.Activate(TAudioScreen(FAudioScreen));
end;

procedure TFrmMain.FeatureAudioScreenClick(Sender: TObject);
begin
  FAudioScreen := (Sender as TMenuItem).Tag;
  (Sender as TMenuItem).Checked := True;
  FeatureWriteInt('AudioScreen', FAudioScreen);
  UpdateAudioStage;
end;

procedure TFrmMain.FeatureBarsModeClick(Sender: TObject);
begin
  var Real := (Sender as TMenuItem).Tag = 1;
  if Real = FMiniBarsReal then Exit;
  FMiniBarsReal := Real;
  FeatureWriteInt('MiniPlayerRealBars', Ord(Real));
  if FTrayCtl <> nil then
  begin
    FreeAndNil(FTrayCtl); // window stays as it is; only the controller is rebuilt
    StartTrayController;
  end;
  UpdateAudioExtrasChecks;
end;

procedure TFrmMain.FeatureMiniModeClick(Sender: TObject);
begin
  var M := (Sender as TMenuItem).Tag;
  if M = FMiniMode then Exit;
  FMiniMode := M;
  FeatureWriteInt('MiniPlayerMode', M);
  FTrayWanted := M <> 0;
  StopTrayController; // the two modes never run together
  if FTrayWanted then StartTrayController;
  if (M = 2) and (FTrayCtl <> nil) and not FTrayCtl.InTaskbar then
    ShowOSD('The taskbar could not host the mini player here; using the notification-area icon.');
  UpdateAudioExtrasChecks;
end;

procedure TFrmMain.FeatureTrayMinClick(Sender: TObject);
begin
  FTrayMinimize := not FTrayMinimize;
  FeatureWriteInt('TrayMinimize', Ord(FTrayMinimize));
  UpdateAudioExtrasChecks;
end;

function TFrmMain.TrayNowPlaying: TTrayNowPlaying;
begin
  Result := Default(TTrayNowPlaying);
  Result.Volume := 100;
  if Assigned(modernVolumeSlider) then Result.Volume := modernVolumeSlider.Volume; // 0..200 like the player
  Result.Muted := FMuted;
  if (FMediaPlayer = nil) or (FCurrentMedia = nil) then Exit;
  // Music always shows in the taskbar; a video only while the player is out of sight
  // (minimized / hidden to the tray), so it never duplicates what is on screen.
  Result.ShowWidget := FIsAudioOnly or not Visible or (WindowState = wsMinimized) or IsIconic(Application.Handle);
  Result.Title := LibVLCNetworkSafeTitle(LibVLCMetadataText(FCurrentMedia, Ord(libvlc_meta_Title)), FCurrentFile);
  if FPlatformMedia.Title <> '' then Result.Title := FPlatformMedia.Title;
  if Result.Title = '' then
    if FCurrentFile.Contains('://') then Result.Title := Translate('Network media')
    else Result.Title := ChangeFileExt(ExtractFileName(FCurrentFile), '');
  Result.Artist := LibVLCMetadataText(FCurrentMedia, Ord(libvlc_meta_Artist));
  var Art := LibVLCMetadataText(FCurrentMedia, Ord(libvlc_meta_ArtworkURL));
  if StartsText('file:///', Art) then Art := TNetEncoding.URL.Decode(Copy(Art, 9, MaxInt)).Replace('/', PathDelim);
  if (Art <> '') and not Art.Contains('://') and not MediaPathNeedsBackgroundIO(Art) then Result.ArtworkPath := Art;
  if (Result.ArtworkPath <> '') and not FileExists(Result.ArtworkPath) then Result.ArtworkPath := '';
  if (Result.ArtworkPath = '') and not FCurrentFile.Contains('://') and not MediaPathNeedsBackgroundIO(FCurrentFile) then
  begin
    if FTrayEmbFor <> FCurrentFile then begin FTrayEmbFor := FCurrentFile; FTrayEmbArt := ExtractEmbeddedArt(FCurrentFile); end;
    Result.ArtworkPath := FTrayEmbArt; // cover inside the file (cached)
  end;
  if (Result.ArtworkPath = '') and not FCurrentFile.Contains('://') and not MediaPathNeedsBackgroundIO(FCurrentFile) then
  begin
    // Same folder covers the audio card uses; looked up once per file.
    if FTrayArtFor <> FCurrentFile then
    begin
      FTrayArtFor := FCurrentFile;
      FTrayFolderArt := '';
      for var N in ['cover.jpg', 'folder.jpg', 'album.jpg', 'cover.png', 'front.jpg'] do
        if FileExists(ExtractFilePath(FCurrentFile) + N) then begin FTrayFolderArt := ExtractFilePath(FCurrentFile) + N; Break; end;
    end;
    Result.ArtworkPath := FTrayFolderArt;
  end;
  Result.PositionMS := Max(Int64(0), libvlc_media_player_get_time(FMediaPlayer));
  Result.DurationMS := Max(Int64(0), libvlc_media_player_get_length(FMediaPlayer));
  case libvlc_media_player_get_state(FMediaPlayer) of
    libvlc_Playing: Result.State := 1;
    libvlc_Paused: Result.State := 2;
    libvlc_Opening, libvlc_Buffering: Result.State := 3;
  end;
  Result.CanSeek := (Result.DurationMS > 0) and (libvlc_media_player_is_seekable(FMediaPlayer) <> 0);
  if FLyricsWanted and (FLyricIndex >= 0) and (FLyricIndex <= High(FLyrics)) then
    Result.Lyric := FLyrics[FLyricIndex].Text;
end;

{ ---------- lyrics ---------- }

procedure TFrmMain.LoadLyricsFrom(const FileName: string);
begin
  FLyrics := nil;
  FLyricIndex := -2;
  if FileName <> '' then
    try FLyrics := LoadLrcFile(FileName);
    except on E: Exception do ShowOSD(E.Message); end;
  ApplyLyricsLayout;
end;

procedure TFrmMain.ApplyLyricsLayout;
begin
  if not Assigned(cardAudioMode) or not Assigned(pbVisualizer) then Exit;
  var Show := FLyricsWanted and (Length(FLyrics) > 0);
  if Show and (lblAudioLyric = nil) then
  begin
    lblAudioLyric := TLabel.Create(cardAudioMode);
    lblAudioLyric.Parent := cardAudioMode;
    lblAudioLyric.AutoSize := False;
    lblAudioLyric.Alignment := taCenter;
    lblAudioLyric.Layout := tlCenter;
    lblAudioLyric.ShowAccelChar := False;
    lblAudioLyric.EllipsisPosition := epEndEllipsis;
    lblAudioLyric.Transparent := True;
    lblAudioLyric.Font.Name := 'Segoe UI';
    lblAudioLyric.Font.Size := 12;
    lblAudioLyric.Font.Style := [fsBold];
    lblAudioLyric.Font.Color := DP_COLOR_TEXT;
  end;
  if lblAudioLyric <> nil then lblAudioLyric.Caption := '';
  LayoutAudioCard;
end;

procedure TFrmMain.FeatureLyricsToggleClick(Sender: TObject);
begin
  FLyricsWanted := not FLyricsWanted;
  var Store := FeatureStore;
  try Store.WriteInteger('Audio', 'ShowLyrics', Ord(FLyricsWanted)); Store.UpdateFile;
  finally Store.Free; end;
  FLyricIndex := -2;
  ApplyLyricsLayout;
  UpdateAudioExtrasChecks;
end;

procedure TFrmMain.FeatureLyricsLoadClick(Sender: TObject);
begin
  var Dialog := TOpenDialog.Create(nil);
  try
    Dialog.Title := Translate('Load Lyrics File...');
    Dialog.Filter := LocalizeFilter('Lyrics (*.lrc)|*.lrc|All files (*.*)|*.*');
    if (FCurrentFile <> '') and not FCurrentFile.Contains('://') then Dialog.InitialDir := ExtractFilePath(FCurrentFile);
    if not ExecutePlayerFileDialog(Dialog) then Exit;
    LoadLyricsFrom(Dialog.FileName);
    if Length(FLyrics) = 0 then ShowOSD('No timed lyrics were found in this file.')
    else
    begin
      if not FLyricsWanted then FeatureLyricsToggleClick(nil);
      ShowOSD(Format(Translate('Lyrics loaded: %d lines'), [Length(FLyrics)]));
    end;
  finally Dialog.Free; end;
end;

procedure TFrmMain.AudioExtrasTick;
begin
  ListenBrainzTick;
  // New media: look for <name>.lrc beside it (or in a Lyrics folder).
  if FCurrentFile <> FLyricsFor then
  begin
    FLyricsFor := FCurrentFile;
    LoadLyricsFrom(FindLrcFor(FCurrentFile));
    FAudioMetaTicks := 0; FAudioMetaSeen := '';
  end;
  // The audio card is filled when playback starts, often before LibVLC has read the
  // tags/artwork. Refresh it once they arrive (checked for about 10 s).
  if FIsAudioOnly and (FCurrentMedia <> nil) and (FAudioMetaTicks >= 0) and Assigned(lblAudioTitle) then
  begin
    Inc(FAudioMetaTicks);
    var T := LibVLCMetadataText(FCurrentMedia, Ord(libvlc_meta_Artist)) + '|' +
      LibVLCMetadataText(FCurrentMedia, Ord(libvlc_meta_Album)) + '|' +
      LibVLCMetadataText(FCurrentMedia, Ord(libvlc_meta_ArtworkURL));
    if (T <> '||') and (T <> FAudioMetaSeen) then
    begin
      FAudioMetaSeen := T;
      SwitchToAudioMode(FCurrentFile);
      ApplyLyricsLayout;
      FLyricIndex := -2;
    end;
    if FAudioMetaTicks > 40 then FAudioMetaTicks := -1;
  end;
  if (Length(FLyrics) > 0) and (FMediaPlayer <> nil) then
  begin
    var Line := LrcLineAt(FLyrics, libvlc_media_player_get_time(FMediaPlayer));
    if Line <> FLyricIndex then
    begin
      FLyricIndex := Line;
      if (lblAudioLyric <> nil) and lblAudioLyric.Visible then
        if Line >= 0 then lblAudioLyric.Caption := FLyrics[Line].Text else lblAudioLyric.Caption := '';
    end;
  end;
  // Minimize into the controller.
  if (FTrayCtl <> nil) and FTrayMinimize and Visible and (WindowState = wsMinimized) then
  begin
    Hide;
    WindowState := wsNormal;
  end;
  Inc(FTrayTick);
  if (FTrayCtl <> nil) and (FTrayTick mod 2 = 0) then FTrayCtl.Update(TrayNowPlaying);
end;

{ ---------- tag editor ---------- }

procedure TFrmMain.FeatureEditTagsClick(Sender: TObject);
begin
  if (FCurrentMedia = nil) or (FCurrentFile = '') or FCurrentFile.Contains('://') or
    not FileExists(FCurrentFile) then
  begin ShowOSD('Open a local audio or video file to edit its information.'); Exit; end;
  if not Assigned(libvlc_media_set_meta) or not Assigned(libvlc_media_save_meta) then
  begin ShowOSD('Tag editing is not available in this LibVLC build.'); Exit; end;
  var Labels, Values: TArray<string>;
  for var I := 0 to High(TagLabels) do
  begin
    Labels := Labels + [Translate(TagLabels[I])];
    Values := Values + [LibVLCMetadataText(FCurrentMedia, TagMetaIds[I])];
  end;
  var Old := Copy(Values);
  if not PlayerInputFields(Translate('Edit Track Info') + ' - ' + ExtractFileName(FCurrentFile), Labels, Values) then Exit;
  var Changed := False;
  for var I := 0 to High(Values) do
    if Trim(Values[I]) <> Old[I] then
    begin
      libvlc_media_set_meta(FCurrentMedia, TagMetaIds[I], PAnsiChar(UTF8Encode(Trim(Values[I]))));
      Changed := True;
    end;
  if not Changed then Exit;
  if libvlc_media_save_meta(FCurrentMedia) = 0 then
  begin
    ShowOSD('The track information could not be written (unsupported format or the file is read-only).');
    Exit;
  end;
  if Assigned(lblAudioTitle) and FIsAudioOnly then
  begin
    if Trim(Values[0]) <> '' then lblAudioTitle.Caption := Trim(Values[0]);
    lblAudioArtist.Caption := Trim(Values[1]);
    lblAudioAlbum.Caption := Trim(Values[2]);
  end;
  ShowOSD('Track information saved.');
end;
