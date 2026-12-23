unit AudioStage;
{ Full-area audio screens drawn over the classic audio card (which stays the
  default). Shapes, counts and colours follow the approved previews, which used
  a 640x300 canvas; here they follow the real spectrum. One back buffer, one
  timer of at most 30 fps that does nothing while the window is hidden or
  minimised, and no repaint once the picture has settled after a pause. }

interface

uses Winapi.Windows, Winapi.Messages, System.SysUtils, System.Classes, System.Types,
  System.Math, Vcl.Controls, Vcl.Graphics, Vcl.ExtCtrls, Vcl.Forms, AudioSpectrum,
  Winapi.GDIPAPI, Winapi.GDIPOBJ;

type
  TAudioScreen = (asClassic, asLargeCover, asMirrorBars, asParticles, asRipples,
    asConstellation, asDoubleHelix, asDotCube);

const
  // Menu captions, in TAudioScreen order.
  AudioScreenNames: array[TAudioScreen] of string = ('Classic', 'Large Cover',
    'Mirror Bars', 'Light Particles', 'Ripples', 'Constellation', 'Double Helix',
    'Dot Cube');

type
  TAudioStage = class(TCustomControl)
  private
    FScreen: TAudioScreen;
    FTitle, FArtist, FSubtitle, FCoverFile, FFontName: string;
    FCover: TGraphic;
    FBuffer, FArt, FBlobs: Vcl.Graphics.TBitmap;
    FBlobColours: array[0..2] of TColor;
    FPaletteStale: Boolean;
    FTimer: TTimer;
    FSpectrum: TAudioSpectrum;
    FShown: array[0..SpectrumBands - 1] of Single;
    FBeats: array[0..63] of Single; // recent beat envelope, newest at FBeatHead
    FBeatHead, FPhase: Integer;
    FTime: Double; // FTime only advances while sound plays
    FPaintMs: Double; // smoothed cost of one frame
    FLastTick: UInt64;
    FLevel: TFunc<Single>;
    FLyric: TFunc<string>;
    FLyricShown: string;
    FRightToLeft: Boolean;
    // Projection of the preview canvas onto the control, set for each frame.
    FScale, FLeft, FTop, FYawCos, FYawSin, FPitchCos, FPitchSin: Double;
    procedure Tick(Sender: TObject);
    function Band(Index, Count: Integer): Single;
    function Beat(SecondsAgo: Double = 0): Double;
    procedure FitCanvas(W, H: Integer);
    procedure Turn(Yaw, Pitch: Double);
    function Project(X, Y, Z: Double; out Sx, Sy, Size: Single): Single;
    procedure PaintLargeCover(Canvas: TCanvas; W, H: Integer);
    procedure PaintBlobs(Canvas: TCanvas; W, H: Integer);
    procedure PaintShapes(G: TGPGraphics; W, H: Integer);
    procedure PaintText(Canvas: TCanvas; const Area: TRect; Size: Integer;
      Centred: Boolean; const Second: string);
    procedure PickColours;
    procedure BuildArt(Side: Integer);
    procedure WMEraseBkgnd(var Message: TWMEraseBkgnd); message WM_ERASEBKGND;
  protected
    procedure Paint; override;
    procedure Resize; override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure Activate(AScreen: TAudioScreen);
    procedure Deactivate;
    procedure SetTrack(const Title, Artist, Album, CoverFile, FontName: string;
      RightToLeft: Boolean);
    // This process's own peak level: loopback also hears other programs.
    property Level: TFunc<Single> read FLevel write FLevel;
    // The synced lyric line, shown in place of the artist while there is one.
    property Lyric: TFunc<string> read FLyric write FLyric;
    property OnClick;
    property OnDblClick;
    property OnMouseDown;
    property OnMouseMove;
    property OnMouseUp;
  end;

implementation

const
  GoldenAngle = 2.39996;

// Hue in degrees, saturation 80%, as the previews wrote their colours.
function Hsl(Hue, Light: Double; Alpha: Double = 1): Cardinal;
  function Part(N: Double): Byte;
  begin
    var L := Light / 100;
    var K := FMod(N + Hue / 30 + 1200, 12);
    var V := L - 0.8 * Min(L, 1 - L) * Max(-1.0, Min(Min(K - 3, 9 - K), 1.0));
    Result := Round(EnsureRange(V, 0, 1) * 255);
  end;
begin
  Result := MakeColor(Round(EnsureRange(Alpha, 0, 1) * 255), Part(0), Part(8), Part(4));
end;

// A fixed pseudo-random value in 0..1 per index.
function Scatter(Index: Integer): Double;
begin
  Result := Frac(Sin(Index * 91.7) * 4375.5);
  if Result < 0 then Result := Result + 1;
end;

constructor TAudioStage.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := ControlStyle + [csOpaque];
  FBuffer := Vcl.Graphics.TBitmap.Create;
  FArt := Vcl.Graphics.TBitmap.Create;
  FBlobs := Vcl.Graphics.TBitmap.Create;
  FPaletteStale := True;
  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.Interval := 33;
  FTimer.OnTimer := Tick;
end;

destructor TAudioStage.Destroy;
begin
  FSpectrum.Free;
  FCover.Free;
  FBlobs.Free;
  FArt.Free;
  FBuffer.Free;
  inherited;
end;

procedure TAudioStage.Activate(AScreen: TAudioScreen);
begin
  FScreen := AScreen;
  Visible := True;
  BringToFront;
  FTimer.Enabled := True;
  Invalidate;
end;

procedure TAudioStage.Deactivate;
begin
  FTimer.Enabled := False;
  Visible := False; // the capture worker idles by itself when nobody reads
end;

procedure TAudioStage.SetTrack(const Title, Artist, Album, CoverFile, FontName: string;
  RightToLeft: Boolean);
begin
  var Subtitle := Artist;
  if (Album <> '') and (Artist <> '') then Subtitle := Artist + ' ' + #$00B7 + ' ' + Album
  else if Album <> '' then Subtitle := Album;
  if (Title = FTitle) and (Artist = FArtist) and (Subtitle = FSubtitle) and
    (CoverFile = FCoverFile) and (RightToLeft = FRightToLeft) and (FontName = FFontName) then Exit;
  FTitle := Title; FArtist := Artist; FSubtitle := Subtitle;
  FFontName := FontName; FRightToLeft := RightToLeft;
  if CoverFile <> FCoverFile then
  begin
    FCoverFile := CoverFile;
    FreeAndNil(FCover);
    if (CoverFile <> '') and FileExists(CoverFile) then
    try
      var Image := TWICImage.Create;
      try Image.LoadFromFile(CoverFile); FCover := Image;
      except Image.Free; end;
    except
      FCover := nil;
    end;
    FPaletteStale := True;
    FArt.SetSize(0, 0);
  end;
  Invalidate;
end;

procedure TAudioStage.Tick(Sender: TObject);
var Values: TSpectrumBandValues;
begin
  var Form := GetParentForm(Self);
  if not Showing or (Form = nil) or IsIconic(Form.Handle) or IsIconic(Application.Handle) then Exit;
  // Motion follows the clock, so a slower frame rate does not slow it down.
  var Now_ := GetTickCount64;
  var Elapsed := EnsureRange((Now_ - FLastTick) / 1000, 0.0, 0.2);
  FLastTick := Now_;
  // Heavy pictures on big windows drop towards 15 frames a second rather than
  // take the processor away from playback.
  FTimer.Interval := EnsureRange(Round(FPaintMs * 5), 33, 150);
  var Line := '';
  if Assigned(FLyric) then Line := FLyric();
  if Line <> FLyricShown then begin FLyricShown := Line; Invalidate; end;
  var Peak: Single := 0;
  if Assigned(FLevel) then Peak := FLevel();
  var Playing := Peak >= 0.002;
  if FScreen = asLargeCover then
  begin
    // A slow drift needs only half the frame rate.
    FTimer.Interval := 66;
    if Playing then
    begin
      FTime := FTime + Elapsed;
      Invalidate;
    end;
    Exit;
  end;
  if FSpectrum = nil then FSpectrum := TAudioSpectrum.Create;
  FSpectrum.Sample(Values);
  if not Playing then FillChar(Values, SizeOf(Values), 0)
  else
  begin
    FTime := FTime + Elapsed;
    var Heard: Single := 0;
    for var I := 0 to SpectrumBands - 1 do Heard := Max(Heard, Values[I]);
    // Sound is playing but the default output is silent (another device,
    // passthrough, or no capture): move with the level so nothing looks dead.
    if Heard = 0 then
    begin
      Inc(FPhase);
      for var I := 0 to SpectrumBands - 1 do
        Values[I] := Min(1.0, Sqrt(Peak) * (0.45 + 0.3 * Abs(Sin(I * 0.37 + FPhase * 0.21))));
    end;
  end;
  var Changed := Playing;
  for var I := 0 to SpectrumBands - 1 do
  begin
    // Rise at once, fall softly.
    var Next := Max(Values[I], FShown[I] * 0.82);
    if Next < 0.004 then Next := 0;
    if Abs(Next - FShown[I]) > 0.003 then Changed := True;
    FShown[I] := Next;
  end;
  // Beat from the low bands: an envelope, and a burst on a sudden rise.
  var Bass: Double := 0;
  for var I := 0 to 13 do Bass := Bass + FShown[I];
  Bass := Bass / 14;
  FBeatHead := (FBeatHead + 1) and High(FBeats);
  FBeats[FBeatHead] := Min(1.0, Bass * 1.6);
  if Changed then Invalidate;
end;

function TAudioStage.Band(Index, Count: Integer): Single;
begin
  var At: Double := Index / Max(1, Count - 1) * (SpectrumBands - 1);
  var Lo := EnsureRange(Trunc(At), 0, SpectrumBands - 1);
  var Hi := Min(SpectrumBands - 1, Lo + 1);
  Result := FShown[Lo] + (FShown[Hi] - FShown[Lo]) * (At - Lo);
end;

// 0.5 in silence up to 1 on a strong beat, as in the previews.
function TAudioStage.Beat(SecondsAgo: Double): Double;
begin
  var Back := EnsureRange(Round(SecondsAgo * 30), 0, High(FBeats));
  Result := 0.5 + 0.5 * FBeats[(FBeatHead - Back) and High(FBeats)];
end;

procedure TAudioStage.FitCanvas(W, H: Integer);
begin
  FScale := Min(W / 640, H / 300);
  FLeft := (W - 640 * FScale) / 2;
  FTop := (H - 300 * FScale) / 2;
end;

procedure TAudioStage.Turn(Yaw, Pitch: Double);
begin
  FYawCos := Cos(Yaw); FYawSin := Sin(Yaw);
  FPitchCos := Cos(Pitch); FPitchSin := Sin(Pitch);
end;

// Turned point in perspective around canvas (320,150); returns its depth.
function TAudioStage.Project(X, Y, Z: Double; out Sx, Sy, Size: Single): Single;
begin
  var Rx := X * FYawCos - Z * FYawSin;
  var Rz := X * FYawSin + Z * FYawCos;
  var Ry := Y * FPitchCos - Rz * FPitchSin;
  Rz := Y * FPitchSin + Rz * FPitchCos;
  var S := 420 / Max(60.0, 420 + Rz);
  Sx := FLeft + (320 + Rx * S) * FScale;
  Sy := FTop + (150 + Ry * S) * FScale;
  Size := S * FScale;
  Result := Rz;
end;

procedure TAudioStage.Resize;
begin
  inherited;
  Invalidate;
end;

procedure TAudioStage.WMEraseBkgnd(var Message: TWMEraseBkgnd);
begin
  Message.Result := 1;
end;

procedure TAudioStage.Paint;
  function S(Value: Integer): Integer;
  begin Result := MulDiv(Value, CurrentPPI, 96); end;
begin
  var W := ClientWidth; var H := ClientHeight;
  if (W <= 0) or (H <= 0) then Exit;
  if (FBuffer.Width <> W) or (FBuffer.Height <> H) then FBuffer.SetSize(W, H);
  var Frequency, Before, After: Int64;
  QueryPerformanceFrequency(Frequency);
  QueryPerformanceCounter(Before);
  if FScreen = asLargeCover then PaintLargeCover(FBuffer.Canvas, W, H)
  else
  begin
    FBuffer.Canvas.Brush.Color := RGB(7, 8, 13);
    FBuffer.Canvas.FillRect(Rect(0, 0, W, H));
    var G := TGPGraphics.Create(FBuffer.Canvas.Handle);
    try
      G.SetSmoothingMode(SmoothingModeAntiAlias);
      PaintShapes(G, W, H);
    finally G.Free; end;
    var Second := FArtist;
    if FLyricShown <> '' then Second := FLyricShown;
    var Size := EnsureRange(H div S(46), 13, 22);
    if H < S(300) then Size := 10;
    PaintText(FBuffer.Canvas, Rect(S(14), S(8), W - S(14), S(130)), Size, False, Second);
  end;
  BitBlt(Canvas.Handle, 0, 0, W, H, FBuffer.Canvas.Handle, 0, 0, SRCCOPY);
  QueryPerformanceCounter(After);
  FPaintMs := FPaintMs * 0.8 + (After - Before) * 1000 / Frequency * 0.2;
end;

procedure TAudioStage.PaintShapes(G: TGPGraphics; W, H: Integer);
var
  Brush: TGPSolidBrush;
  Pen: TGPPen;
  Sx, Sy, Size: Single;

  procedure Dot(X, Y, Radius: Single; Colour: Cardinal);
  begin
    Radius := Max(0.7, Radius);
    Brush.SetColor(Colour);
    G.FillEllipse(Brush, X - Radius, Y - Radius, Radius * 2, Radius * 2);
  end;

  procedure Line(X1, Y1, X2, Y2: Single; Colour: Cardinal);
  begin
    Pen.SetColor(Colour);
    G.DrawLine(Pen, X1, Y1, X2, Y2);
  end;

  function Fade(Depth, Range: Double): Double;
  begin
    Result := Max(0.1, 0.65 - Depth / Range);
  end;

  procedure Mirror;
  begin
    // Spread over the full width: 80 bars, fewer in a narrow window.
    var Count := EnsureRange(Round(W / Max(1.0, 8 * Min(W / 640, H / 300))), 40, 80);
    var Step := W / Count;
    var Base := H * 200 / 300;
    var Tall := H * 165 / 300;
    G.SetSmoothingMode(SmoothingModeNone);
    for var I := 0 to Count - 1 do
    begin
      var Hue := 185 + I * 80 / Count;
      var BarH: Single := Max(Step * 0.5, Band(I, Count) * Tall);
      var X: Single := I * Step + Step * 0.25;
      Brush.SetColor(Hsl(Hue, 62));
      G.FillRectangle(Brush, X, Base - BarH, Step * 0.5, BarH);
      Brush.SetColor(Hsl(Hue, 62, 0.18));
      G.FillRectangle(Brush, X, Base + 4 * H / 300, Step * 0.5, BarH * 0.45);
    end;
  end;

  procedure Particles;
  begin
    var Kx := W / 640; var Ky := H / 300;
    var K := Min(Kx, Ky);
    for var I := 0 to 299 do
    begin
      var BandAt := I mod 52;
      // A floor keeps the dust rising through quiet bands, as approved.
      var A := 0.2 + 0.8 * Band(BandAt, 52);
      var P := Frac(I * 0.137 + FTime * 0.18 * (1 + I mod 3));
      Dot((BandAt * 12.5 + 7 + Sin(I + FTime) * 4) * Kx, (285 - P * A * 270) * Ky,
        (1 + (1 - P) * A * 4) * K, Hsl(190 + BandAt * 2.5, 62, (1 - P) * 0.95));
    end;
  end;

  procedure Ripples;
  begin
    var Kx := W / 640; var Ky := H / 300;
    var K := Min(Kx, Ky);
    Pen.SetWidth(Max(1.5, 2.2 * K));
    for var I := 0 to 7 do
    begin
      var P := Frac(FTime * 0.45 + Scatter(I));
      var X := (70 + Scatter(I + 11) * 500) * Kx;
      var Y := (70 + Scatter(I + 5) * 170) * Ky;
      var Strength := 0.45 + 0.55 * Min(1.0, Band(I, 8) * 1.8);
      for var Ring := 0 to 2 do
      begin
        var Q := P - Ring * 0.13;
        if Q < 0 then Continue;
        Pen.SetColor(Hsl(195 + I * 9, 62, (1 - P) * 0.9 * Strength));
        var Rx: Single := Q * 120 * K; var Ry: Single := Q * 46 * K;
        G.DrawEllipse(Pen, X - Rx, Y - Ry, Rx * 2, Ry * 2);
      end;
    end;
  end;

  procedure Constellation;
  var
    X, Y, E: array[0..51] of Double;
  begin
    var Kx := W / 640; var Ky := H / 300;
    var K := Min(Kx, Ky);
    for var I := 0 to 51 do
    begin
      var At := Scatter(I) * 640 + FTime * 14 * (Scatter(I + 2) - 0.5);
      X[I] := At - 640 * Floor(At / 640);
      Y[I] := 20 + Scatter(I + 9) * 260 + Sin(FTime + I) * 9;
      E[I] := Max(0.05, Band(I, 52));
    end;
    Pen.SetWidth(Max(1.0, K));
    for var I := 0 to 50 do
      for var J := I + 1 to 51 do
      begin
        var D := Sqrt(Sqr(X[I] - X[J]) + Sqr(Y[I] - Y[J]));
        if D < 110 then
          Line(X[I] * Kx, Y[I] * Ky, X[J] * Kx, Y[J] * Ky, Hsl(200, 62, (1 - D / 110) * E[I]));
      end;
    for var I := 0 to 51 do
      Dot(X[I] * Kx, Y[I] * Ky, (1 + E[I] * 3) * K, MakeColor(235, 255, 255, 255));
  end;

  procedure DoubleHelix;
  begin
    Turn(0.25, 0.1);
    Pen.SetWidth(Max(1.0, FScale));
    for var I := 0 to 69 do
    begin
      var X := (I - 35) * 7.6;
      var A := I * 0.19 + FTime * 1.4;
      var R := 55 + 25 * Beat(I * 0.02);
      var X2, Y2, Size2: Single;
      var D1 := Project(X, Cos(A) * R, Sin(A) * R, Sx, Sy, Size);
      var D2 := Project(X, -Cos(A) * R, -Sin(A) * R, X2, Y2, Size2);
      if not Odd(I) then Line(Sx, Sy, X2, Y2, Hsl(210 + 2 * I, 60, 0.22));
      Dot(Sx, Sy, 2.6 * Size, Hsl(190 + I, 66, Fade(D1, 200)));
      Dot(X2, Y2, 2.6 * Size2, Hsl(300 + I * 0.6, 66, Fade(D2, 200)));
    end;
  end;

  procedure DotCube;
  begin
    Turn(FTime * 0.35, 0.55);
    for var Ix := -4 to 4 do
      for var Iy := -4 to 4 do
        for var Iz := -4 to 4 do
        begin
          var D := Sqrt(Ix * Ix + Iy * Iy + Iz * Iz);
          var Spacing := 19 * (1 + 0.28 * Beat(D * 0.09));
          var Depth := Project(Ix * Spacing, Iy * Spacing, Iz * Spacing, Sx, Sy, Size);
          Dot(Sx, Sy, 1.6 * Size, Hsl(40 + D * 24, 66, Fade(Depth, 240)));
        end;
  end;

begin
  FitCanvas(W, H);
  Brush := TGPSolidBrush.Create(MakeColor(255, 255, 255, 255));
  Pen := TGPPen.Create(MakeColor(255, 255, 255, 255), 1);
  try
    case FScreen of
      asMirrorBars: Mirror;
      asParticles: Particles;
      asRipples: Ripples;
      asConstellation: Constellation;
      asDoubleHelix: DoubleHelix;
      asDotCube: DotCube;
    end;
  finally Pen.Free; Brush.Free; end;
end;

// Three lively, clearly different colours of the cover for the drifting blobs.
procedure TAudioStage.PickColours;
const Grid = 8;
var
  Colours: array[0..Grid * Grid - 1] of TColor;
  Weight: array[0..Grid * Grid - 1] of Integer;

  function Distance(A, B: TColor): Integer;
  begin
    Result := Abs(GetRValue(A) - GetRValue(B)) + Abs(GetGValue(A) - GetGValue(B)) +
      Abs(GetBValue(A) - GetBValue(B));
  end;

begin
  FPaletteStale := False;
  FBlobColours[0] := RGB(226, 120, 92);
  FBlobColours[1] := RGB(109, 63, 126);
  FBlobColours[2] := RGB(70, 150, 200);
  if FCover = nil then Exit;
  var Tiny := Vcl.Graphics.TBitmap.Create;
  var Full := Vcl.Graphics.TBitmap.Create;
  try
    Tiny.PixelFormat := pf24bit;
    Tiny.SetSize(Grid, Grid);
    Full.Assign(FCover);
    Full.PixelFormat := pf24bit;
    SetStretchBltMode(Tiny.Canvas.Handle, HALFTONE);
    SetBrushOrgEx(Tiny.Canvas.Handle, 0, 0, nil);
    StretchBlt(Tiny.Canvas.Handle, 0, 0, Grid, Grid, Full.Canvas.Handle, 0, 0,
      Full.Width, Full.Height, SRCCOPY);
    for var I := 0 to High(Colours) do
    begin
      var C := Tiny.Canvas.Pixels[I mod Grid, I div Grid];
      Colours[I] := C;
      var Hi := Max(GetRValue(C), Max(GetGValue(C), GetBValue(C)));
      var Lo := Min(GetRValue(C), Min(GetGValue(C), GetBValue(C)));
      Weight[I] := (Hi - Lo) * 2 + Hi;
    end;
  finally Full.Free; Tiny.Free; end;
  for var Pick := 0 to 2 do
  begin
    var Best := -1;
    for var I := 0 to High(Colours) do
    begin
      var Fresh := True;
      for var P := 0 to Pick - 1 do
        if Distance(Colours[I], FBlobColours[P]) < 90 then Fresh := False;
      if Fresh and ((Best < 0) or (Weight[I] > Weight[Best])) then Best := I;
    end;
    // A single-colour cover: keep shades of the first one.
    if Best >= 0 then FBlobColours[Pick] := Colours[Best]
    else FBlobColours[Pick] := RGB(GetRValue(FBlobColours[0]) * (3 - Pick) div 3,
      GetGValue(FBlobColours[0]) * (3 - Pick) div 3, GetBValue(FBlobColours[0]) * (3 - Pick) div 3);
  end;
end;

// The blobs are soft, so they are computed on a small bitmap and stretched.
procedure TAudioStage.PaintBlobs(Canvas: TCanvas; W, H: Integer);
const
  SmallW = 128;
  SmallH = 72;
  Start: array[0..2, 0..1] of Integer = ((180, 90), (450, 200), (380, 60));
var
  Cx, Cy, Cr, Cg, Cb: array[0..2] of Single;
begin
  if FPaletteStale then PickColours;
  if FBlobs.Width <> SmallW then
  begin
    FBlobs.PixelFormat := pf32bit;
    FBlobs.SetSize(SmallW, SmallH);
  end;
  for var I := 0 to 2 do
  begin
    Cx[I] := Start[I, 0] + Sin(FTime * 0.4 + I) * 40;
    Cy[I] := Start[I, 1];
    var C := FBlobColours[I];
    // Pale covers are toned down so the white names stay readable.
    var Luma := (GetRValue(C) * 3 + GetGValue(C) * 6 + GetBValue(C)) / 10;
    var Dim: Single := Min(1.0, 140 / Max(1.0, Luma));
    Cr[I] := GetRValue(C) * Dim; Cg[I] := GetGValue(C) * Dim; Cb[I] := GetBValue(C) * Dim;
  end;
  for var Y := 0 to SmallH - 1 do
  begin
    var Row := PByte(FBlobs.ScanLine[Y]);
    var Py: Single := Y / (SmallH - 1) * 300;
    for var X := 0 to SmallW - 1 do
    begin
      var Px: Single := X / (SmallW - 1) * 640;
      var R: Single := 7; var G: Single := 8; var B: Single := 13;
      for var I := 0 to 2 do
      begin
        var A: Single := 0.75 * (1 - Sqrt(Sqr(Px - Cx[I]) + Sqr(Py - Cy[I])) / 260);
        if A > 0 then
        begin
          R := R + (Cr[I] - R) * A;
          G := G + (Cg[I] - G) * A;
          B := B + (Cb[I] - B) * A;
        end;
      end;
      Row^ := Round(B); Inc(Row);
      Row^ := Round(G); Inc(Row);
      Row^ := Round(R); Inc(Row);
      Row^ := 255; Inc(Row);
    end;
  end;
  SetStretchBltMode(Canvas.Handle, COLORONCOLOR);
  var Target := TGPGraphics.Create(Canvas.Handle);
  var Image := TGPBitmap.Create(FBlobs.Handle, 0);
  var Attr := TGPImageAttributes.Create;
  try
    Target.SetInterpolationMode(InterpolationModeBilinear);
    Target.SetPixelOffsetMode(PixelOffsetModeHalf);
    Attr.SetWrapMode(WrapModeTileFlipXY);
    Target.DrawImage(Image, MakeRect(0, 0, W, H), 0, 0, SmallW, SmallH, UnitPixel, Attr);
  finally Attr.Free; Image.Free; Target.Free; end;
end;

// The rounded cover is prepared once per size, not on every frame.
procedure TAudioStage.BuildArt(Side: Integer);
begin
  FArt.PixelFormat := pf24bit;
  FArt.SetSize(Side, Side);
  // Fill the square, keeping proportions.
  var Scale := Max(Side / Max(1, FCover.Width), Side / Max(1, FCover.Height));
  var CW := Round(FCover.Width * Scale); var CH := Round(FCover.Height * Scale);
  SetStretchBltMode(FArt.Canvas.Handle, HALFTONE);
  SetBrushOrgEx(FArt.Canvas.Handle, 0, 0, nil);
  FArt.Canvas.StretchDraw(Rect(-(CW - Side) div 2, -(CH - Side) div 2,
    -(CW - Side) div 2 + CW, -(CH - Side) div 2 + CH), FCover);
end;

procedure TAudioStage.PaintText(Canvas: TCanvas; const Area: TRect; Size: Integer;
  Centred: Boolean; const Second: string);
var Line: TRect;
begin
  var Flags: Cardinal := DT_SINGLELINE or DT_VCENTER or DT_END_ELLIPSIS or DT_NOPREFIX;
  if Centred then Flags := Flags or DT_CENTER
  else if FRightToLeft then Flags := Flags or DT_RIGHT;
  if FRightToLeft then Flags := Flags or DT_RTLREADING;
  Canvas.Brush.Style := bsClear;
  Canvas.Font.Name := FFontName;
  Canvas.Font.Size := Size;
  Canvas.Font.Style := [fsBold];
  Canvas.Font.Color := clWhite;
  var Height := Canvas.TextHeight('Ag');
  Line := Rect(Area.Left, Area.Top, Area.Right, Area.Top + Height + 4);
  DrawText(Canvas.Handle, PChar(FTitle), -1, Line, Flags);
  Canvas.Font.Size := Max(8, Size - 3);
  Canvas.Font.Style := [];
  Canvas.Font.Color := RGB(196, 200, 214);
  Line := Rect(Area.Left, Line.Bottom, Area.Right, Line.Bottom + Canvas.TextHeight('Ag') + 4);
  DrawText(Canvas.Handle, PChar(Second), -1, Line, Flags);
  Canvas.Brush.Style := bsSolid;
end;

procedure TAudioStage.PaintLargeCover(Canvas: TCanvas; W, H: Integer);
  function S(Value: Integer): Integer;
  begin Result := MulDiv(Value, CurrentPPI, 96); end;
begin
  PaintBlobs(Canvas, W, H);
  var Side := Max(S(48), Min(Round((H - S(92) - H div 20) * 0.92), Round(W * 0.7)));
  var Top := Max(S(8), (H - Side - S(74) - H div 20) div 2);
  var Art := Rect((W - Side) div 2, Top, (W - Side) div 2 + Side, Top + Side);
  var R: Single := Max(6.0, Side * 16 / 170);
  if FCover <> nil then
  begin
    if FArt.Width <> Side then BuildArt(Side);
    var State := SaveDC(Canvas.Handle);
    try
      var Clip := CreateRoundRectRgn(Art.Left, Art.Top, Art.Right + 1, Art.Bottom + 1,
        Round(R * 2), Round(R * 2));
      SelectClipRgn(Canvas.Handle, Clip);
      DeleteObject(Clip);
      BitBlt(Canvas.Handle, Art.Left, Art.Top, Side, Side, FArt.Canvas.Handle, 0, 0, SRCCOPY);
    finally RestoreDC(Canvas.Handle, State); end;
  end
  else
  begin
    var G := TGPGraphics.Create(Canvas.Handle);
    var Path := TGPGraphicsPath.Create;
    var Fill := TGPSolidBrush.Create(MakeColor(46, 255, 255, 255));
    var Note := TGPSolidBrush.Create(MakeColor(210, 255, 255, 255));
    var Pen := TGPPen.Create(MakeColor(210, 255, 255, 255), Side * 0.032);
    try
      G.SetSmoothingMode(SmoothingModeAntiAlias);
      Path.AddArc(Art.Left, Art.Top, R * 2, R * 2, 180, 90);
      Path.AddArc(Art.Right - R * 2, Art.Top, R * 2, R * 2, 270, 90);
      Path.AddArc(Art.Right - R * 2, Art.Bottom - R * 2, R * 2, R * 2, 0, 90);
      Path.AddArc(Art.Left, Art.Bottom - R * 2, R * 2, R * 2, 90, 90);
      Path.CloseFigure;
      G.FillPath(Fill, Path);
      var K: Single := Side / 170; var X: Single := Art.Left; var Y: Single := Art.Top;
      G.FillEllipse(Note, X + 56 * K, Y + 103 * K, 26 * K, 20 * K);
      G.FillEllipse(Note, X + 96 * K, Y + 93 * K, 26 * K, 20 * K);
      G.DrawLine(Pen, X + 79 * K, Y + 112 * K, X + 79 * K, Y + 60 * K);
      G.DrawLine(Pen, X + 119 * K, Y + 102 * K, X + 119 * K, Y + 50 * K);
      Pen.SetWidth(Side * 0.05);
      G.DrawLine(Pen, X + 79 * K, Y + 60 * K, X + 119 * K, Y + 50 * K);
    finally Pen.Free; Note.Free; Fill.Free; Path.Free; G.Free; end;
  end;
  var Second := FSubtitle;
  if FLyricShown <> '' then Second := FLyricShown;
  PaintText(Canvas, Rect(S(16), Art.Bottom + S(12), W - S(16), H),
    EnsureRange(H div S(36), 15, 24), True, Second);
end;

end.
