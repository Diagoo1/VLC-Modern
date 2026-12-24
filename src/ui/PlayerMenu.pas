unit PlayerMenu;

interface

uses PlayerChrome, System.Classes, System.Types, Vcl.Forms, Vcl.Menus;

procedure ShowPlayerMenu(OwnerForm: TForm; Items: TMenuItem; const Position: TPoint; FieldWidth: Integer = 0; OnDismiss: TNotifyEvent = nil; AnchorRight: Boolean = False; AnchorHitRect: PRect = nil);
procedure ClosePlayerMenus;
function PlayerMenuWindow: TForm;
function PlayerMenuShows(Items: TMenuItem): Boolean;
// True right after the press that closed this menu, so a second press on its
// button closes it instead of opening it again.
function PlayerMenuJustClosed(Items: TMenuItem): Boolean;

implementation

uses
  PlayerLanguage,
  Winapi.Windows, Winapi.Messages, Winapi.GDIPAPI, Winapi.GDIPOBJ, System.SysUtils, System.Math,
  System.Generics.Collections, Vcl.Controls, Vcl.Graphics, Vcl.ExtCtrls,
  Vcl.AppEvnts, Winapi.Dwmapi, CurvedControls;

type
  TPlayerPopup = class;
  TMenuController = class(TComponent)
  private
    Events: TApplicationEvents;
    Windows: TList<TPlayerPopup>;
    Retiring: TList<TPlayerPopup>;
    Dismissed: TMenuItem;
    DismissedAt: UInt64;
    procedure AppMessage(var Msg: TMsg; var Handled: Boolean);
    procedure Deactivate(Sender: TObject);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure CloseFrom(Level: Integer);
    procedure FadeAllNow;
  end;

  TPlayerPopup = class(TPlayerWindow)
  private
    Entries: TList<TMenuItem>;
    HoverTimer: TTimer;
    // One picture of the menu goes to the screen together with its place, size
    // and opacity, so there is never a half-drawn or an empty frame.
    FrameTimer: TTimer;
    Box: TRect;              // the menu itself, in screen pixels
    Shade: Integer;          // room around it for the soft shadow
    Content, Surface: Vcl.Graphics.TBitmap;
    MaskAlpha, MaskKeep, MaskEdge: TBytes;
    MaskSize: TSize;
    Opening, Closing: Boolean;
    PhaseAt, GlowAt: Double;
    Opacity, OpacityFrom, Reveal, RevealFrom: Single;
    Words: Single; WordsAt: Double; // the rows of a menu that took the place of another
    Glow: TArray<Single>;
    Selected, First, Level, RowHeight, Padding: Integer;
    SourceItems: TMenuItem;
    Closed: TNotifyEvent;
    IsCombo: Boolean;
    AnchorBounds: TRect;
    ScrollDragging, ScrollHovered: Boolean;
    ScrollGrip: Integer;
    procedure Load(Items: TMenuItem; Position: TPoint; FieldWidth: Integer; OnDismiss: TNotifyEvent; AnchorRight: Boolean);
    procedure BuildMask;
    procedure DrawContent;
    procedure Present;
    procedure Redraw;
    procedure Swap(Items: TMenuItem; Position: TPoint; OnDismiss: TNotifyEvent; AnchorRight: Boolean);
    procedure BeginClose;
    procedure FrameTick(Sender: TObject);
    procedure CMMouseLeave(var Msg: TMessage); message CM_MOUSELEAVE;
    procedure ScrollAt(Y:Integer);
    function Scrolls: Boolean;
    function OnRail(X: Integer): Boolean;
    function ThumbBounds: TPoint;
    procedure HoverTick(Sender: TObject);
    function RowAt(Y: Integer): Integer;
    function RowTop(Index: Integer): Integer;
    function EntryHeight(Index: Integer): Integer;
    procedure SelectRow(Index: Integer);
    procedure ExecuteRow;
    procedure OpenChild;
    procedure Navigate(Key: Word);
  protected
    procedure CreateParams(var Params: TCreateParams); override;
    procedure WndProc(var Message: TMessage); override;
    procedure Paint; override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseDown(Button:TMouseButton; Shift:TShiftState; X,Y:Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean; override;
  public
    constructor CreateMenu(OwnerForm: TForm; Items: TMenuItem; ALevel: Integer; Position: TPoint; FieldWidth: Integer = 0; OnDismiss: TNotifyEvent = nil; AnchorRight: Boolean = False);
    destructor Destroy; override;
  end;

var
  Controller: TMenuController;

function PlayerMenuShows(Items: TMenuItem): Boolean;
begin
  Result := (Controller <> nil) and (Controller.Windows.Count > 0) and
    (Controller.Windows[0].SourceItems = Items);
end;

function PlayerMenuJustClosed(Items: TMenuItem): Boolean;
begin
  Result := (Controller <> nil) and (Controller.Dismissed = Items) and
    (GetTickCount64 - Controller.DismissedAt < 500);
end;

constructor TMenuController.Create(AOwner: TComponent);
begin
  inherited;
  Windows := TList<TPlayerPopup>.Create;
  Retiring := TList<TPlayerPopup>.Create;
  Events := TApplicationEvents.Create(Self);
  Events.OnMessage := AppMessage;
  Events.OnDeactivate := Deactivate;
end;

destructor TMenuController.Destroy;
begin
  while Windows.Count>0 do
  begin
    var Popup:=Windows.Last; Windows.Delete(Windows.Count-1);
    Popup.Closed:=nil; Popup.Free;
  end;
  while Retiring.Count>0 do Retiring.Last.Free;
  FreeAndNil(Retiring);
  FreeAndNil(Windows);
  if Controller=Self then Controller:=nil;
  inherited;
end;

procedure TMenuController.CloseFrom(Level: Integer);
begin
  while Windows.Count > Level do
  begin
    var Popup := Windows.Last;
    Windows.Delete(Windows.Count - 1);

    if Assigned(Popup.Closed) then begin var Callback:=Popup.Closed; Popup.Closed:=nil; Callback(Popup); end;
    Popup.HoverTimer.Enabled := False;
    Retiring.Add(Popup);
    Popup.BeginClose;
  end;
  if (Level = 0) and Assigned(Application.MainForm) and Application.MainForm.Enabled then
  begin
    var ForegroundProcess: DWORD;
    GetWindowThreadProcessId(GetForegroundWindow, @ForegroundProcess);
    if ForegroundProcess = GetCurrentProcessId then
      Winapi.Windows.SetFocus(Application.MainForm.Handle);
  end;
end;

// A chosen command may keep the window busy: the menus fade out completely
// before it starts, so they can never freeze half way.
procedure TMenuController.FadeAllNow;
const FadeMs = 70;
begin
  if Windows.Count = 0 then Exit;
  var Started := MotionClock;
  repeat
    var Part := Min(1.0, (MotionClock - Started) / FadeMs);
    for var Popup in Windows do
    begin
      Popup.FrameTimer.Enabled := False;
      Popup.Opening := False;
      Popup.Opacity := 1 - Part;
      Popup.Present;
    end;
    if Part >= 1 then Break;
    Sleep(8);
  until False;
  for var Popup in Windows do ShowWindow(Popup.Handle, SW_HIDE);
end;

procedure TMenuController.Deactivate(Sender: TObject);
begin
  CloseFrom(0);
end;

procedure TMenuController.AppMessage(var Msg: TMsg; var Handled: Boolean);
begin
  if Windows.Count = 0 then Exit;
  if Msg.message = WM_MOUSEWHEEL then
  begin
    Windows.Last.DoMouseWheel([], SmallInt(HIWORD(Msg.wParam)), Msg.pt);
    Handled := True;
  end
  else if (Msg.message = WM_MOUSEMOVE) and Windows[0].IsCombo then
  begin
    // Nothing behind an open list lights up or changes the pointer.
    Handled := GetAncestor(Msg.hwnd, GA_ROOT) <> Windows[0].Handle;
    if Handled then SetCursor(Screen.Cursors[crArrow]);
  end
  else if Msg.message = WM_KEYDOWN then
  begin
    Windows.Last.Navigate(Word(Msg.wParam));
    Handled := True;
  end
  else if (Msg.message = WM_LBUTTONDOWN) or (Msg.message = WM_RBUTTONDOWN) or
    (Msg.message = WM_NCLBUTTONDOWN) or (Msg.message = WM_MBUTTONDOWN) or
    (Msg.message = WM_NCRBUTTONDOWN) or (Msg.message = WM_NCMBUTTONDOWN) then
  begin
    var Root := Windows[0];
    if Root.IsCombo and (Msg.hwnd=HWND(Root.SourceItems.Tag)) and
      (Root.AnchorBounds.IsEmpty or PtInRect(Root.AnchorBounds,Msg.pt)) then Exit;
    for var Popup in Windows do
      if GetAncestor(Msg.hwnd, GA_ROOT) = Popup.Handle then Exit;
    Dismissed := nil;
    if (Msg.message = WM_LBUTTONDOWN) and not Root.IsCombo then
    begin Dismissed := Root.SourceItems; DismissedAt := GetTickCount64; end;
    // A press beside an open list only closes it; nothing behind it is pressed.
    if Root.IsCombo then Handled := True;
    CloseFrom(0);
  end;
end;

procedure TPlayerPopup.CreateParams(var Params: TCreateParams);
begin
  inherited;
  Params.ExStyle := Params.ExStyle or WS_EX_NOACTIVATE or WS_EX_TOOLWINDOW;
end;

procedure TPlayerPopup.WndProc(var Message: TMessage);
begin
  case Message.Msg of
    WM_NCHITTEST:
      begin
        // The shadow belongs to whatever is under it.
        Message.Result := HTTRANSPARENT;
        var Area := Box;
        // A list that scrolls also answers a little beside its bar: a near
        // miss used to fall on the button under the list.
        if Scrolls then
          if PlayerIsArabic then Dec(Area.Left, Shade) else Inc(Area.Right, Shade);
        if not Closing and PtInRect(Area, SmallPointToPoint(TWMNCHitTest(Message).Pos)) then
          Message.Result := HTCLIENT;
        Exit;
      end;
    WM_ERASEBKGND: begin Message.Result := 1; Exit; end;
  end;
  inherited;
end;

constructor TPlayerPopup.CreateMenu(OwnerForm: TForm; Items: TMenuItem; ALevel: Integer; Position: TPoint; FieldWidth: Integer; OnDismiss: TNotifyEvent; AnchorRight: Boolean);
begin
  inherited CreateNew(OwnerForm);
  BorderStyle := bsNone;
  StyleElements := [];
  Color := DP_COLOR_SURFACE;
  Font.Name := PlayerUIFont;
  Font.Size := 10;
  Font.Color := DP_COLOR_TEXT;
  Font.Quality := fqClearType;
  DoubleBuffered := False;
  PopupMode := pmExplicit;
  // Component ownership already bounds the popup lifetime. Avoid VCL popup
  // parenting: its teardown can recreate an owner whose form fields are gone.
  PopupParent := nil;
  Level := ALevel;
  Entries := TList<TMenuItem>.Create;
  Content := Vcl.Graphics.TBitmap.Create; Content.PixelFormat := pf32bit;
  Surface := Vcl.Graphics.TBitmap.Create; Surface.PixelFormat := pf32bit;
  RowHeight := MulDiv(32, CurrentPPI, 96);
  Padding := MulDiv(8, CurrentPPI, 96);
  Shade := MulDiv(14, CurrentPPI, 96);
  HoverTimer := TTimer.Create(Self);
  HoverTimer.Enabled := False;
  HoverTimer.Interval := 160;
  HoverTimer.OnTimer := HoverTick;
  FrameTimer := TTimer.Create(Self);
  FrameTimer.Enabled := False;
  FrameTimer.Interval := 10;
  FrameTimer.OnTimer := FrameTick;
  Load(Items, Position, FieldWidth, OnDismiss, AnchorRight);
  Controller.Windows.Add(Self);
  // The picture carries its own corners, edge and shadow, on every Windows.
  var Off: BOOL := True; var Square: Integer := 1; var NoEdge: DWORD := $FFFFFFFE;
  DwmSetWindowAttribute(Handle, DWMWA_TRANSITIONS_FORCEDISABLED, @Off, SizeOf(Off));
  DwmSetWindowAttribute(Handle, 33, @Square, SizeOf(Square));
  DwmSetWindowAttribute(Handle, 34, @NoEdge, SizeOf(NoEdge));
  SetWindowLong(Handle, GWL_EXSTYLE, GetWindowLong(Handle, GWL_EXSTYLE) or WS_EX_LAYERED);
  SetWindowPos(Handle, HWND_TOPMOST, Box.Left - Shade, Box.Top - Shade, Box.Width + 2 * Shade,
    Box.Height + 2 * Shade, SWP_NOACTIVATE);
  DrawContent;
  Opening := True;
  Opacity := 0; OpacityFrom := 0; Reveal := 0; RevealFrom := 0; Words := 1;
  Present;
  ShowWindow(Handle, SW_SHOWNOACTIVATE);
  PhaseAt := MotionClock;
  FrameTimer.Enabled := True;
end;

// Takes the items and finds the place for them.
procedure TPlayerPopup.Load(Items: TMenuItem; Position: TPoint; FieldWidth: Integer; OnDismiss: TNotifyEvent; AnchorRight: Boolean);
begin
  SourceItems := Items;
  Closed := OnDismiss; IsCombo := FieldWidth > 0;
  Selected := -1; First := 0;
  HoverTimer.Enabled := False;
  Entries.Clear;
  Content.Canvas.Font.Assign(Font);
  var MenuWidth := MulDiv(220, CurrentPPI, 96);
  var TotalHeight := Padding * 2;
  for var I := 0 to Items.Count - 1 do
    if Items[I].Visible then
    begin
      Entries.Add(Items[I]);
      Inc(TotalHeight, EntryHeight(Entries.Count - 1));
      MenuWidth := Max(MenuWidth, Content.Canvas.TextWidth(Translate(StripHotkey(Items[I].Caption))) +
        Content.Canvas.TextWidth(ShortCutToText(Items[I].ShortCut)) + Padding * 10);
    end;
  Glow := nil;
  SetLength(Glow, Entries.Count);
  var Work := Screen.MonitorFromPoint(Position).WorkareaRect;
  if FieldWidth > 0 then MenuWidth := FieldWidth;
  if AnchorRight then Dec(Position.X, MenuWidth);
  MenuWidth := Min(MenuWidth, Work.Width - Padding * 2);
  if IsCombo then TotalHeight := Min(TotalHeight, RowHeight * 8 + Padding * 2);
  TotalHeight := Min(TotalHeight, Work.Height - Padding * 2);
  if (Level > 0) and (Controller.Windows.Count >= Level) then
  begin
    var Host := Controller.Windows[Level - 1].Box;
    if PlayerIsArabic then
    begin
      Position.X := Host.Left - MenuWidth + Padding;
      if Position.X < Work.Left then Position.X := Host.Right - Padding;
    end;
    if Position.X + MenuWidth > Work.Right then Position.X := Host.Left - MenuWidth + Padding;
  end
  else if Position.X + MenuWidth > Work.Right then Position.X := Work.Right - MenuWidth - Padding;
  Position.X := EnsureRange(Position.X, Work.Left + Padding, Max(Work.Left + Padding, Work.Right - MenuWidth - Padding));
  Position.Y := EnsureRange(Position.Y, Work.Top + Padding, Max(Work.Top + Padding, Work.Bottom - TotalHeight - Padding));
  Box := Bounds(Position.X, Position.Y, MenuWidth, TotalHeight);
end;

// Another menu in the same window: one frame shows the old one, the next frame
// shows the new one in its place.
procedure TPlayerPopup.Swap(Items: TMenuItem; Position: TPoint; OnDismiss: TNotifyEvent; AnchorRight: Boolean);
begin
  if Assigned(Closed) then begin var Callback := Closed; Closed := nil; Callback(Self); end;
  Load(Items, Position, 0, OnDismiss, AnchorRight);
  AnchorBounds := TRect.Empty;
  ScrollDragging := False; ScrollHovered := False;
  // The frame stands in its new place at once and only the words come up in
  // it: nothing unrolls, moves or blinks.
  Opening := False;
  Opacity := 1; Reveal := 1;
  Words := 0.5; WordsAt := MotionClock;
  Redraw;
  FrameTimer.Enabled := True;
end;

destructor TPlayerPopup.Destroy;
begin
  Closed:=nil;
  if HoverTimer<>nil then HoverTimer.Enabled:=False;
  if FrameTimer<>nil then FrameTimer.Enabled:=False;
  if (Controller<>nil) and (Controller.Windows<>nil) then Controller.Windows.Remove(Self);
  if (Controller<>nil) and (Controller.Retiring<>nil) then Controller.Retiring.Remove(Self);
  Entries.Free;
  Content.Free;
  Surface.Free;
  inherited;
end;

procedure TPlayerPopup.BeginClose;
begin
  Closing := True; Opening := False;
  HoverTimer.Enabled := False;
  // A menu on its way out no longer takes the mouse.
  SetWindowLong(Handle, GWL_EXSTYLE, GetWindowLong(Handle, GWL_EXSTYLE) or WS_EX_TRANSPARENT);
  OpacityFrom := Opacity; RevealFrom := Reveal;
  PhaseAt := MotionClock;
  FrameTimer.Enabled := True;
end;

procedure TPlayerPopup.FrameTick(Sender: TObject);
const OpenMs = 140; FadeInMs = 90; CloseMs = 90; WordsMs = 110; GlowInMs = 60;
begin
  var Now := MotionClock;
  var Changed := False;
  if Opening then
  begin
    var T := Now - PhaseAt;
    Opacity := Min(1.0, OpacityFrom + T / FadeInMs);
    Reveal := RevealFrom + (1 - RevealFrom) * MotionCurve(T / OpenMs);
    Changed := True;
    if T >= OpenMs then begin Opening := False; Opacity := 1; Reveal := 1; end;
  end
  else if Closing then
  begin
    var T := Min(1.0, (Now - PhaseAt) / CloseMs);
    Opacity := OpacityFrom * (1 - T);
    if T >= 1 then
    begin
      FrameTimer.Enabled := False;
      ShowWindow(Handle, SW_HIDE);
      if (Controller <> nil) and (Controller.Retiring <> nil) then Controller.Retiring.Remove(Self);
      Release;
      Exit;
    end;
    Changed := True;
  end;
  if Words < 1 then
  begin
    Words := Min(1.0, 0.5 + 0.5 * MotionCurve((Now - WordsAt) / WordsMs));
    if Now - WordsAt >= WordsMs then Words := 1;
    Changed := True;
  end;
  // One marked row at a time: the highlight leaves at once with the pointer, so
  // a quick move over the menu leaves no trail behind it.
  var Passed := EnsureRange(Now - GlowAt, 0, 60);
  GlowAt := Now;
  var Lit := False;
  if not Closing then
    for var I := 0 to High(Glow) do
    begin
      var Target: Single := Ord((I = Selected) and Entries[I].Enabled);
      if Glow[I] = Target then Continue;
      if Target > Glow[I] then Glow[I] := Min(1.0, Glow[I] + Passed / GlowInMs)
      else Glow[I] := 0;
      Lit := True;
    end;
  if Lit then DrawContent;
  if Lit or Changed then Present;
  FrameTimer.Enabled := Opening or Closing or Lit or (Words < 1);
end;

procedure TPlayerPopup.Redraw;
begin
  if Closing then Exit;
  DrawContent;
  Present;
end;

// Corners, one-pixel edge and shadow, worked out once per size.
procedure TPlayerPopup.BuildMask;
begin
  var W := Box.Width + 2 * Shade; var H := Box.Height + 2 * Shade;
  if (MaskSize.cx = W) and (MaskSize.cy = H) then Exit;
  MaskSize.cx := W; MaskSize.cy := H;
  SetLength(MaskAlpha, W * H); SetLength(MaskKeep, W * H); SetLength(MaskEdge, W * H);
  var Radius: Single := 8 * CurrentPPI / 96;
  var Line: Single := Max(1, CurrentPPI div 96);
  var Drop: Single := 3 * CurrentPPI / 96;
  var Strength: Single := 0.42;
  if PlayerLightTheme then Strength := 0.2;
  var HalfW: Single := Box.Width / 2; var HalfH: Single := Box.Height / 2;
  var Deep := Ceil(Radius) + 2;
  // Distance to the rounded outline; negative inside.
  var Distance: TFunc<Single, Single, Single> :=
    function(X, Y: Single): Single
    begin
      var DX := Abs(X) - HalfW + Radius; var DY := Abs(Y) - HalfH + Radius;
      Result := Min(Max(DX, DY), 0) - Radius;
      if (DX > 0) and (DY > 0) then Result := Sqrt(DX * DX + DY * DY) - Radius
      else Result := Max(DX, DY) - Radius;
    end;
  for var Y := 0 to H - 1 do
    for var X := 0 to W - 1 do
    begin
      var N := Y * W + X;
      if (X >= Shade + Deep) and (X < W - Shade - Deep) and (Y >= Shade + Deep) and (Y < H - Shade - Deep) then
      begin MaskAlpha[N] := 255; MaskKeep[N] := 255; MaskEdge[N] := 0; Continue; end;
      var PX := X + 0.5 - W / 2; var PY := Y + 0.5 - H / 2;
      var D := Distance(PX, PY);
      var Whole := EnsureRange(0.5 - D, 0.0, 1.0);
      var Inner := EnsureRange(0.5 - D - Line, 0.0, 1.0);
      var Far := EnsureRange(1 - Distance(PX, PY - Drop) / (Shade - Drop), 0.0, 1.0);
      var Dark := Strength * Far * Far * Far;
      MaskKeep[N] := Round(255 * Inner);
      MaskEdge[N] := Round(255 * (Whole - Inner));
      MaskAlpha[N] := Round(255 * (Whole + (1 - Whole) * Dark));
    end;
end;

// Puts the current picture on the screen in one step.
procedure TPlayerPopup.Present;
begin
  if not HandleAllocated then Exit;
  BuildMask;
  var W := MaskSize.cx; var FullH := MaskSize.cy;
  if (Surface.Width <> W) or (Surface.Height <> FullH) then Surface.SetSize(W, FullH);
  var Edge := ColorToRGB(DP_COLOR_BORDER);
  var EB := GetBValue(Edge); var EG := GetGValue(Edge); var ER := GetRValue(Edge);
  var Ground := ColorToRGB(DP_COLOR_SURFACE);
  var GB := GetBValue(Ground); var GG := GetGValue(Ground); var GR := GetRValue(Ground);
  var Shown := Round(256 * EnsureRange(Words, 0.0, 1.0));
  GdiFlush;
  for var Y := 0 to FullH - 1 do
  begin
    var Dest := PByte(Surface.ScanLine[Y]);
    var SourceY := Y - Shade;
    var Source: PByte := nil;
    if (SourceY >= 0) and (SourceY < Box.Height) then Source := PByte(Content.ScanLine[SourceY]);
    var N := Y * W;
    for var X := 0 to W - 1 do
    begin
      var Alpha := MaskAlpha[N];
      if (Alpha = 255) and (MaskKeep[N] = 255) and (Source <> nil) then
      begin
        var From := Source + (X - Shade) * 4;
        if Shown = 256 then PCardinal(Dest)^ := PCardinal(From)^ or $FF000000
        else
        begin
          Dest[0] := GB + (From[0] - GB) * Shown div 256;
          Dest[1] := GG + (From[1] - GG) * Shown div 256;
          Dest[2] := GR + (From[2] - GR) * Shown div 256;
          Dest[3] := 255;
        end;
      end
      else
      begin
        var B := 0; var G := 0; var R := 0;
        var Keep := MaskKeep[N];
        if (Keep > 0) and (Source <> nil) then
        begin
          var From := Source + (X - Shade) * 4;
          B := From[0] * Keep; G := From[1] * Keep; R := From[2] * Keep;
        end;
        var Rim := MaskEdge[N];
        Dest[0] := (B + EB * Rim) div 255;
        Dest[1] := (G + EG * Rim) div 255;
        Dest[2] := (R + ER * Rim) div 255;
        Dest[3] := Alpha;
      end;
      Inc(Dest, 4); Inc(N);
    end;
  end;
  // Opening settles down the last few pixels while it fades in.
  var Rise := Round(MulDiv(6, CurrentPPI, 96) * (1 - EnsureRange(Reveal, 0.0, 1.0)));
  var Place := Point(Box.Left - Shade, Box.Top - Shade - Rise);
  var Size: TSize; Size.cx := W; Size.cy := FullH;
  var Origin := Point(0, 0);
  var Blend: TBlendFunction;
  Blend.BlendOp := AC_SRC_OVER; Blend.BlendFlags := 0;
  Blend.SourceConstantAlpha := Round(255 * EnsureRange(Opacity, 0.0, 1.0));
  Blend.AlphaFormat := AC_SRC_ALPHA;
  UpdateLayeredWindow(Handle, 0, @Place, @Size, Surface.Canvas.Handle, @Origin, 0, @Blend, ULW_ALPHA);
end;

function TPlayerPopup.EntryHeight(Index: Integer): Integer;
begin
  if Entries[Index].Caption = '-' then Result := Padding else Result := RowHeight;
end;

function TPlayerPopup.RowTop(Index: Integer): Integer;
begin
  Result := Padding;
  for var I := First to Index - 1 do Inc(Result, EntryHeight(I));
end;

function TPlayerPopup.RowAt(Y: Integer): Integer;
var
  Top: Integer;
begin
  Result := -1;
  Top := Padding;
  for var I := First to Entries.Count - 1 do
  begin
    if (Y >= Top) and (Y < Top + EntryHeight(I)) then Exit(I);
    Inc(Top, EntryHeight(I));
    if Top >= Box.Height then Break;
  end;
end;

// Only a request to print the window comes here; the screen gets Present.
procedure TPlayerPopup.Paint;
begin
  if Surface <> nil then Canvas.Draw(0, 0, Surface);
end;

procedure TPlayerPopup.DrawContent;
var
  R, TextRect: TRect;
  Item: TMenuItem;
  Caption, Shortcut: string;
begin
  if (Content.Width <> Box.Width) or (Content.Height <> Box.Height) then Content.SetSize(Box.Width, Box.Height);
  var Canvas := Content.Canvas;
  var ClientWidth := Box.Width; var ClientHeight := Box.Height;
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := DP_COLOR_SURFACE;
  Canvas.FillRect(Rect(0, 0, ClientWidth, ClientHeight));
  Canvas.Font.Assign(Font);
  for var I := First to Entries.Count - 1 do
  begin
    R := Rect(Padding div 2, RowTop(I), ClientWidth - Padding div 2, RowTop(I) + EntryHeight(I));
    if R.Top >= ClientHeight then Break;
    Item := Entries[I];
    if Item.Caption = '-' then
    begin
      Canvas.Pen.Color := DP_COLOR_BORDER;
      Canvas.MoveTo(Padding * 2, R.Top + Padding div 2);
      Canvas.LineTo(ClientWidth - Padding * 2, R.Top + Padding div 2);
      Continue;
    end;
    Canvas.Brush.Style := bsSolid;
    var Lit: Single := 0;
    if I <= High(Glow) then Lit := Glow[I];
    if Lit > 0 then
    begin
      var Pill := TGPGraphics.Create(Canvas.Handle);
      var Shape := TGPGraphicsPath.Create;
      var Fill := TGPSolidBrush.Create(MakeGDIColor(MixColor(DP_COLOR_SURFACE, DP_COLOR_HOVER, MotionCurve(Lit))));
      try
        Pill.SetSmoothingMode(SmoothingModeAntiAlias); Pill.SetSmoothingMode(SmoothingModeAntiAlias8x8);
        Pill.SetPixelOffsetMode(PixelOffsetModeHalf);
        var D: Single := 10 * CurrentPPI / 96;
        var Air: Single := 2 * CurrentPPI / 96;
        Shape.AddArc(R.Left, R.Top + Air, D, D, 180, 90);
        Shape.AddArc(R.Right - D, R.Top + Air, D, D, 270, 90);
        Shape.AddArc(R.Right - D, R.Bottom - Air - D, D, D, 0, 90);
        Shape.AddArc(R.Left, R.Bottom - Air - D, D, D, 90, 90);
        Shape.CloseFigure;
        Pill.FillPath(Fill, Shape);
      finally Fill.Free; Shape.Free; Pill.Free; end;
    end;
    Canvas.Brush.Style := bsClear;
    if Item.Enabled then Canvas.Font.Color := DP_COLOR_TEXT else Canvas.Font.Color := DP_COLOR_SCROLL;
    TextRect := Rect(Padding * 4, R.Top, ClientWidth - Padding * 3, R.Bottom);
    Caption := Translate(StripHotkey(Item.Caption));
    Shortcut := ShortCutToText(Item.ShortCut);
    var CaptionFlags := DT_SINGLELINE or DT_VCENTER or DT_END_ELLIPSIS or DT_NOPREFIX; // caption is already hotkey-stripped
    if PlayerIsArabic then
    begin
      CaptionFlags := CaptionFlags or Integer(ReadingOrder(Caption)) or DT_RIGHT;
      if Shortcut <> '' then Inc(TextRect.Left, Canvas.TextWidth(Shortcut) + Padding * 2);
    end
    else if Shortcut <> '' then Dec(TextRect.Right, Canvas.TextWidth(Shortcut) + Padding * 2);
    DrawText(Canvas.Handle, PChar(Caption), Length(Caption), TextRect, CaptionFlags);
    if Shortcut <> '' then
    begin
      Canvas.Font.Color := DP_COLOR_MUTED;
      TextRect := Rect(Padding * 4, R.Top, ClientWidth - Padding * 3, R.Bottom);
      var ShortcutFlags := DT_SINGLELINE or DT_VCENTER;
      if not PlayerIsArabic then ShortcutFlags := ShortcutFlags or DT_RIGHT;
      DrawText(Canvas.Handle, PChar(Shortcut), Length(Shortcut), TextRect, ShortcutFlags);
    end;
    Canvas.Pen.Color := DP_COLOR_MUTED;
    Canvas.Pen.Width := Max(1, CurrentPPI div 96);
    if Item.Count > 0 then
    begin
      // Antialiased, DPI-scaled chevron (the old 3 px GDI tick looked broken);
      // brighter on the hovered row, mirrored for Arabic.
      var G := TGPGraphics.Create(Canvas.Handle);
      try
        G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
        var Unit_ := CurrentPPI / 96;
        var ArrowColor := MixColor(DP_COLOR_MUTED, DP_COLOR_TEXT, Lit);
        var PenArrow := TGPPen.Create(MakeGDIColor(ArrowColor), 1.6 * Unit_);
        try
          PenArrow.SetStartCap(LineCapRound);
          PenArrow.SetEndCap(LineCapRound);
          PenArrow.SetLineJoin(LineJoinRound);
          var Direction: Single := 1;
          var AX := Single(ClientWidth - Padding * 3);
          if PlayerIsArabic then begin AX := Single(Padding * 3); Direction := -1; end;
          var AY := Single(R.Top + RowHeight div 2);
          var Half := 4.0 * Unit_;
          var Depth := 2.5 * Unit_;
          G.DrawLine(PenArrow, AX - Depth * Direction, AY - Half, AX + Depth * Direction, AY);
          G.DrawLine(PenArrow, AX + Depth * Direction, AY, AX - Depth * Direction, AY + Half);
        finally
          PenArrow.Free;
        end;
      finally
        G.Free;
      end;
    end;
    if Item.Checked then
    begin
      var G := TGPGraphics.Create(Canvas.Handle);
      try
        G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
        var PenCheck := TGPPen.Create(MakeGDIColor(DP_COLOR_ACCENT), 2.2);
        try
          PenCheck.SetStartCap(LineCapRound);
          PenCheck.SetEndCap(LineCapRound);
          PenCheck.SetLineJoin(LineJoinRound);
          var CX := Single(Padding * 2);
          if PlayerIsArabic then CX := ClientWidth - CX;
          var CY := Single(R.Top + RowHeight div 2);
          G.DrawLine(PenCheck, CX - 4.5, CY + 0.5, CX - 1.0, CY + 4.0);
          G.DrawLine(PenCheck, CX - 1.0, CY + 4.0, CX + 5.5, CY - 3.5);
        finally
          PenCheck.Free;
        end;
      finally
        G.Free;
      end;
    end;
  end;
  Canvas.Brush.Style := bsSolid;
  if Scrolls then
  begin
    var Thumb := ThumbBounds;
    var Tone := DP_COLOR_SCROLL;
    if ScrollDragging then Tone := DP_COLOR_TEXT
    else if ScrollHovered then Tone := DP_COLOR_MUTED;
    var ThumbW: Single := IfThen(ScrollDragging or ScrollHovered, 8, 5) * CurrentPPI / 96;
    var Middle: Single := ClientWidth - 10 * CurrentPPI / 96;
    if PlayerIsArabic then Middle := ClientWidth - Middle;
    var Pill := TGPGraphics.Create(Canvas.Handle);
    var Shape := TGPGraphicsPath.Create;
    var Fill := TGPSolidBrush.Create(MakeGDIColor(Tone));
    try
      Pill.SetSmoothingMode(SmoothingModeAntiAlias); Pill.SetSmoothingMode(SmoothingModeAntiAlias8x8);
      Pill.SetPixelOffsetMode(PixelOffsetModeHalf);
      Shape.AddArc(Middle - ThumbW / 2, Thumb.X, ThumbW, ThumbW, 180, 180);
      Shape.AddArc(Middle - ThumbW / 2, Thumb.X + Thumb.Y - ThumbW, ThumbW, ThumbW, 0, 180);
      Shape.CloseFigure;
      Pill.FillPath(Fill, Shape);
    finally Fill.Free; Shape.Free; Pill.Free; end;
  end;
end;

procedure TPlayerPopup.SelectRow(Index: Integer);
begin
  if Selected = Index then Exit;
  Selected := Index;
  // An open submenu stays until the pointer settles on another row, so a
  // diagonal move into it does not close it.
  HoverTimer.Enabled := False;
  HoverTimer.Enabled := (Controller.Windows.Count > Level + 1) or
    ((Selected >= 0) and Entries[Selected].Enabled and (Entries[Selected].Count > 0));
  if not FrameTimer.Enabled then GlowAt := MotionClock;
  FrameTimer.Enabled := True;
end;

procedure TPlayerPopup.CMMouseLeave(var Msg: TMessage);
begin
  inherited;
  if not Closing and not IsCombo and (Controller <> nil) and (Controller.Windows.Count = Level + 1) then SelectRow(-1);
end;

function TPlayerPopup.Scrolls: Boolean;
begin
  Result := IsCombo and (Entries.Count * RowHeight > Box.Height - Padding * 2);
end;

function TPlayerPopup.OnRail(X: Integer): Boolean;
begin
  var Zone := MulDiv(24, CurrentPPI, 96);
  Result := Scrolls and ((not PlayerIsArabic and (X >= Box.Width - Zone)) or (PlayerIsArabic and (X <= Zone)));
end;

// X: its top, Y: its height.
function TPlayerPopup.ThumbBounds: TPoint;
begin
  var Visible := Max(1, (Box.Height - Padding * 2) div RowHeight);
  var Rail := Box.Height - Padding * 2;
  Result.Y := Max(MulDiv(36, CurrentPPI, 96), Rail * Visible div Entries.Count);
  Result.X := Padding + (Rail - Result.Y) * First div Max(1, Entries.Count - Visible);
end;

procedure TPlayerPopup.ScrollAt(Y:Integer);
begin
  var Visible := Max(1, (Box.Height - Padding * 2) div RowHeight);
  var Room := Max(1, Box.Height - Padding * 2 - ThumbBounds.Y);
  var Next := EnsureRange(Round((Y - ScrollGrip - Padding) / Room * (Entries.Count - Visible)), 0, Max(0, Entries.Count - Visible));
  if Next = First then Exit;
  First := Next;
  SelectRow(-1);
  Redraw;
end;

procedure TPlayerPopup.MouseDown(Button:TMouseButton; Shift:TShiftState; X,Y:Integer);
begin
  Dec(X, Shade); Dec(Y, Shade);
  inherited;
  if (Button=mbLeft) and OnRail(X) then
  begin
    ScrollDragging := True;
    MouseCapture := True;
    // Held where it was taken; a press beside it brings it to the pointer.
    var Thumb := ThumbBounds;
    ScrollGrip := Y - Thumb.X;
    if (ScrollGrip < 0) or (ScrollGrip > Thumb.Y) then ScrollGrip := Thumb.Y div 2;
    ScrollAt(Y);
    Redraw;
  end;
end;

procedure TPlayerPopup.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  Dec(X, Shade); Dec(Y, Shade);
  var NextHover := OnRail(X);
  if NextHover <> ScrollHovered then
  begin
    ScrollHovered := NextHover;
    Redraw;
  end;
  inherited;
  if ScrollDragging then begin ScrollAt(Y); Exit; end;
  // The pointer reached this submenu: its own row stays the marked one.
  if (Level > 0) and (Controller.Windows.Count > Level) then
  begin
    var Host := Controller.Windows[Level - 1];
    Host.SelectRow(Host.Entries.IndexOf(SourceItems));
    Host.HoverTimer.Enabled := False;
  end;
  if ScrollHovered then SelectRow(-1) else SelectRow(RowAt(Y));
end;

procedure TPlayerPopup.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  Dec(X, Shade); Dec(Y, Shade);
  inherited;
  if ScrollDragging then begin ScrollDragging:=False; MouseCapture:=False; Redraw; Exit; end;
  if (Button = mbLeft) and not OnRail(X) then
  begin
    SelectRow(RowAt(Y));
    ExecuteRow;
  end;
end;

procedure TPlayerPopup.ExecuteRow;
var
  Item: TMenuItem;
begin
  if Selected < 0 then Exit;
  Item := Entries[Selected];
  if not Item.Enabled or (Item.Caption = '-') then Exit;
  if Item.Count > 0 then OpenChild
  else
  begin
    Controller.FadeAllNow;
    ClosePlayerMenus;
    Item.Click;
  end;
end;

procedure TPlayerPopup.OpenChild;
begin
  HoverTimer.Enabled := False;
  if (Selected < 0) or (Entries[Selected].Count = 0) then Exit;
  if (Controller.Windows.Count > Level + 1) and
     (Controller.Windows[Level + 1].SourceItems = Entries[Selected]) then Exit;
  // VCL parity: a parent's OnClick runs as its submenu opens, so dynamic
  // submenus (Renderer) are rebuilt with current entries every time.
  var Item := Entries[Selected];
  var Row := Selected;
  if Assigned(Item.OnClick) then
  begin
    Item.Click;
    // The handler may open a window and close every menu (this one included).
    if (Controller = nil) or not Controller.Windows.Contains(Self) or
       (Row >= Entries.Count) or (Entries[Row] <> Item) then Exit;
  end;
  if Item.Count = 0 then begin Controller.CloseFrom(Level + 1); Exit; end;
  var Beside := Point(Box.Right - Padding, Box.Top + RowTop(Row) - Padding);
  Controller.CloseFrom(Level + 2);
  if Controller.Windows.Count > Level + 1 then Controller.Windows[Level + 1].Swap(Item, Beside, nil, False)
  else TPlayerPopup.CreateMenu(TForm(PopupParent), Item, Level + 1, Beside);
end;

procedure TPlayerPopup.HoverTick(Sender: TObject);
begin
  HoverTimer.Enabled := False;
  if (Selected >= 0) and Entries[Selected].Enabled and (Entries[Selected].Count > 0) then OpenChild
  else Controller.CloseFrom(Level + 1);
end;

procedure TPlayerPopup.Navigate(Key: Word);
var
  Index, Step: Integer;
begin
  if Entries.Count = 0 then Exit;
  case Key of
    VK_ESCAPE: ClosePlayerMenus;
    VK_RETURN, VK_SPACE: ExecuteRow;
    VK_RIGHT: if not PlayerIsArabic then OpenChild else if Level > 0 then Controller.CloseFrom(Level);
    VK_LEFT: if PlayerIsArabic then OpenChild else if Level > 0 then Controller.CloseFrom(Level);
    VK_HOME,VK_END:
      begin
        if Key=VK_HOME then Index:=0 else Index:=Entries.Count-1;
        SelectRow(Index);
        HoverTimer.Enabled := False; // with the keys a submenu opens on request
        if Key=VK_HOME then First:=0 else First:=Max(0,Entries.Count-Max(1,(Box.Height-Padding*2) div RowHeight));
        Redraw;
      end;
    VK_DOWN, VK_UP:
      begin
        Step := 1;
        if Key = VK_UP then Step := -1;
        Index := Selected;
        if (Index < 0) and (Step < 0) then Index := 0; // the first press up is the last row
        for var I := 0 to Entries.Count - 1 do
        begin
          Index := (Index + Step + Entries.Count) mod Entries.Count;
          if Entries[Index].Enabled and (Entries[Index].Caption <> '-') then Break;
        end;
        SelectRow(Index);
        HoverTimer.Enabled := False; // with the keys a submenu opens on request
        if Selected < First then First := Selected;
        while (Selected >= 0) and (RowTop(Selected) + RowHeight > Box.Height - Padding) do Inc(First);
        Redraw;
      end;
  end;
end;

function TPlayerPopup.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean;
begin
  if WheelDelta > 0 then First := Max(0, First - 2)
  else if (Entries.Count > 0) and (RowTop(Entries.Count - 1) + RowHeight > Box.Height - Padding) then
    First := Min(Max(0,Entries.Count-Max(1,(Box.Height-Padding*2) div RowHeight)), First + 2);
  SelectRow(-1);
  Redraw;
  Result := True;
end;

procedure ClosePlayerMenus;
begin
  if Controller <> nil then Controller.CloseFrom(0);
end;

procedure ShowPlayerMenu(OwnerForm: TForm; Items: TMenuItem; const Position: TPoint; FieldWidth: Integer; OnDismiss: TNotifyEvent; AnchorRight: Boolean; AnchorHitRect: PRect);
begin
  if PlayerMenuShows(Items) then Exit;
  if Controller = nil then Controller := TMenuController.Create(Application);
  Controller.Dismissed := nil;
  // From one menu to the next: the open window takes the new items, nothing
  // closes and nothing opens.
  if (FieldWidth = 0) and (AnchorHitRect = nil) and (Controller.Windows.Count > 0) and
    not Controller.Windows[0].IsCombo and (Controller.Windows[0].Owner = OwnerForm) then
  begin
    Controller.CloseFrom(1);
    Controller.Windows[0].Swap(Items, Position, OnDismiss, AnchorRight);
    Exit;
  end;
  ClosePlayerMenus;
  // A rapid reopen must never leave two visible lists in the same field.
  for var Old in Controller.Retiring.ToArray do
    if Old.IsCombo then
    begin
      Old.FrameTimer.Enabled := False;
      ShowWindow(Old.Handle, SW_HIDE);
      Controller.Retiring.Remove(Old);
      Old.Release;
    end;
  var Popup := TPlayerPopup.CreateMenu(OwnerForm, Items, 0, Position, FieldWidth, OnDismiss, AnchorRight);
  if AnchorHitRect<>nil then Popup.AnchorBounds := AnchorHitRect^;
end;

function PlayerMenuWindow: TForm;
begin
  Result := nil;
  if (Controller <> nil) and (Controller.Windows.Count > 0) then Result := Controller.Windows.Last;
end;

end.
