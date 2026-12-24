unit EffectsView;

// The drawn parts of the effects window: one bar that holds every page, a head
// card with the switch of the page, the equalizer as one picture with its curve,
// and the values of the other effects as cards. The sliders, labels and check
// boxes of the form stay behind them as the values.

interface

uses Winapi.Windows, Winapi.Messages, System.Classes, System.Types, Vcl.Controls, Vcl.Graphics, Vcl.ExtCtrls, Vcl.StdCtrls,
  Winapi.GDIPAPI, Winapi.GDIPOBJ, CurvedControls, IconSets;

type
  // Name, explanation and switch of a page, with its reset; other controls can
  // stand in FreeRect.
  TEffectHead = class(TCustomControl)
  private
    FGlyph: TUiGlyph;
    FTitle, FHint, FNotice: string;
    FToggle, FChip: TPlayerCheckBox;
    FKnob: Single;
    FMotionAt: Double;
    FHot: Integer; // 1 switch, 2 reset, 3 chip
    FTimer, FNoticeTimer: TTimer;
    FOnReset: TNotifyEvent;
    function PartRect(Part: Integer): TRect;
    function HitRect(Part: Integer): TRect;
    function ChipWidth: Integer;
    procedure Tick(Sender: TObject);
    procedure NoticeOver(Sender: TObject);
    procedure WMEraseBkgnd(var Msg: TWMEraseBkgnd); message WM_ERASEBKGND;
    procedure CMMouseLeave(var Msg: TMessage); message CM_MOUSELEAVE;
    procedure CMFocusChanged(var Msg: TMessage); message CM_FOCUSCHANGED;
  protected
    procedure Paint; override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  public
    Room: Integer; // logical width kept for a control of the form
    constructor Create(AOwner: TComponent); override;
    procedure Setup(Glyph: TUiGlyph; const Title, Hint: string; Toggle, Chip: TPlayerCheckBox; OnReset: TNotifyEvent);
    procedure Refresh;
    procedure Tell(const Text: string); // for a moment in place of the explanation
    function FreeRect: TRect;
    property OnResize; // what stands in FreeRect follows
  end;

  TEffectCard = record
    Slider: TPlayerSlider;
    Name: string;
    Value: TLabel;
    Default, Step: Integer; // Step > 0 adds a button at each end
    Glyph: TUiGlyph;
  end;
  // What the free place after the last card shows.
  TEffectPicture = (epNone, epCompressor, epRoom, epImage, epWide);

  TEffectCards = class(TCustomControl)
  private
    FCards: TArray<TEffectCard>;
    FShown: TArray<Single>;
    FColumns: Integer;
    FInside: Boolean;
    FPicture: TEffectPicture;
    FHot, FHotPart, FCurrent, FDrag: Integer; // part: 0 slider, -1 and 1 the buttons
    FMotionAt: Double;
    FTimer: TTimer;
    function S(Value: Single): Single;
    function CardRect(Index: Integer): TRectF;
    function TrackRect(Index: Integer): TRectF;
    function StepRect(Index, Side: Integer): TRectF;
    function CardAt(X, Y: Integer; out Part: Integer): Integer;
    procedure DragTo(X: Integer);
    procedure PaintPicture(G: TGPGraphics; R: TRectF);
    procedure Tick(Sender: TObject);
    procedure WMEraseBkgnd(var Msg: TWMEraseBkgnd); message WM_ERASEBKGND;
    procedure WMGetDlgCode(var Msg: TWMGetDlgCode); message WM_GETDLGCODE;
    procedure CMMouseLeave(var Msg: TMessage); message CM_MOUSELEAVE;
    procedure CMFocusChanged(var Msg: TMessage); message CM_FOCUSCHANGED;
  protected
    procedure Paint; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure DblClick; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean; override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure Attach(const Cards: TArray<TEffectCard>; Columns: Integer; Picture: TEffectPicture);
    procedure Refresh;
    procedure ResetAll;
    property Inside: Boolean read FInside write FInside; // stands in a card: no cards of its own
  end;

  TEffectsBar = class(TCustomControl)
  private
    FCaptions: TArray<string>;
    FGlyphs: TArray<TUiGlyph>;
    FItemIndex, FHot: Integer;
    FPill: Single; // place of the lit part, in items
    FEdges: TArray<Single>; // where each item starts, from the leading side; the last is the end
    FMotionAt: Double;
    FTimer: TTimer;
    FOnChange: TNotifyEvent;
    procedure Measure;
    procedure CMFontChanged(var Msg: TMessage); message CM_FONTCHANGED;
    function ItemRect(const Index: Single): TRectF;
    function ItemAt(X: Integer): Integer;
    procedure SetItemIndex(Value: Integer);
    procedure Pick(Value: Integer);
    procedure Tick(Sender: TObject);
    procedure WMEraseBkgnd(var Msg: TWMEraseBkgnd); message WM_ERASEBKGND;
    procedure WMGetDlgCode(var Msg: TWMGetDlgCode); message WM_GETDLGCODE;
    procedure CMMouseLeave(var Msg: TMessage); message CM_MOUSELEAVE;
    procedure CMFocusChanged(var Msg: TMessage); message CM_FOCUSCHANGED;
  protected
    procedure Paint; override;
    procedure Resize; override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure SetItems(const Captions: TArray<string>; const Glyphs: TArray<TUiGlyph>);
    property ItemIndex: Integer read FItemIndex write SetItemIndex;
    property OnChange: TNotifyEvent read FOnChange write FOnChange;
  end;

  TEqualizerView = class(TCustomControl)
  private
    FSliders: TArray<TPlayerSlider>;
    FNames: TArray<string>;
    FShown: TArray<Single>;
    FHot, FCurrent, FDrag: Integer;
    FMotionAt: Double;
    FTimer: TTimer;
    function S(Value: Single): Single;
    function PlotTop: Single;
    function PlotBottom: Single;
    function CenterOf(Index: Integer): Single;
    function LevelY(const Level: Single): Single;
    function ColumnAt(X: Integer): Integer;
    procedure DragTo(Y: Integer);
    procedure Tick(Sender: TObject);
    procedure WMEraseBkgnd(var Msg: TWMEraseBkgnd); message WM_ERASEBKGND;
    procedure WMGetDlgCode(var Msg: TWMGetDlgCode); message WM_GETDLGCODE;
    procedure CMMouseLeave(var Msg: TMessage); message CM_MOUSELEAVE;
    procedure CMFocusChanged(var Msg: TMessage); message CM_FOCUSCHANGED;
  protected
    procedure Paint; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure DblClick; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean; override;
  public
    constructor Create(AOwner: TComponent); override;
    // The first one is the preamp, the rest are the bands from low to high.
    procedure Attach(const Sliders: TArray<TPlayerSlider>; const Names: TArray<string>);
    // Call after a value or the on/off state changed.
    procedure Refresh;
  end;

implementation

uses System.SysUtils, System.Math, PlayerLanguage, PremiumParts;

const FrameMs = 15;

function RoundShape(const R: TRectF; Radius: Single): TGPGraphicsPath;
begin
  Result := TGPGraphicsPath.Create;
  var D := Min(Radius * 2, Min(R.Width, R.Height));
  Result.AddArc(R.Left, R.Top, D, D, 180, 90);
  Result.AddArc(R.Right - D, R.Top, D, D, 270, 90);
  Result.AddArc(R.Right - D, R.Bottom - D, D, D, 0, 90);
  Result.AddArc(R.Left, R.Bottom - D, D, D, 90, 90);
  Result.CloseFigure;
end;

procedure FillRound(G: TGPGraphics; const R: TRectF; Radius: Single; Fill: TGPColor; Edge: TGPColor = 0);
begin
  var Path := RoundShape(R, Radius);
  var Brush := TGPSolidBrush.Create(Fill);
  try
    G.FillPath(Brush, Path);
    if Edge <> 0 then
    begin
      var Pen := TGPPen.Create(Edge, 1);
      try G.DrawPath(Pen, Path); finally Pen.Free; end;
    end;
  finally Brush.Free; Path.Free; end;
end;

// A smooth line that never swings past its own points: level parts stay level.
procedure AddSmooth(Path: TGPGraphicsPath; const P: TArray<TGPPointF>);
begin
  var Last := High(P);
  var Slope, Tangent: TArray<Single>;
  SetLength(Slope, Last); SetLength(Tangent, Last + 1);
  for var I := 0 to Last - 1 do Slope[I] := (P[I + 1].Y - P[I].Y) / Max(0.01, P[I + 1].X - P[I].X);
  for var I := 1 to Last - 1 do
    if Slope[I - 1] * Slope[I] > 0 then
      Tangent[I] := 2 * Slope[I - 1] * Slope[I] / (Slope[I - 1] + Slope[I])
    else Tangent[I] := 0;
  for var I := 0 to Last - 1 do
  begin
    var Third := (P[I + 1].X - P[I].X) / 3;
    Path.AddBezier(P[I].X, P[I].Y, P[I].X + Third, P[I].Y + Tangent[I] * Third,
      P[I + 1].X - Third, P[I + 1].Y - Tangent[I + 1] * Third, P[I + 1].X, P[I + 1].Y);
  end;
end;

{ TEffectsBar }

constructor TEffectsBar.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := [csCaptureMouse, csClickEvents, csOpaque];
  DoubleBuffered := True;
  TabStop := True;
  FHot := -1;
  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.Interval := FrameMs;
  FTimer.OnTimer := Tick;
end;

procedure TEffectsBar.SetItems(const Captions: TArray<string>; const Glyphs: TArray<TUiGlyph>);
begin
  FCaptions := Captions;
  FGlyphs := Glyphs;
  FEdges := nil;
  FItemIndex := EnsureRange(FItemIndex, 0, High(FCaptions));
  FPill := FItemIndex;
  FHot := -1;
  Invalidate;
end;

// Long names get more room, so the air around every name is the same.
procedure TEffectsBar.Measure;
begin
  var Count := Length(FCaptions);
  SetLength(FEdges, Count + 1);
  if (Count = 0) or not HandleAllocated then begin FEdges := nil; Exit; end;
  var U: Single := CurrentPPI / 96;
  Canvas.Font.Assign(Font);
  Canvas.Font.Name := PlayerUIFont;
  Canvas.Font.Size := 9;
  FEdges[0] := 4 * U;
  for var I := 0 to Count - 1 do FEdges[I + 1] := FEdges[I] + Canvas.TextWidth(FCaptions[I]) + 24 * U;
  var Spare := (Width - 4 * U - FEdges[Count]) / Count;
  for var I := 1 to Count do FEdges[I] := FEdges[I] + Spare * I;
end;

procedure TEffectsBar.Resize;
begin
  inherited;
  FEdges := nil;
  Invalidate;
end;

procedure TEffectsBar.CMFontChanged(var Msg: TMessage);
begin
  inherited;
  FEdges := nil;
  Invalidate;
end;

function TEffectsBar.ItemRect(const Index: Single): TRectF;
begin
  if FEdges = nil then Measure;
  if FEdges = nil then Exit(TRectF.Empty);
  var Air: Single := 4 * CurrentPPI / 96;
  var N := EnsureRange(Floor(Index), 0, High(FEdges) - 1);
  var Part := Index - N;
  var Start := FEdges[N]; var Finish := FEdges[N + 1];
  if (Part > 0) and (N + 2 <= High(FEdges)) then
  begin
    Start := Start + (FEdges[N + 1] - Start) * Part;
    Finish := Finish + (FEdges[N + 2] - Finish) * Part;
  end;
  if PlayerIsArabic then Result := RectF(Width - Finish, Air, Width - Start, Height - Air)
  else Result := RectF(Start, Air, Finish, Height - Air);
end;

function TEffectsBar.ItemAt(X: Integer): Integer;
begin
  Result := -1;
  for var I := 0 to High(FCaptions) do
  begin
    var R := ItemRect(I);
    if (X >= R.Left) and (X < R.Right) then Exit(I);
  end;
end;

procedure TEffectsBar.SetItemIndex(Value: Integer);
begin
  Value := EnsureRange(Value, 0, Max(0, High(FCaptions)));
  if Value = FItemIndex then Exit;
  FItemIndex := Value;
  if Showing then
  begin
    if not FTimer.Enabled then FMotionAt := MotionClock;
    FTimer.Enabled := True;
  end
  else FPill := Value;
  Invalidate;
end;

procedure TEffectsBar.Pick(Value: Integer);
begin
  if (Value < 0) or (Value > High(FCaptions)) or (Value = FItemIndex) then Exit;
  SetItemIndex(Value);
  if Assigned(FOnChange) then FOnChange(Self);
end;

procedure TEffectsBar.Tick(Sender: TObject);
begin
  var Now := MotionClock;
  FPill := FItemIndex + (FPill - FItemIndex) * Exp(-EnsureRange(Now - FMotionAt, 1, 100) / 45);
  FMotionAt := Now;
  if Abs(FPill - FItemIndex) < 0.004 then
  begin FPill := FItemIndex; FTimer.Enabled := False; end;
  Invalidate;
end;

procedure TEffectsBar.Paint;
begin
  Canvas.Brush.Color := DP_COLOR_SURFACE;
  Canvas.FillRect(ClientRect);
  if FCaptions = nil then Exit;
  var U: Single := CurrentPPI / 96;
  Canvas.Font.Assign(Font);
  Canvas.Font.Name := PlayerUIFont;
  Canvas.Font.Size := 9;
  var Texts: TArray<TRect>;
  SetLength(Texts, Length(FCaptions));
  var G := TGPGraphics.Create(Canvas.Handle);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    G.SetPixelOffsetMode(PixelOffsetModeHalf);
    FillRound(G, RectF(0.5, 0.5, Width - 0.5, Height - 0.5), 10 * U, MakeGDIColor(DP_COLOR_BG), CardLine);
    if (FHot >= 0) and (FHot <> FItemIndex) then
      FillRound(G, ItemRect(FHot), 7 * U, MakeGDIColor(DP_COLOR_HOVER, 110));
    FillRound(G, ItemRect(FPill), 7 * U, MakeGDIColor(SelectedFill));
    for var I := 0 to High(FCaptions) do
    begin
      var R := ItemRect(I);
      var Icon: Single := 17 * U;
      var Gap: Single := 7 * U;
      var TextWidth := Min(Canvas.TextWidth(FCaptions[I]), R.Width - Icon - Gap - 8 * U);
      var Start := R.Left + (R.Width - Icon - Gap - TextWidth) / 2;
      var IconX := Start + Icon / 2;
      var TextX := Start + Icon + Gap;
      if PlayerIsArabic then begin TextX := Start; IconX := Start + TextWidth + Gap + Icon / 2; end;
      Texts[I] := Rect(Floor(TextX), Round(R.Top), Ceil(TextX + TextWidth) + 1, Round(R.Bottom));
      var Ink: TColor := DP_COLOR_MUTED;
      if I = FHot then Ink := DP_COLOR_TEXT;
      if I = FItemIndex then Ink := DP_COLOR_ACCENT;
      DrawUiGlyph(G, FGlyphs[I], IconX, Height / 2, Icon, MakeGDIColor(Ink));
    end;
  finally G.Free; end;
  Canvas.Brush.Style := bsClear;
  for var I := 0 to High(FCaptions) do
  begin
    Canvas.Font.Color := DP_COLOR_MUTED;
    if (I = FHot) or (I = FItemIndex) then Canvas.Font.Color := DP_COLOR_TEXT;
    var Flags: Cardinal := DT_CENTER or DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS or DT_NOPREFIX;
    if PlayerIsArabic then Flags := Flags or DT_RTLREADING;
    DrawText(Canvas.Handle, PChar(FCaptions[I]), -1, Texts[I], Flags);
  end;
end;

procedure TEffectsBar.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  var Hot := ItemAt(X);
  if Hot = FHot then Exit;
  FHot := Hot;
  Invalidate;
end;

procedure TEffectsBar.CMMouseLeave(var Msg: TMessage);
begin
  inherited;
  FHot := -1;
  Invalidate;
end;

procedure TEffectsBar.CMFocusChanged(var Msg: TMessage);
begin
  inherited;
  Invalidate;
end;

procedure TEffectsBar.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if Button <> mbLeft then Exit;
  if CanFocus then SetFocus;
  Pick(ItemAt(X));
end;

procedure TEffectsBar.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited;
  var Step := 0;
  case Key of
    VK_LEFT, VK_UP: Step := -1;
    VK_RIGHT, VK_DOWN: Step := 1;
  else Exit;
  end;
  if PlayerIsArabic and (Key in [VK_LEFT, VK_RIGHT]) then Step := -Step;
  Pick(FItemIndex + Step);
  Key := 0;
end;

procedure TEffectsBar.WMEraseBkgnd(var Msg: TWMEraseBkgnd);
begin Msg.Result := 1; end;

procedure TEffectsBar.WMGetDlgCode(var Msg: TWMGetDlgCode);
begin Msg.Result := DLGC_WANTARROWS; end;

{ TEffectHead }

constructor TEffectHead.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := [csAcceptsControls, csCaptureMouse, csClickEvents, csOpaque];
  DoubleBuffered := True;
  TabStop := True;
  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False; FTimer.Interval := FrameMs; FTimer.OnTimer := Tick;
  FNoticeTimer := TTimer.Create(Self);
  FNoticeTimer.Enabled := False; FNoticeTimer.Interval := 2200; FNoticeTimer.OnTimer := NoticeOver;
end;

procedure TEffectHead.Setup(Glyph: TUiGlyph; const Title, Hint: string; Toggle, Chip: TPlayerCheckBox; OnReset: TNotifyEvent);
begin
  FGlyph := Glyph; FTitle := Title; FHint := Hint; FToggle := Toggle; FChip := Chip; FOnReset := OnReset;
  if FToggle <> nil then FKnob := Ord(FToggle.Checked);
  Invalidate;
end;

procedure TEffectHead.Refresh;
begin
  if (FToggle <> nil) and (FKnob <> Ord(FToggle.Checked)) then
    if Showing then
    begin
      if not FTimer.Enabled then FMotionAt := MotionClock;
      FTimer.Enabled := True;
    end
    else FKnob := Ord(FToggle.Checked);
  Invalidate;
end;

procedure TEffectHead.Tick(Sender: TObject);
begin
  var Now := MotionClock;
  var Target := Ord(FToggle.Checked);
  FKnob := Target + (FKnob - Target) * Exp(-EnsureRange(Now - FMotionAt, 1, 100) / 45);
  FMotionAt := Now;
  if Abs(FKnob - Target) < 0.01 then begin FKnob := Target; FTimer.Enabled := False; end;
  Invalidate;
end;

procedure TEffectHead.Tell(const Text: string);
begin
  FNotice := Text;
  FNoticeTimer.Enabled := False;
  FNoticeTimer.Enabled := True;
  Invalidate;
end;

procedure TEffectHead.NoticeOver(Sender: TObject);
begin
  FNoticeTimer.Enabled := False;
  FNotice := '';
  Invalidate;
end;

function TEffectHead.ChipWidth: Integer;
begin
  Result := 0;
  if FChip = nil then Exit;
  Canvas.Font.Assign(Font); Canvas.Font.Name := PlayerUIFont; Canvas.Font.Size := 9;
  Result := Canvas.TextWidth(Translate(FChip.Caption)) + MulDiv(24, CurrentPPI, 96);
end;

// From the far end inwards: switch, reset, chip.
function TEffectHead.PartRect(Part: Integer): TRect;

  function S(Value: Integer): Integer;
  begin Result := MulDiv(Value, CurrentPPI, 96); end;

begin
  Result := TRect.Empty;
  var Right := Width - S(16);
  if Part = 1 then
  begin
    // The switch stands right beside the name it belongs to.
    if FToggle = nil then Exit;
    var Limit := Width - S(16);
    if Assigned(FOnReset) or (FChip <> nil) or (Room > 0) then
    begin
      var Next := FreeRect;
      if Room = 0 then Next := PartRect(2 + Ord(FChip <> nil));
      if PlayerIsArabic then Limit := Width - Next.Right else Limit := Next.Left;
      Dec(Limit, S(12));
    end;
    Canvas.Font.Assign(Font);
    Canvas.Font.Name := PlayerUIFont;
    Canvas.Font.Size := 11; Canvas.Font.Style := [fsBold];
    var X := Min(S(66) + Canvas.TextWidth(FTitle) + S(14), Limit - S(28));
    Result := Bounds(X, Height div 2 - S(11 + 7), S(28), S(14));
    if PlayerIsArabic then Result := Rect(Width - Result.Right, Result.Top, Width - Result.Left, Result.Bottom);
    Exit;
  end;
  var W := S(34) * Ord(Assigned(FOnReset)); var H := S(34);
  if Part > 2 then
  begin
    Dec(Right, W + S(8));
    W := ChipWidth;
  end;
  if W = 0 then Exit;
  Result := Bounds(Right - W, (Height - H) div 2, W, H);
  if PlayerIsArabic then Result := Rect(Width - Result.Right, Result.Top, Width - Result.Left, Result.Bottom);
end;

// A slim switch is still easy to hit.
function TEffectHead.HitRect(Part: Integer): TRect;
begin
  Result := PartRect(Part);
  if (Part = 1) and not Result.IsEmpty then InflateRect(Result, MulDiv(8, CurrentPPI, 96), MulDiv(9, CurrentPPI, 96));
end;

function TEffectHead.FreeRect: TRect;
begin
  var Last := PartRect(2);
  if FChip <> nil then Last := PartRect(3);
  var H := MulDiv(34, CurrentPPI, 96);
  var W := MulDiv(Room, CurrentPPI, 96);
  var Gap := MulDiv(8, CurrentPPI, 96);
  if PlayerIsArabic then Result := Bounds(Last.Right + Gap, (Height - H) div 2, W, H)
  else Result := Bounds(Last.Left - Gap - W, (Height - H) div 2, W, H);
end;

procedure TEffectHead.Paint;
begin
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := DP_COLOR_SURFACE;
  Canvas.FillRect(ClientRect);
  var U: Single := CurrentPPI / 96;
  var On_ := (FToggle = nil) or FToggle.Checked;
  var Tint: TColor := DP_COLOR_MUTED;
  if On_ then Tint := DP_COLOR_ACCENT;
  var BadgeX: Single := 34 * U;
  if PlayerIsArabic then BadgeX := Width - BadgeX;
  var G := TGPGraphics.Create(Canvas.Handle);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    G.SetPixelOffsetMode(PixelOffsetModeHalf);
    FillRound(G, RectF(0.5, 0.5, Width - 0.5, Height - 0.5), 12 * U, MakeGDIColor(DP_COLOR_ELEVATED), CardLine);
    FillRound(G, RectF(BadgeX - 20 * U, Height / 2 - 20 * U, BadgeX + 20 * U, Height / 2 + 20 * U), 11 * U,
      MakeGDIColor(Tint, 38));
    DrawUiGlyph(G, FGlyph, BadgeX, Height / 2, 22 * U, MakeGDIColor(Tint));
    if FToggle <> nil then
    begin
      var R := PartRect(1);
      DrawSwitch(G, R.Left, R.Top, U, MotionCurve(FKnob), Ord(FHot = 1), True, PlayerIsArabic);
    end;
    if Assigned(FOnReset) then
    begin
      var R := RectF(PartRect(2).Left, PartRect(2).Top, PartRect(2).Right, PartRect(2).Bottom);
      var Ink: TColor := DP_COLOR_MUTED;
      if FHot = 2 then begin Ink := DP_COLOR_TEXT; FillRound(G, R, 8 * U, MakeGDIColor(DP_COLOR_HOVER)); end;
      DrawUiGlyph(G, ugReset, R.CenterPoint.X, R.CenterPoint.Y, 18 * U, MakeGDIColor(Ink));
    end;
    if FChip <> nil then
    begin
      var R := RectF(PartRect(3).Left + 0.5, PartRect(3).Top + 0.5, PartRect(3).Right - 0.5, PartRect(3).Bottom - 0.5);
      if FChip.Checked then FillRound(G, R, 8 * U, MakeGDIColor(SelectedFill(Ord(FHot = 3))))
      else if FHot = 3 then FillRound(G, R, 8 * U, MakeGDIColor(DP_COLOR_HOVER), MakeGDIColor(DP_COLOR_BORDER))
      else FillRound(G, R, 8 * U, MakeGDIColor(DP_COLOR_SURFACE), MakeGDIColor(DP_COLOR_BORDER));
    end;
  finally G.Free; end;

  Canvas.Brush.Style := bsClear;
  Canvas.Font.Assign(Font);
  Canvas.Font.Name := PlayerUIFont;
  var Flags: Cardinal := DT_SINGLELINE or DT_VCENTER or DT_END_ELLIPSIS or DT_NOPREFIX;
  if PlayerIsArabic then Flags := Flags or DT_RIGHT or DT_RTLREADING;
  // The words end where the first thing at the other side begins.
  var Edge := Rect(Width - Round(4 * U), 0, Width - Round(4 * U), 0);
  if PlayerIsArabic then Edge := Rect(Round(4 * U), 0, Round(4 * U), 0);
  if Assigned(FOnReset) then Edge := PartRect(2);
  if FChip <> nil then Edge := PartRect(3);
  if Room > 0 then Edge := FreeRect;
  var Words := Rect(Round(66 * U), 0, Edge.Left - Round(12 * U), Height);
  if PlayerIsArabic then Words := Rect(Edge.Right + Round(12 * U), 0, Width - Round(66 * U), Height);
  var Upper := Words; Upper.Top := Round(Height / 2 - 23 * U); Upper.Bottom := Height div 2 + Round(1 * U);
  var Lower := Words; Lower.Top := Height div 2 + Round(1 * U); Lower.Bottom := Round(Height / 2 + 21 * U);
  if FToggle <> nil then
    if PlayerIsArabic then Upper.Left := PartRect(1).Right + Round(8 * U) else Upper.Right := PartRect(1).Left - Round(8 * U);
  Canvas.Font.Size := 11; Canvas.Font.Style := [fsBold];
  Canvas.Font.Color := DP_COLOR_TEXT;
  DrawText(Canvas.Handle, PChar(FTitle), -1, Upper, Flags);
  Canvas.Font.Size := 9; Canvas.Font.Style := [];
  Canvas.Font.Color := DP_COLOR_MUTED;
  var Line := FHint;
  if FNotice <> '' then begin Line := FNotice; Canvas.Font.Color := DP_COLOR_ACCENT; end;
  DrawText(Canvas.Handle, PChar(Line), -1, Lower, Flags);
  if FChip <> nil then
  begin
    var R := PartRect(3);
    Canvas.Font.Color := DP_COLOR_MUTED;
    if FChip.Checked then Canvas.Font.Color := DP_COLOR_TEXT;
    var Name := Translate(FChip.Caption);
    DrawText(Canvas.Handle, PChar(Name), -1, R, DT_CENTER or DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX);
  end;
end;

procedure TEffectHead.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  var Hot := 0;
  for var I := 1 to 3 do
    if HitRect(I).Contains(Point(X, Y)) then Hot := I;
  if Hot = FHot then Exit;
  FHot := Hot;
  if Hot > 0 then Cursor := crHandPoint else Cursor := crDefault;
  Hint := '';
  if Hot = 2 then Hint := Translate('Reset');
  ShowHint := Hot = 2;
  Invalidate;
end;

procedure TEffectHead.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if Button <> mbLeft then Exit;
  if CanFocus then SetFocus;
  var Spot := Point(X, Y);
  if HitRect(1).Contains(Spot) then FToggle.Checked := not FToggle.Checked
  else if HitRect(2).Contains(Spot) then FOnReset(Self)
  else if HitRect(3).Contains(Spot) then FChip.Checked := not FChip.Checked;
  Refresh;
end;

procedure TEffectHead.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited;
  if (Key <> VK_SPACE) or (FToggle = nil) then Exit;
  FToggle.Checked := not FToggle.Checked;
  Key := 0;
  Refresh;
end;

procedure TEffectHead.CMMouseLeave(var Msg: TMessage);
begin
  inherited;
  FHot := 0;
  Invalidate;
end;

procedure TEffectHead.CMFocusChanged(var Msg: TMessage);
begin
  inherited;
  Invalidate;
end;

procedure TEffectHead.WMEraseBkgnd(var Msg: TWMEraseBkgnd);
begin Msg.Result := 1; end;

{ TEffectCards }

constructor TEffectCards.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := [csCaptureMouse, csClickEvents, csDoubleClicks, csOpaque];
  DoubleBuffered := True;
  TabStop := True;
  FHot := -1; FDrag := -1; FColumns := 2;
  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False; FTimer.Interval := FrameMs; FTimer.OnTimer := Tick;
end;

procedure TEffectCards.Attach(const Cards: TArray<TEffectCard>; Columns: Integer; Picture: TEffectPicture);
begin
  FCards := Cards; FColumns := Columns; FPicture := Picture;
  SetLength(FShown, Length(Cards));
  for var I := 0 to High(Cards) do
  begin
    FShown[I] := Cards[I].Slider.Position;
    FCards[I].Name := FCards[I].Name.TrimRight([':', ' ']);
  end;
  Invalidate;
end;

procedure TEffectCards.Refresh;
begin
  if Showing then
  begin
    if not FTimer.Enabled then FMotionAt := MotionClock;
    FTimer.Enabled := True;
  end
  else
    for var I := 0 to High(FCards) do FShown[I] := FCards[I].Slider.Position;
  Invalidate;
end;

procedure TEffectCards.ResetAll;
begin
  for var Card in FCards do Card.Slider.Position := Card.Default;
  Refresh;
end;

procedure TEffectCards.Tick(Sender: TObject);
begin
  var Now := MotionClock;
  var Keep := Exp(-EnsureRange(Now - FMotionAt, 1, 100) / 45);
  FMotionAt := Now;
  var Moving := False;
  for var I := 0 to High(FCards) do
  begin
    var Slider := FCards[I].Slider;
    var Target: Single := Slider.Position;
    if I = FDrag then FShown[I] := Target else FShown[I] := Target + (FShown[I] - Target) * Keep;
    if Abs(FShown[I] - Target) < (Slider.Max - Slider.Min) / 1000 then FShown[I] := Target else Moving := True;
  end;
  FTimer.Enabled := Moving;
  Invalidate;
end;

function TEffectCards.S(Value: Single): Single;
begin Result := Value * CurrentPPI / 96; end;

function TEffectCards.CardRect(Index: Integer): TRectF;
begin
  if FInside then
  begin
    // Full rows first; what is left shares the last row evenly.
    var Row := Index div FColumns;
    var Lines_ := (Length(FCards) + FColumns - 1) div FColumns;
    var Count := Min(FColumns, Length(FCards) - Row * FColumns);
    var Space := S(18);
    var Part := (Width - Space * (Count - 1)) / Count;
    var Place := Index mod FColumns;
    if PlayerIsArabic then Place := Count - 1 - Place;
    Result := RectF(Place * (Part + Space), Row * Height / Lines_, 0, 0);
    Result.Width := Part;
    Result.Height := Height / Lines_;
    Exit;
  end;
  var Total := Length(FCards) + Ord(FPicture <> epNone);
  var Rows := Max(1, (Total + FColumns - 1) div FColumns);
  var Gap := S(10);
  var Limit := S(96);
  if FColumns = 1 then Limit := S(128);
  var H := Min(Limit, (Height - Gap * (Rows - 1)) / Rows);
  var W := (Width - Gap * (FColumns - 1)) / FColumns;
  var Column := Index mod FColumns;
  if PlayerIsArabic then Column := FColumns - 1 - Column;
  Result := RectF(Column * (W + Gap), (Index div FColumns) * (H + Gap), 0, 0);
  Result.Width := W;
  Result.Height := H;
  // An even number of cards leaves a whole row to the picture.
  if (Index = Length(FCards)) and (Index mod FColumns = 0) then
  begin
    Result.Left := 0; Result.Width := Width;
  end;
end;

function TEffectCards.StepRect(Index, Side: Integer): TRectF;
begin
  var R := CardRect(Index);
  Result := RectF(R.Left + S(16), R.Bottom - S(46), R.Left + S(76), R.Bottom - S(14));
  if Side > 0 then Result := RectF(R.Right - S(76), Result.Top, R.Right - S(16), Result.Bottom);
end;

function TEffectCards.TrackRect(Index: Integer): TRectF;
begin
  var R := CardRect(Index);
  var Middle := R.Bottom - R.Height * 0.27;
  if FCards[Index].Step > 0 then
  begin
    Middle := StepRect(Index, 1).CenterPoint.Y;
    R.Left := R.Left + S(74); R.Right := R.Right - S(74);
  end;
  var Air := S(24);
  if FInside then Air := S(9);
  Result := RectF(R.Left + Air, Middle - S(2), R.Right - Air, Middle + S(2));
end;

function TEffectCards.CardAt(X, Y: Integer; out Part: Integer): Integer;
begin
  Part := 0;
  for var I := 0 to High(FCards) do
    if CardRect(I).Contains(PointF(X, Y)) then
    begin
      if FCards[I].Step > 0 then
        for var Side in [-1, 1] do
          if StepRect(I, Side).Contains(PointF(X, Y)) then Part := Side;
      Exit(I);
    end;
  Result := -1;
end;

// What the values do: the output of the compressor, the echo of the room, or
// colours as the picture settings change them.
procedure TEffectCards.PaintPicture(G: TGPGraphics; R: TRectF);

  function Value(Index: Integer): Single;
  begin Result := FShown[Index]; end;

begin
  var Live := FCards[0].Slider.Enabled;
  var Accent: TColor := DP_COLOR_ACCENT;
  if not Live then Accent := DP_COLOR_SCROLL;
  R.Inflate(-S(14), -S(12));
  if (R.Width < S(40)) or (R.Height < S(16)) then Exit;
  case FPicture of
    epCompressor:
      begin
        // Loudness in from -60 to 0 dB, across; loudness out, upwards.
        var Threshold := Value(3); var Ratio := Max(1, Value(4)); var Knee := Max(1, Value(5)); var Gain := Value(6);
        var P: TArray<TGPPointF>;
        SetLength(P, 61);
        for var I := 0 to 60 do
        begin
          var Level: Single := I - 60;
          var Over := Level - Threshold;
          var Out_ := Level;
          if Over >= Knee / 2 then Out_ := Threshold + Over / Ratio
          else if Over > -Knee / 2 then Out_ := Level + (1 / Ratio - 1) * Sqr(Over + Knee / 2) / (2 * Knee);
          Out_ := EnsureRange(Out_ + Gain, -60, 12);
          P[I] := MakePoint(R.Left + R.Width * I / 60, R.Bottom - R.Height * (Out_ + 60) / 72);
        end;
        var Grid := TGPPen.Create(MakeGDIColor(DP_COLOR_TEXT, 40), 1);
        var Pen := TGPPen.Create(MakeGDIColor(Accent), S(2));
        var Area := TGPGraphicsPath.Create;
        var Shade := TGPSolidBrush.Create(MakeGDIColor(Accent, 36));
        try
          var X := R.Left + R.Width * (Threshold + 60) / 60;
          Grid.SetDashStyle(DashStyleDash);
          G.DrawLine(Grid, X, R.Top, X, R.Bottom);
          G.DrawLine(Grid, R.Left, R.Bottom, R.Right, R.Bottom - R.Height * 60 / 72);
          Area.AddLines(PGPPointF(@P[0]), Length(P));
          Area.AddLine(R.Right, R.Bottom, R.Left, R.Bottom);
          Area.CloseFigure;
          G.FillPath(Shade, Area);
          G.DrawLines(Pen, PGPPointF(@P[0]), Length(P));
        finally Shade.Free; Area.Free; Pen.Free; Grid.Free; end;
      end;
    epRoom:
      begin
        // The sound itself first, then its echoes dying away.
        var Count := Max(8, Floor(R.Width / S(7)));
        for var I := 0 to Count - 1 do
        begin
          var Tall := Value(3) / 100;
          if I > 0 then
            Tall := Value(2) / 100 * Exp(-I / Count * (1.2 + 5 * Value(4) / 100) / (0.25 + Value(0) / 100)) *
              (0.72 + 0.28 * Cos(I * 2.4));
          Tall := Max(S(3), R.Height * Tall);
          var X := R.Left + R.Width * I / Count;
          var Alpha := 255;
          if I > 0 then Alpha := 150;
          FillRound(G, RectF(X, R.CenterPoint.Y - Tall / 2, X + S(3.5), R.CenterPoint.Y + Tall / 2), S(1.75), MakeGDIColor(Accent, Alpha));
        end;
      end;
    epWide:
      begin
        // Left and right of the listener: how far the sound reaches.
        var Reach := EnsureRange(0.25 + Value(0) / 200 + Value(1) / 250 + (100 - Value(2)) / 500, 0.2, 1);
        var Count := Floor(R.Width / 2 / S(8));
        for var I := -Count to Count do
        begin
          var Far := Abs(I) / Max(1, Count);
          var Tall := R.Height * Exp(-Sqr(Far / Reach) * 1.8) * (0.62 + 0.38 * Cos(I * 1.9));
          Tall := Max(S(3), Tall);
          var X := R.CenterPoint.X + I * S(8);
          var Alpha := Round(235 - 150 * Far);
          FillRound(G, RectF(X - S(1.75), R.CenterPoint.Y - Tall / 2, X + S(1.75), R.CenterPoint.Y + Tall / 2), S(1.75), MakeGDIColor(Accent, Alpha));
        end;
      end;
    epImage:
      begin
        var Clip := RoundShape(R, S(7));
        var Brush := TGPSolidBrush.Create(MakeColor(255, 0, 0, 0));
        var State := G.Save;
        try
          G.SetClip(Clip);
          G.SetSmoothingMode(SmoothingModeNone);
          var Cells := 48;
          for var Row := 0 to 1 do
            for var I := 0 to Cells - 1 do
            begin
              // Upper half the colours, lower half black to white.
              var C: array[0..2] of Single;
              for var K := 0 to 2 do
                if Row = 1 then C[K] := I / (Cells - 1)
                else C[K] := EnsureRange(0.5 + 0.62 * Cos(2 * Pi * (I / Cells - K / 3)), 0, 1);
              if Live then
              begin
                var Turn := DegToRad(Value(2));
                var Grey := 0.299 * C[0] + 0.587 * C[1] + 0.114 * C[2];
                var CosT := Cos(Turn); var SinT := Sin(Turn);
                var A := (C[0] - Grey) * 0.877; var B := (C[2] - Grey) * 0.492;
                var V := (A * CosT - B * SinT) * Value(3) / 100; var W := (A * SinT + B * CosT) * Value(3) / 100;
                Grey := (Grey - 0.5) * Value(0) / 100 + 0.5 + Value(1) / 100 - 1;
                C[0] := Grey + V / 0.877; C[2] := Grey + W / 0.492;
                C[1] := (Grey - 0.299 * C[0] - 0.114 * C[2]) / 0.587;
                for var K := 0 to 2 do
                  C[K] := Power(EnsureRange(C[K], 0, 1), 1 / Max(0.01, Value(4) / 100));
              end;
              Brush.SetColor(MakeColor(IfThen(Live, 255, 90), Round(255 * C[0]), Round(255 * C[1]), Round(255 * C[2])));
              var X := Round(R.Left + R.Width * I / Cells); var Next := Round(R.Left + R.Width * (I + 1) / Cells);
              G.FillRectangle(Brush, X, Round(R.Top + R.Height / 2 * Row), Next - X,
                Round(R.Top + R.Height / 2 * (Row + 1)) - Round(R.Top + R.Height / 2 * Row));
            end;
        finally G.Restore(State); Brush.Free; Clip.Free; end;
      end;
  end;
end;

procedure TEffectCards.Paint;
begin
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := DP_COLOR_SURFACE;
  if FInside then Canvas.Brush.Color := DP_COLOR_ELEVATED;
  Canvas.FillRect(ClientRect);
  if FCards = nil then Exit;
  var Side_ := S(14);
  if FInside then Side_ := 0;
  Canvas.Font.Assign(Font);
  Canvas.Font.Name := PlayerUIFont;
  Canvas.Font.Size := 9;
  Canvas.Font.Style := [fsBold];
  var Pills: TArray<TRectF>;
  SetLength(Pills, Length(FCards));
  var Badge: Single := 0;
  if FColumns = 1 then Badge := S(40);
  var G := TGPGraphics.Create(Canvas.Handle);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    G.SetPixelOffsetMode(PixelOffsetModeHalf);
    for var I := 0 to High(FCards) do
    begin
      var Slider := FCards[I].Slider;
      var Live := Slider.Enabled;
      var Near := Live and ((I = FDrag) or ((FDrag < 0) and (I = FHot)) or (Focused and (I = FCurrent)));
      var Accent: TColor := DP_COLOR_ACCENT;
      if not Live then Accent := DP_COLOR_SCROLL;
      var R := CardRect(I);
      var Face := R; Face.Inflate(-0.5, -0.5);
      var Fill: TColor := DP_COLOR_ELEVATED;
      if Near then Fill := MixColor(DP_COLOR_ELEVATED, DP_COLOR_HOVER, 0.45);
      if not FInside then FillRound(G, Face, S(12), MakeGDIColor(Fill), CardLine);
      var Line := TrackRect(I);

      // Value at the far end of the first line.
      var Wide := Max(S(52), Canvas.TextWidth(FCards[I].Value.Caption) + S(18));
      var Middle := (R.Top + Line.Top) / 2 + S(1);
      if FCards[I].Step > 0 then Middle := (R.Top + StepRect(I, 1).Top) / 2 + S(2);
      Pills[I] := RectF(R.Right - Side_ - Wide, Middle - S(12), R.Right - Side_, Middle + S(12));
      if PlayerIsArabic then Pills[I] := RectF(R.Left + Side_, Middle - S(12), R.Left + Side_ + Wide, Middle + S(12));
      if Live and (Slider.Position <> FCards[I].Default) then
        FillRound(G, Pills[I], S(7), MakeGDIColor(SelectedFill))
      else FillRound(G, Pills[I], S(7), MakeGDIColor(DP_COLOR_SURFACE));
      if Badge > 0 then
      begin
        var X := R.Left + S(32);
        if PlayerIsArabic then X := R.Right - S(32);
        FillRound(G, RectF(X - S(16), Middle - S(16), X + S(16), Middle + S(16)), S(9), MakeGDIColor(DP_COLOR_ACCENT, 34));
        DrawUiGlyph(G, FCards[I].Glyph, X, Middle, S(18), MakeGDIColor(DP_COLOR_ACCENT));
      end;

      var Span := Slider.Max - Slider.Min;
      var Zero: Single := Slider.Min;
      if (Slider.Min < 0) and (Slider.Max > 0) then Zero := 0;
      var X := Line.Left + Line.Width * (FShown[I] - Slider.Min) / Span;
      var From := Line.Left + Line.Width * (Zero - Slider.Min) / Span;
      FillRound(G, Line, S(2), MakeGDIColor(DP_COLOR_TEXT, 42));
      if Abs(X - From) > 1 then
        FillRound(G, RectF(Min(X, From), Line.Top, Max(X, From), Line.Bottom), S(2), MakeGDIColor(Accent));
      // A small mark where the value started.
      var Mark := Line.Left + Line.Width * (FCards[I].Default - Slider.Min) / Span;
      FillRound(G, RectF(Mark - S(1), Line.Bottom + S(5), Mark + S(1), Line.Bottom + S(9)), S(1), MakeGDIColor(DP_COLOR_TEXT, 90));
      var Knob: Single := S(7);
      var Brush := TGPSolidBrush.Create(MakeGDIColor(Accent, 60));
      try
        if Near and (FHotPart = 0) then
        begin
          G.FillEllipse(Brush, X - S(12), Line.CenterPoint.Y - S(12), S(24), S(24));
          Knob := S(8);
        end;
        Brush.SetColor(MakeGDIColor(Accent));
        G.FillEllipse(Brush, X - Knob, Line.CenterPoint.Y - Knob, 2 * Knob, 2 * Knob);
        if Live then Brush.SetColor(MakeColor(255, 255, 255, 255)) else Brush.SetColor(MakeGDIColor(DP_COLOR_MUTED));
        Knob := Knob - S(2.5);
        G.FillEllipse(Brush, X - Knob, Line.CenterPoint.Y - Knob, 2 * Knob, 2 * Knob);
      finally Brush.Free; end;
      if FCards[I].Step > 0 then
        for var Side in [-1, 1] do
        begin
          Fill := DP_COLOR_SURFACE;
          if (I = FHot) and (FHotPart = Side) then Fill := DP_COLOR_HOVER;
          var B := StepRect(I, Side); B.Inflate(-0.5, -0.5);
          FillRound(G, B, S(8), MakeGDIColor(Fill), MakeGDIColor(DP_COLOR_BORDER));
        end;
    end;
    if FPicture <> epNone then
    begin
      var R := CardRect(Length(FCards));
      R.Inflate(-0.5, -0.5);
      FillRound(G, R, S(12), MakeGDIColor(DP_COLOR_BG), CardLine);
      PaintPicture(G, R);
    end;
  finally G.Free; end;

  Canvas.Brush.Style := bsClear;
  for var I := 0 to High(FCards) do
  begin
    var R := CardRect(I);
    var Live := FCards[I].Slider.Enabled;
    var P := Pills[I].Round;
    Canvas.Font.Size := 9; Canvas.Font.Style := [fsBold];
    Canvas.Font.Color := DP_COLOR_MUTED;
    if Live then Canvas.Font.Color := DP_COLOR_TEXT;
    DrawText(Canvas.Handle, PChar(FCards[I].Value.Caption), -1, P, DT_CENTER or DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX);
    Canvas.Font.Size := 10; Canvas.Font.Style := [];
    var Words := Rect(Round(R.Left + Side_ + S(4) + Badge), P.Top, P.Left - Round(S(8)), P.Bottom);
    var Flags: Cardinal := DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS or DT_NOPREFIX;
    if PlayerIsArabic then
    begin
      Words := Rect(P.Right + Round(S(8)), P.Top, Round(R.Right - Side_ - S(4) - Badge), P.Bottom);
      Flags := Flags or DT_RIGHT or DT_RTLREADING;
    end;
    DrawText(Canvas.Handle, PChar(FCards[I].Name), -1, Words, Flags);
    if FCards[I].Step > 0 then
      for var Side in [-1, 1] do
      begin
        var B := StepRect(I, Side).Round;
        Canvas.Font.Size := 9;
        Canvas.Font.Color := DP_COLOR_TEXT;
        var Sign_ := '+';
        if Side < 0 then Sign_ := #$2212;
        var Text := Sign_ + IntToStr(FCards[I].Step);
        DrawText(Canvas.Handle, PChar(Text), -1, B, DT_CENTER or DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX);
      end;
  end;
end;

procedure TEffectCards.DragTo(X: Integer);
begin
  if FDrag < 0 then Exit;
  var Slider := FCards[FDrag].Slider;
  var Line := TrackRect(FDrag);
  var Position := Slider.Min + (X - Line.Left) / Max(1, Line.Width) * (Slider.Max - Slider.Min);
  Slider.Position := EnsureRange(Round(Position), Slider.Min, Slider.Max);
  Refresh;
end;

procedure TEffectCards.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if Button <> mbLeft then Exit;
  if CanFocus then SetFocus;
  var Part: Integer;
  var Card := CardAt(X, Y, Part);
  if (Card < 0) or not FCards[Card].Slider.Enabled then Exit;
  FCurrent := Card;
  if Part <> 0 then
  begin
    FCards[Card].Slider.Position := FCards[Card].Slider.Position + Part * FCards[Card].Step;
    Refresh;
    Exit;
  end;
  // Only the slider itself takes hold, not the words above it.
  var Line := TrackRect(Card);
  if (ssDouble in Shift) or (Abs(Y - Line.CenterPoint.Y) > S(15)) then Exit;
  FDrag := Card;
  var Slider := FCards[Card].Slider;
  if Abs(Line.Left + Line.Width * (Slider.Position - Slider.Min) / (Slider.Max - Slider.Min) - X) > S(8) then DragTo(X);
  Invalidate;
end;

procedure TEffectCards.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if FDrag >= 0 then begin DragTo(X); Exit; end;
  var Part: Integer;
  var Hot := CardAt(X, Y, Part);
  if (Hot >= 0) and FCards[Hot].Slider.Enabled and
    ((Part <> 0) or (Abs(Y - TrackRect(Hot).CenterPoint.Y) <= S(15))) then Cursor := crHandPoint
  else Cursor := crDefault;
  if (Hot = FHot) and (Part = FHotPart) then Exit;
  FHot := Hot; FHotPart := Part;
  Invalidate;
end;

procedure TEffectCards.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  FDrag := -1;
  Invalidate;
end;

// Twice on a card brings its own value back.
procedure TEffectCards.DblClick;
begin
  inherited;
  var Part: Integer;
  var Spot := ScreenToClient(Mouse.CursorPos);
  var Card := CardAt(Spot.X, Spot.Y, Part);
  if (Card < 0) or not FCards[Card].Slider.Enabled then Exit;
  FDrag := -1;
  // Two quick presses on a button are two steps; MouseDown already did both.
  if Part = 0 then FCards[Card].Slider.Position := FCards[Card].Default;
  Refresh;
end;

procedure TEffectCards.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited;
  if FCards = nil then Exit;
  var Slider := FCards[FCurrent].Slider;
  var Step := Max(1, (Slider.Max - Slider.Min) div 100);
  case Key of
    VK_UP: FCurrent := Max(0, FCurrent - 1);
    VK_DOWN: FCurrent := Min(High(FCards), FCurrent + 1);
    VK_LEFT: if Slider.Enabled then Slider.Position := Slider.Position - Step;
    VK_RIGHT: if Slider.Enabled then Slider.Position := Slider.Position + Step;
    VK_HOME, VK_DELETE: if Slider.Enabled then Slider.Position := FCards[FCurrent].Default;
  else Exit;
  end;
  Key := 0;
  Refresh;
end;

function TEffectCards.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean;
begin
  Result := True;
  var Part: Integer;
  var Spot := ScreenToClient(MousePos);
  var Card := CardAt(Spot.X, Spot.Y, Part);
  if (Card < 0) or not FCards[Card].Slider.Enabled then Exit;
  var Slider := FCards[Card].Slider;
  Slider.Position := Slider.Position + Sign(WheelDelta) * Max(1, (Slider.Max - Slider.Min) div 100);
  Refresh;
end;

procedure TEffectCards.CMMouseLeave(var Msg: TMessage);
begin
  inherited;
  FHot := -1; FHotPart := 0;
  Invalidate;
end;

procedure TEffectCards.CMFocusChanged(var Msg: TMessage);
begin
  inherited;
  Invalidate;
end;

procedure TEffectCards.WMEraseBkgnd(var Msg: TWMEraseBkgnd);
begin Msg.Result := 1; end;

procedure TEffectCards.WMGetDlgCode(var Msg: TWMGetDlgCode);
begin Msg.Result := DLGC_WANTARROWS; end;

{ TEqualizerView }

constructor TEqualizerView.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := [csCaptureMouse, csClickEvents, csDoubleClicks, csOpaque];
  DoubleBuffered := True;
  TabStop := True;
  FHot := -1; FDrag := -1; FCurrent := 1;
  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.Interval := FrameMs;
  FTimer.OnTimer := Tick;
end;

procedure TEqualizerView.Attach(const Sliders: TArray<TPlayerSlider>; const Names: TArray<string>);
begin
  FSliders := Sliders;
  FNames := Names;
  SetLength(FShown, Length(Sliders));
  for var I := 0 to High(Sliders) do FShown[I] := Sliders[I].Position;
  Invalidate;
end;

procedure TEqualizerView.Refresh;
begin
  if FSliders = nil then Exit;
  if Showing then
  begin
    if not FTimer.Enabled then FMotionAt := MotionClock;
    FTimer.Enabled := True;
  end
  else
    for var I := 0 to High(FSliders) do FShown[I] := FSliders[I].Position;
  Invalidate;
end;

// A preset glides to its shape; a dragged point follows the hand.
procedure TEqualizerView.Tick(Sender: TObject);
begin
  var Now := MotionClock;
  var Keep := Exp(-EnsureRange(Now - FMotionAt, 1, 100) / 55);
  FMotionAt := Now;
  var Moving := False;
  for var I := 0 to High(FSliders) do
  begin
    var Target: Single := FSliders[I].Position;
    if I = FDrag then FShown[I] := Target
    else FShown[I] := Target + (FShown[I] - Target) * Keep;
    if Abs(FShown[I] - Target) < 0.04 then FShown[I] := Target else Moving := True;
  end;
  FTimer.Enabled := Moving;
  Invalidate;
end;

function TEqualizerView.S(Value: Single): Single;
begin Result := Value * CurrentPPI / 96; end;

function TEqualizerView.PlotTop: Single;
begin Result := S(52); end;

function TEqualizerView.PlotBottom: Single;
begin Result := Height - S(46); end;

// The preamp stands apart from the bands, with the scale between them.
function TEqualizerView.CenterOf(Index: Integer): Single;
begin
  if Index = 0 then Result := S(40)
  else
  begin
    var Start := S(120);
    var Step := (Width - S(14) - Start) / Max(1, High(FSliders));
    Result := Start + Step * (Index - 0.5);
  end;
  if PlayerIsArabic then Result := Width - Result;
end;

function TEqualizerView.LevelY(const Level: Single): Single;
begin
  Result := PlotBottom - (PlotBottom - PlotTop) * (Level - FSliders[0].Min) / (FSliders[0].Max - FSliders[0].Min);
end;

function TEqualizerView.ColumnAt(X: Integer): Integer;
begin
  Result := -1;
  var Best: Single := S(34);
  for var I := 0 to High(FSliders) do
    if Abs(CenterOf(I) - X) < Best then
    begin Best := Abs(CenterOf(I) - X); Result := I; end;
end;

procedure TEqualizerView.Paint;

  procedure Text(const Value: string; X, Y: Single; Colour: TColor; Bold: Boolean = False);
  begin
    Canvas.Font.Color := Colour;
    if Bold then Canvas.Font.Style := [fsBold] else Canvas.Font.Style := [];
    var R := Rect(Round(X - S(40)), Round(Y - S(11)), Round(X + S(40)), Round(Y + S(11)));
    DrawText(Canvas.Handle, PChar(Value), -1, R, DT_CENTER or DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX);
  end;

begin
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := DP_COLOR_SURFACE;
  Canvas.FillRect(ClientRect);
  if (FSliders = nil) or (PlotBottom - PlotTop < S(40)) then Exit;
  var Live := FSliders[0].Enabled;
  var Accent: TColor := DP_COLOR_ACCENT;
  if not Live then Accent := DP_COLOR_SCROLL;
  var Last := High(FSliders);
  var FieldLeft := Min(CenterOf(1), CenterOf(Last)) - S(26);
  var FieldRight := Max(CenterOf(1), CenterOf(Last)) + S(26);
  var G := TGPGraphics.Create(Canvas.Handle);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    G.SetPixelOffsetMode(PixelOffsetModeHalf);
    FillRound(G, RectF(0.5, 0.5, Width - 0.5, Height - 0.5), S(12), MakeGDIColor(DP_COLOR_ELEVATED), CardLine);
    // The preamp is a different thing from the bands: its own darker field.
    var Field := RectF(S(12), S(10), S(68), Height - S(10));
    if PlayerIsArabic then Field := RectF(Width - S(68), S(10), Width - S(12), Height - S(10));
    FillRound(G, Field, S(10), MakeGDIColor(DP_COLOR_SURFACE));
    var Line := TGPPen.Create(MakeGDIColor(DP_COLOR_BORDER), 1);
    try
      for var Level in [-20, -10, 0, 10, 20] do
      begin
        var Y := Round(LevelY(Level)) + 0.5;
        if Level = 0 then Line.SetColor(MakeGDIColor(DP_COLOR_SCROLL)) else Line.SetColor(MakeGDIColor(DP_COLOR_BORDER));
        G.DrawLine(Line, FieldLeft, Y, FieldRight, Y);
      end;
    finally Line.Free; end;

    // The response through all bands, level to both ends.
    var Points: TArray<TGPPointF>;
    SetLength(Points, Last + 2);
    for var I := 1 to Last do
    begin
      var Column := I;
      if PlayerIsArabic then Column := Last + 1 - I;
      Points[I] := MakePoint(CenterOf(Column), LevelY(FShown[Column]));
    end;
    Points[0] := MakePoint(FieldLeft, Points[1].Y);
    Points[Last + 1] := MakePoint(FieldRight, Points[Last].Y);
    var Curve := TGPGraphicsPath.Create;
    var Area := TGPGraphicsPath.Create;
    var Shade := TGPLinearGradientBrush.Create(MakePoint(Single(0), PlotTop - 1), MakePoint(Single(0), PlotBottom + 1),
      MakeGDIColor(Accent, 105), MakeGDIColor(Accent, 6));
    var Pen := TGPPen.Create(MakeGDIColor(Accent), S(2));
    try
      AddSmooth(Curve, Points);
      AddSmooth(Area, Points);
      Area.AddLine(FieldRight, PlotBottom, FieldLeft, PlotBottom);
      Area.CloseFigure;
      G.SetClip(MakeRect(FieldLeft, PlotTop - S(2), FieldRight - FieldLeft, PlotBottom - PlotTop + S(4)));
      G.FillPath(Shade, Area);
      G.DrawPath(Pen, Curve);
      G.ResetClip;
    finally Pen.Free; Shade.Free; Area.Free; Curve.Free; end;

    for var I := 0 to Last do
    begin
      var X := CenterOf(I);
      var Y := LevelY(FShown[I]);
      var Near := (I = FDrag) or ((FDrag < 0) and (I = FHot)) or (Focused and (I = FCurrent));
      var Rail: Single := S(1.5);
      if I = 0 then Rail := S(4);
      FillRound(G, RectF(X - Rail / 2, PlotTop, X + Rail / 2, PlotBottom), Rail / 2,
        MakeGDIColor(DP_COLOR_TEXT, IfThen(Near and Live, 64, 30)));
      if I = 0 then
        FillRound(G, RectF(X - Rail / 2, Min(Y, LevelY(0)), X + Rail / 2, Max(Y, LevelY(0))), Rail / 2, MakeGDIColor(Accent));
      var Knob: Single := S(7);
      if Near and Live then
      begin
        var Glow := TGPSolidBrush.Create(MakeGDIColor(Accent, 60));
        try G.FillEllipse(Glow, X - S(12), Y - S(12), S(24), S(24)); finally Glow.Free; end;
        Knob := S(8);
      end;
      var Brush := TGPSolidBrush.Create(MakeGDIColor(Accent));
      try
        G.FillEllipse(Brush, X - Knob, Y - Knob, 2 * Knob, 2 * Knob);
        if Live then Brush.SetColor(MakeColor(255, 255, 255, 255)) else Brush.SetColor(MakeGDIColor(DP_COLOR_MUTED));
        Knob := Knob - S(2.5);
        G.FillEllipse(Brush, X - Knob, Y - Knob, 2 * Knob, 2 * Knob);
      finally Brush.Free; end;
      if FSliders[I].Position <> 0 then
        FillRound(G, RectF(X - S(20), S(14), X + S(20), S(36)), S(7),
          MakeGDIColor(MixColor(DP_COLOR_ELEVATED, Accent, 0.2)));
    end;
  finally G.Free; end;

  Canvas.Brush.Style := bsClear;
  Canvas.Font.Assign(Font);
  Canvas.Font.Name := PlayerUIFont;
  Canvas.Font.Size := 8;
  var ScaleX := S(90);
  if PlayerIsArabic then ScaleX := Width - ScaleX;
  for var Level in [-20, -10, 0, 10, 20] do
    Text(Format('%s%d', [Copy('+', 1, Ord(Level > 0)), Level]), ScaleX, LevelY(Level), DP_COLOR_MUTED);
  for var I := 0 to Last do
  begin
    var Value := FSliders[I].Position;
    var Colour: TColor := DP_COLOR_MUTED;
    if (Value <> 0) and Live then Colour := DP_COLOR_TEXT;
    Canvas.Font.Size := 9;
    Text(Format('%s%d', [Copy('+', 1, Ord(Value > 0)), Value]), CenterOf(I), S(25), Colour, Value <> 0);
    if Live and ((I = FHot) or (I = FDrag) or (Focused and (I = FCurrent))) then Colour := DP_COLOR_ACCENT
    else if Live then Colour := DP_COLOR_TEXT else Colour := DP_COLOR_MUTED;
    Text(FNames[I], CenterOf(I), Height - S(25), Colour);
  end;
end;

procedure TEqualizerView.DragTo(Y: Integer);
begin
  if (FDrag < 0) or not FSliders[FDrag].Enabled then Exit;
  var Slider := FSliders[FDrag];
  var Level := Slider.Min + (PlotBottom - Y) / Max(1, PlotBottom - PlotTop) * (Slider.Max - Slider.Min);
  Slider.Position := EnsureRange(Round(Level), Slider.Min, Slider.Max);
  Refresh;
end;

procedure TEqualizerView.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if (Button <> mbLeft) or (FSliders = nil) then Exit;
  if CanFocus then SetFocus;
  var Column := ColumnAt(X);
  if (Column < 0) or not FSliders[Column].Enabled or (ssDouble in Shift) then Exit;
  FCurrent := Column;
  // Taking hold of the point itself does not move it.
  FDrag := Column;
  if Abs(LevelY(FSliders[Column].Position) - Y) > S(8) then DragTo(Y);
  Invalidate;
end;

procedure TEqualizerView.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if FSliders = nil then Exit;
  if FDrag >= 0 then begin DragTo(Y); Exit; end;
  var Hot := ColumnAt(X);
  if (Hot >= 0) and FSliders[0].Enabled then Cursor := crHandPoint else Cursor := crDefault;
  if Hot = FHot then Exit;
  FHot := Hot;
  Invalidate;
end;

procedure TEqualizerView.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  FDrag := -1;
  Invalidate;
end;

// Twice on a column puts it back to zero.
procedure TEqualizerView.DblClick;
begin
  inherited;
  if FSliders = nil then Exit;
  var Column := ColumnAt(ScreenToClient(Mouse.CursorPos).X);
  if (Column < 0) or not FSliders[Column].Enabled then Exit;
  FDrag := -1;
  FSliders[Column].Position := 0;
  Refresh;
end;

procedure TEqualizerView.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited;
  if (FSliders = nil) or not FSliders[0].Enabled then Exit;
  var Slider := FSliders[FCurrent];
  var Step := 0;
  case Key of
    VK_LEFT: Step := -1;
    VK_RIGHT: Step := 1;
    VK_UP: Slider.Position := Slider.Position + 1;
    VK_DOWN: Slider.Position := Slider.Position - 1;
    VK_PRIOR: Slider.Position := Slider.Position + 5;
    VK_NEXT: Slider.Position := Slider.Position - 5;
    VK_HOME, VK_DELETE: Slider.Position := 0;
  else Exit;
  end;
  if PlayerIsArabic then Step := -Step;
  FCurrent := EnsureRange(FCurrent + Step, 0, High(FSliders));
  Key := 0;
  Refresh;
end;

function TEqualizerView.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean;
begin
  Result := True;
  if FSliders = nil then Exit;
  var Column := ColumnAt(ScreenToClient(MousePos).X);
  if (Column < 0) or not FSliders[Column].Enabled then Exit;
  FSliders[Column].Position := FSliders[Column].Position + Sign(WheelDelta);
  Refresh;
end;

procedure TEqualizerView.CMMouseLeave(var Msg: TMessage);
begin
  inherited;
  FHot := -1;
  Invalidate;
end;

procedure TEqualizerView.CMFocusChanged(var Msg: TMessage);
begin
  inherited;
  Invalidate;
end;

procedure TEqualizerView.WMEraseBkgnd(var Msg: TWMEraseBkgnd);
begin Msg.Result := 1; end;

procedure TEqualizerView.WMGetDlgCode(var Msg: TWMGetDlgCode);
begin Msg.Result := DLGC_WANTARROWS; end;

end.
