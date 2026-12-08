unit PlayerChrome;

interface
uses Vcl.Forms, Vcl.Controls, Winapi.Messages;

type
  TPlayerWindow = class(TForm)
  protected
    procedure CreateParams(var Params: TCreateParams); override;
    procedure CreateWnd; override;
    procedure WndProc(var Message: TMessage); override;
  end;

procedure ApplyPlayerChrome(Form: TForm; TitleOnlyDrag: Boolean = False);

implementation
uses PlayerLanguage, System.Classes, System.Types, System.Math, System.Generics.Collections,
  System.SysUtils, System.IOUtils, Winapi.Windows, Winapi.CommCtrl, Winapi.Dwmapi, Vcl.ExtCtrls,
  Vcl.ComCtrls, Vcl.StdCtrls, CurvedControls;

type
  TPlayerChrome = class(TComponent)
  private
    Form: TForm;
    Title: TModernTitleBar;
    CloseButton, MaxButton: TModernVectorButton;
    FUpdating: Boolean;
    Surfaces: TList<HWND>;
    PreviousProc: TWndMethod;
    FixedDialog: Boolean;
    FTitleOnlyDrag: Boolean;
    procedure WindowProc(var Msg: TMessage);
    procedure BindSurfaces(Parent: TWinControl);
    procedure CloseClick(Sender: TObject);
    procedure MaxClick(Sender: TObject);
    procedure Layout;
  public
    constructor Create(AOwner: TComponent; TitleOnlyDrag: Boolean); reintroduce;
    destructor Destroy; override;
    procedure Bind;
  end;

function SurfaceProc(Wnd: HWND; Msg: UINT; W: WPARAM; L: LPARAM;
  ID: UINT_PTR; Data: DWORD_PTR): LRESULT; stdcall;
var Chrome: TPlayerChrome;
begin
  if Msg=WM_NCDESTROY then
  begin RemoveWindowSubclass(Wnd,@SurfaceProc,ID); Exit(DefSubclassProc(Wnd,Msg,W,L)); end;
  Chrome:=TPlayerChrome(Data);
  if csDestroying in Chrome.Form.ComponentState then Exit(DefSubclassProc(Wnd,Msg,W,L));
  // Settings uses real TGraphicControl buttons on TPanel. A TGraphicControl
  // receives mouse input through its parent HWND. Redirecting the parent's
  // WM_LBUTTONDOWN to HTCAPTION swallows the button's first click.
  // Title-only drag keeps all Settings controls interactive.
  if (Msg=WM_LBUTTONDOWN) and (Chrome.Form.Parent=nil) and
    not Chrome.FTitleOnlyDrag and IsWindowEnabled(Chrome.Form.Handle) then
  begin
    ReleaseCapture;
    var Cursor := Mouse.CursorPos;
    SendMessage(Chrome.Form.Handle, WM_NCLBUTTONDOWN, HTCAPTION, MakeLParam(Cursor.X, Cursor.Y));
    Exit(0);
  end;
  Result:=DefSubclassProc(Wnd,Msg,W,L);
end;

procedure StripNativeFrameStyles(StyleIndex: WPARAM; Styles: PStyleStruct);
begin
  if Styles = nil then Exit;
  case Integer(StyleIndex) of
    GWL_STYLE: Styles^.styleNew := Styles^.styleNew and not (WS_CAPTION or WS_THICKFRAME or WS_SYSMENU);
    GWL_EXSTYLE: Styles^.styleNew := Styles^.styleNew and
      not (WS_EX_DLGMODALFRAME or WS_EX_WINDOWEDGE or WS_EX_CLIENTEDGE);
  end;
end;

procedure TPlayerWindow.CreateParams(var Params: TCreateParams);
begin
  inherited;
  Params.Style := Params.Style and not (WS_CAPTION or WS_THICKFRAME or WS_SYSMENU);
  if Parent = nil then Params.Style := Params.Style or WS_POPUP;
  Params.ExStyle := Params.ExStyle and not (WS_EX_DLGMODALFRAME or WS_EX_WINDOWEDGE or WS_EX_CLIENTEDGE);
end;

procedure TPlayerWindow.CreateWnd;
begin
  inherited;
  if Parent = nil then
  begin
    var NoBorder: DWORD := $FFFFFFFE;
    DwmSetWindowAttribute(Handle, DWMWA_BORDER_COLOR, @NoBorder, SizeOf(NoBorder));
  end;
end;

procedure TPlayerWindow.WndProc(var Message: TMessage);
begin
  case Message.Msg of
    WM_NCPAINT: begin Message.Result := 0; Exit; end;
    WM_NCACTIVATE: begin Message.Result := 1; Exit; end;
  end;
  inherited;
  if Message.Msg = WM_STYLECHANGING then
    StripNativeFrameStyles(Message.WParam, PStyleStruct(Message.LParam));
end;

// A designed popup's bottom action bar is aligned inside the window's 6 px
// resize edge; paint that edge in the bar colour (with its divider) so the
// band reaches the window edges instead of floating on dark strips.
function ActionBarOf(Form: TForm): TPanel;
begin
  Result := nil;
  for var I := 0 to Form.ControlCount - 1 do
    if (Form.Controls[I] is TPanel) and Form.Controls[I].Visible and
       (TPanel(Form.Controls[I]).Color = DP_COLOR_ELEVATED) and
       ((Form.Controls[I].Align = alBottom) or
        ((Form.Controls[I].Align = alNone) and (Form.Controls[I].Tag = $AB))) then
    begin
      Result := TPanel(Form.Controls[I]);
      Result.Tag := $AB;
      Exit;
    end;
end;

procedure PaintActionBarEdge(Form: TForm; Wnd: HWND);
begin
  for var I := 0 to Form.ControlCount - 1 do
    if (Form.Controls[I] is TPanel) and (Form.Controls[I].Align = alBottom) and
       Form.Controls[I].Visible and (TPanel(Form.Controls[I]).Color = DP_COLOR_ELEVATED) then
    begin
      var Bar := Form.Controls[I];
      var DC := GetDC(Wnd);
      if DC = 0 then Exit;
      var Fill := CreateSolidBrush(DP_COLOR_ELEVATED);
      var Line := CreateSolidBrush(DP_COLOR_BORDER);
      try
        var R := Rect(0, Bar.Top, Form.ClientWidth, Form.ClientHeight);
        FillRect(DC, R, Fill);
        R.Bottom := R.Top + 1;
        FillRect(DC, R, Line);
      finally
        DeleteObject(Fill); DeleteObject(Line);
        ReleaseDC(Wnd, DC);
      end;
      Exit;
    end;
end;

function ChromeProc(Wnd: HWND; Msg: UINT; W: WPARAM; L: LPARAM;
  ID: UINT_PTR; Data: DWORD_PTR): LRESULT; stdcall;
var Chrome: TPlayerChrome; R: TRect; Current: DWORD_PTR;
    ComposeShow, ComposeResize: Boolean; Cloaked: BOOL;
begin
  Chrome := TPlayerChrome(Data);
  if csDestroying in Chrome.Form.ComponentState then Exit(DefSubclassProc(Wnd,Msg,W,L));
  if (Msg = WM_SYSCOMMAND) and ((W and $FFF0) = SC_SIZE) then Exit(0);
  ComposeShow := (Msg = WM_WINDOWPOSCHANGED) and (L <> 0) and
    ((PWindowPos(L)^.flags and SWP_SHOWWINDOW) <> 0);
  ComposeResize := (Msg = WM_SYSCOMMAND) and
    ((W and $FFF0 = SC_MAXIMIZE) or (W and $FFF0 = SC_RESTORE)) and
    IsWindowVisible(Wnd);
  if ComposeResize then
  begin
    Cloaked := True;
    ComposeResize := Succeeded(DwmSetWindowAttribute(Wnd, DWMWA_CLOAK, @Cloaked, SizeOf(Cloaked)));
  end;
  if (Msg = WM_WINDOWPOSCHANGING) and (L <> 0) and
     ((PWindowPos(L)^.flags and SWP_SHOWWINDOW) <> 0) then
  begin
    var DisableTransitions: BOOL := True;
    DwmSetWindowAttribute(Wnd, DWMWA_TRANSITIONS_FORCEDISABLED,
      @DisableTransitions, SizeOf(DisableTransitions));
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
  if (Msg=WM_LBUTTONDOWN) and (Chrome.Form.Parent=nil) and not Chrome.FTitleOnlyDrag then
  begin
    ReleaseCapture;
    var Cursor := Mouse.CursorPos;
    SendMessage(Wnd, WM_NCLBUTTONDOWN, HTCAPTION, MakeLParam(Cursor.X, Cursor.Y));
    Exit(0);
  end;
  try
    Result := DefSubclassProc(Wnd, Msg, W, L);
    if (Msg = WM_PAINT) and (Chrome.Form.Parent = nil) and IsWindow(Wnd) then
      PaintActionBarEdge(Chrome.Form, Wnd);
    if (Msg = WM_STYLECHANGING) and (Chrome.Form.Parent = nil) then
      StripNativeFrameStyles(W, PStyleStruct(L));
    if (ComposeShow or ComposeResize) and IsWindow(Wnd) then Chrome.Layout;
    if ComposeShow and IsWindow(Wnd) then Chrome.BindSurfaces(Chrome.Form);
    if (ComposeShow or ComposeResize) and IsWindow(Wnd) then
    begin
      if ComposeShow and SameText(Chrome.Form.ClassName, 'TFrmPreferences') then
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
    if (ComposeShow or ComposeResize) and IsWindow(Wnd) then
    begin
      Cloaked := False;
      DwmSetWindowAttribute(Wnd, DWMWA_CLOAK, @Cloaked, SizeOf(Cloaked));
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

constructor TPlayerChrome.Create(AOwner: TComponent; TitleOnlyDrag: Boolean);
var H: Integer; AbsoluteContent: Boolean;
begin
  inherited Create(AOwner);
  FTitleOnlyDrag := TitleOnlyDrag;
  Name := 'PlayerWindowChrome';
  Form := TForm(AOwner);
  Surfaces:=TList<HWND>.Create;
  Form.DisableAlign;
  try
  FixedDialog:=Form.BorderStyle in [bsDialog,bsSingle];
  Form.Constraints.MinWidth:=Max(Form.Constraints.MinWidth,Min(Form.Width,MulDiv(480,Form.CurrentPPI,96)));
  Form.Constraints.MinHeight:=Max(Form.Constraints.MinHeight,Form.Height);
  // Keep a real form-owned resize strip outside aligned child HWNDs.
  var Edge:=MulDiv(6,Form.CurrentPPI,96);
  Form.Padding.SetBounds(Edge,0,Edge,Edge);
  H:=MulDiv(36,Form.CurrentPPI,96);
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
  CloseButton.CornerRadius := 6;
  CloseButton.Hint := 'Close';
  CloseButton.ShowHint := True;
  CloseButton.OnClick := CloseClick;
  MaxButton := TModernVectorButton.Create(Self);
  MaxButton.Parent := Title;
  MaxButton.IconKind := ikMaximize;
  MaxButton.CornerRadius := 6;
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
    StripNativeFrameStyles(Msg.WParam, PStyleStruct(Msg.LParam));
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
var Data: DWORD_PTR;
begin
  Form.WindowProc:=PreviousProc;
  if Form.HandleAllocated then RemoveWindowSubclass(Form.Handle, @ChromeProc, 402);
  for var Wnd in Surfaces do
    if GetWindowSubclass(Wnd,@SurfaceProc,404,Data) and (Data=DWORD_PTR(Self)) then
      RemoveWindowSubclass(Wnd,@SurfaceProc,404);
  Surfaces.Free;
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
  end;
  Layout;
  BindSurfaces(Form);
end;

procedure TPlayerChrome.BindSurfaces(Parent: TWinControl);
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
      // Do not subclass interactive Settings panels for caption dragging:
      // their graphic children need an untouched HWND mouse dispatch path.
      if not FTitleOnlyDrag and Child.HandleAllocated and ((Child is TPanel) or (Child is TGroupBox) or
        (Child is TTabSheet) or (Child is TScrollBox) or (Child is TModernCardPanel)) then
      begin
        var Existing: DWORD_PTR;
        if not GetWindowSubclass(Child.Handle,@SurfaceProc,404,Existing) then
        begin
          SetWindowSubclass(Child.Handle,@SurfaceProc,404,DWORD_PTR(Self));
          Surfaces.Add(Child.Handle);
        end;
      end;
      BindSurfaces(Child);
    end;
end;

procedure TPlayerChrome.Layout;
var H: Integer; ShowTitle: Boolean; Bounds: TRect;
begin
  if FUpdating or (csDestroying in ComponentState) or (csDestroying in Form.ComponentState) then Exit;
  FUpdating := True;
  try
  ShowTitle := Form.Parent = nil;
  if Title.Visible <> ShowTitle then Title.Visible := ShowTitle;
  if not ShowTitle then
  begin
    if (Form.Padding.Left <> 0) or (Form.Padding.Top <> 0) or
       (Form.Padding.Right <> 0) or (Form.Padding.Bottom <> 0) then
      Form.Padding.SetBounds(0,0,0,0);
    Exit;
  end;
  var Edge:=MulDiv(6,Form.CurrentPPI,96);
  H := MulDiv(36, Form.CurrentPPI, 96);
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
  var ButtonWidth := MulDiv(30, Form.CurrentPPI, 96);
  var ButtonHeight := MulDiv(26, Form.CurrentPPI, 96);
  var ButtonGap := MulDiv(4, Form.CurrentPPI, 96);
  var ButtonTop := (TitleHeight - ButtonHeight) div 2;
  var CloseLeft := Title.Width - Edge - ButtonWidth;
  PlaceLocalized(CloseButton, CloseLeft, ButtonTop, ButtonWidth, ButtonHeight);
  MaxButton.Visible := (Form.BorderStyle = bsSizeable) and not FixedDialog;
  PlaceLocalized(MaxButton, CloseLeft - ButtonGap - ButtonWidth, ButtonTop,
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

procedure ApplyPlayerChrome(Form: TForm; TitleOnlyDrag: Boolean);
var Chrome: TPlayerChrome;
begin
  if Form.ClassName = 'TFrmMain' then Exit;
  // Preferences contains windowless TGraphicControl buttons (notably the
  // sidebar toggle). Dragging a panel as HTCAPTION eats their WM_LBUTTONDOWN.
  // Preserve the title bar drag while allowing every Settings control to
  // receive normal Down/Up/Click input, including on the first activation.
  if SameText(Form.ClassName, 'TFrmPreferences') then
    TitleOnlyDrag := True;
  Chrome := TPlayerChrome(Form.FindComponent('PlayerWindowChrome'));
  if Form.Parent <> nil then
  begin
    if Chrome <> nil then Chrome.Layout;
    Exit;
  end;
  if Chrome = nil then
    TPlayerChrome.Create(Form, TitleOnlyDrag)
  else
  begin
    // OnShow/PageChange may re-bind the same chrome: never downgrade an
    // existing title-only window to whole-surface dragging.
    if TitleOnlyDrag then Chrome.FTitleOnlyDrag := True;
    Chrome.Bind;
  end;
end;

end.
