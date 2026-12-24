unit SettingsNavigation;

interface

uses System.Classes, System.Types, Winapi.Windows, Winapi.Messages,
  Vcl.Controls, Vcl.Graphics, Vcl.ExtCtrls, CurvedControls;

type
  // One buffered surface owns hover, selection and vector icons. No native
  // listbox painting is mixed into the animation.
  TSettingsNavigation = class(TCustomControl)
  private
    FItems: TStringList;
    FCompact: Boolean;
    FItemIndex, FHot: Integer;
    FNear, FGrown: Single; // the row under the pointer, the bar of the chosen row
    FLastTick: Int64;
    FTitle: string; // beside the menu button while the rail is open
    FTimer: TTimer;
    FBackBuffer: TBitmap;
    procedure WMEraseBkgnd(var Msg: TWMEraseBkgnd); message WM_ERASEBKGND;
    procedure WMPaint(var Msg: TWMPaint); message WM_PAINT;
    procedure SetCompact(Value: Boolean);
    procedure Tick(Sender: TObject);
    procedure SetItemIndex(Value: Integer);
    procedure ItemsChanged(Sender: TObject);
    procedure Animate;
    procedure TouchRow(Index: Integer);
    procedure SetHot(Value: Integer);
    procedure CMMouseLeave(var Msg: TMessage); message CM_MOUSELEAVE;
    procedure WMGetDlgCode(var Msg: TWMGetDlgCode); message WM_GETDLGCODE;
    procedure CMDragSpot(var Msg: TMessage); message CM_DRAGSPOT;
    function RowHeight: Integer;
    function VerticalInset: Integer;
    function RowTop(const Index: Single): Single;
    function RowAt(Y: Integer): Integer;
  protected
    // A width change repaints everything; old pixels stayed on screen otherwise.
    procedure Resize; override;
    procedure Paint; override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    // Draws the whole rail for any width between folded and open.
    procedure Render(AWidth, AHeight: Integer);
    property Picture: TBitmap read FBackBuffer;
    property Items: TStringList read FItems;
    property Compact: Boolean read FCompact write SetCompact;
    property ItemIndex: Integer read FItemIndex write SetItemIndex;
    property Title: string read FTitle write FTitle;
    property OnClick;
    property Font;
    property DoubleBuffered;
  end;

implementation

uses System.Math, System.Diagnostics, Vcl.Forms, Winapi.GDIPAPI, Winapi.GDIPOBJ, IconSets, PlayerLanguage;

const
  RowInset = 7;
  IconCenter = 27; // the middle of the folded rail: icons never move
  TextLeft = 52;
  GroupGap = 9;
  // The first row of every further group.
  GroupStarts: array[0..2] of Integer = (7, 10, 13);

procedure Rounded(G: TGPGraphics; const R: TRect; Radius: Single; Color: TColor);
var Path: TGPGraphicsPath; Brush: TGPSolidBrush; D: Single;
begin
  Path := TGPGraphicsPath.Create;
  Brush := TGPSolidBrush.Create(MakeGDIColor(Color));
  try
    D := Radius * 2;
    Path.AddArc(R.Left, R.Top, D, D, 180, 90);
    Path.AddArc(R.Right-D, R.Top, D, D, 270, 90);
    Path.AddArc(R.Right-D, R.Bottom-D, D, D, 0, 90);
    Path.AddArc(R.Left, R.Bottom-D, D, D, 90, 90);
    Path.CloseFigure;
    G.FillPath(Brush, Path);
  finally Brush.Free; Path.Free; end;
end;

const
  Icons: array[0..14] of TUiGlyph = (ugSettings, ugPlay, ugClip, ugAudio, ugCaptions, ugGlobe, ugFileLink,
    ugWand, ugSpatial, ugTextFont, ugEqualizer, ugPicture, ugSync, ugOptions, ugUpdate);

constructor TSettingsNavigation.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := ControlStyle + [csOpaque,csClickEvents];
  // The single retained bitmap is the only paint owner. VCL double buffering
  // would introduce a second copy and extra allocations during the width tween.
  DoubleBuffered := False;
  FBackBuffer := TBitmap.Create;
  FBackBuffer.PixelFormat := pf32bit;
  TabStop := True;
  FItems := TStringList.Create;
  FItems.OnChange := ItemsChanged;
  FItemIndex := -1;
  FHot := -1;
  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.Interval := 16;
  FTimer.OnTimer := Tick;
end;

destructor TSettingsNavigation.Destroy;
begin
  FTimer.Enabled := False;
  FItems.Free;
  FBackBuffer.Free;
  inherited;
end;

function TSettingsNavigation.VerticalInset: Integer;
begin
  Result := MulDiv(48, CurrentPPI, 96);
end;

function TSettingsNavigation.RowHeight: Integer;
begin
  Result := MulDiv(42, CurrentPPI, 96);
  if Items.Count > 0 then
    Result := Max(1, Min(Result, (ClientHeight - VerticalInset - MulDiv(8 + GroupGap * Length(GroupStarts), CurrentPPI, 96)) div Items.Count));
end;

function TSettingsNavigation.RowTop(const Index: Single): Single;
begin
  Result := VerticalInset + Index * RowHeight;
  for var First in GroupStarts do
    Result := Result + MulDiv(GroupGap, CurrentPPI, 96) * EnsureRange(Index - First + 1, 0.0, 1.0);
end;

function TSettingsNavigation.RowAt(Y: Integer): Integer;
begin
  for Result := 0 to FItems.Count - 1 do
    if (Y >= RowTop(Result)) and (Y < RowTop(Result) + RowHeight) then Exit;
  Result := -1;
end;

procedure TSettingsNavigation.ItemsChanged(Sender: TObject);
begin Invalidate; end;

procedure TSettingsNavigation.Animate;
begin
  if not FTimer.Enabled then FLastTick := TStopwatch.GetTimeStamp;
  FTimer.Enabled := True;
end;

procedure TSettingsNavigation.TouchRow(Index: Integer);
begin
  if (Index < 0) or not HandleAllocated then Exit;
  var Dirty := Rect(0, Floor(RowTop(Index)), Width, Ceil(RowTop(Index)) + RowHeight);
  InvalidateRect(Handle, @Dirty, False);
end;

procedure TSettingsNavigation.SetCompact(Value: Boolean);
begin
  if FCompact = Value then Exit;
  FCompact := Value;
  Invalidate;
end;

// Nothing travels from row to row: the old row is left at once and the new one
// is taken at once, so no hurry of the pointer can leave a frame behind.
procedure TSettingsNavigation.SetItemIndex(Value: Integer);
begin
  Value := EnsureRange(Value,-1,FItems.Count-1);
  if Value=FItemIndex then Exit;
  TouchRow(FItemIndex);
  FItemIndex := Value;
  TouchRow(FItemIndex);
  FGrown := Ord(not Showing);
  Animate;
  if Showing then Update; // seen before its page is built
end;

procedure TSettingsNavigation.Tick(Sender: TObject);
begin
  var Now := TStopwatch.GetTimeStamp;
  var Step: Single := (Now - FLastTick) / TStopwatch.Frequency;
  FLastTick := Now;
  if (FHot >= 0) and (FNear < 1) then begin FNear := Min(1, FNear + Step / 0.09); TouchRow(FHot); end;
  if (FItemIndex >= 0) and (FGrown < 1) then begin FGrown := Min(1, FGrown + Step / 0.14); TouchRow(FItemIndex); end;
  FTimer.Enabled := ((FHot >= 0) and (FNear < 1)) or ((FItemIndex >= 0) and (FGrown < 1));
end;

procedure TSettingsNavigation.SetHot(Value: Integer);
begin
  if Value = FHot then Exit;
  TouchRow(FHot);
  FHot := Value;
  FNear := 0;
  if FHot >= 0 then Animate;
end;

procedure TSettingsNavigation.MouseMove(Shift: TShiftState; X,Y: Integer);
var Hot: Integer;
begin
  inherited;
  Hot := RowAt(Y);
  if Hot=FHot then Exit;
  SetHot(Hot);
  Hint := '';
  // The names are already there while the rail is open.
  if (Hot >= 0) and FCompact then Hint := FItems[Hot];
  ShowHint := Hint <> '';
  if Hot >= 0 then Cursor := crHandPoint else Cursor := crDefault;
  Application.CancelHint;
end;

procedure TSettingsNavigation.CMMouseLeave(var Msg: TMessage);
begin inherited; SetHot(-1); ShowHint:=False; end;

procedure TSettingsNavigation.MouseDown(Button: TMouseButton; Shift: TShiftState; X,Y: Integer);
var Index: Integer;
begin
  inherited;
  if Button<>mbLeft then Exit;
  SetFocus;
  Index:=RowAt(Y);
  if (Index<0) or (Index>=FItems.Count) then Exit;
  ItemIndex:=Index;
end;

procedure TSettingsNavigation.CMDragSpot(var Msg: TMessage);
begin
  Msg.Result := Ord(RowAt(SmallInt(HiWord(Msg.LParam))) < 0);
end;

procedure TSettingsNavigation.WMGetDlgCode(var Msg: TWMGetDlgCode);
begin Msg.Result:=DLGC_WANTARROWS; end;

procedure TSettingsNavigation.KeyDown(var Key: Word; Shift: TShiftState);
var Index: Integer;
begin
  inherited;
  Index:=ItemIndex;
  case Key of
    VK_UP: Dec(Index);
    VK_DOWN: Inc(Index);
    VK_HOME: Index:=0;
    VK_END: Index:=Items.Count-1;
  else Exit;
  end;
  ItemIndex:=EnsureRange(Index,0,Items.Count-1);
  Click;
  Key:=0;
end;

procedure TSettingsNavigation.WMEraseBkgnd(var Msg: TWMEraseBkgnd);
begin
  // Paint copies a fully opaque, complete image in one BitBlt. Never erase
  // the live HWND between frames (Cairo/RTL navigation was flashing).
  Msg.Result := 1;
end;

procedure TSettingsNavigation.Render(AWidth, AHeight: Integer);
var G: TGPGraphics;

  function S(const Value: Single): Single;
  begin Result := Value * CurrentPPI / 96; end;

  function Warm(Index: Integer): Single;
  begin
    Result := 0;
    if Index = FHot then Result := MotionCurve(FNear);
  end;

  function Tile(const Index: Single): TRect;
  begin
    var Air := Round(S(2));
    Result := Rect(Round(S(RowInset)), Round(RowTop(Index)) + Air, AWidth - Round(S(RowInset)),
      Round(RowTop(Index)) + RowHeight - Air);
  end;

begin
  var FullWidth := Max(AWidth, MulDiv(262, CurrentPPI, 96));
  if (FBackBuffer.Width < FullWidth) or (FBackBuffer.Height < AHeight) then
    FBackBuffer.SetSize(Max(FullWidth, FBackBuffer.Width), Max(AHeight, FBackBuffer.Height));
  var B := FBackBuffer.Canvas;
  B.Brush.Color := DP_COLOR_SURFACE;
  B.Brush.Style := bsSolid;
  B.FillRect(Rect(0, 0, AWidth, AHeight));
  B.Font.Assign(Font);
  var RTL := BiDiMode <> bdLeftToRight;
  // Names appear while the rail opens, by the room there is for them.
  var Reveal := EnsureRange((AWidth - S(95)) / S(120), 0.0, 1.0);
  var IconX := S(IconCenter);
  if RTL then IconX := AWidth - IconX;
  G := TGPGraphics.Create(B.Handle);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    G.SetPixelOffsetMode(PixelOffsetModeHalf);
    Rounded(G, Rect(0, 0, AWidth, AHeight), S(12), DP_COLOR_BG);
    for var First in GroupStarts do
    begin
      var Y := RowTop(First) - S(GroupGap) / 2;
      var Line := TGPPen.Create(MakeGDIColor(DP_COLOR_BORDER), 1);
      try G.DrawLine(Line, S(RowInset + 10), Y, AWidth - S(RowInset + 10), Y); finally Line.Free; end;
    end;
    if (FHot >= 0) and (FHot <> FItemIndex) then
      Rounded(G, Tile(FHot), S(9), MixColor(DP_COLOR_BG, DP_COLOR_HOVER, Warm(FHot)));
    if FItemIndex >= 0 then
    begin
      Rounded(G, Tile(FItemIndex), S(9), SelectedFill);
      // The small bar beside the chosen row grows from its middle.
      var Bar := Tile(FItemIndex);
      var Half := S(9) * (0.35 + 0.65 * MotionCurve(FGrown));
      var Middle := (Bar.Top + Bar.Bottom) / 2;
      var Left := Bar.Left;
      if RTL then Left := Bar.Right - Round(S(3));
      Rounded(G, Rect(Left, Round(Middle - Half), Left + Round(S(3)), Round(Middle + Half)), S(1.5), DP_COLOR_ACCENT);
    end;
    for var I := 0 to Min(FItems.Count - 1, High(Icons)) do
    begin
      var Ink := MixColor(DP_COLOR_MUTED, DP_COLOR_TEXT, Warm(I));
      if I = FItemIndex then Ink := DP_COLOR_ACCENT;
      DrawUiGlyph(G, Icons[I], IconX, RowTop(I) + RowHeight / 2, S(20), MakeGDIColor(Ink));
    end;
  finally G.Free; end;

  if Reveal <= 0.02 then Exit;
  B.Brush.Style := bsClear;
  if FTitle <> '' then
  begin
    B.Font.Style := [fsBold];
    B.Font.Color := MixColor(DP_COLOR_BG, DP_COLOR_TEXT, Reveal);
    var Words := Rect(Round(S(TextLeft)), 0, Round(S(230)), VerticalInset - Round(S(3)));
    if RTL then Words := Rect(AWidth - Words.Right, Words.Top, AWidth - Words.Left, Words.Bottom);
    var Flags: Cardinal := DT_SINGLELINE or DT_VCENTER or DT_NOPREFIX;
    if RTL then Flags := Flags or DT_RIGHT or DT_RTLREADING;
    var Saved := SaveDC(B.Handle);
    IntersectClipRect(B.Handle, Round(S(RowInset + 4)), 0, AWidth - Round(S(RowInset + 4)), AHeight);
    DrawText(B.Handle, PChar(FTitle), -1, Words, Flags);
    RestoreDC(B.Handle, Saved);
    B.Font.Style := [];
  end;
  for var I := 0 to FItems.Count - 1 do
  begin
    var Back: TColor := MixColor(DP_COLOR_BG, DP_COLOR_HOVER, Warm(I));
    var Ink := MixColor(DP_COLOR_MUTED, DP_COLOR_TEXT, Warm(I));
    if I = FItemIndex then begin Ink := DP_COLOR_TEXT; Back := SelectedFill; end;
    B.Font.Color := MixColor(Back, Ink, Reveal);
    // Laid out for the open rail and cut by its edge: words never re-flow.
    var Words := Rect(Round(S(TextLeft)), Round(RowTop(I)), Round(S(250 - RowInset - 6)), Round(RowTop(I)) + RowHeight);
    if RTL then Words := Rect(AWidth - Words.Right, Words.Top, AWidth - Words.Left, Words.Bottom);
    var Flags: Cardinal := DT_SINGLELINE or DT_VCENTER or DT_END_ELLIPSIS or DT_NOPREFIX;
    if RTL then Flags := Flags or DT_RIGHT or DT_RTLREADING;
    var Saved := SaveDC(B.Handle);
    IntersectClipRect(B.Handle, Round(S(RowInset + 4)), 0, AWidth - Round(S(RowInset + 4)), AHeight);
    DrawText(B.Handle, PChar(FItems[I]), -1, Words, Flags);
    RestoreDC(B.Handle, Saved);
  end;
  B.Brush.Style := bsSolid;
end;

// The button on the rail belongs to the same picture, so the rail is never
// seen without it, not even for one frame.
procedure TSettingsNavigation.WMPaint(var Msg: TWMPaint);
var PS: TPaintStruct;
begin
  var DC := Msg.DC;
  if DC = 0 then DC := BeginPaint(Handle, PS);
  try
    if (Width > 0) and (Height > 0) then
    begin
      Render(Width, Height);
      PaintControls(FBackBuffer.Canvas.Handle, nil);
      BitBlt(DC, 0, 0, Width, Height, FBackBuffer.Canvas.Handle, 0, 0, SRCCOPY);
    end;
  finally
    if Msg.DC = 0 then EndPaint(Handle, PS);
  end;
end;

procedure TSettingsNavigation.Paint;
begin
  if (Width < 1) or (Height < 1) then Exit;
  Render(Width, Height);
  BitBlt(Canvas.Handle, 0, 0, Width, Height, FBackBuffer.Canvas.Handle, 0, 0, SRCCOPY);
end;

procedure TSettingsNavigation.Resize;
begin
  inherited;
  Invalidate;
end;

end.
