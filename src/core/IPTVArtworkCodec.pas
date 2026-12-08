unit IPTVArtworkCodec;

{ Data-only artwork decoder. No VCL controls, network, or animation.
  Keep the existing GDI+ pixel/byte limits. A format marker is diagnostic,
  not proof that a payload is valid. No payload text is ever logged. }

interface

uses System.Classes, Winapi.ActiveX, Winapi.GDIPOBJ;

const
  ArtworkInputLimit = 2 * 1024 * 1024;
  ArtworkPixelLimit = 4 * 1024 * 1024;

type
  TArtworkDecodeInfo = record
    Kind, Reason: string;
    InputBytes: Int64;
    Width, Height: Cardinal;
    NativeStatus: Integer;
    function SafeDetail: string;
  end;

function DecodeArtworkBitmap(const Stream: IStream; Data: TMemoryStream;
  out Info: TArtworkDecodeInfo): TGPImage;

implementation

uses System.SysUtils, System.Math, Winapi.Windows, Winapi.GDIPAPI, Winapi.Wincodec;

function TArtworkDecodeInfo.SafeDetail: string;
begin
  Result := Format('%s:%s:bytes=%d:w=%d:h=%d:gdip=%d',
    [Kind,Reason,InputBytes,Width,Height,NativeStatus]);
end;

function ArtworkSignature(Data: TMemoryStream): string;
var H: array[0..31] of Byte; N,I: Integer; Previous: Int64;
  function Match(Offset: Integer; const Signature: array of Byte): Boolean;
  var J: Integer;
  begin
    Result := False;
    if (Offset<0) or (Offset+Length(Signature)>N) then Exit;
    for J := 0 to High(Signature) do
      if H[Offset+J]<>Signature[J] then Exit;
    Result := True;
  end;
begin
  Result := 'unknown';
  if (Data=nil) or (Data.Size=0) then Exit('empty');
  N := Length(H);
  if Data.Size<N then N := Integer(Data.Size);
  FillChar(H,SizeOf(H),0);
  Previous := Data.Position;
  try
    Data.Position := 0;
    Data.ReadBuffer(H[0],N);
  finally Data.Position := Previous; end;
  if Match(0,[$89,$50,$4E,$47,$0D,$0A,$1A,$0A]) then Exit('png');
  if Match(0,[$FF,$D8,$FF]) then Exit('jpeg');
  if Match(0,[$47,$49,$46,$38,$37,$61]) or Match(0,[$47,$49,$46,$38,$39,$61]) then Exit('gif');
  if Match(0,[$42,$4D]) then Exit('bmp');
  if Match(0,[$52,$49,$46,$46]) and Match(8,[$57,$45,$42,$50]) then Exit('webp');
  if Match(4,[$66,$74,$79,$70]) then
  begin
    if Match(8,[$61,$76,$69,$66]) or Match(8,[$61,$76,$69,$73]) then Exit('avif');
    Exit('iso-bmff');
  end;
  if Match(0,[$49,$49,$2A,$00]) or Match(0,[$4D,$4D,$00,$2A]) then Exit('tiff');
  I := 0;
  if Match(0,[$EF,$BB,$BF]) then I := 3;
  while (I<N) and (H[I] in [9,10,13,32]) do Inc(I);
  if I<N then
  begin
    if H[I]=Ord('<') then Exit('markup');
    if H[I] in [Ord('{'),Ord('[')] then Exit('json');
  end;
end;

function DecodeWithWindowsCodec(const Stream: IStream;
  var Info: TArtworkDecodeInfo): TGPImage;
var
  Factory: IWICImagingFactory;
  Decoder: IWICBitmapDecoder;
  Frame: IWICBitmapFrameDecode;
  Scaler: IWICBitmapScaler;
  Converter: IWICFormatConverter;
  Pixels: IWICBitmapSource;
  Bitmap: TGPBitmap;
  Locked: TBitmapData;
  W, H, Stride: Integer;
  Factor: Double;
  Init: HRESULT;
begin
  Result := nil;
  Info.Reason := 'WindowsCodecUnavailable';
  Init := CoInitializeEx(nil, COINIT_MULTITHREADED);
  if Failed(Init) and (Init <> RPC_E_CHANGED_MODE) then Exit;
  try
    if Failed(CoCreateInstance(CLSID_WICImagingFactory, nil, CLSCTX_INPROC_SERVER,
      IWICImagingFactory, Factory)) then Exit;
    if Failed(Factory.CreateDecoderFromStream(Stream, TGUID.Empty,
      WICDecodeMetadataCacheOnDemand, Decoder)) then Exit;
    Info.Reason := 'WindowsCodecDecodeFailed';
    if Failed(Decoder.GetFrame(0, Frame)) or
       Failed(Frame.GetSize(Info.Width, Info.Height)) then Exit;
    if (Info.Width = 0) or (Info.Height = 0) then Exit;
    if UInt64(Info.Width) * Info.Height > ArtworkPixelLimit then
    begin
      Info.Reason := 'PixelLimit';
      Exit;
    end;
    Factor := Min(1.0, Min(480.0 / Info.Width, 720.0 / Info.Height));
    W := Max(1, Round(Info.Width * Factor));
    H := Max(1, Round(Info.Height * Factor));
    Pixels := Frame;
    if (Cardinal(W) <> Info.Width) or (Cardinal(H) <> Info.Height) then
    begin
      if Failed(Factory.CreateBitmapScaler(Scaler)) or
         Failed(Scaler.Initialize(Frame, W, H, WICBitmapInterpolationModeFant)) then Exit;
      Pixels := Scaler;
    end;
    if Failed(Factory.CreateFormatConverter(Converter)) or
       Failed(Converter.Initialize(Pixels, GUID_WICPixelFormat32bppPBGRA,
         WICBitmapDitherTypeNone, nil, 0.0, WICBitmapPaletteTypeCustom)) then Exit;
    Bitmap := TGPBitmap.Create(W, H, PixelFormat32bppPARGB);
    try
      if Bitmap.GetLastStatus <> Ok then Exit;
      if Bitmap.LockBits(MakeRect(0, 0, W, H), ImageLockModeWrite,
        PixelFormat32bppPARGB, Locked) <> Ok then Exit;
      try
        Stride := Locked.Stride;
        if (Stride < W * 4) or
           Failed(Converter.CopyPixels(nil, Stride, Stride * H, Locked.Scan0)) then Exit;
      finally
        Bitmap.UnlockBits(Locked);
      end;
      Info.NativeStatus := Ord(Ok);
      Info.Reason := 'OK';
      Result := Bitmap;
      Bitmap := nil;
    finally
      Bitmap.Free;
    end;
  finally
    Converter := nil;
    Pixels := nil;
    Scaler := nil;
    Frame := nil;
    Decoder := nil;
    Factory := nil;
    if Succeeded(Init) then CoUninitialize;
  end;
end;

function DecodeArtworkBitmap(const Stream: IStream; Data: TMemoryStream;
  out Info: TArtworkDecodeInfo): TGPImage;
var Source: TGPImage; Bitmap: TGPBitmap; Graphics: TGPGraphics;
    Factor: Double; W,H: Integer;
begin
  Result := nil;
  Info := Default(TArtworkDecodeInfo);
  Info.NativeStatus := -1;
  Info.Kind := 'unknown';
  Info.Reason := 'DecoderException';
  Source := nil; Bitmap := nil; Graphics := nil;
  try
    try
      if Data=nil then begin Info.Reason := 'NoStream'; Exit; end;
      Info.InputBytes := Data.Size;
      if Data.Size>ArtworkInputLimit then begin Info.Reason := 'ByteLimit'; Exit; end;
      Info.Kind := ArtworkSignature(Data);
      if Info.Kind='empty' then begin Info.Reason := 'EmptyBody'; Exit; end;
      if (Info.Kind='markup') or (Info.Kind='json') then
      begin Info.Reason := 'NonRasterPayload'; Exit; end;
      if Stream=nil then begin Info.Reason := 'NoStream'; Exit; end;
      Data.Position := 0;
      Source := TGPImage.Create(Stream);
      Info.NativeStatus := Ord(Source.GetLastStatus);
      if Info.NativeStatus<>Ord(Ok) then
      begin
        if (Info.Kind = 'webp') or (Info.Kind = 'avif') then
        begin
          FreeAndNil(Source);
          Data.Position := 0;
          Exit(DecodeWithWindowsCodec(Stream, Info));
        end;
        Info.Reason := 'DecoderOpenFailed';
        Exit;
      end;
      Info.Width := Source.GetWidth;
      Info.Height := Source.GetHeight;
      if (Info.Width=0) or (Info.Height=0) then begin Info.Reason := 'InvalidDimensions'; Exit; end;
      if UInt64(Info.Width)*Info.Height>ArtworkPixelLimit then begin Info.Reason := 'PixelLimit'; Exit; end;
      Factor := Min(1.0,Min(480.0/Info.Width,720.0/Info.Height));
      W := Max(1,Round(Info.Width*Factor)); H := Max(1,Round(Info.Height*Factor));
      Bitmap := TGPBitmap.Create(W,H,PixelFormat32bppPARGB);
      Info.NativeStatus := Ord(Bitmap.GetLastStatus);
      if Info.NativeStatus<>Ord(Ok) then begin Info.Reason := 'BitmapAllocationFailed'; Exit; end;
      Graphics := TGPGraphics.Create(Bitmap);
      Info.NativeStatus := Ord(Graphics.GetLastStatus);
      if Info.NativeStatus<>Ord(Ok) then begin Info.Reason := 'GraphicsFailed'; Exit; end;
      Graphics.SetInterpolationMode(InterpolationModeHighQualityBicubic);
      Info.NativeStatus := Ord(Graphics.DrawImage(Source,0,0,W,H));
      if Info.NativeStatus<>Ord(Ok) then begin Info.Reason := 'RasterCopyFailed'; Exit; end;
      // The returned bitmap owns its pixels independently of the input stream.
      FreeAndNil(Graphics);
      Info.Reason := 'OK'; Result := Bitmap; Bitmap := nil;
    except
      // Do not expose provider payload text, URL, exception text or credentials.
      Info.Reason := 'DecoderException';
    end;
  finally
    Graphics.Free; Bitmap.Free; Source.Free;
  end;
end;

end.
