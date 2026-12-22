unit SettingsNavigation;

interface

uses System.Classes, System.Types, Winapi.Windows, Winapi.Messages,
  Vcl.Controls, Vcl.Graphics, Vcl.ExtCtrls;

type
  // One buffered surface owns hover, selection and vector icons. No native
  // listbox painting is mixed into the animation.
  TSettingsNavigation = class(TCustomControl)
  private
    FItems: TStringList;
    FCompact: Boolean;
    FItemIndex, FHot: Integer;
    FHover: array of Single;
    FLastTick: Int64;
    FTimer: TTimer;
    FBackBuffer: TBitmap;
    procedure WMEraseBkgnd(var Msg: TWMEraseBkgnd); message WM_ERASEBKGND;
    procedure SetCompact(Value: Boolean);
    procedure Tick(Sender: TObject);
    procedure SetItemIndex(Value: Integer);
    procedure ItemsChanged(Sender: TObject);
    procedure Animate;
    procedure CMMouseLeave(var Msg: TMessage); message CM_MOUSELEAVE;
    procedure WMGetDlgCode(var Msg: TWMGetDlgCode); message WM_GETDLGCODE;
    function RowHeight: Integer;
    function VerticalInset: Integer;
  protected
    // A width change repaints everything; old pixels stayed on screen otherwise.
    procedure Resize; override;
    procedure Paint; override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    property Items: TStringList read FItems;
    property Compact: Boolean read FCompact write SetCompact;
    property ItemIndex: Integer read FItemIndex write SetItemIndex;
    property OnClick;
    property Font;
    property DoubleBuffered;
  end;

implementation

uses System.Math, System.Diagnostics, Vcl.Forms, Winapi.GDIPAPI, Winapi.GDIPOBJ, CurvedControls, PremiumIcons;

const
  RowInset = 9;
  IndicatorLeft = RowInset + 3;
  IndicatorWidth = 3;
  IconCenter = RowInset + 23;
  TextLeft = RowInset + 46;

procedure Rounded(G: TGPGraphics; const R: TRect; Radius: Single; Color: TColor);
var Path: TGPGraphicsPath; Brush: TGPSolidBrush; D: Single;
begin
  Path := TGPGraphicsPath.Create;
  Brush := TGPSolidBrush.Create(MakeGDIColor(Color));
  try
    D := Radius * 2;
    Path.AddArc(R.Left, R.Top, D, D, 180, 90);
    Path.AddArc(R.Right-D, R.Top, D, D, 270, 90);
    Path.AddArc(R.Right-D, R.Bottom-D, D, D, 0, 90);
    Path.AddArc(R.Left, R.Bottom-D, D, D, 90, 90);
    Path.CloseFigure;
    G.FillPath(Brush, Path);
  finally Brush.Free; Path.Free; end;
end;

// Same Lucide geometry used in IPTV. Hover changes ink, never the glyph's
// position/angle (the old translation and gear rotation looked like jitter).
procedure Icon(G: TGPGraphics; Index: Integer; X, Y, Scale, Motion: Single; Color: TColor);
const
  Icons: array[0..13] of TPremiumGlyph = (
    pgSettings2, pgCirclePlay, pgMonitor, pgVolume2, pgCaptions,
    pgNetwork, pgFolder, pgSlidersHorizontal, pgAudioLines, pgType,
    pgAudioWaveform, pgImage, pgClock, pgDownload);
begin
  if (Index >= Low(Icons)) and (Index <= High(Icons)) then
    DrawPremiumGlyph(G, Icons[Index], X, Y, 20 * Scale, MakeGDIColor(Color));
end;

constructor TSettingsNavigation.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := ControlStyle + [csOpaque,csClickEvents];
  // The single retained bitmap is the only paint owner. VCL double buffering
  // would introduce a second copy and extra allocations during the width tween.
  DoubleBuffered := False;
  FBackBuffer := TBitmap.Create;
  FBackBuffer.PixelFormat := pf32bit;
  TabStop := True;
  FItems := TStringList.Create;
  FItems.OnChange := ItemsChanged;
  FItemIndex := -1;
  FHot := -1;
  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.Interval := 16;
  FTimer.OnTimer := Tick;
end;

destructor TSettingsNavigation.Destroy;
begin
  FTimer.Enabled := False;
  FItems.Free;
  FBackBuffer.Free;
  inherited;
end;

function TSettingsNavigation.VerticalInset: Integer;
begin
  Result := MulDiv(48, CurrentPPI, 96);
end;

function TSettingsNavigation.RowHeight: Integer;
begin
  Result := MulDiv(40,CurrentPPI,96);
  if Items.Count > 0 then Result := Max(1,Min(Result,(ClientHeight - VerticalInset - MulDiv(9,CurrentPPI,96)) div Items.Count));
end;

procedure TSettingsNavigation.ItemsChanged(Sender: TObject);
begin SetLength(FHover,FItems.Count); Invalidate; end;

procedure TSettingsNavigation.Animate;
begin
  if not FTimer.Enabled then FLastTick := TStopwatch.GetTimeStamp;
  FTimer.Enabled := True;
end;

procedure TSettingsNavigation.SetCompact(Value: Boolean);
begin
  if FCompact = Value then Exit;
  FCompact := Value;
  Invalidate;
end;

procedure TSettingsNavigation.SetItemIndex(Value: Integer);
begin
  Value := EnsureRange(Value,-1,FItems.Count-1);
  if Value=FItemIndex then Exit;
  FItemIndex := Value;
  Invalidate;
end;

procedure TSettingsNavigation.Tick(Sender: TObject);
var
  Target, Factor: Single;
  Moving: Boolean;
  Now: Int64;
  Dirty: TRect;
begin
  Now := TStopwatch.GetTimeStamp;
  Factor := 1 - Exp(-((Now - FLastTick) / TStopwatch.Frequency) / 0.025);
  FLastTick := Now;
  Moving := False;
  for var I := 0 to High(FHover) do
  begin
    if I = FHot then Target := 1 else Target := 0;
    if FHover[I] = Target then Continue;
    FHover[I] := FHover[I] + (Target - FHover[I]) * Factor;
    if Abs(FHover[I] - Target) < 0.01 then FHover[I] := Target else Moving := True;
    Dirty := Rect(0, VerticalInset + I * RowHeight, Width, VerticalInset + (I + 1) * RowHeight);
    InvalidateRect(Handle, @Dirty, False);
  end;
  FTimer.Enabled := Moving;
end;

procedure TSettingsNavigation.MouseMove(Shift: TShiftState; X,Y: Integer);
var Hot: Integer;
begin
  inherited;
  Hot := (Y - VerticalInset) div RowHeight;
  if (Hot>=FItems.Count) or (Y<VerticalInset) then Hot:=-1;
  if Hot=FHot then Exit;
  FHot:=Hot;
  Hint := '';
  if Hot >= 0 then Hint := FItems[Hot];
  ShowHint := Hot >= 0;
  Application.CancelHint;
  Animate;
end;

procedure TSettingsNavigation.CMMouseLeave(var Msg: TMessage);
begin inherited; FHot:=-1; ShowHint:=False; Animate; end;

procedure TSettingsNavigation.MouseDown(Button: TMouseButton; Shift: TShiftState; X,Y: Integer);
var Index: Integer;
begin
  inherited;
  if Button<>mbLeft then Exit;
  SetFocus;
  if Y < VerticalInset then Exit;
  Index:=(Y - VerticalInset) div RowHeight;
  if (Index<0) or (Index>=FItems.Count) then Exit;
  ItemIndex:=Index;
end;

procedure TSettingsNavigation.WMGetDlgCode(var Msg: TWMGetDlgCode);
begin Msg.Result:=DLGC_WANTARROWS; end;

procedure TSettingsNavigation.KeyDown(var Key: Word; Shift: TShiftState);
var Index: Integer;
begin
  inherited;
  Index:=ItemIndex;
  case Key of
    VK_UP: Dec(Index);
    VK_DOWN: Inc(Index);
    VK_HOME: Index:=0;
    VK_END: Index:=Items.Count-1;
  else Exit;
  end;
  ItemIndex:=EnsureRange(Index,0,Items.Count-1);
  Click;
  Key:=0;
end;

procedure TSettingsNavigation.WMEraseBkgnd(var Msg: TWMEraseBkgnd);
begin
  // Paint copies a fully opaque, complete image in one BitBlt. Never erase
  // the live HWND between frames (Cairo/RTL navigation was flashing).
  Msg.Result := 1;
end;

function SettingsBlendColor(Foreground, Background: TColor; Opacity: Double): TColor;
var
  F, B: Cardinal;
begin
  Opacity := EnsureRange(Opacity, 0.0, 1.0);
  F := ColorToRGB(Foreground);
  B := ColorToRGB(Background);
  Result := TColor(RGB(
    Round(GetRValue(F) * Opacity + GetRValue(B) * (1.0 - Opacity)),
    Round(GetGValue(F) * Opacity + GetGValue(B) * (1.0 - Opacity)),
    Round(GetBValue(F) * Opacity + GetBValue(B) * (1.0 - Opacity))));
end;

procedure TSettingsNavigation.Paint;
var
  G: TGPGraphics;
  B: TCanvas;
  R, TextRect, Clip: TRect;
  S, ExpandedIcon, CollapsedIcon, IconX, Travel: Single;
  Reveal: Double;
  C: TColor;
  Flags: Cardinal;
begin
  if (Width < 1) or (Height < 1) then Exit;
  // Grow only when necessary: the whole 66..262 DPI-scaled rail shares one
  // allocation, rather than allocating a bitmap at every intermediate width.
  var FullRailWidth := Max(Width, MulDiv(262, CurrentPPI, 96));
  if (FBackBuffer.Width < FullRailWidth) or (FBackBuffer.Height < Height) then
    FBackBuffer.SetSize(Max(FullRailWidth, FBackBuffer.Width),
      Max(Height, FBackBuffer.Height));
  B := FBackBuffer.Canvas;
  Clip := Canvas.ClipRect;
  var RowTop := VerticalInset;
  var RowSize := RowHeight;
  B.Brush.Color := DP_COLOR_SURFACE;
  B.Brush.Style := bsSolid;
  B.FillRect(Clip);
  B.Font.Assign(Font);
  S := CurrentPPI / 96;

  // Sidebar labels do not suddenly disappear at the old 125-pixel threshold.
  // Reveal is driven by the *visible* width, including during tween reversal.
  Reveal := EnsureRange((Width - 105 * S) / Max(1.0, 84 * S), 0.0, 1.0);
  Travel := EnsureRange((Width - 54 * S) / Max(1.0, 196 * S), 0.0, 1.0);
  // Endpoint-to-endpoint positioning keeps every glyph monotonic. The A11
  // formula used Width/2 on every frame: in LTR it moved icons outward and
  // then backward during one single open/close gesture (visible wobble).
  CollapsedIcon := 27 * S;
  ExpandedIcon := IconCenter * S;
  if BiDiMode <> bdLeftToRight then ExpandedIcon := (250 - IconCenter) * S;
  IconX := CollapsedIcon + (ExpandedIcon - CollapsedIcon) * Travel;

  G := TGPGraphics.Create(B.Handle);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias);
    G.SetPixelOffsetMode(PixelOffsetModeHighQuality);
    Rounded(G, Rect(0,0,Width,Height), 10*S, DP_COLOR_BG);
    for var I := 0 to FItems.Count - 1 do
    begin
      R := Rect(0, RowTop + I * RowSize, Width,
        RowTop + (I+1) * RowSize);
      if (R.Bottom <= Clip.Top) or (R.Top >= Clip.Bottom) then Continue;
      InflateRect(R, -Round((RowInset+1*(1-Travel))*S), -4);
      if I = FItemIndex then Rounded(G, R, 8*S, DP_COLOR_ELEVATED)
      else if FHover[I] > 0 then Rounded(G, R, 8*S,
        SettingsBlendColor(DP_COLOR_HOVER, DP_COLOR_BG, FHover[I]));
      if (I = FItemIndex) or (FHover[I] > 0.1) then C := DP_COLOR_ACCENT
      else C := DP_COLOR_MUTED;
      Icon(G, I, IconX, RowTop + (I+0.5)*RowSize,
        S, FHover[I], C);
    end;
    if FItemIndex >= 0 then
    begin
      R := Rect(Round((IndicatorLeft-7*(1-Travel))*S),
        Round(RowTop + (FItemIndex+0.5)*RowSize - 9*S),
        Round((IndicatorLeft+IndicatorWidth-7*(1-Travel))*S),
        Round(RowTop + (FItemIndex+0.5)*RowSize + 9*S));
      if BiDiMode <> bdLeftToRight then
        R := Rect(Width-R.Right, R.Top, Width-R.Left, R.Bottom);
      Rounded(G, R, 1.5*S, DP_COLOR_ACCENT);
    end;
  finally
    G.Free;
  end;

  // Free GDI+ before Cairo/other VCL GDI text touches this same bitmap DC.
  // Font remains the actual VCL Cairo font, not an approximate GDI+ fallback.
  if Reveal > 0.02 then
  begin
    B.Brush.Style := bsClear;
    for var I := 0 to FItems.Count - 1 do
    begin
      TextRect := Rect(Round(TextLeft*S), RowTop + I*RowSize,
        Width-Round((RowInset+4)*S), RowTop+(I+1)*RowSize);
      if (TextRect.Bottom <= Clip.Top) or (TextRect.Top >= Clip.Bottom) then Continue;
      if BiDiMode <> bdLeftToRight then
        TextRect := Rect(Width-TextRect.Right, TextRect.Top,
          Width-TextRect.Left, TextRect.Bottom);
      if (TextRect.Right-TextRect.Left < Round(12*S)) then Continue;
      if (I=FItemIndex) or (I=FHot) then C := DP_COLOR_TEXT
      else C := DP_COLOR_MUTED;
      B.Font.Color := SettingsBlendColor(C, DP_COLOR_BG, Reveal);
      Flags := DT_SINGLELINE or DT_VCENTER or DT_END_ELLIPSIS or DT_NOPREFIX;
      if BiDiMode <> bdLeftToRight then
        Flags := Flags or DT_RIGHT or DT_RTLREADING;
      DrawText(B.Handle, PChar(FItems[I]), -1, TextRect, Flags);
    end;
    B.Brush.Style := bsSolid;
  end;

  // Exactly one screen blit per frame: no native label HWNDs, ghost overlays,
  // screenshot transitions or per-frame bitmap allocations.
  BitBlt(Canvas.Handle, Clip.Left, Clip.Top, Clip.Right-Clip.Left,
    Clip.Bottom-Clip.Top, B.Handle, Clip.Left, Clip.Top, SRCCOPY);
end;

procedure TSettingsNavigation.Resize;
begin
  inherited;
  Invalidate;
end;

end.
