// Feature pack (1.0.15): playlist sort/find, subtitle tools, power actions,
// sleep inhibit, chapter markers, global media keys, gamepad, extra mouse
// buttons, interval snapshots, disc navigation and settings profiles.
// Everything is opt-in or menu driven; Windows 7 SP1 APIs only.

function StrCmpLogicalW(psz1, psz2: PWideChar): Integer; stdcall; external 'shlwapi.dll';

type
  TXInputGamepad = record
    wButtons: Word;
    bLeftTrigger, bRightTrigger: Byte;
    sThumbLX, sThumbLY, sThumbRX, sThumbRY: SmallInt;
  end;
  TXInputState = record
    dwPacketNumber: DWORD;
    Gamepad: TXInputGamepad;
  end;
  TXInputGetState = function(dwUserIndex: DWORD; out State: TXInputState): DWORD; stdcall;
  TPlaylistSortKey = record Index: Integer; Text: string; Num: Int64; end;

const
  FeatureSettingsSection = 'Interface';
  GlobalKeyBase = $B710;
  XI_DPAD_UP = $0001; XI_DPAD_DOWN = $0002; XI_DPAD_LEFT = $0004; XI_DPAD_RIGHT = $0008;
  XI_START = $0010; XI_BACK = $0020; XI_LB = $0100; XI_RB = $0200;
  XI_A = $1000; XI_B = $2000; XI_X = $4000; XI_Y = $8000;
  ProfileSections: array[0..8] of string = ('Playback', 'Video', 'Audio', 'Subtitles',
    'Interface', 'AudioEffects', 'VideoShaders', 'EffectsValues', 'Hotkeys');
  AfterPlaybackLabels: array[0..6] of string = ('Stop Playback', 'Play Next Item in Playlist',
    'Repeat Current Video', 'Quit Player', 'Put Computer to Sleep', 'Hibernate Computer', 'Shut Down Computer');
  DiscNavLabels: array[0..5] of string = ('Activate (Enter)', 'Up', 'Down', 'Left', 'Right', 'Disc Menu');
  BurstChoices: array[0..5] of Integer = (0, 1, 2, 5, 10, 30);
  MouseButtonLabels: array[0..2] of string = ('Off', 'Seek Back / Forward', 'Previous / Next Item');
  PowerActionLabels: array[0..3] of string = ('Quit Player', 'Put Computer to Sleep', 'Hibernate Computer', 'Shut Down Computer');
  PlaylistSortLabels: array[1..6] of string = ('By Name', 'By Folder and Path', 'By Date Modified (Newest First)',
    'By File Size (Largest First)', 'By File Type', 'Reverse Order');
  SubtitleFpsRates: array[0..7, 0..1] of Double = ((23.976, 25), (25, 23.976), (24, 25), (25, 24),
    (23.976, 24), (24, 23.976), (29.97, 25), (25, 29.97));
  TranslateCodes: array[0..17] of string = ('ar', 'en', 'fr', 'de', 'es', 'it', 'pt', 'ru', 'tr', 'nl',
    'uk', 'zh-CN', 'ja', 'ko', 'hi', 'id', 'fa', 'ur');
  TranslateNames: array[0..17] of string = ('Arabic', 'English', 'French', 'German', 'Spanish', 'Italian',
    'Portuguese', 'Russian', 'Turkish', 'Dutch', 'Ukrainian', 'Chinese (Simplified)', 'Japanese',
    'Korean', 'Hindi', 'Indonesian', 'Persian', 'Urdu');
  XInputLibraries: array[0..2] of string = ('xinput1_4.dll', 'xinput1_3.dll', 'xinput9_1_0.dll');
  GlobalMediaVKeys: array[0..3] of Cardinal = (VK_MEDIA_PLAY_PAUSE, VK_MEDIA_NEXT_TRACK, VK_MEDIA_PREV_TRACK, VK_MEDIA_STOP);

var
  XInputGetStateProc: TXInputGetState = nil;
  XInputLoaded: Boolean = False;

function FeatureStore: TAppSettings;
begin
  Result := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
end;

function FeatureReadInt(const Key: string; Default: Integer): Integer;
begin
  var Store := FeatureStore;
  try Result := Store.ReadInteger(FeatureSettingsSection, Key, Default);
  finally Store.Free; end;
end;

procedure FeatureWriteInt(const Key: string; Value: Integer);
begin
  var Store := FeatureStore;
  try Store.WriteInteger(FeatureSettingsSection, Key, Value); Store.UpdateFile;
  finally Store.Free; end;
end;

function NewFeatureItem(Owner: TComponent; const Caption: string; Tag: Integer; Handler: TNotifyEvent): TMenuItem;
begin
  Result := TMenuItem.Create(Owner);
  Result.Caption := Caption;
  Result.Tag := Tag;
  Result.OnClick := Handler;
end;

procedure InsertFeatureItem(Parent, After, Item: TMenuItem);
begin
  if (After <> nil) and (After.Parent = Parent) then Parent.Insert(After.MenuIndex + 1, Item)
  else Parent.Add(Item);
end;

{ ---------- install ---------- }

procedure TFrmMain.InstallFeaturePack;
var Sub, Item: TMenuItem;
begin
  // After playback (session choice; the default lives in Preferences > Playback).
  if Assigned(mnuPlayback) then
  begin
    FAfterPlaybackMenu := NewFeatureItem(Self, 'After Playback Ends', 0, nil);
    for var I := 0 to High(AfterPlaybackLabels) do
    begin
      Item := NewFeatureItem(Self, AfterPlaybackLabels[I], I, FeatureAfterPlaybackClick);
      Item.RadioItem := True; Item.GroupIndex := 71;
      FAfterPlaybackMenu.Add(Item);
    end;
    InsertFeatureItem(mnuPlayback, mnuSleepTimer, FAfterPlaybackMenu);
    Item := NewFeatureItem(Self, 'Schedule Power Action...', 0, FeatureSchedulePowerClick);
    InsertFeatureItem(mnuPlayback, FAfterPlaybackMenu, Item);
    FCancelScheduleItem := NewFeatureItem(Self, 'Cancel Scheduled Action', 0, FeatureCancelScheduleClick);
    InsertFeatureItem(mnuPlayback, Item, FCancelScheduleItem);
    Sub := NewFeatureItem(Self, 'Disc Navigation', 0, nil);
    for var I := 0 to High(DiscNavLabels) do Sub.Add(NewFeatureItem(Self, DiscNavLabels[I], I, FeatureDiscNavigateClick));
    InsertFeatureItem(mnuPlayback, mnuChapters, Sub);
  end;

  // Interval snapshots.
  if Assigned(mnuVideo) then
  begin
    Sub := NewFeatureItem(Self, 'Snapshot Every', 0, nil);
    for var S in BurstChoices do
    begin
      if S = 0 then Item := NewFeatureItem(Self, 'Off', 0, FeatureBurstClick)
      else Item := NewFeatureItem(Self, Format(Translate('%d seconds'), [S]), S, FeatureBurstClick);
      Item.RadioItem := True; Item.GroupIndex := 72; Item.Checked := S = 0;
      Sub.Add(Item);
    end;
    FBurstMenu := Sub;
    InsertFeatureItem(mnuVideo, mnuAnimatedGif, Sub);
  end;
  // Media > Browse Network (SMB shares visible to this Windows logon, FTP servers).
  if Assigned(mnuMedia) and Assigned(mnuOpenURL) then
    InsertFeatureItem(mnuMedia, mnuOpenURL, NewFeatureItem(Self, 'Browse Network...', 0, FeatureBrowseNetworkClick));

  // Subtitle tools.
  if Assigned(mnuSubtitle) then
  begin
    Sub := NewFeatureItem(Self, 'Subtitle Tools', 0, nil);
    Sub.Add(NewFeatureItem(Self, 'Subtitle Lines (Click to Jump)...', 1, FeatureSubtitleToolClick));
    Sub.Add(NewFeatureItem(Self, 'Copy Current Subtitle Line', 2, FeatureSubtitleToolClick));
    Sub.Add(NewFeatureItem(Self, 'Edit Subtitle Line...', 7, FeatureSubtitleToolClick));
    Sub.Add(NewFeatureItem(Self, 'Shift Subtitle Timing...', 3, FeatureSubtitleToolClick));
    Sub.Add(NewFeatureItem(Self, 'Convert Subtitle Frame Rate...', 4, FeatureSubtitleToolClick));
    Sub.Add(NewFeatureItem(Self, 'Save Subtitle Next to Video', 5, FeatureSubtitleToolClick));
    Sub.Add(NewFeatureItem(Self, 'Save Subtitle As...', 6, FeatureSubtitleToolClick));
    InsertFeatureItem(mnuSubtitle, mnuTranslateSub, Sub);
  end;

  // Tools: profiles and input options.
  if Assigned(mnuTools) then
  begin
    Item := NewFeatureItem(Self, 'Settings Profiles...', 0, FeatureProfilesClick);
    InsertFeatureItem(mnuTools, mnuPlugins, Item);
    Sub := NewFeatureItem(Self, 'Input Devices', 0, nil);
    FGlobalKeysItem := NewFeatureItem(Self, 'Global Media Keys (Work in Background)', 0, FeatureGlobalKeysClick);
    Sub.Add(FGlobalKeysItem);
    FGamepadItem := NewFeatureItem(Self, 'Gamepad Control (XInput)', 0, FeatureGamepadClick);
    Sub.Add(FGamepadItem);
    FDiscordItem := NewFeatureItem(Self, 'Show What I Play on Discord', 0, FeatureDiscordClick);
    Sub.Add(FDiscordItem);
    var Mouse := NewFeatureItem(Self, 'Mouse Side Buttons', 0, nil);
    for var I := 0 to High(MouseButtonLabels) do
    begin
      Item := NewFeatureItem(Self, MouseButtonLabels[I], I, FeatureMouseButtonsClick);
      Item.RadioItem := True; Item.GroupIndex := 73;
      Mouse.Add(Item);
    end;
    FMouseButtonsMenu := Mouse;
    Sub.Add(Mouse);
    InsertFeatureItem(mnuTools, mnuPlugins, Sub);
  end;

  FMouseButtonMode := EnsureRange(FeatureReadInt('MouseSideButtons', 1), 0, 2);
  FGlobalKeysWanted := FeatureReadInt('GlobalMediaKeys', 0) = 1;
  FGamepadWanted := FeatureReadInt('GamepadControl', 0) = 1;
  if FGamepadWanted then StartGamepadPolling;
  FDiscordWanted := FeatureReadInt('DiscordPresence', 0) = 1;
  UpdateFeatureChecks;
  InstallAudioExtras;
end;

procedure TFrmMain.UpdateFeatureChecks;
begin
  if Assigned(FAfterPlaybackMenu) then
    for var I := 0 to FAfterPlaybackMenu.Count - 1 do
      FAfterPlaybackMenu.Items[I].Checked := FAfterPlaybackMenu.Items[I].Tag = FAfterPlayback;
  if Assigned(FMouseButtonsMenu) then
    for var I := 0 to FMouseButtonsMenu.Count - 1 do
      FMouseButtonsMenu.Items[I].Checked := FMouseButtonsMenu.Items[I].Tag = FMouseButtonMode;
  if Assigned(FGlobalKeysItem) then FGlobalKeysItem.Checked := FGlobalKeysWanted;
  if Assigned(FGamepadItem) then FGamepadItem.Checked := FGamepadWanted;
  if Assigned(FDiscordItem) then FDiscordItem.Checked := FDiscordWanted;
  if Assigned(FCancelScheduleItem) then FCancelScheduleItem.Visible := FScheduledAction > 0;
end;

{ ---------- periodic work (tmrUpdate, 250 ms) ---------- }

procedure TFrmMain.FeaturePackTick;
begin
  if FClosing then Exit;
  var Playing := (FMediaPlayer <> nil) and (libvlc_media_player_get_state(FMediaPlayer) = libvlc_Playing);

  // Keep the PC (and, for video, the display) awake while playing.
  if Playing then
  begin
    var W, H: Cardinal; W := 0; H := 0;
    if Assigned(libvlc_video_get_size) then libvlc_video_get_size(FMediaPlayer, 0, @W, @H);
    if (W > 0) and (H > 0) then SetPlaybackPowerRequest(2) else SetPlaybackPowerRequest(1);
  end
  else SetPlaybackPowerRequest(0);

  // Discord status about once a second (opt-in).
  Inc(FDiscordTick);
  if FDiscordTick mod 4 = 0 then UpdateDiscordPresence;
  AudioExtrasTick;

  // Chapter ticks on the seek bars, once per media.
  if Playing and (FMarkerFile <> FCurrentFile) then RefreshChapterMarkers
  else if (FMediaPlayer = nil) and (FMarkerFile <> '') then
  begin
    FMarkerFile := '';
    if Assigned(modernSeekBar) then
  begin
    modernSeekBar.ChapterNames := nil;
    modernSeekBar.Markers := nil;
  end;
    if Assigned(FFloatingSeek) then FFloatingSeek.Markers := nil;
  end;

  // Interval snapshots.
  if (FBurstSeconds > 0) and Playing and (GetTickCount64 >= FBurstNextTick) then
  begin
    FBurstNextTick := GetTickCount64 + UInt64(FBurstSeconds) * 1000;
    mnuSnapshotClick(nil);
  end;

  // Global media keys follow the window handle (it can be recreated).
  if FGlobalKeysWanted and HandleAllocated and (FGlobalKeysHandle <> Handle) then RegisterGlobalMediaKeys
  else if not FGlobalKeysWanted and (FGlobalKeysHandle <> 0) then UnregisterGlobalMediaKeys;

  // Scheduled power action.
  if (FScheduledAction > 0) and (Now >= FScheduledAt) then
  begin
    var Action := FScheduledAction;
    FScheduledAction := 0;
    UpdateFeatureChecks;
    RunPowerAction(Action);
  end;
end;

{ ---------- power ---------- }

procedure TFrmMain.RunPowerAction(Action: Integer);
begin
  case Action of
    3: Close;
    4: if not SuspendComputer(False) then ShowOSD('Could not put the computer to sleep');
    5: if not SuspendComputer(True) then ShowOSD('Hibernation is not available on this computer');
    6:
    begin
      if Assigned(FMediaPlayer) then mnuStopClick(nil);
      if ShutdownComputer(60, Translate('VLC Modern: the computer will shut down in 60 seconds.')) then
        ShowOSD('Shutting down in 60 seconds (Playback > Cancel Scheduled Action to stop)')
      else ShowOSD('Windows refused the shutdown request');
      FShutdownPending := True;
      UpdateFeatureChecks;
      if Assigned(FCancelScheduleItem) then FCancelScheduleItem.Visible := True;
    end;
  end;
end;

procedure TFrmMain.FeatureAfterPlaybackClick(Sender: TObject);
begin
  FAfterPlayback := TMenuItem(Sender).Tag;
  if (FAfterPlayback = 5) and not HibernateAvailable then
    ShowOSD('Hibernation is not available on this computer');
  UpdateFeatureChecks;
  ShowOSD('After Playback: ' + Translate(StripHotkey(TMenuItem(Sender).Caption)));
end;

procedure TFrmMain.FeatureSchedulePowerClick(Sender: TObject);
begin
  var Items: TArray<string>;
  for var A in PowerActionLabels do Items := Items + [Translate(A)];
  var Pick := PlayerChooseSubtitle(Items, Translate('Schedule Power Action'));
  if Pick < 0 then Exit;
  var Value := FormatDateTime('hh:nn', IncMinute(Now, 60));
  if not PlayerInput(Translate('Schedule Power Action'), Translate('Time (24-hour, HH:MM) or minutes from now (e.g. 90):'), Value, True) then Exit;
  Value := Trim(Value);
  var Minutes: Integer; var At: TDateTime;
  if TryStrToInt(Value, Minutes) and (Minutes > 0) and (Minutes <= 24 * 60) then
    At := IncMinute(Now, Minutes)
  else
  begin
    var Parts := Value.Split([':']);
    var H, M: Integer;
    if (Length(Parts) <> 2) or not TryStrToInt(Parts[0], H) or not TryStrToInt(Parts[1], M) or
       not InRange(H, 0, 23) or not InRange(M, 0, 59) then
    begin ShowOSD('Invalid time'); Exit; end;
    At := Trunc(Now) + EncodeTime(H, M, 0, 0);
    if At <= Now then At := At + 1;
  end;
  FScheduledAction := Pick + 3;
  FScheduledAt := At;
  UpdateFeatureChecks;
  ShowOSD(Format(Translate('%s at %s'), [Translate(PowerActionLabels[Pick]), FormatDateTime('hh:nn', At)]));
end;

procedure TFrmMain.FeatureCancelScheduleClick(Sender: TObject);
begin
  FScheduledAction := 0;
  if FShutdownPending then begin CancelPendingShutdown; FShutdownPending := False; end;
  UpdateFeatureChecks;
  ShowOSD('Scheduled action cancelled');
end;

{ ---------- disc navigation / burst snapshots ---------- }

procedure TFrmMain.FeatureDiscNavigateClick(Sender: TObject);
begin
  if (FMediaPlayer = nil) or not Assigned(libvlc_media_player_navigate) then Exit;
  libvlc_media_player_navigate(FMediaPlayer, Cardinal(TMenuItem(Sender).Tag));
end;

procedure TFrmMain.FeatureBurstClick(Sender: TObject);
begin
  FBurstSeconds := TMenuItem(Sender).Tag;
  TMenuItem(Sender).Checked := True;
  FBurstNextTick := GetTickCount64;
  if FBurstSeconds = 0 then ShowOSD('Interval snapshots: Off')
  else ShowOSD(Format(Translate('Snapshot every %d seconds while playing'), [FBurstSeconds]));
end;

{ ---------- chapter markers ---------- }

procedure TFrmMain.RefreshChapterMarkers;
var Chapters: Pointer; Marks: TArray<Single>; Names: TArray<string>;
begin
  var Duration := PlaybackDurationMS;
  if Duration <= 0 then Exit; // not known yet; retry next tick
  FMarkerFile := FCurrentFile;
  Marks := nil;
  if Assigned(libvlc_media_player_get_full_chapter_descriptions) and Assigned(libvlc_chapter_descriptions_release) then
  begin
    Chapters := nil;
    var Count := libvlc_media_player_get_full_chapter_descriptions(FMediaPlayer, -1, @Chapters);
    if (Count > 1) and (Chapters <> nil) then
    try
      var List := PPlibvlc_chapter_description_t(Chapters);
      for var I := 0 to Min(Count, 512) - 1 do
      begin
        var Entry := PPlibvlc_chapter_description_t(NativeUInt(List) + NativeUInt(I) * SizeOf(Pointer))^;
        if Entry <> nil then
        begin
          Marks := Marks + [Entry^.i_time_offset / Duration];
          var Name := '';
          if Entry^.psz_name <> nil then Name := UTF8ToString(Entry^.psz_name);
          Names := Names + [Name];
        end;
      end;
    finally
      libvlc_chapter_descriptions_release(Chapters, Cardinal(Count));
    end
    else if (Count > 0) and (Chapters <> nil) then
      libvlc_chapter_descriptions_release(Chapters, Cardinal(Count));
  end;
  // Online videos (YouTube etc.) publish chapters through yt-dlp, not the demuxer.
  if (Length(Marks) = 0) and (FPlatformMedia.OriginalURL <> '') and (Length(FPlatformMedia.Chapters) > 1) then
    for var C in FPlatformMedia.Chapters do
      if (C.StartMS > 0) and (C.StartMS < Duration) then
      begin
        Marks := Marks + [C.StartMS / Duration];
        Names := Names + [C.Title];
      end;
  if Assigned(modernSeekBar) then
  begin
    modernSeekBar.ChapterNames := Names;
    modernSeekBar.Markers := Marks;
  end;
  if Assigned(FFloatingSeek) then FFloatingSeek.Markers := Marks;
end;

{ ---------- global media keys ---------- }

procedure TFrmMain.RegisterGlobalMediaKeys;
begin
  UnregisterGlobalMediaKeys;
  var Failed := 0;
  for var I := 0 to High(GlobalMediaVKeys) do
    if not RegisterHotKey(Handle, GlobalKeyBase + I, 0, GlobalMediaVKeys[I]) then Inc(Failed);
  FGlobalKeysHandle := Handle;
  if Failed = Length(GlobalMediaVKeys) then ShowOSD('Media keys are already taken by another program');
end;

procedure TFrmMain.UnregisterGlobalMediaKeys;
begin
  if FGlobalKeysHandle <> 0 then
    for var I := 0 to 3 do UnregisterHotKey(FGlobalKeysHandle, GlobalKeyBase + I);
  FGlobalKeysHandle := 0;
end;

procedure TFrmMain.WMHotKey(var Msg: TWMHotKey);
begin
  if FClosing then Exit;
  case Integer(Msg.HotKey) - GlobalKeyBase of
    0: mnuPlayPauseClick(nil);
    1: mnuNextClick(nil);
    2: mnuPreviousClick(nil);
    3: mnuStopClick(nil);
  else inherited;
  end;
end;

procedure TFrmMain.FeatureGlobalKeysClick(Sender: TObject);
begin
  FGlobalKeysWanted := not FGlobalKeysWanted;
  FeatureWriteInt('GlobalMediaKeys', Ord(FGlobalKeysWanted));
  if FGlobalKeysWanted then RegisterGlobalMediaKeys else UnregisterGlobalMediaKeys;
  UpdateFeatureChecks;
  if FGlobalKeysWanted then ShowOSD('Global media keys: On') else ShowOSD('Global media keys: Off');
end;

{ ---------- mouse side buttons ---------- }

function TFrmMain.HandleExtraMouseButton(Forward: Boolean): Boolean;
begin
  Result := FMouseButtonMode <> 0;
  case FMouseButtonMode of
    1: if Forward then mnuJumpFwdClick(nil) else mnuJumpBackClick(nil);
    2: if Forward then mnuNextClick(nil) else mnuPreviousClick(nil);
  end;
end;

procedure TFrmMain.FeatureMouseButtonsClick(Sender: TObject);
begin
  FMouseButtonMode := TMenuItem(Sender).Tag;
  FeatureWriteInt('MouseSideButtons', FMouseButtonMode);
  UpdateFeatureChecks;
end;

{ ---------- gamepad ---------- }

procedure TFrmMain.StartGamepadPolling;
begin
  if not XInputLoaded then
  begin
    XInputLoaded := True;
    for var Name in XInputLibraries do
    begin
      var Module := LoadLibrary(PChar(Name));
      if Module <> 0 then
      begin
        @XInputGetStateProc := GetProcAddress(Module, 'XInputGetState');
        if Assigned(XInputGetStateProc) then Break;
      end;
    end;
  end;
  if not Assigned(XInputGetStateProc) then
  begin ShowOSD('No XInput support found on this computer'); FGamepadWanted := False; Exit; end;
  if FGamepadTimer = nil then
  begin
    FGamepadTimer := TTimer.Create(Self);
    FGamepadTimer.Interval := 60;
    FGamepadTimer.OnTimer := GamepadTimerTick;
  end;
  FGamepadButtons := 0;
  FGamepadTimer.Enabled := True;
end;

procedure TFrmMain.GamepadTimerTick(Sender: TObject);
var State: TXInputState;
begin
  if FClosing or not Assigned(XInputGetStateProc) then Exit;
  var Pad := -1;
  for var I := 0 to 3 do
    if XInputGetStateProc(I, State) = ERROR_SUCCESS then begin Pad := I; Break; end;
  if Pad < 0 then begin FGamepadButtons := 0; FGamepadTimer.Interval := 1000; Exit; end;
  FGamepadTimer.Interval := 60;
  var Buttons := State.Gamepad.wButtons;
  var Pressed := Buttons and not FGamepadButtons;
  // Held D-pad repeats after 400 ms, every 150 ms.
  var Now64 := GetTickCount64;
  var Repeating := (Buttons and (XI_DPAD_UP or XI_DPAD_DOWN or XI_DPAD_LEFT or XI_DPAD_RIGHT)) <> 0;
  if Pressed <> 0 then FGamepadRepeatAt := Now64 + 400
  else if Repeating and (Now64 >= FGamepadRepeatAt) then
  begin
    Pressed := Buttons and (XI_DPAD_UP or XI_DPAD_DOWN or XI_DPAD_LEFT or XI_DPAD_RIGHT);
    FGamepadRepeatAt := Now64 + 150;
  end;
  FGamepadButtons := Buttons;
  if Pressed = 0 then Exit;
  if (Pressed and (XI_A or XI_START)) <> 0 then mnuPlayPauseClick(nil);
  if (Pressed and XI_B) <> 0 then mnuFullscreenClick(nil);
  if (Pressed and XI_X) <> 0 then mnuMuteClick(nil);
  if (Pressed and XI_Y) <> 0 then mnuSnapshotClick(nil);
  if (Pressed and XI_BACK) <> 0 then mnuStopClick(nil);
  if (Pressed and XI_LB) <> 0 then mnuPreviousClick(nil);
  if (Pressed and XI_RB) <> 0 then mnuNextClick(nil);
  if (Pressed and XI_DPAD_LEFT) <> 0 then mnuJumpBackClick(nil);
  if (Pressed and XI_DPAD_RIGHT) <> 0 then mnuJumpFwdClick(nil);
  if (Pressed and XI_DPAD_UP) <> 0 then mnuVolUpClick(nil);
  if (Pressed and XI_DPAD_DOWN) <> 0 then mnuVolDownClick(nil);
end;

procedure TFrmMain.FeatureGamepadClick(Sender: TObject);
begin
  FGamepadWanted := not FGamepadWanted;
  if FGamepadWanted then StartGamepadPolling
  else if Assigned(FGamepadTimer) then FGamepadTimer.Enabled := False;
  FeatureWriteInt('GamepadControl', Ord(FGamepadWanted));
  UpdateFeatureChecks;
  if FGamepadWanted then ShowOSD('Gamepad control: On (A play/pause, B fullscreen, D-pad seek/volume)')
  else ShowOSD('Gamepad control: Off');
end;

{ ---------- playlist organise ---------- }

procedure TFrmMain.ApplyPlaylistOrder(const Order: TArray<Integer>);
begin
  if Length(Order) <> FPlaylistPaths.Count then Exit;
  var Paths := TStringList.Create;
  var Names := TStringList.Create;
  try
    var NewCurrent := -1; var NewSelected := -1;
    for var I := 0 to High(Order) do
    begin
      Paths.Add(FPlaylistPaths[Order[I]]);
      Names.Add(lstPlaylist.Items[Order[I]]);
      if Order[I] = FCurrentPlaylistIndex then NewCurrent := I;
      if Order[I] = lstPlaylist.ItemIndex then NewSelected := I;
    end;
    lstPlaylist.Items.BeginUpdate;
    try
      FPlaylistPaths.Assign(Paths);
      lstPlaylist.Items.Assign(Names);
    finally lstPlaylist.Items.EndUpdate; end;
    FCurrentPlaylistIndex := NewCurrent;
    if NewSelected >= 0 then lstPlaylist.ItemIndex := NewSelected
    else if NewCurrent >= 0 then lstPlaylist.ItemIndex := NewCurrent;
    lstPlaylist.Invalidate;
  finally Names.Free; Paths.Free; end;
end;

procedure TFrmMain.AddPlaylistOrganizeItems(Root: TMenuItem);
begin
  if FPlaylistPaths.Count < 2 then Exit;
  var Sep := TMenuItem.Create(Root); Sep.Caption := '-'; Root.Add(Sep);
  var Sort := NewFeatureItem(Root, 'Sort Playlist', 0, nil);
  for var I := 1 to 6 do Sort.Add(NewFeatureItem(Root, PlaylistSortLabels[I], I, FeaturePlaylistSortClick));
  Root.Add(Sort);
  Root.Add(NewFeatureItem(Root, 'Find in Playlist...', 0, FeaturePlaylistFindClick));
  Root.Add(NewFeatureItem(Root, 'Remove Duplicates', 0, FeaturePlaylistDedupeClick));
end;

procedure TFrmMain.FeaturePlaylistSortClick(Sender: TObject);
var Keys: TArray<TPlaylistSortKey>; Mode: Integer;
begin
  Mode := TMenuItem(Sender).Tag;
  var Count := FPlaylistPaths.Count;
  if Count < 2 then Exit;
  SetLength(Keys, Count);
  for var I := 0 to Count - 1 do
  begin
    Keys[I].Index := I;
    var Path := FPlaylistPaths[I];
    case Mode of
      1: Keys[I].Text := lstPlaylist.Items[I];
      2: Keys[I].Text := Path;
      5: Keys[I].Text := LowerCase(ExtractFileExt(Path)) + #1 + lstPlaylist.Items[I];
    end;
    Keys[I].Num := -1;
    if (Mode in [3, 4]) and IsLocalPlaylistPath(Path) and not MediaPathNeedsBackgroundIO(Path) then
    begin
      var Data: TWin32FileAttributeData;
      if GetFileAttributesEx(PChar(Path), GetFileExInfoStandard, @Data) then
        if Mode = 3 then Keys[I].Num := Int64(Data.ftLastWriteTime.dwHighDateTime) shl 32 or Data.ftLastWriteTime.dwLowDateTime
        else Keys[I].Num := Int64(Data.nFileSizeHigh) shl 32 or Data.nFileSizeLow;
    end;
  end;
  if Mode = 6 then
  begin
    var Order: TArray<Integer>; SetLength(Order, Count);
    for var I := 0 to Count - 1 do Order[I] := Count - 1 - I;
    ApplyPlaylistOrder(Order);
    Exit;
  end;
  TArray.Sort<TPlaylistSortKey>(Keys, TComparer<TPlaylistSortKey>.Construct(
    function(const A, B: TPlaylistSortKey): Integer
    begin
      if Mode in [3, 4] then
      begin
        // Newest/largest first; unknown (streams, network) stay at the end in order.
        if A.Num > B.Num then Result := -1 else if A.Num < B.Num then Result := 1 else Result := 0;
      end
      else Result := StrCmpLogicalW(PWideChar(A.Text), PWideChar(B.Text));
      if Result = 0 then Result := A.Index - B.Index; // stable
    end));
  var Order: TArray<Integer>; SetLength(Order, Count);
  for var I := 0 to Count - 1 do Order[I] := Keys[I].Index;
  ApplyPlaylistOrder(Order);
  ShowOSD('Playlist Sorted');
end;

procedure TFrmMain.FeaturePlaylistFindClick(Sender: TObject);
begin
  var Query := FPlaylistFind;
  if not PlayerInput(Translate('Find in Playlist'), Translate('Name contains:'), Query) then Exit;
  Query := Trim(Query);
  if Query = '' then Exit;
  FPlaylistFind := Query;
  var Count := lstPlaylist.Items.Count;
  var Start := lstPlaylist.ItemIndex;
  for var Step := 1 to Count do
  begin
    var I := (Start + Step + Count) mod Count;
    if ContainsText(lstPlaylist.Items[I], Query) or
       (IsLocalPlaylistPath(FPlaylistPaths[I]) and ContainsText(FPlaylistPaths[I], Query)) then
    begin
      lstPlaylist.ItemIndex := I;
      if not lstPlaylist.Visible then SetPlaylistVisible(True, True);
      Exit;
    end;
  end;
  ShowOSD('No matching item in the playlist');
end;

procedure TFrmMain.FeaturePlaylistDedupeClick(Sender: TObject);
begin
  var Seen := TStringList.Create;
  try
    Seen.CaseSensitive := False; Seen.Sorted := True; Seen.Duplicates := dupIgnore;
    var Removed := 0;
    var Duplicates: TArray<Integer>;
    for var I := 0 to FPlaylistPaths.Count - 1 do
      if Seen.IndexOf(FPlaylistPaths[I]) >= 0 then Duplicates := Duplicates + [I]
      else Seen.Add(FPlaylistPaths[I]);
    for var I := High(Duplicates) downto 0 do
      if Duplicates[I] <> FCurrentPlaylistIndex then begin RemovePlaylistIndex(Duplicates[I]); Inc(Removed); end;
    ShowOSD(Format(Translate('Removed %d duplicate items'), [Removed]));
  finally Seen.Free; end;
end;

{ ---------- subtitle tools ---------- }

function TFrmMain.LoadedSrtPath: string;
begin
  Result := '';
  if (FPrimarySubtitlePath <> '') and SameText(ExtractFileExt(FPrimarySubtitlePath), '.srt') and
     not MediaPathNeedsBackgroundIO(FPrimarySubtitlePath) and FileExists(FPrimarySubtitlePath) then
    Exit(FPrimarySubtitlePath);
  if (FCurrentFile <> '') and IsLocalPlaylistPath(FCurrentFile) and not MediaPathNeedsBackgroundIO(FCurrentFile) then
  begin
    var Sibling := ChangeFileExt(FCurrentFile, '.srt');
    if FileExists(Sibling) then Exit(Sibling);
  end;
end;

function TFrmMain.SubtitleDelayMs: Int64;
begin
  Result := 0;
  if (FMediaPlayer <> nil) and Assigned(libvlc_video_get_spu_delay) then
    Result := libvlc_video_get_spu_delay(FMediaPlayer) div 1000;
end;

procedure TFrmMain.LoadEditedSubtitle(const Source: string; const Cues: TSrtCues);
begin
  var Folder := TPath.Combine(TPath.GetTempPath, 'VLCModern-subtitles');
  System.SysUtils.ForceDirectories(Folder);
  var Name := TPath.GetFileNameWithoutExtension(Source);
  if EndsText('.edited', Name) then Name := Copy(Name, 1, Length(Name) - 7);
  var Target := TPath.Combine(Folder, Name + '.' + IntToHex(GetTickCount64 and $FFFFFF, 6) + '.edited.srt');
  SaveSrtFile(Target, Cues);
  FGeneratedSubtitles.Add(Target);
  LoadSubtitleFile(Target);
end;

// Bracket a subtitle line with a mark of its own direction, so trailing
// punctuation stays at the end of the line inside a right-to-left list
// (Arabic UI + English subtitle, and the reverse). Win7-safe: LRM/RLM only.
function DirectionalSubtitleText(const Text: string): string;
begin
  var Mark := #$200E;
  for var Ch in Text do
    case Ord(Ch) of
      $0590..$08FF, $FB1D..$FDFF, $FE70..$FEFF: begin Mark := #$200F; Break; end;
      Ord('A')..Ord('Z'), Ord('a')..Ord('z'), $00C0..$024F, $0370..$052F: Break;
    end;
  Result := Mark + Text + Mark;
end;

procedure TFrmMain.FeatureSubtitleToolClick(Sender: TObject);
var Cues: TSrtCues;
begin
  var Tool := TMenuItem(Sender).Tag;
  var Source := LoadedSrtPath;
  if Source = '' then
  begin
    if Tool in [2] then begin ShowOSD('Load an SRT subtitle first'); Exit; end;
    OpenDialogSub.Title := Translate('Select Subtitle File');
    if not ExecutePlayerFileDialog(OpenDialogSub) then Exit;
    Source := OpenDialogSub.FileName;
    if not SameText(ExtractFileExt(Source), '.srt') then begin ShowOSD('Only SRT subtitles can be edited'); Exit; end;
  end;
  try
    Cues := LoadSrtFile(Source);
  except
    on E: Exception do begin ShowOSD('Could not read the subtitle file'); Exit; end;
  end;
  if Length(Cues) = 0 then begin ShowOSD('No subtitle lines found'); Exit; end;
  var Delay := SubtitleDelayMs;
  case Tool of
    1: // line list: pick a line to jump to it
    begin
      var Items: TArray<string>; SetLength(Items, Length(Cues));
      for var I := 0 to High(Cues) do
      begin
        var Text := SrtPlainText(Cues[I].Text).Replace(sLineBreak, ' / ');
        if Length(Text) > 90 then Text := Copy(Text, 1, 87) + '...';
        Items[I] := SrtTimeText(Cues[I].StartMs, False) + '   ' + DirectionalSubtitleText(Text);
      end;
      var Pick := PlayerChooseSubtitle(Items, Translate('Subtitle Lines'));
      if (Pick >= 0) and (FMediaPlayer <> nil) then
      begin
        if Source <> LoadedSrtPath then LoadSubtitleFile(Source);
        SeekTo(Max(Int64(0), Cues[Pick].StartMs + Delay));
      end;
    end;
    2: // copy the line on screen
    begin
      var Index := SrtCueAt(Cues, PlaybackPositionMS - Delay);
      if Index < 0 then begin ShowOSD('No subtitle line at this moment'); Exit; end;
      Clipboard.AsText := SrtPlainText(Cues[Index].Text);
      ShowOSD('Subtitle line copied');
    end;
    3: // shift: default = the current subtitle delay, so it can be made permanent
    begin
      var Value := IntToStr(Delay);
      if not PlayerInput(Translate('Shift Subtitle Timing'),
        Translate('Milliseconds (positive = later, negative = earlier):'), Value, True) then Exit;
      var Shift: Int64;
      if not TryStrToInt64(Trim(Value), Shift) or (Abs(Shift) > 10 * 3600000) then begin ShowOSD('Invalid value'); Exit; end;
      LoadEditedSubtitle(Source, ShiftSrtCues(Cues, Shift));
      if (Delay <> 0) and Assigned(libvlc_video_set_spu_delay) and (FMediaPlayer <> nil) then
        libvlc_video_set_spu_delay(FMediaPlayer, 0); // the shift is now in the file
      ShowOSD(Format(Translate('Subtitle timing shifted by %d ms'), [Shift]));
    end;
    4: // frame-rate conversion
    begin
      var Items: TArray<string>;
      for var I := 0 to High(SubtitleFpsRates) do
        Items := Items + [Format('%s -> %s fps', [FloatToStr(SubtitleFpsRates[I, 0], TFormatSettings.Invariant), FloatToStr(SubtitleFpsRates[I, 1], TFormatSettings.Invariant)])];
      var Pick := PlayerChooseSubtitle(Items, Translate('Convert Subtitle Frame Rate'));
      if Pick < 0 then Exit;
      LoadEditedSubtitle(Source, ScaleSrtCues(Cues, SubtitleFpsRates[Pick, 0] / SubtitleFpsRates[Pick, 1]));
      ShowOSD(Format(Translate('Subtitle converted: %s'), [Items[Pick]]));
    end;
    5: // save beside the video with the video's name
    begin
      if (FCurrentFile = '') or not IsLocalPlaylistPath(FCurrentFile) then begin ShowOSD('Open a local video first'); Exit; end;
      var Target := ChangeFileExt(FCurrentFile, '.srt');
      if SameText(Target, Source) then begin ShowOSD('The subtitle is already saved next to the video'); Exit; end;
      if FileExists(Target) and not PlayerConfirm(Translate('Save Subtitle'),
        Format(Translate('Replace the existing file %s?'), [ExtractFileName(Target)])) then Exit;
      try SaveSrtFile(Target, Cues); ShowOSD('Subtitle saved: ' + ExtractFileName(Target));
      except ShowOSD('Could not save the subtitle file'); end;
    end;
    7: // edit the text of one line (default: the line on screen); saved as an edited copy
    begin
      var Items: TArray<string>; SetLength(Items, Length(Cues));
      for var I := 0 to High(Cues) do
      begin
        var Text := SrtPlainText(Cues[I].Text).Replace(sLineBreak, ' / ');
        if Length(Text) > 90 then Text := Copy(Text, 1, 87) + '...';
        Items[I] := SrtTimeText(Cues[I].StartMs, False) + '   ' + DirectionalSubtitleText(Text);
      end;
      var Pick := SrtCueAt(Cues, PlaybackPositionMS - Delay);
      if Pick < 0 then
      begin
        Pick := PlayerChooseSubtitle(Items, Translate('Edit Subtitle Line'));
        if Pick < 0 then Exit;
      end;
      // one line per "|" so multi-line cues stay editable in a single field
      var Value := Cues[Pick].Text.Replace(#13#10, ' | ').Replace(#10, ' | ');
      if not PlayerInput(Translate('Edit Subtitle Line'),
        SrtTimeText(Cues[Pick].StartMs, False) + '  ' + Translate('Use | to start a new line:'), Value) then Exit;
      var Parts := Value.Split(['|']);
      for var I := 0 to High(Parts) do Parts[I] := Trim(Parts[I]);
      var NewText := string.Join(sLineBreak, Parts).Trim;
      if NewText = '' then begin ShowOSD('A subtitle line cannot be empty'); Exit; end;
      Cues[Pick].Text := NewText;
      LoadEditedSubtitle(Source, Cues);
      ShowOSD('Subtitle line updated');
    end;
    6: // save as
    begin
      var Dialog := TSaveDialog.Create(Self);
      try
        Dialog.Filter := LocalizeFilter('SubRip (*.srt)|*.srt');
        Dialog.DefaultExt := 'srt';
        Dialog.Options := Dialog.Options + [ofOverwritePrompt];
        var Base := TPath.GetFileNameWithoutExtension(Source);
        if EndsText('.edited', Base) then
          Base := TPath.GetFileNameWithoutExtension(TPath.GetFileNameWithoutExtension(Base));
        Dialog.FileName := Base + '.srt';
        if not ExecuteNativeFileDialog(Dialog) then Exit;
        try SaveSrtFile(Dialog.FileName, Cues); ShowOSD('Subtitle saved: ' + ExtractFileName(Dialog.FileName));
        except ShowOSD('Could not save the subtitle file'); end;
      finally Dialog.Free; end;
    end;
  end;
end;

function TFrmMain.ChooseTranslationTarget(var Code: string): Boolean;
begin
  Result := False;
  var Store := FeatureStore;
  var Last: string;
  try Last := Store.ReadString('Subtitles', 'TranslateTarget', 'ar'); finally Store.Free; end;
  var Items: TArray<string>;
  var Preselect := -1;
  for var I := 0 to High(TranslateCodes) do
  begin
    Items := Items + [Translate(TranslateNames[I]) + '  (' + TranslateCodes[I] + ')'];
    if SameText(TranslateCodes[I], Last) then Preselect := I;
  end;
  Items := Items + [Translate('Other language code...')];
  // Last choice first, so Enter repeats it.
  if Preselect > 0 then
  begin
    var Tmp := Items[Preselect]; Delete(Items, Preselect, 1); Insert(Tmp, Items, 0);
  end;
  var Pick := PlayerChooseSubtitle(Items, Translate('Translate subtitles to'));
  if Pick < 0 then Exit;
  var Chosen := Items[Pick];
  if Pick = High(Items) then
  begin
    Code := Last;
    if not PlayerInput(Translate('Translate subtitles'), Translate('Target language code, for example ar or en:'), Code, True) then Exit;
    Code := Trim(Code);
    if (Code = '') or (Length(Code) > 12) then Exit;
  end
  else
    Code := Copy(Chosen, LastDelimiter('(', Chosen) + 1, Length(Chosen) - LastDelimiter('(', Chosen) - 1);
  Store := FeatureStore;
  try Store.WriteString('Subtitles', 'TranslateTarget', Code); Store.UpdateFile; finally Store.Free; end;
  Result := True;
end;

{ ---------- settings profiles ---------- }

function ProfileFolder: string;
begin
  Result := PlayerDataPath('profiles');
end;

procedure TFrmMain.FeatureProfilesClick(Sender: TObject);
var Names: TArray<string>;
begin
  var Folder := ProfileFolder;
  if TDirectory.Exists(Folder) then
    for var F in TDirectory.GetFiles(Folder, '*.ini') do Names := Names + [TPath.GetFileNameWithoutExtension(F)];
  TArray.Sort<string>(Names);
  var Items: TArray<string> := [Translate('Save current settings as a profile...')];
  for var N in Names do Items := Items + [Translate('Load profile: ') + N];
  for var N in Names do Items := Items + [Translate('Delete profile: ') + N];
  var Pick := PlayerChooseSubtitle(Items, Translate('Settings Profiles'));
  if Pick < 0 then Exit;
  if Pick = 0 then
  begin
    var Name := '';
    if not PlayerInput(Translate('Settings Profiles'), Translate('Profile name:'), Name) then Exit;
    Name := Trim(Name);
    for var Ch in TPath.GetInvalidFileNameChars do Name := Name.Replace(Ch, '');
    if (Name = '') or (Length(Name) > 60) then begin ShowOSD('Invalid profile name'); Exit; end;
    System.SysUtils.ForceDirectories(Folder);
    var Target := TPath.Combine(Folder, Name + '.ini');
    if FileExists(Target) and not PlayerConfirm(Translate('Settings Profiles'),
      Format(Translate('Replace the existing profile %s?'), [Name])) then Exit;
    var Profile := TMemIniFile.Create('', TEncoding.UTF8);
    var Store := FeatureStore;
    var Keys := TStringList.Create;
    try
      for var Section in ProfileSections do
      begin
        Store.ReadSection(Section, Keys);
        for var Key in Keys do
        begin
          var Value := Store.ReadString(Section, Key, '');
          if not (Value.Contains(#13) or Value.Contains(#10)) then Profile.WriteString(Section, Key, Value);
        end;
      end;
      var Lines := TStringList.Create;
      try Profile.GetStrings(Lines); Lines.SaveToFile(Target, TEncoding.UTF8);
      finally Lines.Free; end;
    finally Keys.Free; Store.Free; Profile.Free; end;
    ShowOSD('Profile saved: ' + Name);
  end
  else if Pick <= Length(Names) then
  begin
    var Name := Names[Pick - 1];
    if not PlayerConfirm(Translate('Settings Profiles'),
      Format(Translate('Load profile %s? Playback, video, audio, subtitle and interface settings will be replaced. Accounts and IPTV sources are not changed.'), [Name])) then Exit;
    var PrevLang := PlayerLanguageChoice;
    var Profile := TMemIniFile.Create(TPath.Combine(Folder, Name + '.ini'), TEncoding.UTF8);
    var Store := FeatureStore;
    var Keys := TStringList.Create;
    try
      for var Section in ProfileSections do
        if Profile.SectionExists(Section) then
        begin
          Store.EraseSection(Section);
          Profile.ReadSection(Section, Keys);
          for var Key in Keys do Store.WriteString(Section, Key, Profile.ReadString(Section, Key, ''));
        end;
      Store.UpdateFile;
    finally Keys.Free; Store.Free; Profile.Free; end;
    ReloadPlayerPreferences;
    FMouseButtonMode := EnsureRange(FeatureReadInt('MouseSideButtons', 1), 0, 2);
    FGlobalKeysWanted := FeatureReadInt('GlobalMediaKeys', 0) = 1;
    if not FGlobalKeysWanted then UnregisterGlobalMediaKeys;
    FDiscordWanted := FeatureReadInt('DiscordPresence', 0) = 1;
    if not FDiscordWanted then FreeAndNil(FDiscord);
    var WantPad := FeatureReadInt('GamepadControl', 0) = 1;
    if WantPad and not FGamepadWanted then begin FGamepadWanted := True; StartGamepadPolling; end
    else if not WantPad then
    begin
      FGamepadWanted := False;
      if Assigned(FGamepadTimer) then FGamepadTimer.Enabled := False;
    end;
    UpdateFeatureChecks;
    ShowOSD('Profile loaded: ' + Name);
    // The interface language, like in Preferences, applies after a restart.
    if not SameText(PrevLang, PlayerLanguageChoice) then
      PlayerMessage(Translate('Restart VLC Modern to apply the new language.'));
  end
  else
  begin
    var Name := Names[Pick - 1 - Length(Names)];
    if not PlayerConfirm(Translate('Settings Profiles'), Format(Translate('Delete profile %s?'), [Name])) then Exit;
    System.SysUtils.DeleteFile(TPath.Combine(Folder, Name + '.ini'));
    ShowOSD('Profile deleted: ' + Name);
  end;
end;

{ ---------- network browser (SMB / FTP) ---------- }

procedure TFrmMain.FeatureBrowseNetworkClick(Sender: TObject);
var NoFtp: TFtpLocation;
begin
  var Choice := PlayerChooseSubtitle([Translate('Windows network folder (SMB)...'),
    Translate('FTP server...')], Translate('Browse Network'));
  if Choice = 0 then
  begin
    var Folder := FFeatureLastSmb;
    if Folder = '' then Folder := '\\';
    if not PlayerInput(Translate('Browse Network'), Translate('Network folder (\\server\share):'), Folder, True) then Exit;
    Folder := Trim(Folder);
    if not StartsStr('\\', Folder) or StartsStr('\\?\', Folder) or StartsStr('\\.\', Folder) or
      (Length(Folder) < 3) or (Length(Folder) > 2048) or Folder.Contains(#0) then
    begin ShowOSD('Enter a network path such as \\server\share'); Exit; end;
    FFeatureLastSmb := Folder;
    BrowseNetworkFolder(Folder, NoFtp, False, '', '');
  end
  else if Choice = 1 then
  begin
    var Address := FFeatureLastFtp;
    if Address = '' then Address := 'ftp://';
    if not PlayerInput(Translate('Browse Network'), Translate('FTP address (ftp://server/folder):'), Address, True) then Exit;
    var Loc: TFtpLocation; var User: string;
    if not ParseFtpAddress(Address, Loc, User) then begin ShowOSD('The FTP address is not valid.'); Exit; end;
    FFeatureLastFtp := 'ftp://' + Loc.Host + IfThen(Loc.Port <> 21, ':' + IntToStr(Loc.Port), '') + Loc.Dir;
    var Password := '';
    if not PlayerInput(Translate('Browse Network'), Translate('User name (empty = anonymous):'), User, True) then Exit;
    if (User <> '') and not PlayerInput(Translate('Browse Network'), Translate('Password:'), Password, True, True) then Exit;
    BrowseNetworkFolder('', Loc, True, User, Password);
  end;
end;

procedure TFrmMain.BrowseNetworkFolder(const Folder: string; const Ftp: TFtpLocation; IsFtp: Boolean; const User, Password: string);
begin
  var Alive: TFunc<Boolean> := FPremiumAlive;
  ShowOSD('Reading network folder...');
  TThread.CreateAnonymousThread(procedure
    begin
      var Entries: TBrowseEntries := nil; var ErrorText := '';
      try
        if IsFtp then Entries := ListFtpFolder(Ftp, User, Password) else Entries := ListSmbFolder(Folder);
      except on E: Exception do ErrorText := E.Message; end;
      TThread.Queue(nil, procedure
        begin
          if not Alive() or FClosing then Exit;
          if ErrorText <> '' then begin ShowOSD(ErrorText); Exit; end;
          var Here := IfThen(IsFtp, Ftp.Host + Ftp.Dir, Folder);
          var Labels: TArray<string> := ['..  ' + Translate('Up one folder')];
          var MediaCount := 0;
          for var E in Entries do
            if E.Folder then Labels := Labels + ['[' + E.Name + ']']
            else begin Labels := Labels + [E.Name]; Inc(MediaCount); end;
          if MediaCount > 0 then Labels := Labels + ['+  ' + Format(Translate('Add all %d media files'), [MediaCount])];
          var Choice := PlayerChooseSubtitle(Labels, Here);
          if (Choice < 0) or not Alive() then Exit;
          var Next := Ftp;
          if Choice = 0 then
          begin
            if IsFtp then
            begin
              if Ftp.Dir = '/' then Exit;
              Next.Dir := FtpParentDir(Ftp.Dir); BrowseNetworkFolder('', Next, True, User, Password);
            end
            else
            begin
              var Parent := ExtractFileDir(ExcludeTrailingPathDelimiter(Folder));
              if (Length(Parent) < 3) or (Pos('\', Copy(Parent, 3, MaxInt)) = 0) then Exit; // stop at \\server\share
              BrowseNetworkFolder(Parent, Next, False, '', '');
            end;
            Exit;
          end;
          var AddAll := (MediaCount > 0) and (Choice = High(Labels));
          if not AddAll then
          begin
            var E := Entries[Choice - 1];
            if E.Folder then
            begin
              if IsFtp then begin Next.Dir := Ftp.Dir + E.Name + '/'; BrowseNetworkFolder('', Next, True, User, Password); end
              else BrowseNetworkFolder(E.Path, Next, False, '', '');
              Exit;
            end;
          end;
          // Queue the folder's media (all, or from the chosen file on) and play the chosen one.
          var First := FPlaylistPaths.Count; var PlayAt := -1;
          for var I := 0 to High(Entries) do
          begin
            var E := Entries[I];
            if E.Folder then Continue;
            if (not AddAll) and (I = Choice - 1) then PlayAt := FPlaylistPaths.Count;
            FPlaylistPaths.Add(E.Path);
            lstPlaylist.Items.Add(E.Name);
            if IsFtp and (User <> '') then // credentials stay in memory, never in the URL or on disk
              FIPTVPlaybackOptions.AddOrSetValue(E.Path, [':ftp-user=' + User, ':ftp-pwd=' + Password]);
          end;
          if FPlaylistPaths.Count = First then Exit;
          ShowOSD(Format(Translate('Queued %d items'), [FPlaylistPaths.Count - First]));
          if PlayAt >= 0 then PlayMediaAtIndex(PlayAt)
          else if (FCurrentPlaylistIndex < 0) or (FMediaPlayer = nil) then PlayMediaAtIndex(First);
        end);
    end).Start;
end;

{ ---------- Discord status (opt-in) ---------- }

procedure TFrmMain.FeatureDiscordClick(Sender: TObject);
begin
  FDiscordWanted := not FDiscordWanted;
  FeatureWriteInt('DiscordPresence', Ord(FDiscordWanted));
  if not FDiscordWanted then FreeAndNil(FDiscord) // clears the status, closes the pipe
  else ShowOSD('Discord status is on (shown while Discord is running).');
  UpdateFeatureChecks;
  UpdateDiscordPresence;
end;

procedure TFrmMain.UpdateDiscordPresence;
begin
  if not FDiscordWanted or FClosing then Exit;
  if FDiscord = nil then FDiscord := TDiscordPresence.Create;
  var Title := ''; var State := ''; var Start: Int64 := 0;
  if FMediaPlayer <> nil then
  begin
    var St := libvlc_media_player_get_state(FMediaPlayer);
    if St in [libvlc_Playing, libvlc_Paused, libvlc_Buffering, libvlc_Opening] then
    begin
      var Path := '';
      if (FCurrentPlaylistIndex >= 0) and (FCurrentPlaylistIndex < FPlaylistPaths.Count) then
        Path := PlaylistMediaPath(FPlaylistPaths[FCurrentPlaylistIndex]);
      // Privacy: local files show their name; streams, IPTV and shares never do.
      if (Path <> '') and not Path.Contains('://') and not StartsStr('\', Path) and
        (Pos(':', Path) = 2) then Title := ChangeFileExt(ExtractFileName(Path), '')
      else Title := Translate('Watching a stream');
      if St = libvlc_Paused then State := Translate('Paused')
      else
      begin
        State := Translate('Playing');
        var T := libvlc_media_player_get_time(FMediaPlayer);
        if T >= 0 then Start := DateTimeToUnix(Now, False) - T div 1000;
      end;
    end;
  end;
  // Keep the elapsed counter stable: only resend start when it drifts (seek).
  if Start > 0 then
  begin
    if Abs(Start - FDiscordStart) <= 3 then Start := FDiscordStart else FDiscordStart := Start;
  end;
  FDiscord.Update(Title, State, Start);
end;
