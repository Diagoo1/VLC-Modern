unit ShortcutBoard;

// The keyboard shortcuts as one scrolling list with drawn keys. A click on a
// row chooses it and listens for the new keys right there.

interface

uses Winapi.Windows, Winapi.Messages, System.Classes, System.Types, Vcl.Controls, Vcl.Graphics, Vcl.Menus, Vcl.ExtCtrls,
  CurvedControls, IconSets;

type
  TShortcutAction = record
    Key, Caption: string;
    Default: Integer;
    Glyph: TUiGlyph;
  end;
  TShortcutGroup = record
    Caption: string;
    First, Count: Integer; // Count actions from First on
  end;

const
  ShortcutActions: array[0..10] of TShortcutAction = (
    (Key: 'PlayPause'; Caption: 'Play / Pause'; Default: VK_SPACE; Glyph: ugPlay),
    (Key: 'NextFrame'; Caption: 'Next Frame'; Default: VK_OEM_PERIOD; Glyph: ugNextFrame),
    (Key: 'PrevFrame'; Caption: 'Previous Frame'; Default: VK_OEM_COMMA; Glyph: ugPrevFrame),
    (Key: 'Snapshot'; Caption: 'Take Snapshot'; Default: scShift or Ord('S'); Glyph: ugCamera),
    (Key: 'CleanSnapshot'; Caption: 'Take Clean Snapshot (No Subtitles)'; Default: scCtrl or scAlt or scShift or Ord('S'); Glyph: ugCleanShot),
    (Key: 'Fullscreen'; Caption: 'Toggle Fullscreen'; Default: Ord('F'); Glyph: ugFullscreen),
    (Key: 'Borderless'; Caption: 'Borderless Window'; Default: VK_F10; Glyph: ugBorderless),
    (Key: 'BossKey'; Caption: 'Boss Key (Instant Hide)'; Default: VK_F11; Glyph: ugHide),
    (Key: 'CycleAudio'; Caption: 'Cycle Audio Track'; Default: Ord('B'); Glyph: ugAudio),
    (Key: 'CycleSub'; Caption: 'Cycle Subtitle Track'; Default: Ord('V'); Glyph: ugCaptions),
    (Key: 'DownloadSub'; Caption: 'Download Online Subtitles'; Default: scCtrl or scShift or Ord('U'); Glyph: ugDownload));
  ShortcutGroups: array[0..3] of TShortcutGroup = (
    (Caption: 'Playback'; First: 0; Count: 3),
    (Caption: 'Snapshots'; First: 3; Count: 2),
    (Caption: 'Window'; First: 5; Count: 3),
    (Caption: 'Audio and Subtitles'; First: 8; Count: 3));

type
  TShortcutRead = reference to function(Index: Integer): TShortCut;
  TShortcutWrite = reference to procedure(Index: Integer; Value: TShortCut);
  TShortcutNotice = reference to procedure(const Text: string; Warning: Boolean);

  TShortcutBoard = class(TCustomControl)
  private
    FHot, FCurrent, FListening: Integer;
    FHotReset: Boolean;
    FOffset, FTarget: Single; // where the list is, and where it is going
    FGlide: TTimer;
    FGlideAt: Double;
    FHotThumb: Boolean;
    FGrip: Integer; // where the thumb is held, -1 = not held
    FRead: TShortcutRead;
    FWrite: TShortcutWrite;
    FNotice: TShortcutNotice;
    function S(Value: Integer): Integer;
    function KeysWidth(Value: TShortCut): Integer;
    function CardRect(Group: Integer): TRect;
    function RowRect(Index: Integer): TRect;
    function ResetRect(Index: Integer): TRect;
    function RowAt(X, Y: Integer): Integer;
    procedure ScrollTo(Value: Single; AtOnce: Boolean = False);
    procedure ShowRow(Index: Integer);
    procedure GlideTick(Sender: TObject);
    function ScrollRange: Integer;
    function ThumbRect: TRect;
    procedure Listen(Index: Integer);
    procedure Accept(Value: TShortCut);
    procedure Tell(const Text: string; Warning: Boolean = False);
    procedure WMEraseBkgnd(var Msg: TWMEraseBkgnd); message WM_ERASEBKGND;
    procedure WMGetDlgCode(var Msg: TWMGetDlgCode); message WM_GETDLGCODE;
    procedure CMMouseLeave(var Msg: TMessage); message CM_MOUSELEAVE;
    procedure WMKillFocus(var Msg: TWMKillFocus); message WM_KILLFOCUS;
    procedure WMSetFocus(var Msg: TWMSetFocus); message WM_SETFOCUS;
  protected
    procedure Paint; override;
    procedure WndProc(var Message: TMessage); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure Resize; override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure Connect(const Read: TShortcutRead; const Write: TShortcutWrite; const Notice: TShortcutNotice);
    function NeededHeight: Integer;
  end;

function KeyCaps(Value: TShortCut): TArray<string>;

implementation

uses System.SysUtils, System.Math, Vcl.Forms, Winapi.GDIPAPI, Winapi.GDIPOBJ, PlayerLanguage, PremiumParts;

const
  HeadHeight = 40;
  LineHeight = 40;
  CardFoot = 6;
  CardGap = 10;
  Gutter = 14; // the scroll bar beside the cards

function KeyCaps(Value: TShortCut): TArray<string>;
begin
  Result := nil;
  if Value = 0 then Exit;
  if Value and scCtrl <> 0 then Result := Result + ['Ctrl'];
  if Value and scAlt <> 0 then Result := Result + ['Alt'];
  if Value and scShift <> 0 then Result := Result + ['Shift'];
  var Name := ShortCutToText(Value and not (scCtrl or scAlt or scShift));
  // Windows names these after the letter of the current keyboard language.
  case Value and $FF of
    VK_OEM_COMMA: Name := ',';
    VK_OEM_PERIOD: Name := '.';
    VK_OEM_PLUS: Name := '=';
    VK_OEM_MINUS: Name := '-';
    VK_OEM_1: Name := ';';
    VK_OEM_2: Name := '/';
    VK_OEM_3: Name := '`';
    VK_OEM_4: Name := '[';
    VK_OEM_5: Name := '\';
    VK_OEM_6: Name := ']';
    VK_OEM_7: Name := '''';
  end;
  if Name = '' then Name := '#' + IntToStr(Value and $FF);
  Result := Result + [Name];
end;

constructor TShortcutBoard.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := [csCaptureMouse, csClickEvents, csOpaque];
  DoubleBuffered := True;
  TabStop := True;
  FHot := -1; FListening := -1; FGrip := -1;
  FGlide := TTimer.Create(Self);
  FGlide.Enabled := False;
  FGlide.Interval := 10;
  FGlide.OnTimer := GlideTick;
end;

procedure TShortcutBoard.Connect(const Read: TShortcutRead; const Write: TShortcutWrite; const Notice: TShortcutNotice);
begin
  FRead := Read; FWrite := Write; FNotice := Notice;
  Tell('');
end;

procedure TShortcutBoard.Tell(const Text: string; Warning: Boolean);
begin
  if Assigned(FNotice) then FNotice(Text, Warning);
end;

function TShortcutBoard.S(Value: Integer): Integer;
begin Result := MulDiv(Value, CurrentPPI, 96); end;

function TShortcutBoard.CardRect(Group: Integer): TRect;
begin
  var Top := -Round(FOffset);
  for var I := 0 to Group - 1 do
    Inc(Top, S(HeadHeight) + ShortcutGroups[I].Count * S(LineHeight) + S(CardFoot) + S(CardGap));
  Result := Bounds(0, Top, Width - S(Gutter), S(HeadHeight) + ShortcutGroups[Group].Count * S(LineHeight) + S(CardFoot));
  if PlayerIsArabic then Result.Offset(S(Gutter), 0);
end;

function TShortcutBoard.NeededHeight: Integer;
begin
  Result := -S(CardGap);
  for var Group in ShortcutGroups do
    Inc(Result, S(HeadHeight) + Group.Count * S(LineHeight) + S(CardFoot) + S(CardGap));
end;

function TShortcutBoard.ScrollRange: Integer;
begin Result := Max(0, NeededHeight - Height); end;

function TShortcutBoard.ThumbRect: TRect;
begin
  Result := TRect.Empty;
  if ScrollRange = 0 then Exit;
  var Tall := Max(S(36), MulDiv(Height, Height, NeededHeight));
  var Left := Width - S(8);
  if PlayerIsArabic then Left := 0;
  Result := Bounds(Left, Round((Height - Tall) * FOffset / ScrollRange), S(8), Tall);
end;

procedure TShortcutBoard.ScrollTo(Value: Single; AtOnce: Boolean);
begin
  FTarget := EnsureRange(Value, 0, ScrollRange);
  if AtOnce then
  begin
    FGlide.Enabled := False;
    FOffset := FTarget;
    Invalidate;
  end
  else if not FGlide.Enabled then
  begin
    FGlideAt := MotionClock;
    FGlide.Enabled := True;
  end;
end;

procedure TShortcutBoard.GlideTick(Sender: TObject);
begin
  var Now := MotionClock;
  FOffset := FOffset + (FTarget - FOffset) * (1 - Exp(-(Now - FGlideAt) / 55));
  FGlideAt := Now;
  if Abs(FTarget - FOffset) < 0.6 then
  begin
    FOffset := FTarget;
    FGlide.Enabled := False;
  end;
  Invalidate;
end;

procedure TShortcutBoard.ShowRow(Index: Integer);
begin
  var Row := RowRect(Index);
  Row.Offset(0, Round(FOffset)); // its place in the whole list
  var Above := S(6);
  for var Group in ShortcutGroups do if Group.First = Index then Above := S(HeadHeight);
  if Row.Top - Above < FTarget then ScrollTo(Row.Top - Above)
  else if Row.Bottom + S(10) > FTarget + Height then ScrollTo(Row.Bottom + S(10) - Height);
end;

procedure TShortcutBoard.Resize;
begin
  inherited;
  ScrollTo(FTarget, True);
end;

function TShortcutBoard.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean;
begin
  Result := True;
  ScrollTo(FTarget - WheelDelta / WHEEL_DELTA * S(LineHeight) * 2);
end;

function TShortcutBoard.RowRect(Index: Integer): TRect;
begin
  Result := TRect.Empty;
  for var I := 0 to High(ShortcutGroups) do
    if (Index >= ShortcutGroups[I].First) and (Index < ShortcutGroups[I].First + ShortcutGroups[I].Count) then
    begin
      Result := CardRect(I);
      Result := Rect(Result.Left + S(6), Result.Top + S(HeadHeight) + (Index - ShortcutGroups[I].First) * S(LineHeight),
        Result.Right - S(6), 0);
      Result.Height := S(LineHeight);
      Exit;
    end;
end;

// All keys of a row are one soft chip at the far end: Ctrl + Shift + U.
function TShortcutBoard.KeysWidth(Value: TShortCut): Integer;
begin
  Canvas.Font.Assign(Font); Canvas.Font.Name := PlayerUIFont;
  Canvas.Font.Size := 9; Canvas.Font.Style := [];
  var Caps := KeyCaps(Value);
  if Caps = nil then Exit(Canvas.TextWidth(Translate('Unassigned')) + S(4));
  Result := S(24) + S(18) * High(Caps);
  for var Cap in Caps do Inc(Result, Canvas.TextWidth(Cap));
  Result := Max(S(40), Result);
end;

// The small arrow that brings the original keys back, beside the tray.
function TShortcutBoard.ResetRect(Index: Integer): TRect;
begin
  Result := RowRect(Index);
  var Taken := S(12) + S(4);
  if Assigned(FRead) then Inc(Taken, KeysWidth(FRead(Index)));
  if PlayerIsArabic then Result := Rect(Result.Left + Taken, Result.Top, Result.Left + Taken + S(28), Result.Bottom)
  else Result := Rect(Result.Right - Taken - S(28), Result.Top, Result.Right - Taken, Result.Bottom);
end;

function TShortcutBoard.RowAt(X, Y: Integer): Integer;
begin
  for Result := 0 to High(ShortcutActions) do
    if RowRect(Result).Contains(Point(X, Y)) then Exit;
  Result := -1;
end;

procedure TShortcutBoard.Paint;

  procedure Shape(G: TGPGraphics; const R: TRect; Radius: Single; Fill, Edge: TGPColor);
  begin
    var Path := TGPGraphicsPath.Create;
    var Brush := TGPSolidBrush.Create(Fill);
    var Pen := TGPPen.Create(Edge, 1);
    try
      var D: Single := Radius * 2 * CurrentPPI / 96;
      var L: Single := R.Left + 0.5; var T: Single := R.Top + 0.5;
      var Rt: Single := R.Right - 0.5; var B: Single := R.Bottom - 0.5;
      Path.AddArc(L, T, D, D, 180, 90);
      Path.AddArc(Rt - D, T, D, D, 270, 90);
      Path.AddArc(Rt - D, B - D, D, D, 0, 90);
      Path.AddArc(L, B - D, D, D, 90, 90);
      Path.CloseFigure;
      G.FillPath(Brush, Path);
      if GetAlpha(Edge) > 0 then G.DrawPath(Pen, Path);
    finally Pen.Free; Brush.Free; Path.Free; end;
  end;

  procedure Text(const Value: string; R: TRect; Colour: TColor; Align: Cardinal; Points: Integer = 10; Bold: Boolean = False);
  begin
    Canvas.Brush.Style := bsClear;
    Canvas.Font.Size := Points;
    if Bold then Canvas.Font.Style := [fsBold] else Canvas.Font.Style := [];
    Canvas.Font.Color := Colour;
    var Flags := Align or DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS or DT_NOPREFIX;
    if PlayerIsArabic then Flags := Flags or DT_RTLREADING;
    DrawText(Canvas.Handle, PChar(Value), -1, R, Flags);
  end;

  // Side by side from the leading edge, or from the trailing one in Arabic.
  function Mirror(const R, Host: TRect): TRect;
  begin
    Result := R;
    if PlayerIsArabic then
      Result := Rect(Host.Left + Host.Right - R.Right, R.Top, Host.Left + Host.Right - R.Left, R.Bottom);
  end;

var G: TGPGraphics;

  function Start: TGPGraphics;
  begin
    Result := TGPGraphics.Create(Canvas.Handle);
    Result.SetSmoothingMode(SmoothingModeAntiAlias); Result.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    Result.SetPixelOffsetMode(PixelOffsetModeHalf);
  end;

begin
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := DP_COLOR_SURFACE;
  Canvas.FillRect(ClientRect);
  Canvas.Font.Assign(Font);
  Canvas.Font.Name := PlayerUIFont;
  var Near: Cardinal := DT_LEFT;
  if PlayerIsArabic then Near := DT_RIGHT;
  for var I := 0 to High(ShortcutGroups) do
  begin
    var Card := CardRect(I);
    G := Start;
    try Shape(G, Card, 12, MakeGDIColor(DP_COLOR_ELEVATED), CardLine); finally G.Free; end;
    Text(Translate(ShortcutGroups[I].Caption), Rect(Card.Left + S(20), Card.Top + S(4), Card.Right - S(20), Card.Top + S(HeadHeight)),
      DP_COLOR_MUTED, Near, 9, True);
  end;
  for var I := 0 to High(ShortcutActions) do
  begin
    var Row := RowRect(I);
    var Value: TShortCut := 0;
    if Assigned(FRead) then Value := FRead(I);
    var Listening := I = FListening;
    var Chosen := I = FCurrent;
    if (Row.Bottom < 0) or (Row.Top > Height) then Continue;
    var Plate := Row;
    InflateRect(Plate, 0, -S(2));
    G := Start;
    try
      if Listening then Shape(G, Plate, 8, MakeGDIColor(SelectedFill(1)), 0)
      else if Chosen then Shape(G, Plate, 8, MakeGDIColor(SelectedFill(Ord(I = FHot))), 0)
      else if I = FHot then Shape(G, Plate, 8, MakeGDIColor(DP_COLOR_TEXT, 14), 0);
      var IconBox := Mirror(Bounds(Row.Left + S(12), Row.Top, S(20), Row.Height), Row);
      var Ink: TColor := DP_COLOR_MUTED;
      if Listening then Ink := DP_COLOR_ACCENT
      else if Chosen then Ink := DP_COLOR_TEXT;
      DrawUiGlyph(G, ShortcutActions[I].Glyph, (IconBox.Left + IconBox.Right) / 2, (Row.Top + Row.Bottom) / 2,
        S(19), MakeGDIColor(Ink));
      if (I = FHot) and not Listening and (Value <> ShortcutActions[I].Default) then
      begin
        var Box := ResetRect(I);
        Ink := DP_COLOR_MUTED;
        if FHotReset then Ink := DP_COLOR_TEXT;
        DrawUiGlyph(G, ugReset, (Box.Left + Box.Right) / 2, (Row.Top + Row.Bottom) / 2, S(16), MakeGDIColor(Ink));
      end;
    finally G.Free; end;

    // Keys, laid from the far end; always read left to right.
    var Trail := S(12);
    var Wide := KeysWidth(Value);
    var Caps := KeyCaps(Value);
    if Listening then
    begin
      var Ask := Translate('Press the new keys...');
      Canvas.Font.Size := 9; Canvas.Font.Style := [];
      Wide := Canvas.TextWidth(Ask) + S(6);
      Text(Ask, Mirror(Rect(Row.Right - S(14) - Wide, Row.Top, Row.Right - S(14), Row.Bottom), Row), DP_COLOR_ACCENT,
        IfThen(PlayerIsArabic, DT_LEFT, DT_RIGHT), 9);
    end
    else if Caps = nil then
    begin
      Text(Translate('Unassigned'), Mirror(Rect(Row.Right - Trail - Wide, Row.Top, Row.Right - Trail, Row.Bottom), Row),
        DP_COLOR_MUTED, DT_CENTER, 9);
    end
    else
    begin
      var Chip := Mirror(Rect(Row.Right - Trail - Wide, Row.Top + (Row.Height - S(28)) div 2, Row.Right - Trail,
        Row.Top + (Row.Height - S(28)) div 2 + S(28)), Row);
      G := Start;
      try Shape(G, Chip, 8, MakeGDIColor(DP_COLOR_TEXT, 18), 0); finally G.Free; end;
      Canvas.Font.Size := 9; Canvas.Font.Style := [];
      Canvas.Brush.Style := bsClear;
      var Words := S(18) * High(Caps);
      for var Name in Caps do Inc(Words, Canvas.TextWidth(Name));
      var X := Chip.Left + (Chip.Width - Words) div 2;
      for var K := 0 to High(Caps) do
      begin
        if K > 0 then
        begin
          var Between := Rect(X, Chip.Top, X + S(18), Chip.Bottom);
          Canvas.Font.Color := DP_COLOR_MUTED;
          DrawText(Canvas.Handle, '+', 1, Between, DT_CENTER or DT_VCENTER or DT_SINGLELINE);
          Inc(X, S(18));
        end;
        var Place := Rect(X, Chip.Top, X + Canvas.TextWidth(Caps[K]), Chip.Bottom);
        Canvas.Font.Color := DP_COLOR_TEXT;
        DrawText(Canvas.Handle, PChar(Caps[K]), -1, Place, DT_LEFT or DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX or DT_NOCLIP);
        X := Place.Right;
      end;
    end;
    Text(Translate(ShortcutActions[I].Caption), Mirror(Rect(Row.Left + S(44), Row.Top, Row.Right - Trail - Wide - S(10) - S(28) * Ord((I = FHot) and (Value <> ShortcutActions[I].Default)), Row.Bottom), Row),
      DP_COLOR_TEXT, Near);
  end;
  var Thumb := ThumbRect;
  if not Thumb.IsEmpty then
  begin
    var Slim := S(2) * Ord(not (FHotThumb or (FGrip >= 0)));
    InflateRect(Thumb, -S(1) - Slim div 2, 0);
    G := Start;
    try Shape(G, Thumb, Thumb.Width / 2 * 96 / CurrentPPI - 0.5, MakeGDIColor(DP_COLOR_TEXT, 60 + 50 * Ord(FHotThumb or (FGrip >= 0))), 0);
    finally G.Free; end;
  end;
end;

procedure TShortcutBoard.Listen(Index: Integer);
begin
  if FListening = Index then Exit;
  FListening := Index;
  if Index >= 0 then
  begin
    FCurrent := Index;
    Tell(Translate('Esc cancels, Delete removes the shortcut.'));
  end;
  Invalidate;
end;

procedure TShortcutBoard.Accept(Value: TShortCut);
begin
  var Index := FListening;
  if (Index < 0) or not Assigned(FRead) or not Assigned(FWrite) then Exit;
  if Value <> 0 then
    for var I := 0 to High(ShortcutActions) do
      if (I <> Index) and (FRead(I) = Value) then
      begin
        Tell(Translate('Already used by:') + ' ' + Translate(ShortcutActions[I].Caption), True);
        Exit;
      end;
  FWrite(Index, Value);
  Listen(-1);
  Tell('');
end;

// While a row listens every key belongs to it, before menus, buttons or the
// dialog itself see it.
procedure TShortcutBoard.WndProc(var Message: TMessage);
begin
  if FListening >= 0 then
    case Message.Msg of
      CN_KEYDOWN, CN_SYSKEYDOWN:
        begin
          var Key := Word(Message.WParam);
          Message.Result := 1;
          if Key in [VK_SHIFT, VK_CONTROL, VK_MENU, VK_LSHIFT..VK_RMENU, VK_LWIN, VK_RWIN, VK_CAPITAL, VK_NUMLOCK] then Exit;
          var Held := KeyDataToShiftState(Message.LParam);
          if (Key = VK_ESCAPE) and (Held = []) then
          begin Listen(-1); Tell(''); end
          else if (Key in [VK_DELETE, VK_BACK]) and (Held = []) then Accept(0)
          else Accept(ShortCut(Key, Held));
          Exit;
        end;
      CN_CHAR, CN_SYSCHAR, CN_KEYUP:
        begin Message.Result := 1; Exit; end;
    end;
  inherited;
end;

procedure TShortcutBoard.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if FGrip >= 0 then
  begin
    ScrollTo((Y - FGrip) * ScrollRange / Max(1, Height - ThumbRect.Height), True);
    Exit;
  end;
  var OnThumb := ThumbRect.Contains(Point(X, Y));
  if OnThumb <> FHotThumb then begin FHotThumb := OnThumb; Invalidate; end;
  var Hot := RowAt(X, Y);
  var OnReset := (Hot >= 0) and ResetRect(Hot).Contains(Point(X, Y));
  if (Hot = FHot) and (OnReset = FHotReset) then Exit;
  FHot := Hot;
  FHotReset := OnReset;
  if Hot >= 0 then Cursor := crHandPoint else Cursor := crDefault;
  Invalidate;
end;

procedure TShortcutBoard.CMMouseLeave(var Msg: TMessage);
begin
  inherited;
  FHot := -1;
  FHotThumb := False;
  Invalidate;
end;

procedure TShortcutBoard.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if Button <> mbLeft then Exit;
  if CanFocus then SetFocus;
  var Thumb := ThumbRect;
  if not Thumb.IsEmpty and (X >= Thumb.Left) and (X < Thumb.Right) then
  begin
    if Thumb.Contains(Point(X, Y)) then FGrip := Y - Thumb.Top
    else if Y < Thumb.Top then ScrollTo(FTarget - Height * 0.8)
    else ScrollTo(FTarget + Height * 0.8);
    Exit;
  end;
  var Row := RowAt(X, Y);
  if (Row >= 0) and ResetRect(Row).Contains(Point(X, Y)) and Assigned(FRead) and
    (FRead(Row) <> ShortcutActions[Row].Default) then
  begin
    FListening := Row;
    Accept(ShortcutActions[Row].Default);
  end
  else if Row = FListening then begin Listen(-1); Tell(''); end
  else begin Listen(Row); if Row >= 0 then ShowRow(Row); end;
  Invalidate;
end;

procedure TShortcutBoard.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if FGrip < 0 then Exit;
  FGrip := -1;
  Invalidate;
end;

procedure TShortcutBoard.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited;
  case Key of
    VK_UP: FCurrent := Max(0, FCurrent - 1);
    VK_DOWN: FCurrent := Min(High(ShortcutActions), FCurrent + 1);
    VK_HOME: FCurrent := 0;
    VK_END: FCurrent := High(ShortcutActions);
    VK_RETURN, VK_SPACE: Listen(FCurrent);
    VK_DELETE: begin FListening := FCurrent; Accept(0); end;
  else Exit;
  end;
  Key := 0;
  ShowRow(FCurrent);
  Invalidate;
end;

procedure TShortcutBoard.WMKillFocus(var Msg: TWMKillFocus);
begin
  inherited;
  if FListening >= 0 then begin Listen(-1); Tell(''); end;
  Invalidate;
end;

procedure TShortcutBoard.WMSetFocus(var Msg: TWMSetFocus);
begin
  inherited;
  Invalidate;
end;

procedure TShortcutBoard.WMEraseBkgnd(var Msg: TWMEraseBkgnd);
begin Msg.Result := 1; end;

procedure TShortcutBoard.WMGetDlgCode(var Msg: TWMGetDlgCode);
begin
  Msg.Result := DLGC_WANTARROWS;
  if FListening >= 0 then Msg.Result := DLGC_WANTALLKEYS or DLGC_WANTARROWS or DLGC_WANTTAB;
end;

end.
