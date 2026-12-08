unit IPTVMultiviewForm;

interface

uses Winapi.Windows, System.SysUtils, System.Classes, Vcl.Forms, Vcl.Controls,
  Vcl.ExtCtrls, Vcl.StdCtrls, LibVLC, IPTVMultiview, PlaybackPerformance, PlayerChrome;

type
  TFrmIPTVMultiview=class(TPlayerWindow)
  private
    FRuntime:IIPTVMultiviewRuntime;
    FGrid:TPanel;
    FPanels:array[0..3] of TPanel;
    FLabels:array[0..3] of TLabel;
    FScope,FCategory,FPortal,FMAC:array[0..3] of string;
    FAlive:array[0..3] of TFunc<Boolean>;
    FCloseLifetime:array[0..3] of TProc;
    FPerformance:array[0..3] of TPlaybackPerformanceState;
    FCapacity:Integer;
    FTimer:TTimer;
    FClosing:Boolean;
    procedure Layout(Sender:TObject);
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
    property TileCapacity:Integer read FCapacity;
  end;

implementation

uses System.Math, System.IOUtils, Vcl.Graphics, CurvedControls, PlayerDialogs, PlaylistSource, PlaybackSession, IPTVChannelPolicy, MediaWorkCoordinator;

constructor TFrmIPTVMultiview.CreateForPlayer(AOwner:TComponent;Instance:Plibvlc_instance_t;MaximumTiles:Integer);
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
    var Stop:=TPlayerTextButton.Create(Self);Stop.Parent:=Bar;Stop.Align:=alRight;
    Stop.Width:=MulDiv(96,CurrentPPI,96);Stop.AlignWithMargins:=True;Stop.Margins.SetBounds(0,5,6,5);
    Stop.Caption:='Close tile';Stop.Tag:=I;Stop.OnClick:=CloseSlot;
    var Audio:=TPlayerTextButton.Create(Self);Audio.Parent:=Bar;Audio.Align:=alRight;
    Audio.Width:=MulDiv(84,CurrentPPI,96);Audio.AlignWithMargins:=True;Audio.Margins.SetBounds(0,5,6,5);
    Audio.Caption:='Audio';Audio.Tag:=I;Audio.OnClick:=SelectAudio;
    FLabels[I]:=TLabel.Create(Self);FLabels[I].Parent:=Bar;FLabels[I].Align:=alClient;
    FLabels[I].Layout:=tlCenter;FLabels[I].AlignWithMargins:=True;FLabels[I].Transparent:=True;
    FLabels[I].Margins.SetBounds(10,0,8,0);FLabels[I].EllipsisPosition:=epEndEllipsis;FLabels[I].Caption:='Choose a channel in IPTV actions';
    FPanels[I]:=TPanel.Create(Self);FPanels[I].Parent:=Host;FPanels[I].Align:=alClient;
    FPanels[I].BevelOuter:=bvNone;FPanels[I].Caption:='';
  end;
  FTimer:=TTimer.Create(Self);FTimer.Interval:=1000;FTimer.OnTimer:=Poll;FTimer.Enabled:=False;
  OnClose:=CloseWindow;
  ApplyPlayerAppearance(Self);
  ApplyPlayerChrome(Self,True);
  // Appearance themes every panel; video surfaces stay black, tile bars use the
  // player surface with readable text (black-on-black labels were a defect).
  FGrid.ParentBackground:=False;FGrid.Color:=clBlack;FGrid.StyleElements:=[];
  for var I:=0 to FCapacity-1 do
  begin
    var Host:=TPanel(FPanels[I].Parent);
    Host.ParentBackground:=False;Host.Color:=clBlack;Host.StyleElements:=[];
    FPanels[I].ParentBackground:=False;FPanels[I].Color:=clBlack;FPanels[I].StyleElements:=[];
    Bars[I].ParentBackground:=False;Bars[I].Color:=$00202020;Bars[I].StyleElements:=[];
    FLabels[I].StyleElements:=[];FLabels[I].Font.Color:=$00ECECEC;
  end;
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
    // One-pixel seams between tiles keep adjacent black videos distinguishable.
    var W:=FGrid.ClientWidth;var H:=FGrid.ClientHeight;var Gap:=1;
    var X:=Column*(W div 2);var Y:=Row*(H div Rows);
    var TW:=IfThen(Column=1,W-X,W div 2-Gap);var TH:=IfThen(Row=Rows-1,H-Y,H div Rows-Gap);
    FPanels[I].Parent.SetBounds(X,Y,Max(0,TW),Max(0,TH));
  end;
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
    if FLabels[I]<>nil then FLabels[I].Caption:='Closed';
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
  if FRuntime.OpenTile(Index,FPanels[Index].Handle,Scope,ItemKey,URL,Options,ErrorText) then
  begin
    FPerformance[Index].Reset(GetTickCount64);
    FClosing:=False;FScope[Index]:=Scope;FCategory[Index]:=Category;
    FPortal[Index]:=Portal;FMAC[Index]:=MAC;
    NewMediaLifetime(FAlive[Index],FCloseLifetime[Index]);
    FLabels[Index].Caption:=Copy(Title,1,120);FTimer.Enabled:=True;Result:=True;
    FRuntime.SelectAudio(Index);Show;BringToFront;
  end;
end;

procedure TFrmIPTVMultiview.CloseSlot(Sender:TObject);
begin
  var Index:=TControl(Sender).Tag;
  if (Index<0) or (Index>=FCapacity) or (FRuntime=nil) then Exit;
  if Assigned(FCloseLifetime[Index]) then FCloseLifetime[Index]();
  FCloseLifetime[Index]:=nil;FAlive[Index]:=nil;
  FRuntime.CloseTile(Index);FLabels[Index].Caption:='Closed';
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
    if Tiles[I].ReasonCode='multiview-resolution-limit' then
      FLabels[I].Caption:='Source exceeds the 1080p multiview limit';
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
          FRuntime.CloseTile(Other); FLabels[Other].Caption:='Tile closed to recover smooth playback';
          Tiles[Other].Closing:=True; Break;
        end;
    if Tiles[I].Closing then Continue;
    var Policy:=TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),FScope[I]);
    try
      if not Policy.MayAccess(FCategory[I]) then
      begin
        if Assigned(FCloseLifetime[I]) then FCloseLifetime[I]();
        FRuntime.CloseTile(I);FLabels[I].Caption:='Channel locked';Continue;
      end;
    finally Policy.Free;end;
    if Tiles[I].State in [libvlc_Error,libvlc_Ended] then
    begin
      if Assigned(FCloseLifetime[I]) then FCloseLifetime[I]();
      FRuntime.CloseTile(I);FLabels[I].Caption:='Source ended';Continue;
    end;
    if (FPortal[I]<>'') and Assigned(FAlive[I]) then PulseStalkerPlayback(FPortal[I],FMAC[I],FAlive[I]);
  end;
  if FRuntime.IsIdle then FTimer.Enabled:=False;
end;

end.
