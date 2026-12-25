unit PremiumParts;

// The pieces the designed windows (About, Streaming Services) share.

interface

uses Winapi.Windows, Winapi.Messages, System.Classes, System.Types, Vcl.Controls, Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.Graphics, Winapi.GDIPAPI, Winapi.GDIPOBJ, CurvedControls, IconSets;

type
  // An icon with its name: above it, or beside it on a card.
  TGlyphTile = class(TPlayerTextButton)
  private
    FChosen: Boolean;
    procedure SetChosen(Value: Boolean);
  protected
    procedure Paint; override;
  public
    Glyph: TUiGlyph;
    Beside: Boolean;
    Calm: Boolean; // beside: a card at rest, so that the chosen one stands out
    Note: string; // a second, quiet line on a card with the icon beside it
    Row: Boolean; // a card of its own as wide as the page: icon, words, play
    property Chosen: Boolean read FChosen write SetChosen;
  end;

  // A card behind the controls of a page: an icon, its name and what it is for.
  // Low, it is one row with a control at its far end; tall, the controls and
  // small words (Chips) or a picture go below or beside the name.
  TPageCard = class(TGraphicControl)
  private
    FPicture: TGPBitmap;
    procedure SetPicture(Value: TGPBitmap);
    procedure CMDragSpot(var Msg: TMessage); message CM_DRAGSPOT;
  protected
    procedure Paint; override;
  public
    Glyph: TUiGlyph;
    Title, Note: string;
    Chips: TArray<string>;
    Switch: TPlayerCheckBox; // pressed with the whole card
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure Click; override;
    procedure Tell(AGlyph: TUiGlyph; const ATitle, ANote: string);
    property Picture: TGPBitmap read FPicture write SetPicture; // owned
  end;

  // How far a download is, drawn from its own size, so it is whole wherever it
  // is put. In Arabic it fills from the right.
  TUpdateBar = class(TGraphicControl)
  private
    FPercent: Integer;
    procedure SetPercent(Value: Integer);
  protected
    procedure Paint; override;
  public
    Numbered: Boolean; // the percentage at its end
    property Percent: Integer read FPercent write SetPercent;
  end;

  // The sources of a window beside their page: an icon, a name and a few words
  // each, the chosen one with the small bar that glides from row to row.
  TChoiceRail = class(TCustomControl)
  private type
    TChoice = record Glyph: TUiGlyph; Title, Note: string; end;
  private
    FChoices: TArray<TChoice>;
    FIndex, FHot: Integer;
    FPill: Single;
    FGlide: TTimer;
    FOnChange: TNotifyEvent;
    function S(Value: Single): Integer;
    function RowRect(Index: Single): TRect;
    function RowAt(Y: Integer): Integer;
    procedure Glide(Sender: TObject);
    procedure SetIndex(Value: Integer);
    procedure WMEraseBkgnd(var Msg: TWMEraseBkgnd); message WM_ERASEBKGND;
    procedure WMGetDlgCode(var Msg: TWMGetDlgCode); message WM_GETDLGCODE;
    procedure CMMouseLeave(var Msg: TMessage); message CM_MOUSELEAVE;
    procedure CMDragSpot(var Msg: TMessage); message CM_DRAGSPOT;
    procedure CMFocusChanged(var Msg: TMessage); message CM_FOCUSCHANGED;
  protected
    procedure Paint; override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  public
    RowHeight: Integer; // design units
    constructor Create(AOwner: TComponent); override;
    procedure Add(Glyph: TUiGlyph; const Title, Note: string);
    function NeededHeight: Integer;
    property ItemIndex: Integer read FIndex write SetIndex;
    property OnChange: TNotifyEvent read FOnChange write FOnChange;
  end;

  // The name of a page with a line that explains it.
  THeading = class(TGraphicControl)
  private
    FTitle, FNote: string;
    procedure CMDragSpot(var Msg: TMessage); message CM_DRAGSPOT;
  protected
    procedure Paint; override;
  public
    procedure Tell(const Title, Note: string);
  end;

const CardBody = 54; // where the controls below the name of a card start
// The rim of a card: none on dark, where its tone is enough; on white a breath.
function CardLine: TGPColor;
// The control stands on a card of the page.
procedure PutOnCard(Control: TControl);
procedure RoundShape(Path: TGPGraphicsPath; const R: TRect; Radius: Single; Rim: Boolean = True);
procedure FillRound(G: TGPGraphics; const R: TRect; Radius: Single; Fill, Line: TGPColor);
function SmoothGraphics(DC: HDC): TGPGraphics;
// An icon in its soft tile.
procedure PaintBadge(G: TGPGraphics; Glyph: TUiGlyph; const Spot: TRect; U: Single);
procedure DrawWords(Canvas: TCanvas; const Text: string; R: TRect; Points: Integer; Colour: TColor;
  Align: Cardinal; Bold: Boolean = False; LeftToRight: Boolean = False);
// The keys of a shortcut as small caps ending at Right (from the other side in
// Arabic); returns the room they took.
function DrawKeyCaps(Canvas: TCanvas; const Keys: array of string; Right, Middle, Wide, PPI: Integer; RTL: Boolean): Integer;
function ResourcePicture(const Name: string): TGPBitmap;
// The light rays of the start picture, dark on the side of the words.
function RaysBanner(W, H, PPI: Integer; RTL: Boolean): TGPBitmap;

implementation

uses Winapi.ActiveX, System.SysUtils, System.Math, ComboMenus, PlayerLanguage;

// On whole pixels without a rim; with one, along the middle of its line.
procedure RoundShape(Path: TGPGraphicsPath; const R: TRect; Radius: Single; Rim: Boolean);
begin
  var In_: Single := 0.5 * Ord(Rim);
  var D: Single := (Radius - In_) * 2;
  var L: Single := R.Left + In_; var T: Single := R.Top + In_;
  var Rt: Single := R.Right - In_; var B: Single := R.Bottom - In_;
  Path.AddArc(L, T, D, D, 180, 90);
  Path.AddArc(Rt - D, T, D, D, 270, 90);
  Path.AddArc(Rt - D, B - D, D, D, 0, 90);
  Path.AddArc(L, B - D, D, D, 90, 90);
  Path.CloseFigure;
end;

procedure FillRound(G: TGPGraphics; const R: TRect; Radius: Single; Fill, Line: TGPColor);
begin
  var Path := TGPGraphicsPath.Create;
  var Brush := TGPSolidBrush.Create(Fill);
  var Pen := TGPPen.Create(Line, 1);
  try
    RoundShape(Path, R, Radius, GetAlpha(Line) > 0);
    G.FillPath(Brush, Path);
    if GetAlpha(Line) > 0 then G.DrawPath(Pen, Path);
  finally Pen.Free; Brush.Free; Path.Free; end;
end;

procedure TUpdateBar.SetPercent(Value: Integer);
begin
  Value := EnsureRange(Value, 0, 100);
  if Value = FPercent then Exit;
  FPercent := Value;
  Invalidate;
end;

procedure TUpdateBar.Paint;
begin
  var U: Single := CurrentPPI / 96;
  var Line := ClientRect;
  if Numbered then
  begin
    Canvas.Font.Name := PlayerUIFont;
    Canvas.Font.Size := 9;
    Canvas.Font.Style := [fsBold];
    var Words := Canvas.TextWidth('100%') + Round(2 * U);
    var Spot := Line;
    if PlayerIsArabic then begin Spot.Right := Spot.Left + Words; Line.Left := Spot.Right + Round(8 * U); end
    else begin Spot.Left := Spot.Right - Words; Line.Right := Spot.Left - Round(8 * U); end;
    DrawWords(Canvas, IntToStr(FPercent) + '%', Spot, 9, DP_COLOR_TEXT, DT_CENTER, True, True);
  end;
  var Thick := Round(6 * U);
  Line.Top := (Height - Thick) div 2;
  Line.Bottom := Line.Top + Thick;
  if Line.Width <= Thick then Exit;
  var G := SmoothGraphics(Canvas.Handle);
  try
    FillRound(G, Line, Thick / 2 - 0.5, MakeGDIColor(DP_COLOR_TEXT, 34), 0);
    if FPercent > 0 then
    begin
      var Done := Max(Thick, MulDiv(Line.Width, FPercent, 100));
      if PlayerIsArabic then Line.Left := Line.Right - Done else Line.Right := Line.Left + Done;
      FillRound(G, Line, Thick / 2 - 0.5, MakeGDIColor(DP_COLOR_ACCENT), 0);
    end;
  finally G.Free; end;
end;

function SmoothGraphics(DC: HDC): TGPGraphics;
begin
  Result := TGPGraphics.Create(DC);
  Result.SetSmoothingMode(SmoothingModeAntiAlias); Result.SetSmoothingMode(SmoothingModeAntiAlias8x8);
  Result.SetPixelOffsetMode(PixelOffsetModeHalf);
  Result.SetInterpolationMode(InterpolationModeHighQualityBicubic);
end;

procedure DrawWords(Canvas: TCanvas; const Text: string; R: TRect; Points: Integer; Colour: TColor;
  Align: Cardinal; Bold: Boolean = False; LeftToRight: Boolean = False);
begin
  Canvas.Font.Name := PlayerUIFont;
  Canvas.Font.Size := Points;
  if Bold then Canvas.Font.Style := [fsBold] else Canvas.Font.Style := [];
  Canvas.Font.Color := Colour;
  Canvas.Brush.Style := bsClear;
  var Flags := Align or DT_SINGLELINE or DT_VCENTER or DT_END_ELLIPSIS or DT_NOPREFIX;
  if PlayerIsArabic and not LeftToRight then Flags := Flags or DT_RTLREADING;
  DrawText(Canvas.Handle, PChar(Text), -1, R, Flags);
end;

function ResourcePicture(const Name: string): TGPBitmap;
begin
  // GDI+ keeps reading from the stream: hand back a copy that needs none.
  var Source: IStream := TStreamAdapter.Create(TResourceStream.Create(HInstance, Name, RT_RCDATA), soOwned);
  var Loaded := TGPBitmap.Create(Source);
  try
    Result := TGPBitmap.Create(Integer(Loaded.GetWidth), Integer(Loaded.GetHeight), PixelFormat32bppPARGB);
    var G := TGPGraphics.Create(Result);
    try G.DrawImage(Loaded, 0, 0, Loaded.GetWidth, Loaded.GetHeight); finally G.Free; end;
  finally Loaded.Free; end;
end;

function DrawKeyCaps(Canvas: TCanvas; const Keys: array of string; Right, Middle, Wide, PPI: Integer; RTL: Boolean): Integer;
begin
  Result := 0;
  Canvas.Font.Name := PlayerUIFont; Canvas.Font.Size := 8; Canvas.Font.Style := [];
  var High_ := MulDiv(22, PPI, 96);
  for var I := High(Keys) downto 0 do
  begin
    Canvas.Font.Size := 8; Canvas.Font.Style := [];
    var W := Max(High_, Canvas.TextWidth(Keys[I]) + MulDiv(12, PPI, 96));
    var R := Bounds(Right - Result - W, Middle - High_ div 2, W, High_);
    if RTL then R := Rect(Wide - R.Right, R.Top, Wide - R.Left, R.Bottom);
    var G := SmoothGraphics(Canvas.Handle);
    try FillRound(G, R, 5 * PPI / 96, MakeGDIColor(DP_COLOR_TEXT, 14), MakeGDIColor(DP_COLOR_TEXT, 34)); finally G.Free; end;
    DrawWords(Canvas, Keys[I], R, 8, DP_COLOR_MUTED, DT_CENTER, False, True);
    Inc(Result, W + MulDiv(4, PPI, 96));
  end;
  Dec(Result, MulDiv(4, PPI, 96));
end;

function RaysBanner(W, H, PPI: Integer; RTL: Boolean): TGPBitmap;
begin
  W := Max(1, W); H := Max(1, H);
  Result := TGPBitmap.Create(W, H, PixelFormat32bppPARGB);
  var G := TGPGraphics.Create(Result);
  var Whole := TGPBitmap.Create(W, H, PixelFormat32bppPARGB);
  try
    var Inner := TGPGraphics.Create(Whole);
    try
      Inner.SetInterpolationMode(InterpolationModeHighQualityBicubic);
      var Rays := ResourcePicture('SPLASH_SCREEN');
      try
        // Pressed together: more rays in the same height.
        Inner.DrawImage(Rays, MakeRect(0, 0, W, H), 1066, 90, 680, 700, UnitPixel);
      finally Rays.Free; end;
      var Shade := TGPLinearGradientBrush.Create(MakePoint(-1.0, 0.0), MakePoint(W + 1.0, 0.0),
        MakeColor(225, 6, 18, 40), MakeColor(0, 6, 18, 40));
      try Inner.FillRectangle(Shade, 0, 0, W, H); finally Shade.Free; end;
    finally Inner.Free; end;
    if RTL then Whole.RotateFlip(RotateNoneFlipX);
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    G.SetPixelOffsetMode(PixelOffsetModeHalf);
    var Path := TGPGraphicsPath.Create;
    var Brush := TGPTextureBrush.Create(Whole);
    var Pen := TGPPen.Create(MakeColor(46, 255, 255, 255), 1);
    try
      RoundShape(Path, Rect(0, 0, W, H), 14 * PPI / 96);
      G.FillPath(Brush, Path);
      G.DrawPath(Pen, Path);
    finally Pen.Free; Brush.Free; Path.Free; end;
  finally Whole.Free; G.Free; end;
end;

function CardLine: TGPColor;
begin
  Result := 0;
  if PlayerLightTheme then Result := MakeGDIColor(MixColor(DP_COLOR_ELEVATED, DP_COLOR_BORDER, 0.4));
end;

procedure PutOnCard(Control: TControl);
begin
  Control.HelpKeyword := 'oncard';
  if Control is TPlayerDropList then TPlayerDropList(Control).OnCard := True;
  if (Control is TEdit) and (Control.Parent is TModernCardPanel) then
  begin
    // Its frame: a well in the card.
    Control.Parent.HelpKeyword := 'oncard';
    TModernCardPanel(Control.Parent).CardColor := DP_COLOR_SURFACE;
    TEdit(Control).Color := DP_COLOR_SURFACE;
  end;
end;

{ TPageCard }

constructor TPageCard.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := ControlStyle + [csOpaque];
end;

destructor TPageCard.Destroy;
begin
  FPicture.Free;
  inherited;
end;

procedure TPageCard.SetPicture(Value: TGPBitmap);
begin
  FPicture.Free;
  FPicture := Value;
  Invalidate;
end;

procedure TPageCard.Tell(AGlyph: TUiGlyph; const ATitle, ANote: string);
begin
  Glyph := AGlyph; Title := ATitle; Note := ANote;
  Invalidate;
end;

procedure TPageCard.CMDragSpot(var Msg: TMessage);
begin Msg.Result := Ord(Switch = nil); end;

procedure TPageCard.Click;
begin
  inherited;
  if (Switch <> nil) and Switch.Enabled then Switch.Checked := not Switch.Checked;
end;

procedure PaintBadge(G: TGPGraphics; Glyph: TUiGlyph; const Spot: TRect; U: Single);
begin
  FillRound(G, Spot, 9 * U, MakeGDIColor(DP_COLOR_ACCENT, 26), 0);
  DrawUiGlyph(G, Glyph, (Spot.Left + Spot.Right) / 2, (Spot.Top + Spot.Bottom) / 2, 19 * U, MakeGDIColor(DP_COLOR_ACCENT));
end;

procedure TPageCard.Paint;
var U: Single;

  function N(Value: Single): Integer;
  begin Result := Round(Value * U); end;

  function M(L, T, R, B: Integer): TRect;
  begin
    Result := Rect(L, T, R, B);
    if PlayerIsArabic then Result := Rect(Width - R, T, Width - L, B);
  end;

begin
  U := CurrentPPI / 96;
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := ColorBehind(Self);
  Canvas.FillRect(ClientRect);
  var Middle := N(30);
  if Height < N(84) then Middle := Height div 2;
  var Near: Cardinal := DT_LEFT;
  if PlayerIsArabic then Near := DT_RIGHT;
  var G := SmoothGraphics(Canvas.Handle);
  try
    FillRound(G, ClientRect, 12 * U, MakeGDIColor(DP_COLOR_ELEVATED), CardLine);
    PaintBadge(G, Glyph, M(N(14), Middle - N(17), N(48), Middle + N(17)), U);
    if FPicture <> nil then
    begin
      var High := Height - N(24);
      var Wide := Round(High * FPicture.GetWidth / FPicture.GetHeight);
      var Spot := M(Width - N(12) - Wide, N(12), Width - N(12), N(12) + High);
      var Path := TGPGraphicsPath.Create;
      var Brush := TGPTextureBrush.Create(FPicture, WrapModeTileFlipXY);
      var Pen := TGPPen.Create(MakeGDIColor(DP_COLOR_TEXT, 40), 1);
      try
        Brush.ScaleTransform(Wide / FPicture.GetWidth, High / FPicture.GetHeight);
        Brush.TranslateTransform(Spot.Left, Spot.Top, MatrixOrderAppend);
        RoundShape(Path, Spot, 8 * U);
        G.FillPath(Brush, Path);
        G.DrawPath(Pen, Path);
      finally Pen.Free; Brush.Free; Path.Free; end;
    end;
  finally G.Free; end;
  var L := N(60); var R := Width - N(14);
  if Note = '' then DrawWords(Canvas, Title, M(L, Middle - N(14), R, Middle + N(14)), 10, DP_COLOR_TEXT, Near, True)
  else
  begin
    DrawWords(Canvas, Title, M(L, Middle - N(19), R, Middle + N(1)), 10, DP_COLOR_TEXT, Near, True);
    DrawWords(Canvas, Note, M(L, Middle, R, Middle + N(18)), 8, DP_COLOR_MUTED, Near);
  end;
  var X := N(14); var Y := N(CardBody + 6);
  for var Chip in Chips do
  begin
    Canvas.Font.Name := PlayerUIFont; Canvas.Font.Size := 8; Canvas.Font.Style := [];
    var W := Canvas.TextWidth(Chip) + N(22);
    if X + W > Width - N(14) then begin X := N(14); Inc(Y, N(32)); end;
    if Y + N(26) > Height - N(6) then Break;
    var Spot := M(X, Y, X + W, Y + N(26));
    var Ink := SmoothGraphics(Canvas.Handle);
    try FillRound(Ink, Spot, 13 * U, MakeGDIColor(DP_COLOR_TEXT, 14), 0); finally Ink.Free; end;
    DrawWords(Canvas, Chip, Spot, 8, DP_COLOR_MUTED, DT_CENTER, False, True);
    Inc(X, W + N(8));
  end;
end;

{ TChoiceRail }

constructor TChoiceRail.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := ControlStyle + [csOpaque];
  DoubleBuffered := True;
  TabStop := True;
  RowHeight := 56;
  FHot := -1;
  FGlide := TTimer.Create(Self);
  FGlide.Enabled := False;
  FGlide.Interval := 15;
  FGlide.OnTimer := Glide;
end;

function TChoiceRail.S(Value: Single): Integer;
begin Result := Round(Value * CurrentPPI / 96); end;

procedure TChoiceRail.Add(Glyph: TUiGlyph; const Title, Note: string);
begin
  var Choice: TChoice;
  Choice.Glyph := Glyph; Choice.Title := Title; Choice.Note := Note;
  FChoices := FChoices + [Choice];
end;

function TChoiceRail.NeededHeight: Integer;
begin Result := S(16 + Length(FChoices) * RowHeight); end;

function TChoiceRail.RowRect(Index: Single): TRect;
begin
  var Top := S(8 + Index * RowHeight);
  Result := Rect(S(8), Top + S(2), Width - S(8), Top + S(RowHeight) - S(2));
end;

function TChoiceRail.RowAt(Y: Integer): Integer;
begin
  for Result := 0 to High(FChoices) do
    if (Y >= RowRect(Result).Top) and (Y < RowRect(Result).Bottom) then Exit;
  Result := -1;
end;

procedure TChoiceRail.SetIndex(Value: Integer);
begin
  Value := EnsureRange(Value, -1, High(FChoices)); // -1: none of them
  if Value = FIndex then Exit;
  var Came := FIndex < 0;
  FIndex := Value;
  if (Value >= 0) and not Came and HandleAllocated and IsWindowVisible(Handle) then FGlide.Enabled := True else FPill := Value;
  Invalidate;
end;

procedure TChoiceRail.Glide(Sender: TObject);
begin
  FPill := FPill + (FIndex - FPill) * 0.3;
  if Abs(FIndex - FPill) < 0.01 then begin FPill := FIndex; FGlide.Enabled := False; end;
  Invalidate;
end;

procedure TChoiceRail.WMEraseBkgnd(var Msg: TWMEraseBkgnd);
begin Msg.Result := 1; end;

procedure TChoiceRail.WMGetDlgCode(var Msg: TWMGetDlgCode);
begin Msg.Result := DLGC_WANTARROWS; end;

procedure TChoiceRail.CMFocusChanged(var Msg: TMessage);
begin inherited; Invalidate; end;

procedure TChoiceRail.CMMouseLeave(var Msg: TMessage);
begin inherited; FHot := -1; Invalidate; end;

procedure TChoiceRail.CMDragSpot(var Msg: TMessage);
begin Msg.Result := Ord(RowAt(SmallInt(HiWord(Msg.LParam))) < 0); end;

procedure TChoiceRail.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  var Row := RowAt(Y);
  if Row = FHot then Exit;
  FHot := Row;
  Invalidate;
end;

procedure TChoiceRail.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  var Row := RowAt(Y);
  if (Button <> mbLeft) or (Row < 0) or not Enabled then Exit;
  if CanFocus then SetFocus;
  if Row = FIndex then Exit;
  ItemIndex := Row;
  if Assigned(FOnChange) then FOnChange(Self);
end;

procedure TChoiceRail.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited;
  var Was := FIndex;
  case Key of
    VK_UP: ItemIndex := Max(0, FIndex - 1);
    VK_DOWN: ItemIndex := FIndex + 1;
  else Exit;
  end;
  Key := 0;
  if (Was <> FIndex) and Assigned(FOnChange) then FOnChange(Self);
end;

procedure TChoiceRail.Paint;

  function M(L, T, R, B: Integer): TRect;
  begin
    Result := Rect(L, T, R, B);
    if PlayerIsArabic then Result := Rect(Width - R, T, Width - L, B);
  end;

begin
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := ColorBehind(Self);
  Canvas.FillRect(ClientRect);
  var Near: Cardinal := DT_LEFT;
  if PlayerIsArabic then Near := DT_RIGHT;
  var U: Single := CurrentPPI / 96;
  var G := SmoothGraphics(Canvas.Handle);
  try
    FillRound(G, ClientRect, 12 * U, MakeGDIColor(DP_COLOR_BG), 0);
    if (FHot >= 0) and (FHot <> FIndex) then FillRound(G, RowRect(FHot), 9 * U, MakeGDIColor(DP_COLOR_HOVER), 0);
    var Pill := RowRect(FPill);
    if FIndex >= 0 then FillRound(G, Pill, 9 * U, MakeGDIColor(SelectedFill), IfThen(ShowsFocus(Self), Integer(MakeGDIColor(DP_COLOR_MUTED)), 0));
    var Half := S(11 + Min(9, Abs(FPill - FIndex) * 6));
    var Middle := (Pill.Top + Pill.Bottom) div 2;
    if FIndex >= 0 then FillRound(G, M(Pill.Left, Middle - Half, Pill.Left + S(3) + 1, Middle + Half), 1.5 * U, MakeGDIColor(DP_COLOR_ACCENT), 0);
    for var I := 0 to High(FChoices) do
    begin
      var Row := RowRect(I);
      var Spot := M(Row.Left + S(12), Row.Top, Row.Left + S(40), Row.Bottom);
      DrawUiGlyph(G, FChoices[I].Glyph, (Spot.Left + Spot.Right) / 2, (Row.Top + Row.Bottom) / 2, 21 * U,
        MakeGDIColor(IfThen(I = FIndex, DP_COLOR_ACCENT, IfThen(I = FHot, DP_COLOR_TEXT, DP_COLOR_MUTED))));
    end;
  finally G.Free; end;
  for var I := 0 to High(FChoices) do
  begin
    var Row := RowRect(I); var Middle := (Row.Top + Row.Bottom) div 2;
    var L := Row.Left + S(50); var R := Row.Right - S(8);
    if FChoices[I].Note = '' then
      DrawWords(Canvas, FChoices[I].Title, M(L, Row.Top, R, Row.Bottom), 10, DP_COLOR_TEXT, Near)
    else
    begin
      DrawWords(Canvas, FChoices[I].Title, M(L, Middle - S(20), R, Middle + S(1)), 10, DP_COLOR_TEXT, Near);
      DrawWords(Canvas, FChoices[I].Note, M(L, Middle - S(1), R, Middle + S(18)), 8, DP_COLOR_MUTED, Near);
    end;
  end;
end;

{ THeading }

procedure THeading.CMDragSpot(var Msg: TMessage);
begin Msg.Result := 1; end;

procedure THeading.Tell(const Title, Note: string);
begin
  FTitle := Title; FNote := Note;
  Invalidate;
end;

procedure THeading.Paint;
begin
  var Near: Cardinal := DT_LEFT;
  if PlayerIsArabic then Near := DT_RIGHT;
  var Half := MulDiv(28, CurrentPPI, 96);
  DrawWords(Canvas, FTitle, Rect(0, 0, Width, Half), 14, DP_COLOR_TEXT, Near, True);
  DrawWords(Canvas, FNote, Rect(0, Half, Width, Height), 9, DP_COLOR_MUTED, Near);
end;

{ TGlyphTile }

procedure TGlyphTile.SetChosen(Value: Boolean);
begin
  if FChosen = Value then Exit;
  FChosen := Value;
  Invalidate;
end;

procedure TGlyphTile.Paint;
begin
  var Tint: Single := CurrentPPI / 96;
  var Lift: Single := MotionCurve(FHoverAmount);
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := ColorBehind(Self);
  Canvas.FillRect(ClientRect);
  var KeyboardFocus := ShowsFocus(Self);
  var Fill := ButtonFill(False, FHoverAmount, FPressAmount);
  var Line := ButtonEdge(False, FHoverAmount, FPressAmount);
  if not Beside or Row or Calm then
  begin
    // At rest a card like the others; under the mouse a button.
    Fill := MixColor(DP_COLOR_ELEVATED, Fill, Max(Lift, MotionCurve(FPressAmount)));
    Line := MixColor(DP_COLOR_BORDER, Line, Lift);
  end;
  if Chosen then
  begin
    Fill := SelectedFill(Lift);
    Line := Fill;
  end;
  var Rim := MakeGDIColor(Line);
  // A card on the window itself has no line; on another card the line is what shows it.
  if Row or ((not Beside or Calm) and (HelpKeyword <> 'oncard') and not Chosen and (Lift = 0)) then Rim := CardLine;
  if KeyboardFocus then Rim := MakeGDIColor(DP_COLOR_MUTED);
  var Ink := MixColor(DP_COLOR_TEXT, DP_COLOR_ACCENT, Lift);
  if not Beside or Row or (Calm and Chosen) then Ink := DP_COLOR_ACCENT;
  if not Enabled then Ink := DP_COLOR_MUTED;
  var Air := (Height - Round(76 * Tint)) div 2; // a taller tile keeps both in its middle
  var Icon := Point(Width div 2, Air + Round(27 * Tint));
  var Words := Rect(Round(6 * Tint), Air + Round(44 * Tint), Width - Round(6 * Tint), Air + Round(68 * Tint));
  var Align: Cardinal := DT_CENTER;
  if Beside then
  begin
    Icon := Point(Round(22 * Tint), Height div 2);
    Words := Rect(Round(40 * Tint), 0, Width - Round(8 * Tint), Height);
    if Row then begin Icon.X := Round(31 * Tint); Words := Rect(Round(60 * Tint), 0, Width - Round(56 * Tint), Height); end;
    Align := DT_LEFT;
    if PlayerIsArabic then
    begin
      Icon.X := Width - Icon.X;
      Words := Rect(Width - Words.Right, 0, Width - Words.Left, Height);
      Align := DT_RIGHT;
    end;
  end;
  var G := SmoothGraphics(Canvas.Handle);
  try
    FillRound(G, ClientRect, IfThen(Beside and not Row, 9, 12) * Tint, MakeGDIColor(Fill), Rim);
    if Row then
    begin
      var Half := Round(17 * Tint);
      PaintBadge(G, Glyph, Rect(Icon.X - Half, Icon.Y - Half, Icon.X + Half, Icon.Y + Half), Tint);
      var Far := Width - Icon.X;
      FillRound(G, Rect(Far - Half, Icon.Y - Half, Far + Half, Icon.Y + Half), Half, MakeGDIColor(MixColor(DP_COLOR_TEXT, DP_COLOR_ACCENT, Lift), Round(16 + 210 * Lift)), 0);
      DrawUiGlyph(G, ugPlaySolid, Far + Tint, Icon.Y, 15 * Tint, MakeGDIColor(MixColor(DP_COLOR_TEXT, DP_COLOR_BG, Lift)));
    end
    else DrawUiGlyph(G, Glyph, Icon.X, Icon.Y, IfThen(Beside, 18, 22) * Tint, MakeGDIColor(Ink));
  finally G.Free; end;
  if Note <> '' then
  begin
    var Middle := Height div 2;
    DrawWords(Canvas, Note, Rect(Words.Left, Middle, Words.Right, Middle + Round(20 * Tint)), 8, DP_COLOR_MUTED, Align);
    Words.Top := Middle - Round(21 * Tint);
    Words.Bottom := Middle + Round(1 * Tint);
  end;
  DrawWords(Canvas, Caption, Words, 9 + Ord(Beside), IfThen(Enabled, DP_COLOR_TEXT, DP_COLOR_MUTED), Align, Chosen);
end;

end.
