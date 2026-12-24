unit PlayerChrome;

interface
uses Vcl.Forms, Vcl.Controls, Winapi.Messages;

type
  TPlayerWindow = class(TForm)
  protected
    procedure CreateParams(var Params: TCreateParams); override;
    procedure CreateWnd; override;
    procedure WndProc(var Message: TMessage); override;
  public
    // Windows animates maximise, restore and minimise only for a window that owns
    // a caption style. The style is all there is of it: no frame is ever drawn.
    NativeMotion: Boolean;
    Bare: Boolean; // no title bar: the window names itself
    procedure UseNativeMotion;
  end;

// Off while a window is shown, hidden or taken to full screen by the program.
procedure SetWindowsAnimation(Wnd: THandle; Value: Boolean);
procedure ApplyPlayerChrome(Form: TForm);
// A window without the title bar that can still be moved by any free spot.
procedure ApplyWindowDrag(Form: TForm);
// A page of a known size: the window keeps it until it is let go again.
procedure HoldWindowSize(Form: TForm; Hold: Boolean);

implementation
uses PlayerLanguage, System.Classes, System.Types, System.Math, System.Generics.Collections,
  System.SysUtils, System.IOUtils, Winapi.Windows, Winapi.CommCtrl, Winapi.Dwmapi, Vcl.ExtCtrls,
  Vcl.ComCtrls, Vcl.StdCtrls, Vcl.AppEvnts, CurvedControls, ScreenMotion;

type
  TPlayerChrome = class(TComponent)
  private
    Form: TForm;
    Title: TModernTitleBar;
    CloseButton, MaxButton: TModernVectorButton;
    FUpdating: Boolean;
    PreviousProc: TWndMethod;
    FixedDialog: Boolean;
    procedure WindowProc(var Msg: TMessage);
    procedure BufferSurfaces(Parent: TWinControl);
    procedure CloseClick(Sender: TObject);
    procedure MaxClick(Sender: TObject);
    procedure Layout;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure Bind;
  end;

type
  TPlainControl = class(TControl);

  // One place decides for every window of the program: a press on a free spot
  // moves the window, a press on anything that answers the mouse stays its own.
  TWindowDrag = class(TComponent)
  private
    procedure Look(var Msg: TMsg; var Handled: Boolean);
  public
    constructor Create(AOwner: TComponent); override;
  end;

var
  WindowDrag: TWindowDrag = nil;

function AnswersMouse(Control: TControl): Boolean;
begin
  var Plain := TPlainControl(Control);
  Result := Assigned(Plain.OnClick) or Assigned(Plain.OnMouseDown) or Assigned(Plain.OnDblClick);
  if Result or not (Control is TGraphicControl) then Exit;
  if Control.Perform(CM_DRAGSPOT, 0, 0) = 1 then Exit; // only a picture
  Result := not ((Control is TCustomLabel) or (Control is TBevel) or (Control is TShape) or
    (Control is TImage) or (Control is TPaintBox));
end;

function FreeSpot(Target: TWinControl; Where: TPoint): Boolean;
begin
  var Child := Target.ControlAtPos(Where, False, False);
  if (Child <> nil) and AnswersMouse(Child) then Exit(False);
  Result := Target.Perform(CM_DRAGSPOT, 0, MakeLParam(Word(Where.X), Word(Where.Y))) = 1;
  if Result then Exit;
  if not ((Target is TCustomForm) or (Target is TPanel) or (Target is TCustomGroupBox) or (Target is TTabSheet) or
    (Target is TPageControl) or (Target is TScrollBox) or (Target is TModernCardPanel)) then Exit;
  Result := not AnswersMouse(Target);
end;

constructor TWindowDrag.Create(AOwner: TComponent);
begin
  inherited;
  TApplicationEvents.Create(Self).OnMessage := Look;
end;

procedure TWindowDrag.Look(var Msg: TMsg; var Handled: Boolean);
begin
  case Msg.message of
    WM_KEYDOWN: if Msg.wParam in [VK_TAB, VK_LEFT..VK_DOWN, VK_SPACE] then KeyboardInUse := True;
    WM_RBUTTONDOWN, WM_NCLBUTTONDOWN: KeyboardInUse := False;
    WM_LBUTTONDOWN:
      begin
        KeyboardInUse := False;
        var Target := FindControl(Msg.hwnd);
        if (Target = nil) or not (Target is TWinControl) then Exit;
        var Top := FindControl(GetAncestor(Msg.hwnd, GA_ROOT));
        if not (Top is TForm) or ((Top.FindComponent('PlayerWindowChrome') = nil) and (Top.FindComponent('PlayerWindowDrag') = nil)) or
           not IsWindowEnabled(Top.Handle) or IsZoomed(Top.Handle) then Exit;
        var Where := Point(SmallInt(LoWord(Msg.lParam)), SmallInt(HiWord(Msg.lParam)));
        if not FreeSpot(Target, Where) then Exit;
        Handled := True;
        ReleaseCapture;
        SendMessage(Top.Handle, WM_NCLBUTTONDOWN, HTCAPTION, MakeLParam(Word(Msg.pt.X), Word(Msg.pt.Y)));
      end;
  end;
end;

procedure SetWindowsAnimation(Wnd: THandle; Value: Boolean);
begin
  var Off: BOOL := not Value;
  DwmSetWindowAttribute(Wnd, DWMWA_TRANSITIONS_FORCEDISABLED, @Off, SizeOf(Off));
end;

function Composed: Boolean;
begin
  var On: BOOL := False;
  Result := Succeeded(DwmIsCompositionEnabled(On)) and On;
end;

function MovesNatively(Form: TCustomForm): Boolean;
begin
  Result := (Form is TPlayerWindow) and TPlayerWindow(Form).NativeMotion and (Form.Parent = nil);
end;

procedure StripNativeFrameStyles(StyleIndex: WPARAM; Styles: PStyleStruct; Caption: Boolean);
begin
  if Styles = nil then Exit;
  case Integer(StyleIndex) of
    GWL_STYLE:
      begin
        Styles^.styleNew := Styles^.styleNew and not (WS_CAPTION or WS_THICKFRAME or WS_SYSMENU);
        if Caption then Styles^.styleNew := Styles^.styleNew or WS_CAPTION;
      end;
    GWL_EXSTYLE: Styles^.styleNew := Styles^.styleNew and
      not (WS_EX_DLGMODALFRAME or WS_EX_WINDOWEDGE or WS_EX_CLIENTEDGE);
  end;
end;

procedure TPlayerWindow.CreateParams(var Params: TCreateParams);
begin
  inherited;
  Params.Style := Params.Style and not (WS_CAPTION or WS_THICKFRAME or WS_SYSMENU);
  if Parent = nil then Params.Style := Params.Style or WS_POPUP;
  if MovesNatively(Self) then Params.Style := Params.Style or WS_CAPTION;
  Params.ExStyle := Params.ExStyle and not (WS_EX_DLGMODALFRAME or WS_EX_WINDOWEDGE or WS_EX_CLIENTEDGE);
end;

procedure TPlayerWindow.UseNativeMotion;
begin
  // Without the compositor there is nothing to animate and Windows would draw the caption.
  if NativeMotion or (Parent <> nil) or not Composed then Exit;
  NativeMotion := True;
  if HandleAllocated then SetWindowLong(Handle, GWL_STYLE, GetWindowLong(Handle, GWL_STYLE) or WS_CAPTION);
end;

procedure TPlayerWindow.CreateWnd;
begin
  inherited;
  if Parent = nil then
  begin
    // One corner and one edge for every window; what floats without a frame draws its own.
    if BorderStyle <> bsNone then EnableDwmRoundedCorners(Handle)
    else
    begin
      var NoBorder: DWORD := $FFFFFFFE;
      DwmSetWindowAttribute(Handle, DWMWA_BORDER_COLOR, @NoBorder, SizeOf(NoBorder));
    end;
  end;
end;

procedure TPlayerWindow.WndProc(var Message: TMessage);
begin
  case Message.Msg of
    WM_NCPAINT: begin Message.Result := 0; Exit; end;
    WM_NCACTIVATE: begin Message.Result := 1; Exit; end;
    $00AE, $00AF: // WM_NCUAHDRAWCAPTION, WM_NCUAHDRAWFRAME
      if NativeMotion then begin Message.Result := 0; Exit; end;
  end;
  inherited;
  if Message.Msg = WM_STYLECHANGING then
    StripNativeFrameStyles(Message.WParam, PStyleStruct(Message.LParam), MovesNatively(Self));
end;

// The buttons at the end of a designed window reach its edges; they stand on
// its own surface, without a band or a line.
function ActionBarOf(Form: TForm): TPanel;
begin
  Result := nil;
  for var I := 0 to Form.ControlCount - 1 do
    if (Form.Controls[I] is TPanel) and Form.Controls[I].Visible and
       (Form.Controls[I].HelpContext = $AB) and
       ((Form.Controls[I].Align = alBottom) or
        ((Form.Controls[I].Align = alNone) and (Form.Controls[I].Tag = $AB))) then
    begin
      Result := TPanel(Form.Controls[I]);
      Result.Tag := $AB;
      Exit;
    end;
end;

function ChromeProc(Wnd: HWND; Msg: UINT; W: WPARAM; L: LPARAM;
  ID: UINT_PTR; Data: DWORD_PTR): LRESULT; stdcall;
var Chrome: TPlayerChrome; R: TRect; Current: DWORD_PTR;
    ComposeShow, Resized: Boolean; Cloaked: BOOL;
begin
  Chrome := TPlayerChrome(Data);
  if csDestroying in Chrome.Form.ComponentState then Exit(DefSubclassProc(Wnd,Msg,W,L));
  if (Msg = WM_SYSCOMMAND) and ((W and $FFF0) = SC_SIZE) then Exit(0);
  ComposeShow := (Msg = WM_WINDOWPOSCHANGED) and (L <> 0) and
    ((PWindowPos(L)^.flags and SWP_SHOWWINDOW) <> 0);
  Resized := (Msg = WM_SYSCOMMAND) and
    ((W and $FFF0 = SC_MAXIMIZE) or (W and $FFF0 = SC_RESTORE)) and IsWindowVisible(Wnd);
  if (Msg = WM_WINDOWPOSCHANGING) and (L <> 0) and
     ((PWindowPos(L)^.flags and SWP_HIDEWINDOW) <> 0) then SetWindowsAnimation(Wnd, False);
  if (Msg = WM_WINDOWPOSCHANGING) and (L <> 0) and
     ((PWindowPos(L)^.flags and SWP_SHOWWINDOW) <> 0) then
  begin
    SetWindowsAnimation(Wnd, False);
    Cloaked := True;
    DwmSetWindowAttribute(Wnd, DWMWA_CLOAK, @Cloaked, SizeOf(Cloaked));
    if (Chrome.Form.Parent = nil) and not IsZoomed(Wnd) and not IsIconic(Wnd) and
       GetWindowRect(Wnd, R) then
    begin
      var Position := PWindowPos(L);
      var Work := Screen.MonitorFromWindow(Wnd).WorkareaRect;
      var Width := Min(R.Width, Work.Width);
      var Height := Min(R.Height, Work.Height);
      if (Position^.flags and SWP_NOSIZE) = 0 then
      begin
        Width := Min(Position^.cx, Work.Width);
        Height := Min(Position^.cy, Work.Height);
      end;
      if (Width <> R.Width) or (Height <> R.Height) then
      begin
        Position^.flags := Position^.flags and not SWP_NOSIZE;
        Position^.flags := Position^.flags or SWP_NOCOPYBITS;
        Position^.cx := Width;
        Position^.cy := Height;
      end;
      var X := R.Left;
      var Y := R.Top;
      if (Position^.flags and SWP_NOMOVE) = 0 then
      begin
        X := Position^.x;
        Y := Position^.y;
      end;
      Position^.x := EnsureRange(X, Work.Left, Work.Right - Width);
      Position^.y := EnsureRange(Y, Work.Top, Work.Bottom - Height);
      if (Position^.x <> R.Left) or (Position^.y <> R.Top) then
        Position^.flags := Position^.flags and not SWP_NOMOVE;
    end;
  end;
  if Chrome.Form.Parent = nil then
    case Msg of
      WM_NCPAINT: Exit(0);
      WM_NCACTIVATE: Exit(1);
    end;
  if (Chrome.Form.Parent = nil) and (Msg = WM_GETMINMAXINFO) and (L <> 0) and
     not SameText(Chrome.Form.ClassName, 'TFrmMain') then
  begin
    // Maximize to the monitor work area so the window ends above the taskbar
    // instead of leaving an unpainted strip under the client area.
    Result := DefSubclassProc(Wnd, Msg, W, L);
    var Monitor := Screen.MonitorFromWindow(Wnd);
    var Work := Monitor.WorkareaRect;
    PMinMaxInfo(L)^.ptMaxPosition := Point(Work.Left - Monitor.Left, Work.Top - Monitor.Top);
    PMinMaxInfo(L)^.ptMaxSize := Point(Work.Width, Work.Height);
    Exit;
  end;
  if (Chrome.Form.Parent = nil) and (Msg = WM_NCCALCSIZE) then
  begin
    if (W <> 0) and (Chrome.Form.WindowState = wsMaximized) then
      PNCCalcSizeParams(L)^.rgrc[0] := Screen.MonitorFromWindow(Wnd).WorkareaRect;
    Exit(0);
  end;
  try
    Result := DefSubclassProc(Wnd, Msg, W, L);
    if (Msg = WM_STYLECHANGING) and (Chrome.Form.Parent = nil) then
      StripNativeFrameStyles(W, PStyleStruct(L), MovesNatively(Chrome.Form));
    if (ComposeShow or Resized) and IsWindow(Wnd) then Chrome.Layout;
    // The title bar has another height when maximised: the content follows it.
    if Resized and IsWindow(Wnd) and Assigned(Chrome.Form.OnResize) then Chrome.Form.OnResize(Chrome.Form);
    if ComposeShow and IsWindow(Wnd) then Chrome.BufferSurfaces(Chrome.Form);
    // Windows moves the window; its new contents are painted at once.
    if Resized and IsWindow(Wnd) then
      RedrawWindow(Wnd, nil, 0, RDW_INVALIDATE or RDW_NOERASE or RDW_ALLCHILDREN or RDW_UPDATENOW);
    if ComposeShow and IsWindow(Wnd) then
    begin
      if SameText(Chrome.Form.ClassName, 'TFrmPreferences') then
        // Still synchronously compose the *complete* first frame behind the
        // cloak, but never erase all Cairo/RTL child windows first. The old
        // RDW_ERASE forced duplicate painting and cost first-open latency.
        RedrawWindow(Wnd, nil, 0,
          RDW_INVALIDATE or RDW_NOERASE or RDW_ALLCHILDREN or RDW_UPDATENOW)
      else
        RedrawWindow(Wnd, nil, 0,
          RDW_INVALIDATE or RDW_ERASE or RDW_ALLCHILDREN or RDW_UPDATENOW);
    end;
  finally
    if ComposeShow and IsWindow(Wnd) then
    begin
      Cloaked := False;
      DwmSetWindowAttribute(Wnd, DWMWA_CLOAK, @Cloaked, SizeOf(Cloaked));
      if MovesNatively(Chrome.Form) then SetWindowsAnimation(Wnd, True);
    end;
  end;
  if Msg = WM_NCDESTROY then
  begin RemoveWindowSubclass(Wnd, @ChromeProc, ID); Exit; end;
  if not GetWindowSubclass(Wnd,@ChromeProc,ID,Current) or (Current<>Data) then Exit;
  if (Msg = WM_SIZE) and (W <> SIZE_MINIMIZED) then
  begin
    Chrome.Layout;
  end;
  if (Msg = WM_NCHITTEST) and (Result >= HTLEFT) and (Result <= HTBOTTOMRIGHT) then
    Result := HTCLIENT;
end;

constructor TPlayerChrome.Create(AOwner: TComponent);
var H: Integer; AbsoluteContent: Boolean;
begin
  inherited Create(AOwner);
  Name := 'PlayerWindowChrome';
  Form := TForm(AOwner);
  Form.DisableAlign;
  try
  FixedDialog:=Form.BorderStyle in [bsDialog,bsSingle];
  Form.Constraints.MinWidth:=Max(Form.Constraints.MinWidth,Min(Form.Width,MulDiv(480,Form.CurrentPPI,96)));
  Form.Constraints.MinHeight:=Max(Form.Constraints.MinHeight,Form.Height);
  // Keep a real form-owned resize strip outside aligned child HWNDs.
  var Edge:=MulDiv(6,Form.CurrentPPI,96);
  Form.Padding.SetBounds(Edge,0,Edge,Edge);
  H:=MulDiv(TitleBarHeight,Form.CurrentPPI,96);
  AbsoluteContent:=False;
  for var I:=0 to Form.ControlCount-1 do
    if Form.Controls[I].Align=alNone then
    begin
      Form.Controls[I].Top:=Form.Controls[I].Top+H;
      AbsoluteContent:=True;
    end;
  if AbsoluteContent then Form.ClientHeight:=Form.ClientHeight+H;
  Title := TModernTitleBar.Create(Self);
  Title.Parent := Form;
  Title.Align := alNone;
  Title.Anchors := [akLeft, akTop, akRight];
  Form.Padding.Top:=H;
  Title.TitleText := Form.Caption;
  if FindResource(HInstance, 'APP_ICON_PNG', RT_RCDATA) <> 0 then
    Title.LoadAppIconFromResource('APP_ICON_PNG')
  else
    Title.SetIcon(Application.Icon);
  CloseButton := TModernVectorButton.Create(Self);
  CloseButton.Parent := Title;
  CloseButton.IconKind := ikClose;
  CloseButton.CornerRadius := TitleButtonRadius;
  CloseButton.Hint := 'Close';
  CloseButton.ShowHint := True;
  CloseButton.OnClick := CloseClick;
  MaxButton := TModernVectorButton.Create(Self);
  MaxButton.Parent := Title;
  MaxButton.IconKind := ikMaximize;
  MaxButton.CornerRadius := TitleButtonRadius;
  MaxButton.Hint := 'Maximize or restore';
  MaxButton.ShowHint := True;
  MaxButton.OnClick := MaxClick;
  PreviousProc:=Form.WindowProc;
  Form.WindowProc:=WindowProc;
  Bind;
  finally
    Form.EnableAlign;
  end;
end;

procedure TPlayerChrome.WindowProc(var Msg: TMessage);
begin
  if csDestroying in Form.ComponentState then begin PreviousProc(Msg); Exit; end;
  if (Form.Parent = nil) and (Msg.Msg = WM_SYSCOMMAND) and
     ((Msg.WParam and $FFF0) = SC_SIZE) then
  begin
    Msg.Result := 0;
    Exit;
  end;
  if (Msg.Msg=WM_NCCALCSIZE) and (Form.Parent=nil) then
  begin Msg.Result:=0; Exit; end;
  PreviousProc(Msg);
  if (Msg.Msg = WM_STYLECHANGING) and (Form.Parent = nil) then
    StripNativeFrameStyles(Msg.WParam, PStyleStruct(Msg.LParam), MovesNatively(Form));
  if (Form.Parent = nil) and (Msg.Msg = WM_NCHITTEST) and
     (Msg.Result >= HTLEFT) and (Msg.Result <= HTBOTTOMRIGHT) then
    Msg.Result := HTCLIENT;
  // Popup ownership may recreate HWND on ShowModal. Install the frame during
  // creation, before it becomes visible, rather than reshaping a shown window.
  if (Msg.Msg=WM_CREATE) and not (csDestroying in ComponentState) then Bind;
  if (Msg.Msg=WM_SIZE) and (Msg.WParam<>SIZE_MINIMIZED) then Layout;
  // A caption change after creation (e.g. the IPTV window naming the
  // connected source) must reach the drawn title bar, not only the HWND.
  if (Msg.Msg=CM_TEXTCHANGED) and Assigned(Title) and (Title.TitleText<>Form.Caption) then
  begin Title.TitleText:=Form.Caption; Title.Invalidate; end;
end;

destructor TPlayerChrome.Destroy;
begin
  Form.WindowProc:=PreviousProc;
  if Form.HandleAllocated then RemoveWindowSubclass(Form.Handle, @ChromeProc, 402);
  inherited;
end;

procedure TPlayerChrome.Bind;
var Current: DWORD_PTR;
begin
  if csDestroying in Form.ComponentState then Exit;
  if Form.Parent = nil then
  begin
    // SettingsNavigation already owns a retained bitmap; buffering the whole
    // modal form again amplifies the Cairo/RTL invalidation during movement.
    Form.DoubleBuffered := not SameText(Form.ClassName, 'TFrmPreferences');
    if not GetWindowSubclass(Form.Handle,@ChromeProc,402,Current) then
    begin
      SetWindowSubclass(Form.Handle, @ChromeProc, 402, DWORD_PTR(Self));
      EnableDwmRoundedCorners(Form.Handle);
    end;
    // The same kind of frame for all of them: without a caption style Windows gives a
    // window neither its smooth corners nor its shade.
    if (Form is TPlayerWindow) and (Form.BorderStyle <> bsNone) then TPlayerWindow(Form).UseNativeMotion;
  end;
  Layout;
  BufferSurfaces(Form);
end;

procedure TPlayerChrome.BufferSurfaces(Parent: TWinControl);
begin
  for var I:=0 to Parent.ControlCount-1 do
    if Parent.Controls[I] is TWinControl then
    begin
      var Child:=TWinControl(Parent.Controls[I]);
      if (Child is TTabSheet) and (TTabSheet(Child).PageControl <> nil) and
         (TTabSheet(Child).PageControl.ActivePage <> Child) then Continue;
      if SameText(Form.ClassName, 'TFrmPreferences') and
         SameText(Child.Name, 'pnlLeft') then
        Child.DoubleBuffered := False
      else if (Child is TPanel) or (Child is TGroupBox) or
        (Child is TTabSheet) or (Child is TScrollBox) or (Child is TModernCardPanel) then
        if not Child.DoubleBuffered then Child.DoubleBuffered := True;
      BufferSurfaces(Child);
    end;
end;

procedure TPlayerChrome.Layout;
var H: Integer; ShowTitle: Boolean; Bounds: TRect;
begin
  if FUpdating or (csDestroying in ComponentState) or (csDestroying in Form.ComponentState) then Exit;
  FUpdating := True;
  try
  ShowTitle := (Form.Parent = nil) and not ((Form is TPlayerWindow) and TPlayerWindow(Form).Bare);
  if Title.Visible <> ShowTitle then Title.Visible := ShowTitle;
  if not ShowTitle then
  begin
    if (Form.Padding.Left <> 0) or (Form.Padding.Top <> 0) or
       (Form.Padding.Right <> 0) or (Form.Padding.Bottom <> 0) then
      Form.Padding.SetBounds(0,0,0,0);
    Exit;
  end;
  var Edge:=MulDiv(6,Form.CurrentPPI,96);
  H := MulDiv(TitleBarHeight, Form.CurrentPPI, 96);
  var TitleHeight := H;
  if IsZoomed(Form.Handle) then Inc(TitleHeight,MulDiv(8,Form.CurrentPPI,96));
  // A designed action band (Settings reference) spans the whole window width
  // and sits on its bottom edge; inside the 6 px padding it looked like a box
  // drawn around the buttons. Its buttons keep their place on screen.
  var Bar := ActionBarOf(Form);
  var BottomPad := Edge;
  if Bar <> nil then BottomPad := Bar.Height;
  if (Form.Padding.Left <> Edge) or (Form.Padding.Top <> TitleHeight) or
     (Form.Padding.Right <> Edge) or (Form.Padding.Bottom <> BottomPad) then
    Form.Padding.SetBounds(Edge,TitleHeight,Edge,BottomPad);
  if GetClientRect(Form.Handle, Bounds) then
  begin
    Title.SetBounds(0,0,Bounds.Width,TitleHeight);
    if Bar <> nil then
    begin
      if Bar.Align <> alNone then
      begin
        var Shift := Bar.Left;
        var Lefts: TArray<Integer>;
        SetLength(Lefts, Bar.ControlCount);
        for var I := 0 to Bar.ControlCount - 1 do Lefts[I] := Bar.Controls[I].Left;
        Bar.Align := alNone;
        Bar.Anchors := [akLeft, akRight, akBottom];
        Bar.SetBounds(0, Bounds.Height - Bar.Height, Bounds.Width, Bar.Height);
        for var I := 0 to Bar.ControlCount - 1 do Bar.Controls[I].Left := Lefts[I] + Shift;
      end
      else if (Bar.Left <> 0) or (Bar.Width <> Bounds.Width) or (Bar.Top <> Bounds.Height - Bar.Height) then
        Bar.SetBounds(0, Bounds.Height - Bar.Height, Bounds.Width, Bar.Height);
    end;
  end;
  Title.TitleText := Form.Caption;
  var ButtonWidth := MulDiv(TitleButtonWidth, Form.CurrentPPI, 96);
  var ButtonHeight := MulDiv(TitleButtonHeight, Form.CurrentPPI, 96);
  var ButtonTop := (TitleHeight - ButtonHeight) div 2;
  var CloseLeft := Title.Width - MulDiv(TitleButtonEdge, Form.CurrentPPI, 96) - ButtonWidth;
  PlaceLocalized(CloseButton, CloseLeft, ButtonTop, ButtonWidth, ButtonHeight);
  MaxButton.Visible := (Form.BorderStyle = bsSizeable) and not FixedDialog;
  PlaceLocalized(MaxButton, CloseLeft - MulDiv(TitleButtonGap, Form.CurrentPPI, 96) - ButtonWidth, ButtonTop,
    ButtonWidth, ButtonHeight);
  if Form.WindowState = wsMaximized then MaxButton.IconKind := ikRestore
  else MaxButton.IconKind := ikMaximize;
  finally FUpdating := False; end;
end;

procedure TPlayerChrome.CloseClick(Sender: TObject);
begin Form.Close; end;

procedure TPlayerChrome.MaxClick(Sender: TObject);
begin
  if Form.WindowState = wsMaximized then SendMessage(Form.Handle, WM_SYSCOMMAND, SC_RESTORE, 0)
  else SendMessage(Form.Handle, WM_SYSCOMMAND, SC_MAXIMIZE, 0);
  Layout;
  Title.Invalidate;
end;

procedure HoldWindowSize(Form: TForm; Hold: Boolean);
begin
  var Chrome := TPlayerChrome(Form.FindComponent('PlayerWindowChrome'));
  if Chrome = nil then Exit;
  Chrome.FixedDialog := Hold;
  Chrome.Layout;
end;

procedure ApplyWindowDrag(Form: TForm);
begin
  if WindowDrag = nil then WindowDrag := TWindowDrag.Create(Application);
  if Form.FindComponent('PlayerWindowDrag') <> nil then Exit;
  var Mark := TComponent.Create(Form);
  Mark.Name := 'PlayerWindowDrag';
end;

procedure ApplyPlayerChrome(Form: TForm);
var Chrome: TPlayerChrome;
begin
  if Form.ClassName = 'TFrmMain' then Exit;
  if WindowDrag = nil then WindowDrag := TWindowDrag.Create(Application);
  Chrome := TPlayerChrome(Form.FindComponent('PlayerWindowChrome'));
  if Form.Parent <> nil then
  begin
    if Chrome <> nil then Chrome.Layout;
    Exit;
  end;
  if Chrome = nil then TPlayerChrome.Create(Form)
  else Chrome.Bind;
end;

end.
