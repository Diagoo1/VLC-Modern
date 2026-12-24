unit PicturePreview;

// What the choices of the Video processing page do, on a small landscape:
// as it comes, and as it will look. Drawn here, no picture file is needed.

interface

uses System.Classes, System.Types, Winapi.Windows, Vcl.Controls, Vcl.Graphics;

type
  TPicturePreview = class(TGraphicControl)
  private
    FNoise, FGrain: TArray<Single>;
    FSmooth: TArray<Single>; // three values a pixel
    FBefore, FAfter: TBitmap;
    FWide, FHigh: Integer;
    FStamp: string;
    procedure Scene;
    procedure Develop(Bitmap: TBitmap; ASharpen, ADenoise, ADeband, AGrain: Integer);
    procedure Turn(Bitmap: TBitmap);
  protected
    procedure Paint; override;
  public
    Sharpen, Denoise, Deband, Grain, Transform: Integer;
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

implementation

uses System.SysUtils, System.Math, Winapi.GDIPAPI, Winapi.GDIPOBJ, CurvedControls, PremiumParts, PlayerLanguage;

constructor TPicturePreview.Create(AOwner: TComponent);
begin
  inherited;
  FBefore := TBitmap.Create;
  FAfter := TBitmap.Create;
  FBefore.PixelFormat := pf32bit;
  FAfter.PixelFormat := pf32bit;
end;

destructor TPicturePreview.Destroy;
begin
  FBefore.Free;
  FAfter.Free;
  inherited;
end;

// An evening over hills: a wide soft sky for the banding, ridges with trees
// for the detail.
procedure TPicturePreview.Scene;

  procedure Mix(var R, G, B: Single; R2, G2, B2, Part: Single);
  begin
    R := R + (R2 - R) * Part; G := G + (G2 - G) * Part; B := B + (B2 - B) * Part;
  end;

begin
  SetLength(FSmooth, FWide * FHigh * 3);
  SetLength(FNoise, FWide * FHigh);
  SetLength(FGrain, FWide * FHigh);
  var Seed: Cardinal := 77;
  var Dice := function: Single
    begin
      Seed := Cardinal(UInt64(Seed) * 1103515245 + 12345);
      Result := ((Seed shr 16) and $7FFF) / 32767 - 0.5;
    end;
  for var I := 0 to High(FNoise) do
  begin
    FNoise[I] := Dice() + Dice() + Dice();
    FGrain[I] := Dice() + Dice();
  end;
  for var Y := 0 to FHigh - 1 do
    for var X := 0 to FWide - 1 do
    begin
      var U := X / FHigh; // the height is the unit both ways
      var V := Y / FHigh;
      var R: Single := 38; var G: Single := 58; var B: Single := 98;
      Mix(R, G, B, 226, 150, 112, Power(V / 0.72, 1.6) * 0.9);
      var Away := Hypot(U - FWide / FHigh * 0.68, V - 0.47);
      Mix(R, G, B, 255, 214, 160, Max(0, 1 - Away / 0.55) * 0.45);
      Mix(R, G, B, 255, 240, 214, EnsureRange((0.105 - Away) * FHigh / 1.5 + 0.5, 0, 1));
      for var Layer := 0 to 2 do
      begin
        var Ridge := 0.60 + Layer * 0.135 + 0.075 * Sin(U * (2.3 + Layer) + Layer * 1.9) + 0.035 * Sin(U * (6.1 + Layer * 2) + Layer);
        // Trees stand on the nearer ridges.
        if Layer > 0 then Ridge := Ridge - Layer * 0.028 * Abs(Frac(U * (13 - Layer * 3) + Layer * 0.4) * 2 - 1) * (0.6 + 0.4 * Sin(U * 31));
        var Part := EnsureRange((V - Ridge) * FHigh / 2.2 + 0.5, 0, 1);
        case Layer of
          0: Mix(R, G, B, 112, 96, 122, Part);
          1: Mix(R, G, B, 58, 66, 84, Part);
          2: Mix(R, G, B, 24, 34, 44, Part);
        end;
      end;
      var At := (Y * FWide + X) * 3;
      FSmooth[At] := B; FSmooth[At + 1] := G; FSmooth[At + 2] := R;
    end;
end;

procedure TPicturePreview.Develop(Bitmap: TBitmap; ASharpen, ADenoise, ADeband, AGrain: Integer);
const
  Smooth: array[0..3] of Single = (0, 0.6, 0.85, 1);
  Left_: array[0..3] of Single = (1, 0.55, 0.28, 0.1);
  Sharp: array[0..3] of Single = (0, 0.7, 1.5, 2.6);
  Film: array[0..3] of Single = (0, 14, 26, 42);
  Step = 13;
var Work: TArray<Single>;
begin
  SetLength(Work, Length(FSmooth));
  for var I := 0 to High(FNoise) do
    for var C := 0 to 2 do
    begin
      var Value := FSmooth[I * 3 + C];
      var Banded := Round(Value / Step) * Step;
      Work[I * 3 + C] := Banded + (Value - Banded) * Smooth[ADeband] + FNoise[I] * 13 * Left_[ADenoise];
    end;
  Bitmap.SetSize(FWide, FHigh);
  for var Y := 0 to FHigh - 1 do
  begin
    var Row: PByte := Bitmap.ScanLine[Y];
    for var X := 0 to FWide - 1 do
    begin
      var At := (Y * FWide + X) * 3;
      for var C := 0 to 2 do
      begin
        var Value := Work[At + C];
        if (ASharpen > 0) and (X > 0) and (Y > 0) and (X < FWide - 1) and (Y < FHigh - 1) then
          Value := Value + Sharp[ASharpen] * (Value - (Work[At + C - 3] + Work[At + C + 3] +
            Work[At + C - FWide * 3] + Work[At + C + FWide * 3]) / 4);
        Row[X * 4 + C] := EnsureRange(Round(Value + FGrain[Y * FWide + X] * Film[AGrain]), 0, 255);
      end;
      Row[X * 4 + 3] := 255;
    end;
  end;
end;

// Turned as chosen; one that stands is shown whole, its sides dark.
procedure TPicturePreview.Turn(Bitmap: TBitmap);
const Ways: array[1..7] of RotateFlipType = (Rotate90FlipNone, Rotate180FlipNone, Rotate270FlipNone,
  RotateNoneFlipX, RotateNoneFlipY, Rotate90FlipX, Rotate270FlipX);
begin
  if not (Transform in [1..7]) then Exit;
  var Copy_ := TGPBitmap.Create(Bitmap.Handle, 0);
  try
    Copy_.RotateFlip(Ways[Transform]);
    var W := FWide; var H := FHigh;
    if Integer(Copy_.GetWidth) <> FWide then W := FHigh * Integer(Copy_.GetWidth) div Integer(Copy_.GetHeight);
    Bitmap.Canvas.Brush.Color := RGB(16, 16, 18);
    Bitmap.Canvas.FillRect(Rect(0, 0, FWide, FHigh));
    var G := TGPGraphics.Create(Bitmap.Canvas.Handle);
    try
      G.SetInterpolationMode(InterpolationModeHighQualityBicubic);
      G.DrawImage(Copy_, (FWide - W) div 2, 0, W, H);
    finally G.Free; end;
  finally Copy_.Free; end;
end;

procedure TPicturePreview.Paint;
var U: Single;

  procedure Show(Bitmap: TBitmap; X: Integer; const Name: string);
  begin
    var Area := Rect(X, 0, X + FWide, FHigh);
    Canvas.Font.Name := PlayerUIFont;
    Canvas.Font.Size := 9;
    Canvas.Font.Style := [];
    var W := Canvas.TextWidth(Name) + Round(22 * U);
    var Pill := Rect(X + Round(10 * U), FHigh - Round(34 * U), X + Round(10 * U) + W, FHigh - Round(10 * U));
    if PlayerIsArabic then Pill := Rect(Area.Right - Round(10 * U) - W, Pill.Top, Area.Right - Round(10 * U), Pill.Bottom);
    var G := SmoothGraphics(Canvas.Handle);
    try
      var Picture := TGPBitmap.Create(Bitmap.Handle, 0);
      var Brush := TGPTextureBrush.Create(Picture);
      var Path := TGPGraphicsPath.Create;
      try
        Brush.TranslateTransform(X, 0);
        RoundShape(Path, Area, 10 * U, False);
        G.FillPath(Brush, Path);
      finally Path.Free; Brush.Free; Picture.Free; end;
      FillRound(G, Pill, 12 * U, MakeGDIColor(RGB(14, 14, 16), 175), 0);
    finally G.Free; end;
    DrawWords(Canvas, Name, Pill, 9, clWhite, DT_CENTER);
  end;

begin
  U := CurrentPPI / 96;
  var Gap := Round(12 * U);
  var W := (Width - Gap) div 2;
  if (W < 40) or (Height < 40) then Exit;
  var Stamp := Format('%d %d %d %d %d %d %d', [W, Height, Sharpen, Denoise, Deband, Grain, Transform]);
  if Stamp <> FStamp then
  begin
    if (W <> FWide) or (Height <> FHigh) then
    begin
      FWide := W; FHigh := Height;
      Scene;
      Develop(FBefore, 0, 0, 0, 0);
    end;
    Develop(FAfter, Sharpen, Denoise, Deband, Grain);
    Turn(FAfter);
    FStamp := Stamp;
  end;
  var First := 0; var Second := W + Gap;
  if PlayerIsArabic then begin First := Second; Second := 0; end;
  Show(FBefore, First, Translate('Original'));
  Show(FAfter, Second, Translate('With your choices'));
end;

end.
