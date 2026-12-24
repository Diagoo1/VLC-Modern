unit IPTVMultiviewForm;

interface

uses Winapi.Windows, Winapi.Messages, System.SysUtils, System.Classes, Vcl.Forms, Vcl.Controls,
  Vcl.ExtCtrls, Vcl.StdCtrls, LibVLC, IPTVMultiview, CurvedControls, PlaybackPerformance, PlayerChrome;

type
  // A tile without a channel says what it is for; a press chooses one.
  TEmptyTile = class(TCustomControl)
  private
    FHot: Boolean;
    procedure CMMouseEnter(var Msg: TMessage); message CM_MOUSEENTER;
    procedure CMMouseLeave(var Msg: TMessage); message CM_MOUSELEAVE;
    procedure WMEraseBkgnd(var Msg: TWMEraseBkgnd); message WM_ERASEBKGND;
  protected
    procedure Paint; override;
  public
    constructor Create(AOwner: TComponent); override;
  end;

  TFrmIPTVMultiview=class(TPlayerWindow)
  private
    FRuntime:IIPTVMultiviewRuntime;
    FGrid:TPanel;
    FPanels:array[0..3] of TPanel;
    FLabels:array[0..3] of TLabel;
    FEmpty:array[0..3] of TEmptyTile;
    FStop:array[0..3] of TModernVectorButton;
    FOnPick:TNotifyEvent;
    FAudible:array[0..3] of TModernVectorButton; // lit for the one that is heard
    FScope,FCategory,FPortal,FMAC:array[0..3] of string;
    FAlive:array[0..3] of TFunc<Boolean>;
    FCloseLifetime:array[0..3] of TProc;
    FPerformance:array[0..3] of TPlaybackPerformanceState;
    FCapacity:Integer;
    FTimer:TTimer;
    FClosing:Boolean;
    procedure Layout(Sender:TObject);
    procedure PickClick(Sender:TObject);
    procedure ShowEmpty(Index:Integer;Value:Boolean);
    procedure Poll(Sender:TObject);
    procedure CloseSlot(Sender:TObject);
    procedure SelectAudio(Sender:TObject);
    procedure CloseWindow(Sender:TObject;var Action:TCloseAction);
  public
    constructor CreateForPlayer(AOwner:TComponent;Instance:Plibvlc_instance_t;MaximumTiles:Integer=4);
    destructor Destroy;override;
    function AddChannel(Index:Integer;const Scope,ItemKey,Category,URL,Title,Portal,MAC:string;
      const Options:TArray<string>;out ErrorText:string):Boolean;
    procedure BeginClose;
    function Idle:Boolean;
    property OnPick:TNotifyEvent read FOnPick write FOnPick; // an empty tile was pressed
    property TileCapacity:Integer read FCapacity;
  end;

implementation

uses System.Math, System.IOUtils, System.Types, Vcl.Graphics, IconSets, PremiumParts, PlayerDialogs, PlayerLanguage, PlaylistSource, PlaybackSession, IPTVChannelPolicy, MediaWorkCoordinator;

constructor TEmptyTile.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := ControlStyle + [csOpaque];
  DoubleBuffered := True;
  Cursor := crHandPoint;
end;

procedure TEmptyTile.WMEraseBkgnd(var Msg: TWMEraseBkgnd);
begin Msg.Result := 1; end;

procedure TEmptyTile.CMMouseEnter(var Msg: TMessage);
begin inherited; FHot := True; Invalidate; end;

procedure TEmptyTile.CMMouseLeave(var Msg: TMessage);
begin inherited; FHot := False; Invalidate; end;

procedure TEmptyTile.Paint;
begin
  var U: Single := CurrentPPI / 96;
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := DP_COLOR_BG;
  Canvas.FillRect(ClientRect);
  var X := Width / 2; var Y := Height / 2 - 24 * U;
  var G := SmoothGraphics(Canvas.Handle);
  try
    var Round_ := Rect(Round(X - 28 * U), Round(Y - 28 * U), Round(X + 28 * U), Round(Y + 28 * U));
    FillRound(G, Round_, 28 * U, MakeGDIColor(DP_COLOR_ACCENT, 24 + 22 * Ord(FHot)), 0);
    DrawUiGlyph(G, ugAdd, X, Y, 24 * U, MakeGDIColor(DP_COLOR_ACCENT));
  finally G.Free; end;
  DrawWords(Canvas, Translate('Choose a channel'), Rect(0, Round(Y + 38 * U), Width, Round(Y + 62 * U)), 11, DP_COLOR_TEXT, DT_CENTER, True);
  DrawWords(Canvas, Translate('In the channel''s menu: Add channel to multiview.'), Rect(0, Round(Y + 62 * U), Width, Round(Y + 84 * U)), 9, DP_COLOR_MUTED, DT_CENTER);
end;

constructor TFrmIPTVMultiview.CreateForPlayer(AOwner:TComponent;Instance:Plibvlc_instance_t;MaximumTiles:Integer);

  function Key(Bar:TPanel;Kind:TIconKind;const Words:string;Action:TNotifyEvent):TModernVectorButton;
  begin
    Result:=TModernVectorButton.Create(Self);Result.Parent:=Bar;Result.Align:=alRight;
    Result.Width:=MulDiv(TitleButtonWidth,CurrentPPI,96);Result.AlignWithMargins:=True;
    Result.Margins.SetBounds(0,MulDiv(3,CurrentPPI,96),MulDiv(6,CurrentPPI,96),MulDiv(3,CurrentPPI,96));
    Result.IconKind:=Kind;Result.CornerRadius:=TitleButtonRadius;Result.Hint:=Translate(Words);Result.ShowHint:=True;Result.OnClick:=Action;
  end;

begin
  inherited CreateNew(AOwner);
  if not (MaximumTiles in [2,4]) then raise EArgumentException.Create('Choose two or four multiview slots.');
  FCapacity:=MaximumTiles;
  Caption:='IPTV Multiview'; Width:=960;Height:=420+Ord(MaximumTiles=4)*220;Position:=poScreenCenter;
  Constraints.MinWidth:=640;Constraints.MinHeight:=300;
  FRuntime:=NewIPTVMultiview(Instance,MaximumTiles);
  // The grid is client aligned so the player title bar and window edges
  // (form Padding, which changes when maximized) never cover a tile.
  FGrid:=TPanel.Create(Self);FGrid.Parent:=Self;FGrid.Align:=alClient;FGrid.BevelOuter:=bvNone;
  FGrid.Name:='TileGrid';FGrid.Caption:='';
  var Bars:TArray<TPanel>;SetLength(Bars,FCapacity);
  for var I:=0 to FCapacity-1 do
  begin
    var Host:=TPanel.Create(Self); Host.Parent:=FGrid; Host.Tag:=I; Host.BevelOuter:=bvNone;
    Host.Name:='TileHost'+IntToStr(I);Host.Caption:='';
    var Bar:=TPanel.Create(Self);Bar.Parent:=Host;Bar.Align:=alBottom;Bar.Height:=MulDiv(40,CurrentPPI,96);
    Bar.BevelOuter:=bvNone;Bar.Caption:='';Bars[I]:=Bar;
    FAudible[I]:=Key(Bar,ikVolume,'Hear this one',SelectAudio);FAudible[I].Tag:=I;
    FStop[I]:=Key(Bar,ikClose,'Close tile',CloseSlot);FStop[I].Tag:=I;
    FLabels[I]:=TLabel.Create(Self);FLabels[I].Parent:=Bar;FLabels[I].Align:=alClient;
    FLabels[I].Layout:=tlCenter;FLabels[I].AlignWithMargins:=True;FLabels[I].Transparent:=True;
    FLabels[I].Margins.SetBounds(10,0,8,0);FLabels[I].EllipsisPosition:=epEndEllipsis;FLabels[I].Caption:='';
    FPanels[I]:=TPanel.Create(Self);FPanels[I].Parent:=Host;FPanels[I].Align:=alClient;
    FPanels[I].BevelOuter:=bvNone;FPanels[I].Caption:='';
    FEmpty[I]:=TEmptyTile.Create(Self);FEmpty[I].Parent:=FPanels[I];FEmpty[I].Align:=alClient;
    FEmpty[I].Tag:=I;FEmpty[I].OnClick:=PickClick;
  end;
  FTimer:=TTimer.Create(Self);FTimer.Interval:=1000;FTimer.OnTimer:=Poll;FTimer.Enabled:=False;
  OnClose:=CloseWindow;
  ApplyPlayerAppearance(Self);
  ApplyPlayerChrome(Self);
  // Appearance themes every panel; video surfaces stay black, tile bars use the
  // player surface with readable text (black-on-black labels were a defect).
  FGrid.ParentBackground:=False;FGrid.Color:=DP_COLOR_SURFACE;FGrid.StyleElements:=[];
  for var I:=0 to FCapacity-1 do
  begin
    var Host:=TPanel(FPanels[I].Parent);
    Host.ParentBackground:=False;Host.Color:=DP_COLOR_ELEVATED;Host.StyleElements:=[];
    FPanels[I].ParentBackground:=False;FPanels[I].Color:=clBlack;FPanels[I].StyleElements:=[];
    Bars[I].ParentBackground:=False;Bars[I].Color:=DP_COLOR_ELEVATED;Bars[I].StyleElements:=[];
    FLabels[I].StyleElements:=[];FLabels[I].Font.Color:=DP_COLOR_TEXT;
  end;
  for var I:=0 to FCapacity-1 do ShowEmpty(I,True);
  FGrid.OnResize:=Layout;Layout(Self);
end;

destructor TFrmIPTVMultiview.Destroy;
begin
  if FTimer<>nil then FTimer.Enabled:=False;
  BeginClose;
  // Worker shutdown never calls Synchronize. Keep native child HWNDs valid
  // until all decoder callbacks have joined, including during application exit.
  while (FRuntime<>nil) and not FRuntime.IsIdle do Sleep(10);
  FRuntime:=nil;
  SetMultiviewForeground(0,False);
  inherited;
end;

procedure TFrmIPTVMultiview.Layout(Sender:TObject);
begin
  var Rows:=FCapacity div 2;
  if Rows<1 then Exit;
  for var I:=0 to FCapacity-1 do if FPanels[I]<>nil then
  begin
    var Column:=I mod 2;var Row:=I div 2;
    // A quiet space around every tile.
    var Gap:=MulDiv(8,CurrentPPI,96);
    var W:=(FGrid.ClientWidth-3*Gap) div 2;var H:=(FGrid.ClientHeight-(Rows+1)*Gap) div Rows;
    FPanels[I].Parent.SetBounds(Gap+Column*(W+Gap),Gap+Row*(H+Gap),Max(0,W),Max(0,H));
  end;
end;

procedure TFrmIPTVMultiview.PickClick(Sender:TObject);
begin if Assigned(FOnPick) then FOnPick(Self);end;

procedure TFrmIPTVMultiview.ShowEmpty(Index:Integer;Value:Boolean);
begin
  if FEmpty[Index].Visible<>Value then
  begin FEmpty[Index].Visible:=Value;if Value then FEmpty[Index].BringToFront;end;
  FStop[Index].Parent.Visible:=not Value; // the line with the name and its buttons
end;

function TFrmIPTVMultiview.Idle:Boolean;
begin Result:=(FRuntime=nil) or FRuntime.IsIdle; end;

procedure TFrmIPTVMultiview.BeginClose;
begin
  FClosing:=True;
  for var I:=0 to FCapacity-1 do
  begin
    if Assigned(FCloseLifetime[I]) then FCloseLifetime[I]();
    FCloseLifetime[I]:=nil;FAlive[I]:=nil;
    if FLabels[I]<>nil then FLabels[I].Caption:='';
    if FEmpty[I]<>nil then ShowEmpty(I,True);
  end;
  if FRuntime<>nil then FRuntime.CloseAll;
end;

procedure TFrmIPTVMultiview.CloseWindow(Sender:TObject;var Action:TCloseAction);
begin BeginClose;Action:=caHide;FTimer.Enabled:=not Idle;end;

function TFrmIPTVMultiview.AddChannel(Index:Integer;const Scope,ItemKey,Category,URL,Title,Portal,MAC:string;
  const Options:TArray<string>;out ErrorText:string):Boolean;
begin
  Result:=False;ErrorText:='The multiview tile is unavailable.';
  if (Index<0) or (Index>=FCapacity) or (FRuntime=nil) then Exit;
  if FClosing and not FRuntime.IsIdle then Exit;
  if MediaWorkSnapshot.Constrained and not FRuntime.IsIdle then
  begin ErrorText:='This device is limited to one active multiview tile. Close the current tile first.'; Exit; end;
  var Policy:=TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),Scope);
  try if not Policy.MayAccess(Category) then begin ErrorText:='The channel is locked.';Exit;end;
  finally Policy.Free;end;
  ShowEmpty(Index,False);
  if FRuntime.OpenTile(Index,FPanels[Index].Handle,Scope,ItemKey,URL,Options,ErrorText) then
  begin
    FPerformance[Index].Reset(GetTickCount64);
    FClosing:=False;FScope[Index]:=Scope;FCategory[Index]:=Category;
    FPortal[Index]:=Portal;FMAC[Index]:=MAC;
    NewMediaLifetime(FAlive[Index],FCloseLifetime[Index]);
    FLabels[Index].Caption:=Copy(Title,1,120);FTimer.Enabled:=True;Result:=True;
    FRuntime.SelectAudio(Index);Show;BringToFront;
  end
  else ShowEmpty(Index,True);
end;

procedure TFrmIPTVMultiview.CloseSlot(Sender:TObject);
begin
  var Index:=TControl(Sender).Tag;
  if (Index<0) or (Index>=FCapacity) or (FRuntime=nil) then Exit;
  if Assigned(FCloseLifetime[Index]) then FCloseLifetime[Index]();
  FCloseLifetime[Index]:=nil;FAlive[Index]:=nil;
  FRuntime.CloseTile(Index);FLabels[Index].Caption:='';ShowEmpty(Index,True);
end;

procedure TFrmIPTVMultiview.SelectAudio(Sender:TObject);
begin if FRuntime<>nil then FRuntime.SelectAudio(TControl(Sender).Tag);end;

procedure TFrmIPTVMultiview.Poll(Sender:TObject);
begin
  if FRuntime=nil then Exit;
  var Tiles:=FRuntime.Snapshot; var Inputs:=0; var Buffering:=False;
  for var Tile in Tiles do
    if Tile.Active or Tile.Closing then
    begin
      Inc(Inputs); Buffering:=Buffering or (Tile.State in [libvlc_Opening,libvlc_Buffering]);
    end;
  SetMultiviewForeground(Inputs,Buffering);
  for var I:=0 to Min(FCapacity-1,High(Tiles)) do
  begin
    FAudible[I].IsActive:=Tiles[I].Active and Tiles[I].Audible;
    if Tiles[I].ReasonCode='multiview-resolution-limit' then
      FLabels[I].Caption:=Translate('Source exceeds the 1080p multiview limit');
    if not Tiles[I].Active or Tiles[I].Closing then Continue;
    var Sample:=Default(TPlaybackPerformanceSample);
    Sample.AtTick:=GetTickCount64; Sample.MediaTimeMS:=Tiles[I].MediaTimeMS;
    Sample.Playing:=Tiles[I].State=libvlc_Playing;
    Sample.HasVideo:=(Tiles[I].Width>0) and (Tiles[I].Height>0);
    Sample.Buffering:=Tiles[I].State in [libvlc_Opening,libvlc_Buffering];
    Sample.StatsValid:=Tiles[I].StatsValid;
    Sample.DecodedVideo:=Tiles[I].DecodedVideo; Sample.DisplayedPictures:=Tiles[I].DisplayedPictures;
    Sample.LostPictures:=Tiles[I].LostPictures; Sample.FrameRate:=Tiles[I].FrameRate;
    var Action:=FPerformance[I].Observe(Sample,False);
    {$IFDEF QA_HOOK}
    if GetEnvironmentVariable('VLC_MV_TRACE')<>'' then
    try
      var TraceLine:=Format('%d tile=%d state=%d stats=%s dec=%d disp=%d lost=%d t=%d audible=%s action=%d ratio=%.3f fps=%.2f',
        [GetTickCount64,I,Ord(Tiles[I].State),BoolToStr(Tiles[I].StatsValid,True),Tiles[I].DecodedVideo,
         Tiles[I].DisplayedPictures,Tiles[I].LostPictures,Tiles[I].MediaTimeMS,BoolToStr(Tiles[I].Audible,True),
         Ord(Action),FPerformance[I].LastDropRatio,Tiles[I].FrameRate]);
      TFile.AppendAllText(GetEnvironmentVariable('VLC_MV_TRACE'),TraceLine+sLineBreak);
    except end;
    {$ENDIF}
    if (Action=paSuspendOptional) and (Inputs>1) then
      for var Other:=0 to Min(FCapacity-1,High(Tiles)) do
        if Tiles[Other].Active and not Tiles[Other].Audible and not Tiles[Other].Closing then
        begin
          if Assigned(FCloseLifetime[Other]) then FCloseLifetime[Other]();
          FRuntime.CloseTile(Other); FLabels[Other].Caption:=Translate('Tile closed to recover smooth playback');
          ShowEmpty(Other,True);
          Tiles[Other].Closing:=True; Break;
        end;
    if Tiles[I].Closing then Continue;
    var Policy:=TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),FScope[I]);
    try
      if not Policy.MayAccess(FCategory[I]) then
      begin
        if Assigned(FCloseLifetime[I]) then FCloseLifetime[I]();
        FRuntime.CloseTile(I);FLabels[I].Caption:=Translate('Channel locked');Continue;
      end;
    finally Policy.Free;end;
    if Tiles[I].State in [libvlc_Error,libvlc_Ended] then
    begin
      if Assigned(FCloseLifetime[I]) then FCloseLifetime[I]();
      FRuntime.CloseTile(I);FLabels[I].Caption:=Translate('Source ended');Continue;
    end;
    if (FPortal[I]<>'') and Assigned(FAlive[I]) then PulseStalkerPlayback(FPortal[I],FMAC[I],FAlive[I]);
  end;
  if FRuntime.IsIdle then FTimer.Enabled:=False;
end;

end.
