unit PlayerListSkin;

// Gives a plain TListBox the player's own look: a rounded card frame, menu-style
// rounded hover/selection rows with an accent marker, no dotted focus rectangle
// and the thin rounded scrollbar used by player menus instead of the system one.
// The native scrollbar is clipped away by an inner host panel, so keyboard,
// wheel and LB_* behaviour stay native. Works on Windows 7 (no Win10-only APIs).

interface

uses System.SysUtils, System.Types, Vcl.StdCtrls, IconSets;

procedure StylePlayerList(List: TListBox; const EmptyText: string = '');
type
  TRowGlyph = reference to function(Index: Integer): TUiGlyph;
  TRowNote = reference to function(Index: Integer): string;
// Roomier rows with an icon each and a quiet note at their far end.
procedure DressPlayerList(List: TListBox; const Glyph: TRowGlyph; const Note: TRowNote = nil; RowHeight: Integer = 40);
// Where the whole card of a styled list goes.
procedure PlacePlayerList(List: TListBox; const Bounds: TRect);
procedure ShowPlayerList(List: TListBox; Value: Boolean);

implementation

uses System.Classes, System.Math, Winapi.Windows, Winapi.Messages,
  Winapi.GDIPAPI, Winapi.GDIPOBJ, Vcl.Controls, Vcl.Graphics, Vcl.ExtCtrls, Vcl.Forms,
  CurvedControls, PlayerLanguage, PremiumParts;

type
  TControlAccess = class(TWinControl);
  TPlayerListSkin = class;

  TPlayerListScroll = class(TCustomControl)
  private
    FSkin: TPlayerListSkin;
    FDragging, FHover: Boolean;
    procedure CMMouseLeave(var Msg: TMessage); message CM_MOUSELEAVE;
    procedure WMEraseBkgnd(var Msg: TWMEraseBkgnd); message WM_ERASEBKGND;
  protected
    procedure Paint; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean; override;
  end;

  TPlayerListSkin = class(TComponent)
  private
    FList: TListBox;
    FCard: TModernCardPanel;
    FClip: TPanel;
    FScroll: TPlayerListScroll;
    FOriginal: TWndMethod;
    FHover: Integer;
    FTracking: Boolean;
    FEmptyText: string;
    FGlyph: TRowGlyph;
    FNote: TRowNote;
    procedure PaintEmpty;
    procedure ListProc(var Msg: TMessage);
    procedure DrawItem(Control: TWinControl; Index: Integer; Rect: TRect; State: TOwnerDrawState);
    procedure Layout;
    procedure SetHover(Index: Integer);
    function VisibleRows: Integer;
    procedure Metrics(out First, Maximum, Thumb, Rail: Integer);
    procedure ScrollTo(Y: Integer);
    procedure Refresh;
  public
    constructor Attach(List: TListBox);
    destructor Destroy; override;
  end;

function Scale(Control: TControl; Value: Integer): Integer;
begin
  Result := MulDiv(Value, Control.CurrentPPI, 96);
end;

{ TPlayerListScroll }

procedure TPlayerListScroll.WMEraseBkgnd(var Msg: TWMEraseBkgnd);
begin
  Msg.Result := 1;
end;

procedure TPlayerListScroll.Paint;
var
  First, Maximum, Thumb, Rail: Integer;
begin
  Canvas.Brush.Color := DP_COLOR_ELEVATED;
  Canvas.FillRect(ClientRect);
  FSkin.Metrics(First, Maximum, Thumb, Rail);
  if Maximum <= 0 then Exit;
  var Inset := Scale(Self, 4);
  var Top := Inset + Round((Rail - Thumb) * First / Maximum);
  var W := Scale(Self, 4);
  if FDragging then W := Scale(Self, 5);
  Canvas.Pen.Style := psClear;
  if FDragging then Canvas.Brush.Color := DP_COLOR_ACCENT
  else if FHover then Canvas.Brush.Color := DP_COLOR_MUTED
  else Canvas.Brush.Color := DP_COLOR_SCROLL;
  var X := (ClientWidth - W) div 2;
  SmoothRound(Canvas, X, Top, X + W, Top + Thumb, W);
  Canvas.Pen.Style := psSolid;
end;

procedure TPlayerListScroll.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if Button <> mbLeft then Exit;
  FDragging := True;
  FSkin.ScrollTo(Y);
end;

procedure TPlayerListScroll.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if not FHover then begin FHover := True; Invalidate; end;
  if FDragging then FSkin.ScrollTo(Y);
end;

procedure TPlayerListScroll.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  FDragging := False;
  Invalidate;
end;

procedure TPlayerListScroll.CMMouseLeave(var Msg: TMessage);
begin
  inherited;
  FHover := False;
  Invalidate;
end;

function TPlayerListScroll.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean;
begin
  FSkin.FList.TopIndex := Max(0, FSkin.FList.TopIndex - Sign(WheelDelta) * 3);
  FSkin.Refresh;
  Result := True;
end;

{ TPlayerListSkin }

constructor TPlayerListSkin.Attach(List: TListBox);
begin
  inherited Create(List);
  Name := 'PlayerListSkin';
  FList := List;
  FHover := -1;
  var Bounds := List.BoundsRect;
  var Anchors := List.Anchors;
  var Owner := List.Owner;

  FCard := TModernCardPanel.Create(Owner);
  FCard.Parent := List.Parent;
  FCard.StyleElements := [];
  FCard.CardColor := DP_COLOR_ELEVATED;
  FCard.BorderColor := DP_COLOR_ELEVATED;
  if PlayerLightTheme then FCard.BorderColor := MixColor(DP_COLOR_ELEVATED, DP_COLOR_BORDER, 0.4);
  FCard.CornerRadius := 12;
  FCard.BoundsRect := Bounds;
  FCard.Anchors := Anchors;
  TControlAccess(FCard).TabOrder := List.TabOrder;

  FClip := TPanel.Create(Owner);
  FClip.Parent := FCard;
  FClip.BevelOuter := bvNone;
  FClip.ParentBackground := False;
  FClip.StyleElements := [];
  FClip.Color := DP_COLOR_ELEVATED;
  FClip.Caption := '';

  List.Parent := FClip;
  List.Align := alNone;
  List.Anchors := [akLeft, akTop];
  List.BorderStyle := bsNone;
  List.StyleElements := [];
  List.Color := DP_COLOR_ELEVATED;
  List.Font.Color := DP_COLOR_TEXT;
  if List.Style = lbStandard then List.Style := lbOwnerDrawFixed;
  List.ItemHeight := Scale(List, 34);
  List.OnDrawItem := DrawItem;

  FScroll := TPlayerListScroll.Create(Owner);
  FScroll.FSkin := Self;
  FScroll.Parent := FClip;
  FScroll.DoubleBuffered := True;
  FScroll.ControlStyle := FScroll.ControlStyle + [csOpaque, csCaptureMouse];

  FOriginal := List.WindowProc;
  List.WindowProc := ListProc;
  Layout;
end;

destructor TPlayerListSkin.Destroy;
begin
  if (FList <> nil) and not (csDestroying in FList.ComponentState) then
    FList.WindowProc := FOriginal;
  inherited;
end;

procedure TPlayerListSkin.Layout;
begin
  var Inset := Scale(FCard, 4);
  FClip.SetBounds(Inset, Inset, Max(0, FCard.ClientWidth - 2 * Inset),
    Max(0, FCard.ClientHeight - 2 * Inset));
  FClip.Anchors := [akLeft, akTop, akRight, akBottom];
  // Measure the native scrollbar and push it outside the clip host.
  FList.SetBounds(0, 0, FClip.ClientWidth + Scale(FList, 40), FClip.ClientHeight);
  var Native := Max(0, FList.Width - FList.ClientWidth);
  if Native = 0 then Native := GetSystemMetrics(SM_CXVSCROLL);
  var LeftBar := (GetWindowLong(FList.Handle, GWL_EXSTYLE) and WS_EX_LEFTSCROLLBAR) <> 0;
  if LeftBar then FList.SetBounds(-Native, 0, FClip.ClientWidth + Native, FClip.ClientHeight)
  else FList.SetBounds(0, 0, FClip.ClientWidth + Native, FClip.ClientHeight);
  var W := Scale(FScroll, 12);
  if PlayerIsArabic then FScroll.SetBounds(0, 0, W, FClip.ClientHeight)
  else FScroll.SetBounds(FClip.ClientWidth - W, 0, W, FClip.ClientHeight);
  FScroll.BringToFront;
  Refresh;
end;

function TPlayerListSkin.VisibleRows: Integer;
begin
  Result := Max(1, FList.ClientHeight div Max(1, FList.ItemHeight));
end;

procedure TPlayerListSkin.Metrics(out First, Maximum, Thumb, Rail: Integer);
begin
  var Rows := VisibleRows;
  var Count := Max(1, FList.Items.Count);
  First := FList.TopIndex;
  Maximum := Max(0, FList.Items.Count - Rows);
  Rail := Max(1, FScroll.ClientHeight - 2 * Scale(FScroll, 4));
  Thumb := Min(Rail, Max(Scale(FScroll, 24), MulDiv(Rail, Rows, Count)));
end;

procedure TPlayerListSkin.ScrollTo(Y: Integer);
var
  First, Maximum, Thumb, Rail: Integer;
begin
  Metrics(First, Maximum, Thumb, Rail);
  if (Maximum <= 0) or (Rail <= Thumb) then Exit;
  var Ratio := EnsureRange((Y - Scale(FScroll, 4) - Thumb / 2) / (Rail - Thumb), 0.0, 1.0);
  FList.TopIndex := Round(Ratio * Maximum);
  Refresh;
end;

procedure TPlayerListSkin.Refresh;
begin
  if FScroll = nil then Exit;
  FScroll.Visible := FList.Items.Count > VisibleRows;
  FScroll.Invalidate;
end;

procedure TPlayerListSkin.SetHover(Index: Integer);
begin
  if Index = FHover then Exit;
  var Old := FHover;
  FHover := Index;
  if (Old >= 0) and (Old < FList.Items.Count) then
  begin
    var R := FList.ItemRect(Old);
    InvalidateRect(FList.Handle, @R, False);
  end;
  if (Index >= 0) and (Index < FList.Items.Count) then
  begin
    var R := FList.ItemRect(Index);
    InvalidateRect(FList.Handle, @R, False);
  end;
end;

procedure TPlayerListSkin.ListProc(var Msg: TMessage);
begin
  case Msg.Msg of
    CN_DRAWITEM:
      // VCL draws a dotted focus rectangle after OnDrawItem; the marker is enough.
      with PDrawItemStruct(Msg.LParam)^ do itemState := itemState and not ODS_FOCUS;
    WM_ERASEBKGND:
      begin
        var R := FList.ClientRect;
        var Brush := CreateSolidBrush(ColorToRGB(DP_COLOR_ELEVATED));
        FillRect(HDC(Msg.WParam), R, Brush);
        DeleteObject(Brush);
        Msg.Result := 1;
        Exit;
      end;
    WM_MOUSEMOVE:
      begin
        if not FTracking then
        begin
          var Track: TTrackMouseEvent;
          Track.cbSize := SizeOf(Track);
          Track.dwFlags := TME_LEAVE;
          Track.hwndTrack := FList.Handle;
          Track.dwHoverTime := 0;
          FTracking := TrackMouseEvent(Track);
        end;
        SetHover(FList.ItemAtPos(Point(SmallInt(Msg.LParamLo), SmallInt(Msg.LParamHi)), True));
      end;
    WM_MOUSELEAVE:
      begin
        FTracking := False;
        SetHover(-1);
      end;
  end;
  FOriginal(Msg);
  case Msg.Msg of
    WM_PAINT:
      if (FList.Items.Count = 0) and (FEmptyText <> '') then PaintEmpty;
    LB_RESETCONTENT, LB_ADDSTRING:
      begin
        Refresh;
        InvalidateRect(FList.Handle, nil, True);
      end;
    WM_VSCROLL, WM_MOUSEWHEEL, WM_KEYDOWN, WM_KEYUP, WM_SIZE, LB_SETTOPINDEX,
    LB_INSERTSTRING, LB_DELETESTRING, LB_SETCURSEL:
      Refresh;
    CM_COLORCHANGED:
      if FList.Color <> DP_COLOR_ELEVATED then FList.Color := DP_COLOR_ELEVATED;
  end;
end;

procedure TPlayerListSkin.DrawItem(Control: TWinControl; Index: Integer; Rect: TRect;
  State: TOwnerDrawState);
begin
  var Ink := FList.Canvas;
  Ink.Brush.Style := bsSolid;
  Ink.Brush.Color := DP_COLOR_ELEVATED;
  Ink.FillRect(Rect);
  if (Index < 0) or (Index >= FList.Items.Count) then Exit;

  // Only the part of the row inside the clip host is visible.
  var ListOrigin := FList.ClientToScreen(Point(0, 0));
  var ClipOrigin := FClip.ClientToScreen(Point(0, 0));
  var Offset := ListOrigin.X - ClipOrigin.X;
  var Row := Rect;
  Row.Left := Max(Row.Left, -Offset);
  Row.Right := Min(Row.Right, FClip.ClientWidth - Offset);
  var Gutter := Scale(FList, 4);
  if FScroll.Visible then
    if PlayerIsArabic then Inc(Row.Left, FScroll.Width) else Dec(Row.Right, FScroll.Width);
  var Pill := System.Types.Rect(Row.Left + Gutter, Row.Top + Scale(FList, 2), Row.Right - Gutter,
    Row.Bottom - Scale(FList, 2));

  var Selected := odSelected in State;
  if Selected or (Index = FHover) then
  begin
    Ink.Brush.Color := DP_COLOR_HOVER;
    if Selected then Ink.Brush.Color := SelectedFill(Ord(Index = FHover));
    Ink.Pen.Color := Ink.Brush.Color;
    var Radius := Scale(FList, 8);
    SmoothRound(Ink, Pill.Left, Pill.Top, Pill.Right, Pill.Bottom, Radius);
  end;
  if Selected then
  begin
    // Accent marker, as used by checked items in the player menus.
    var BarW := Scale(FList, 3);
    var BarH := Max(Scale(FList, 8), Pill.Height - Scale(FList, 14));
    var BarTop := Pill.Top + (Pill.Height - BarH) div 2;
    var BarX := Pill.Left + Scale(FList, 6);
    if PlayerIsArabic then BarX := Pill.Right - Scale(FList, 6) - BarW;
    Ink.Brush.Color := DP_COLOR_ACCENT;
    Ink.Pen.Color := DP_COLOR_ACCENT;
    SmoothRound(Ink, BarX, BarTop, BarX + BarW, BarTop + BarH, BarW);
  end;

  var Text := FList.Items[Index];
  var IsFolder := (Length(Text) > 1) and (Text[Length(Text)] = PathDelim);
  if IsFolder then SetLength(Text, Length(Text) - 1);
  var TextRect := Pill;
  InflateRect(TextRect, -Scale(FList, 16), 0);
  if Assigned(FGlyph) then
  begin
    var Middle := TextRect.Left + Scale(FList, 10);
    if PlayerIsArabic then Middle := TextRect.Right - Scale(FList, 10);
    var Soft := DP_COLOR_MUTED;
    if Selected then Soft := DP_COLOR_ACCENT;
    var G := SmoothGraphics(Ink.Handle);
    try DrawUiGlyph(G, FGlyph(Index), Middle, (Pill.Top + Pill.Bottom) / 2, 19 * FList.CurrentPPI / 96, MakeGDIColor(Soft));
    finally G.Free; end;
    if PlayerIsArabic then Dec(TextRect.Right, Scale(FList, 32)) else Inc(TextRect.Left, Scale(FList, 32));
  end;
  if Assigned(FNote) then
  begin
    var Words := FNote(Index);
    if Words <> '' then
    begin
      Ink.Font.Assign(FList.Font);
      Ink.Font.Size := 8;
      var Wide := Ink.TextWidth(Words) + Scale(FList, 4);
      var Far := TextRect;
      if PlayerIsArabic then begin Far.Right := Far.Left + Wide; Inc(TextRect.Left, Wide + Scale(FList, 12)); end
      else begin Far.Left := Far.Right - Wide; Dec(TextRect.Right, Wide + Scale(FList, 12)); end;
      DrawWords(Ink, Words, Far, 8, DP_COLOR_MUTED, IfThen(PlayerIsArabic, DT_LEFT, DT_RIGHT), False, True);
    end;
  end;
  if IsFolder and not Assigned(FGlyph) then
  begin
    // Small outline folder glyph, muted like menu secondary text.
    var S := Scale(FList, 16);
    var GX := TextRect.Left;
    if PlayerIsArabic then GX := TextRect.Right - S;
    var GY := TextRect.Top + (TextRect.Height - S * 13 div 16) div 2;
    var G := TGPGraphics.Create(Ink.Handle);
    var Pen := TGPPen.Create(MakeGDIColor(DP_COLOR_MUTED), Max(1.2, 1.35 * FList.CurrentPPI / 96));
    var Path := TGPGraphicsPath.Create;
    try
      G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
      Pen.SetLineJoin(LineJoinRound);
      var U := S / 16;
      // Folder outline with a tab, in the muted ink of menu secondary text.
      Path.AddLine(GX + 0.5 * U, GY + 2 * U, GX + 5.5 * U, GY + 2 * U);
      Path.AddLine(GX + 5.5 * U, GY + 2 * U, GX + 7.5 * U, GY + 4 * U);
      Path.AddLine(GX + 7.5 * U, GY + 4 * U, GX + 15.5 * U, GY + 4 * U);
      Path.AddLine(GX + 15.5 * U, GY + 4 * U, GX + 15.5 * U, GY + 13.5 * U);
      Path.AddLine(GX + 15.5 * U, GY + 13.5 * U, GX + 0.5 * U, GY + 13.5 * U);
      Path.CloseFigure;
      G.DrawPath(Pen, Path);
    finally
      Path.Free; Pen.Free; G.Free;
    end;
    if PlayerIsArabic then Dec(TextRect.Right, S + Scale(FList, 10))
    else Inc(TextRect.Left, S + Scale(FList, 10));
  end;
  Ink.Brush.Style := bsClear;
  Ink.Font.Assign(FList.Font);
  Ink.Font.Color := DP_COLOR_TEXT;
  var Flags := DT_SINGLELINE or DT_VCENTER or DT_END_ELLIPSIS or DT_NOPREFIX;
  if PlayerIsArabic then Flags := Flags or DT_RIGHT or DT_RTLREADING;
  // A row carrying its own direction mark (subtitle lines) is shortened here,
  // so the ellipsis stays inside that run instead of the paragraph's far end.
  var Last := Length(Text);
  if PlayerIsArabic and (Last > 1) and ((Text[Last] = #$200E) or (Text[Last] = #$200F)) and
    (Ink.TextWidth(Text) > TextRect.Width) then
  begin
    var Mark := Text[Last]; var Body := Copy(Text, 1, Last - 1);
    while (Body <> '') and (Ink.TextWidth(Body + #$2026 + Mark) > TextRect.Width) do Delete(Body, Length(Body), 1);
    Text := Body + #$2026 + Mark;
  end;
  DrawText(Ink.Handle, PChar(Text), Length(Text), TextRect, Flags);
  Ink.Brush.Style := bsSolid;
end;

procedure TPlayerListSkin.PaintEmpty;
begin
  var DC := GetDC(FList.Handle);
  try
    var Ink := TCanvas.Create;
    try
      Ink.Handle := DC;
      Ink.Font.Assign(FList.Font);
      Ink.Font.Color := DP_COLOR_MUTED;
      Ink.Brush.Style := bsClear;
      // Centre within the visible part of the clip host.
      var ListOrigin := FList.ClientToScreen(Point(0, 0));
      var ClipOrigin := FClip.ClientToScreen(Point(0, 0));
      var Offset := ListOrigin.X - ClipOrigin.X;
      var R := Rect(-Offset, 0, FClip.ClientWidth - Offset, FList.ClientHeight);
      var Flags := DT_SINGLELINE or DT_VCENTER or DT_CENTER or DT_NOPREFIX;
      if PlayerIsArabic then Flags := Flags or DT_RTLREADING;
      DrawText(Ink.Handle, PChar(FEmptyText), Length(FEmptyText), R, Flags);
    finally
      Ink.Handle := 0;
      Ink.Free;
    end;
  finally
    ReleaseDC(FList.Handle, DC);
  end;
end;

procedure StylePlayerList(List: TListBox; const EmptyText: string);
begin
  // Custom list classes draw and scroll themselves.
  if (List = nil) or (List.ClassType <> TListBox) or (List.Parent = nil) or
    (List.FindComponent('PlayerListSkin') <> nil) then Exit;
  TPlayerListSkin.Attach(List).FEmptyText := EmptyText;
end;

function SkinOf(List: TListBox): TPlayerListSkin;
begin Result := List.FindComponent('PlayerListSkin') as TPlayerListSkin; end;

procedure DressPlayerList(List: TListBox; const Glyph: TRowGlyph; const Note: TRowNote; RowHeight: Integer);
begin
  StylePlayerList(List);
  var Skin := SkinOf(List);
  if Skin = nil then Exit;
  Skin.FGlyph := Glyph;
  Skin.FNote := Note;
  List.ItemHeight := Scale(List, RowHeight);
  Skin.Layout;
end;

procedure PlacePlayerList(List: TListBox; const Bounds: TRect);
begin
  var Skin := SkinOf(List);
  if Skin = nil then begin List.BoundsRect := Bounds; Exit; end;
  if Skin.FCard.BoundsRect = Bounds then Exit;
  Skin.FCard.BoundsRect := Bounds;
  Skin.Layout;
end;

procedure ShowPlayerList(List: TListBox; Value: Boolean);
begin
  var Skin := SkinOf(List);
  if Skin = nil then List.Visible := Value
  else begin Skin.FCard.Visible := Value; if Value then Skin.Layout; end;
end;

end.
