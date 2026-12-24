unit SettingsPictures;

// The drawn parts of the settings pages: what a choice does is seen beside it.
// Each draws itself in any size, so it can also be drawn while the page moves.

interface

uses System.Classes, System.Types, Winapi.Windows, Winapi.Messages, Vcl.Controls, Vcl.Graphics, IconSets, CurvedControls;

type
  TDrawnPart = class(TCustomControl)
  private
    procedure WMEraseBkgnd(var Msg: TWMEraseBkgnd); message WM_ERASEBKGND;
  protected
    Pen: TCanvas;
    U: Single;
    function N(Value: Single): Integer;
    // Design units in a drawing this wide, mirrored for Arabic.
    function Spot(Wide: Integer; L, T, R, B: Integer): TRect;
    procedure Draw(W, H: Integer); virtual; abstract;
    procedure Paint; override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure DrawAt(Canvas: TCanvas; W, H: Integer);
  end;

  // A kind of files with its switch and the types it stands for.
  TMediaTile = class(TDrawnPart)
  private
    FChecked, FNear: Boolean;
    procedure SetChecked(Value: Boolean);
    procedure CMMouseEnter(var Msg: TMessage); message CM_MOUSEENTER;
    procedure CMMouseLeave(var Msg: TMessage); message CM_MOUSELEAVE;
  protected
    procedure Draw(W, H: Integer); override;
    procedure Click; override;
    procedure KeyPress(var Key: Char); override;
  public
    Glyph: TUiGlyph;
    Title: string;
    Types: TArray<string>;
    constructor Create(AOwner: TComponent); override;
    property Checked: Boolean read FChecked write SetChecked;
    property OnClick;
  end;

  // The right-click menu of Windows as it will look.
  TMenuPicture = class(TDrawnPart)
  protected
    procedure Draw(W, H: Integer); override;
  public
    ShowPlay, ShowAdd: Boolean;
  end;

  // Four tracks before and after the leveling.
  TLevelPicture = class(TDrawnPart)
  protected
    procedure Draw(W, H: Integer); override;
  public
    Mode, Preamp, Missing: Integer; // as in the lists; dB
    Protect: Boolean;
  end;

  // A line of subtitles over the lower part of a film.
  TSubtitlePicture = class(TDrawnPart)
  protected
    procedure Draw(W, H: Integer); override;
  public
    Face: string;
    Size: Integer; // as in the engine: 22 is the usual one
    Bold: Boolean;
    Ink, Outline, Shadow, Back, Margin: Integer;
  end;

  // The program itself: its icon, name, version and edition.
  TVersionPicture = class(TDrawnPart)
  private
    FEmblem: TObject;
  protected
    procedure Draw(W, H: Integer); override;
  public
    Version: string;
    Chips: TArray<string>;
    destructor Destroy; override;
  end;

  // A part of the player: what it is, its version and whether it is here.
  TPartTile = class(TDrawnPart)
  private
    FNear: Boolean;
    procedure CMMouseEnter(var Msg: TMessage); message CM_MOUSEENTER;
    procedure CMMouseLeave(var Msg: TMessage); message CM_MOUSELEAVE;
  protected
    procedure Draw(W, H: Integer); override;
    procedure KeyPress(var Key: Char); override;
  public
    Glyph: TUiGlyph;
    Title, Note, State: string;
    Here: Boolean;
    constructor Create(AOwner: TComponent); override;
    property OnClick;
  end;

implementation

uses System.SysUtils, System.Math, Winapi.GDIPAPI, Winapi.GDIPOBJ, PremiumParts, PlayerLanguage;

const Green = TColor($0078B45A);

function Near: Cardinal;
begin
  Result := DT_LEFT;
  if PlayerIsArabic then Result := DT_RIGHT;
end;

// A place inside a card: a shade beside it, never a frame.
function WellFill(Lift: Boolean = False): TColor;
begin
  Result := MixColor(DP_COLOR_ELEVATED, DP_COLOR_TEXT, IfThen(Lift, 0.075, 0.035));
end;

{ TDrawnPart }

constructor TDrawnPart.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := ControlStyle + [csOpaque];
  DoubleBuffered := True;
end;

procedure TDrawnPart.WMEraseBkgnd(var Msg: TWMEraseBkgnd);
begin Msg.Result := 1; end;

function TDrawnPart.N(Value: Single): Integer;
begin Result := Round(Value * U); end;

function TDrawnPart.Spot(Wide: Integer; L, T, R, B: Integer): TRect;
begin
  Result := Rect(L, T, R, B);
  if PlayerIsArabic then Result := Rect(Wide - R, T, Wide - L, B);
end;

procedure TDrawnPart.DrawAt(Canvas: TCanvas; W, H: Integer);
begin
  Pen := Canvas;
  U := CurrentPPI / 96;
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := ColorBehind(Self);
  Canvas.FillRect(Rect(0, 0, W, H));
  Draw(W, H);
end;

procedure TDrawnPart.Paint;
begin DrawAt(Canvas, Width, Height); end;

{ TMediaTile }

constructor TMediaTile.Create(AOwner: TComponent);
begin
  inherited;
  TabStop := True;
  Cursor := crHandPoint;
end;

procedure TMediaTile.SetChecked(Value: Boolean);
begin
  if FChecked = Value then Exit;
  FChecked := Value;
  Invalidate;
end;

procedure TMediaTile.CMMouseEnter(var Msg: TMessage);
begin inherited; FNear := True; Invalidate; end;

procedure TMediaTile.CMMouseLeave(var Msg: TMessage);
begin inherited; FNear := False; Invalidate; end;

procedure TMediaTile.Click;
begin
  Checked := not Checked;
  inherited;
end;

procedure TMediaTile.KeyPress(var Key: Char);
begin
  inherited;
  if Key = ' ' then Click;
end;

procedure TMediaTile.Draw(W, H: Integer);
begin
  var G := SmoothGraphics(Pen.Handle);
  try
    var Rim: TGPColor := 0;
    if ShowsFocus(Self) then Rim := MakeGDIColor(DP_COLOR_MUTED);
    FillRound(G, Rect(0, 0, W, H), 10 * U, MakeGDIColor(WellFill(FNear)), Rim);
    PaintBadge(G, Glyph, Spot(W, N(12), N(12), N(44), N(44)), U);
    var Knob := Spot(W, W - N(42), N(21), W - N(14), N(35));
    DrawSwitch(G, Knob.Left, Knob.Top, U, Ord(FChecked), Ord(FNear), True, PlayerIsArabic);
  finally G.Free; end;
  DrawWords(Pen, Title, Spot(W, N(54), N(9), W - N(48), N(29)), 10, DP_COLOR_TEXT, Near, True);
  DrawWords(Pen, Format(Translate('%d types'), [Length(Types)]), Spot(W, N(54), N(28), W - N(48), N(46)), 8, DP_COLOR_MUTED, Near);
  var X := N(12); var Y := N(56);
  for var Kind in Types do
  begin
    var Word := Kind.Substring(1).ToUpper;
    Pen.Font.Name := PlayerUIFont; Pen.Font.Size := 8; Pen.Font.Style := [];
    var Wide := Pen.TextWidth(Word) + N(13);
    if X + Wide > W - N(10) then begin X := N(12); Inc(Y, N(25)); end;
    if Y + N(21) > H - N(6) then Break;
    var R := Spot(W, X, Y, X + Wide, Y + N(21));
    var Ink := SmoothGraphics(Pen.Handle);
    try FillRound(Ink, R, 6 * U, MakeGDIColor(DP_COLOR_TEXT, IfThen(FChecked, 20, 9)), 0); finally Ink.Free; end;
    var Colour: TColor := DP_COLOR_TEXT;
    if not FChecked then Colour := MixColor(DP_COLOR_ELEVATED, DP_COLOR_MUTED, 0.6);
    DrawWords(Pen, Word, R, 8, Colour, DT_CENTER, False, True);
    Inc(X, Wide + N(5));
  end;
end;

{ TMenuPicture }

procedure TMenuPicture.Draw(W, H: Integer);
const RowHigh = 27;
begin
  var G := SmoothGraphics(Pen.Handle);
  try
    FillRound(G, Rect(0, 0, W, H), 10 * U, MakeGDIColor(WellFill), 0);
    // The file the menu belongs to stands beside it.
    var Sheet := Spot(W, N(20), (H - N(62)) div 2, N(72), (H - N(62)) div 2 + N(46));
    FillRound(G, Sheet, 8 * U, MakeGDIColor(DP_COLOR_ACCENT, 34), 0);
    DrawUiGlyph(G, ugPlaySolid, Sheet.CenterPoint.X, Sheet.CenterPoint.Y, 20 * U, MakeGDIColor(DP_COLOR_ACCENT));
    var Rows := 2 + Ord(ShowPlay) + Ord(ShowAdd);
    var High := N(Rows * RowHigh + 12);
    var Top := (H - High) div 2;
    var Menu := Spot(W, N(88), Top, W - N(10), Top + High);
    FillRound(G, Menu, 9 * U, MakeGDIColor(MixColor(DP_COLOR_ELEVATED, DP_COLOR_TEXT, 0.10)), 0);
  finally G.Free; end;
  DrawWords(Pen, 'Film.mkv', Spot(W, N(10), (H + N(62)) div 2 - N(12), N(84), (H + N(62)) div 2 + N(6)), 8, DP_COLOR_MUTED, DT_CENTER, False, True);
  var Rows := 2 + Ord(ShowPlay) + Ord(ShowAdd);
  var Y := (H - N(Rows * RowHigh + 12)) div 2 + N(6);
  // Entries of other programs are only hinted at.
  for var Row := 0 to 3 do
  begin
    if ((Row = 1) and not ShowPlay) or ((Row = 2) and not ShowAdd) then Continue;
    var Middle := Y + N(RowHigh) div 2;
    var Ink := SmoothGraphics(Pen.Handle);
    try
      if Row in [0, 3] then
      begin
        FillRound(Ink, Spot(W, N(104), Middle - N(6), N(116), Middle + N(6)), 3 * U, MakeGDIColor(DP_COLOR_TEXT, 26), 0);
        FillRound(Ink, Spot(W, N(126), Middle - N(3), N(126) + (W - N(180)) * (5 - Row) div 9, Middle + N(3)), 3 * U, MakeGDIColor(DP_COLOR_TEXT, 26), 0);
      end
      else
      begin
        FillRound(Ink, Spot(W, N(93), Y + N(1), W - N(15), Y + N(RowHigh - 1)), 6 * U, MakeGDIColor(SelectedFill), 0);
        var Mark: TUiGlyph := ugPlay;
        if Row = 2 then Mark := ugAdd;
        DrawUiGlyph(Ink, Mark, Spot(W, N(104), 0, N(116), 1).CenterPoint.X, Middle, 15 * U, MakeGDIColor(DP_COLOR_ACCENT));
      end;
    finally Ink.Free; end;
    var Words := '';
    if Row = 1 then Words := Translate('Play with VLC Modern') else if Row = 2 then Words := Translate('Add to VLC Modern playlist');
    if Words <> '' then DrawWords(Pen, Words, Spot(W, N(122), Y, W - N(17), Y + N(RowHigh)), 9, DP_COLOR_TEXT, Near);
    Inc(Y, N(RowHigh));
  end;
end;

{ TLevelPicture }

procedure TLevelPicture.Draw(W, H: Integer);
const
  Peaks: array[0..3] of Double = (-1, -13, -5, -17); // the last one has no tag
  Aim = -7;

  procedure Panel(const R: TRect; After: Boolean; const Name: string);
  begin
    var Lead := 0.0;
    for var I := 0 to 2 do if I = 0 then Lead := Peaks[I] else Lead := Max(Lead, Peaks[I]);
    var G := SmoothGraphics(Pen.Handle);
    try
      FillRound(G, R, 10 * U, MakeGDIColor(WellFill), 0);
      var Middle := (R.Top + R.Bottom - N(26)) / 2;
      var Half: Double := (R.Height - N(26)) / 2 - N(12);
      var Room := (R.Width - N(28)) / 4;
      var Lined := After and (Mode > 0);
      for var Track := 0 to 3 do
      begin
        var Peak := Peaks[Track];
        if Lined then
          if Track = 3 then Peak := Peak + Missing
          else if Mode = 1 then Peak := Aim + Preamp
          else Peak := Peak + Aim + Preamp - Lead;
        if Lined and Protect then Peak := Min(Peak, 0);
        var From := R.Left + N(14) + Track * Room + N(5);
        var Step := N(6);
        var Count := Max(1, Trunc((Room - N(10)) / Step));
        for var I := 0 to Count - 1 do
        begin
          var Wave := 0.42 + 0.34 * Abs(Sin(I * 1.7 + Track * 2.1)) + 0.24 * Abs(Sin(I * 0.63 + Track));
          if I = Count div 2 then Wave := 1;
          Wave := Wave * Sqrt(Sin(Pi * (I + 0.7) / (Count + 0.4)));
          var Loud := Wave * Power(10, Peak / 20);
          var Cut := Loud > 1.001;
          var High := Max(N(2), Half * Min(1, Loud));
          var Tint := DP_COLOR_ACCENT;
          if not After then Tint := DP_COLOR_MUTED;
          if Track = 3 then Tint := MixColor(Tint, DP_COLOR_ELEVATED, 0.45);
          // Sound over the top is cut off: that is heard as crackling.
          if Cut then Tint := TColor($006A6AE0);
          var X := Round(From + I * Step);
          FillRound(G, Rect(X, Round(Middle - High), X + N(3), Round(Middle + High)), 1.5 * U, MakeGDIColor(Tint), 0);
        end;
      end;
      if Lined then
      begin
        var Level := Half * Min(1, Power(10, (Aim + Preamp) / 20));
        var Line := TGPPen.Create(MakeGDIColor(DP_COLOR_TEXT, 90), 1);
        try
          Line.SetDashStyle(DashStyleDash);
          G.DrawLine(Line, R.Left + N(12), Round(Middle - Level) - 0.5, R.Right - N(12), Round(Middle - Level) - 0.5);
        finally Line.Free; end;
      end;
    finally G.Free; end;
    DrawWords(Pen, Name, Rect(R.Left + N(14), R.Bottom - N(28), R.Right - N(14), R.Bottom - N(6)), 9, DP_COLOR_MUTED, DT_CENTER);
  end;

begin
  var Gap := N(12);
  var Wide := (W - Gap) div 2;
  Panel(Spot(W, 0, 0, Wide, H), False, Translate('Original'));
  Panel(Spot(W, W - Wide, 0, W, H), True, Translate('With your choices'));
end;

{ TSubtitlePicture }

procedure TSubtitlePicture.Draw(W, H: Integer);
const
  Inks: array[0..3] of Cardinal = ($FFFFFFFF, $FFFFE08A, $FF80FF80, $FF80E8FF);
  Shadows: array[0..3] of Byte = (0, 64, 128, 192);
  Backs: array[0..4] of Byte = (0, 64, 128, 192, 255);
  Tones: array[0..2] of Cardinal = ($FF7C6C80, $FF465062, $FF1E2832);
begin
  // The lower part of a film as wide as this card.
  var Film: Single := W * 9 / 16;
  var Whole := TGPBitmap.Create(W, H, PixelFormat32bppPARGB);
  try
    var G := TGPGraphics.Create(Whole);
    try
      G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
      var Sky := TGPLinearGradientBrush.Create(MakePoint(0.0, -1.0), MakePoint(0.0, H + 1.0), MakeColor(255, 62, 70, 92), MakeColor(255, 206, 142, 112));
      try G.FillRectangle(Sky, 0, 0, W, H); finally Sky.Free; end;
      var Sun := TGPSolidBrush.Create(MakeColor(255, 255, 226, 188));
      try G.FillEllipse(Sun, W * 0.72, H * 0.20, H * 0.24, H * 0.24); finally Sun.Free; end;
      for var Layer := 0 to 2 do
      begin
        var Points: TArray<TGPPointF>;
        SetLength(Points, 52);
        for var I := 0 to 49 do
        begin
          var X := I / 49 * W / H;
          Points[I] := MakePoint(I / 49 * W, H * (0.50 + Layer * 0.15 + 0.085 * Sin(X * (1.9 + Layer * 0.8) + Layer * 1.9) + 0.03 * Sin(X * (6.1 + Layer * 2) + Layer)));
        end;
        Points[50] := MakePoint(W * 1.0, H + 2.0);
        Points[51] := MakePoint(0.0, H + 2.0);
        var Hill := TGPSolidBrush.Create(Tones[Layer]);
        try G.FillPolygon(Hill, PGPPointF(@Points[0]), Length(Points)); finally Hill.Free; end;
      end;

      var High: Single := Film / Max(6, Round(16.0 * 22 / Max(1, Size)));
      var Family := TGPFontFamily.Create(Face);
      if not Family.IsAvailable then begin Family.Free; Family := TGPFontFamily.Create('Segoe UI'); end;
      var Words := TGPGraphicsPath.Create;
      var Format_ := TGPStringFormat.Create;
      try
        Format_.SetAlignment(StringAlignmentCenter);
        Format_.SetLineAlignment(StringAlignmentFar);
        if PlayerIsArabic then Format_.SetFormatFlags(StringFormatFlagsDirectionRightToLeft);
        var Low := Min(Margin * Film / 1080, H * 0.45);
        var Text := Translate('This is how your subtitles will look.');
        var Style := FontStyleRegular;
        if Bold then Style := FontStyleBold;
        Words.AddString(Text, -1, Family, Style, High, MakeRect(0.0, 0.0, W, H - High * 0.35 - Low), Format_);
        var Edge: TGPRectF;
        Words.GetBounds(Edge);
        if Back > 0 then
        begin
          var Plate := TGPSolidBrush.Create(MakeColor(Backs[Back], 0, 0, 0));
          try G.FillRectangle(Plate, Edge.X - High * 0.25, Edge.Y - High * 0.2, Edge.Width + High * 0.5, Edge.Height + High * 0.4); finally Plate.Free; end;
        end;
        if Shadow > 0 then
        begin
          var Dark := TGPSolidBrush.Create(MakeColor(Shadows[Shadow], 0, 0, 0));
          var Away := TGPMatrix.Create(1, 0, 0, 1, High * 0.07, High * 0.07);
          try
            var Copy := Words.Clone;
            try Copy.Transform(Away); G.FillPath(Dark, Copy); finally Copy.Free; end;
          finally Away.Free; Dark.Free; end;
        end;
        if Outline > 0 then
        begin
          var Rim := TGPPen.Create(MakeColor(255, 0, 0, 0), High * Outline * 0.045);
          try Rim.SetLineJoin(LineJoinRound); G.DrawPath(Rim, Words); finally Rim.Free; end;
        end;
        var Fill := TGPSolidBrush.Create(Inks[EnsureRange(Ink, 0, 3)]);
        try G.FillPath(Fill, Words); finally Fill.Free; end;
      finally Format_.Free; Words.Free; Family.Free; end;
    finally G.Free; end;
    var Screen_ := SmoothGraphics(Pen.Handle);
    var Brush := TGPTextureBrush.Create(Whole);
    var Path := TGPGraphicsPath.Create;
    try
      RoundShape(Path, Rect(0, 0, W, H), 10 * U, False);
      Screen_.FillPath(Brush, Path);
    finally Path.Free; Brush.Free; Screen_.Free; end;
  finally Whole.Free; end;
end;

{ TVersionPicture }

destructor TVersionPicture.Destroy;
begin
  FEmblem.Free;
  inherited;
end;

procedure TVersionPicture.Draw(W, H: Integer);
begin
  if FEmblem = nil then FEmblem := ResourcePicture('APP_ICON_PNG');
  var Side := N(84);
  var Icon := Spot(W, N(4), (H - Side) div 2, N(4) + Side, (H + Side) div 2);
  var G := SmoothGraphics(Pen.Handle);
  try
    G.SetInterpolationMode(InterpolationModeHighQualityBicubic);
    G.DrawImage(TGPBitmap(FEmblem), Icon.Left, Icon.Top, Icon.Width, Icon.Height);
  finally G.Free; end;
  var Top := H div 2 - N(46);
  var Full := 'VLC Modern ' + Version;
  Pen.Font.Name := PlayerUIFont; Pen.Font.Size := 17; Pen.Font.Style := [fsBold];
  if Pen.TextWidth(Full) > W - N(110) then Full := Version;
  DrawWords(Pen, Full, Spot(W, N(106), Top, W, Top + N(34)), 17, DP_COLOR_TEXT, Near, True, True);
  var X := N(106);
  for var Chip in Chips do
  begin
    if Chip = '' then Continue;
    Pen.Font.Name := PlayerUIFont; Pen.Font.Size := 8; Pen.Font.Style := [];
    var Wide := Pen.TextWidth(Chip) + N(20);
    if X + Wide > W then Break;
    var R := Spot(W, X, Top + N(38), X + Wide, Top + N(60));
    var Ink := SmoothGraphics(Pen.Handle);
    try FillRound(Ink, R, 11 * U, MakeGDIColor(DP_COLOR_TEXT, 18), 0); finally Ink.Free; end;
    DrawWords(Pen, Chip, R, 8, DP_COLOR_MUTED, DT_CENTER);
    Inc(X, Wide + N(6));
  end;
end;

{ TPartTile }

constructor TPartTile.Create(AOwner: TComponent);
begin
  inherited;
  TabStop := True;
  Cursor := crHandPoint;
end;

procedure TPartTile.CMMouseEnter(var Msg: TMessage);
begin inherited; FNear := True; Invalidate; end;

procedure TPartTile.CMMouseLeave(var Msg: TMessage);
begin inherited; FNear := False; Invalidate; end;

procedure TPartTile.KeyPress(var Key: Char);
begin
  inherited;
  if CharInSet(Key, [' ', #13]) then Click;
end;

procedure TPartTile.Draw(W, H: Integer);
begin
  Pen.Font.Name := PlayerUIFont; Pen.Font.Size := 8; Pen.Font.Style := [];
  var Wide := Pen.TextWidth(State) + N(30);
  var Pill := Spot(W, N(12), H - N(34), N(12) + Wide, H - N(12));
  var Tint: TColor := DP_COLOR_MUTED;
  if Here then Tint := Green;
  var G := SmoothGraphics(Pen.Handle);
  try
    var Rim: TGPColor := 0;
    if ShowsFocus(Self) then Rim := MakeGDIColor(DP_COLOR_MUTED);
    FillRound(G, Rect(0, 0, W, H), 10 * U, MakeGDIColor(WellFill(FNear)), Rim);
    PaintBadge(G, Glyph, Spot(W, N(12), N(12), N(44), N(44)), U);
    if State <> '' then
    begin
      FillRound(G, Pill, 11 * U, MakeGDIColor(Tint, 34), 0);
      var Mark: TUiGlyph := ugDownload;
      if Here then Mark := ugDone;
      var Dot := Spot(W, N(19), Pill.Top, N(31), Pill.Bottom);
      DrawUiGlyph(G, Mark, Dot.CenterPoint.X, Dot.CenterPoint.Y, 13 * U, MakeGDIColor(MixColor(Tint, DP_COLOR_TEXT, 0.25)));
    end;
  finally G.Free; end;
  if State <> '' then DrawWords(Pen, State, Spot(W, N(35), Pill.Top, N(12) + Wide, Pill.Bottom), 8, MixColor(Tint, DP_COLOR_TEXT, 0.25), Near);
  // In a narrow tile the words go under the mark.
  var Left := N(54); var Down := 0;
  if (W < N(185)) and (H >= N(124)) then begin Left := N(12); Down := N(39); end;
  DrawWords(Pen, Title, Spot(W, Left, Down + N(9), W - N(8), Down + N(29)), 9, DP_COLOR_TEXT, Near, True);
  DrawWords(Pen, Note, Spot(W, Left, Down + N(28), W - N(8), Down + N(46)), 8, DP_COLOR_MUTED, Near, False, True);
end;

end.
