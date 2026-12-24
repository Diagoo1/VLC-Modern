unit FactSheet;

// Facts in cards: a name at the start of the line, what it is at its side.

interface

uses Winapi.Windows, Winapi.Messages, System.Classes, System.Types, Vcl.Controls, Vcl.ExtCtrls, IconSets;

type
  TFactSheet = class(TCustomControl)
  private type
    TFact = record Name, Value: string; Top, High: Integer; end;
    TGroup = record Title: string; Glyph: TUiGlyph; Facts: TArray<TFact>; Top, High: Integer; end;
  private
    FGroups: TArray<TGroup>;
    FTall, FWas, FGrip: Integer;
    FOffset, FTarget: Single;
    FGlide: TTimer;
    function S(Value: Single): Integer;
    procedure Measure;
    procedure Glide(Sender: TObject);
    procedure ScrollTo(Value: Single; Soft: Boolean);
    function Thumb: TRect;
    procedure WMEraseBkgnd(var Msg: TWMEraseBkgnd); message WM_ERASEBKGND;
    procedure WMGetDlgCode(var Msg: TWMGetDlgCode); message WM_GETDLGCODE;
  protected
    procedure Paint; override;
    procedure Resize; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    function DoMouseWheel(Shift: TShiftState; Delta: Integer; Spot: TPoint): Boolean; override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure Clear;
    procedure Group(const Title: string; Glyph: TUiGlyph);
    procedure Add(const Name, Value: string); // without a name: a line of its own
  end;

implementation

uses System.SysUtils, System.Math, Vcl.Graphics, Winapi.GDIPAPI, Winapi.GDIPOBJ, CurvedControls, PremiumParts, PlayerLanguage;

const
  HeadHigh = 50; Pad = 16; NameWide = 210; Between = 10; ScrollRoom = 14;

constructor TFactSheet.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := ControlStyle + [csOpaque];
  DoubleBuffered := True;
  TabStop := True;
  FGlide := TTimer.Create(Self);
  FGlide.Enabled := False;
  FGlide.Interval := 15;
  FGlide.OnTimer := Glide;
end;

function TFactSheet.S(Value: Single): Integer;
begin Result := Round(Value * CurrentPPI / 96); end;

procedure TFactSheet.Clear;
begin
  FGroups := nil; FWas := 0; FOffset := 0; FTarget := 0;
  Invalidate;
end;

procedure TFactSheet.Group(const Title: string; Glyph: TUiGlyph);
begin
  var New := Default(TGroup);
  New.Title := Title; New.Glyph := Glyph;
  FGroups := FGroups + [New];
  FWas := 0;
end;

procedure TFactSheet.Add(const Name, Value: string);
begin
  if FGroups = nil then Exit;
  var Fact := Default(TFact);
  Fact.Name := Name; Fact.Value := Value;
  FGroups[High(FGroups)].Facts := FGroups[High(FGroups)].Facts + [Fact];
  FWas := 0;
  Invalidate;
end;

function TextFlags(const Text: string): Cardinal;
begin
  Result := DT_WORDBREAK or DT_EDITCONTROL or DT_NOPREFIX;
  if PlayerIsArabic then Result := Result or DT_RIGHT or ReadingOrder(Text);
end;

procedure TFactSheet.Measure;
begin
  if FWas = Width then Exit;
  FWas := Width;
  Canvas.Font.Name := PlayerUIFont;
  Canvas.Font.Style := [];
  Canvas.Font.Size := 9;
  var Y := 0;
  for var I := 0 to High(FGroups) do
  begin
    FGroups[I].Top := Y;
    Inc(Y, S(HeadHigh));
    for var J := 0 to High(FGroups[I].Facts) do
    begin
      var Wide := Width - S(ScrollRoom + 2 * Pad);
      if FGroups[I].Facts[J].Name <> '' then Dec(Wide, S(NameWide));
      var R := Rect(0, 0, Wide, 0);
      DrawText(Canvas.Handle, PChar(FGroups[I].Facts[J].Value), -1, R, TextFlags('') or DT_CALCRECT);
      FGroups[I].Facts[J].Top := Y;
      FGroups[I].Facts[J].High := R.Height;
      Inc(Y, R.Height + S(9));
    end;
    Inc(Y, S(7));
    FGroups[I].High := Y - FGroups[I].Top;
    Inc(Y, S(Between));
  end;
  FTall := Max(0, Y - S(Between));
  FTarget := EnsureRange(FTarget, 0, Max(0, FTall - Height));
  FOffset := EnsureRange(FOffset, 0, Max(0, FTall - Height));
end;

procedure TFactSheet.Resize;
begin inherited; Measure; Invalidate; end;

function TFactSheet.Thumb: TRect;
begin
  Result := TRect.Empty;
  if FTall <= Height then Exit;
  var High := Max(S(36), MulDiv(Height, Height, FTall));
  var Top := Round((Height - High) * FOffset / (FTall - Height));
  Result := Rect(Width - S(5), Top, Width, Top + High);
  if PlayerIsArabic then Result := Rect(0, Top, S(5), Top + High);
end;

procedure TFactSheet.ScrollTo(Value: Single; Soft: Boolean);
begin
  FTarget := EnsureRange(Value, 0, Max(0, FTall - Height));
  if Soft then FGlide.Enabled := True
  else begin FOffset := FTarget; Invalidate; end;
end;

procedure TFactSheet.Glide(Sender: TObject);
begin
  FOffset := FOffset + (FTarget - FOffset) * 0.28;
  if Abs(FTarget - FOffset) < 0.6 then begin FOffset := FTarget; FGlide.Enabled := False; end;
  Invalidate;
end;

procedure TFactSheet.WMEraseBkgnd(var Msg: TWMEraseBkgnd);
begin Msg.Result := 1; end;

procedure TFactSheet.WMGetDlgCode(var Msg: TWMGetDlgCode);
begin Msg.Result := DLGC_WANTARROWS; end;

procedure TFactSheet.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if CanFocus then SetFocus;
  FGrip := -1;
  var Bar := Thumb;
  InflateRect(Bar, S(5), 0);
  if (Button = mbLeft) and Bar.Contains(Point(X, Y)) then FGrip := Y - Bar.Top;
end;

procedure TFactSheet.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if not (ssLeft in Shift) or (FGrip < 0) or (FTall <= Height) then Exit;
  ScrollTo((Y - FGrip) * (FTall - Height) / Max(1, Height - Thumb.Height), False);
end;

procedure TFactSheet.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin inherited; FGrip := -1; end;

procedure TFactSheet.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited;
  case Key of
    VK_UP: ScrollTo(FTarget - S(48), True);
    VK_DOWN: ScrollTo(FTarget + S(48), True);
    VK_PRIOR: ScrollTo(FTarget - Height * 0.9, True);
    VK_NEXT: ScrollTo(FTarget + Height * 0.9, True);
    VK_HOME: ScrollTo(0, True);
    VK_END: ScrollTo(FTall, True);
  else Exit;
  end;
  Key := 0;
end;

function TFactSheet.DoMouseWheel(Shift: TShiftState; Delta: Integer; Spot: TPoint): Boolean;
begin
  ScrollTo(FTarget - Delta / 120 * S(84), True);
  Result := True;
end;

procedure TFactSheet.Paint;

  function M(L, T, R, B: Integer): TRect; // mirrored
  begin
    Result := Rect(L, T, R, B);
    if PlayerIsArabic then Result := Rect(Width - R, T, Width - L, B);
  end;

begin
  Measure;
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := DP_COLOR_SURFACE;
  Canvas.FillRect(ClientRect);
  var U: Single := CurrentPPI / 96;
  var Near: Cardinal := DT_LEFT;
  if PlayerIsArabic then Near := DT_RIGHT;
  var Up := Round(FOffset);
  var G := SmoothGraphics(Canvas.Handle);
  try
    for var Part in FGroups do
    begin
      if (Part.Top - Up > Height) or (Part.Top + Part.High < Up) then Continue;
      FillRound(G, M(0, Part.Top - Up, Width - S(ScrollRoom), Part.Top + Part.High - Up), 12 * U, MakeGDIColor(DP_COLOR_ELEVATED), CardLine);
      PaintBadge(G, Part.Glyph, M(S(12), Part.Top - Up + S(10), S(42), Part.Top - Up + S(40)), U * 0.88);
    end;
    var Bar := Thumb;
    if not Bar.IsEmpty then FillRound(G, Bar, Bar.Width / 2, MakeGDIColor(DP_COLOR_SCROLL, 150), 0);
  finally G.Free; end;
  for var Part in FGroups do
  begin
    if (Part.Top - Up > Height) or (Part.Top + Part.High < Up) then Continue;
    DrawWords(Canvas, Part.Title, M(S(52), Part.Top - Up + S(10), Width - S(ScrollRoom + Pad), Part.Top - Up + S(40)), 10, DP_COLOR_TEXT, Near, True);
    for var Fact in Part.Facts do
    begin
      var L := S(Pad);
      if Fact.Name <> '' then
      begin
        DrawWords(Canvas, Fact.Name, M(L, Fact.Top - Up - S(1), L + S(NameWide - 10), Fact.Top - Up + S(19)), 9, DP_COLOR_MUTED, Near);
        Inc(L, S(NameWide));
      end;
      Canvas.Font.Name := PlayerUIFont;
      Canvas.Font.Style := [];
      Canvas.Font.Size := 9;
      Canvas.Font.Color := DP_COLOR_TEXT;
      if Fact.Name = '' then Canvas.Font.Color := DP_COLOR_MUTED;
      Canvas.Brush.Style := bsClear;
      var R := M(L, Fact.Top - Up, Width - S(ScrollRoom + Pad), Fact.Top + Fact.High - Up);
      DrawText(Canvas.Handle, PChar(Fact.Value), -1, R, TextFlags(Fact.Value));
    end;
  end;
end;

end.
