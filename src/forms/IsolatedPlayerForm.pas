unit IsolatedPlayerForm;

// A film in a process of its own: when a decoder falls over, the player stays.

interface

uses Winapi.Windows, System.SysUtils, System.Classes, Vcl.Forms, Vcl.Controls, Vcl.ExtCtrls, Vcl.Graphics, DecoderHostClient,
  SheetWindow, CurvedControls, ComboMenus;

type
  TPicturePanel = class(TCustomControl) // black around the picture
  protected
    procedure Paint; override;
  end;

  TfrmIsolatedPlayer = class(TSheetWindow)
  private
    FSurface: TPicturePanel;
    FPlay, FStopButton, FMute, FBack, FAhead: TModernVectorButton;
    FSubtitle: TPlayerTextButton;
    FSeek, FVolume: TPlayerSlider;
    FRate, FAudio, FSubtitles: TPlayerDropList;
    FStatus: string; // words in the place of the seek line; empty while a film plays
    FClock: string;
    FTimer: TTimer; FHost: IDecoderHost; FOpen: TDecoderHostOpen;
    FLast: TDecoderHostSnapshot; FUpdating, FClosePending: Boolean; FTrackKey: string;
    procedure Tell(const Words: string);
    procedure ShowClock(const Words: string);
    procedure Refresh(Y, High: Integer);
    procedure Jump(Sender: TObject);
    procedure Tick(Sender: TObject);
    procedure PlayPause(Sender: TObject);
    procedure StopPlayback(Sender: TObject);
    procedure ChangeSeek(Sender: TObject);
    procedure ChangeVolume(Sender: TObject);
    procedure ChangeMute(Sender: TObject);
    procedure ChangeRate(Sender: TObject);
    procedure ChangeAudio(Sender: TObject);
    procedure ChangeSubtitle(Sender: TObject);
    procedure AddSubtitle(Sender: TObject);
    procedure Closing(Sender: TObject; var CanClose: Boolean);
    procedure Closed(Sender: TObject; var Action: TCloseAction);
  protected
    function Arrange: Integer; override;
    procedure DrawSheet(Canvas: TCanvas); override;
    procedure KeyPress(var Key: Char); override;
  public
    constructor CreateForSource(AOwner: TComponent; const RuntimeDirectory, Source: string;
      const UserAgent: string = ''; const Referrer: string = '');
    destructor Destroy; override;
    procedure BeginClose;
    function IsIdle: Boolean;
  end;

implementation

uses System.Math, Vcl.Dialogs, IconSets, PremiumParts, PlayerDialogs, PlayerLanguage;

procedure TPicturePanel.Paint;
begin
  Canvas.Brush.Color := clBlack;
  Canvas.FillRect(ClientRect);
end;

function FormatTime(Value: Int64): string;
begin
  Value := Max(Int64(0), Value) div 1000;
  if Value >= 3600 then Result := Format('%d:%.2d:%.2d', [Value div 3600, Value mod 3600 div 60, Value mod 60])
  else Result := Format('%d:%.2d', [Value div 60, Value mod 60]);
end;

const
  Panel = 124; // the bar below the picture, a card like the one of the player
  BarEdge = 10; BarHigh = Panel - 2 * BarEdge;
  ClockWide = 120;

constructor TfrmIsolatedPlayer.CreateForSource(AOwner: TComponent; const RuntimeDirectory, Source, UserAgent, Referrer: string);
var ErrorText: string;

  function Key(Kind: TIconKind; const Words: string; Action: TNotifyEvent): TModernVectorButton;
  begin
    Result := TModernVectorButton.Create(Self);
    Result.Parent := FSheet;
    Result.IconKind := Kind;
    Result.IsCircular := True;
    Result.Hint := Translate(Words);
    Result.ShowHint := True;
    Result.OnClick := Action;
  end;

  function Icon(Glyph: TUiGlyph; const Words: string; Action: TNotifyEvent): TPlayerTextButton;
  begin
    Result := NewButton('', Action);
    Result.UseGlyph(Glyph);
    Result.IconOnly := True;
    Result.Hint := Translate(Words);
    Result.ShowHint := True;
  end;

  function Slider(Top: Integer; Action: TNotifyEvent): TPlayerSlider;
  begin
    Result := TPlayerSlider.Create(Self);
    Result.Parent := FSheet;
    Result.Max := Top;
    Result.OnChange := Action;
  end;

begin
  CreateSheet(AOwner, Translate('Isolated media player'), 960);
  FHigh := 600;
  FKeepsEsc := True;
  FSizable := True;
  KeyPreview := True;
  OnCloseQuery := Closing; OnClose := Closed;
  FSurface := TPicturePanel.Create(Self); FSurface.Parent := FSheet;
  FSeek := Slider(10000, ChangeSeek);
  FPlay := Key(ikPlay, 'Play / Pause', PlayPause);
  FPlay.IsAccent := True;
  FBack := Key(ikJumpBack, 'Jump backward', Jump);
  FBack.Tag := -10000;
  FAhead := Key(ikJumpFwd, 'Jump forward', Jump);
  FAhead.Tag := 10000;
  FStopButton := Key(ikStop, 'Stop', StopPlayback);
  FMute := Key(ikVolume, 'Mute', ChangeMute);
  FVolume := Slider(125, ChangeVolume);
  FVolume.Position := 100;
  FRate := NewDrop(['0.5x', '0.75x', '1x', '1.25x', '1.5x', '2x']);
  FRate.ItemIndex := 2; FRate.OnChange := ChangeRate; FRate.Hint := Translate('Speed'); FRate.ShowHint := True;
  FAudio := NewDrop([]); FAudio.OnChange := ChangeAudio; FAudio.Hint := Translate('Audio'); FAudio.ShowHint := True;
  FSubtitles := NewDrop([]); FSubtitles.OnChange := ChangeSubtitle; FSubtitles.Hint := Translate('Subtitles'); FSubtitles.ShowHint := True;
  FSubtitle := Icon(ugCaptions, 'Add subtitle file', AddSubtitle);
  FAudio.Visible := False; FSubtitles.Visible := False;
  Dress([FSeek, FPlay, FBack, FAhead, FStopButton, FMute, FVolume, FRate, FAudio, FSubtitles, FSubtitle]);
  Constraints.MinWidth := S(860); Constraints.MinHeight := S(420);
  Tell(Translate('Starting a separate decoder process...'));
  FOpen.Source := Source; FOpen.UserAgent := UserAgent; FOpen.Referrer := Referrer;
  if not StartDecoderHost(RuntimeDirectory, FSurface.Handle, FHost, ErrorText) then
  begin Tell(Translate(ErrorText)); Exit; end;
  if not FHost.Open(FOpen) then Tell(FHost.Snapshot.ErrorCode);
  FTimer := TTimer.Create(Self); FTimer.Interval := 150; FTimer.OnTimer := Tick; FTimer.Enabled := True;
end;

destructor TfrmIsolatedPlayer.Destroy;
begin
  if FTimer <> nil then begin FTimer.Enabled := False; FTimer.OnTimer := nil; end;
  // No child worker references the form. The global owned-worker shutdown joins
  // the process even when owner destruction bypasses normal OnCloseQuery.
  if FHost <> nil then FHost.Cancel;
  FHost := nil;
  inherited;
end;

function TfrmIsolatedPlayer.Arrange: Integer;
begin
  var Top := Max(80, FHigh - Panel);
  FSurface.SetBounds(0, 0, FSheet.Width, S(Top));
  var X := BarEdge + 16;
  var Y := Top + BarEdge + 8;
  FSeek.Visible := FStatus = '';
  // Time runs from left to right in every language; so does the line.
  FSeek.SetBounds(S(X), S(Y), S(FWide - 2 * X - ClockWide), S(24));
  Inc(Y, 32);
  Place(FMute, X - 6, Y + 5, 38, 38);
  Place(FVolume, X + 36, Y + 12, 112, 24);
  var Middle := FWide / 2;
  Place(FPlay, Middle - 24, Y, 48, 48);
  Place(FBack, Middle - 24 - 10 - 38, Y + 5, 38, 38);
  Place(FAhead, Middle + 24 + 10, Y + 5, 38, 38);
  Place(FStopButton, Middle + 24 + 10 + 38 + 6, Y + 5, 38, 38);
  X := FWide - X + 4;
  Dec(X, 38); Place(FSubtitle, X, Y + 5, 38, 38);
  Dec(X, 8 + 80); Place(FRate, X, Y + 6, 80, 36);
  var Lists := Ord(FAudio.Visible) + Ord(FSubtitles.Visible);
  if Lists > 0 then
  begin
    var Wide := Min(150, (X - Round(Middle) - 128 - 8 * Lists) div Lists);
    for var List in TArray<TPlayerDropList>.Create(FSubtitles, FAudio) do
      if List.Visible then
      begin
        Dec(X, 8 + Wide);
        Place(List, X, Y + 6, Wide, 36);
      end;
  end;
  Result := FHigh;
end;

procedure TfrmIsolatedPlayer.DrawSheet(Canvas: TCanvas);
begin
  var Top := FHigh - Panel + BarEdge;
  var G := SmoothGraphics(Canvas.Handle);
  try FillRound(G, Spot(BarEdge, Top, FWide - 2 * BarEdge, BarHigh), 14 * CurrentPPI / 96, MakeGDIColor(DP_COLOR_ELEVATED), CardLine);
  finally G.Free; end;
  var Near: Cardinal := DT_LEFT;
  if PlayerIsArabic then Near := DT_RIGHT;
  var X := BarEdge + 16;
  if FStatus <> '' then DrawWords(Canvas, FStatus, Spot(X + 2, Top + 8, FWide - 2 * X - 4, 24), 9, DP_COLOR_MUTED, Near)
  else DrawWords(Canvas, FClock, Rect(S(FWide - X - ClockWide), S(Top + 8), S(FWide - X), S(Top + 32)), 9, DP_COLOR_MUTED, DT_RIGHT, False, True);
  DrawWords(Canvas, IntToStr(FVolume.Position) + '%', Spot(X + 154, Top + 40, 44, 48), 9, DP_COLOR_MUTED, Near, False, True);
end;

procedure TfrmIsolatedPlayer.KeyPress(var Key: Char);
begin
  if (Key = ' ') and FPlay.Enabled and not ((ActiveControl is TPlayerDropList) or (ActiveControl is TPlayerTextButton)) then
  begin Key := #0; PlayPause(nil); end;
  inherited;
end;

procedure TfrmIsolatedPlayer.Tell(const Words: string);
begin
  if Words = FStatus then Exit;
  FStatus := Words;
  FSeek.Visible := Words = '';
  Refresh(8, 24);
end;

procedure TfrmIsolatedPlayer.ShowClock(const Words: string);
begin
  if Words = FClock then Exit;
  FClock := Words;
  Refresh(8, 24);
end;

// One line of the bar, counted from its top.
procedure TfrmIsolatedPlayer.Refresh(Y, High: Integer);
begin
  var Line := Spot(BarEdge + 4, FHigh - Panel + BarEdge + Y, FWide - 2 * BarEdge - 8, High);
  InvalidateRect(FSheet.Handle, Line, False);
end;

procedure TfrmIsolatedPlayer.Jump(Sender: TObject);
begin
  if (FHost <> nil) and FLast.Seekable then
    FHost.Seek(EnsureRange(FLast.TimeMS + TControl(Sender).Tag, 0, Max(Int64(0), FLast.LengthMS)));
end;

procedure TfrmIsolatedPlayer.Closing(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := IsIdle;
  if not CanClose then BeginClose;
end;

procedure TfrmIsolatedPlayer.BeginClose;
begin
  FClosePending := True;
  if FHost <> nil then FHost.Cancel;
  for var Control in TArray<TControl>.Create(FSeek, FPlay, FBack, FAhead, FStopButton, FMute, FVolume, FRate, FAudio, FSubtitles, FSubtitle) do
    Control.Enabled := False;
  Tell(Translate('Stopping isolated decoder...'));
end;

function TfrmIsolatedPlayer.IsIdle: Boolean;
begin Result := (FHost = nil) or FHost.Snapshot.Exited; end;

procedure TfrmIsolatedPlayer.Closed(Sender: TObject; var Action: TCloseAction);
begin Action := caHide; end; // Owner retains one form; no dangling owner field.

procedure TfrmIsolatedPlayer.Tick(Sender: TObject);

  procedure Allow(Control: TControl; Value: Boolean);
  begin
    if Control.Enabled <> Value then Control.Enabled := Value;
  end;

var Key: string;
begin
  if FHost = nil then Exit;
  FLast := FHost.Snapshot;
  if FClosePending then
  begin
    if FLast.Exited then begin FTimer.Enabled := False; Close; end;
    Exit;
  end;
  FUpdating := True;
  try
    var Ready := FLast.Ready and not FLast.Exited;
    Allow(FSeek, FLast.Seekable and (FLast.LengthMS > 0) and not FLast.Exited);
    Allow(FBack, FSeek.Enabled); Allow(FAhead, FSeek.Enabled);
    if FSeek.Enabled and (GetCapture <> FSeek.Handle) then FSeek.Position := EnsureRange(Round(FLast.TimeMS * 10000.0 / FLast.LengthMS), 0, 10000);
    var Loud := FVolume.Position;
    if (FLast.Volume >= 0) and (GetCapture <> FVolume.Handle) and not FVolume.Focused then FVolume.Position := EnsureRange(FLast.Volume, 0, 125);
    if FVolume.Position <> Loud then Refresh(40, 48);
    if FLast.State = 3 then FPlay.IconKind := ikPause else FPlay.IconKind := ikPlay;
    if FLast.Muted then FMute.IconKind := ikMute else FMute.IconKind := ikVolume;
    for var Control in TArray<TControl>.Create(FPlay, FStopButton, FMute, FVolume, FRate, FSubtitle) do Allow(Control, Ready);
    Key := '';
    for var Track in FLast.Tracks do Key := Key + IntToStr(Track.Kind) + ':' + IntToStr(Track.ID) + ':' + Track.Name + #10;
    if Key <> FTrackKey then
    begin
      FTrackKey := Key; FAudio.Items.Clear; FSubtitles.Items.Clear;
      for var Track in FLast.Tracks do
        if Track.Kind = 0 then FAudio.Items.AddObject(Track.Name, TObject(NativeInt(Track.ID)))
        else FSubtitles.Items.AddObject(Track.Name, TObject(NativeInt(Track.ID)));
      // A list stands there only when there is something to choose.
      var Sounds := 0; var Words := 0;
      for var Track in FLast.Tracks do
        if Track.ID >= 0 then if Track.Kind = 0 then Inc(Sounds) else Inc(Words);
      FAudio.Visible := Sounds > 1;
      FSubtitles.Visible := Words > 0;
      Fit;
    end;
    Allow(FAudio, Ready); Allow(FSubtitles, Ready);
    for var I := 0 to FAudio.Items.Count - 1 do if NativeInt(FAudio.Items.Objects[I]) = FLast.AudioTrack then FAudio.ItemIndex := I;
    for var I := 0 to FSubtitles.Items.Count - 1 do if NativeInt(FSubtitles.Items.Objects[I]) = FLast.SubtitleTrack then FSubtitles.ItemIndex := I;
    if FLast.ErrorCode <> '' then Tell(FLast.ErrorCode)
    else if FLast.Exited then Tell(Translate('The isolated decoder exited.'))
    else if FLast.Ready then
    begin
      Tell('');
      ShowClock(#$200E + FormatTime(FLast.TimeMS) + #$200E' / '#$200E + FormatTime(FLast.LengthMS) + #$200E);
    end;
  finally FUpdating := False; end;
end;

procedure TfrmIsolatedPlayer.PlayPause(Sender: TObject);
begin
  if FHost = nil then Exit;
  if FLast.State in [0, 5, 6, 7] then FHost.Open(FOpen) else FHost.Pause(FLast.State = 3);
end;

procedure TfrmIsolatedPlayer.StopPlayback(Sender: TObject);
begin if FHost <> nil then FHost.Stop; end;

procedure TfrmIsolatedPlayer.ChangeSeek(Sender: TObject);
begin
  if not FUpdating and (FHost <> nil) and FLast.Seekable and (FLast.LengthMS > 0) then
    FHost.Seek(Round(FSeek.Position * FLast.LengthMS / 10000.0));
end;

procedure TfrmIsolatedPlayer.ChangeVolume(Sender: TObject);
begin
  if FUpdating then Exit;
  if FHost <> nil then FHost.SetVolume(FVolume.Position);
  if FSurface.HandleAllocated then Refresh(40, 48);
end;

procedure TfrmIsolatedPlayer.ChangeMute(Sender: TObject);
begin if FHost <> nil then FHost.SetMute(not FLast.Muted); end;

procedure TfrmIsolatedPlayer.ChangeRate(Sender: TObject);
const Rates: array[0..5] of Single = (0.5, 0.75, 1, 1.25, 1.5, 2);
begin if not FUpdating and (FHost <> nil) and (FRate.ItemIndex >= 0) then FHost.SetRate(Rates[FRate.ItemIndex]); end;

procedure TfrmIsolatedPlayer.ChangeAudio(Sender: TObject);
begin
  if not FUpdating and (FHost <> nil) and (FAudio.ItemIndex >= 0) then
    FHost.SelectAudioTrack(NativeInt(FAudio.Items.Objects[FAudio.ItemIndex]));
end;

procedure TfrmIsolatedPlayer.ChangeSubtitle(Sender: TObject);
begin
  if not FUpdating and (FHost <> nil) and (FSubtitles.ItemIndex >= 0) then
    FHost.SelectSubtitleTrack(NativeInt(FSubtitles.Items.Objects[FSubtitles.ItemIndex]));
end;

procedure TfrmIsolatedPlayer.AddSubtitle(Sender: TObject);
begin
  if FHost = nil then Exit;
  var Dialog := TOpenDialog.Create(Self);
  try
    Dialog.Filter := LocalizeFilter('Subtitle files|*.srt;*.ass;*.ssa;*.vtt;*.sub|All files|*.*');
    Dialog.Options := [ofFileMustExist, ofPathMustExist, ofNoChangeDir];
    if Dialog.Execute then FHost.AddSubtitle(Dialog.FileName);
  finally Dialog.Free; end;
end;

end.
