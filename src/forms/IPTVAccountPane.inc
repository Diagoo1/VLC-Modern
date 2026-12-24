{ The account as a page of the library: whose source is open, what it holds,
  and the other saved profiles one press away. }

// The saved profile the open source belongs to, by its address and account.
function TFrmIPTV.OpenProfileID(out Kind: Integer): string;
begin
  Kind := 0;
  if rbStalkerMac.Checked then Kind := 1
  else if rbM3UUrl.Checked then Kind := 2
  else if rbLocalFile.Checked then Kind := 3
  else if rbDemo.Checked then Kind := 4;
  Result := THashSHA2.GetHashString(ProfileKinds[Kind]+#10+Trim(edtServerUrl.Text)+#10+Trim(edtUsernameOrMac.Text));
end;

constructor TAccountPane.CreatePage(Surface: TIPTVStudioSurface);

  function Press(const Words: string; Glyph: TUiGlyph; Action: TNotifyEvent): TPlayerTextButton;
  begin
    Result := TPlayerTextButton.Create(Self);
    Result.Parent := Self;
    Result.Caption := Translate(Words);
    Result.UseGlyph(Glyph);
    Result.OnClick := Action;
    PutOnCard(Result);
  end;

begin
  inherited Create(Surface);
  FSurface := Surface;
  FHost := Surface.FHost;
  ControlStyle := ControlStyle+[csOpaque];
  FHotFact := -1;
  FBuffer := TBitmap.Create;
  FStore := TAppSettings.Create(FHost.GetIniPath);
  FProfiles := TStringList.Create;
  FMenu := TPopupMenu.Create(Self);
  var Item := TMenuItem.Create(FMenu);
  Item.Caption := Translate('Edit profile');
  Item.OnClick := EditProfile;
  FMenu.Items.Add(Item);
  Item := TMenuItem.Create(FMenu);
  Item.Caption := Translate('Delete profile');
  Item.OnClick := DeleteProfile;
  FMenu.Items.Add(Item);
  Parent := Surface;
  FBoard := TProfileBoard.Create(Self);
  FBoard.Parent := Self;
  FBoard.FOnOpen := Choose;
  FBoard.FOnDots := ShowDots;
  FEdit := Press('Edit profile',ugEdit,EditOpen);
  FSettings := Press('Connection settings',ugOptions,OpenSettings);
  FPin := TPageCard.Create(Self);
  FPin.Parent := Self;
  FPin.Tell(ugPin,Translate('Open this profile automatically'),Translate('Next time it opens without asking.'));
  FAuto := TPlayerCheckBox.Create(Self);
  FAuto.Parent := Self;
  FAuto.Caption := '';
  PutOnCard(FAuto);
  FPin.Switch := FAuto;
  Reload;
  var Place := Surface.MainRect;
  SetBounds(Place.Left,Place.Top,Place.Width,Place.Height);
  Arrange;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 1000;
  FTimer.OnTimer := Beat;
  AskSubscription;
end;

destructor TAccountPane.Destroy;
begin
  FreeAndNil(FTimer);
  FProfiles.Free;
  FStore.Free;
  FBuffer.Free;
  inherited;
end;

procedure TAccountPane.CreateParams(var Params: TCreateParams);
begin
  inherited;
  Params.Style := Params.Style or WS_CLIPCHILDREN;
end;

procedure TAccountPane.WMEraseBkgnd(var Msg: TWMEraseBkgnd);
begin
  Msg.Result := 1;
end;

function TAccountPane.S(Value: Integer): Integer;
begin
  Result := MulDiv(Value,CurrentPPI,96);
end;

procedure TAccountPane.Reload;
begin
  FStore.UpdateFile;
  FProfiles.Clear;
  FStore.ReadSection('Profiles',FProfiles);
  var ID := FHost.OpenProfileID(FKind);
  FOpen := FProfiles.IndexOf(ID);
  FBoard.Fill(ReadProfileCards(FStore,FProfiles));
  FBoard.FActive := FOpen;
  FHostName := '';
  var Address := Trim(FHost.edtServerUrl.Text);
  if FKind=3 then FHostName := ExtractFileName(Address)
  else if FKind<>4 then try FHostName := TURI.Create(Address).Host; except FHostName := ''; end;
  FName := '';
  if FOpen>=0 then FName := FBoard.FCards[FOpen].Name;
  if FName='' then FName := FHostName;
  if FName='' then FName := Translate(ProfileKindCaptions[FKind]);
  FAuto.OnClick := nil;
  FAuto.Checked := (FOpen>=0) and (FStore.ReadString('Portal','AutoProfile','')=ID);
  FAuto.OnClick := AutoChanged;
  FEdit.Visible := FOpen>=0;
  FStamp := Stamp;
  Arrange;
  Invalidate;
end;

function TAccountPane.Stamp: string;
var Kind: Integer;
begin
  Result := FHost.OpenProfileID(Kind);
  FSurface.CollectHome;
  for var I := 1 to 3 do Result := Result+#9+IntToStr(FSurface.FHomeCounts[I]);
end;

procedure TAccountPane.Beat(Sender: TObject);
begin
  if FHost.Showing and not IsIconic(FHost.Handle) and (Stamp<>FStamp) then Reload;
end;

// Only a provider with accounts knows when the subscription ends.
procedure TAccountPane.AskSubscription;
begin
  if not FHost.FXtreamTyped then Exit;
  var Host := FHost;
  var Page := Self;
  Host.RequestSubscription(procedure(Info: TSubscription; Status: Integer)
    begin
      if (Status<>200) or (Host.FStudioSurface.FSeriesPane<>Page) then Exit;
      if Info.ExpiresUTC>0 then
        Page.FExpires := FormatDateTime('yyyy-mm-dd',UnixToDateTime(Info.ExpiresUTC,False));
      if Info.AllowedConnections>0 then
        Page.FLines := Format('%d / %d',[Max(0,Info.ActiveConnections),Info.AllowedConnections]);
      Page.Invalidate;
    end);
end;

function TAccountPane.HeroRect: TRect;
begin
  Result := Rect(0,S(54),ClientWidth,S(54+124));
end;

function TAccountPane.FactRect(Index: Integer): TRect;
begin
  var Gap := S(12);
  var W := (ClientWidth-2*Gap) div 3;
  Result := FSurface.Side(ClientRect,Index*(W+Gap),S(190),W,S(72));
end;

procedure TAccountPane.Arrange;
begin
  if (FAuto=nil) or (ClientWidth<S(200)) then Exit;
  var Hero := HeroRect;
  var Far := S(16);
  var Tall := S(36);
  for var Button in TArray<TPlayerTextButton>.Create(FSettings,FEdit) do
  begin
    if not Button.Visible then Continue;
    var W := Button.NeededWidth+S(4);
    // Side by side while the name keeps enough room, else under each other.
    var Beside := ClientWidth>=S(720);
    if Beside then
    begin
      Button.BoundsRect := FSurface.Side(Hero,Hero.Width-Far-W,(Hero.Height-Tall) div 2,W,Tall);
      Inc(Far,W+S(10));
    end
    else
    begin
      W := Max(FSettings.NeededWidth,FEdit.NeededWidth)+S(4);
      Button.BoundsRect := FSurface.Side(Hero,Hero.Width-S(16)-W,S(IfThen(Button=FEdit,20,68)),W,Tall);
      Far := S(26)+W;
    end;
  end;
  FTaken := Far;
  FBoard.FColumns := EnsureRange(ClientWidth div S(270),1,4);
  var Top := S(312);
  FPin.Visible := (FOpen>=0) and (ClientHeight-Top>=S(84+12+66));
  FAuto.Visible := FPin.Visible;
  var Room := ClientHeight-Top-Ord(FPin.Visible)*S(78);
  FBoard.SetBounds(0,Top,ClientWidth,Max(S(40),Room));
  if FBoard.ContentHeight<Room then FBoard.Height := FBoard.ContentHeight+1;
  FBoard.ScrollTo(FBoard.FScroll);
  var Y := FBoard.BoundsRect.Bottom+S(12);
  FPin.SetBounds(0,Y,ClientWidth,S(66));
  FAuto.BoundsRect := FSurface.Side(ClientRect,ClientWidth-S(14+40),Y+S(18),S(40),S(30));
  FAuto.BringToFront;
end;

procedure TAccountPane.Resize;
begin
  inherited;
  Arrange;
  Invalidate;
end;

procedure TAccountPane.Paint;
const
  Names: array[0..2] of string = ('Live TV','Movies','Series');
begin
  FBuffer.SetSize(Max(1,ClientWidth),Max(1,ClientHeight));
  var C := FBuffer.Canvas;
  C.Font.PixelsPerInch := CurrentPPI;
  C.Font.Quality := fqClearType;
  C.Brush.Style := bsSolid;
  C.Brush.Color := DP_COLOR_SURFACE;
  C.FillRect(ClientRect);
  FSurface.TextAtCanvas(C,Translate('Account'),FSurface.Side(ClientRect,0,S(4),ClientWidth,S(44)),16,DP_COLOR_TEXT,True,False);
  var Hero := HeroRect;
  var Face := FSurface.Side(Hero,S(20),S(20),S(84),S(84));
  var G := SmoothGraphics(C.Handle);
  try
    FSurface.RoundRect(G,Hero,S(16),DP_COLOR_ELEVATED); // one tone: the corners of its buttons are filled with it
    var Image: TGPBitmap := nil;
    if FOpen>=0 then Image := FBoard.FCards[FOpen].Picture;
    DrawProfileFace(G,Image,FName,Face,S(22));
    for var I := 0 to 2 do
    begin
      var R := FactRect(I);
      FSurface.DrawGlass(G,R,S(14),I=FHotFact);
      var Badge := FSurface.Side(R,S(14),(R.Height-S(42)) div 2,S(42),S(42));
      FSurface.RoundRect(G,Badge,S(12),DP_COLOR_ACCENT,clNone,28);
      DrawUiGlyph(G,SectionGlyphs[I+1],Badge.CenterPoint.X,Badge.CenterPoint.Y,S(21),MakeGDIColor(DP_COLOR_ACCENT));
      var Words := FSurface.Side(R,S(68),0,R.Width-S(76),R.Height);
      var Count := FSurface.FHomeCounts[I+1];
      var Middle := R.CenterPoint.Y;
      if Count>0 then
        FSurface.TextAtCanvas(C,FormatFloat('#,##0',Count,TFormatSettings.Invariant),Rect(Words.Left,Middle-S(24),Words.Right,Middle+S(3)),13,DP_COLOR_TEXT,True,False)
      else if FSurface.ShelfComing then FSurface.Bone(G,FSurface.Side(Words,0,R.Height div 2-S(18),S(52),S(12)),S(6),Self)
      else FSurface.TextAtCanvas(C,#$2013,Rect(Words.Left,Middle-S(24),Words.Right,Middle+S(3)),13,DP_COLOR_MUTED,True,False);
      FSurface.TextAtCanvas(C,Translate(Names[I]),Rect(Words.Left,Middle+S(2),Words.Right,Middle+S(22)),9,DP_COLOR_MUTED,False,False);
    end;
    var Wide := Max(S(40),Hero.Width-S(124)-FTaken);
    if (FOpen<0) or (FBoard.FCards[FOpen].Picture=nil) then
      DrawWords(C,UpperCase(Copy(FName,1,1)),Face,28,clWhite,DT_CENTER,True);
    FSurface.TextAtCanvas(C,FName,FSurface.Side(Hero,S(124),S(18),Wide,S(34)),16,DP_COLOR_TEXT,True,False);
    var Kind := FSurface.Side(Hero,S(124),S(52),S(18),S(22));
    DrawUiGlyph(G,SourceGlyphs[FKind],Kind.CenterPoint.X,Kind.CenterPoint.Y,S(16),MakeGDIColor(DP_COLOR_MUTED));
    var About := Translate(ProfileKindCaptions[FKind]);
    if (FHostName<>'') and not SameText(FHostName,FName) then About := About+'  ·  '+FHostName;
    FSurface.TextAtCanvas(C,About,FSurface.Side(Hero,S(148),S(52),Wide-S(24),S(22)),10,DP_COLOR_MUTED,False,False);
    // Small words under it: that it is open, until when, how many at once.
    var X := S(124);
    var Chips := TArray<string>.Create(Translate('Connected'));
    if FExpires<>'' then Chips := Chips+[Translate('Expires')+'  '+FExpires];
    if FLines<>'' then Chips := Chips+[Translate('Connections')+'  '+FLines];
    for var I := 0 to High(Chips) do
    begin
      C.Font.Name := PlayerUIFont;
      C.Font.Size := 9;
      C.Font.Style := [];
      var Dot := Ord(I=0)*S(14);
      var W := C.TextWidth(Chips[I])+S(26)+Dot;
      if X+W>S(124)+Wide then Break;
      var R := FSurface.Side(Hero,X,S(82),W,S(26));
      FSurface.RoundRect(G,R,S(9),DP_COLOR_TEXT,clNone,20);
      if I=0 then
      begin
        var Light := FSurface.Side(R,S(12),(R.Height-S(8)) div 2,S(8),S(8));
        FSurface.RoundRect(G,Light,S(4),RGB(92,200,140));
      end;
      FSurface.TextAtCanvas(C,Chips[I],FSurface.Side(R,S(12)+Dot,0,W-S(16)-Dot,R.Height),9,MixColor(DP_COLOR_MUTED,DP_COLOR_TEXT,0.4),False,False);
      Inc(X,W+S(8));
    end;
    FSurface.TextAtCanvas(C,Translate('Saved profiles'),FSurface.Side(ClientRect,S(2),S(278),ClientWidth-S(4),S(26)),10,
      MixColor(DP_COLOR_MUTED,DP_COLOR_TEXT,0.35),True,False);
  finally G.Free; end;
  Canvas.Draw(0,0,FBuffer);
end;

function TAccountPane.FactAt(X, Y: Integer): Integer;
begin
  for Result := 0 to 2 do if PtInRect(FactRect(Result),Point(X,Y)) then Exit;
  Result := -1;
end;

procedure TAccountPane.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  var Hot := FactAt(X,Y);
  Cursor := IfThen(Hot<0,crDefault,crHandPoint);
  if Hot=FHotFact then Exit;
  FHotFact := Hot;
  Invalidate;
end;

procedure TAccountPane.CMMouseLeave(var Msg: TMessage);
begin
  inherited;
  if FHotFact>=0 then begin FHotFact := -1; Invalidate; end;
end;

procedure TAccountPane.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  var Hot := FactAt(X,Y);
  if (Button=mbLeft) and (Hot>=0) then FHost.ChangeLibrarySection(FHost.FLibrarySections[Hot+1]);
end;

// The page goes first: what follows may show windows or change the source.
procedure TAccountPane.Leave(const Next: TProc);
begin
  var Host := FHost;
  var Alive: TFunc<Boolean> := Host.FLogoWindowAlive;
  TThread.ForceQueue(nil,TThreadProcedure(procedure
    begin
      if not Alive() or Host.FClosingForm then Exit;
      Host.FStudioSurface.CloseSeriesPane;
      Next();
    end));
end;

procedure TAccountPane.Choose(Sender: TObject);
begin
  var Host := FHost;
  if FBoard.FIndex>=FProfiles.Count then
    Leave(procedure begin Host.NewPortalProfile(nil); end)
  else if FBoard.FIndex<>FOpen then
  begin
    var ID := FProfiles[FBoard.FIndex];
    Leave(procedure begin Host.ConnectSavedProfile(ID); end);
  end;
end;

procedure TAccountPane.OpenSettings(Sender: TObject);
begin
  var Host := FHost;
  Leave(procedure begin Host.ShowProfileConnectionSettings(nil); end);
end;

procedure TAccountPane.ShowDots(Sender: TObject);
begin
  if PlayerMenuJustClosed(FMenu.Items) and (FPicked=FBoard.FIndex) then Exit;
  FPicked := FBoard.FIndex;
  var Dots := FBoard.DotsRect(FBoard.CardRect(FPicked));
  ShowPlayerMenu(FHost,FMenu.Items,FBoard.ClientToScreen(Point(IfThen(PlayerIsArabic,Dots.Right,Dots.Left),Dots.Bottom+S(4))),
    S(160),nil,PlayerIsArabic);
end;

procedure TAccountPane.EditOpen(Sender: TObject);
begin
  FPicked := FOpen;
  EditProfile(nil);
end;

procedure TAccountPane.EditProfile(Sender: TObject);
begin
  if (FPicked<0) or (FPicked>=FProfiles.Count) then Exit;
  var Editor := TIPTVProfileEditor.CreateEditor(FStore,FProfiles[FPicked]);
  try
    Editor.PopupMode := pmExplicit;
    Editor.PopupParent := FHost;
    if Editor.ShowModal<>mrOk then Exit;
  finally Editor.Free; end;
  FHost.UpdateSidebarProfile;
  FSurface.Invalidate;
  Reload;
end;

procedure TAccountPane.DeleteProfile(Sender: TObject);
begin
  if (FPicked<0) or (FPicked>=FProfiles.Count) or not RemoveProfile(FStore,FProfiles[FPicked]) then Exit;
  FHost.UpdateSidebarProfile;
  Reload;
end;

procedure TAccountPane.AutoChanged(Sender: TObject);
begin
  if FOpen<0 then Exit;
  if FAuto.Checked then FStore.WriteString('Portal','AutoProfile',FProfiles[FOpen])
  else FStore.DeleteKey('Portal','AutoProfile');
  for var I := 0 to High(FBoard.FCards) do FBoard.FCards[I].Pinned := FAuto.Checked and (I=FOpen);
  FBoard.Invalidate;
end;
