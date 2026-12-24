unit FloatingIconLayer;

// Icons of the floating mini player, drawn over the video in a per-pixel
// alpha layered window (UpdateLayeredWindow). A colour-key overlay cannot
// blend anti-aliased edges with the picture: every soft edge pixel became a
// dark, pixelated fringe (owner report). Here the edges blend with the video.

interface

uses Winapi.Windows, Winapi.Messages, System.Classes, System.Types, Vcl.Controls,
  Vcl.Forms, Winapi.GDIPAPI, Winapi.GDIPOBJ, CurvedControls;

type
  TFloatingIcon = record
    Kind: TIconKind;
    Bounds: System.Types.TRect;
    Scale: Single;
    OnClick: TNotifyEvent;
  end;

  TFloatingIconLayer = class(TCustomForm)
  private
    FIcons: TArray<TFloatingIcon>;
    FHot, FPressed: Integer;
    FPainter: TModernVectorButton;
    FRestingBounds: System.Types.TRect;
    FShown, FDirty: Boolean;
    function IconAt(X, Y: Integer): Integer;
    procedure SetHot(Value: Integer);
    procedure WMNCHitTest(var Msg: TWMNCHitTest); message WM_NCHITTEST;
    procedure WMMouseActivate(var Msg: TWMMouseActivate); message WM_MOUSEACTIVATE;
    procedure CMMouseLeave(var Msg: TMessage); message CM_MOUSELEAVE;
  protected
    procedure CreateParams(var Params: TCreateParams); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
  public
    constructor Create(AOwner: TComponent); override;
    function AddIcon(Kind: TIconKind; Action: TNotifyEvent; IconScale: Single = 0.56): Integer;
    procedure SetIconBounds(Index: Integer; const R: System.Types.TRect);
    procedure SetIconKind(Index: Integer; Kind: TIconKind);
    procedure Render;
    procedure Present(const Bounds: System.Types.TRect);
    procedure Dismiss;
    property Shown: Boolean read FShown;
    property RestingBounds: System.Types.TRect read FRestingBounds;
  end;

implementation

uses System.Math{$IFDEF QA_HOOK}, System.SysUtils{$ENDIF};

constructor TFloatingIconLayer.Create(AOwner: TComponent);
begin
  inherited CreateNew(AOwner);
  BorderStyle := bsNone;
  Position := poDesigned;
  PopupMode := pmExplicit;
  if AOwner is TCustomForm then PopupParent := TCustomForm(AOwner);
  FHot := -1;
  FPressed := -1;
  FPainter := TModernVectorButton.Create(Self);
  // Outline icons (restore, fullscreen, close) as heavy as the filled
  // transport icons in the middle.
  FPainter.IconStrokeScale := 1.15;
end;

procedure TFloatingIconLayer.CreateParams(var Params: TCreateParams);
begin
  inherited;
  Params.ExStyle := (Params.ExStyle or WS_EX_LAYERED or WS_EX_TOOLWINDOW or
    WS_EX_NOACTIVATE) and not WS_EX_APPWINDOW;
end;

procedure TFloatingIconLayer.WMNCHitTest(var Msg: TWMNCHitTest);
begin
  Msg.Result := HTCLIENT;
end;

procedure TFloatingIconLayer.WMMouseActivate(var Msg: TWMMouseActivate);
begin
  Msg.Result := MA_NOACTIVATE;
end;

function TFloatingIconLayer.AddIcon(Kind: TIconKind; Action: TNotifyEvent; IconScale: Single): Integer;
begin
  Result := Length(FIcons);
  SetLength(FIcons, Result + 1);
  FIcons[Result].Kind := Kind;
  FIcons[Result].Scale := IconScale;
  FIcons[Result].OnClick := Action;
  FIcons[Result].Bounds := System.Types.Rect(0, 0, 0, 0);
  FDirty := True;
end;

procedure TFloatingIconLayer.SetIconBounds(Index: Integer; const R: System.Types.TRect);
begin
  if (Index < 0) or (Index > High(FIcons)) or (FIcons[Index].Bounds = R) then Exit;
  FIcons[Index].Bounds := R;
  FDirty := True;
end;

procedure TFloatingIconLayer.SetIconKind(Index: Integer; Kind: TIconKind);
begin
  if (Index < 0) or (Index > High(FIcons)) or (FIcons[Index].Kind = Kind) then Exit;
  FIcons[Index].Kind := Kind;
  FDirty := True;
  if FShown then Render;
end;

function TFloatingIconLayer.IconAt(X, Y: Integer): Integer;
begin
  for var I := 0 to High(FIcons) do
    if PtInRect(FIcons[I].Bounds, Point(X, Y)) then Exit(I);
  Result := -1;
end;

procedure TFloatingIconLayer.SetHot(Value: Integer);
begin
  if Value = FHot then Exit;
  FHot := Value;
  Render;
end;

procedure TFloatingIconLayer.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  SetHot(IconAt(X, Y));
end;

procedure TFloatingIconLayer.CMMouseLeave(var Msg: TMessage);
begin
  inherited;
  FPressed := -1;
  SetHot(-1);
end;

procedure TFloatingIconLayer.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if Button <> mbLeft then Exit;
  FPressed := IconAt(X, Y);
  if FPressed >= 0 then Render;
end;

procedure TFloatingIconLayer.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if Button <> mbLeft then Exit;
  var Index := FPressed;
  FPressed := -1;
  Render;
  if (Index >= 0) and (Index = IconAt(X, Y)) and Assigned(FIcons[Index].OnClick) then
    FIcons[Index].OnClick(Self);
end;

procedure TFloatingIconLayer.Render;
var
  Info: TBitmapInfo;
  Bits: Pointer;
  Blend: TBlendFunction;
  SrcPoint, DstPoint: TPoint;
  WinSize: TSize;
begin
  if not HandleAllocated or not FShown then Exit;
  var W := Width;
  var H := Height;
  if (W <= 0) or (H <= 0) then Exit;
  // VCL removes WS_EX_LAYERED when no alpha/colour key property is set.
  var ExStyle := GetWindowLong(Handle, GWL_EXSTYLE);
  if ExStyle and WS_EX_LAYERED = 0 then
    SetWindowLong(Handle, GWL_EXSTYLE, ExStyle or WS_EX_LAYERED);
  FillChar(Info, SizeOf(Info), 0);
  Info.bmiHeader.biSize := SizeOf(TBitmapInfoHeader);
  Info.bmiHeader.biWidth := W;
  Info.bmiHeader.biHeight := -H;
  Info.bmiHeader.biPlanes := 1;
  Info.bmiHeader.biBitCount := 32;
  Info.bmiHeader.biCompression := BI_RGB;
  var ScreenDC := GetDC(0);
  var MemDC := CreateCompatibleDC(ScreenDC);
  var DIB := CreateDIBSection(ScreenDC, Info, DIB_RGB_COLORS, Bits, 0, 0);
  try
    if (DIB = 0) or (Bits = nil) then Exit;
    var OldBitmap := SelectObject(MemDC, DIB);
    try
      FillChar(Bits^, W * H * 4, 0);
      var Surface := TGPBitmap.Create(W, H, W * 4, PixelFormat32bppPARGB, Bits);
      var G := TGPGraphics.Create(Surface);
      try
        G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
        G.SetPixelOffsetMode(PixelOffsetModeHighQuality);
        G.SetCompositingQuality(CompositingQualityHighQuality);
        for var I := 0 to High(FIcons) do
        begin
          var R := FIcons[I].Bounds;
          if R.IsEmpty then Continue;
          var CX: Single := (R.Left + R.Right) / 2;
          var CY: Single := (R.Top + R.Bottom) / 2;
          var Size: Single := Min(R.Width, R.Height) * FIcons[I].Scale;
          // A practically invisible plate keeps the whole button area live for
          // hover and clicks: transparent pixels of a layered window pass the
          // mouse to the video, and alpha 1 was still treated as transparent.
          G.SetCompositingQuality(CompositingQualityDefault);
          var HitBrush := TGPSolidBrush.Create(MakeColor(4, 0, 0, 0));
          try G.FillRectangle(HitBrush, R.Left, R.Top, R.Width, R.Height); finally HitBrush.Free; end;
          G.SetCompositingQuality(CompositingQualityHighQuality);
          if I = FHot then Size := Size * 1.1;
          if (I = FHot) and (FIcons[I].Kind = ikClose) then
          begin
            var Fill: Single := CloseButtonHover;
            if I = FPressed then Fill := CloseButtonPress;
            var Disc: Single := Min(R.Width, R.Height) - 3;
            var RedBrush := TGPSolidBrush.Create(MakeGDIColor(CloseButtonRed, Round(255 * Fill)));
            try G.FillEllipse(RedBrush, CX - Disc / 2, CY - Disc / 2, Disc, Disc); finally RedBrush.Free; end;
          end;
          // Soft drop shadow so white icons stay readable on bright pictures.
          for var Step := 1 to 3 do
          begin
            var Shade := MakeColor(Round(46 / Step), 0, 0, 0);
            FPainter.DrawVectorIcon(G, FIcons[I].Kind, CX, CY + Step * 0.6, Size + Step * 0.8, Shade, Shade);
          end;
          var Alpha := 225;
          if I = FHot then Alpha := 255;
          if I = FPressed then Alpha := 170;
          var Color := MakeColor(Alpha, 255, 255, 255);
          FPainter.DrawVectorIcon(G, FIcons[I].Kind, CX, CY, Size, Color, Color);
        end;
      finally
        G.Free;
        Surface.Free;
      end;
{$IFDEF QA_HOOK}
      // QA build only: a private desktop cannot capture layered windows, so the
      // harness reads the rendered premultiplied BGRA surface from this file.
      var DumpPath := System.SysUtils.GetEnvironmentVariable('VLCQA_LAYER_DUMP');
      if DumpPath <> '' then
      begin
        var Dump := TFileStream.Create(DumpPath, fmCreate);
        try
          Dump.WriteBuffer(W, 4); Dump.WriteBuffer(H, 4); Dump.WriteBuffer(Bits^, W * H * 4);
        finally
          Dump.Free;
        end;
      end;
{$ENDIF}
      Blend.BlendOp := AC_SRC_OVER;
      Blend.BlendFlags := 0;
      Blend.SourceConstantAlpha := 255;
      Blend.AlphaFormat := AC_SRC_ALPHA;
      SrcPoint := Point(0, 0);
      DstPoint := Point(Left, Top);
      WinSize.cx := W;
      WinSize.cy := H;
      UpdateLayeredWindow(Handle, ScreenDC, @DstPoint, @WinSize, MemDC, @SrcPoint, 0, @Blend, ULW_ALPHA);
      FDirty := False;
    finally
      SelectObject(MemDC, OldBitmap);
    end;
  finally
    if DIB <> 0 then DeleteObject(DIB);
    DeleteDC(MemDC);
    ReleaseDC(0, ScreenDC);
  end;
end;

procedure TFloatingIconLayer.Present(const Bounds: System.Types.TRect);
begin
  HandleNeeded;
  var Moved := (FRestingBounds <> Bounds) or not FShown;
  FRestingBounds := Bounds;
  if Moved then
    SetWindowPos(Handle, HWND_TOP, Bounds.Left, Bounds.Top, Bounds.Width, Bounds.Height,
      SWP_NOACTIVATE);
  // Keep the VCL bounds in step without letting VCL show or repaint the window.
  UpdateBounds;
  var WasShown := FShown;
  FShown := True;
  if Moved or FDirty or not WasShown then Render;
  if not WasShown then ShowWindow(Handle, SW_SHOWNOACTIVATE);
end;

procedure TFloatingIconLayer.Dismiss;
begin
  if not FShown then Exit;
  FShown := False;
  FHot := -1;
  FPressed := -1;
  if HandleAllocated then ShowWindow(Handle, SW_HIDE);
end;

end.
