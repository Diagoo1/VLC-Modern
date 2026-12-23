unit PlayerDialogs;

interface

uses System.SysUtils, System.Classes, Vcl.Forms, Vcl.Controls, Vcl.StdCtrls, Vcl.ComCtrls, Vcl.Dialogs;

type
  TOverflowHintLabel = class(TLabel);
  TDialogListBoxClass = class of TListBox;

procedure PlayerMessage(const Text: string);
// Standard footer (primary/secondary buttons) under Content; buttons are
// TPlayerTextButton instances, Content a TControl.
procedure AddPlayerDialogActions(Dialog: TForm; Primary, Secondary, Content: TObject);
// One button geometry for every action bar (Settings metrics): equal widths,
// 32 px high, 12 px apart, EdgeMargin from the bar's sides. Buttons left of
// the middle stay a left group, the rest a right group.
procedure ArrangePlayerActionBar(Bar: TWinControl; Host: TCustomForm; EdgeMargin: Integer = 12);
procedure PreparePlayerEdit(Edit: TEdit);
function PlayerConfirm(const Title, Text: string): Boolean;
function PlayerInput(const Title, Prompt: string; var Value: string; LeftToRightValue: Boolean = False; SecretValue: Boolean = False): Boolean;
// Several labelled single-line fields in one player-styled dialog (e.g. track tags).
function PlayerInputFields(const Title: string; const Labels: TArray<string>; var Values: TArray<string>): Boolean;
function ExecutePlayerFileDialog(Dialog: TOpenDialog): Boolean;
function PlayerChooseFolder(const Title: string; var Folder: string): Boolean;
// Video saves (owner: the standard Windows browser, not the player's picker).
function ExecuteNativeFileDialog(Dialog: TOpenDialog): Boolean;
function NativeChooseFolder(const Title: string; var Folder: string): Boolean;
function PlayerResume(const Position: string; out Remember: Boolean): Boolean;
procedure DismissPlayerHint;
const
  // A control with this Tag (and its children) is left alone by the dialog
  // theming: the LibVLC video host must keep its black surface and its HWND.
  PlayerThemeSkipTag = $7E5C;

// Changes only the accent colours, leaving the current theme as it is.
// Choice is a TColor, or -1 for the player's own light blue.
procedure ApplyPlayerAccent(Choice: Integer);
procedure InitializePlayerAppearance;
procedure ApplyPlayerAppearance(Form: TForm; MirrorChildren: Boolean = False);
procedure PreparePlayerPageAppearance(Page: TTabSheet; Refresh: Boolean = False);
function PlayerChooseSubtitle(const Items: TArray<string>; const Title: string = 'Select Subtitle';
  const ListClass: TDialogListBoxClass = nil; const PrepareList: TProc<TListBox> = nil): Integer;

var
  GAppClosing: Boolean = False;

implementation

uses
  System.Types, System.UITypes, System.IOUtils, System.Math, System.Masks, Winapi.Windows, Winapi.Messages,
  System.Generics.Collections, System.Generics.Defaults,
  Winapi.CommCtrl, Winapi.UxTheme, Winapi.Dwmapi,
  Vcl.Themes, Vcl.Styles, Vcl.AppEvnts,
  System.Win.Registry, Vcl.Graphics, Vcl.ExtCtrls, CurvedControls, PageTransitions,
  Winapi.GDIPAPI, Winapi.GDIPOBJ, WatermarkOSD, PlayerFlyout, PlayerChrome, ComboMenus, DarkMemo, SettingsStore, CrashTrace, PlayerLanguage, PlayerMenu, PlayerListSkin;

type
  TPlayerHint = class(THintWindow)
  protected
    procedure CreateParams(var Params: TCreateParams); override;
  public
    function MeasureCard(const Text: string; PPI: Integer): TRect;
    procedure ShowCard(const Bounds: TRect; const Text: string; PPI: Integer; OwnerWindow: HWND);
  end;

  TPlayerHintTracker = class(TTimer)
  private
    FPopup: TPlayerHint;
    FLastTarget: HWND;
    FLastControl: TControl;
    FSince: UInt64;
    procedure Track(Sender: TObject);
  public
    constructor Create(AOwner: TComponent); override;
  end;

  TControlAccess = class(TWinControl)
  public
    property Color;
    property Font;
    property ParentBackground;
    property TabOrder;
    property DoubleBuffered;
    procedure PaintChildren(DC: HDC);
  end;

var
  GDarkSurfaceBrush: HBRUSH = 0;
  GDarkElevatedBrush: HBRUSH = 0;

type
  TWheelRouter = class(TComponent)
  private
    HandlingError: Boolean;
  public
    Events: TApplicationEvents;
    constructor Create(AOwner: TComponent); override;
    procedure MessageReceived(var Msg: TMsg; var Handled: Boolean);
    procedure ExceptionRaised(Sender: TObject; E: Exception);
  end;
constructor TWheelRouter.Create(AOwner: TComponent);
begin
  inherited;
  Events := TApplicationEvents.Create(Self);
  Events.OnMessage := MessageReceived;
  Events.OnException := ExceptionRaised;
end;
procedure TWheelRouter.ExceptionRaised(Sender: TObject; E: Exception);
begin
  if HandlingError then Exit;
  HandlingError:=True;
  try
    try
      var Store:=TAppSettings.Create(ExtractFilePath(ParamStr(0))+'VLCModern.ini');
      try Store.WriteString('Diagnostics','LastError',FormatDateTime('yyyy-mm-dd hh:nn:ss',Now)+' '+E.ClassName+': '+E.Message+#13#10+E.StackTrace+#13#10+LatestCrashTrace);
      finally Store.Free; end;
    except
      // Reporting an error must never depend on diagnostics being writable.
    end;
    if GetEnvironmentVariable('VLC_SETTINGS_TEST_ID')<>'' then
    begin
      try
        TFile.AppendAllText('build\tests\reports\smoke-results.txt','FAIL unhandled UI: '+E.ClassName+': '+E.Message+sLineBreak+E.StackTrace+sLineBreak+LatestCrashTrace);
      except
        // The test must still report failure through its exit code.
      end;
      System.ExitCode:=1; Application.Terminate; Exit;
    end;
    if Application.Terminated or GAppClosing or (Application.MainForm=nil) or
      (csDestroying in Application.ComponentState) or
      (csDestroying in Application.MainForm.ComponentState) then
    begin
      Application.Terminate;
      Exit;
    end;
    PlayerMessage('The action could not be completed.'+#13#10+#13#10+LocalizeExceptionText(E));
  finally HandlingError:=False; end;
end;
procedure TWheelRouter.MessageReceived(var Msg: TMsg; var Handled: Boolean);
var C: TWinControl; P: TPoint;
begin
  if Handled or (Msg.message<>WM_MOUSEWHEEL) then Exit;
  P := Point(SmallInt(LOWORD(Msg.lParam)),SmallInt(HIWORD(Msg.lParam)));
  C := FindVCLWindow(P);
  if (C=nil) or not C.Enabled then Exit;
  var Child := C.ControlAtPos(C.ScreenToClient(P), False, True);
  if (Child is TModernVolumeSlider) and Child.Enabled then
  begin
    TModernVolumeSlider(Child).HandleMouseWheel(SmallInt(HIWORD(Msg.wParam)));
    Handled := True;
  end
  else if (Child is TModernSeekBar) and Child.Enabled then
  begin
    TModernSeekBar(Child).HandleMouseWheel(SmallInt(HIWORD(Msg.wParam)));
    Handled := True;
  end
  else if C is TPlayerSlider then
  begin
    SendMessage(C.Handle,WM_MOUSEWHEEL,Msg.wParam,Msg.lParam);
    Handled := True;
  end;
end;

procedure TControlAccess.PaintChildren(DC: HDC);
begin
  PaintControls(DC, nil);
end;

function GetWindowFont(hWnd: HWND): HFONT;
begin
  Result := HFONT(SendMessage(hWnd, WM_GETFONT, 0, 0));
  if Result = 0 then Result := GetStockObject(DEFAULT_GUI_FONT);
end;

procedure SmoothShape(DC: HDC; const R: TRect; Radius: Single; Fill, Border: TColor; Ellipse: Boolean = False);
var G: TGPGraphics; Path: TGPGraphicsPath; Brush: TGPSolidBrush; Pen: TGPPen; D: Single;
begin
  G := TGPGraphics.Create(DC);
  Path := TGPGraphicsPath.Create;
  Brush := TGPSolidBrush.Create(MakeGDIColor(Fill));
  Pen := TGPPen.Create(MakeGDIColor(Border), 1.0);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias);
    G.SetPixelOffsetMode(PixelOffsetModeHighQuality);
    D := Radius * 2;
    if Ellipse then Path.AddEllipse(R.Left + 0.5, R.Top + 0.5, R.Width - 1.0, R.Height - 1.0)
    else
    begin
      Path.AddArc(R.Left + 0.5, R.Top + 0.5, D, D, 180, 90);
      Path.AddArc(R.Right - D - 0.5, R.Top + 0.5, D, D, 270, 90);
      Path.AddArc(R.Right - D - 0.5, R.Bottom - D - 0.5, D, D, 0, 90);
      Path.AddArc(R.Left + 0.5, R.Bottom - D - 0.5, D, D, 90, 90);
      Path.CloseFigure;
    end;
    G.FillPath(Brush, Path);
    G.DrawPath(Pen, Path);
  finally Pen.Free; Brush.Free; Path.Free; G.Free; end;
end;

procedure PaintTab(DC: HDC; R: TRect; const Caption: string; Active: Boolean; Primary: Boolean = False);
var Mark: TRect;
begin
  FillRect(DC, R, GDarkSurfaceBrush);
  InflateRect(R, -3, -3);
  if Primary then
    SmoothShape(DC, R, 7, DP_COLOR_ELEVATED, DP_COLOR_ELEVATED)
  else
  begin
    SmoothShape(DC, R, 4, DP_COLOR_BG, DP_COLOR_BG);
    if Active then SmoothShape(DC, R, 4, DP_COLOR_HOVER, DP_COLOR_BORDER);
  end;
  if Primary and Active then
  begin
    Mark := R;
    Mark.Top := Mark.Bottom - 3;
    InflateRect(Mark, -12, 0);
    SmoothShape(DC, Mark, 1, DP_COLOR_ACCENT, DP_COLOR_ACCENT);
  end;
  SetBkMode(DC, TRANSPARENT);
  if Active and Primary then SetTextColor(DC, ColorToRGB(DP_COLOR_ACCENT))
  else if Active then SetTextColor(DC, ColorToRGB(DP_COLOR_TEXT))
  else SetTextColor(DC, ColorToRGB(DP_COLOR_MUTED));
  DrawText(DC, PChar(Caption), -1, R, DT_CENTER or DT_VCENTER or DT_SINGLELINE);
end;

type
  TDarkPainter = function(hWnd: HWND; Msg: UINT; W: WPARAM; L: LPARAM;
    ID: UINT_PTR; Data: DWORD_PTR): LRESULT; stdcall;

function BufferedPaint(Wnd: HWND; Painter: TDarkPainter; ID: UINT_PTR; Data: DWORD_PTR): LRESULT;
var PS: TPaintStruct; DC, BufferDC: HDC; R: TRect;
    Bitmap, Previous: HGDIOBJ;
begin
  DC := BeginPaint(Wnd, PS);
  try
    GetClientRect(Wnd, R);
    if (R.Width > 0) and (R.Height > 0) then
    begin
      BufferDC := CreateCompatibleDC(DC);
      Bitmap := CreateCompatibleBitmap(DC, R.Width, R.Height);
      if (BufferDC = 0) or (Bitmap = 0) then
      begin
        if Bitmap <> 0 then DeleteObject(Bitmap);
        if BufferDC <> 0 then DeleteDC(BufferDC);
        Exit(Painter(Wnd, WM_PRINTCLIENT, WPARAM(DC), PRF_CLIENT, ID, Data));
      end;
      Previous := SelectObject(BufferDC, Bitmap);
      try
        Painter(Wnd, WM_PRINTCLIENT, WPARAM(BufferDC), PRF_CLIENT, ID, Data);
        GdiFlush;
        BitBlt(DC, 0, 0, R.Width, R.Height, BufferDC, 0, 0, SRCCOPY);
      finally
        SelectObject(BufferDC, Previous);
        DeleteObject(Bitmap);
        DeleteDC(BufferDC);
      end;
    end;
  finally EndPaint(Wnd, PS); end;
  Result := 0;
end;

procedure BeginHover(Wnd: HWND);
var Tracking: TTrackMouseEvent;
begin
  if GetProp(Wnd, 'PlayerTheme.Hover') <> 0 then Exit;
  SetProp(Wnd, 'PlayerTheme.Hover', 1);
  Tracking := Default(TTrackMouseEvent);
  Tracking.cbSize := SizeOf(Tracking);
  Tracking.dwFlags := TME_LEAVE;
  Tracking.hwndTrack := Wnd;
  TrackMouseEvent(Tracking);
  InvalidateRect(Wnd, nil, False);
end;

var
  GDpiForWindowProc: function(hWnd: HWND): UINT; stdcall = nil;
  GDpiForWindowResolved: Boolean = False;

// GetDpiForWindow exists only on Windows 10 1607+. The unit imports it delayed,
// so calling it directly would raise on Windows 7 SP1. Resolve it dynamically.
function WindowDpi(hWnd: HWND): Integer;
begin
  if not GDpiForWindowResolved then
  begin
    GDpiForWindowResolved := True;
    @GDpiForWindowProc := GetProcAddress(GetModuleHandle('user32.dll'), 'GetDpiForWindow');
  end;
  Result := 0;
  if Assigned(GDpiForWindowProc) then Result := Integer(GDpiForWindowProc(hWnd));
  if Result <= 0 then
  begin
    var ScreenDC := GetDC(0);
    if ScreenDC <> 0 then
    try Result := GetDeviceCaps(ScreenDC, LOGPIXELSX); finally ReleaseDC(0, ScreenDC); end;
  end;
  if Result <= 0 then Result := 96;
end;
function DarkCheckSubclass(hWnd: HWND; uMsg: UINT; wParam: WPARAM; lParam: LPARAM;
  uIdSubclass: UINT_PTR; dwRefData: DWORD_PTR): LRESULT; stdcall;
var
  PS: TPaintStruct;
  DC: HDC;
  R, BoxR: TRect;
  Canvas: TCanvas;
  Caption: array[0..511] of Char;
  Side: Integer;
  IsRadio, Selected, Tile: Boolean;
  Offset: Integer;
  CheckGraphics: TGPGraphics;
  CheckPen: TGPPen;
begin
  if uMsg = WM_PAINT then Exit(BufferedPaint(hWnd, @DarkCheckSubclass, uIdSubclass, dwRefData));
  if (uMsg = WM_MOUSEMOVE) and (wParam and MK_LBUTTON = 0) then Exit(0);
  if uMsg = WM_ERASEBKGND then Exit(1);
  if (uMsg = WM_PAINT) or (uMsg = WM_PRINTCLIENT) then
  begin
    if uMsg = WM_PRINTCLIENT then DC := HDC(wParam) else DC := BeginPaint(hWnd, PS);
    Canvas := TCanvas.Create;
    try
      Canvas.Handle := DC;
      GetClientRect(hWnd, R);
      FillRect(DC, R, GDarkSurfaceBrush);
      Side := MulDiv(14, WindowDpi(hWnd), 96);
      IsRadio := FindControl(hWnd) is TRadioButton;
      Selected := SendMessage(hWnd, BM_GETCHECK, 0, 0) <> BST_UNCHECKED;
      Tile := IsRadio and (R.Bottom >= MulDiv(32, WindowDpi(hWnd), 96));
      Offset := 1;
      if Tile then
      begin
        Offset := MulDiv(12, WindowDpi(hWnd), 96);
        Canvas.Brush.Color := DP_COLOR_ELEVATED;
        Canvas.Pen.Color := DP_COLOR_BORDER;
        if Selected then Canvas.Pen.Color := DP_COLOR_SCROLL;
        SmoothShape(DC, R, MulDiv(7, WindowDpi(hWnd), 96), Canvas.Brush.Color, Canvas.Pen.Color);
      end;
      var RTL := PlayerIsArabic;
      var MarkX := Offset;
      if RTL then MarkX := R.Right - Offset - Side;
      BoxR := Rect(MarkX, (R.Bottom - Side) div 2, MarkX + Side, (R.Bottom + Side) div 2);
      Canvas.Brush.Color := DP_COLOR_ELEVATED;
      Canvas.Pen.Color := DP_COLOR_SCROLL;
      if IsRadio then
        SmoothShape(DC, BoxR, 0, Canvas.Brush.Color, Canvas.Pen.Color, True)
      else SmoothShape(DC, BoxR, 3, Canvas.Brush.Color, Canvas.Pen.Color);
      if Selected then
      begin
        Canvas.Brush.Color := DP_COLOR_ACCENT;
        Canvas.Pen.Color := DP_COLOR_ACCENT;
        if IsRadio then
        begin
          InflateRect(BoxR, -4, -4);
          SmoothShape(DC, BoxR, 0, DP_COLOR_ACCENT, DP_COLOR_ACCENT, True);
        end
        else
        begin
          SmoothShape(DC, BoxR, 3, DP_COLOR_ACCENT, DP_COLOR_ACCENT);
          CheckGraphics := TGPGraphics.Create(DC);
          CheckPen := TGPPen.Create(MakeGDIColor(DP_COLOR_BG), Side / 8);
          try
            CheckGraphics.SetSmoothingMode(SmoothingModeAntiAlias);
            CheckPen.SetStartCap(LineCapRound);
            CheckPen.SetEndCap(LineCapRound);
            CheckGraphics.DrawLine(CheckPen, BoxR.Left + Side * 0.22, BoxR.Top + Side * 0.5,
              BoxR.Left + Side * 0.43, BoxR.Top + Side * 0.72);
            CheckGraphics.DrawLine(CheckPen, BoxR.Left + Side * 0.43, BoxR.Top + Side * 0.72,
              BoxR.Left + Side * 0.79, BoxR.Top + Side * 0.25);
          finally CheckPen.Free; CheckGraphics.Free; end;
        end;
      end;
      GetWindowText(hWnd, Caption, Length(Caption));
      SelectObject(DC, GetWindowFont(hWnd));
      SetBkMode(DC, TRANSPARENT);
      if IsWindowEnabled(hWnd) then SetTextColor(DC, ColorToRGB(DP_COLOR_TEXT))
      else SetTextColor(DC, ColorToRGB(DP_COLOR_SCROLL));
      var TextFlags := DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS;
      if RTL then
      begin
        Dec(R.Right, Offset + Side + 8);
        Inc(R.Left, Offset);
        TextFlags := TextFlags or DT_RIGHT or DT_RTLREADING;
      end
      else R.Left := Offset + Side + 8;
      DrawText(DC, Caption, -1, R, TextFlags);
      Canvas.Handle := 0;
    finally
      Canvas.Free;
      if uMsg <> WM_PRINTCLIENT then EndPaint(hWnd, PS);
    end;
    Exit(0);
  end;
  if (uMsg = WM_LBUTTONDOWN) or (uMsg = WM_LBUTTONUP) or (uMsg = WM_KEYDOWN) or (uMsg = WM_KEYUP) then
  begin
    DefSubclassProc(hWnd, WM_SETREDRAW, 0, 0);
    try Result := DefSubclassProc(hWnd, uMsg, wParam, lParam);
    finally DefSubclassProc(hWnd, WM_SETREDRAW, 1, 0); end;
  end
  else Result := DefSubclassProc(hWnd, uMsg, wParam, lParam);
  if (uMsg = BM_SETCHECK) or (uMsg = WM_LBUTTONUP) or (uMsg = WM_KEYUP) or
     (uMsg = WM_SETFOCUS) or (uMsg = WM_KILLFOCUS) or (uMsg = WM_ENABLE) then
    InvalidateRect(hWnd, nil, False);
  if uMsg = WM_NCDESTROY then RemoveWindowSubclass(hWnd, @DarkCheckSubclass, uIdSubclass);
end;

function StableDialogSurface(Control:TControl):Boolean;
var Host:TCustomForm;
begin
  Host:=GetParentForm(Control,True);
  Result:=(Host<>nil) and (Host<>Application.MainForm);
end;

// A popup's bottom button bar (only buttons, docked at the bottom): painted as
// the shared action band, like the footer AddDialogActions builds.
function PlayerActionBar(Control:TControl):Boolean;
begin
  Result:=(Control is TPanel) and ((Control.Align=alBottom) or ((Control.Align=alNone) and (Control.Tag=$AB))) and StableDialogSurface(Control) and
    (TPanel(Control).ControlCount>=1) and (TPanel(Control).ControlCount<=5);
  if Result then
    for var I:=0 to TPanel(Control).ControlCount-1 do
      if not (TPanel(Control).Controls[I] is TPlayerTextButton) then Exit(False);
end;

// One layout for every designed action bar: buttons left of the middle form
// the left group (Copy/Clear/Save...), the rest the right group (OK/Cancel/
// Close); fixed margins and gaps, 32 px height, width from the caption, and
// anchors that keep each group on its side when the window is resized.
function PlayerActionButtonWidth(const Buttons: array of TPlayerTextButton; Host: TCustomForm): Integer;
begin
  // Settings is the reference: every button of one bar has the same width,
  // 96 px or the widest caption with 20 px on each side.
  var PPI := Host.CurrentPPI;
  Result := MulDiv(96, PPI, 96);
  var Canvas := TControlCanvas.Create;
  try
    for var B in Buttons do
      if B <> nil then
      begin
        Canvas.Control := B;
        Canvas.Font.Assign(B.Font);
        Result := Max(Result, Canvas.TextWidth(B.Caption) + 2 * MulDiv(20, PPI, 96));
      end;
  finally Canvas.Free; end;
end;

procedure ArrangePlayerActionBar(Bar: TWinControl; Host: TCustomForm; EdgeMargin: Integer);
var LeftGroup, RightGroup: TList<TPlayerTextButton>;
begin
  var PPI := Host.CurrentPPI;
  var Margin := MulDiv(EdgeMargin, PPI, 96);
  var Gap := MulDiv(12, PPI, 96);
  var H := MulDiv(32, PPI, 96);
  var Y := (Bar.Height - H) div 2;
  if Bar.Height >= MulDiv(56, PPI, 96) then Y := MulDiv(12, PPI, 96);
  LeftGroup := TList<TPlayerTextButton>.Create;
  RightGroup := TList<TPlayerTextButton>.Create;
  try
    var All: TArray<TPlayerTextButton> := nil;
    for var I := 0 to Bar.ControlCount - 1 do
      if (Bar.Controls[I] is TPlayerTextButton) and Bar.Controls[I].Visible then
      begin
        var B := TPlayerTextButton(Bar.Controls[I]);
        All := All + [B];
        if B.Left + B.Width div 2 < Bar.Width div 2 then LeftGroup.Add(B) else RightGroup.Add(B);
      end;
    if Length(All) = 0 then Exit;
    var ByLeft := TComparer<TPlayerTextButton>.Construct(
      function(const A, B: TPlayerTextButton): Integer begin Result := A.Left - B.Left; end);
    LeftGroup.Sort(ByLeft); RightGroup.Sort(ByLeft);
    var W := PlayerActionButtonWidth(All, Host);
    // Too many buttons for one uniform width: shrink evenly, never below the
    // caption of the widest button in this bar.
    var Room := Bar.ClientWidth - 2 * Margin - (Length(All) - 1) * Gap;
    if (LeftGroup.Count > 0) and (RightGroup.Count > 0) then Dec(Room, Gap);
    if Length(All) * W > Room then W := Max(MulDiv(72, PPI, 96), Room div Length(All));
    var X := Margin;
    for var B in LeftGroup do
    begin
      B.Anchors := [akLeft, akTop];
      B.SetBounds(X, Y, W, H);
      Inc(X, W + Gap);
    end;
    X := Bar.ClientWidth - Margin;
    for var K := RightGroup.Count - 1 downto 0 do
    begin
      var B := RightGroup[K];
      Dec(X, W);
      B.Anchors := [akRight, akTop];
      B.SetBounds(X, Y, W, H);
      Dec(X, Gap);
    end;
  finally
    LeftGroup.Free; RightGroup.Free;
  end;
end;

function PaintedTabRect(Page: TPageControl; Index: Integer): TRect;
begin
  Result := Page.TabRect(Index);
  if PlayerIsArabic and (Page.TabPosition = tpTop) then
    Result := Rect(Page.ClientWidth - Result.Right, Result.Top,
      Page.ClientWidth - Result.Left, Result.Bottom);
end;

function HandlePaintedTabClick(Page: TPageControl; Msg: Cardinal; Coordinates: NativeInt): Boolean;
begin
  Result := False;
  if (Page.TabPosition <> tpTop) or
     ((Msg <> WM_LBUTTONDOWN) and (Msg <> WM_LBUTTONUP) and (Msg <> WM_LBUTTONDBLCLK)) then Exit;
  var P := Point(SmallInt(LoWord(Coordinates)), SmallInt(HiWord(Coordinates)));
  var InHeader := False;
  for var I := 0 to Page.PageCount - 1 do
  begin
    if not Page.Pages[I].TabVisible then Continue;
    var R := PaintedTabRect(Page, I);
    InHeader := InHeader or ((P.Y >= R.Top) and (P.Y < R.Bottom));
    InflateRect(R, -3, -3);
    if PtInRect(R, P) then
    begin
      if (Msg = WM_LBUTTONDOWN) and Page.Pages[I].Enabled and (Page.ActivePageIndex <> I) then
      begin
        var Allow := True;
        if Assigned(Page.OnChanging) then Page.OnChanging(Page, Allow);
        if Allow then
        begin
          Page.ActivePageIndex := I;
          if Assigned(Page.OnChange) then Page.OnChange(Page);
          RedrawWindow(Page.Handle, nil, 0, RDW_INVALIDATE or RDW_ALLCHILDREN);
        end;
      end;
      Exit(True);
    end;
  end;
  Result := InHeader;
end;

function DarkTabSheetSubclass(hWnd: HWND; uMsg: UINT; wParam: WPARAM; lParam: LPARAM;
  uIdSubclass: UINT_PTR; dwRefData: DWORD_PTR): LRESULT; stdcall;
var
  DC: HDC;
  R: TRect;
  PS: TPaintStruct;
  Page: TPageControl;
  I: Integer;
  TabR: TRect;
  C: TWinControl;
  GroupCanvas: TCanvas;
begin
  if ((uMsg = WM_MOUSEMOVE) or (uMsg = WM_MOUSELEAVE)) and
    (FindControl(hWnd) is TPageControl) then Exit(0);
  C:=FindControl(hWnd);
  if (uMsg = WM_NCHITTEST) and PlayerIsArabic and (C is TPageControl) then
  begin
    Page := TPageControl(C);
    if Page.TabPosition = tpTop then
    begin
      var P := Page.ScreenToClient(Point(SmallInt(LoWord(lParam)), SmallInt(HiWord(lParam))));
      for I := 0 to Page.PageCount - 1 do
        if Page.Pages[I].TabVisible and PtInRect(PaintedTabRect(Page, I), P) then Exit(HTCLIENT);
    end;
  end;
  if (C<>nil) and StableDialogSurface(C) then
  begin
    if uMsg=WM_ERASEBKGND then Exit(1);
    if uMsg=WM_PAINT then
    begin
      // VCL can supply a destination DC when composing a parent. BeginPaint
      // would validate the real window while leaving the destination empty.
      if wParam <> 0 then
        Exit(DarkTabSheetSubclass(hWnd, WM_PRINTCLIENT, wParam, PRF_CLIENT, uIdSubclass, dwRefData));
      Exit(BufferedPaint(hWnd,@DarkTabSheetSubclass,uIdSubclass,dwRefData));
    end;
  end;
  case uMsg of
    WM_PAINT, WM_PRINTCLIENT:
      begin
        C := FindControl(hWnd);
        if (C is TTabSheet) or ((C is TPanel) and StableDialogSurface(C)) then
        begin
          if uMsg = WM_PRINTCLIENT then DC := HDC(wParam)
          else DC := BeginPaint(hWnd, PS);
          try
            GetClientRect(hWnd, R);
            if PlayerActionBar(C) then
            begin
              var Band := CreateSolidBrush(ColorToRGB(DP_COLOR_ELEVATED));
              var Line := CreateSolidBrush(ColorToRGB(DP_COLOR_BORDER));
              FillRect(DC, R, Band);
              var Top := Rect(R.Left, R.Top, R.Right, R.Top + 1);
              FillRect(DC, Top, Line);
              DeleteObject(Band);
              DeleteObject(Line);
            end
            else FillRect(DC, R, GDarkSurfaceBrush);
            TControlAccess(C).PaintChildren(DC);
          finally
            if uMsg <> WM_PRINTCLIENT then EndPaint(hWnd, PS);
          end;
          Exit(0);
        end;
        if C is TCustomGroupBox then
        begin
          if uMsg = WM_PRINTCLIENT then DC := HDC(wParam)
        else DC := BeginPaint(hWnd, PS);
          GroupCanvas := TCanvas.Create;
          try
            GroupCanvas.Handle := DC;
            GetClientRect(hWnd, R);
            FillRect(DC, R, GDarkSurfaceBrush);
            GroupCanvas.Font.Assign(TGroupBox(C).Font);
            GroupCanvas.Font.Color := DP_COLOR_TEXT;
            GroupCanvas.Font.Style := [fsBold]; // section title, not a field label
            GroupCanvas.Brush.Color := DP_COLOR_SURFACE;
            GroupCanvas.Pen.Color := DP_COLOR_BORDER;
            R.Top := GroupCanvas.TextHeight('Ag') div 2;
            InflateRect(R, -1, -1);
            if TGroupBox(C).Caption <> '' then
            begin
              SmoothShape(DC, R, MulDiv(8, WindowDpi(hWnd), 96), DP_COLOR_SURFACE, DP_COLOR_BORDER);
              var Heading := ' ' + TGroupBox(C).Caption + ' ';
              if PlayerIsArabic then
              begin
                var HeadingRect := Rect(12, 0, R.Right - 12, GroupCanvas.TextHeight(Heading));
                GroupCanvas.Brush.Style := bsClear;
                var HeadingWidth := GroupCanvas.TextWidth(Heading);
                var Background := Rect(Max(HeadingRect.Left, HeadingRect.Right - HeadingWidth), 0,
                  HeadingRect.Right, HeadingRect.Bottom);
                FillRect(DC, Background, GDarkSurfaceBrush);
                SetBkMode(DC, TRANSPARENT);
                DrawText(DC, PChar(Heading), Length(Heading), HeadingRect,
                  DT_RIGHT or DT_RTLREADING or DT_SINGLELINE or DT_NOPREFIX or DT_END_ELLIPSIS);
              end
              else GroupCanvas.TextOut(12, 0, Heading);
            end;
            GroupCanvas.Handle := 0;
            TControlAccess(C).PaintChildren(DC);
          finally
            GroupCanvas.Free;
            if uMsg <> WM_PRINTCLIENT then EndPaint(hWnd, PS);
          end;
          Exit(0);
        end;
        if C is TPageControl then
        begin
          Page := TPageControl(C);
          if uMsg = WM_PRINTCLIENT then DC := HDC(wParam)
        else DC := BeginPaint(hWnd, PS);
          try
            GetClientRect(hWnd, R);
            FillRect(DC, R, GDarkSurfaceBrush);
            SelectObject(DC, GetWindowFont(hWnd));
            SetBkMode(DC, TRANSPARENT);
            for I := 0 to Page.PageCount - 1 do
            begin
              if not Page.Pages[I].TabVisible then Continue;
              TabR := PaintedTabRect(Page, I);
              PaintTab(DC, TabR, Page.Pages[I].Caption, Page.ActivePage = Page.Pages[I], Page.Parent is TCustomForm);
            end;
          finally if uMsg <> WM_PRINTCLIENT then EndPaint(hWnd, PS); end;
          Exit(0);
        end;
      end;
    WM_ERASEBKGND:
      begin
        DC := HDC(wParam);
        GetClientRect(hWnd, R);
        FillRect(DC, R, GDarkSurfaceBrush);
        Exit(1);
      end;
    WM_CTLCOLORSTATIC, WM_CTLCOLORDLG, WM_CTLCOLORBTN:
      begin
        DC := HDC(wParam);
        SetBkMode(DC, TRANSPARENT);
        SetTextColor(DC, ColorToRGB(DP_COLOR_TEXT));
        Exit(LRESULT(GDarkSurfaceBrush));
      end;
    WM_CTLCOLOREDIT, WM_CTLCOLORLISTBOX:
      begin
        DC := HDC(wParam);
        SetBkColor(DC, ColorToRGB(DP_COLOR_ELEVATED));
        SetTextColor(DC, ColorToRGB(DP_COLOR_TEXT));
        Exit(LRESULT(GDarkElevatedBrush));
      end;
    WM_NCDESTROY:
      RemoveWindowSubclass(hWnd, @DarkTabSheetSubclass, uIdSubclass);
  end;
  Result := DefSubclassProc(hWnd, uMsg, wParam, lParam);
  // Native tabs invalidate only their old/new rectangles. Our rounded backing
  // extends beyond those rectangles, so repaint the header after selection.
  if ((uMsg = WM_LBUTTONUP) or (uMsg = WM_KEYUP) or
    (uMsg = TCM_SETCURSEL)) and (FindControl(hWnd) is TPageControl) then
    RedrawWindow(hWnd, nil, 0, RDW_INVALIDATE);
end;

function DarkComboBoxSubclass(hWnd: HWND; uMsg: UINT; wParam: WPARAM; lParam: LPARAM;
  uIdSubclass: UINT_PTR; dwRefData: DWORD_PTR): LRESULT; stdcall;
var
  PS: TPaintStruct;
  DC: HDC;
  R, TextR: TRect;
  G: TGPGraphics;
  Path: TGPGraphicsPath;
  Brush: TGPSolidBrush;
  Pen: TGPPen;
  Pt: TPoint;
  IsHovered, IsDropped: Boolean;
  TextBuf: string;
  TextLength: Integer;
  CurSel: Integer;
  ArrowX, ArrowY: Single;
  BgColor: TColor;
begin
  if (uMsg=CB_SHOWDROPDOWN) and (wParam<>0) then Exit(0);
  if (uMsg=WM_LBUTTONDOWN) or (uMsg=WM_LBUTTONDBLCLK) or (((uMsg=WM_KEYDOWN) or (uMsg=WM_SYSKEYDOWN)) and
    ((wParam=VK_F4) or ((wParam=VK_DOWN) and (GetKeyState(VK_MENU)<0)))) then
  begin
    var C:=FindControl(hWnd);
    if C is TComboBox then
    begin
      SetFocus(hWnd);
      if ShowComboMenu(TComboBox(C)) then Exit(0);
    end;
  end;
  if uMsg = WM_PAINT then Exit(BufferedPaint(hWnd, @DarkComboBoxSubclass, uIdSubclass, dwRefData));
  case uMsg of
    WM_PAINT, WM_PRINTCLIENT:
      begin
        if uMsg = WM_PRINTCLIENT then DC := HDC(wParam)
        else DC := BeginPaint(hWnd, PS);
        try
          GetClientRect(hWnd, R);
          GetCursorPos(Pt);
          Winapi.Windows.ScreenToClient(hWnd, Pt);
          IsHovered := PtInRect(R, Pt);
          FillRect(DC, R, GDarkSurfaceBrush);
          IsDropped := SendMessage(hWnd, CB_GETDROPPEDSTATE, 0, 0) <> 0;
          if FindControl(hWnd) is TComboBox then
            IsDropped := IsDropped or ComboMenuOpen(TComboBox(FindControl(hWnd)));

          if IsDropped or IsHovered then
            BgColor := DP_COLOR_HOVER
          else
            BgColor := DP_COLOR_ELEVATED;

          G := TGPGraphics.Create(DC);
          try
            G.SetSmoothingMode(SmoothingModeAntiAlias);

            Path := TGPGraphicsPath.Create;
            try
              Path.AddArc(1, 1, 8, 8, 180, 90);
              Path.AddArc(R.Right - 9, 1, 8, 8, 270, 90);
              Path.AddArc(R.Right - 9, R.Bottom - 9, 8, 8, 0, 90);
              Path.AddArc(1, R.Bottom - 9, 8, 8, 90, 90);
              Path.CloseFigure;

              Brush := TGPSolidBrush.Create(MakeGDIColor(BgColor));
              try
                G.FillPath(Brush, Path);
              finally
                Brush.Free;
              end;

              if IsDropped then
                Pen := TGPPen.Create(MakeGDIColor(DP_COLOR_SCROLL), 1.2)
              else
                Pen := TGPPen.Create(MakeGDIColor(DP_COLOR_BORDER), 1.0);
              try
                G.DrawPath(Pen, Path);
              finally
                Pen.Free;
              end;
            finally
              Path.Free;
            end;

            // Draw crisp chevron arrow
            ArrowX := R.Right - 15;
            ArrowY := (R.Top + R.Bottom) * 0.5 - 2;
            Pen := TGPPen.Create(MakeGDIColor(DP_COLOR_TEXT), 1.5);
            try
              Pen.SetLineCap(LineCapRound, LineCapRound, DashCapRound);
              var Turn:Single:=0;
              if FindControl(hWnd) is TComboBox then Turn:=ComboArrowProgress(TComboBox(FindControl(hWnd)));
              G.TranslateTransform(ArrowX,ArrowY+2);
              G.RotateTransform(-180*Turn);
              G.DrawLine(Pen,Single(-4),Single(-2),Single(0),Single(2));
              G.DrawLine(Pen,Single(0),Single(2),Single(4),Single(-2));
              G.ResetTransform;
            finally
              Pen.Free;
            end;
          finally
            G.Free;
          end;

          CurSel := SendMessage(hWnd, CB_GETCURSEL, 0, 0);
          if CurSel>=0 then
          begin
            TextLength:=SendMessage(hWnd,CB_GETLBTEXTLEN,CurSel,0);
            if TextLength<0 then TextLength:=0;
            SetLength(TextBuf,TextLength+1);
            SendMessage(hWnd,CB_GETLBTEXT,CurSel,NativeInt(PChar(TextBuf)));
          end
          else
          begin
            TextLength:=GetWindowTextLength(hWnd);
            SetLength(TextBuf,TextLength+1);
            GetWindowText(hWnd,PChar(TextBuf),TextLength+1);
          end;
          SetLength(TextBuf,TextLength);
          if (GetWindowLong(hWnd, GWL_STYLE) and $0003) = CBS_DROPDOWNLIST then TextBuf := Translate(TextBuf);

          SetBkMode(DC, TRANSPARENT);
          SetTextColor(DC, ColorToRGB(DP_COLOR_TEXT));
          SelectObject(DC, GetWindowFont(hWnd));
          TextR := Rect(R.Left + 10, R.Top, R.Right - 26, R.Bottom);
          var Flags := DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS;
          var ComboControl := FindControl(hWnd);
          if PlayerIsArabic and Assigned(ComboControl) and (ComboControl.BiDiMode <> bdLeftToRight) then
            Flags := Flags or DT_RIGHT or DT_RTLREADING;
          DrawText(DC, PChar(TextBuf), Length(TextBuf), TextR, Flags);
        finally
          if uMsg <> WM_PRINTCLIENT then EndPaint(hWnd, PS);
        end;
        Exit(0);
      end;
    WM_MOUSEMOVE:
      begin
        BeginHover(hWnd);
        Exit(0);
      end;
    WM_MOUSELEAVE:
      begin RemoveProp(hWnd, 'PlayerTheme.Hover'); InvalidateRect(hWnd, nil, False); Exit(0); end;
    WM_ERASEBKGND:
      Exit(1);
    WM_CTLCOLOREDIT, WM_CTLCOLORLISTBOX:
      begin
        DC := HDC(wParam);
        SetBkColor(DC, ColorToRGB(DP_COLOR_ELEVATED));
        SetTextColor(DC, ColorToRGB(DP_COLOR_TEXT));
        Exit(LRESULT(GDarkElevatedBrush));
      end;
    WM_NCDESTROY:
      RemoveWindowSubclass(hWnd, @DarkComboBoxSubclass, uIdSubclass);
  end;
  if (uMsg=WM_SETFOCUS) or (uMsg=WM_KILLFOCUS) then
  begin
    DefSubclassProc(hWnd,WM_SETREDRAW,0,0);
    try Result:=DefSubclassProc(hWnd,uMsg,wParam,lParam);
    finally DefSubclassProc(hWnd,WM_SETREDRAW,1,0); end;
    InvalidateRect(hWnd,nil,False);
    Exit;
  end;
  Result := DefSubclassProc(hWnd, uMsg, wParam, lParam);
end;

function DarkFormSubclass(hWnd: HWND; uMsg: UINT; wParam: WPARAM; lParam: LPARAM;
  uIdSubclass: UINT_PTR; dwRefData: DWORD_PTR): LRESULT; stdcall;
var
  DC: HDC;
begin
  case uMsg of
    WM_CTLCOLORSTATIC, WM_CTLCOLORDLG, WM_CTLCOLORBTN:
      begin
        DC := HDC(wParam);
        SetBkMode(DC, TRANSPARENT);
        SetTextColor(DC, ColorToRGB(DP_COLOR_TEXT));
        Exit(LRESULT(GDarkSurfaceBrush));
      end;
    WM_CTLCOLOREDIT, WM_CTLCOLORLISTBOX:
      begin
        DC := HDC(wParam);
        SetBkColor(DC, ColorToRGB(DP_COLOR_ELEVATED));
        SetTextColor(DC, ColorToRGB(DP_COLOR_TEXT));
        Exit(LRESULT(GDarkElevatedBrush));
      end;
    WM_NCDESTROY:
      RemoveWindowSubclass(hWnd, @DarkFormSubclass, uIdSubclass);
  end;
  Result := DefSubclassProc(hWnd, uMsg, wParam, lParam);
end;

type
  TTabDrawer = class
    class procedure GlobalDrawTab(Control: TCustomTabControl; TabIndex: Integer; const Rect: TRect; Active: Boolean);
  end;

  TComboDrawer = class
    class procedure GlobalDrawComboItem(Control: TWinControl; Index: Integer; Rect: TRect; State: TOwnerDrawState);
  end;

class procedure TComboDrawer.GlobalDrawComboItem(Control: TWinControl; Index: Integer; Rect: TRect; State: TOwnerDrawState);
var
  Cbo: TCustomComboBox;
  Canvas: TCanvas;
  Text: string;
  TextR: TRect;
begin
  if not (Control is TCustomComboBox) then Exit;
  Cbo := TCustomComboBox(Control);
  Canvas := TComboBox(Cbo).Canvas;

  if (odSelected in State) or (odFocused in State) then
  begin
    Canvas.Brush.Color := DP_COLOR_HOVER;
    Canvas.Font.Color := DP_COLOR_TEXT;
  end
  else
  begin
    Canvas.Brush.Color := DP_COLOR_ELEVATED;
    Canvas.Font.Color := DP_COLOR_TEXT;
  end;

  Canvas.FillRect(Rect);

  if (Index >= 0) and (Index < Cbo.Items.Count) then
    Text := Cbo.Items[Index]
  else if Control is TComboBox then
    Text := TComboBox(Control).Text
  else
    Text := '';

  Canvas.Font.Name := PlayerUIFont;
  Canvas.Font.Size := 9;
  TextR := Rect;
  Inc(TextR.Left, 8);
  Canvas.Brush.Style := bsClear;
  DrawText(Canvas.Handle, PChar(Text), Length(Text), TextR, DT_LEFT or DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS);
end;

class procedure TTabDrawer.GlobalDrawTab(Control: TCustomTabControl; TabIndex: Integer; const Rect: TRect; Active: Boolean);
var Caption: string;
begin
  Caption := '';
  if Control is TPageControl then Caption := TPageControl(Control).Pages[TabIndex].Caption;
  Control.Canvas.Font.Assign(TControlAccess(Control).Font);
  PaintTab(Control.Canvas.Handle, Rect, Caption, Active, Control.Parent is TCustomForm);
end;

type
  TPlayerPaintBinding = class(TComponent)
  private
    FControl: TWinControl;
    FOriginalProc: TWndMethod;
    procedure WindowProc(var Msg: TMessage);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

constructor TPlayerPaintBinding.Create(AOwner: TComponent);
begin
  inherited;
  Name := 'PlayerPaintBinding';
  FControl := TWinControl(AOwner);
  FOriginalProc := FControl.WindowProc;
  FControl.WindowProc := WindowProc;
end;

destructor TPlayerPaintBinding.Destroy;
begin
  FControl.WindowProc := FOriginalProc;
  inherited;
end;

procedure TPlayerPaintBinding.WindowProc(var Msg: TMessage);
var PaintMsg: TMessage;
begin
  if (Msg.Msg = CM_SHOWINGCHANGED) and (FControl is TTabSheet) and
     FControl.Showing and not (csDestroying in FControl.ComponentState) and
     (FControl.FindComponent('PlayerPageReady') = nil) then
    PreparePlayerPageAppearance(TTabSheet(FControl));
  if (csDestroying in FControl.ComponentState) and ((Msg.Msg=WM_PAINT) or (Msg.Msg=WM_PRINTCLIENT) or (Msg.Msg=WM_ERASEBKGND)) then
  begin
    if FControl.HandleAllocated then ValidateRect(FControl.Handle,nil);
    Msg.Result:=0; Exit;
  end;
  if (FControl is TPageControl) and HandlePaintedTabClick(TPageControl(FControl), Msg.Msg, Msg.LParam) then
  begin
    Msg.Result := 0;
    Exit;
  end;
  if Msg.Msg = WM_NCHITTEST then
  begin
    if (FControl is TPageControl) and PlayerIsArabic then
    begin
      var Page := TPageControl(FControl);
      var P := Page.ScreenToClient(Point(SmallInt(LoWord(Msg.LParam)), SmallInt(HiWord(Msg.LParam))));
      for var I := 0 to Page.PageCount - 1 do
        if Page.Pages[I].TabVisible and PtInRect(PaintedTabRect(Page, I), P) then
        begin
          Msg.Result := HTCLIENT;
          Exit;
        end;
    end;
    FOriginalProc(Msg);
    Exit;
  end;
  if (Msg.Msg=CN_DRAWITEM) and (FControl is TCustomComboBox) and (Msg.LParam<>0) then
  begin
    // DarkComboBoxSubclass paints the closed field. The native owner-draw
    // notification is only needed for the items in the popup list.
    if (PDrawItemStruct(Msg.LParam)^.itemState and ODS_COMBOBOXEDIT) <> 0 then
    begin
      Msg.Result := 1;
      Exit;
    end;
    PDrawItemStruct(Msg.LParam)^.itemState :=
      PDrawItemStruct(Msg.LParam)^.itemState and not ODS_FOCUS;
  end;
  // VCL PaintTo sends WM_PAINT with the destination HDC in WParam. BeginPaint
  // ignores that HDC and leaves snapshots white, including transition frames.
  if (Msg.Msg = WM_PAINT) and (Msg.WParam <> 0) then
  begin
    PaintMsg := Msg;
    PaintMsg.Msg := WM_PRINTCLIENT;
    WindowProc(PaintMsg);
    Msg.Result := PaintMsg.Result;
    Exit;
  end;
  if Msg.Msg = WM_ERASEBKGND then
  begin
    Msg.Result := 1;
    Exit;
  end;
  if (Msg.Msg = WM_PAINT) or (Msg.Msg = WM_PRINTCLIENT) then
  begin
    if (FControl is TCustomCheckBox) or (FControl is TRadioButton) then
      Msg.Result := DarkCheckSubclass(FControl.Handle, Msg.Msg, Msg.WParam, Msg.LParam, 0, 0)
    else if FControl is TCustomComboBox then
      Msg.Result := DarkComboBoxSubclass(FControl.Handle, Msg.Msg, Msg.WParam, Msg.LParam, 0, 0)
    else if (FControl is TCustomGroupBox) or (FControl is TPageControl) or (FControl is TTabSheet) then
      Msg.Result := DarkTabSheetSubclass(FControl.Handle, Msg.Msg, Msg.WParam, Msg.LParam, 0, 0)
    else
    begin
      FOriginalProc(Msg);
      Exit;
    end;
    Exit;
  end;
  FOriginalProc(Msg);
end;

procedure ThemeControl(Control: TControl); forward;

procedure PreparePlayerPageAppearance(Page: TTabSheet; Refresh: Boolean);
begin
  if Page.FindComponent('PlayerPageReady') <> nil then
  begin
    if Refresh then ThemeControl(Page);
    Exit;
  end;
  var Ready := TComponent.Create(Page);
  Ready.Name := 'PlayerPageReady';
  try
    ThemeControl(Page);
  except
    Ready.Free;
    raise;
  end;
end;
type
  TPageAppearanceBinding=class(TComponent)
  private
    Page:TPageControl; BeforeChange:TTabChangingEvent; AfterChange:TNotifyEvent;
    procedure Changing(Sender:TObject; var AllowChange:Boolean);
    procedure Changed(Sender:TObject);
  public
    constructor Create(AOwner:TComponent); override;
    destructor Destroy; override;
  end;
constructor TPageAppearanceBinding.Create(AOwner:TComponent);
begin
  inherited; Name:='PlayerPageAppearance'; Page:=TPageControl(AOwner);
  BeforeChange:=Page.OnChanging; AfterChange:=Page.OnChange;
  Page.OnChanging:=Changing; Page.OnChange:=Changed;
end;
destructor TPageAppearanceBinding.Destroy;
begin Page.OnChanging:=BeforeChange; Page.OnChange:=AfterChange; inherited; end;
procedure TPageAppearanceBinding.Changing(Sender:TObject; var AllowChange:Boolean);
begin
  if Assigned(BeforeChange) then BeforeChange(Sender,AllowChange);
end;
procedure TPageAppearanceBinding.Changed(Sender:TObject);
begin
  try
    // Complete deferred content before scheduling the next paint.
    if Assigned(AfterChange) then AfterChange(Sender);
    if (Page.ActivePage<>nil) and (Page.ActivePage.FindComponent('PlayerPageReady')=nil) then
      PreparePlayerPageAppearance(Page.ActivePage);
    var Host:=GetParentForm(Page,True);
    if (Host is TForm) and not (csDestroying in Host.ComponentState) then ApplyPlayerChrome(TForm(Host));
  finally
    if Page.Showing then
      RedrawWindow(Page.Handle, nil, 0, RDW_INVALIDATE or RDW_ALLCHILDREN);
  end;
end;

type
  TDialogEditFrame = class(TModernCardPanel)
  private
    FEdit: TEdit;
    FOriginal: TWndMethod;
    procedure EditProc(var Msg: TMessage);
  protected
    procedure Resize; override;
    procedure Notification(AComponent: TComponent; Operation: TOperation); override;
  public
    destructor Destroy; override;
    procedure CenterEdit;
  end;

destructor TDialogEditFrame.Destroy;
begin
  if (FEdit <> nil) and Assigned(FOriginal) then FEdit.WindowProc := FOriginal;
  FEdit := nil;
  inherited;
end;

procedure TDialogEditFrame.Notification(AComponent: TComponent; Operation: TOperation);
begin
  inherited;
  if (Operation = opRemove) and (AComponent = FEdit) then FEdit := nil;
end;

procedure TDialogEditFrame.EditProc(var Msg: TMessage);
begin
  FOriginal(Msg);
  // Neutral grey outline while typing, like the player's focused controls.
  case Msg.Msg of
    WM_SETFOCUS: BorderColor := $00808080; // neutral focus edge: no blue edges (owner)
    WM_KILLFOCUS: BorderColor := DP_COLOR_BORDER;
  end;
end;

procedure TDialogEditFrame.CenterEdit;
begin
  if FEdit = nil then Exit;
  var DC := GetDC(0);
  var PreviousFont := SelectObject(DC, FEdit.Font.Handle);
  var Metrics: TTextMetric;
  try
    if not GetTextMetrics(DC, Metrics) then Exit;
  finally
    SelectObject(DC, PreviousFont);
    ReleaseDC(0, DC);
  end;
  var Height := Metrics.tmHeight + MulDiv(2, CurrentPPI, 96);
  var Inset := MulDiv(7, CurrentPPI, 96);
  FEdit.SetBounds(Inset, (ClientHeight - Height) div 2, ClientWidth - 2 * Inset, Height);
end;

procedure TDialogEditFrame.Resize;
begin
  inherited;
  CenterEdit;
end;

procedure PreparePlayerEdit(Edit: TEdit);
begin
  if Edit.Parent is TDialogEditFrame then Exit;
  var Frame := TDialogEditFrame.Create(Edit.Owner);
  Frame.Parent := Edit.Parent;
  Frame.StyleElements := [];
  Frame.CardColor := DP_COLOR_ELEVATED;
  Frame.BorderColor := DP_COLOR_BORDER;
  Frame.CornerRadius := 6;
  Frame.Anchors := Edit.Anchors;
  Frame.BoundsRect := Edit.BoundsRect;
  TControlAccess(Frame).TabOrder := Edit.TabOrder;
  Edit.Parent := Frame;
  Edit.BorderStyle := bsNone;
  Edit.AutoSize := False;
  Edit.Align := alNone;
  Edit.Anchors := [akLeft, akTop];
  Frame.FEdit := Edit;
  Edit.FreeNotification(Frame);
  Frame.FOriginal := Edit.WindowProc;
  Edit.WindowProc := Frame.EditProc;
  if Edit.Focused then Frame.BorderColor := $00808080;
  Frame.CenterEdit;
end;

type
  // A plain list placed on a designed dialog: shown in the rounded card used
  // by Settings and the shortcut list, with hover and rounded selection rows
  // instead of the square native list and its dotted focus box.
  TDialogListFrame = class(TModernCardPanel)
  private
    FList: TListBox;
    FOriginal: TWndMethod;
    FHot: Integer;
    procedure ListProc(var Msg: TMessage);
    procedure DrawRow(Control: TWinControl; Index: Integer; Rect: TRect; State: TOwnerDrawState);
    procedure SetHot(Value: Integer);
  protected
    procedure Resize; override;
    procedure Notification(AComponent: TComponent; Operation: TOperation); override;
  public
    destructor Destroy; override;
  end;

destructor TDialogListFrame.Destroy;
begin
  if (FList <> nil) and Assigned(FOriginal) then FList.WindowProc := FOriginal;
  FList := nil;
  inherited;
end;

procedure TDialogListFrame.Notification(AComponent: TComponent; Operation: TOperation);
begin
  inherited;
  if (Operation = opRemove) and (AComponent = FList) then FList := nil;
end;

procedure TDialogListFrame.Resize;
begin
  inherited;
  if FList = nil then Exit;
  var Pad := MulDiv(6, CurrentPPI, 96);
  FList.SetBounds(Pad, Pad, Max(1, ClientWidth - 2 * Pad), Max(1, ClientHeight - 2 * Pad));
end;

procedure TDialogListFrame.SetHot(Value: Integer);
begin
  if (FList = nil) or (Value = FHot) then Exit;
  var Old := FHot;
  FHot := Value;
  if (Old >= 0) and (Old < FList.Items.Count) then
  begin var R := FList.ItemRect(Old); InvalidateRect(FList.Handle, @R, False); end;
  if (Value >= 0) and (Value < FList.Items.Count) then
  begin var R := FList.ItemRect(Value); InvalidateRect(FList.Handle, @R, False); end;
end;

procedure TDialogListFrame.ListProc(var Msg: TMessage);
begin
  if (Msg.Msg = CN_DRAWITEM) and (Msg.LParam <> 0) then
    PDrawItemStruct(Msg.LParam)^.itemState := PDrawItemStruct(Msg.LParam)^.itemState and not ODS_FOCUS;
  case Msg.Msg of
    WM_MOUSEMOVE:
      if FList <> nil then
      begin
        var Track: TTrackMouseEvent;
        Track.cbSize := SizeOf(Track);
        Track.dwFlags := TME_LEAVE;
        Track.hwndTrack := FList.Handle;
        Track.dwHoverTime := 0;
        TrackMouseEvent(Track);
        SetHot(FList.ItemAtPos(Point(SmallInt(LoWord(Msg.LParam)), SmallInt(HiWord(Msg.LParam))), True));
      end;
    WM_MOUSELEAVE: SetHot(-1);
  end;
  FOriginal(Msg);
end;

procedure TDialogListFrame.DrawRow(Control: TWinControl; Index: Integer; Rect: TRect; State: TOwnerDrawState);
begin
  if FList = nil then Exit;
  var Canvas := FList.Canvas;
  Canvas.Brush.Color := DP_COLOR_ELEVATED;
  Canvas.FillRect(Rect);
  if Index < 0 then Exit;
  var Radius := MulDiv(10, CurrentPPI, 96);
  if (odSelected in State) or (Index = FHot) then
  begin
    Canvas.Brush.Color := DP_COLOR_HOVER;
    Canvas.Pen.Color := DP_COLOR_HOVER;
    Canvas.RoundRect(Rect.Left + 2, Rect.Top + 2, Rect.Right - 2, Rect.Bottom - 2, Radius, Radius);
  end;
  var RTL := FList.BiDiMode <> bdLeftToRight;
  if odSelected in State then
  begin
    Canvas.Brush.Color := DP_COLOR_ACCENT;
    Canvas.Pen.Color := DP_COLOR_ACCENT;
    var MX := Rect.Left + 3;
    if RTL then MX := Rect.Right - 6;
    Canvas.RoundRect(MX, Rect.Top + MulDiv(9, CurrentPPI, 96), MX + 3,
      Rect.Bottom - MulDiv(9, CurrentPPI, 96), 3, 3);
  end;
  Canvas.Brush.Style := bsClear;
  Canvas.Font.Assign(FList.Font);
  Canvas.Font.Color := DP_COLOR_TEXT;
  var TextRect := Rect;
  InflateRect(TextRect, -MulDiv(12, CurrentPPI, 96), 0);
  var Flags: TTextFormat := [tfSingleLine, tfVerticalCenter, tfEndEllipsis, tfNoPrefix];
  if RTL then Include(Flags, tfRight) else Include(Flags, tfLeft);
  var Text := FList.Items[Index];
  Canvas.TextRect(TextRect, Text, Flags);
  Canvas.Brush.Style := bsSolid;
end;

procedure PreparePlayerList(List: TListBox);
begin
  if List.Parent is TDialogListFrame then
  begin
    // A later appearance pass repaints the body colour; keep the card colour.
    List.Color := DP_COLOR_ELEVATED;
    Exit;
  end;
  if not (List.Parent is TCustomForm) or
     (List.ClassType <> TListBox) or (List.Style <> lbStandard) or Assigned(List.OnDrawItem) then Exit;
  var Frame := TDialogListFrame.Create(List.Owner);
  Frame.FHot := -1;
  Frame.Parent := List.Parent;
  Frame.StyleElements := [];
  Frame.CardColor := DP_COLOR_ELEVATED;
  Frame.BorderColor := DP_COLOR_BORDER;
  Frame.CornerRadius := 12;
  Frame.Anchors := List.Anchors;
  Frame.Align := List.Align;
  Frame.BoundsRect := List.BoundsRect;
  TControlAccess(Frame).TabOrder := List.TabOrder;
  List.Align := alNone;
  List.Anchors := [akLeft, akTop];
  List.Parent := Frame;
  List.BorderStyle := bsNone;
  List.StyleElements := [];
  List.Color := DP_COLOR_ELEVATED;
  List.Style := lbOwnerDrawFixed;
  List.ItemHeight := MulDiv(32, List.CurrentPPI, 96);
  List.IntegralHeight := False;
  List.OnDrawItem := Frame.DrawRow;
  Frame.FList := List;
  List.FreeNotification(Frame);
  Frame.FOriginal := List.WindowProc;
  List.WindowProc := Frame.ListProc;
  Frame.Resize;
end;

procedure ThemeControl(Control: TControl);
var
  Children: TArray<TControl>;
begin
  if Control.Tag = PlayerThemeSkipTag then Exit;
  if Control is TWinControl then
  begin
    if ((Control is TCustomCheckBox) or
        (Control is TRadioButton) or
        (Control is TCustomComboBox) or (Control is TCustomGroupBox) or
        (Control is TPageControl) or (Control is TTabSheet)) and
       (Control.FindComponent('PlayerPaintBinding') = nil) then
      TPlayerPaintBinding.Create(Control);
    if StableDialogSurface(Control) and ((Control is TPanel) or (Control is TTabSheet) or
      (Control is TPageControl) or (Control is TCustomGroupBox)) then
      SetWindowLong(TWinControl(Control).Handle,GWL_STYLE,
        GetWindowLong(TWinControl(Control).Handle,GWL_STYLE) or WS_CLIPCHILDREN);
    // Native children render themselves. Buffering every child causes VCL to
    // ask them to WM_PRINTCLIENT, which otherwise bypasses custom dark paint.
    if Control is TCustomForm then
      TControlAccess(Control).DoubleBuffered := True
    else if not (Control is TCustomControl) then
      TControlAccess(Control).DoubleBuffered := False;
    TControlAccess(Control).Font.Color := DP_COLOR_TEXT;
    TControlAccess(Control).Font.Quality := fqClearTypeNatural;
    TControlAccess(Control).Color := DP_COLOR_SURFACE;

    if Control is TCustomEdit then
    begin
      Control.StyleElements := [];
      TControlAccess(Control).Color := DP_COLOR_ELEVATED;
    end;

    if Control is TCustomComboBox then
    begin
      Control.StyleElements := [];
      if Control is TComboBox then
      begin
        var Combo:=TComboBox(Control);
        if Combo.FindComponent('PlayerComboMenu')=nil then ConfigureComboMenu(Combo,Combo.Style=csDropDown);
        var Value:=Combo.Text;
        if Combo.Style <> csOwnerDrawFixed then Combo.Style := csOwnerDrawFixed;
        Combo.OnDrawItem:=TComboDrawer.GlobalDrawComboItem;
        var Index:=Combo.Items.IndexOf(Value);
        if (Index<0) and (Value<>'') then Index:=Combo.Items.Add(Value);
        Combo.ItemIndex:=Index;
        TComboBox(Control).ItemHeight := MulDiv(24, TComboBox(Control).CurrentPPI, 96);
      end;
      TControlAccess(Control).Color := DP_COLOR_ELEVATED;
      TControlAccess(Control).Font.Color := DP_COLOR_TEXT;
      SetWindowSubclass(TWinControl(Control).Handle, @DarkComboBoxSubclass, 5, 0);
    end;

    if (Control is TPlayerTextButton) and SameText(Control.Name, 'btnClose') then
      TPlayerTextButton(Control).Cancel := True;

    if Control is TListBox then
    begin
      TListBox(Control).BorderStyle := bsNone;
      PreparePlayerList(TListBox(Control));
    end;

    if Control is TPanel then
    begin
      Control.StyleElements := [];
      TPanel(Control).ParentBackground := False;
      TPanel(Control).BevelOuter := bvNone;
      // Buttons paint their rounded corners with this colour.
      if PlayerActionBar(Control) then
      begin
        TPanel(Control).Color := DP_COLOR_ELEVATED;
        // One action-bar standard for every popup: 56 px band, 32 px buttons
        // 12 px from its top. Older designed bars (45-48 px, 28 px buttons)
        // grow and the window grows with them so the content keeps its room.
        var Host := GetParentForm(Control);
        if Host <> nil then
        begin
          var BarHeight := MulDiv(56, Host.CurrentPPI, 96);
          var ButtonHeight := MulDiv(32, Host.CurrentPPI, 96);
          if Control.Height < BarHeight then
          begin
            var Grow := BarHeight - Control.Height;
            Control.Height := BarHeight;
            if Host.BorderStyle in [bsDialog, bsSingle, bsToolWindow] then
              Host.ClientHeight := Host.ClientHeight + Grow;
          end;
          if Control.Tag = $AB then ArrangePlayerActionBar(TPanel(Control), Host, 18)
          else ArrangePlayerActionBar(TPanel(Control), Host, 12);
        end;
      end
      else TPanel(Control).Color := DP_COLOR_SURFACE;
      SetWindowSubclass(TPanel(Control).Handle, @DarkTabSheetSubclass, 5, 0);
    end;

    if Control is TPageControl then
    begin
      Control.StyleElements := [];
      var AnyTabVisible := TPageControl(Control).PageCount = 0;
      for var I := 0 to TPageControl(Control).PageCount - 1 do
        if TPageControl(Control).Pages[I].TabVisible then
        begin
          AnyTabVisible := True;
          Break;
        end;
      if AnyTabVisible then
      begin
        TPageControl(Control).OwnerDraw := True;
        TPageControl(Control).TabHeight := MulDiv(32, TPageControl(Control).CurrentPPI, 96);
        TPageControl(Control).TabWidth := MulDiv(120, TPageControl(Control).CurrentPPI, 96);
        TPageControl(Control).OnDrawTab := TTabDrawer.GlobalDrawTab;
        SetWindowTheme(TPageControl(Control).Handle, '', '');
      end;
      EnablePageTransitions(TPageControl(Control));
      if Control.FindComponent('PlayerPageAppearance')=nil then TPageAppearanceBinding.Create(Control);
      SetWindowSubclass(TPageControl(Control).Handle, @DarkTabSheetSubclass, 4, 0);
    end;

    if Control is TTabSheet then
    begin
      Control.StyleElements := [];
      TControlAccess(Control).ParentBackground := False;
      TControlAccess(Control).Color := DP_COLOR_SURFACE;
      SetWindowTheme(TTabSheet(Control).Handle, '', '');
      SetWindowSubclass(TTabSheet(Control).Handle, @DarkTabSheetSubclass, 3, 0);
    end;

    if (Control is TCustomCheckBox) or (Control is TRadioButton) then
    begin
      Control.StyleElements := [];
      TControlAccess(Control).Font.Color := DP_COLOR_TEXT;
      TControlAccess(Control).Color := DP_COLOR_SURFACE;
      SetWindowTheme(TWinControl(Control).Handle, '', '');
      SetWindowSubclass(TWinControl(Control).Handle, @DarkCheckSubclass, 9, 0);
    end;

    if Control is TCustomGroupBox then
    begin
      Control.StyleElements := [];
      TControlAccess(Control).ParentBackground := False;
      TControlAccess(Control).Font.Color := DP_COLOR_TEXT;
      TControlAccess(Control).Color := DP_COLOR_SURFACE;
      SetWindowTheme(TGroupBox(Control).Handle, '', '');
      SetWindowSubclass(TGroupBox(Control).Handle, @DarkTabSheetSubclass, 6, 0);
    end;

    SetLength(Children, TWinControl(Control).ControlCount);
    for var I := 0 to High(Children) do Children[I] := TWinControl(Control).Controls[I];
    for var Child in Children do
    begin
      if Child is TTabSheet then
      begin
        if Child.FindComponent('PlayerPaintBinding') = nil then
          TPlayerPaintBinding.Create(Child);
        if (TTabSheet(Child).PageControl = nil) or
           (TTabSheet(Child).PageControl.ActivePage = Child) then
          PreparePlayerPageAppearance(TTabSheet(Child));
      end
      else
        ThemeControl(Child);
    end;

    if (Control is TEdit) and (Control.Parent is TPlayerDropList) then
      TEdit(Control).Color := DP_COLOR_ELEVATED;

    if (Control is TEdit) and not (Control.Parent is TModernCardPanel) and
       not (Control.Parent is TPlayerDropList) then
    begin
      PreparePlayerEdit(TEdit(Control));
    end;
  end
  else if Control is TLabel then
  begin
    Control.StyleElements := [];
    TLabel(Control).Font.Color := DP_COLOR_TEXT;
    TLabel(Control).Font.Quality := fqClearTypeNatural;
    TLabel(Control).Transparent := True;
  end;
end;

procedure RehookControl(Control: TControl);
var I: Integer; W: TWinControl; Existing: DWORD_PTR; Ready: Boolean;
begin
  if not (Control is TWinControl) or (Control.Tag = PlayerThemeSkipTag) then Exit;
  W := TWinControl(Control);
  if (Control is TTabSheet) and (TTabSheet(Control).PageControl<>nil) and
    (TTabSheet(Control).PageControl.ActivePage<>Control) then Exit;
  if StableDialogSurface(Control) and
    ((Control is TPanel) or (Control is TTabSheet) or (Control is TPageControl) or
     (Control is TCustomGroupBox)) then
    SetWindowLong(W.Handle, GWL_STYLE, GetWindowLong(W.Handle, GWL_STYLE) or WS_CLIPCHILDREN);
  Ready:=False;
  if (Control is TCustomCheckBox) or (Control is TRadioButton) then Ready:=GetWindowSubclass(W.Handle,@DarkCheckSubclass,9,Existing)
  else if Control is TPageControl then Ready:=GetWindowSubclass(W.Handle,@DarkTabSheetSubclass,4,Existing);
  if not Ready and ((Control is TCustomCheckBox) or
     (Control is TRadioButton) or (Control is TPageControl)) then
    SetWindowTheme(W.Handle, '', '');
  if (Control is TCustomCheckBox) or (Control is TRadioButton) then
    SetWindowSubclass(W.Handle, @DarkCheckSubclass, 9, 0)
  else if Control is TCustomComboBox then SetWindowSubclass(W.Handle, @DarkComboBoxSubclass, 5, 0)
  else if (Control is TPanel) or (Control is TTabSheet) or
    (Control is TPageControl) or (Control is TCustomGroupBox) then
    SetWindowSubclass(W.Handle, @DarkTabSheetSubclass, 4, 0);
  for I := 0 to W.ControlCount - 1 do RehookControl(W.Controls[I]);
end;

type
  TPlayerThemeBinding = class(TComponent)
  private
    FPreviousShow: TNotifyEvent;
    procedure Shown(Sender: TObject);
  public
    constructor Create(AOwner: TComponent); override;
  end;

constructor TPlayerThemeBinding.Create(AOwner: TComponent);
begin
  inherited;
  Name := 'PlayerAppearanceBinding';
  FPreviousShow := TForm(AOwner).OnShow;
  TForm(AOwner).OnShow := Shown;
end;

procedure TPlayerThemeBinding.Shown(Sender: TObject);
var Form: TForm; DarkMode: Integer; Existing: DWORD_PTR; NeedsBind: Boolean;
begin
  if csDestroying in Owner.ComponentState then Exit;
  if Assigned(FPreviousShow) then FPreviousShow(Sender);
  Form := TForm(Owner);
  if (Form <> Application.MainForm) and (Form.Parent = nil) then
  begin
    HidePlaybackOSD;
    if Assigned(Application.MainForm) then
      for var I := 0 to Application.MainForm.ComponentCount - 1 do
        if Application.MainForm.Components[I] is TPlayerFlyout then
          TPlayerFlyout(Application.MainForm.Components[I]).Dismiss;
  end;
  DarkMode := Ord(not PlayerLightTheme);
  DwmSetWindowAttribute(Form.Handle, 20, @DarkMode, SizeOf(DarkMode));
  EnableDwmRoundedCorners(Form.Handle);
  NeedsBind:=not GetWindowSubclass(Form.Handle,@DarkFormSubclass,100,Existing);
  SetWindowSubclass(Form.Handle, @DarkFormSubclass, 100, 0);
  // ShowModal can recreate every HWND when assigning its popup owner. Rebind
  // paint handlers after that, without reparenting or rebuilding any controls.
  if NeedsBind then
  begin
    RehookControl(Form);
    ApplyPlayerChrome(Form);
  end;
end;

procedure ApplyPlayerAppearance(Form: TForm; MirrorChildren: Boolean);
var
  DarkMode: Integer;
begin
  if Form.PopupMode<>pmExplicit then Form.PopupMode := pmAuto;
  Form.StyleElements := [];
  Form.Color := DP_COLOR_SURFACE;
  Form.Font.Name := PlayerUIFont;
  Form.Font.Quality := fqClearTypeNatural;
  Form.Font.Color := DP_COLOR_TEXT;
  if MirrorChildren and PlayerIsArabic and (Form.FindComponent('PlayerAppearanceBinding') = nil) then
    Form.FlipChildren(True);
  LocalizeControls(Form);
  DarkMode := Ord(not PlayerLightTheme);
  // DWMWA_USE_IMMERSIVE_DARK_MODE = 20
  DwmSetWindowAttribute(Form.Handle, 20, @DarkMode, SizeOf(DarkMode));
  EnableDwmRoundedCorners(Form.Handle);
  SetWindowSubclass(Form.Handle, @DarkFormSubclass, 100, 0);
  ThemeControl(Form);
  StyleDarkMemos(Form);
  if Form.FindComponent('PlayerAppearanceBinding') = nil then
    TPlayerThemeBinding.Create(Form);
  ApplyPlayerChrome(Form);
end;

procedure TPlayerHint.CreateParams(var Params: TCreateParams);
begin
  inherited;
  Params.Style := Params.Style and not WS_BORDER;
  Params.ExStyle := Params.ExStyle or WS_EX_NOACTIVATE or WS_EX_TRANSPARENT or WS_EX_LAYERED;
  Params.WindowClass.Style := Params.WindowClass.Style and not CS_DROPSHADOW;
end;

function CreateHintFont(PPI: Integer): HFONT;
begin
  Result := CreateFont(-MulDiv(13, PPI, 96), 0, 0, 0, FW_NORMAL, 0, 0, 0,
    DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_NATURAL_QUALITY,
    DEFAULT_PITCH or FF_DONTCARE, PChar(PlayerUIFont));
end;

function TPlayerHint.MeasureCard(const Text: string; PPI: Integer): TRect;
var
  Font: HFONT;
  DC: HDC;
  Previous: HGDIOBJ;
begin
  DC := CreateCompatibleDC(0);
  Font := CreateHintFont(PPI);
  Previous := SelectObject(DC, Font);
  try
    Result := Rect(0, 0, MulDiv(320, PPI, 96), 0);
    var Flags := DT_NOPREFIX or DT_WORDBREAK;
    if PlayerIsArabic then Flags := Flags or DT_RTLREADING;
    DrawText(DC, PChar(Text), Length(Text), Result, Flags or DT_CALCRECT);
    Inc(Result.Right, MulDiv(24, PPI, 96));
    Inc(Result.Bottom, MulDiv(12, PPI, 96));
  finally
    SelectObject(DC, Previous);
    DeleteObject(Font);
    DeleteDC(DC);
  end;
end;

procedure TPlayerHint.ShowCard(const Bounds: TRect; const Text: string; PPI: Integer; OwnerWindow: HWND);
var
  Info: TBitmapInfo;
  Bits: Pointer;
  DC: HDC;
  DIB, Previous: HGDIOBJ;
  Bitmap: TGPBitmap;
  G: TGPGraphics;
  Path: TGPGraphicsPath;
  Fill: TGPSolidBrush;
  Font: HFONT;
  PreviousFont: HGDIOBJ;
  TextBounds, Measured: TRect;
  Pixel: PCardinal;
  Blend: TBlendFunction;
  Dest, Origin: TPoint;
  Size: TSize;
  W, H, D: Single;
begin
  Size.cx := Bounds.Width;
  Size.cy := Bounds.Height;
  ZeroMemory(@Info, SizeOf(Info));
  Info.bmiHeader.biSize := SizeOf(TBitmapInfoHeader);
  Info.bmiHeader.biWidth := Size.cx;
  Info.bmiHeader.biHeight := -Size.cy;
  Info.bmiHeader.biPlanes := 1;
  Info.bmiHeader.biBitCount := 32;
  DC := CreateCompatibleDC(0);
  if DC = 0 then Exit;
  try
    DIB := CreateDIBSection(DC, Info, DIB_RGB_COLORS, Bits, 0, 0);
    if DIB = 0 then Exit;
    Previous := SelectObject(DC, DIB);
    try
      Bitmap := TGPBitmap.Create(Size.cx, Size.cy, Size.cx * 4, PixelFormat32bppPARGB, Bits);
      try
        G := TGPGraphics.Create(Bitmap);
        Path := TGPGraphicsPath.Create;
        Fill := TGPSolidBrush.Create(MakeGDIColor(DP_COLOR_BORDER));
        try
          G.Clear(0);
          G.SetSmoothingMode(SmoothingModeAntiAlias);
          W := Size.cx - 1;
          H := Size.cy - 1;
          D := 16 * PPI / 96;
          Path.AddArc(0.5, 0.5, D, D, 180, 90);
          Path.AddArc(W - D + 0.5, 0.5, D, D, 270, 90);
          Path.AddArc(W - D + 0.5, H - D + 0.5, D, D, 0, 90);
          Path.AddArc(0.5, H - D + 0.5, D, D, 90, 90);
          Path.CloseFigure;
          var Edge := TGPPen.Create(MakeGDIColor(DP_COLOR_BORDER), 1);
          try
            Fill.SetColor(MakeGDIColor(DP_COLOR_ELEVATED));
            G.FillPath(Fill, Path);
            G.DrawPath(Edge, Path);
          finally Edge.Free; end;
        finally
          Fill.Free;
          Path.Free;
          G.Free;
        end;
      finally Bitmap.Free; end;
      Font := CreateHintFont(PPI);
      PreviousFont := SelectObject(DC, Font);
      try
        SetBkMode(DC, TRANSPARENT);
        SetTextColor(DC, ColorToRGB(DP_COLOR_TEXT));
        TextBounds := Rect(MulDiv(10, PPI, 96), 0,
          Size.cx - MulDiv(10, PPI, 96), Size.cy);
        Measured := TextBounds;
        var Flags := DT_NOPREFIX or DT_WORDBREAK;
        if PlayerIsArabic then Flags := Flags or DT_RTLREADING;
        DrawText(DC, PChar(Text), Length(Text), Measured, Flags or DT_CALCRECT);
        TextBounds.Top := Max(2, (Size.cy - Measured.Height) div 2);
        TextBounds.Bottom := Min(Size.cy - 2, TextBounds.Top + Measured.Height);
        DrawText(DC, PChar(Text), Length(Text), TextBounds, Flags or DT_CENTER);
        GdiFlush;
        // GDI text may clear alpha. Restore it only within the opaque interior.
        for var Y := TextBounds.Top to TextBounds.Bottom - 1 do
        begin
          Pixel := PCardinal(NativeUInt(Bits) + NativeUInt(Y * Size.cx + TextBounds.Left) * SizeOf(Cardinal));
          for var X := TextBounds.Left to TextBounds.Right - 1 do
          begin
            Pixel^ := Pixel^ or $FF000000;
            Inc(Pixel);
          end;
        end;
      finally
        SelectObject(DC, PreviousFont);
        DeleteObject(Font);
      end;
      Caption := Text;
      SetWindowLongPtr(Handle, GWLP_HWNDPARENT, LONG_PTR(OwnerWindow));
      Dest := Bounds.TopLeft;
      Origin := Point(0, 0);
      Blend.BlendOp := AC_SRC_OVER;
      Blend.BlendFlags := 0;
      Blend.SourceConstantAlpha := 255;
      Blend.AlphaFormat := AC_SRC_ALPHA;
      UpdateLayeredWindow(Handle, 0, @Dest, @Size, DC, @Origin, 0, @Blend, ULW_ALPHA);
    finally
      SelectObject(DC, Previous);
      DeleteObject(DIB);
    end;
  finally
    DeleteDC(DC);
  end;
  ShowWindow(Handle, SW_SHOWNOACTIVATE);
end;

constructor TPlayerHintTracker.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  Interval := 120;
  Enabled := False;
  OnTimer := Track;
  FPopup := TPlayerHint.Create(Self);
end;

procedure TPlayerHintTracker.Track(Sender: TObject);
begin
  // Hint tracking handled by VCL hint window.
end;

// Replaces the light blue with the user's colour, kept readable on the theme.
procedure ApplyAccentChoice(Choice: Integer);

  function Mix(A, B: TColor; Part: Single): TColor;
  begin
    Result := RGB(Round(GetRValue(A) + (GetRValue(B) - GetRValue(A)) * Part),
      Round(GetGValue(A) + (GetGValue(B) - GetGValue(A)) * Part),
      Round(GetBValue(A) + (GetBValue(B) - GetBValue(A)) * Part));
  end;

  function Luma(C: TColor): Integer;
  begin
    Result := (GetRValue(C) * 3 + GetGValue(C) * 6 + GetBValue(C)) div 10;
  end;

begin
  if (Choice < 0) or (Choice > $FFFFFF) then Exit;
  var Colour := TColor(Choice);
  if PlayerLightTheme then
  begin
    while Luma(Colour) > 110 do Colour := Mix(Colour, clBlack, 0.12);
    DP_COLOR_ACCHOVER := Mix(Colour, clBlack, 0.1);
    DP_COLOR_ACCPRESS := Mix(Colour, clBlack, 0.2);
    DP_COLOR_ACCSOFT := Mix(Colour, clWhite, 0.86);
  end
  else
  begin
    while Luma(Colour) < 120 do Colour := Mix(Colour, clWhite, 0.12);
    DP_COLOR_ACCHOVER := Mix(Colour, clWhite, 0.22);
    DP_COLOR_ACCPRESS := Mix(Colour, clBlack, 0.18);
  end;
  DP_COLOR_ACCENT := Colour;
end;

procedure ApplyPlayerAccent(Choice: Integer);
begin
  if PlayerLightTheme then
  begin
    DP_COLOR_ACCENT := $00A06200; DP_COLOR_ACCHOVER := $00945600;
    DP_COLOR_ACCPRESS := $00854B00; DP_COLOR_ACCSOFT := $00F9E7D5;
  end
  else
  begin
    DP_COLOR_ACCENT := $00FFCD60; DP_COLOR_ACCHOVER := $00FFDA85;
    DP_COLOR_ACCPRESS := $00D8A842; DP_COLOR_ACCSOFT := $00383838;
  end;
  ApplyAccentChoice(Choice);
end;

procedure LoadPlayerPalette;
var
  Settings: TAppSettings;
  Accent: Integer;
  Registry: TRegistry;
  Theme: Integer;
begin
  Settings := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try
    Theme := Settings.ReadInteger('Interface', 'Theme', 0);
    Accent := Settings.ReadInteger('Interface', 'AccentColor', -1);
  finally
    Settings.Free;
  end;
  PlayerLightTheme := Theme = 1;
  if Theme <> 2 then
    if Theme <> 1 then
    begin
      Registry := TRegistry.Create(KEY_READ);
      try
        Registry.RootKey := HKEY_CURRENT_USER;
        if Registry.OpenKeyReadOnly('Software\Microsoft\Windows\CurrentVersion\Themes\Personalize') and
          (Registry.GetDataType('AppsUseLightTheme') = rdInteger) then
          PlayerLightTheme := Registry.ReadInteger('AppsUseLightTheme') <> 0
        else
          PlayerLightTheme := ColorToRGB(clWindow) = clWhite;
      finally
        Registry.Free;
      end;
    end;
  if not PlayerLightTheme then
  begin
    DP_COLOR_BG := $00181818;
    DP_COLOR_SURFACE := $00202020;
    DP_COLOR_ELEVATED := $00292929;
    DP_COLOR_HOVER := $00343434;
    DP_COLOR_BORDER := $00383838;
    DP_COLOR_SCROLL := $00787878;
    DP_COLOR_TEXT := $00ECECEC;
    DP_COLOR_MUTED := $00ABABAB;
    DP_COLOR_ACCENT := $00FFCD60;
    DP_COLOR_ACCHOVER := $00FFDA85;
    DP_COLOR_ACCPRESS := $00D8A842;
    DP_COLOR_ACCSOFT := $00383838;
    DP_COLOR_HEAD_A := DP_COLOR_BG;
    DP_COLOR_HEAD_B := DP_COLOR_BG;
    DeleteObject(GDarkSurfaceBrush);
    DeleteObject(GDarkElevatedBrush);
    GDarkSurfaceBrush := CreateSolidBrush(ColorToRGB(DP_COLOR_SURFACE));
    GDarkElevatedBrush := CreateSolidBrush(ColorToRGB(DP_COLOR_ELEVATED));
    ApplyAccentChoice(Accent);
    Exit;
  end;

  DP_COLOR_BG := $00F5F3F1;
  DP_COLOR_SURFACE := $00FCFAF8;
  DP_COLOR_ELEVATED := $00FFFFFF;
  DP_COLOR_HOVER := $00F9EDE1;
  DP_COLOR_BORDER := $00D8D1C9;
  DP_COLOR_SCROLL := $00857A70;
  DP_COLOR_TEXT := $00261D16;
  DP_COLOR_MUTED := $0062564C;
  DP_COLOR_ACCENT := $00A06200;
  DP_COLOR_ACCHOVER := $00945600;
  DP_COLOR_ACCPRESS := $00854B00;
  DP_COLOR_ACCSOFT := $00F9E7D5;
  DP_COLOR_HEAD_A := DP_COLOR_BG;
  DP_COLOR_HEAD_B := DP_COLOR_BG;
  DeleteObject(GDarkSurfaceBrush);
  DeleteObject(GDarkElevatedBrush);
  GDarkSurfaceBrush := CreateSolidBrush(ColorToRGB(DP_COLOR_SURFACE));
  GDarkElevatedBrush := CreateSolidBrush(ColorToRGB(DP_COLOR_ELEVATED));
  ApplyAccentChoice(Accent);
end;

procedure DismissPlayerHint;
begin
  var Tracker := TPlayerHintTracker(Application.FindComponent('PlayerHintTracker'));
  if not Assigned(Tracker) then Exit;
  Tracker.Enabled := False;
  Tracker.FPopup.ReleaseHandle;
end;

procedure InitializePlayerAppearance;
begin
  LoadPlayerPalette;
  TStyleManager.FormBorderStyle := fbsSystemStyle;
  TStyleManager.SystemHooks := [];
  Application.ShowHint := False;
  if Application.FindComponent('PlayerHintTracker') = nil then
  begin
    var Tracker := TPlayerHintTracker.Create(Application);
    Tracker.Name := 'PlayerHintTracker';
    Tracker.Enabled := True;
  end;
end;

procedure AddDialogActions(Dialog: TForm; Primary, Secondary: TPlayerTextButton;
  Content: TControl);
begin
  // The one action band for every player popup (owner: one central style):
  // a self-painting elevated strip with a top divider, rounded buttons whose
  // corners are painted with that strip's colour, and roomy padding. A TPanel
  // footer is repainted with the body colour by ThemeControl, which left
  // square corner patches around the buttons.
  var PPI := Dialog.CurrentPPI;
  var Margin := MulDiv(18, PPI, 96);
  var ButtonHeight := MulDiv(32, PPI, 96);
  var Gap := MulDiv(12, PPI, 96);
  var Pad := MulDiv(12, PPI, 96);
  var ContentGap := MulDiv(16, PPI, 96);
  if Content.Left = 0 then ContentGap := 0;
  var Footer := TModernCardPanel.Create(Dialog);
  Footer.Parent := Dialog;
  Footer.CardColor := DP_COLOR_ELEVATED;
  Footer.BorderColor := DP_COLOR_ELEVATED;
  Footer.CornerRadius := 0;
  Footer.SetBounds(0, Content.BoundsRect.Bottom + ContentGap, Dialog.ClientWidth,
    ButtonHeight + 2 * Pad);
  Dialog.ClientHeight := Footer.Top + Footer.Height;
  var Divider := TShape.Create(Dialog);
  Divider.Parent := Footer;
  Divider.Pen.Style := psClear;
  Divider.Brush.Color := DP_COLOR_BORDER;
  Divider.SetBounds(0, 0, Footer.Width, 1);
  // Dialog buttons use the dialog text size (as the list/body and the designed
  // windows' buttons do); the button default 9 pt rendered visibly smaller.
  Primary.Font.Size := Dialog.Font.Size;
  if Assigned(Secondary) then Secondary.Font.Size := Dialog.Font.Size;
  var ButtonWidth := PlayerActionButtonWidth([Primary, Secondary], Dialog);
  ButtonWidth := Min(ButtonWidth, (Footer.Width - 2 * Margin - Gap) div 2);
  Primary.Parent := Footer;
  Primary.SetBounds(Footer.Width - Margin - ButtonWidth, Pad, ButtonWidth, ButtonHeight);
  if Assigned(Secondary) then
  begin
    Secondary.Parent := Footer;
    Secondary.SetBounds(Primary.Left - Gap - ButtonWidth, Pad, ButtonWidth, ButtonHeight);
  end;
  ApplyPlayerAppearance(Dialog, PlayerIsArabic);
  Footer.CardColor := DP_COLOR_ELEVATED;
  // Appearance can wrap the content (an edit moves into its rounded frame), so
  // measure the outermost wrapper; otherwise the footer covers the field.
  var Box := Content;
  while (Box.Parent <> nil) and (Box.Parent <> Dialog) and (Box.Parent <> Footer) do Box := Box.Parent;
  Dialog.ClientHeight := Box.BoundsRect.Bottom + ContentGap + Footer.Height;
  Footer.Anchors := [akLeft, akRight, akBottom];
  Divider.Anchors := [akLeft, akTop, akRight];
  // The custom title bar changes the client area on fixed dialogs.
  Footer.SetBounds(0, Dialog.ClientHeight - Footer.Height, Dialog.ClientWidth, Footer.Height);
end;

procedure AddPlayerDialogActions(Dialog: TForm; Primary, Secondary, Content: TObject);
begin
  AddDialogActions(Dialog, Primary as TPlayerTextButton, TPlayerTextButton(Secondary), Content as TControl);
end;

procedure PlayerMessage(const Text: string);
var
  Dialog: TForm;
  Body: TLabel;
  Button: TPlayerTextButton;
  Scale, ContentHeight: Integer;
begin
  Dialog := TPlayerWindow.CreateNew(Application);
  try
    Dialog.Caption := 'VLC Modern';
    Dialog.BorderStyle := bsDialog;
    Dialog.Position := poMainFormCenter;
    Dialog.Font.Name := PlayerUIFont;
    Dialog.Font.Size := 10;
    Dialog.Color := DP_COLOR_SURFACE;
    Scale := Dialog.CurrentPPI;
    if Length(Text) > 500 then Dialog.ClientWidth := Min(Screen.WorkAreaWidth - MulDiv(80, Scale, 96), MulDiv(620, Scale, 96))
    else Dialog.ClientWidth := MulDiv(460, Scale, 96);

    var Card := TModernCardPanel.Create(Dialog);
    Card.Parent := Dialog;
    Card.CardColor := DP_COLOR_ELEVATED;
    Card.BorderColor := DP_COLOR_BORDER;
    Card.CornerRadius := 12;

    var Badge := TModernCardPanel.Create(Dialog);
    Badge.Parent := Card;
    Badge.CardColor := DP_COLOR_ACCSOFT;
    Badge.BorderColor := DP_COLOR_ACCSOFT;
    Badge.CornerRadius := 18;
    var Mark := TLabel.Create(Dialog);
    Mark.Parent := Badge;
    Mark.Alignment := taCenter;
    Mark.Layout := tlCenter;
    Mark.Font.Name := PlayerUIFont;
    Mark.Font.Size := 13;
    Mark.Font.Style := [fsBold];
    Mark.Font.Color := DP_COLOR_ACCENT;
    Mark.Caption := '?';
    var CardW := Dialog.ClientWidth - MulDiv(32, Scale, 96);
    var BadgeSize := MulDiv(36, Scale, 96);
    var BadgeX := MulDiv(18, Scale, 96);

    Badge.SetBounds(BadgeX, MulDiv(20, Scale, 96), BadgeSize, BadgeSize);
    Mark.AutoSize := False;
    Mark.SetBounds(0, 0, BadgeSize, BadgeSize);

    Body := TLabel.Create(Dialog);
    Body.Parent := Card;
    Body.AutoSize := False;
    Body.WordWrap := True;
    Body.Font.Name := PlayerUIFont;
    Body.Font.Size := 10;
    Body.Font.Color := DP_COLOR_TEXT;
    Body.Caption := LocalizeMessageText(Text);
    if PlayerIsArabic then Body.Alignment := taRightJustify;
    var BodyWidth := CardW - MulDiv(88, Scale, 96);
    var CalcRect := Rect(0, 0, BodyWidth, 0);
    Dialog.Canvas.Font.Assign(Body.Font);
    DrawText(Dialog.Canvas.Handle, PChar(Body.Caption), Length(Body.Caption), CalcRect,
      DT_WORDBREAK or DT_CALCRECT or DT_NOPREFIX);
    ContentHeight := Max(MulDiv(44, Scale, 96), CalcRect.Height + MulDiv(8, Scale, 96));
    var BodyX := MulDiv(68, Scale, 96);

    Body.SetBounds(BodyX, MulDiv(20, Scale, 96), BodyWidth, ContentHeight);
    Card.SetBounds(MulDiv(16, Scale, 96), MulDiv(16, Scale, 96),
      CardW, ContentHeight + MulDiv(40, Scale, 96));

    Button := TPlayerTextButton.Create(Dialog);
    Button.Parent := Dialog;
    Button.Caption := Translate('OK');
    Button.IsAccent := True;
    Button.Default := True;
    Button.Cancel := True;
    Button.ModalResult := mrOk;
    AddDialogActions(Dialog, Button, nil, Card);
    Dialog.ShowModal;
  finally
    Dialog.Free;
  end;
end;

function PlayerConfirm(const Title, Text: string): Boolean;
var
  Dialog: TForm;
  Body: TLabel;
  BtnOk, BtnCancel: TPlayerTextButton;
  Scale, ContentHeight: Integer;
begin
  Dialog := TPlayerWindow.CreateNew(Application);
  try
    Dialog.Caption := Translate(Title);
    Dialog.BorderStyle := bsDialog;
    Dialog.Position := poMainFormCenter;
    Dialog.Font.Name := PlayerUIFont;
    Dialog.Font.Size := 10;
    Dialog.Color := DP_COLOR_SURFACE;
    Scale := Dialog.CurrentPPI;
    Dialog.ClientWidth := MulDiv(540, Scale, 96);

    var Card := TPanel.Create(Dialog);
    Card.Parent := Dialog;
    Card.BevelOuter := bvNone;
    Card.ParentBackground := False;
    Card.StyleElements := [];
    Card.Color := DP_COLOR_ELEVATED;

    var Badge := TModernCardPanel.Create(Dialog);
    Badge.Parent := Card;
    Badge.CardColor := DP_COLOR_ACCSOFT;
    Badge.BorderColor := DP_COLOR_ACCSOFT;
    Badge.CornerRadius := 25;
    var Mark := TLabel.Create(Dialog);
    Mark.Parent := Badge;
    Mark.Alignment := taCenter;
    Mark.Layout := tlCenter;
    Mark.Font.Name := PlayerUIFont;
    Mark.Font.Size := 22;
    Mark.Font.Style := [];
    Mark.Font.Color := DP_COLOR_ACCENT;
    Mark.Caption := '?';
    var CardW := Dialog.ClientWidth;
    var BadgeSize := MulDiv(50, Scale, 96);

    Body := TLabel.Create(Dialog);
    Body.Parent := Card;
    Body.AutoSize := False;
    Body.WordWrap := True;
    Body.Layout := tlCenter;
    Body.Font.Name := PlayerUIFont;
    Body.Font.Size := 12;
    Body.Font.Color := DP_COLOR_TEXT;
    Body.Caption := LocalizeMessageText(Text);
    if PlayerIsArabic then Body.Alignment := taRightJustify;
    var BodyWidth := CardW - MulDiv(130, Scale, 96);
    var CalcRect := Rect(0, 0, BodyWidth, 0);
    Dialog.Canvas.Font.Assign(Body.Font);
    DrawText(Dialog.Canvas.Handle, PChar(Body.Caption), Length(Body.Caption), CalcRect,
      DT_WORDBREAK or DT_CALCRECT or DT_NOPREFIX);
    ContentHeight := Max(BadgeSize, CalcRect.Height + MulDiv(4, Scale, 96));
    var CardH := ContentHeight + MulDiv(64, Scale, 96);

    var BadgeX := MulDiv(30, Scale, 96);
    var BodyX := MulDiv(96, Scale, 96);
    Badge.SetBounds(BadgeX, (CardH - BadgeSize) div 2, BadgeSize, BadgeSize);
    Mark.AutoSize := False;
    Mark.SetBounds(0, 0, BadgeSize, BadgeSize);
    Body.SetBounds(BodyX, (CardH - ContentHeight) div 2, BodyWidth, ContentHeight);
    Card.SetBounds(0, 0, CardW, CardH);

    BtnOk := TPlayerTextButton.Create(Dialog);
    BtnOk.Parent := Dialog;
    BtnOk.Caption := Translate('OK');
    BtnOk.IsAccent := True;
    BtnOk.Default := True;
    BtnOk.ModalResult := mrOk;

    BtnCancel := TPlayerTextButton.Create(Dialog);
    BtnCancel.Parent := Dialog;
    BtnCancel.Caption := Translate('Cancel');
    BtnCancel.Cancel := True;
    BtnCancel.ModalResult := mrCancel;

    AddDialogActions(Dialog, BtnOk, BtnCancel, Card);
    Card.Color := DP_COLOR_ELEVATED;
    TPanel(BtnOk.Parent).Color := DP_COLOR_SURFACE;
    if PlayerIsArabic then
    begin
      var ExtraWidth := Dialog.ClientWidth - Card.Width;
      Badge.Left := Badge.Left + ExtraWidth;
      Body.Left := Body.Left + ExtraWidth;
    end;
    Card.Width := Dialog.ClientWidth;
    Mark.Font.Name := 'Segoe UI';
    Result := Dialog.ShowModal = mrOk;
  finally
    Dialog.Free;
  end;
end;

function PlayerInput(const Title, Prompt: string; var Value: string; LeftToRightValue, SecretValue: Boolean): Boolean;
var
  Dialog: TForm;
  Lbl: TLabel;
  Edt: TEdit;
  BtnOk, BtnCancel: TPlayerTextButton;
  Scale: Integer;
begin
  Dialog := TPlayerWindow.CreateNew(Application);
  try
    Dialog.Caption := Title;
    Dialog.BorderStyle := bsDialog;
    Dialog.Position := poMainFormCenter;
    Dialog.Font.Name := PlayerUIFont;
    Dialog.Font.Size := 10;
    Dialog.Color := DP_COLOR_SURFACE;
    Scale := Dialog.CurrentPPI;
    Dialog.ClientWidth := MulDiv(440, Scale, 96);
    Dialog.ClientHeight := MulDiv(170, Scale, 96);

    Lbl := TLabel.Create(Dialog);
    Lbl.Parent := Dialog;
    Lbl.Caption := Prompt;
    Lbl.AutoSize := False;
    Lbl.WordWrap := True;
    var PromptBounds := Rect(0,0,Dialog.ClientWidth - MulDiv(32, Scale, 96),0);
    Dialog.Canvas.Font.Assign(Lbl.Font);
    DrawText(Dialog.Canvas.Handle, PChar(Prompt), Length(Prompt), PromptBounds,
      DT_WORDBREAK or DT_CALCRECT or DT_NOPREFIX);
    Lbl.SetBounds(MulDiv(16, Scale, 96), MulDiv(16, Scale, 96), Dialog.ClientWidth - MulDiv(32, Scale, 96), Max(MulDiv(22, Scale, 96), PromptBounds.Height));
    if PlayerIsArabic then Lbl.Alignment := taRightJustify;

    Edt := TEdit.Create(Dialog);
    Edt.Parent := Dialog;
    Edt.Text := Value;
    if SecretValue then Edt.PasswordChar := '*';
    if LeftToRightValue then Edt.BiDiMode := bdLeftToRight;
    Edt.AutoSize := False;
    Edt.SetBounds(MulDiv(16, Scale, 96), Lbl.BoundsRect.Bottom + MulDiv(10, Scale, 96), Dialog.ClientWidth - MulDiv(32, Scale, 96), MulDiv(38, Scale, 96));

    BtnOk := TPlayerTextButton.Create(Dialog);
    BtnOk.Parent := Dialog;
    BtnOk.Caption := Translate('OK');
    BtnOk.IsAccent := True;
    BtnOk.Default := True;
    BtnOk.ModalResult := mrOk;

    BtnCancel := TPlayerTextButton.Create(Dialog);
    BtnCancel.Parent := Dialog;
    BtnCancel.Caption := Translate('Cancel');
    BtnCancel.Cancel := True;
    BtnCancel.ModalResult := mrCancel;

    AddDialogActions(Dialog, BtnOk, BtnCancel, Edt);
    Result := Dialog.ShowModal = mrOk;
    if Result then Value := Edt.Text;
  finally
    Dialog.Free;
  end;
end;


function PlayerInputFields(const Title: string; const Labels: TArray<string>; var Values: TArray<string>): Boolean;
var
  Dialog: TForm;
  Edits: TArray<TEdit>;
  BtnOk, BtnCancel: TPlayerTextButton;
  Scale, Y: Integer;
begin
  Dialog := TPlayerWindow.CreateNew(Application);
  try
    Dialog.Caption := Title;
    Dialog.BorderStyle := bsDialog;
    Dialog.Position := poMainFormCenter;
    Dialog.Font.Name := PlayerUIFont;
    Dialog.Font.Size := 10;
    Dialog.Color := DP_COLOR_SURFACE;
    Scale := Dialog.CurrentPPI;
    Dialog.ClientWidth := MulDiv(460, Scale, 96);
    Y := MulDiv(14, Scale, 96);
    SetLength(Edits, Length(Labels));
    SetLength(Values, Length(Labels));
    for var I := 0 to High(Labels) do
    begin
      var Lbl := TLabel.Create(Dialog);
      Lbl.Parent := Dialog;
      Lbl.Caption := Labels[I];
      Lbl.AutoSize := False;
      Lbl.SetBounds(MulDiv(16, Scale, 96), Y + MulDiv(8, Scale, 96), MulDiv(110, Scale, 96), MulDiv(22, Scale, 96));
      var Edt := TEdit.Create(Dialog);
      Edt.Parent := Dialog;
      Edt.Text := Values[I];
      Edt.AutoSize := False;
      Edt.SetBounds(MulDiv(132, Scale, 96), Y, Dialog.ClientWidth - MulDiv(148, Scale, 96), MulDiv(34, Scale, 96));
      if PlayerIsArabic then
      begin
        Lbl.Left := Dialog.ClientWidth - Lbl.Left - Lbl.Width;
        Lbl.Alignment := taRightJustify;
        Edt.Left := MulDiv(16, Scale, 96);
      end;
      Edits[I] := Edt;
      Inc(Y, MulDiv(42, Scale, 96));
    end;
    Dialog.ClientHeight := Y + MulDiv(64, Scale, 96);

    BtnOk := TPlayerTextButton.Create(Dialog);
    BtnOk.Parent := Dialog;
    BtnOk.Caption := Translate('OK');
    BtnOk.IsAccent := True;
    BtnOk.Default := True;
    BtnOk.ModalResult := mrOk;

    BtnCancel := TPlayerTextButton.Create(Dialog);
    BtnCancel.Parent := Dialog;
    BtnCancel.Caption := Translate('Cancel');
    BtnCancel.Cancel := True;
    BtnCancel.ModalResult := mrCancel;

    if Length(Edits) = 0 then Exit(False);
    AddDialogActions(Dialog, BtnOk, BtnCancel, Edits[High(Edits)]); // footer goes under the last field
    Result := Dialog.ShowModal = mrOk;
    if Result then
      for var I := 0 to High(Edits) do Values[I] := Edits[I].Text;
  finally
    Dialog.Free;
  end;
end;

type
  TPlayerFilePicker = class(TPlayerWindow)
  private
    FPath, FName: TEdit;
    FRows: TListBox;
    FFilter: TPlayerDropList;
    FDirectory: string;
    FMasks: TStringList;
    FSave, FFolder, FOverwrite: Boolean;
    FDefaultExt: string;
    procedure Browse(const Directory: string);
    procedure UpClick(Sender: TObject);
    procedure FilterChanged(Sender: TObject);
    procedure RowClick(Sender: TObject);
    procedure RowOpen(Sender: TObject);
    procedure Accept(Sender: TObject);
    procedure PathKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
  public
    Paths: TStringList;
    constructor CreatePicker(const Title, StartDirectory, InitialName, Filter, DefaultExt: string;
      SaveFile, ChooseFolder, Multiple, ConfirmOverwrite: Boolean; FilterIndex: Integer);
    destructor Destroy; override;
  end;

constructor TPlayerFilePicker.CreatePicker(const Title, StartDirectory, InitialName, Filter,
  DefaultExt: string; SaveFile, ChooseFolder, Multiple, ConfirmOverwrite: Boolean; FilterIndex: Integer);
  function MakeButton(const ACaption: string; X, Y, W: Integer; Action: TNotifyEvent): TPlayerTextButton;
  begin
    Result := TPlayerTextButton.Create(Self);
    Result.Parent := Self;
    Result.Caption := Translate(ACaption);
    Result.SetBounds(MulDiv(X, CurrentPPI, 96), MulDiv(Y, CurrentPPI, 96),
      MulDiv(W, CurrentPPI, 96), MulDiv(34, CurrentPPI, 96));
    Result.OnClick := Action;
  end;
  procedure Place(Control: TControl; X, Y, W, H: Integer);
  begin
    Control.Parent := Self;
    // An auto-sized edit ignores the height and its rounded frame looks cramped.
    if Control is TEdit then TEdit(Control).AutoSize := False;
    Control.SetBounds(MulDiv(X, CurrentPPI, 96), MulDiv(Y, CurrentPPI, 96),
      MulDiv(W, CurrentPPI, 96), MulDiv(H, CurrentPPI, 96));
  end;
begin
  inherited CreateNew(Application);
  Paths := TStringList.Create;
  FMasks := TStringList.Create;
  FSave := SaveFile;
  FFolder := ChooseFolder;
  FOverwrite := ConfirmOverwrite;
  FDefaultExt := DefaultExt.TrimLeft(['.']);
  Caption := Translate(Title);
  BorderStyle := bsDialog;
  Position := poMainFormCenter;
  ClientWidth := MulDiv(640, CurrentPPI, 96);
  ClientHeight := MulDiv(450, CurrentPPI, 96);
  FPath := TEdit.Create(Self);
  Place(FPath, 16, 14, 506, 38);
  FPath.BiDiMode := bdLeftToRight;
  FPath.OnKeyDown := PathKeyDown;
  MakeButton('Up', 532, 16, 91, UpClick);

  FRows := TListBox.Create(Self);
  // Folder mode has no name/filter row, so the list takes that space.
  if ChooseFolder then Place(FRows, 16, 64, 607, 312)
  else Place(FRows, 16, 64, 607, 262);
  FRows.Style := lbOwnerDrawFixed;
  FRows.ItemHeight := MulDiv(29, CurrentPPI, 96);
  FRows.MultiSelect := Multiple and not (SaveFile or ChooseFolder);
  FRows.OnClick := RowClick;
  FRows.OnDblClick := RowOpen;

  FName := TEdit.Create(Self);
  Place(FName, 16, 338, 360, 38);
  FName.BiDiMode := bdLeftToRight;
  FName.Visible := not ChooseFolder;
  FName.Text := InitialName;
  FFilter := TPlayerDropList.Create(Self);
  Place(FFilter, 385, 339, 238, 34);
  FFilter.Visible := not ChooseFolder;
  var Parts := Filter.Split(['|']);
  for var I := 0 to Length(Parts) div 2-1 do
  begin
    FFilter.Items.Add(Translate(Parts[I*2]));
    FMasks.Add(Parts[I*2+1]);
  end;
  if FMasks.Count = 0 then
  begin
    FFilter.Items.Add(Translate('All Files'));
    FMasks.Add('*');
  end;
  FFilter.ItemIndex := EnsureRange(FilterIndex-1, 0, FMasks.Count-1);
  FFilter.OnChange := FilterChanged;

  var Action := 'Open';
  if SaveFile then Action := 'Save';
  if ChooseFolder then Action := 'Select';
  var OK := MakeButton(Action, 504, 397, 119, Accept);
  OK.IsAccent := True;
  OK.Default := True;
  var Cancel := MakeButton('Cancel', 375, 397, 119, nil);
  Cancel.Cancel := True;
  Cancel.ModalResult := mrCancel;
  ApplyPlayerAppearance(Self, False);
  ApplyPlayerChrome(Self, True);
  // The appearance pass wraps edits in a rounded frame; hide it with the edit.
  if not FName.Visible and (FName.Parent <> Self) then FName.Parent.Visible := False;
  // The chrome/DPI pass can leave the form at its 96-DPI width while the controls are scaled.
  ClientWidth := Max(ClientWidth, MulDiv(640, CurrentPPI, 96));
  // Mirror for Arabic only at the final width; mirroring earlier pushed the
  // path field, Up and Select partly outside the window.
  if PlayerIsArabic then FlipChildren(True);
  // Paths and file names stay left-to-right even in the Arabic interface.
  FPath.BiDiMode := bdLeftToRight;
  FName.BiDiMode := bdLeftToRight;
  StylePlayerList(FRows, Translate('This folder is empty'));

  var Initial := StartDirectory;
  if not DirectoryExists(Initial) then Initial := TPath.GetDocumentsPath;
  if not DirectoryExists(Initial) then Initial := GetCurrentDir;
  Browse(Initial);
  ActiveControl := FRows;
end;

destructor TPlayerFilePicker.Destroy;
begin
  FMasks.Free;
  Paths.Free;
  inherited;
end;

procedure TPlayerFilePicker.Browse(const Directory: string);
var
  Entry: TSearchRec;
begin
  if not DirectoryExists(Directory) then Exit;
  FDirectory := IncludeTrailingPathDelimiter(ExpandFileName(Directory));
  FPath.Text := FDirectory;
  var Folders := TStringList.Create;
  var Files := TStringList.Create;
  try
    Folders.Sorted := True;
    Files.Sorted := True;
    if FindFirst(FDirectory+'*', faAnyFile, Entry) = 0 then
    try
      repeat
        if (Entry.Name = '.') or (Entry.Name = '..') then Continue;
        if Entry.Attr and faDirectory <> 0 then
          Folders.Add(Entry.Name)
        else if not FFolder then
          for var Mask in FMasks[FFilter.ItemIndex].Split([';']) do
            if (Mask = '*.*') or MatchesMask(Entry.Name, Mask.Trim) then
            begin
              Files.Add(Entry.Name);
              Break;
            end;
      until FindNext(Entry) <> 0;
    finally
      System.SysUtils.FindClose(Entry);
    end;
    FRows.Items.BeginUpdate;
    try
      FRows.Items.Clear;
      for var Folder in Folders do FRows.Items.Add(Folder+PathDelim);
      FRows.Items.AddStrings(Files);
    finally
      FRows.Items.EndUpdate;
    end;
  finally
    Folders.Free;
    Files.Free;
  end;
end;

procedure TPlayerFilePicker.UpClick(Sender: TObject);
begin
  Browse(ExtractFileDir(ExcludeTrailingPathDelimiter(FDirectory)));
end;

procedure TPlayerFilePicker.FilterChanged(Sender: TObject);
begin
  Browse(FDirectory);
end;

procedure TPlayerFilePicker.RowClick(Sender: TObject);
begin
  if (FRows.ItemIndex >= 0) and not FFolder then
  begin
    var Entry := FRows.Items[FRows.ItemIndex];
    if not Entry.EndsWith(PathDelim) then FName.Text := Entry;
  end;
end;

procedure TPlayerFilePicker.RowOpen(Sender: TObject);
begin
  if FRows.ItemIndex < 0 then Exit;
  var Entry := FRows.Items[FRows.ItemIndex];
  if Entry.EndsWith(PathDelim) then Browse(FDirectory+Entry)
  else Accept(Sender);
end;

procedure TPlayerFilePicker.PathKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if Key <> VK_RETURN then Exit;
  Key := 0;
  Browse(Trim(FPath.Text));
end;

procedure TPlayerFilePicker.Accept(Sender: TObject);
begin
  Paths.Clear;
  if FFolder then
  begin
    var Directory := Trim(FPath.Text);
    if SameText(Directory,FDirectory) and (FRows.ItemIndex >= 0) then
      Directory := FDirectory+FRows.Items[FRows.ItemIndex];
    if DirectoryExists(Directory) then Paths.Add(ExcludeTrailingPathDelimiter(ExpandFileName(Directory)));
  end
  else
  begin
    if FRows.MultiSelect and (FRows.SelCount > 1) then
      for var Index := 0 to FRows.Count-1 do
        if FRows.Selected[Index] and not FRows.Items[Index].EndsWith(PathDelim) and
           FileExists(FDirectory+FRows.Items[Index]) then Paths.Add(FDirectory+FRows.Items[Index]);
    if (Paths.Count = 0) and (Trim(FName.Text) <> '') then
    begin
      var FilePath := Trim(FName.Text);
      if not TPath.IsPathRooted(FilePath) then FilePath := FDirectory+FilePath;
      FilePath := ExpandFileName(FilePath);
      if FSave then
      begin
        if (ExtractFileExt(FilePath) = '') and (FDefaultExt <> '') then
          FilePath := FilePath+'.'+FDefaultExt;
        if DirectoryExists(ExtractFileDir(FilePath)) and not DirectoryExists(FilePath) then
          if not FOverwrite or not FileExists(FilePath) or
             PlayerConfirm(Translate('Save'), Translate('Replace the existing file?')) then
            Paths.Add(FilePath);
      end
      else if DirectoryExists(FilePath) then Browse(FilePath)
      else if FileExists(FilePath) then Paths.Add(FilePath);
    end;
  end;
  if Paths.Count > 0 then ModalResult := mrOk;
end;

function ExecutePlayerFileDialog(Dialog: TOpenDialog): Boolean;
begin
  var Start := ExtractFileDir(Dialog.FileName);
  if not DirectoryExists(Start) then Start := Dialog.InitialDir;
  var Title := Dialog.Title;
  if Title = '' then
    if Dialog is TSaveDialog then Title := 'Save' else Title := 'Open';
  var Picker := TPlayerFilePicker.CreatePicker(Title, Start, ExtractFileName(Dialog.FileName),
    Dialog.Filter, Dialog.DefaultExt, Dialog is TSaveDialog, False,
    ofAllowMultiSelect in Dialog.Options, ofOverwritePrompt in Dialog.Options, Dialog.FilterIndex);
  try
    Result := Picker.ShowModal = mrOk;
    if Result then
    begin
      Dialog.FileName := Picker.Paths[0];
      Dialog.Files.Assign(Picker.Paths);
      Dialog.FilterIndex := Picker.FFilter.ItemIndex+1;
    end;
  finally
    Picker.Free;
  end;
end;

function NativeDialogOwner: HWND;
begin
  Result := 0;
  if Assigned(Screen.ActiveForm) and Screen.ActiveForm.HandleAllocated then Result := Screen.ActiveForm.Handle
  else if Assigned(Application.MainForm) and Application.MainForm.HandleAllocated then
    Result := Application.MainForm.Handle;
end;

function ExecuteNativeFileDialog(Dialog: TOpenDialog): Boolean;
begin
  Dialog.Options := Dialog.Options + [ofEnableSizing];
  if Dialog is TSaveDialog then Dialog.Options := Dialog.Options + [ofOverwritePrompt];
  if (Dialog.InitialDir = '') and (ExtractFileDir(Dialog.FileName) <> '') then
    Dialog.InitialDir := ExtractFileDir(Dialog.FileName);
  Result := Dialog.Execute(NativeDialogOwner);
end;

function NativeChooseFolder(const Title: string; var Folder: string): Boolean;
begin
  // Vista+ folder browser (Windows 7 included).
  var Dialog := TFileOpenDialog.Create(nil);
  try
    Dialog.Title := Title;
    Dialog.Options := [fdoPickFolders, fdoPathMustExist, fdoForceFileSystem];
    if DirectoryExists(Folder) then Dialog.DefaultFolder := Folder;
    Result := Dialog.Execute(NativeDialogOwner);
    if Result then Folder := Dialog.FileName;
  finally Dialog.Free; end;
end;

function PlayerChooseFolder(const Title: string; var Folder: string): Boolean;
begin
  var Picker := TPlayerFilePicker.CreatePicker(Title, Folder, '', '', '', False, True, False, False, 1);
  try
    Result := Picker.ShowModal = mrOk;
    if Result then Folder := Picker.Paths[0];
  finally
    Picker.Free;
  end;
end;

type
  TDialogListActions = class
    class procedure Accept(Sender: TObject);
  end;

class procedure TDialogListActions.Accept(Sender: TObject);
begin
  var List := TListBox(Sender);
  if List.ItemIndex < 0 then Exit;
  var Form := GetParentForm(List);
  if Form <> nil then Form.ModalResult := mrOk;
end;

function PlayerChooseSubtitle(const Items: TArray<string>; const Title: string;
  const ListClass: TDialogListBoxClass; const PrepareList: TProc<TListBox>): Integer;
var
  Dialog: TForm;
  List: TListBox;
  BtnOk, BtnCancel: TPlayerTextButton;
  Scale: Integer;
begin
  Result := -1;
  Dialog := TPlayerWindow.CreateNew(Application);
  try
    Dialog.Caption := Translate(Title);
    Dialog.BorderStyle := bsDialog;
    Dialog.Position := poMainFormCenter;
    Dialog.Font.Name := PlayerUIFont;
    Dialog.Font.Size := 10;
    Dialog.Color := DP_COLOR_SURFACE;
    Scale := Dialog.CurrentPPI;
    // Fit the longest choice and the title (no truncated rows, no title on two
    // lines), within 460..760 px and the monitor work area.
    var Wanted := MulDiv(460, Scale, 96);
    Dialog.Canvas.Font.Assign(Dialog.Font);
    for var Item in Items do
      Wanted := Max(Wanted, Dialog.Canvas.TextWidth(Translate(Item)) + MulDiv(96, Scale, 96));
    Dialog.Canvas.Font.Size := 12; Dialog.Canvas.Font.Style := [fsBold];
    Wanted := Max(Wanted, Dialog.Canvas.TextWidth(Dialog.Caption) + MulDiv(120, Scale, 96));
    Wanted := Min(Wanted, Min(MulDiv(760, Scale, 96), Screen.WorkAreaWidth * 9 div 10));
    Dialog.ClientWidth := Wanted;
    Dialog.ClientHeight := MulDiv(320, Scale, 96);

    if Assigned(ListClass) then List := ListClass.Create(Dialog)
    else List := TListBox.Create(Dialog);
    List.Parent := Dialog;
    // Plain lists are skinned with 34 px rows inside a 4 px card inset: fit
    // short lists (at least three rows) instead of leaving a large empty card.
    var ListHeight := MulDiv(230, Scale, 96);
    // Row height comes from the list's own PPI (the dialog may still report 96).
    if not Assigned(ListClass) and not Assigned(PrepareList) then
    begin
      var ListPPI := List.CurrentPPI;
      ListHeight := Min(ListHeight, Max(3, Length(Items)) * MulDiv(34, ListPPI, 96) +
        2 * MulDiv(4, ListPPI, 96) + MulDiv(4, ListPPI, 96));
    end;
    List.SetBounds(MulDiv(16, Scale, 96), MulDiv(16, Scale, 96), Dialog.ClientWidth - MulDiv(32, Scale, 96), ListHeight);
    for var Item in Items do
      List.Items.Add(Item);
    if List.Items.Count > 0 then List.ItemIndex := 0;

    BtnOk := TPlayerTextButton.Create(Dialog);
    BtnOk.Parent := Dialog;
    BtnOk.Caption := Translate('OK');
    BtnOk.IsAccent := True;
    BtnOk.Default := True;
    BtnOk.ModalResult := mrOk;

    BtnCancel := TPlayerTextButton.Create(Dialog);
    BtnCancel.Parent := Dialog;
    BtnCancel.Caption := Translate('Cancel');
    BtnCancel.Cancel := True;
    BtnCancel.ModalResult := mrCancel;

    AddDialogActions(Dialog, BtnOk, BtnCancel, List);
    if Assigned(PrepareList) then PrepareList(List);
    StylePlayerList(List);
    // Double-clicking a choice confirms it, as in the player's other lists.
    if (List.ClassType = TListBox) and not Assigned(List.OnDblClick) then
      List.OnDblClick := TDialogListActions.Accept;
    Dialog.ActiveControl := List;
    if Dialog.ShowModal = mrOk then
      Result := List.ItemIndex;
  finally
    Dialog.Free;
  end;
end;

function PlayerResume(const Position: string; out Remember: Boolean): Boolean;
begin
  Remember := False;
  Result := PlayerConfirm(Translate('Resume playback'),
    Format(Translate('Resume from %s?'), [Position]));
end;

end.
