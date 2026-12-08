unit SeekPreviewImage;

interface

uses System.SysUtils, SeekPreviewModel;

// Raster headers are checked before asking any native codec to allocate pixels.
function SeekPreviewImageDimensions(const Data:TBytes; out Width,Height:Integer):Boolean;
function DecodeSeekPreviewImage(const Data:TBytes;const Cue:TSeekPreviewCue;
  const Cancel:TFunc<Boolean>;out Pixels:TBytes):Boolean;

implementation

uses Winapi.Windows, Winapi.ActiveX, Winapi.Wincodec, System.Classes,
  System.Math, SeekPreviewCache;

const MaximumImageSide=8192;MaximumImagePixels=SeekPreviewMaximumImagePixels;

type TPreviewWICRect=record X,Y,Width,Height:Integer;end;

function SeekPreviewImageDimensions(const Data:TBytes;out Width,Height:Integer):Boolean;
var At,LengthValue,Marker:Integer;W,H:UInt64;
  function Big16(P:Integer):Integer;
  begin Result:=(Integer(Data[P]) shl 8) or Data[P+1];end;
  function Big32(P:Integer):UInt64;
  begin Result:=(UInt64(Data[P]) shl 24) or (UInt64(Data[P+1]) shl 16) or
    (UInt64(Data[P+2]) shl 8) or Data[P+3];end;
begin
  Result:=False;Width:=0;Height:=0;W:=0;H:=0;
  if (Length(Data)<24) or (Length(Data)>SeekPreviewImageByteLimit) then Exit;
  if (Data[0]=$89) and (Data[1]=$50) and (Data[2]=$4E) and (Data[3]=$47) and
    (Data[4]=$0D) and (Data[5]=$0A) and (Data[6]=$1A) and (Data[7]=$0A) then
  begin
    if (Length(Data)<33) or (Big32(8)<>13) or (Data[12]<>Ord('I')) or
      (Data[13]<>Ord('H')) or (Data[14]<>Ord('D')) or (Data[15]<>Ord('R')) then Exit;
    W:=Big32(16);H:=Big32(20);
  end
  // YouTube storyboards are WebP even when the URL ends in .jpg (owner: the
  // YouTube seek preview showed the time only). Decoded by the Windows WebP
  // codec (Windows 10 1809+); without it WIC refuses and the time stays alone.
  else if (Length(Data)>=30) and (Data[0]=Ord('R')) and (Data[1]=Ord('I')) and
    (Data[2]=Ord('F')) and (Data[3]=Ord('F')) and (Data[8]=Ord('W')) and
    (Data[9]=Ord('E')) and (Data[10]=Ord('B')) and (Data[11]=Ord('P')) then
  begin
    var Chunk:=TEncoding.ANSI.GetString(Data,12,4);
    if Chunk='VP8 ' then
    begin
      if (Data[23]<>$9D) or (Data[24]<>$01) or (Data[25]<>$2A) then Exit;
      W:=(Integer(Data[26]) or (Integer(Data[27]) shl 8)) and $3FFF;
      H:=(Integer(Data[28]) or (Integer(Data[29]) shl 8)) and $3FFF;
    end
    else if Chunk='VP8L' then
    begin
      if Data[20]<>$2F then Exit;
      var Bits:=Cardinal(Data[21]) or (Cardinal(Data[22]) shl 8) or
        (Cardinal(Data[23]) shl 16) or (Cardinal(Data[24]) shl 24);
      W:=(Bits and $3FFF)+1;H:=((Bits shr 14) and $3FFF)+1;
    end
    else if Chunk='VP8X' then
    begin
      W:=(UInt64(Data[24]) or (UInt64(Data[25]) shl 8) or (UInt64(Data[26]) shl 16))+1;
      H:=(UInt64(Data[27]) or (UInt64(Data[28]) shl 8) or (UInt64(Data[29]) shl 16))+1;
    end
    else Exit;
  end
  else if (Data[0]=$FF) and (Data[1]=$D8) then
  begin
    At:=2;
    while At+3<Length(Data) do
    begin
      if Data[At]<>$FF then Exit;
      while (At<Length(Data)) and (Data[At]=$FF) do Inc(At);
      if At>=Length(Data) then Exit;
      Marker:=Data[At];Inc(At);
      if Marker in [$00,$D8,$D9,$DA] then Exit;
      if (Marker=$01) or ((Marker>=$D0) and (Marker<=$D7)) then Continue;
      if At+1>=Length(Data) then Exit;
      LengthValue:=Big16(At);
      if (LengthValue<2) or (LengthValue>Length(Data)-At) then Exit;
      if (Marker>=$C0) and (Marker<=$CF) and not (Marker in [$C4,$C8,$CC]) then
      begin
        if (LengthValue<8) or (Data[At+2]<>8) then Exit;
        H:=Big16(At+3);W:=Big16(At+5);Break;
      end;
      Inc(At,LengthValue);
    end;
  end else Exit;
  if (W=0) or (H=0) or (W>MaximumImageSide) or (H>MaximumImageSide) or
    (W*H>MaximumImagePixels) then Exit;
  Width:=Integer(W);Height:=Integer(H);Result:=True;
end;

function DecodeSeekPreviewImage(const Data:TBytes;const Cue:TSeekPreviewCue;
  const Cancel:TFunc<Boolean>;out Pixels:TBytes):Boolean;
var Factory:IWICImagingFactory;Decoder:IWICBitmapDecoder;Frame:IWICBitmapFrameDecode;
  Converter:IWICFormatConverter;Stream:IStream;Memory:TBytesStream;Init:HRESULT;
  Width,Height,DrawWidth,DrawHeight,Left,Top,SX,SY,SourceAt,DestAt:Integer;
  NativeWidth,NativeHeight,FrameCount:UINT;Rect:TPreviewWICRect;Raw:TBytes;
  Scale:Double;
begin
  Result:=False;Pixels:=nil;Memory:=nil;Init:=E_FAIL;
  if Assigned(Cancel) and Cancel() then Exit;
  if not SeekPreviewImageDimensions(Data,Width,Height) then Exit;
  Rect.X:=Cue.X;Rect.Y:=Cue.Y;Rect.Width:=Cue.Width;Rect.Height:=Cue.Height;
  if (Rect.Width=0) and (Rect.Height=0) and (Rect.X=0) and (Rect.Y=0) then
  begin Rect.Width:=Width;Rect.Height:=Height;end;
  if (Rect.X<0) or (Rect.Y<0) or (Rect.Width<1) or (Rect.Height<1) or
    (Rect.Width>Width) or (Rect.Height>Height) or (Rect.X>Width-Rect.Width) or
    (Rect.Y>Height-Rect.Height) or (Int64(Rect.Width)*Rect.Height>MaximumImagePixels) then Exit;
  try
    try
      Init:=CoInitializeEx(nil,COINIT_MULTITHREADED);
      if Failed(Init) and (Init<>RPC_E_CHANGED_MODE) then Exit;
      if Failed(CoCreateInstance(CLSID_WICImagingFactory,nil,CLSCTX_INPROC_SERVER,
        IWICImagingFactory,Factory)) then Exit;
      Memory:=TBytesStream.Create(Data);Stream:=TStreamAdapter.Create(Memory,soReference);
      if Failed(Factory.CreateDecoderFromStream(Stream,TGUID.Empty,WICDecodeMetadataCacheOnDemand,Decoder)) or
        Failed(Decoder.GetFrameCount(FrameCount)) or (FrameCount<>1) or
        Failed(Decoder.GetFrame(0,Frame)) or Failed(Frame.GetSize(NativeWidth,NativeHeight)) or
        (NativeWidth<>Cardinal(Width)) or (NativeHeight<>Cardinal(Height)) then Exit;
      if Failed(Factory.CreateFormatConverter(Converter)) or
        Failed(Converter.Initialize(Frame,GUID_WICPixelFormat32bppPBGRA,
          WICBitmapDitherTypeNone,nil,0.0,WICBitmapPaletteTypeCustom)) then Exit;
      if Assigned(Cancel) and Cancel() then Exit;
      SetLength(Raw,Rect.Width*Rect.Height*4);
      if Failed(Converter.CopyPixels(Pointer(@Rect),Rect.Width*4,Length(Raw),@Raw[0])) then Exit;
      if Assigned(Cancel) and Cancel() then Exit;
      Scale:=Min(SeekPreviewWidth/Rect.Width,SeekPreviewHeight/Rect.Height);
      DrawWidth:=EnsureRange(Round(Rect.Width*Scale),1,SeekPreviewWidth);
      DrawHeight:=EnsureRange(Round(Rect.Height*Scale),1,SeekPreviewHeight);
      Left:=(SeekPreviewWidth-DrawWidth) div 2;Top:=(SeekPreviewHeight-DrawHeight) div 2;
      SetLength(Pixels,SeekPreviewWidth*SeekPreviewHeight*4);
      for var I:=0 to SeekPreviewWidth*SeekPreviewHeight-1 do Pixels[I*4+3]:=255;
      // Nearest-centre sampling of a small source tile; exact grid boundaries
      // cannot bleed pixels from an adjacent storyboard tile.
      for var Y:=0 to DrawHeight-1 do
      begin
        SY:=Min(Rect.Height-1,((Int64(Y)*2+1)*Rect.Height) div (DrawHeight*2));
        for var X:=0 to DrawWidth-1 do
        begin
          SX:=Min(Rect.Width-1,((Int64(X)*2+1)*Rect.Width) div (DrawWidth*2));
          SourceAt:=(SY*Rect.Width+SX)*4;
          DestAt:=((Y+Top)*SeekPreviewWidth+X+Left)*4;
          Pixels[DestAt]:=Raw[SourceAt];Pixels[DestAt+1]:=Raw[SourceAt+1];Pixels[DestAt+2]:=Raw[SourceAt+2];
        end;
      end;
      Result:=True;
    except Pixels:=nil;Result:=False;end;
  finally
    Converter:=nil;Frame:=nil;Decoder:=nil;Factory:=nil;Stream:=nil;Memory.Free;
    if Succeeded(Init) then CoUninitialize;
    if not Result then Pixels:=nil;
  end;
end;

end.
