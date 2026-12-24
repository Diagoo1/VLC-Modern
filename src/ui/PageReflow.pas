unit PageReflow;

// A page that becomes wider or narrower as one piece: every card and control
// goes from its old place to its new one in the same step, drawn from pictures
// of both layouts. The first frame is the old page, the last one the new page.

interface

uses Winapi.Windows, System.Classes, System.Types, System.Generics.Collections, Vcl.Controls;

type
  TPageReflow = class
  private type
    TKind = (rkCard, rkDrawn, rkWords, rkPlain, rkMiddle, rkMelt);
    TPart = record
      Control: TControl;
      Kind: TKind;
      Before, After: TRect;
    end;
  private
    FHost, FRoot: TWinControl;
    FArea: TRect;
    FParts: TList<TPart>;
    FScratch: HDC;
    FScratchBits, FScratchOld: HGDIOBJ;
    FScratchSize: TSize;
    procedure Collect(Parent: TWinControl);
    function PlaceOf(Control: TControl): TRect;
    procedure Scratch(DC: HDC; W, H: Integer);
  public
    // Area: the moving part of Host in its client pixels; the pictures start there.
    constructor Create(Host, Root: TWinControl; const Area: TRect);
    destructor Destroy; override;
    procedure Settle; // the new layout is in place
    procedure Draw(DC, Before, After: HDC; P: Single);
  end;

implementation

uses System.Math, Vcl.Forms, Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.ComCtrls, Winapi.GDIPAPI, Winapi.GDIPOBJ,
  CurvedControls, ComboMenus, SettingsCards, SettingsPictures, PremiumParts, Vcl.Graphics, PlayerLanguage;

constructor TPageReflow.Create(Host, Root: TWinControl; const Area: TRect);
begin
  FHost := Host;
  FRoot := Root;
  FArea := Area;
  FParts := TList<TPart>.Create;
  Collect(Root);
end;

destructor TPageReflow.Destroy;
begin
  Scratch(0, 0, 0);
  FParts.Free;
  inherited;
end;

function TPageReflow.PlaceOf(Control: TControl): TRect;
begin
  Result := Rect(0, 0, Control.Width, Control.Height);
  var At := Control.ClientToScreen(Point(0, 0));
  // A control with a border of its own starts before its client area.
  if (Control is TWinControl) and TWinControl(Control).HandleAllocated then
  begin
    var Outer: TRect;
    GetWindowRect(TWinControl(Control).Handle, Outer);
    At := Outer.TopLeft;
  end;
  var Corner := FHost.ClientToScreen(Point(0, 0));
  Result.Offset(At.X - Corner.X - FArea.Left, At.Y - Corner.Y - FArea.Top);
end;

procedure TPageReflow.Collect(Parent: TWinControl);
begin
  // What Windows draws: the light controls first, the windows over them.
  for var Windowed := False to True do
    for var I := 0 to Parent.ControlCount - 1 do
    begin
      var Control := Parent.Controls[I];
      if ((Control is TWinControl) <> Windowed) or not Control.Visible or (Control.Width < 1) or (Control.Height < 1) then Continue;
      if (Control is TTabSheet) and (TTabSheet(Control).PageControl.ActivePage <> Control) then Continue;
      var Part := Default(TPart);
      Part.Control := Control;
      Part.Before := PlaceOf(Control);
      var Holds := (Control is TCustomForm) or (Control is TPageControl) or (Control is TTabSheet) or
        (Control is TCustomPanel) or (Control is TCustomGroupBox) or (Control is TScrollBox);
      if CardParent(Control) or (Control is TModernCardPanel) then
      begin
        Part.Kind := rkCard;
        FParts.Add(Part);
      end
      else if not Holds then
      begin
        Part.Kind := rkPlain;
        if Control is TDrawnPart then Part.Kind := rkDrawn
        else if (Control is TPlayerCheckBox) or (Control is TLabel) then Part.Kind := rkWords
        else if (Control is TPlayerSlider) or (Control.Height > MulDiv(64, FHost.CurrentPPI, 96)) then Part.Kind := rkMelt
        else if Control is TPlayerTextButton then Part.Kind := rkMiddle;
        FParts.Add(Part);
      end;
      if Holds or (Control is TDrawnPart) then Collect(TWinControl(Control));
    end;
end;

procedure TPageReflow.Settle;
begin
  for var I := 0 to FParts.Count - 1 do
  begin
    var Part := FParts[I];
    Part.After := PlaceOf(Part.Control);
    FParts[I] := Part;
  end;
end;

procedure TPageReflow.Scratch(DC: HDC; W, H: Integer);
begin
  if (FScratch <> 0) and (DC <> 0) and (W <= FScratchSize.cx) and (H <= FScratchSize.cy) then Exit;
  if FScratch <> 0 then
  begin
    SelectObject(FScratch, FScratchOld);
    DeleteObject(FScratchBits);
    DeleteDC(FScratch);
    FScratch := 0;
  end;
  if DC = 0 then Exit;
  FScratchSize.cx := Max(W, FScratchSize.cx);
  FScratchSize.cy := Max(H, FScratchSize.cy);
  FScratch := CreateCompatibleDC(DC);
  FScratchBits := CreateCompatibleBitmap(DC, FScratchSize.cx, FScratchSize.cy);
  FScratchOld := SelectObject(FScratch, FScratchBits);
end;

procedure TPageReflow.Draw(DC, Before, After: HDC; P: Single);
var RTL: Boolean;

  function Between(A, B: Integer): Integer;
  begin Result := Round(A + (B - A) * P); end;

  procedure Card(Control: TControl; const R: TRect);
  begin
    var Saved := SaveDC(DC);
    SetViewportOrgEx(DC, R.Left, R.Top, nil);
    if Control is TGroupBox then PaintCard(DC, TGroupBox(Control), R.Width, R.Height)
    else
    begin
      var G := SmoothGraphics(DC);
      try
        FillRound(G, Rect(0, 0, R.Width, R.Height), TModernCardPanel(Control).CornerRadius * FHost.CurrentPPI / 96,
          MakeGDIColor(TModernCardPanel(Control).CardColor), 0);
      finally G.Free; end;
    end;
    RestoreDC(DC, Saved);
  end;

  procedure Drawn(Control: TDrawnPart; const R: TRect);
  begin
    var Saved := SaveDC(DC);
    SetViewportOrgEx(DC, R.Left, R.Top, nil);
    IntersectClipRect(DC, 0, 0, R.Width, R.Height);
    var Canvas := TCanvas.Create;
    try
      Canvas.Handle := DC;
      Control.DrawAt(Canvas, R.Width, R.Height);
      Canvas.Handle := 0;
    finally Canvas.Free; end;
    RestoreDC(DC, Saved);
  end;

  // From the wider of both pictures: its ends stay at the ends, words whole.
  procedure Slice(const Part: TPart; const R: TRect);
  begin
    var Source := After; var S := Part.After;
    if Part.Before.Width > Part.After.Width then begin Source := Before; S := Part.Before; end;
    var H := Min(R.Height, S.Height);
    var Cut := S.Width - R.Width;
    if Cut <= 0 then begin BitBlt(DC, R.Left, R.Top, S.Width, H, Source, S.Left, S.Top, SRCCOPY); Exit; end;
    var Tail := Min(MulDiv(40, FHost.CurrentPPI, 96), R.Width div 3);
    if Part.Kind = rkWords then Tail := 0;
    if Part.Kind = rkMiddle then
    begin
      Tail := Min(MulDiv(12, FHost.CurrentPPI, 96), R.Width div 3);
      BitBlt(DC, R.Left, R.Top, Tail, H, Source, S.Left, S.Top, SRCCOPY);
      BitBlt(DC, R.Left + Tail, R.Top, R.Width - 2 * Tail, H, Source, S.Left + Tail + Cut div 2, S.Top, SRCCOPY);
      BitBlt(DC, R.Right - Tail, R.Top, Tail, H, Source, S.Right - Tail, S.Top, SRCCOPY);
    end
    else if RTL then
    begin
      BitBlt(DC, R.Left, R.Top, Tail, H, Source, S.Left, S.Top, SRCCOPY);
      BitBlt(DC, R.Left + Tail, R.Top, R.Width - Tail, H, Source, S.Left + Cut + Tail, S.Top, SRCCOPY);
    end
    else
    begin
      BitBlt(DC, R.Left, R.Top, R.Width - Tail, H, Source, S.Left, S.Top, SRCCOPY);
      BitBlt(DC, R.Right - Tail, R.Top, Tail, H, Source, S.Right - Tail, S.Top, SRCCOPY);
    end;
  end;

  // A picture of its own: the old one grows into the new one.
  procedure Melt(const Part: TPart; const R: TRect);
  begin
    if (Part.Before.Width = Part.After.Width) and (Part.Before.Height = Part.After.Height) then
    begin
      BitBlt(DC, R.Left, R.Top, R.Width, R.Height, After, Part.After.Left, Part.After.Top, SRCCOPY);
      Exit;
    end;
    Scratch(DC, R.Width, R.Height);
    SetStretchBltMode(FScratch, HALFTONE);
    SetBrushOrgEx(FScratch, 0, 0, nil);
    StretchBlt(FScratch, 0, 0, R.Width, R.Height, Before, Part.Before.Left, Part.Before.Top, Part.Before.Width, Part.Before.Height, SRCCOPY);
    BitBlt(DC, R.Left, R.Top, R.Width, R.Height, FScratch, 0, 0, SRCCOPY);
    StretchBlt(FScratch, 0, 0, R.Width, R.Height, After, Part.After.Left, Part.After.Top, Part.After.Width, Part.After.Height, SRCCOPY);
    var Blend: TBlendFunction;
    Blend.BlendOp := AC_SRC_OVER; Blend.BlendFlags := 0; Blend.AlphaFormat := 0;
    Blend.SourceConstantAlpha := Round(255 * P);
    Winapi.Windows.AlphaBlend(DC, R.Left, R.Top, R.Width, R.Height, FScratch, 0, 0, R.Width, R.Height, Blend);
  end;

begin
  RTL := PlayerIsArabic;
  for var Part in FParts do
  begin
    var R := Rect(Between(Part.Before.Left, Part.After.Left), Between(Part.Before.Top, Part.After.Top), 0, 0);
    R.Right := Between(Part.Before.Right, Part.After.Right);
    R.Bottom := Between(Part.Before.Bottom, Part.After.Bottom);
    if R.IsEmpty then Continue;
    case Part.Kind of
      rkCard: Card(Part.Control, R);
      rkDrawn: Drawn(TDrawnPart(Part.Control), R);
      rkMelt: Melt(Part, R);
    else Slice(Part, R);
    end;
  end;
end;

end.
