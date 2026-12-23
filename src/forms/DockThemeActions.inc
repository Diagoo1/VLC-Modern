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

procedure TFrmMain.InstallDockThemes;
begin
  FDockStyle := TDockStyle(EnsureRange(FeatureReadInt('DockStyle', 0), 0, Ord(High(TDockStyle))));
  if Assigned(cardBottomDock) then cardBottomDock.OnDecorate := DecorateDock;
  if Assigned(modernSeekBar) then modernSeekBar.OnMoved := DockProgressMoved;
  if Assigned(lblTimeDisplay) then lblTimeDisplay.OnLiveChanged := DockLiveChanged;
  if Assigned(mnuView) then
  begin
    var Menu := NewFeatureItem(Self, 'Control Bar', 0, nil);
    mnuView.Add(Menu);
    for var Style := Low(TDockStyle) to High(TDockStyle) do
    begin
      var Item := NewFeatureItem(Self, DockStyleNames[Style], 0, FeatureDockStyleClick);
      Item.Tag := Ord(Style); Item.RadioItem := True; Item.GroupIndex := 80;
      Item.Checked := Style = FDockStyle;
      Menu.Add(Item);
    end;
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
  ApplyDockStyle;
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
  if FDockStyle = dsFill then Shown := Shown + IntToStr(Round(modernSeekBar.Position * cardBottomDock.Width));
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
  finally Ini.Free; end;
  cardBottomDock.CardColor := DP_COLOR_SURFACE;
  cardBottomDock.BorderColor := DP_COLOR_BORDER;
  // The capsule itself is the progress line.
  if FDockStyle = dsFill then modernSeekBar.Visible := False;
  // The cinema bar has a plain play button instead of the filled circle.
  btnPlay.IsAccent := FDockStyle <> dsCinematic;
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

function RoundedShape(const R: TRect; Radius: Integer): TGPGraphicsPath;
begin
  var D := Min(Radius * 2, Min(R.Width, R.Height));
  Result := TGPGraphicsPath.Create;
  Result.AddArc(R.Left, R.Top, D, D, 180, 90);
  Result.AddArc(R.Right - D, R.Top, D, D, 270, 90);
  Result.AddArc(R.Right - D, R.Bottom - D, D, D, 0, 90);
  Result.AddArc(R.Left, R.Bottom - D, D, D, 90, 90);
  Result.CloseFigure;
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
      Paint.SetSmoothingMode(SmoothingModeAntiAlias);
      var Done: Single := cardBottomDock.Width * modernSeekBar.Position;
      Paint.SetClip(Shape);
      Paint.FillRectangle(Tint, 0.0, 0.0, Done, cardBottomDock.Height * 1.0);
      Paint.FillRectangle(Edge, Done - Px(3), Px(8) * 1.0, Px(3) * 1.0, (cardBottomDock.Height - Px(16)) * 1.0);
    finally Edge.Free; Tint.Free; Shape.Free; Paint.Free; end;
    Exit;
  end;
  var G := TGPGraphics.Create(Canvas.Handle);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias);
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
        Box.Top := btnPlay.Top - MulDiv(3, CurrentPPI, 96);
        Box.Bottom := btnPlay.BoundsRect.Bottom + MulDiv(3, CurrentPPI, 96);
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
