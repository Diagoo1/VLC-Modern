unit SeekPreview;

interface

uses System.SysUtils, System.Classes, System.Types, Vcl.Graphics, Vcl.ExtCtrls,
  SeekPreviewModel, SeekPreviewService;

type
  TRoundedPreviewImage = class(TImage)
  protected
    procedure Paint; override;
  end;

  // UI facade only. HTTP, cache IO, image decoding and video work belong to
  // the service worker. Results are polled; no worker retains a VCL callback.
  TSeekPreview = class
  private
    FImage: TImage;
    FTimer: TTimer;
    FService: ISeekPreviewService;
    FSourceID, FImageSource: string;
    FTargetMS, FImagePositionMS: Int64;
    FHasFrame, FClosed: Boolean;
    // Picture area of this source without its black bars; it only grows, so
    // a dark scene never crops into the real picture.
    FCropSource: string;
    FCrop: System.Types.TRect;
    FOnChanged: TNotifyEvent;
    procedure ClearImage;
    procedure DisplayFrame(const Pixels: TBytes; PositionMS: Int64);
    procedure Tick(Sender: TObject);
  public
    constructor Create(Image: TImage);
    destructor Destroy; override;
    procedure RequestSource(const Value: TSeekPreviewRequest);
    procedure Suspend;
    procedure Park;
    procedure Close;
    function Finished: Boolean;
    function DiagnosticState: string;
    property HasFrame: Boolean read FHasFrame;
    // Media time of the picture on show (valid while HasFrame).
    property ImagePositionMS: Int64 read FImagePositionMS;
    property OnChanged: TNotifyEvent read FOnChanged write FOnChanged;
  end;

implementation

uses System.Math, Winapi.GDIPAPI, Winapi.GDIPOBJ, CurvedControls, Vcl.Controls;

type TPreviewGraphicAccess = class(TGraphicControl);

procedure TRoundedPreviewImage.Paint;
var G: TGPGraphics; Bitmap: TGPBitmap; Texture: TGPTextureBrush; Path: TGPGraphicsPath; D: Single;
    PaintCanvas: TCanvas;
begin
  // TImage.Canvas edits Picture.Bitmap and raises OnChange. Painting through
  // it creates a self-invalidating loop and destroys the decoded frame.
  PaintCanvas := TPreviewGraphicAccess(Self).Canvas;
  PaintCanvas.Brush.Color := DP_COLOR_BG;
  PaintCanvas.FillRect(ClientRect);
  if Picture.Graphic = nil then Exit;
  if not (Picture.Graphic is TBitmap) or Picture.Graphic.Empty then Exit;
  Bitmap := TGPBitmap.Create(Picture.Bitmap.Handle, 0);
  G := TGPGraphics.Create(PaintCanvas.Handle);
  Path := TGPGraphicsPath.Create;
  Texture := TGPTextureBrush.Create(Bitmap, WrapModeClamp);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    G.SetPixelOffsetMode(PixelOffsetModeHighQuality);
    Texture.ScaleTransform(Width / Picture.Bitmap.Width, Height / Picture.Bitmap.Height);
    D := 16;
    Path.AddArc(0, 0, D, D, 180, 90);
    Path.AddArc(Width - D, 0, D, D, 270, 90);
    Path.AddArc(Width - D, Height - D, D, D, 0, 90);
    Path.AddArc(0, Height - D, D, D, 90, 90);
    Path.CloseFigure;
    G.FillPath(Texture, Path);
  finally Texture.Free; Path.Free; G.Free; Bitmap.Free; end;
end;

constructor TSeekPreview.Create(Image: TImage);
begin
  inherited Create;
  FImage := Image;
  FTargetMS := -1;
  FService := NewSeekPreviewService;
  FTimer := TTimer.Create(nil);
  FTimer.Enabled := False;
  FTimer.Interval := 15; // one timer slice: a decoded frame is shown at once
  FTimer.OnTimer := Tick;
end;

destructor TSeekPreview.Destroy;
begin
  FOnChanged := nil;
  Close;
  FreeAndNil(FTimer);
  FImage := nil;
  // The service owns itself until its worker exits. Closing the facade never
  // waits on network/native IO or leaves a callback pointing at this object.
  FService := nil;
  inherited;
end;

procedure TSeekPreview.ClearImage;
begin
  var Changed := FHasFrame;
  FHasFrame := False;
  FImageSource := '';
  if FImage <> nil then
  begin
    FImage.Visible := False;
    FImage.Picture.Assign(nil);
  end;
  if Changed and Assigned(FOnChanged) then FOnChanged(Self);
end;

// Rows/columns whose pixels are (almost) all black are letterbox/pillarbox
// bars. One pass over the 176x100 frame (~17.6k pixels) per decoded picture.
function DetectPictureArea(const Pixels: TBytes): System.Types.TRect;
const W = SeekPreviewWidth; H = SeekPreviewHeight; Dark = 28;
  function Lit(X, Y: Integer): Boolean;
  begin
    var P := (Y * W + X) * 4;
    Result := (Pixels[P] > Dark) or (Pixels[P + 1] > Dark) or (Pixels[P + 2] > Dark);
  end;
  function RowLit(Y: Integer): Boolean;
  begin
    var N := 0;
    for var X := 0 to W - 1 do if Lit(X, Y) then Inc(N);
    Result := N * 50 > W; // more than 2% of the row
  end;
  function ColLit(X, Top, Bottom: Integer): Boolean;
  begin
    var N := 0;
    for var Y := Top to Bottom - 1 do if Lit(X, Y) then Inc(N);
    Result := N * 50 > (Bottom - Top);
  end;
begin
  Result := System.Types.Rect(0, 0, W, H);
  var Top := 0;
  while (Top < H) and not RowLit(Top) do Inc(Top);
  if Top >= H then Exit; // a black frame: nothing to learn from it
  var Bottom := H;
  while (Bottom > Top) and not RowLit(Bottom - 1) do Dec(Bottom);
  var Left := 0;
  while (Left < W) and not ColLit(Left, Top, Bottom) do Inc(Left);
  var Right := W;
  while (Right > Left) and not ColLit(Right - 1, Top, Bottom) do Dec(Right);
  // Ignore thin noise and refuse implausible crops (titles on black etc.).
  if Top <= 2 then Top := 0;
  if H - Bottom <= 2 then Bottom := H;
  if Left <= 2 then Left := 0;
  if W - Right <= 2 then Right := W;
  if ((Bottom - Top) * 10 < H * 4) or ((Right - Left) * 10 < W * 4) then Exit;
  Result := System.Types.Rect(Left, Top, Right, Bottom);
end;

procedure TSeekPreview.DisplayFrame(const Pixels: TBytes; PositionMS: Int64);
var Bitmap: TBitmap; Area: System.Types.TRect; Target: Double; NewSize, CropX, CropY, CropW, CropH, Row: Integer;
begin
  if (FImage = nil) or
    (Length(Pixels) <> SeekPreviewWidth * SeekPreviewHeight * 4) then Exit;
  // Fill the card with the picture itself (as YouTube does): drop the black
  // bars of the frame, then centre-crop to the card's shape.
  Area := DetectPictureArea(Pixels);
  if (FCropSource = FSourceID) and not FCrop.IsEmpty then Area := System.Types.TRect.Union(Area, FCrop);
  FCropSource := FSourceID;
  FCrop := Area;
  CropX := Area.Left; CropY := Area.Top;
  CropW := Area.Right - Area.Left; CropH := Area.Bottom - Area.Top;
  Target := SeekPreviewWidth / SeekPreviewHeight;
  if (FImage.Width > 0) and (FImage.Height > 0) then Target := FImage.Width / FImage.Height;
  if CropW / CropH > Target then
  begin
    NewSize := Max(1, Round(CropH * Target));
    Inc(CropX, (CropW - NewSize) div 2);
    CropW := NewSize;
  end
  else
  begin
    NewSize := Max(1, Round(CropW / Target));
    Inc(CropY, (CropH - NewSize) div 2);
    CropH := NewSize;
  end;
  Bitmap := TBitmap.Create;
  try
    Bitmap.PixelFormat := pf32bit;
    Bitmap.SetSize(CropW, CropH);
    // Service pixels are top-down and VCL ScanLine[0] is the top visual row
    // (it already hides the bottom-up DIB layout), so rows copy straight across.
    for Row := 0 to CropH - 1 do
      Move(Pixels[((CropY + Row) * SeekPreviewWidth + CropX) * 4],
        Bitmap.ScanLine[Row]^, CropW * 4);
    FImage.Picture.Assign(Bitmap);
    FImage.Visible := True;
    FHasFrame := True;
    FImageSource := FSourceID;
    FImagePositionMS := PositionMS;
  finally Bitmap.Free; end;
  if Assigned(FOnChanged) then FOnChanged(Self);
end;

procedure TSeekPreview.RequestSource(const Value: TSeekPreviewRequest);
begin
  if FClosed or (FService = nil) then Exit;
  if Value.AudioOnly or (Value.SourceID = '') or (Value.TargetMS < 0) then
  begin Suspend; Exit; end;
  // Keep the last picture while the next target decodes (scrubbing shows a
  // continuous strip of frames instead of blinking empty on every move).
  // As in the original player: the picture belongs to its file and survives
  // a pause/leave, so a new hover on the same file shows it at once.
  if FImageSource <> Value.SourceID then ClearImage;
  FSourceID := Value.SourceID;
  FTargetMS := Value.TargetMS;
  FService.Request(Value);
  FTimer.Enabled := True;
  Tick(nil);
end;

procedure TSeekPreview.Tick(Sender: TObject);
var Frame: TSeekPreviewFrame;
begin
  if FClosed or (FService = nil) or (FSourceID = '') then
  begin FTimer.Enabled := False; Exit; end;
  if not FService.TryTake(Frame) then Exit;
  // Stay armed: a newer target may still be decoding after this frame.
  if Frame.SourceID <> FSourceID then Exit;
  // The answer to the newest request ends polling until the next request.
  if Abs(Frame.PositionMS - FTargetMS) < 500 then FTimer.Enabled := False;
  // A refused/failed attempt keeps the last picture of this source (the hover
  // retries); clearing it made the card shrink to the time bubble and regrow.
  if Length(Frame.Pixels) = SeekPreviewWidth * SeekPreviewHeight * 4 then
    DisplayFrame(Frame.Pixels, Frame.PositionMS);
end;

procedure TSeekPreview.Suspend;
begin
  if FTimer <> nil then FTimer.Enabled := False;
  FSourceID := '';
  FTargetMS := -1;
  if FService <> nil then FService.Suspend;
  // Keep the picture (owner's original keeps its paused decoder's last frame);
  // a request for another file clears it in RequestSource.
end;

// Pointer left the bar: stop pending work but keep the last picture of this
// source, so returning to the bar shows a frame at once while the new
// position decodes.
procedure TSeekPreview.Park;
begin
  if FTimer <> nil then FTimer.Enabled := False;
  FTargetMS := -1;
  if FService <> nil then FService.Suspend;
end;

procedure TSeekPreview.Close;
begin
  if FClosed then Exit;
  FClosed := True;
  Suspend;
  if FService <> nil then FService.Close;
end;

function TSeekPreview.Finished: Boolean;
begin
  Result := (FService = nil) or FService.Finished;
end;

function TSeekPreview.DiagnosticState: string;
begin
  if FService = nil then Result := 'preview: idle'
  else Result := FService.DiagnosticState;
end;

end.
