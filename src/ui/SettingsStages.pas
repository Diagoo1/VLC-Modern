unit SettingsStages;

// The pictures of the playback, video, audio, network, colour and timing pages
// of the settings: what a choice does, drawn beside it, and the boards that are
// the choice themselves.

interface

uses System.Classes, System.Types, Winapi.Windows, Winapi.Messages, Vcl.Controls, Vcl.Graphics, Vcl.ExtCtrls,
  Winapi.GDIPAPI, Winapi.GDIPOBJ, IconSets, CurvedControls, SettingsPictures;

type
  // How far each key goes from the place that is playing.
  TJumpPicture = class(TDrawnPart)
  protected
    procedure Draw(W, H: Integer); override;
  public
    Steps: array[0..2] of Integer; // seconds
  end;

  // A film on a screen with the chosen shape, crop and size.
  TFramePicture = class(TDrawnPart)
  private
    FScene: TGPBitmap;
  protected
    procedure Draw(W, H: Integer); override;
  public
    Aspect, Crop: string; // as in the lists: 16:9, 2.35:1; others = as the film is
    Zoom: Integer; // percent; 0 fits the window
    destructor Destroy; override;
  end;

  // The listener between the speakers, each with what it plays.
  TSpeakerPicture = class(TDrawnPart)
  protected
    procedure Draw(W, H: Integer); override;
  public
    Mode: Integer; // as in the list of layouts
  end;

  // A drawn part that answers the pointer and glides to its new values.
  TLivePart = class(TDrawnPart)
  private
    FTimer: TTimer;
    FMotionAt: Double;
    procedure Tick(Sender: TObject);
    procedure CMMouseLeave(var Msg: TMessage); message CM_MOUSELEAVE;
    procedure CMFocusChanged(var Msg: TMessage); message CM_FOCUSCHANGED;
    procedure WMGetDlgCode(var Msg: TWMGetDlgCode); message WM_GETDLGCODE;
  protected
    FHot: Integer;
    function Approach(var Shown: Single; Target, Keep, Near: Single): Boolean; // still on its way
    function Advance(Keep: Single): Boolean; virtual; // True while anything moves
    function SpotAt(X, Y: Integer): Integer; virtual;
    procedure Glide;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
  public
    constructor Create(AOwner: TComponent); override;
  end;

  // The way of a stream to the screen, and the four sizes of its reserve.
  TBufferBoard = class(TLivePart)
  private
    FItemIndex: Integer;
    FShown: Single;
    FTiles: array[0..3] of TRect;
    procedure SetItemIndex(Value: Integer);
  protected
    function Advance(Keep: Single): Boolean; override;
    function SpotAt(X, Y: Integer): Integer; override;
    procedure Draw(W, H: Integer); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  public
    constructor Create(AOwner: TComponent); override;
    property ItemIndex: Integer read FItemIndex write SetItemIndex;
  end;

  TColours = record
    Contrast, Brightness, Hue, Saturation, Gamma: Integer; // percent, hue in degrees
    class operator Equal(const A, B: TColours): Boolean;
  end;

  // One picture, before on one side of the line and after on the other.
  TColourPicture = class(TLivePart)
  private
    FScene, FTuned: TBitmap;
    FSplit: Single;
    FHeld: Boolean;
    FDone: TColours;
    procedure HoldAt(X: Integer);
  protected
    function SpotAt(X, Y: Integer): Integer; override;
    procedure Draw(W, H: Integer); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  public
    Colours: TColours;
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

  // Ready-made looks, each on a small picture of its own.
  TLookStrip = class(TLivePart)
  private
    FItemIndex: Integer;
    FPictures: array of TBitmap;
    FOnPick: TNotifyEvent;
    procedure SetItemIndex(Value: Integer);
    procedure Pick(Value: Integer);
  protected
    function SpotAt(X, Y: Integer): Integer; override;
    procedure Draw(W, H: Integer); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure Match(const Colours: TColours); // lights the look these values are
    function Chosen: TColours;
    property ItemIndex: Integer read FItemIndex write SetItemIndex;
    property OnPick: TNotifyEvent read FOnPick write FOnPick;
  end;

  // Picture, sound and subtitles under each other as they reach the viewer.
  TTimingPicture = class(TLivePart)
  private
    FShown: array[0..1] of Single;
    FHeld, FHeldX, FHeldFrom: Integer;
    FLanes: array[0..2] of TRect;
    FScale: Single; // pixels for a millisecond
  protected
    function Advance(Keep: Single): Boolean; override;
    function SpotAt(X, Y: Integer): Integer; override;
    procedure Draw(W, H: Integer); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
  public
    Sliders: array[0..1] of TPlayerSlider; // sound, subtitles
    constructor Create(AOwner: TComponent); override;
    procedure Refresh;
  end;

  // One delay: its value in large, what it means, a slider and steps.
  TDelayBoard = class(TLivePart)
  private
    FShown: Single;
    FHeld: Boolean;
    function PartRect(Part, W, H: Integer): TRect; // 0..4 the steps, 5 the slider
    procedure DragTo(X: Integer);
  protected
    function Advance(Keep: Single): Boolean; override;
    function SpotAt(X, Y: Integer): Integer; override;
    procedure Draw(W, H: Integer); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean; override;
  public
    Slider: TPlayerSlider;
    Sooner, Later: string; // sentences with %s for the time
    constructor Create(AOwner: TComponent); override;
    procedure Refresh;
  end;

  // What the keys do while a film plays.
  TKeyStrip = class(TDrawnPart)
  protected
    procedure Draw(W, H: Integer); override;
  public
    Names, Keys: TArray<string>; // keys of one entry parted by a space
  end;

const
  LookNames: array[0..5] of string = ('Original', 'Vivid', 'Cinema', 'Soft', 'Brighter shadows', 'Black and white');
  Looks: array[0..5] of TColours = (
    (Contrast: 100; Brightness: 100; Hue: 0; Saturation: 100; Gamma: 100),
    (Contrast: 112; Brightness: 102; Hue: 0; Saturation: 145; Gamma: 100),
    (Contrast: 118; Brightness: 96; Hue: 0; Saturation: 82; Gamma: 94),
    (Contrast: 88; Brightness: 104; Hue: 0; Saturation: 88; Gamma: 108),
    (Contrast: 100; Brightness: 104; Hue: 0; Saturation: 108; Gamma: 140),
    (Contrast: 108; Brightness: 100; Hue: 0; Saturation: 0; Gamma: 100));

// A length of time as short as it can be said: 300 ms, 1.2 s, 5 min.
function ShortTime(Milliseconds: Integer): string;

implementation

uses System.SysUtils, System.Math, PremiumParts, PlayerLanguage;

const BufferTimes: array[0..3] of Integer = (300, 1200, 3500, 10000);

function Near: Cardinal;
begin
  Result := DT_LEFT;
  if PlayerIsArabic then Result := DT_RIGHT;
end;

function Well(Lift: Single = 0.035): TColor;
begin
  Result := MixColor(DP_COLOR_ELEVATED, DP_COLOR_TEXT, Lift);
end;

function ShortTime(Milliseconds: Integer): string;
begin
  if Abs(Milliseconds) < 1000 then Exit(Format(Translate('%d ms'), [Milliseconds]));
  if (Abs(Milliseconds) >= 60000) and (Milliseconds mod 60000 = 0) then Exit(Format(Translate('%d min'), [Milliseconds div 60000]));
  Result := Format(Translate('%s s'), [FormatFloat('0.##', Milliseconds / 1000, TFormatSettings.Invariant)]);
end;

// The same evening everywhere: a sea between hills under balloons of every
// colour, so that each setting has something to act on.
procedure PaintScene(G: TGPGraphics; W, H: Integer);
const Tones: array[0..2] of Cardinal = ($FF8C86A6, $FF4F7F70, $FF2C5A3C);

  procedure Fill(const Points: TArray<TGPPointF>; Colour: Cardinal);
  begin
    var Brush := TGPSolidBrush.Create(Colour);
    try G.FillPolygon(Brush, PGPPointF(@Points[0]), Length(Points)); finally Brush.Free; end;
  end;

  procedure Balloon(X, Y, Size: Single; First, Second: Cardinal);
  begin
    var A := TGPSolidBrush.Create(First);
    var B := TGPSolidBrush.Create(Second);
    var Dark := TGPSolidBrush.Create(Cardinal($FF4A3B34));
    var Rope := TGPPen.Create(Cardinal($B04A3B34), Max(0.6, Size * 0.03));
    try
      Fill([MakePoint(X - Size * 0.44, Y + Size * 0.2), MakePoint(X + Size * 0.44, Y + Size * 0.2),
        MakePoint(X + Size * 0.13, Y + Size * 0.76), MakePoint(X - Size * 0.13, Y + Size * 0.76)], First);
      G.FillEllipse(A, X - Size / 2, Y - Size / 2, Size, Size);
      Fill([MakePoint(X - Size * 0.18, Y + Size * 0.2), MakePoint(X + Size * 0.18, Y + Size * 0.2),
        MakePoint(X + Size * 0.05, Y + Size * 0.76), MakePoint(X - Size * 0.05, Y + Size * 0.76)], Second);
      G.FillEllipse(B, X - Size * 0.2, Y - Size / 2, Size * 0.4, Size);
      G.DrawLine(Rope, X - Size * 0.12, Y + Size * 0.76, X - Size * 0.08, Y + Size * 0.95);
      G.DrawLine(Rope, X + Size * 0.12, Y + Size * 0.76, X + Size * 0.08, Y + Size * 0.95);
      G.FillRectangle(Dark, X - Size * 0.09, Y + Size * 0.93, Size * 0.18, Size * 0.14);
    finally Rope.Free; Dark.Free; B.Free; A.Free; end;
  end;

begin
  G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
  var Sea: Single := H * 0.70;
  var Sky := TGPLinearGradientBrush.Create(MakePoint(0.0, -1.0), MakePoint(0.0, Sea + 1), MakeColor(255, 70, 128, 186), MakeColor(255, 250, 204, 158));
  try G.FillRectangle(Sky, 0.0, 0.0, W, Sea + 1); finally Sky.Free; end;
  var Water := TGPLinearGradientBrush.Create(MakePoint(0.0, Sea - 1), MakePoint(0.0, H + 1.0), MakeColor(255, 222, 170, 140), MakeColor(255, 32, 84, 112));
  try G.FillRectangle(Water, 0.0, Sea, W, H - Sea + 1); finally Water.Free; end;
  var Sun := TGPSolidBrush.Create(MakeColor(255, 255, 244, 214));
  try
    G.FillEllipse(Sun, W * 0.60 - H * 0.09, Sea - H * 0.2, H * 0.18, H * 0.18);
    // Its light on the water.
    for var I := 0 to 6 do
    begin
      Sun.SetColor(MakeColor(150 - I * 17, 255, 236, 200));
      var Long := H * (0.10 + 0.035 * ((I * 5) mod 4) + I * 0.012);
      G.FillRectangle(Sun, W * 0.60 - Long, Sea + H * (0.022 + I * 0.040), Long * 2, Max(1, H * 0.010));
    end;
  finally Sun.Free; end;
  for var Layer := 0 to 2 do
  begin
    var Points: TArray<TGPPointF>;
    SetLength(Points, 62);
    for var I := 0 to 59 do
    begin
      var X := I / 59 * W / H;
      var Rise := 0.17 + 0.08 * Sin(X * (1.7 + Layer) + Layer * 2.2) + 0.03 * Sin(X * (6 + Layer * 2));
      // The near shores stand at both sides and leave the sea open.
      var Side := Abs(I / 59 - 0.58) * 2;
      if Layer > 0 then Rise := Rise * EnsureRange((Side - 0.38 - Layer * 0.16) * 2.6, 0, 1.25) * (1.1 + Layer * 0.25);
      Points[I] := MakePoint(I / 59 * W, Sea + H * (0.1 + 0.21 * Ord(Layer = 2)) * Ord(Layer > 0) - H * Max(0, Rise));
    end;
    var Foot: Single := Sea;
    if Layer = 1 then Foot := Sea + H * 0.1;
    if Layer = 2 then Foot := H * 1.01;
    Points[60] := MakePoint(W * 1.0, Foot);
    Points[61] := MakePoint(0.0, Foot);
    if Layer = 0 then Fill(Points, Tones[Layer])
    else
    begin
      // Left and right shore, each on its own.
      for var Part := 0 to 1 do
      begin
        var Shore: TArray<TGPPointF> := [];
        for var I := 0 to 59 do
          if ((I / 59 < 0.58) = (Part = 0)) and (Points[I].Y < Foot - 0.4) then Shore := Shore + [Points[I]];
        if Length(Shore) < 2 then Continue;
        Fill(Shore + [MakePoint(Shore[High(Shore)].X, Foot), MakePoint(Shore[0].X, Foot)], Tones[Layer]);
      end;
    end;
  end;
  Balloon(W * 0.17, H * 0.27, H * 0.27, $FFE2483D, $FFFFC94A);
  Balloon(W * 0.40, H * 0.17, H * 0.16, $FF3E7BD6, $FFF3F1E8);
  Balloon(W * 0.78, H * 0.23, H * 0.22, $FF2FA37C, $FFF6E27A);
  Balloon(W * 0.92, H * 0.42, H * 0.12, $FF9657C0, $FFF7A8C4);
  // A boat with a red sail.
  var X: Single := W * 0.46; var Y: Single := Sea + H * 0.115; var S: Single := H * 0.17;
  Fill([MakePoint(X, Y - S), MakePoint(X, Y - S * 0.12), MakePoint(X + S * 0.62, Y - S * 0.12)], $FFD8402F);
  Fill([MakePoint(X - S * 0.06, Y - S * 0.86), MakePoint(X - S * 0.06, Y - S * 0.12), MakePoint(X - S * 0.42, Y - S * 0.12)], $FFFFF6E6);
  Fill([MakePoint(X - S * 0.52, Y - S * 0.06), MakePoint(X + S * 0.7, Y - S * 0.06), MakePoint(X + S * 0.5, Y + S * 0.14), MakePoint(X - S * 0.36, Y + S * 0.14)], $FF3A2D2A);
end;

function SceneBitmap(W, H: Integer): TBitmap;
begin
  Result := TBitmap.Create;
  Result.PixelFormat := pf32bit;
  Result.SetSize(Max(1, W), Max(1, H));
  var G := TGPGraphics.Create(Result.Canvas.Handle);
  try PaintScene(G, Result.Width, Result.Height); finally G.Free; end;
end;

// The same sums as the adjust filter of the engine, in its own order: the
// brightness table first, the colours turned and stretched around their grey.
procedure Tune(Source, Target: TBitmap; const C: TColours);
var Light: array[0..255] of Integer;
begin
  Target.PixelFormat := pf32bit;
  Target.SetSize(Source.Width, Source.Height);
  for var I := 0 to 255 do
  begin
    var Value: Double := ((I - 128) * C.Contrast / 100 + 128) / 255 + C.Brightness / 100 - 1;
    Light[I] := Round(255 * Power(EnsureRange(Value, 0, 1), 100 / Max(1, C.Gamma)));
  end;
  var Turn := DegToRad(C.Hue);
  var CosT := Round(Cos(Turn) * C.Saturation * 10.24);
  var SinT := Round(Sin(Turn) * C.Saturation * 10.24);
  for var Y := 0 to Source.Height - 1 do
  begin
    var From: PByte := Source.ScanLine[Y];
    var Into: PByte := Target.ScanLine[Y];
    for var X := 0 to Source.Width - 1 do
    begin
      var B: Integer := From[0]; var G: Integer := From[1]; var R: Integer := From[2];
      var Grey := (R * 306 + G * 601 + B * 117) div 1024;
      var U := (B - Grey) * 504 div 1024; var V := (R - Grey) * 898 div 1024;
      var U2 := (U * CosT + V * SinT) div 1024; var V2 := (V * CosT - U * SinT) div 1024;
      Grey := Light[Grey];
      R := Grey + V2 * 1168 div 1024;
      B := Grey + U2 * 2081 div 1024;
      G := Grey - (V2 * 595 + U2 * 404) div 1024;
      if R < 0 then R := 0 else if R > 255 then R := 255;
      if G < 0 then G := 0 else if G > 255 then G := 255;
      if B < 0 then B := 0 else if B > 255 then B := 255;
      Into[0] := B; Into[1] := G; Into[2] := R; Into[3] := 255;
      Inc(From, 4); Inc(Into, 4);
    end;
  end;
end;

// A picture with round corners at its place.
procedure Hang(G: TGPGraphics; Picture: TGPImage; const R: TRect; Radius: Single);
begin
  var Brush := TGPTextureBrush.Create(Picture);
  var Path := TGPGraphicsPath.Create;
  try
    Brush.TranslateTransform(R.Left, R.Top);
    RoundShape(Path, R, Radius, False);
    G.FillPath(Brush, Path);
  finally Path.Free; Brush.Free; end;
end;

{ TJumpPicture }

procedure TJumpPicture.Draw(W, H: Integer);
const Keys: array[0..2] of string = ('', 'Ctrl', 'Shift');
begin
  var Floor_ := H - N(50);
  var Middle := W div 2;
  var Reach := Middle - N(40);
  var Ends: array[0..2] of Integer;
  for var I := 0 to 2 do Ends[I] := Round(Reach * (I + 1) / 3);
  var G := SmoothGraphics(Pen.Handle);
  try
    FillRound(G, Rect(0, 0, W, H), 10 * U, MakeGDIColor(Well), 0);
    // Time runs from left to right in every language, like the keys.
    FillRound(G, Rect(N(16), Floor_ - N(2), W - N(16), Floor_ + N(2)), 2 * U, MakeGDIColor(DP_COLOR_TEXT, 34), 0);
    FillRound(G, Rect(N(16), Floor_ - N(2), Middle, Floor_ + N(2)), 2 * U, MakeGDIColor(DP_COLOR_ACCENT, 120), 0);
    for var I := 2 downto 0 do
      for var Side in [-1, 1] do
      begin
        var High_: Single := (Floor_ - N(14)) * (0.42 + 0.29 * I);
        var Far: Single := Middle + Side * Ends[I];
        var Strength := 235 - I * 45;
        if Side < 0 then Strength := Strength * 2 div 5;
        var Line := TGPPen.Create(MakeGDIColor(DP_COLOR_ACCENT, Strength), 1.8 * U);
        var Dot := TGPSolidBrush.Create(MakeGDIColor(MixColor(Well, DP_COLOR_ACCENT, Strength / 255)));
        try
          Line.SetLineCap(LineCapRound, LineCapRound, DashCapRound);
          G.DrawBezier(Line, Middle, Floor_ - 5 * U, Middle + (Far - Middle) * 0.12, Floor_ - High_ * 1.28,
            Middle + (Far - Middle) * 0.88, Floor_ - High_ * 1.28, Far, Floor_ - 5 * U);
          G.FillEllipse(Dot, Far - 5 * U, Floor_ - 5 * U, 10 * U, 10 * U);
        finally Dot.Free; Line.Free; end;
      end;
    var Knob := TGPSolidBrush.Create(MakeGDIColor(DP_COLOR_ACCENT));
    try
      G.FillEllipse(Knob, Middle - 9 * U, Floor_ - 9 * U, 18 * U, 18 * U);
      Knob.SetColor(MakeColor(255, 255, 255, 255));
      G.FillEllipse(Knob, Middle - 5 * U, Floor_ - 5 * U, 10 * U, 10 * U);
    finally Knob.Free; end;
  finally G.Free; end;
  for var I := 0 to 2 do
    for var Side in [-1, 1] do
    begin
      var X := Middle + Side * Ends[I];
      var Mark := '+'; var Arrow := #$2192;
      if Side < 0 then begin Mark := #$2212; Arrow := #$2190; end;
      var Colour := DP_COLOR_TEXT;
      if Side < 0 then Colour := DP_COLOR_MUTED;
      var Said := Mark + ShortTime(Steps[I] * 1000);
      if PlayerIsArabic then Said := #$200E + Mark + #$200F + ShortTime(Steps[I] * 1000);
      DrawWords(Pen, Said, Rect(X - N(46), Floor_ + N(6), X + N(46), Floor_ + N(23)), 9, Colour, DT_CENTER, True);
      var Caps: TArray<string> := [Arrow];
      if Keys[I] <> '' then Caps := [Keys[I], Arrow];
      Pen.Font.Name := PlayerUIFont; Pen.Font.Size := 8; Pen.Font.Style := [];
      var Wide := N(22);
      if Keys[I] <> '' then Inc(Wide, Max(N(22), Pen.TextWidth(Keys[I]) + N(12)) + N(4));
      DrawKeyCaps(Pen, Caps, X + Wide div 2, Floor_ + N(35), W, CurrentPPI, False);
    end;
end;

{ TFramePicture }

destructor TFramePicture.Destroy;
begin
  FScene.Free;
  inherited;
end;

function ShapeOf(const Text: string; Usual: Single): Single;
begin
  Result := Usual;
  var Parts := Text.Split([':']);
  if Length(Parts) <> 2 then Exit;
  var A := StrToFloatDef(Parts[0], 0, TFormatSettings.Invariant);
  var B := StrToFloatDef(Parts[1], 0, TFormatSettings.Invariant);
  if (A > 0) and (B > 0) then Result := A / B;
end;

procedure TFramePicture.Draw(W, H: Integer);
const Film = 16 / 9;
begin
  if FScene = nil then
  begin
    FScene := TGPBitmap.Create(640, 360, PixelFormat32bppPARGB);
    var Ink := TGPGraphics.Create(FScene);
    try PaintScene(Ink, 640, 360); finally Ink.Free; end;
  end;
  // A monitor on its foot.
  var Foot := N(20);
  var High_ := Min(H - Foot - N(4), Round((W - N(8)) / 1.68));
  var Wide := Round(High_ * 1.68);
  var Case_ := Bounds((W - Wide) div 2, Max(0, (H - Foot - High_) div 2), Wide, High_);
  var View := Case_; View.Inflate(-N(6), -N(6));
  // The part of the film that is left, then its shape on the screen.
  var Shape := ShapeOf(Aspect, Film);
  var Cut := ShapeOf(Crop, Shape);
  var Part := RectF(0, 0, 1, 1);
  if Cut > Shape then begin Part.Top := (1 - Shape / Cut) / 2; Part.Bottom := 1 - Part.Top; end
  else begin Part.Left := (1 - Cut / Shape) / 2; Part.Right := 1 - Part.Left; end;
  var X: Single := View.Width; var Y: Single := X / Cut;
  if Y > View.Height then begin Y := View.Height; X := Y * Cut; end;
  if Zoom > 0 then
  begin
    // A film half as wide as the screen at its own size.
    Y := View.Width * 0.5 / Film * Zoom / 100 * (Part.Bottom - Part.Top); X := Y * Cut;
  end;
  var G := SmoothGraphics(Pen.Handle);
  try
    var Middle := Case_.CenterPoint.X;
    FillRound(G, Rect(Middle - N(9), Case_.Bottom - N(2), Middle + N(9), Case_.Bottom + N(12)), 1, MakeGDIColor(Well(0.13)), 0);
    FillRound(G, Rect(Middle - N(38), Case_.Bottom + N(11), Middle + N(38), Case_.Bottom + N(16)), 2.5 * U, MakeGDIColor(Well(0.18)), 0);
    FillRound(G, Case_, 9 * U, MakeGDIColor(Well(0.16)), 0);
    FillRound(G, View, 4 * U, MakeColor(255, 10, 11, 13), 0);
    var State := G.Save;
    var Path := TGPGraphicsPath.Create;
    try
      RoundShape(Path, View, 4 * U, False);
      G.SetClip(Path);
      G.SetInterpolationMode(InterpolationModeHighQualityBicubic);
      var Spot := MakeRect(View.CenterPoint.X - X / 2, View.CenterPoint.Y - Y / 2, X, Y);
      G.DrawImage(FScene, Spot, Part.Left * 640, Part.Top * 360, Part.Width * 640, Part.Height * 360, UnitPixel);
    finally Path.Free; G.Restore(State); end;
  finally G.Free; end;
end;

{ TSpeakerPicture }

procedure TSpeakerPicture.Draw(W, H: Integer);
type TPlace = record X, Y: Single; Name: string; On_: Boolean; end;
var Places: TArray<TPlace>;

  procedure Add(X, Y: Single; const Name: string; Lit: Boolean = True);
  begin
    var Place: TPlace;
    Place.X := X; Place.Y := Y; Place.Name := Name; Place.On_ := Lit;
    Places := Places + [Place];
  end;

begin
  var L := Translate('L (left speaker)');
  var R := Translate('R (right speaker)');
  var Rear := Mode in [0, 5];
  case Mode of
    2: begin Add(0.17, 0.22, R); Add(0.83, 0.22, L); end;
    3: begin Add(0.17, 0.22, L); Add(0.83, 0.22, L); end;
    4: begin Add(0.17, 0.22, R); Add(0.83, 0.22, R); end;
  else begin Add(0.17, 0.22, L); Add(0.83, 0.22, R); end;
  end;
  Add(0.5, 0.15, '', Mode = 0);
  Add(0.13, 0.80, '', Rear);
  Add(0.87, 0.80, '', Rear);
  var G := SmoothGraphics(Pen.Handle);
  try
    FillRound(G, Rect(0, 0, W, H), 10 * U, MakeGDIColor(Well), 0);
    var State := G.Save;
    var Room := TGPGraphicsPath.Create;
    try
      RoundShape(Room, Rect(0, 0, W, H), 10 * U, False);
      G.SetClip(Room);
      var CX: Single := W / 2; var CY: Single := H * 0.63;
      for var Place in Places do
        if Place.On_ then
        begin
          // Sound on its way to the listener.
          var X: Single := Place.X * W; var Y: Single := Place.Y * H;
          var Angle := RadToDeg(ArcTan2(CY - Y, CX - X));
          for var Ring := 1 to 3 do
          begin
            var Radius: Single := (15 + Ring * 10) * U;
            var Wave := TGPPen.Create(MakeGDIColor(DP_COLOR_ACCENT, 190 - Ring * 48), 2 * U);
            try
              Wave.SetLineCap(LineCapRound, LineCapRound, DashCapRound);
              G.DrawArc(Wave, X - Radius, Y - Radius, 2 * Radius, 2 * Radius, Angle - 30, 60);
            finally Wave.Free; end;
          end;
        end;
      for var Place in Places do
      begin
        var X := Round(Place.X * W); var Y := Round(Place.Y * H);
        var Box := Rect(X - N(13), Y - N(13), X + N(13), Y + N(13));
        if Place.On_ then FillRound(G, Box, 8 * U, MakeGDIColor(MixColor(DP_COLOR_ELEVATED, DP_COLOR_ACCENT, 0.32)), 0)
        else FillRound(G, Box, 8 * U, MakeGDIColor(Well(0.09)), 0);
        if Place.Name = '' then
        begin
          var Cone := TGPSolidBrush.Create(MakeGDIColor(DP_COLOR_MUTED, 120));
          try
            if Place.On_ then Cone.SetColor(MakeGDIColor(DP_COLOR_ACCENT));
            G.FillEllipse(Cone, X - 4.5 * U, Y - 4.5 * U, 9 * U, 9 * U);
          finally Cone.Free; end;
        end;
      end;
      // The listener from above: shoulders, then the head.
      var Body := TGPSolidBrush.Create(MakeGDIColor(Well(0.22)));
      try
        G.FillEllipse(Body, CX - 27 * U, CY - 3 * U, 54 * U, 23 * U);
        Body.SetColor(MakeGDIColor(MixColor(DP_COLOR_ELEVATED, DP_COLOR_TEXT, 0.6)));
        G.FillEllipse(Body, CX - 11.5 * U, CY - 12 * U, 23 * U, 25 * U);
      finally Body.Free; end;
    finally Room.Free; G.Restore(State); end;
  finally G.Free; end;
  for var Place in Places do
    if Place.Name <> '' then
      DrawWords(Pen, Place.Name, Bounds(Round(Place.X * W) - N(13), Round(Place.Y * H) - N(13), N(26), N(26)), 9, DP_COLOR_ACCENT, DT_CENTER, True);
end;

{ TLivePart }

constructor TLivePart.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := ControlStyle + [csCaptureMouse, csClickEvents, csDoubleClicks];
  FHot := -1;
  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.Interval := 15;
  FTimer.OnTimer := Tick;
end;

function TLivePart.Approach(var Shown: Single; Target, Keep, Near: Single): Boolean;
begin
  Shown := Target + (Shown - Target) * Keep;
  Result := Abs(Shown - Target) > Near;
  if not Result then Shown := Target;
end;

function TLivePart.Advance(Keep: Single): Boolean;
begin Result := False; end;

function TLivePart.SpotAt(X, Y: Integer): Integer;
begin Result := -1; end;

// In sight it moves; out of sight it is there at once.
procedure TLivePart.Glide;
begin
  if not Showing then Advance(0)
  else if not FTimer.Enabled then
  begin
    FMotionAt := MotionClock;
    FTimer.Enabled := True;
  end;
  Invalidate;
end;

procedure TLivePart.Tick(Sender: TObject);
begin
  var Now_ := MotionClock;
  FTimer.Enabled := Advance(Exp(-EnsureRange(Now_ - FMotionAt, 1, 100) / 55));
  FMotionAt := Now_;
  Invalidate;
end;

procedure TLivePart.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  var Hot := SpotAt(X, Y);
  if Hot = FHot then Exit;
  FHot := Hot;
  if Hot >= 0 then Cursor := crHandPoint else Cursor := crDefault;
  Invalidate;
end;

procedure TLivePart.CMMouseLeave(var Msg: TMessage);
begin inherited; FHot := -1; Invalidate; end;

procedure TLivePart.CMFocusChanged(var Msg: TMessage);
begin inherited; Invalidate; end;

procedure TLivePart.WMGetDlgCode(var Msg: TWMGetDlgCode);
begin Msg.Result := DLGC_WANTARROWS; end;

{ TBufferBoard }

constructor TBufferBoard.Create(AOwner: TComponent);
begin
  inherited;
  TabStop := True;
  FItemIndex := 1;
  FShown := 1;
end;

procedure TBufferBoard.SetItemIndex(Value: Integer);
begin
  Value := EnsureRange(Value, 0, High(BufferTimes));
  if Value = FItemIndex then Exit;
  FItemIndex := Value;
  Glide;
end;

function TBufferBoard.Advance(Keep: Single): Boolean;
begin Result := Approach(FShown, FItemIndex, Keep, 0.004); end;

function TBufferBoard.SpotAt(X, Y: Integer): Integer;
begin
  for var I := 0 to High(FTiles) do if FTiles[I].Contains(Point(X, Y)) then Exit(I);
  Result := -1;
end;

procedure TBufferBoard.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if Button <> mbLeft then Exit;
  if CanFocus then SetFocus;
  if SpotAt(X, Y) >= 0 then ItemIndex := SpotAt(X, Y);
end;

procedure TBufferBoard.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited;
  var Step := 0;
  case Key of
    VK_LEFT, VK_UP: Step := -1;
    VK_RIGHT, VK_DOWN: Step := 1;
  else Exit; end;
  if PlayerIsArabic and (Key in [VK_LEFT, VK_RIGHT]) then Step := -Step;
  Key := 0;
  ItemIndex := FItemIndex + Step;
end;

procedure TBufferBoard.Draw(W, H: Integer);
const
  Names: array[0..3] of string = ('Fast', 'Balanced', 'Steady', '4K');
  Notes: array[0..3] of string = ('Sports and live events', 'For most connections', 'A weak or changing connection', 'Large files over the network');
begin
  var Tile := N(66);
  var Top := H - Tile;
  var Stage := Rect(0, 0, W, Top - N(10));
  var Y := Stage.CenterPoint.Y - N(9);
  // With more room the way is drawn larger.
  var K := EnsureRange(Stage.Height / Max(1, N(100)), 1, 1.35);
  var Tank := Spot(W, W div 2 - N(112), Y - N(17 * K), W div 2 + N(112), Y + N(17 * K));
  var G := SmoothGraphics(Pen.Handle);
  try
    FillRound(G, Stage, 10 * U, MakeGDIColor(Well), 0);
    var From := Spot(W, N(55 - 21 * K), Y - N(21 * K), N(55 + 21 * K), Y + N(21 * K));
    var Into := Spot(W, W - N(55 + 21 * K), Y - N(21 * K), W - N(55 - 21 * K), Y + N(21 * K));
    // What comes in is uneven, what leaves the reserve is not.
    for var Half := 0 to 1 do
    begin
      var A := N(55 + 21 * K); var B := W div 2 - N(112);
      if Half = 1 then begin A := W div 2 + N(112); B := W - N(55 + 21 * K); end;
      Inc(A, N(10)); Dec(B, N(10));
      var Count := Max(3, (B - A) div N(11));
      for var I := 0 to Count - 1 do
      begin
        var Size: Single := 4 * U;
        var Shade := 200;
        if Half = 0 then
        begin
          Size := (2.6 + 3.2 * Abs(Sin(I * 2.1))) * U;
          Shade := 90 + Round(110 * Abs(Sin(I * 1.3 + 0.6)));
        end;
        var X: Single := A + (B - A) * (I + 0.5) / Count;
        if PlayerIsArabic then X := W - X;
        var Dot := TGPSolidBrush.Create(MakeGDIColor(DP_COLOR_ACCENT, Shade));
        try G.FillEllipse(Dot, X - Size / 2, Y - Size / 2, Size, Size); finally Dot.Free; end;
      end;
    end;
    PaintBadge(G, ugGlobe, From, U * K);
    PaintBadge(G, ugScreen, Into, U * K);
    FillRound(G, Tank, 9 * U, MakeGDIColor(DP_COLOR_SURFACE), 0);
    const Cells = 20;
    var Full: Single := 3 + FShown * 5.65;
    for var I := 0 to Cells - 1 do
    begin
      var X := N(6) + (Tank.Width - N(12)) * I div Cells;
      var X2 := N(6) + (Tank.Width - N(12)) * (I + 1) div Cells - N(3);
      var Cell := Spot(Tank.Width, X, 0, X2, 1);
      Cell := Rect(Tank.Left + Cell.Left, Tank.Top + N(7), Tank.Left + Cell.Right, Tank.Bottom - N(7));
      var Lit := EnsureRange(Full - I, 0, 1);
      FillRound(G, Cell, 2 * U, MakeGDIColor(MixColor(MixColor(DP_COLOR_SURFACE, DP_COLOR_TEXT, 0.08), DP_COLOR_ACCENT, Lit)), 0);
    end;
    for var I := 0 to 3 do
    begin
      var Wide := (W - 3 * N(10)) div 4;
      FTiles[I] := Spot(W, I * (Wide + N(10)), Top, I * (Wide + N(10)) + Wide, H);
      var Tint := EnsureRange(1 - Abs(FShown - I), 0, 1);
      // The neutral choice of every list of the player, no coloured frame.
      var Fill := MixColor(Well(IfThen(FHot = I, 0.06, 0.025)), Well(IfThen(FHot = I, 0.17, 0.145)), Tint);
      var Rim: TGPColor := 0;
      if (I = FItemIndex) and ShowsFocus(Self) then Rim := MakeGDIColor(DP_COLOR_TEXT);
      FillRound(G, FTiles[I], 10 * U, MakeGDIColor(Fill), Rim);
    end;
  finally G.Free; end;
  DrawWords(Pen, Translate('Source'), Spot(W, 0, Y + N(21 * K + 3), N(110), Y + N(21 * K + 21)), 8, DP_COLOR_MUTED, DT_CENTER);
  DrawWords(Pen, Translate('Your screen'), Spot(W, W - N(110), Y + N(21 * K + 3), W, Y + N(21 * K + 21)), 8, DP_COLOR_MUTED, DT_CENTER);
  DrawWords(Pen, Format(Translate('%s kept ready'), [ShortTime(BufferTimes[FItemIndex])]),
    Rect(Tank.Left - N(20), Y + N(21 * K + 1), Tank.Right + N(20), Y + N(21 * K + 21)), 9, DP_COLOR_TEXT, DT_CENTER, True);
  for var I := 0 to 3 do
  begin
    var R := FTiles[I];
    var Time := ShortTime(BufferTimes[I]);
    Pen.Font.Name := PlayerUIFont; Pen.Font.Size := 9; Pen.Font.Style := [];
    var Room := Pen.TextWidth(Time) + N(12);
    var Colour := DP_COLOR_MUTED;
    if I = FItemIndex then Colour := DP_COLOR_TEXT;
    var Line := Rect(R.Left + N(12), R.Top + N(10), R.Right - N(12), R.Top + N(31));
    var First := Line; var Last := Line;
    if PlayerIsArabic then begin First.Left := Line.Left + Room; Last.Right := Line.Left + Room; end
    else begin First.Right := Line.Right - Room; Last.Left := Line.Right - Room; end;
    // In a narrow window the name matters more: the time stands above anyway.
    Pen.Font.Size := 10; Pen.Font.Style := [fsBold];
    if Pen.TextWidth(Translate(Names[I])) > First.Width then begin First := Line; Time := ''; end;
    DrawWords(Pen, Translate(Names[I]), First, 10, DP_COLOR_TEXT, Near, True);
    DrawWords(Pen, Time, Last, 9, Colour, DT_RIGHT - Near);
    // Two short lines when one is not enough.
    Pen.Font.Name := PlayerUIFont; Pen.Font.Size := 8; Pen.Font.Style := []; Pen.Font.Color := DP_COLOR_MUTED;
    Pen.Brush.Style := bsClear;
    var Words := Rect(R.Left + N(12), R.Top + N(31), R.Right - N(8), R.Bottom - N(2));
    if PlayerIsArabic then Words := Rect(R.Left + N(8), Words.Top, R.Right - N(12), Words.Bottom);
    var Flags: Cardinal := Near or DT_WORDBREAK or DT_NOPREFIX or DT_END_ELLIPSIS;
    if PlayerIsArabic then Flags := Flags or DT_RTLREADING;
    DrawText(Pen.Handle, PChar(Translate(Notes[I])), -1, Words, Flags);
  end;
end;

{ TColours }

class operator TColours.Equal(const A, B: TColours): Boolean;
begin
  Result := (A.Contrast = B.Contrast) and (A.Brightness = B.Brightness) and (A.Hue = B.Hue) and
    (A.Saturation = B.Saturation) and (A.Gamma = B.Gamma);
end;

{ TColourPicture }

constructor TColourPicture.Create(AOwner: TComponent);
begin
  inherited;
  TabStop := True;
  FSplit := 0.5;
  Colours := Looks[0];
end;

destructor TColourPicture.Destroy;
begin
  FScene.Free;
  FTuned.Free;
  inherited;
end;

function TColourPicture.SpotAt(X, Y: Integer): Integer;
begin Result := Ord(Abs(X - FSplit * Width) < 18 * CurrentPPI / 96) - 1; end;

procedure TColourPicture.HoldAt(X: Integer);
begin
  FSplit := EnsureRange(X / Max(1, Width), 0.04, 0.96);
  Invalidate;
end;

procedure TColourPicture.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if Button <> mbLeft then Exit;
  if CanFocus then SetFocus;
  FHeld := True;
  HoldAt(X);
end;

procedure TColourPicture.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  if FHeld then HoldAt(X);
  inherited;
end;

procedure TColourPicture.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin inherited; FHeld := False; end;

procedure TColourPicture.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited;
  case Key of
    VK_LEFT: HoldAt(Round((FSplit - 0.03) * Width));
    VK_RIGHT: HoldAt(Round((FSplit + 0.03) * Width));
  else Exit; end;
  Key := 0;
end;

procedure TColourPicture.Draw(W, H: Integer);

  procedure Tell(const Name: string; Left: Boolean; Room: Integer);
  begin
    Pen.Font.Name := PlayerUIFont; Pen.Font.Size := 9; Pen.Font.Style := [];
    var Wide := Pen.TextWidth(Name) + N(22);
    if Wide + N(14) > Room then Exit;
    var X := N(10);
    if not Left then X := W - N(10) - Wide;
    var Pill := Rect(X, H - N(34), X + Wide, H - N(10));
    var G := SmoothGraphics(Pen.Handle);
    try FillRound(G, Pill, 12 * U, MakeGDIColor(RGB(14, 14, 16), 175), 0); finally G.Free; end;
    DrawWords(Pen, Name, Pill, 9, clWhite, DT_CENTER);
  end;

begin
  if (W < 8) or (H < 8) then Exit;
  var Fresh := (FScene = nil) or (FScene.Width <> W) or (FScene.Height <> H);
  if Fresh then
  begin
    FScene.Free;
    FScene := SceneBitmap(W, H);
    if FTuned = nil then FTuned := TBitmap.Create;
  end;
  if Fresh or not (FDone = Colours) then begin Tune(FScene, FTuned, Colours); FDone := Colours; end;
  var Line := Round(FSplit * W);
  var G := SmoothGraphics(Pen.Handle);
  try
    var Before := TGPBitmap.Create(FScene.Handle, 0);
    var After := TGPBitmap.Create(FTuned.Handle, 0);
    try
      Hang(G, Before, Rect(0, 0, W, H), 10 * U);
      var State := G.Save;
      G.SetClip(MakeRect(Line, 0, W - Line, H));
      Hang(G, After, Rect(0, 0, W, H), 10 * U);
      G.Restore(State);
    finally After.Free; Before.Free; end;
    var White := TGPSolidBrush.Create(MakeColor(235, 255, 255, 255));
    try
      G.FillRectangle(White, Line - U, 0, 2 * U, H);
      var Knob: Single := 13 * U;
      if (FHot = 0) or FHeld or ShowsFocus(Self) then Knob := 15 * U;
      White.SetColor(MakeColor(255, 255, 255, 255));
      G.FillEllipse(White, Line - Knob, H / 2 - Knob, 2 * Knob, 2 * Knob);
      var Ink := TGPPen.Create(MakeColor(255, 40, 44, 52), 1.8 * U);
      try
        Ink.SetLineCap(LineCapRound, LineCapRound, DashCapRound);
        for var Side in [-1, 1] do
        begin
          G.DrawLine(Ink, Line + Side * 7.5 * U, H / 2, Line + Side * 3.8 * U, H / 2 - 3.8 * U);
          G.DrawLine(Ink, Line + Side * 7.5 * U, H / 2, Line + Side * 3.8 * U, H / 2 + 3.8 * U);
        end;
      finally Ink.Free; end;
    finally White.Free; end;
  finally G.Free; end;
  Tell(Translate('Original'), True, Line);
  Tell(Translate('With your choices'), False, W - Line);
end;

{ TLookStrip }

constructor TLookStrip.Create(AOwner: TComponent);
begin
  inherited;
  TabStop := True;
  FItemIndex := -1;
  SetLength(FPictures, Length(Looks));
end;

destructor TLookStrip.Destroy;
begin
  for var Picture in FPictures do Picture.Free;
  inherited;
end;

procedure TLookStrip.SetItemIndex(Value: Integer);
begin
  if Value = FItemIndex then Exit;
  FItemIndex := Value;
  Invalidate;
end;

procedure TLookStrip.Match(const Colours: TColours);
begin
  var Found := -1;
  for var I := 0 to High(Looks) do if Looks[I] = Colours then Found := I;
  ItemIndex := Found;
end;

function TLookStrip.Chosen: TColours;
begin Result := Looks[EnsureRange(FItemIndex, 0, High(Looks))]; end;

procedure TLookStrip.Pick(Value: Integer);
begin
  if (Value < 0) or (Value > High(Looks)) then Exit;
  ItemIndex := Value;
  if Assigned(FOnPick) then FOnPick(Self);
end;

function TLookStrip.SpotAt(X, Y: Integer): Integer;
begin
  if (X < 0) or (X >= Width) or (Y < 0) or (Y >= Height) then Exit(-1);
  Result := X * Length(Looks) div Max(1, Width);
  if PlayerIsArabic then Result := High(Looks) - Result;
end;

procedure TLookStrip.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if Button <> mbLeft then Exit;
  if CanFocus then SetFocus;
  Pick(SpotAt(X, Y));
end;

procedure TLookStrip.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited;
  var Step := 0;
  case Key of
    VK_LEFT: Step := -1;
    VK_RIGHT: Step := 1;
  else Exit; end;
  if PlayerIsArabic then Step := -Step;
  Key := 0;
  Pick(EnsureRange(FItemIndex + Step, 0, High(Looks)));
end;

procedure TLookStrip.Draw(W, H: Integer);
begin
  // Each look is a small card: its picture, its name, and the neutral fill of
  // the player's lists when it is the chosen one.
  var Gap := N(4);
  var Edge := N(6);
  var Each := (W - Gap * High(Looks)) div Length(Looks);
  var Wide := Each - 2 * Edge;
  var High_ := H - Edge - N(24);
  if (Wide < 8) or (High_ < 8) then Exit;
  for var I := 0 to High(Looks) do
  begin
    if (FPictures[I] = nil) or (FPictures[I].Width <> Wide) or (FPictures[I].Height <> High_) then
    begin
      FPictures[I].Free;
      FPictures[I] := TBitmap.Create;
      var Scene := SceneBitmap(Wide, High_);
      try Tune(Scene, FPictures[I], Looks[I]); finally Scene.Free; end;
    end;
    var Tile := Spot(W, I * (Each + Gap), 0, I * (Each + Gap) + Each, H);
    var R := Rect(Tile.Left + Edge, Edge, Tile.Left + Edge + Wide, Edge + High_);
    var G := SmoothGraphics(Pen.Handle);
    try
      if I = FItemIndex then FillRound(G, Tile, 10 * U, MakeGDIColor(Well(0.145)), 0)
      else if I = FHot then FillRound(G, Tile, 10 * U, MakeGDIColor(Well(0.06)), 0);
      var Picture := TGPBitmap.Create(FPictures[I].Handle, 0);
      try Hang(G, Picture, R, 7 * U); finally Picture.Free; end;
    finally G.Free; end;
    var Colour := DP_COLOR_MUTED;
    if I = FItemIndex then Colour := DP_COLOR_TEXT;
    var Size := 9;
    Pen.Font.Name := PlayerUIFont; Pen.Font.Style := [];
    repeat
      Pen.Font.Size := Size;
      if (Size = 7) or (Pen.TextWidth(Translate(LookNames[I])) <= R.Width + N(5)) then Break;
      Dec(Size);
    until False;
    DrawWords(Pen, Translate(LookNames[I]), Rect(Tile.Left, R.Bottom + N(2), Tile.Right, H - N(1)), Size, Colour, DT_CENTER);
  end;
end;

{ TTimingPicture }

const LaneNames: array[0..2] of string = ('Picture', 'Sound', 'Subtitles');

constructor TTimingPicture.Create(AOwner: TComponent);
begin
  inherited;
  FHeld := -1;
end;

procedure TTimingPicture.Refresh;
begin
  if FHeld >= 0 then begin for var I := 0 to 1 do FShown[I] := Sliders[I].Position; Invalidate; end
  else Glide;
end;

function TTimingPicture.Advance(Keep: Single): Boolean;
begin
  Result := False;
  for var I := 0 to 1 do
    if Sliders[I] <> nil then Result := Approach(FShown[I], Sliders[I].Position, Keep, 2) or Result;
end;

function TTimingPicture.SpotAt(X, Y: Integer): Integer;
begin
  Result := -1;
  for var I := 1 to 2 do if FLanes[I].Contains(Point(X, Y)) then Result := I;
end;

procedure TTimingPicture.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if (Button <> mbLeft) or (SpotAt(X, Y) < 1) then Exit;
  FHeld := SpotAt(X, Y) - 1;
  if ssDouble in Shift then begin Sliders[FHeld].Position := 0; FHeld := -1; Exit; end;
  FHeldX := X;
  FHeldFrom := Sliders[FHeld].Position;
end;

procedure TTimingPicture.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  if (FHeld >= 0) and (FScale > 0) then
    Sliders[FHeld].Position := EnsureRange(FHeldFrom + Round((X - FHeldX) / FScale / 10) * 10, Sliders[FHeld].Min, Sliders[FHeld].Max)
  else inherited;
end;

procedure TTimingPicture.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin inherited; FHeld := -1; end;

procedure TTimingPicture.Draw(W, H: Integer);
const
  Beat = 1500; // a moment of the film every so many milliseconds
  Glyphs: array[0..2] of TUiGlyph = (ugFilm, ugAudio, ugCaptions);
begin
  var Side := N(104);
  var Rail := Spot(W, Side, 0, W, H); // where time runs, always to the right
  // Two moments before the line and two after it are in sight.
  FScale := Rail.Width / 6000;
  var Gap := N(8);
  var High_ := (H - 2 * Gap) div 3;
  var Middle: Single := Rail.CenterPoint.X;
  var G := SmoothGraphics(Pen.Handle);
  try
    for var Lane := 0 to 2 do
    begin
      var R := Rect(Rail.Left, Lane * (High_ + Gap), Rail.Right, Lane * (High_ + Gap) + High_);
      FLanes[Lane] := R;
      var Lit := (Lane > 0) and ((FHot = Lane) or (FHeld = Lane - 1));
      FillRound(G, R, 9 * U, MakeGDIColor(Well(IfThen(Lit, 0.075, 0.035))), 0);
      var State := G.Save;
      var Clip := TGPGraphicsPath.Create;
      try
        RoundShape(Clip, R, 9 * U, False);
        G.SetClip(Clip);
        var Shift_: Single := 0;
        if Lane > 0 then Shift_ := FShown[Lane - 1];
        var Off := Abs(Shift_) >= 5;
        var CY: Single := (R.Top + R.Bottom) / 2;
        for var Moment := -6 to 6 do
        begin
          var X: Single := Middle + (Moment * Beat + Shift_) * FScale;
          var Reach: Single := Beat * FScale;
          if (X < R.Left - Reach) or (X > R.Right + Reach) then Continue;
          case Lane of
            0:
              // A frame of the film: someone starts to speak.
              begin
                var Frame := Rect(Round(X - Reach * 0.42), R.Top + N(7), Round(X + Reach * 0.42), R.Bottom - N(7));
                FillRound(G, Frame, 5 * U, MakeGDIColor(MixColor(Well(0.12), DP_COLOR_ACCENT, 0.10)), 0);
                var Ink := TGPSolidBrush.Create(MakeGDIColor(DP_COLOR_TEXT, 105));
                try
                  var D: Single := Frame.Height;
                  G.FillEllipse(Ink, X - D * 0.15, Frame.Top + D * 0.17, D * 0.30, D * 0.32);
                  G.FillPie(Ink, X - D * 0.32, Frame.Top + D * 0.56, D * 0.64, D * 0.88, 180, 180);
                finally Ink.Free; end;
              end;
            1:
              // The voice starts loud and dies away.
              for var Bar := 0 to 12 do
              begin
                var Loud := Exp(-Bar * 0.13) * (0.62 + 0.38 * Abs(Sin(Bar * 1.9 + Moment)));
                var Tall: Single := Max(2 * U, (R.Height - N(16)) * Loud);
                var BX: Single := X + Bar * Reach * 0.062;
                var Tone := MakeGDIColor(DP_COLOR_ACCENT, 90 + Ord(Moment = 0) * 165);
                FillRound(G, Rect(Round(BX), Round(CY - Tall / 2), Round(BX) + N(3), Round(CY + Tall / 2)), 1.5 * U, Tone, 0);
              end;
            2:
              begin
                var Card := Rect(Round(X), Round(CY - 11 * U), Round(X + Reach * 0.76), Round(CY + 11 * U));
                FillRound(G, Card, 6 * U, MakeGDIColor(MixColor(DP_COLOR_ELEVATED, DP_COLOR_ACCENT, 0.16 + 0.24 * Ord(Moment = 0))), 0);
                for var Word := 0 to 2 do
                  FillRound(G, Rect(Card.Left + N(8) + Word * (Card.Width - N(16)) div 3, Card.CenterPoint.Y - N(2),
                    Card.Left + N(8) + Word * (Card.Width - N(16)) div 3 + (Card.Width - N(16)) * (3 + (Word + Moment + 6) mod 2) div 14,
                    Card.CenterPoint.Y + N(2)), 2 * U, MakeGDIColor(DP_COLOR_TEXT, 90 + 100 * Ord(Moment = 0)), 0);
              end;
          end;
        end;
        // How far it stands from the picture.
        if Off then
        begin
          var X: Single := Middle + Shift_ * FScale;
          var Span := TGPSolidBrush.Create(MakeGDIColor(DP_COLOR_ACCENT, 34));
          try G.FillRectangle(Span, Min(X, Middle), R.Top, Abs(X - Middle), R.Height); finally Span.Free; end;
        end;
      finally Clip.Free; G.Restore(State); end;
      var Badge := Spot(W, 0, (R.Top + R.Bottom) div 2 - N(14), N(28), (R.Top + R.Bottom) div 2 + N(14));
      PaintBadge(G, Glyphs[Lane], Badge, U * 0.86);
    end;
    // Now.
    var Line := TGPPen.Create(MakeGDIColor(DP_COLOR_TEXT, 200), 1.6 * U);
    try G.DrawLine(Line, Middle, 0, Middle, H); finally Line.Free; end;
  finally G.Free; end;
  for var Lane := 0 to 2 do
  begin
    var Y := FLanes[Lane].CenterPoint.Y;
    DrawWords(Pen, Translate(LaneNames[Lane]), Spot(W, N(36), Y - N(12), Side - N(4), Y + N(12)), 9, DP_COLOR_TEXT, Near);
  end;
end;

{ TDelayBoard }

const DelaySteps: array[0..4] of Integer = (-500, -50, 0, 50, 500);

constructor TDelayBoard.Create(AOwner: TComponent);
begin
  inherited;
  TabStop := True;
end;

procedure TDelayBoard.Refresh;
begin
  if FHeld then begin FShown := Slider.Position; Invalidate; end else Glide;
end;

function TDelayBoard.Advance(Keep: Single): Boolean;
begin Result := (Slider <> nil) and Approach(FShown, Slider.Position, Keep, 2); end;

function TDelayBoard.PartRect(Part, W, H: Integer): TRect;
begin
  var K := CurrentPPI / 96;
  if Part = 5 then Exit(Rect(Round(9 * K), H - Round(58 * K), W - Round(9 * K), H - Round(38 * K)));
  var Gap := Round(6 * K);
  var Wide := (W - 4 * Gap) div 5;
  Result := Bounds(Part * (Wide + Gap), H - Round(30 * K), Wide, Round(30 * K));
end;

function TDelayBoard.SpotAt(X, Y: Integer): Integer;
begin
  for var I := 0 to 5 do if PartRect(I, Width, Height).Contains(Point(X, Y)) then Exit(I);
  Result := -1;
end;

procedure TDelayBoard.DragTo(X: Integer);
begin
  var R := PartRect(5, Width, Height);
  // It holds on to zero, the value most often wanted.
  var Value := Round((Slider.Min + (X - R.Left) / Max(1, R.Width) * (Slider.Max - Slider.Min)) / 10) * 10;
  if Abs(Value) < 60 then Value := 0;
  Slider.Position := EnsureRange(Value, Slider.Min, Slider.Max);
end;

procedure TDelayBoard.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if Button <> mbLeft then Exit;
  if CanFocus then SetFocus;
  var Part := SpotAt(X, Y);
  case Part of
    2: Slider.Position := 0;
    0, 1, 3, 4: Slider.Position := EnsureRange(Slider.Position + DelaySteps[Part], Slider.Min, Slider.Max);
    5: begin FHeld := True; DragTo(X); end;
  end;
end;

procedure TDelayBoard.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  if FHeld then DragTo(X);
  inherited;
end;

procedure TDelayBoard.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin inherited; FHeld := False; Invalidate; end;

procedure TDelayBoard.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited;
  case Key of
    VK_LEFT, VK_DOWN: Slider.Position := Slider.Position - 10;
    VK_RIGHT, VK_UP: Slider.Position := Slider.Position + 10;
    VK_HOME, VK_DELETE: Slider.Position := 0;
  else Exit; end;
  Key := 0;
end;

function TDelayBoard.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean;
begin
  Result := True;
  Slider.Position := Slider.Position + Sign(WheelDelta) * 10;
end;

procedure TDelayBoard.Draw(W, H: Integer);
begin
  if Slider = nil then Exit;
  var Value := Slider.Position;
  var Line := PartRect(5, W, H);
  var CY: Single := Line.CenterPoint.Y;
  var G := SmoothGraphics(Pen.Handle);
  try
    // From zero in the middle to where it stands.
    FillRound(G, Rect(Line.Left, Round(CY) - N(2), Line.Right, Round(CY) + N(2)), 2 * U, MakeGDIColor(DP_COLOR_TEXT, 42), 0);
    var Zero: Single := Line.Left + Line.Width * (0 - Slider.Min) / (Slider.Max - Slider.Min);
    var X: Single := Line.Left + Line.Width * (FShown - Slider.Min) / (Slider.Max - Slider.Min);
    if Abs(X - Zero) > 2 then
      FillRound(G, Rect(Round(Min(X, Zero)), Round(CY) - N(2), Round(Max(X, Zero)), Round(CY) + N(2)), 2 * U, MakeGDIColor(DP_COLOR_ACCENT), 0);
    FillRound(G, Rect(Round(Zero) - N(1), Round(CY) - N(8), Round(Zero) + N(1), Round(CY) + N(8)), U, MakeGDIColor(DP_COLOR_TEXT, 90), 0);
    var Brush := TGPSolidBrush.Create(MakeGDIColor(DP_COLOR_ACCENT, 60));
    try
      if FHeld or (FHot = 5) then G.FillEllipse(Brush, X - 12 * U, CY - 12 * U, 24 * U, 24 * U);
      Brush.SetColor(MakeGDIColor(DP_COLOR_ACCENT));
      G.FillEllipse(Brush, X - 7.5 * U, CY - 7.5 * U, 15 * U, 15 * U);
      Brush.SetColor(MakeColor(255, 255, 255, 255));
      G.FillEllipse(Brush, X - 4.8 * U, CY - 4.8 * U, 9.6 * U, 9.6 * U);
    finally Brush.Free; end;
    for var I := 0 to 4 do
    begin
      var R := PartRect(I, W, H);
      var Rim: TGPColor := 0;
      if ShowsFocus(Self) and (I = 2) then Rim := MakeGDIColor(DP_COLOR_MUTED);
      FillRound(G, R, 8 * U, MakeGDIColor(Well(IfThen(FHot = I, 0.13, 0.06))), Rim);
      if I = 2 then
      begin
        var Ink := DP_COLOR_MUTED;
        if Value <> 0 then Ink := DP_COLOR_ACCENT;
        DrawUiGlyph(G, ugReset, R.CenterPoint.X, R.CenterPoint.Y, 16 * U, MakeGDIColor(Ink));
      end;
    end;
  finally G.Free; end;
  for var I := 0 to 4 do
    if I <> 2 then
    begin
      var Mark := '+';
      if DelaySteps[I] < 0 then Mark := #$2212;
      DrawWords(Pen, Mark + IntToStr(Abs(DelaySteps[I])), PartRect(I, W, H), 9, DP_COLOR_TEXT, DT_CENTER, False, True);
    end;
  // The value and what it means, in the room above the slider.
  var Middle := (Line.Top - N(4)) div 2;
  var Said := Translate('In time with the picture');
  var Colour: TColor := DP_COLOR_MUTED;
  if Value <> 0 then
  begin
    Colour := DP_COLOR_ACCENT;
    if Value > 0 then Said := Format(Later, [ShortTime(Value)]) else Said := Format(Sooner, [ShortTime(-Value)]);
  end;
  var Number := IntToStr(Abs(Value));
  if Value > 0 then Number := '+' + Number else if Value < 0 then Number := #$2212 + Number;
  Pen.Font.Name := PlayerUIFont; Pen.Font.Size := 20; Pen.Font.Style := [fsBold];
  var Wide := Pen.TextWidth(Number) + N(6);
  var Unit_ := Format(Translate('%d ms'), [0]).Replace('0', '').Trim;
  Pen.Font.Size := 10; Pen.Font.Style := [];
  var Whole := Wide + Pen.TextWidth(Unit_);
  var Left := (W - Whole) div 2;
  if PlayerIsArabic then
  begin
    DrawWords(Pen, Number, Rect(Left + Whole - Wide, Middle - N(29), Left + Whole + N(4), Middle + N(6)), 20, DP_COLOR_TEXT, DT_RIGHT, True, True);
    DrawWords(Pen, Unit_, Rect(0, Middle - N(20), Left + Whole - Wide, Middle + N(6)), 10, DP_COLOR_MUTED, DT_RIGHT);
  end
  else
  begin
    DrawWords(Pen, Number, Rect(Left, Middle - N(29), Left + Wide, Middle + N(6)), 20, DP_COLOR_TEXT, DT_LEFT, True, True);
    DrawWords(Pen, Unit_, Rect(Left + Wide, Middle - N(20), W, Middle + N(6)), 10, DP_COLOR_MUTED, DT_LEFT);
  end;
  DrawWords(Pen, Said, Rect(0, Middle + N(5), W, Middle + N(25)), 9, Colour, DT_CENTER);
end;

{ TKeyStrip }

procedure TKeyStrip.Draw(W, H: Integer);
begin
  if Names = nil then Exit;
  var Gap := N(10);
  var Wide := (W - Gap * High(Names)) div Length(Names);
  for var I := 0 to High(Names) do
  begin
    var R := Spot(W, I * (Wide + Gap), 0, I * (Wide + Gap) + Wide, H);
    var G := SmoothGraphics(Pen.Handle);
    try FillRound(G, R, 9 * U, MakeGDIColor(Well), 0); finally G.Free; end;
    var Far := I * (Wide + Gap) + Wide - N(9);
    var Room := DrawKeyCaps(Pen, Keys[I].Split([' ']), Far, H div 2, W, CurrentPPI, PlayerIsArabic);
    DrawWords(Pen, Names[I], Spot(W, I * (Wide + Gap) + N(10), 0, Far - Room - N(6), H), 9, DP_COLOR_TEXT, Near);
  end;
end;

end.
