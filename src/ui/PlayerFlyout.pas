unit PlayerFlyout;

interface

uses PlayerChrome, System.Classes, System.Types, Winapi.Windows, Winapi.Messages, Vcl.Forms, Vcl.Controls, Vcl.ExtCtrls;

type
  TPlayerFlyout = class(TPlayerWindow)
  private
    Timer: TTimer;
    StartY, TargetY, RestingY: Integer;
    Started: UInt64;
    HideAtEnd: Boolean;
    FChromeFree: Boolean;
    FRestingBounds: TRect;
    procedure Tick(Sender: TObject);
    procedure WMNCCalcSize(var Msg: TWMNCCalcSize); message WM_NCCALCSIZE;
    procedure WMNCHitTest(var Msg: TWMNCHitTest); message WM_NCHITTEST;
    procedure CMShowingChanged(var Msg: TMessage); message CM_SHOWINGCHANGED;
    procedure WMMouseActivate(var Msg: TWMMouseActivate); message WM_MOUSEACTIVATE;
    procedure WMDropFiles(var Msg: TWMDropFiles); message WM_DROPFILES;
  protected
    procedure CreateParams(var Params: TCreateParams); override;
    procedure CreateWnd; override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure Present(const Bounds: TRect; Animate: Boolean = False);
    procedure Dismiss(Animate: Boolean = False);
    procedure Arrange(const Bounds: TRect);
    property Dismissing: Boolean read HideAtEnd;
    property ChromeFree: Boolean read FChromeFree write FChromeFree;
    property RestingBounds: TRect read FRestingBounds;
  end;

implementation

uses System.Math, Winapi.Dwmapi, Winapi.ShellAPI, CurvedControls;

constructor TPlayerFlyout.Create(AOwner: TComponent);
begin
  inherited CreateNew(AOwner);
  BorderStyle := bsNone;
  Position := poDesigned;
  PopupMode := pmExplicit;
  if AOwner is TCustomForm then PopupParent := TCustomForm(AOwner);
  Color := DP_COLOR_SURFACE;
  DoubleBuffered := True;
  Timer := TTimer.Create(Self);
  Timer.Enabled := False;
  Timer.Interval := 16;
  Timer.OnTimer := Tick;
end;

procedure TPlayerFlyout.CreateParams(var Params: TCreateParams);
begin
  inherited;
  Params.ExStyle := (Params.ExStyle or WS_EX_TOOLWINDOW or WS_EX_NOACTIVATE) and not WS_EX_APPWINDOW;
end;

procedure TPlayerFlyout.CreateWnd;
begin
  inherited;
  if not FChromeFree then EnableDwmRoundedCorners(Handle);
  // The dock animates its own position; compositor show/hide effects are independent.
  var DisableTransitions: BOOL := True;
  DwmSetWindowAttribute(Handle, DWMWA_TRANSITIONS_FORCEDISABLED,
    @DisableTransitions, SizeOf(DisableTransitions));
  DragAcceptFiles(Handle, True);
end;

procedure TPlayerFlyout.WMNCCalcSize(var Msg: TWMNCCalcSize);
begin
  Msg.Result := 0;
end;

procedure TPlayerFlyout.WMNCHitTest(var Msg: TWMNCHitTest);
begin
  Msg.Result := HTCLIENT;
end;

procedure TPlayerFlyout.CMShowingChanged(var Msg: TMessage);
begin
  if Showing then ShowWindow(Handle, SW_SHOWNOACTIVATE)
  else ShowWindow(Handle, SW_HIDE);
  Msg.Result := 0;
end;

procedure TPlayerFlyout.WMMouseActivate(var Msg: TWMMouseActivate);
begin
  Msg.Result := MA_NOACTIVATE;
end;

procedure TPlayerFlyout.WMDropFiles(var Msg: TWMDropFiles);
begin
  if Assigned(Application.MainForm) and Application.MainForm.HandleAllocated then
  begin
    Msg.Result := SendMessage(Application.MainForm.Handle, WM_DROPFILES, WPARAM(Msg.Drop), 0);
    Exit;
  end;
  DragFinish(Msg.Drop);
end;

procedure TPlayerFlyout.Present(const Bounds: TRect; Animate: Boolean);
var WasVisible: Boolean;
begin
  WasVisible := Visible;
  Timer.Enabled := False;
  HideAtEnd := False;
  FRestingBounds := Bounds;
  TargetY := Bounds.Top;
  RestingY := TargetY;
  StartY := Top;
  if not WasVisible then StartY := TargetY + 24;
  HandleNeeded;
  SetBounds(Bounds.Left, TargetY, Bounds.Width, Bounds.Height);
  var PresentY := TargetY;
  if Animate then PresentY := StartY;
  if PresentY <> TargetY then Top := PresentY;
  // A first show is cloaked until the window and its children have painted, so
  // the compositor never presents an empty frame (owner saw a bare outline).
  // DWMWA_CLOAK (13) needs Windows 8; Windows 7 ignores it and keeps the
  // synchronous paint below.
  var Cloak: BOOL := not WasVisible;
  if Cloak then DwmSetWindowAttribute(Handle, 13, @Cloak, SizeOf(Cloak));
  Visible := True;
  SetWindowPos(Handle, HWND_TOP, Bounds.Left, PresentY, Bounds.Width, Bounds.Height,
    SWP_NOACTIVATE or SWP_SHOWWINDOW);
  if not WasVisible then
  begin
    RedrawWindow(Handle, nil, 0, RDW_INVALIDATE or RDW_ERASE or RDW_UPDATENOW or RDW_ALLCHILDREN);
    Cloak := False;
    DwmSetWindowAttribute(Handle, 13, @Cloak, SizeOf(Cloak));
  end;
  if Animate and (Top <> TargetY) then
  begin
    Started := GetTickCount64;
    Timer.Enabled := True;
  end;
end;

procedure TPlayerFlyout.Arrange(const Bounds: TRect);
begin
  FRestingBounds := Bounds;
  RestingY := Bounds.Top;
  var NewTop := Bounds.Top;
  if Timer.Enabled then NewTop := Top;
  SetBounds(Bounds.Left, NewTop, Bounds.Width, Bounds.Height);
end;

procedure TPlayerFlyout.Dismiss(Animate: Boolean);
begin
  Timer.Enabled := False;
  if not Animate or not Visible then
  begin Hide; Exit; end;
  StartY := Top;
  TargetY := Monitor.BoundsRect.Bottom + 4;
  HideAtEnd := True;
  Started := GetTickCount64;
  Timer.Enabled := True;
end;

procedure TPlayerFlyout.Tick(Sender: TObject);
var P: Double;
begin
  P := Min(1.0, (GetTickCount64 - Started) / 150.0);
  Top := StartY + Round((TargetY - StartY) * (1 - Power(1 - P, 3)));
  if P >= 1 then
  begin
    Timer.Enabled := False;
    if HideAtEnd then
    begin
      Hide;
      Top := RestingY;
      HideAtEnd := False;
    end;
  end;
end;

end.
