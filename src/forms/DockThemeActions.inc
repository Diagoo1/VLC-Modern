// Control bar themes. Classic keeps the code in RepositionModernControls; the
// other themes reuse the same controls in their own arrangement.

const
  // Ready-made accent colours; -1 is the player's own light blue.
  AccentNames: array[0..8] of string = ('Light Blue', 'Violet', 'Green', 'Orange',
    'Rose', 'Amber', 'Cyan', 'Red', 'Custom Color...');
  AccentValues: array[0..8] of Integer = (-1, $00FA8BA7, $00A4D863, $00597AFF,
    $005E3FF4, $000B9EF5, $00EED322, $004444EF, -2);

procedure TFrmMain.FeatureAccentClick(Sender: TObject);
begin
  var Choice := AccentValues[(Sender as TMenuItem).Tag];
  if Choice = -2 then
  begin
    // A web colour code, asked for in the player's own dialog style.
    var C := ColorToRGB(DP_COLOR_ACCENT);
    var Value := Format('#%.2X%.2X%.2X', [GetRValue(C), GetGValue(C), GetBValue(C)]);
    if not PlayerInput(Translate('Accent Color'), Translate('Color code (for example #FF7A59):'), Value, True) then Exit;
    Value := Trim(Value);
    if Value.StartsWith('#') then Value := Value.Substring(1);
    var Number: Integer;
    if (Length(Value) <> 6) or not TryStrToInt('$' + Value, Number) or (Number < 0) then
    begin ShowOSD('Invalid color code'); Exit; end;
    Choice := RGB((Number shr 16) and $FF, (Number shr 8) and $FF, Number and $FF);
  end;
  (Sender as TMenuItem).Checked := True;
  FeatureWriteInt('AccentColor', Choice);
  ApplyPlayerAccent(Choice);
  if Assigned(lblAudioArtist) then lblAudioArtist.Font.Color := DP_COLOR_ACCENT;
  for var I := 0 to Screen.CustomFormCount - 1 do
    if Screen.CustomForms[I].HandleAllocated then
      RedrawWindow(Screen.CustomForms[I].Handle, nil, 0,
        RDW_INVALIDATE or RDW_ALLCHILDREN or RDW_FRAME);
end;

const
  DockMenuGroups = 5;
  DockMenuNames: array[0..DockMenuGroups - 1] of string =
    ('Icon Style', 'Button Shape', 'Button Background', 'Button Frame', 'Play Button');

function DockMenuChoices(Group: Integer): TArray<string>;
begin
  case Group of
    0: begin
         Result := ['Modern'];
         for var Family in IconFamilyNames do Result := Result + [Family];
       end;
    1: Result := ['Original', 'Circle', 'Rounded', 'Square'];
    2: Result := ['On hover', 'Always', 'No background'];
    3: Result := ['No frame', 'Thin frame'];
  else Result := ['Filled', 'Tinted', 'Outlined', 'Plain'];
  end;
end;

function DockMenuValue(Group: Integer): Integer;
begin
  case Group of
    0: Result := Ord(DockLook.Icons);
    1: Result := Ord(DockLook.Shape);
    2: Result := Ord(DockLook.Back);
    3: Result := Ord(DockLook.Frame);
  else Result := Ord(DockLook.Play);
  end;
end;

function TFrmMain.DockButtons: TArray<TModernVectorButton>;
begin
  Result := [btnMute, btnPrev, btnJumpBack, btnPlay, btnJumpFwd, btnNext, btnStop,
    btnSpeed, btnEqualizer, btnPlaylistToggle, btnFullscreen];
end;

procedure TFrmMain.LoadDockLook;
var Look: TDockLook; Style: Integer;
begin
  var Store := FeatureStore;
  try
    Style := EnsureRange(Store.ReadInteger(FeatureSettingsSection, 'DockStyle', 0), 0, Ord(High(TDockStyle)));
    Look.Icons := TDockIcons(EnsureRange(Store.ReadInteger(FeatureSettingsSection, 'DockIcons', 0), 0, Ord(High(TDockIcons))));
    Look.Shape := TDockShape(EnsureRange(Store.ReadInteger(FeatureSettingsSection, 'DockShape', 0), 0, Ord(High(TDockShape))));
    Look.Back := TDockBack(EnsureRange(Store.ReadInteger(FeatureSettingsSection, 'DockBack', 0), 0, Ord(High(TDockBack))));
    Look.Frame := Store.ReadInteger(FeatureSettingsSection, 'DockFrame', 0) = 1;
    Look.IconSize := EnsureRange(Store.ReadInteger(FeatureSettingsSection, 'DockIconSize', 1), 0, 2);
    Look.AccentIcons := Store.ReadInteger(FeatureSettingsSection, 'DockIconColor', 0) = 1;
    Look.Play := TDockPlay(EnsureRange(Store.ReadInteger(FeatureSettingsSection, 'DockPlay', 0), 0, Ord(High(TDockPlay))));
  finally Store.Free; end;
  SetDockLook(TDockStyle(Style), Look, False);
end;

procedure TFrmMain.SetDockLook(Style: TDockStyle; const Look: TDockLook; Save: Boolean);
begin
  if Save then
  begin
    var Store := FeatureStore;
    try
      Store.WriteInteger(FeatureSettingsSection, 'DockStyle', Ord(Style));
      Store.WriteInteger(FeatureSettingsSection, 'DockIcons', Ord(Look.Icons));
      Store.WriteInteger(FeatureSettingsSection, 'DockShape', Ord(Look.Shape));
      Store.WriteInteger(FeatureSettingsSection, 'DockBack', Ord(Look.Back));
      Store.WriteInteger(FeatureSettingsSection, 'DockFrame', Ord(Look.Frame));
      Store.WriteInteger(FeatureSettingsSection, 'DockIconSize', Look.IconSize);
      Store.WriteInteger(FeatureSettingsSection, 'DockIconColor', Ord(Look.AccentIcons));
      Store.WriteInteger(FeatureSettingsSection, 'DockPlay', Ord(Look.Play));
      Store.UpdateFile;
    finally Store.Free; end;
  end;
  DockLook := Look;
  if Style <> FDockStyle then
  begin
    FDockStyle := Style;
    ApplyDockStyle;
    RepositionModernControls;
    ApplyAudioChrome;
  end;
  if Assigned(cardBottomDock) then
    for var Button in DockButtons do Button.Invalidate;
  CheckDockLookMenu;
end;

procedure TFrmMain.CheckDockLookMenu;

  procedure Check(Menu: TMenuItem; Value: Integer);
  begin
    if (Menu <> nil) and (Value < Menu.Count) then Menu[Value].Checked := True;
  end;

begin
  Check(TMenuItem(FindComponent('DockStyleMenu')), Ord(FDockStyle));
  for var Group := 0 to DockMenuGroups - 1 do
    Check(TMenuItem(FindComponent('DockLookMenu' + IntToStr(Group))), DockMenuValue(Group));
end;

procedure TFrmMain.DockLookMenuClick(Sender: TObject);
begin
  var Look := DockLook;
  var Value := (Sender as TMenuItem).Tag mod 100;
  case (Sender as TMenuItem).Tag div 100 of
    0: Look.Icons := TDockIcons(Value);
    1: Look.Shape := TDockShape(Value);
    2: Look.Back := TDockBack(Value);
    3: Look.Frame := Value = 1;
    4: Look.Play := TDockPlay(Value);
  end;
  SetDockLook(FDockStyle, Look, True);
end;

procedure TFrmMain.CustomizeDockClick(Sender: TObject);
begin
  ShowPreferences(False, True);
end;

procedure TFrmMain.InstallDockThemes;
begin
  FDockStyle := TDockStyle(EnsureRange(FeatureReadInt('DockStyle', 0), 0, Ord(High(TDockStyle))));
  if Assigned(cardBottomDock) then cardBottomDock.OnDecorate := DecorateDock;
  if Assigned(modernSeekBar) then modernSeekBar.OnMoved := DockProgressMoved;
  if Assigned(lblTimeDisplay) then lblTimeDisplay.OnLiveChanged := DockLiveChanged;
  if Assigned(mnuView) then
  begin
    var Menu := NewFeatureItem(Self, 'Control Bar', 0, nil);
    Menu.Name := 'DockStyleMenu';
    mnuView.Add(Menu);
    for var Style := Low(TDockStyle) to High(TDockStyle) do
    begin
      var Item := NewFeatureItem(Self, DockStyleNames[Style], 0, FeatureDockStyleClick);
      Item.Tag := Ord(Style); Item.RadioItem := True; Item.GroupIndex := 80;
      Item.Checked := Style = FDockStyle;
      Menu.Add(Item);
    end;
    // Icons first, then everything else about the buttons one level deeper.
    var ButtonsMenu := NewFeatureItem(Self, 'Control Bar Buttons', 0, nil);
    for var Group := 0 to DockMenuGroups - 1 do
    begin
      var Sub := NewFeatureItem(Self, DockMenuNames[Group], 0, nil);
      Sub.Name := 'DockLookMenu' + IntToStr(Group);
      var Choices := DockMenuChoices(Group);
      for var I := 0 to High(Choices) do
      begin
        var Item := NewFeatureItem(Self, Choices[I], Group * 100 + I, DockLookMenuClick);
        Item.RadioItem := True; Item.GroupIndex := 82 + Group;
        Sub.Add(Item);
      end;
      if Group = 0 then mnuView.Add(Sub) else ButtonsMenu.Add(Sub);
    end;
    ButtonsMenu.Add(NewFeatureItem(Self, 'Customize Control Bar...', 0, CustomizeDockClick));
    mnuView.Add(ButtonsMenu);
    var Accents := NewFeatureItem(Self, 'Accent Color', 0, nil);
    mnuView.Add(Accents);
    var Saved := FeatureReadInt('AccentColor', -1);
    var Current := High(AccentValues); // a colour not in the list is a custom one
    for var I := 0 to High(AccentValues) - 1 do
      if AccentValues[I] = Saved then Current := I;
    for var I := 0 to High(AccentValues) do
    begin
      var Item := NewFeatureItem(Self, AccentNames[I], 0, FeatureAccentClick);
      Item.Tag := I; Item.RadioItem := True; Item.GroupIndex := 81;
      Item.Checked := I = Current;
      Accents.Add(Item);
    end;
  end;
  LoadDockLook;
  ApplyDockStyle;
  var Saved := FeatureStore; // what the owner hid stays hidden the next time
  try
    if pnlMenuBar <> nil then pnlMenuBar.Visible := Saved.ReadBool('Interface', 'ShowMenuBar', True);
    if btnMenuIPTV <> nil then btnMenuIPTV.Visible := Saved.ReadBool('Interface', 'ShowLiveTVBtn', True);
  finally Saved.Free; end;
  // A saved theme must lay out once the window has finished building.
  if FDockStyle <> dsClassic then
    TThread.ForceQueue(nil,
      procedure
      begin
        if FClosing then Exit;
        ApplyDockStyle;
        RepositionModernControls;
      end);
end;

procedure TFrmMain.FeatureDockStyleClick(Sender: TObject);
begin
  FDockStyle := TDockStyle((Sender as TMenuItem).Tag);
  (Sender as TMenuItem).Checked := True;
  FeatureWriteInt('DockStyle', Ord(FDockStyle));
  ApplyDockStyle;
  RepositionModernControls;
  ApplyAudioChrome;
  if Assigned(cardBottomDock) then cardBottomDock.Invalidate;
end;

procedure TFrmMain.DockLiveChanged(Sender: TObject);
begin
  if FDockStyle <> dsClassic then RepositionModernControls;
end;

// The title for the bars that show one. Never a stream address: it can carry
// the owner's account name and password.
function TFrmMain.DockTitle: string;
begin
  if FDockSampling then Exit(Translate('Preview'));
  Result := FPlatformMedia.Title;
  // A song shows the name from its tags, like the audio card.
  if (Result = '') and FIsAudioOnly and Assigned(lblAudioTitle) then Result := lblAudioTitle.Caption;
  if (Result = '') and not FCurrentFile.Contains('://') then
    Result := ChangeFileExt(ExtractFileName(FCurrentFile), '');
end;

// Text drawn on the card itself is repainted only when it would read differently.
procedure TFrmMain.DockProgressMoved(Sender: TObject);
begin
  if not (FDockStyle in [dsEndTimes, dsGroups, dsFill, dsBigPlay]) or not Assigned(cardBottomDock) then Exit;
  var Shown := DockClock(Round(modernSeekBar.Position * modernSeekBar.TotalTimeMs)) + '/' +
    DockClock(modernSeekBar.TotalTimeMs) + DockTitle;
  if FDockStyle = dsFill then Shown := Shown + IntToStr(Round(modernSeekBar.Shown * cardBottomDock.Width));
  if Shown = FDockShown then Exit;
  FDockShown := Shown;
  cardBottomDock.Invalidate;
end;

// What changes only when the theme changes: accents, and putting back every
// control the previous theme had hidden.
procedure TFrmMain.ApplyDockStyle;
begin
  if not Assigned(cardBottomDock) or not Assigned(modernSeekBar) then Exit;
  modernSeekBar.DockStyle := FDockStyle;
  modernSeekBar.Height := MulDiv(DockSeekHeights[FDockStyle], CurrentPPI, 96);
  // Classic restores the player's own visibility rules.
  for var Control in TArray<TControl>.Create(modernSeekBar, lblTimeDisplay, btnMute,
    modernVolumeSlider, lblVolPctDisplay, btnPrev, btnJumpBack, btnPlay, btnJumpFwd,
    btnNext, btnStop, btnSpeed, btnEqualizer, btnPlaylistToggle, btnFullscreen) do
    Control.Visible := True;
  btnPrev.Visible := mnuAdvancedControls.Checked;
  btnNext.Visible := mnuAdvancedControls.Checked;
  var Ini := FeatureStore;
  try
    lblTimeDisplay.Visible := Ini.ReadBool('Interface', 'ShowTime', True);
    btnSpeed.Visible := Ini.ReadBool('Interface', 'ShowSpeedBtn', True);
    btnEqualizer.Visible := Ini.ReadBool('Interface', 'ShowEqualizerBtn', True);
    modernSeekBar.Visible := Ini.ReadBool('Interface', 'ShowSeekBar', True);
    btnPlaylistToggle.Visible := Ini.ReadBool('Interface', 'ShowPlaylistBtn', True);
    btnFullscreen.Visible := Ini.ReadBool('Interface', 'ShowFullscreenBtn', True);
  finally Ini.Free; end;
  cardBottomDock.CardColor := DP_COLOR_SURFACE;
  cardBottomDock.BorderColor := DP_COLOR_BORDER;
  // The capsule itself is the progress line.
  if FDockStyle = dsFill then modernSeekBar.Visible := False;
  // The cinema bar has a plain play button instead of the filled circle.
  btnPlay.IsAccent := FDockStyle <> dsCinematic;
end;

procedure TFrmMain.LayoutDockClassic(DockW: Integer);

  function Px(Value: Integer): Integer;
  begin Result := MulDiv(Value, CurrentPPI, 96); end;

  procedure Place(Control: TControl; X, Y, W, H: Integer);
  begin Control.SetBounds(Px(X), Px(Y), Px(W), Px(H)); end;

  procedure PlaceMirrored(Control: TControl; X, Y, W, H: Integer);
  begin
    if PlayerIsArabic then PlaceLocalized(Control, Px(X), Px(Y), Px(W), Px(H))
    else Place(Control, X, Y, W, H);
  end;

begin
  // The clock grows with hours / remaining mode; the seek bar yields the
  // space so they never overlap (01:02:55 / 01:52:46 was clipped).
  var ClockW := Max(120, MulDiv(lblTimeDisplay.RequiredWidth, 96, CurrentPPI));
  if not FDockSampling then FTimeLabelW := ClockW;
  PlaceMirrored(modernSeekBar, 14, 7, Max(1, DockW - ClockW - 34), 24);
  PlaceMirrored(lblTimeDisplay, DockW - ClockW - 14, 9, ClockW, 20);

  PlaceMirrored(btnMute, 14, 34, 36, 36);
  PlaceMirrored(modernVolumeSlider, 54, 40, 80, 24);
  PlaceMirrored(lblVolPctDisplay, 138, 43, 36, 18);

  var StartX := DockW div 2 - 128;
  Place(btnPrev, StartX, 34, 36, 36);
  Place(btnJumpBack, StartX + 42, 34, 36, 36);
  btnPlay.HaloRoom := Px(5);
  Place(btnPlay, StartX + 84 - 5, 29 - 5, 46 + 10, 46 + 10);
  Place(btnJumpFwd, StartX + 136, 34, 36, 36);
  Place(btnNext, StartX + 178, 34, 36, 36);
  Place(btnStop, StartX + 220, 34, 36, 36);

  PlaceMirrored(btnFullscreen, DockW - 46, 34, 36, 36);
  PlaceMirrored(btnPlaylistToggle, DockW - 88, 34, 36, 36);
  PlaceMirrored(btnEqualizer, DockW - 130, 34, 36, 36);
  PlaceMirrored(btnSpeed, DockW - 172, 34, 36, 36);
end;

// The bar and its sample trade places, so the sample is arranged and painted
// by the very code of the bar. Always called in pairs.
procedure TFrmMain.SwapDockSample;
begin
  var Parts: TDockParts;
  Parts.Card := cardBottomDock; Parts.Seek := modernSeekBar; Parts.Time := lblTimeDisplay;
  Parts.Volume := modernVolumeSlider; Parts.Percent := lblVolPctDisplay;
  var Buttons := DockButtons;
  for var I := 0 to High(Buttons) do Parts.Buttons[I] := Buttons[I];
  cardBottomDock := FDockSample.Card; modernSeekBar := FDockSample.Seek; lblTimeDisplay := FDockSample.Time;
  modernVolumeSlider := FDockSample.Volume; lblVolPctDisplay := FDockSample.Percent;
  btnMute := FDockSample.Buttons[0]; btnPrev := FDockSample.Buttons[1]; btnJumpBack := FDockSample.Buttons[2];
  btnPlay := FDockSample.Buttons[3]; btnJumpFwd := FDockSample.Buttons[4]; btnNext := FDockSample.Buttons[5];
  btnStop := FDockSample.Buttons[6]; btnSpeed := FDockSample.Buttons[7]; btnEqualizer := FDockSample.Buttons[8];
  btnPlaylistToggle := FDockSample.Buttons[9]; btnFullscreen := FDockSample.Buttons[10];
  FDockSample := Parts;
  FDockSampling := not FDockSampling;
end;

procedure TFrmMain.CreateDockSample(Parent: TWinControl);
begin
  var Sample := Default(TDockParts);
  Sample.Card := TModernCardPanel.Create(Parent);
  Sample.Card.Parent := Parent;
  Sample.Card.OnDecorate := DecorateDockSample;
  Sample.Seek := TModernSeekBar.Create(Parent);
  Sample.Seek.Parent := Sample.Card;
  Sample.Seek.TotalTimeMs := 6512000;
  Sample.Seek.Buffered := 0.5;
  Sample.Seek.Position := 0.35;
  Sample.Time := TPlaybackTimeLabel.Create(Parent);
  Sample.Time.Parent := Sample.Card;
  Sample.Time.AutoSize := False;
  Sample.Time.Transparent := True;
  Sample.Time.Caption := '00:37:59 / 01:48:32';
  Sample.Volume := TModernVolumeSlider.Create(Parent);
  Sample.Volume.Parent := Sample.Card;
  Sample.Volume.Volume := 100;
  Sample.Percent := TLabel.Create(Parent);
  Sample.Percent.Parent := Sample.Card;
  Sample.Percent.Transparent := True;
  Sample.Percent.Caption := '100%';
  var Real := DockButtons;
  for var I := 0 to High(Real) do
  begin
    var Button := TModernVectorButton.Create(Parent);
    Button.Parent := Sample.Card;
    Button.IconKind := Real[I].IconKind;
    Button.BadgeText := Real[I].BadgeText;
    Button.CornerRadius := Real[I].CornerRadius;
    Button.IsCircular := Real[I].IsCircular;
    Button.IsAccent := Real[I].IsAccent;
    Button.HaloRoom := Real[I].HaloRoom;
    Button.DockButton := True;
    Sample.Buttons[I] := Button;
  end;
  Sample.Buttons[3].IconKind := ikPlay;
  FDockSample := Sample;
end;

procedure TFrmMain.LayoutDockSample(const Area: TRect);
begin
  if FDockSample.Card = nil then Exit;
  var High := MulDiv(DockStyleHeights[FDockStyle] - 12, CurrentPPI, 96);
  FDockSample.Card.SetBounds(Area.Left, Area.Top + (Area.Height - High) div 2, Area.Width, High);
  FDockSample.Time.Font.Assign(lblTimeDisplay.Font);
  FDockSample.Time.Alignment := lblTimeDisplay.Alignment;
  FDockSample.Time.Layout := lblTimeDisplay.Layout;
  FDockSample.Percent.Font.Assign(lblVolPctDisplay.Font);
  FDockSample.Percent.Alignment := lblVolPctDisplay.Alignment;
  var Full := FIsFullscreen;
  FIsFullscreen := False;
  SwapDockSample;
  try
    ApplyDockStyle;
    cardBottomDock.CornerRadius := 14;
    if FDockStyle = dsChapters then modernSeekBar.Markers := [0.18, 0.42, 0.71]
    else modernSeekBar.Markers := nil;
    var DockW := MulDiv(Area.Width, 96, CurrentPPI);
    if FDockStyle = dsClassic then LayoutDockClassic(DockW) else LayoutDockTheme(DockW);
    cardBottomDock.Invalidate;
  finally
    SwapDockSample;
    FIsFullscreen := Full;
  end;
end;

procedure TFrmMain.DecorateDockSample(Sender: TObject; Canvas: TCanvas);
begin
  if Sender <> FDockSample.Card then Exit;
  SwapDockSample;
  try DecorateDock(Sender, Canvas);
  finally SwapDockSample; end;
end;

procedure TFrmMain.LayoutDockTheme(DockW: Integer);
var
  CardH: Integer;

  procedure Put(Control: TControl; X, Y, W, H: Integer);
  begin
    var PX := MulDiv(X, CurrentPPI, 96);
    var PW := MulDiv(W, CurrentPPI, 96);
    if PlayerIsArabic then PX := MulDiv(DockW - X - W, CurrentPPI, 96);
    Control.SetBounds(PX, MulDiv(Y, CurrentPPI, 96), PW, MulDiv(H, CurrentPPI, 96));
    Control.Visible := True;
  end;

  // Transport buttons keep their left-to-right order in every language.
  procedure PutTransport(Control: TControl; X, Y, Size: Integer);
  begin
    Control.SetBounds(MulDiv(X, CurrentPPI, 96), MulDiv(Y, CurrentPPI, 96),
      MulDiv(Size, CurrentPPI, 96), MulDiv(Size, CurrentPPI, 96));
    if Control = btnPlay then
    begin
      var Halo := btnPlay.HaloRoom;
      Control.SetBounds(Control.Left - Halo, Control.Top - Halo, Control.Width + 2 * Halo, Control.Height + 2 * Halo);
    end;
    Control.Visible := True;
  end;

  procedure Hide(const Controls: array of TControl);
  begin
    for var Control in Controls do Control.Visible := False;
  end;

  // Previous, play, next around Centre.
  procedure Transport(Centre, Top, PlaySize: Integer);
  begin
    PutTransport(btnPrev, Centre - PlaySize div 2 - 38, Top + (PlaySize - 32) div 2, 32);
    PutTransport(btnPlay, Centre - PlaySize div 2, Top, PlaySize);
    PutTransport(btnNext, Centre + PlaySize div 2 + 6, Top + (PlaySize - 32) div 2, 32);
  end;

  // Mute and, where it fits, the volume slider; returns the width used.
  function Volume(X, Top, Room: Integer): Integer;
  begin
    Put(btnMute, X, Top, 32, 32);
    Result := 32;
    if Room >= 100 then
    begin
      Put(modernVolumeSlider, X + 34, Top + 4, 66, 24);
      Result := 100;
    end
    else modernVolumeSlider.Visible := False;
  end;

  // Playlist and fullscreen at the far end; returns where they start.
  function Tools(Top: Integer): Integer;
  begin
    Put(btnFullscreen, DockW - 42, Top, 32, 32);
    Put(btnPlaylistToggle, DockW - 76, Top, 32, 32);
    Result := DockW - 76;
  end;

begin
  CardH := DockStyleHeights[FDockStyle] - 12;
  // Buttons the themed bars leave to the menus and keyboard.
  Hide([btnStop, btnJumpBack, btnJumpFwd, btnSpeed, btnEqualizer, lblVolPctDisplay]);
  cardBottomDock.CardColor := DP_COLOR_SURFACE;
  cardBottomDock.BorderColor := DP_COLOR_BORDER;
  cardBottomDock.CornerRadius := 14;
  case FDockStyle of
    dsSingleLine: cardBottomDock.CornerRadius := 25;
    dsFill: cardBottomDock.CornerRadius := 30;
    dsBigPlay: cardBottomDock.CornerRadius := 46;
  end;
  // Cinema and islands have no card around them.
  if (FDockStyle in [dsCinematic, dsIslands]) and (cardBottomDock.Parent is TPanel) then
  begin
    cardBottomDock.CardColor := TPanel(cardBottomDock.Parent).Color;
    cardBottomDock.BorderColor := cardBottomDock.CardColor;
  end;
  if FIsFullscreen then cardBottomDock.CornerRadius := 0;
  modernSeekBar.TextColour := DP_COLOR_TEXT;
  modernSeekBar.TrackColour := DP_COLOR_HOVER;
  modernSeekBar.RightToLeft := PlayerIsArabic;
  modernSeekBar.FontName := PlayerUIFont;
  var Clock := Max(96, MulDiv(lblTimeDisplay.RequiredWidth, 96, CurrentPPI));
  var SeekH := DockSeekHeights[FDockStyle];

  FDockShown := '';
  case FDockStyle of
    dsEndTimes, dsGroups:
      begin
        // The two times are painted by DecorateDock, one at each end.
        var Side := Max(64, Clock div 2 + 16);
        Put(modernSeekBar, Side, 7, DockW - Side * 2, SeekH);
        var Top := CardH - 46;
        if FDockStyle = dsGroups then Top := CardH - 47;
        // The outer pills keep the same distance from both card edges.
        var Edge := 18;
        if FDockStyle = dsGroups then Edge := 22;
        var Used := Volume(Edge, Top + 1, DockW div 2 - 90);
        Transport(DockW div 2, Top, 34);
        Tools(Top + 1);
        if FDockStyle = dsGroups then
        begin
          Put(btnFullscreen, DockW - Edge - 32, Top + 1, 32, 32);
          Put(btnPlaylistToggle, DockW - Edge - 66, Top + 1, 32, 32);
        end;
        lblTimeDisplay.Visible := False;
        if lblTimeDisplay.IsLive then Put(lblTimeDisplay, DockW - Clock - 90, Top + 7, Clock, 20);
        if Used = 0 then modernVolumeSlider.Visible := False;
      end;
    dsFill:
      begin
        var Top := (CardH - 34) div 2;
        var X := 14; if PlayerIsArabic then X := DockW - 48;
        PutTransport(btnPlay, X, Top, 34);
        X := 54; if PlayerIsArabic then X := DockW - 86;
        PutTransport(btnNext, X, Top + 1, 32);
        btnPrev.Visible := False;
        Put(lblTimeDisplay, 96, Top + 7, Clock, 20);
        var Finish := Tools(Top + 1) - 4;
        if Volume(Finish - 108, Top + 1, DockW - Clock - 300) = 0 then modernVolumeSlider.Visible := False;
      end;
    dsBigPlay:
      begin
        var X := 16; if PlayerIsArabic then X := DockW - 82;
        PutTransport(btnPlay, X, 17, 66);
        X := 96; if PlayerIsArabic then X := DockW - 164;
        PutTransport(btnPrev, X, 60, 32);
        PutTransport(btnNext, X + 36, 60, 32);
        Put(lblTimeDisplay, DockW - Clock - 40, 13, Clock, 20);
        Put(modernSeekBar, 86, 34, DockW - 118, SeekH);
        Put(btnFullscreen, DockW - 72, 60, 32, 32);
        Put(btnPlaylistToggle, DockW - 106, 60, 32, 32);
        if Volume(DockW - 214, 60, 100) = 0 then modernVolumeSlider.Visible := False;
      end;
    dsCinematic:
      begin
        Put(modernSeekBar, 4, 4, DockW - 8, SeekH);
        var Top := CardH - 44;
        PutTransport(btnPlay, 8, Top, 32);
        if PlayerIsArabic then PutTransport(btnPlay, DockW - 40, Top, 32);
        Put(btnNext, 42, Top, 32, 32);
        btnPrev.Visible := False;
        var Used := Volume(76, Top, DockW - 76 - Clock - 90);
        Put(lblTimeDisplay, 84 + Used, Top + 7, Clock, 20);
        Tools(Top);
      end;
    dsIslands:
      begin
        Put(modernSeekBar, 8, 4, DockW - Clock - 24, SeekH);
        Put(lblTimeDisplay, DockW - Clock - 12, 6, Clock, 20);
        var Top := CardH - 50;
        Put(btnFullscreen, 18, Top + 3, 32, 32);
        Put(btnPlaylistToggle, 52, Top + 3, 32, 32);
        Transport(DockW div 2, Top + 2, 34);
        var Room := DockW - (DockW div 2 + 80) - 20;
        // The speaker comes before its slider, as in every other bar.
        if Room >= 100 then
        begin
          Put(btnMute, DockW - 118, Top + 3, 32, 32);
          Put(modernVolumeSlider, DockW - 84, Top + 7, 66, 24);
        end
        else
        begin
          Put(btnMute, DockW - 50, Top + 3, 32, 32);
          modernVolumeSlider.Visible := False;
        end;
      end;
    dsSingleLine:
      begin
        var Top := (CardH - 32) div 2;
        PutTransport(btnPlay, 10, Top, 32);
        if PlayerIsArabic then PutTransport(btnPlay, DockW - 42, Top, 32);
        Put(btnNext, 44, Top, 32, 32);
        btnPrev.Visible := False;
        var Finish := Tools(Top) - 4;
        if DockW >= 620 then
        begin
          Put(modernVolumeSlider, Finish - 66, Top + 4, 62, 24);
          Dec(Finish, 68);
        end
        else modernVolumeSlider.Visible := False;
        Put(btnMute, Finish - 32, Top, 32, 32);
        Dec(Finish, 38);
        Put(lblTimeDisplay, Finish - Clock, Top + 6, Clock, 20);
        Put(modernSeekBar, 80, Top + 4, Max(1, Finish - Clock - 86), SeekH);
      end;
  else
    begin
      // Bar across the top, controls below it.
      // A live stream has no times to draw inside the bar; its status needs the label.
      var Live := lblTimeDisplay.IsLive;
      var TimeInBar := (FDockStyle = dsThickBar) and not Live;
      var TimeBeside := Live or (FDockStyle in [dsRuler, dsChapters, dsSegmented, dsDots, dsFloatingTime]);
      // Same breathing room above the bar, under it and below the buttons:
      // the offset follows how tall each bar is actually drawn.
      var SeekY := 10;
      case FDockStyle of
        dsChapters: SeekY := 8;
        dsDots: SeekY := 7;
        dsSegmented: SeekY := 6;
      end;
      Put(modernSeekBar, 8, SeekY, DockW - 16, SeekH);
      var Top := CardH - 46;
      var Used := Volume(10, Top, DockW div 2 - 80);
      Transport(DockW div 2, Top, 34);
      var Finish := Tools(Top + 1);
      lblTimeDisplay.Visible := False;
      if TimeBeside and not TimeInBar and (Finish - Clock - 8 > DockW div 2 + 62) then
        Put(lblTimeDisplay, Finish - Clock - 8, Top + 7, Clock, 20);
      if Used = 0 then modernVolumeSlider.Visible := False;
    end;
  end;
end;

// Shapes that belong to the bar itself: the islands.
procedure TFrmMain.DecorateDock(Sender: TObject; Canvas: TCanvas);

  function Around(First, Last: TControl): TRect;
  begin
    Result := First.BoundsRect;
    UnionRect(Result, Result, Last.BoundsRect);
    InflateRect(Result, MulDiv(8, CurrentPPI, 96), MulDiv(3, CurrentPPI, 96));
  end;

  function Px(Value: Integer): Integer;
  begin Result := MulDiv(Value, CurrentPPI, 96); end;

  procedure Write(const Value: string; const Area: TRect; Colour: TColor; Size: Integer; Flags: Cardinal; Bold: Boolean);
  begin
    if (Value = '') or (Area.Width < Px(24)) then Exit;
    Canvas.Brush.Style := bsClear;
    Canvas.Font.Name := PlayerUIFont;
    Canvas.Font.Size := Size;
    if Bold then Canvas.Font.Style := [fsBold] else Canvas.Font.Style := [];
    Canvas.Font.Color := Colour;
    var R := Area;
    DrawText(Canvas.Handle, PChar(Value), -1, R, Flags or DT_SINGLELINE or DT_VCENTER or DT_END_ELLIPSIS or DT_NOPREFIX);
    Canvas.Brush.Style := bsSolid;
  end;

  // Mirrored for Arabic, like the controls.
  function Area(X, Y, W, H: Integer): TRect;
  begin
    if PlayerIsArabic then X := MulDiv(cardBottomDock.Width, 96, CurrentPPI) - X - W;
    Result := Rect(Px(X), Px(Y), Px(X + W), Px(Y + H));
  end;

  function Argb(Colour: TColor; Alpha: Byte): Cardinal;
  begin
    var C := ColorToRGB(Colour);
    Result := MakeColor(Alpha, GetRValue(C), GetGValue(C), GetBValue(C));
  end;

begin
  if not (FDockStyle in [dsIslands, dsEndTimes, dsGroups, dsFill, dsBigPlay]) then Exit;
  var DockW := MulDiv(cardBottomDock.Width, 96, CurrentPPI);
  if (FDockStyle in [dsEndTimes, dsGroups]) and not lblTimeDisplay.IsLive and (modernSeekBar.TotalTimeMs > 0) then
  begin
    var Mid := modernSeekBar.Top + modernSeekBar.Height div 2;
    var Wide := modernSeekBar.Left;
    Write(DockClock(Round(modernSeekBar.Position * modernSeekBar.TotalTimeMs)),
      Rect(0, Mid - Px(10), Wide, Mid + Px(10)), DP_COLOR_MUTED, 9, DT_CENTER, False);
    Write(DockClock(modernSeekBar.TotalTimeMs),
      Rect(modernSeekBar.BoundsRect.Right, Mid - Px(10), cardBottomDock.Width, Mid + Px(10)), DP_COLOR_MUTED, 9, DT_CENTER, False);
  end;
  var Align: Cardinal := DT_LEFT;
  if PlayerIsArabic then Align := DT_RIGHT or DT_RTLREADING;
  if FDockStyle = dsEndTimes then Exit;
  if FDockStyle = dsBigPlay then
  begin
    Write(DockTitle, Area(96, 12, DockW - 150 - MulDiv(lblTimeDisplay.RequiredWidth, 96, CurrentPPI), 22),
      DP_COLOR_TEXT, 10, Align, True);
    Exit;
  end;
  if FDockStyle = dsFill then
  begin
    if modernSeekBar.TotalTimeMs <= 0 then Exit;
    var Paint := TGPGraphics.Create(Canvas.Handle);
    var Shape := RoundedShape(Rect(1, 1, cardBottomDock.Width - 1, cardBottomDock.Height - 1),
      Min(Px(30), (cardBottomDock.Height - 2) div 2));
    var Tint := TGPSolidBrush.Create(Argb(DP_COLOR_ACCENT, 46));
    var Edge := TGPSolidBrush.Create(Argb(DP_COLOR_ACCENT, 255));
    try
      Paint.SetSmoothingMode(SmoothingModeAntiAlias); Paint.SetSmoothingMode(SmoothingModeAntiAlias8x8);
      var Done: Single := cardBottomDock.Width * modernSeekBar.Shown;
      Paint.SetClip(Shape);
      Paint.FillRectangle(Tint, 0.0, 0.0, Done, cardBottomDock.Height * 1.0);
      Paint.FillRectangle(Edge, Done - Px(3), Px(8) * 1.0, Px(3) * 1.0, (cardBottomDock.Height - Px(16)) * 1.0);
    finally Edge.Free; Tint.Free; Shape.Free; Paint.Free; end;
    Exit;
  end;
  var G := TGPGraphics.Create(Canvas.Handle);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    var C := ColorToRGB(DP_COLOR_ELEVATED);
    var Brush := TGPSolidBrush.Create(MakeColor(GetRValue(C), GetGValue(C), GetBValue(C)));
    try
      var VolumeEnd: TControl := btnMute;
      var VolumeStart: TControl := btnMute;
      if modernVolumeSlider.Visible then VolumeStart := modernVolumeSlider;
      for var R in TArray<TRect>.Create(Around(btnFullscreen, btnPlaylistToggle),
        Around(btnPrev, btnNext), Around(VolumeStart, VolumeEnd)) do
      begin
        var Box := R;
        Box.Top := btnPlay.Top + btnPlay.HaloRoom - MulDiv(3, CurrentPPI, 96);
        Box.Bottom := btnPlay.BoundsRect.Bottom - btnPlay.HaloRoom + MulDiv(3, CurrentPPI, 96);
        var Path := TGPGraphicsPath.Create;
        try
          var D: Single := Box.Height;
          Path.AddArc(Box.Left, Box.Top, D, D, 90, 180);
          Path.AddArc(Box.Right - D, Box.Top, D, D, 270, 180);
          Path.CloseFigure;
          G.FillPath(Brush, Path);
        finally Path.Free; end;
      end;
    finally Brush.Free; end;
  finally G.Free; end;
end;

// Fill Capsule has no progress line: a press or drag on the card seeks.
procedure TFrmMain.DockFillSeek(X: Integer);
begin
  if (modernSeekBar.TotalTimeMs <= 0) or (cardBottomDock.Width <= 0) then Exit;
  var Target: Single := EnsureRange(X / cardBottomDock.Width, 0.0, 1.0);
  modernSeekBar.Position := Target;
  OnModernSeek(modernSeekBar, Target);
end;

// The capsule has no seek bar control, so the card itself drives the preview.
procedure TFrmMain.DockFillHover(X: Integer);
begin
  if (modernSeekBar.TotalTimeMs <= 0) or (cardBottomDock.Width <= 0) then Exit;
  OnSeekBarHover(cardBottomDock, EnsureRange(X / cardBottomDock.Width, 0.0, 1.0),
    cardBottomDock.ClientToScreen(Point(X, 0)));
end;

procedure TFrmMain.OnDockMouseLeave(Sender: TObject);
begin
  if FDockStyle = dsFill then OnSeekBarLeave(Sender);
end;
