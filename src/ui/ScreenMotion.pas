unit ScreenMotion;

// Parts of a window that trade places, drawn from ready pictures.

interface

uses Winapi.Windows, System.Classes, System.Types, System.SysUtils;

type
  TShiftFrame = reference to procedure(DC: HDC; Progress: Single);

  // From 0 to 1 or back. The first way is an even one; turned on the way it
  // goes on from where it is, with the speed it has.
  TGlide = record
  private
    FFrom, FSpeed, FStart, FDuration, FPull: Double;
  public
    Goal: Integer;
    Value: Double;
    Done: Boolean;
    procedure Start(AGoal: Integer; Now, Duration: Double);
    procedure Turn(AGoal: Integer; Now, Pull: Double);
    procedure Advance(Now: Double);
  end;

  // Parts of a window trading places (a side panel opening). The window takes
  // its new layout once, under a still picture; the movement itself is drawn
  // from ready pictures, so it stays even whatever the window or film costs.
  TShiftMotion = class
  private
    FWindow: HWND;
    FArea: TRect;
    FThread: TThread;
    FBefore, FAfter, FWork: HDC;
    FBeforeBits, FAfterBits, FWorkBits, FOldBefore, FOldAfter, FOldWork: HGDIOBJ;
    FFrame: TShiftFrame;
    FGlide: TGlide;
    FPhase: (mpMoving, mpReturned, mpFading, mpOver);
    FFadeStart: Double;
    FAsked: Integer;
    procedure Show(Alpha: Single);
    function Picture(Target: HDC; Source: HWND; X, Y, W, H: Integer): Boolean;
    procedure Run(Fade: Integer);
    procedure Await(var Last: Double);
  public
    destructor Destroy; override;
    // Area in screen pixels. Source 0 copies the screen, a window is asked to
    // draw itself (its client area starts at the corner of Area, or OffX, OffY
    // before it: a part of the window can be covered and its round corners left alone).
    function Cover(const Area: TRect; Source: HWND = 0; OffX: Integer = 0; OffY: Integer = 0): Boolean;
    // The new look of a window, placed at X, Y of the area.
    procedure Take(Source: HWND; X, Y, W, H: Integer);
    procedure Play(Duration, Fade: Integer; const Frame: TShiftFrame);
    // For a movement of Play: Forward is the new layout, else back to the old
    // one. False when it is over and a new movement is needed.
    function Turn(Forward: Boolean): Boolean;
    // Back at the start: the window takes its old layout again, then Settled.
    function Returned: Boolean;
    procedure Settled;
    function Running: Boolean;
    // The same, drawn by the window's own thread: with every picture of the
    // screen the window gets Msg and answers with Step. It goes on reading its
    // messages all the while. Step is True when the movement is over: Forward
    // tells at which layout. The picture stays until Finish.
    procedure Drive(Duration: Integer; const Frame: TShiftFrame; Window: HWND; Msg: UINT);
    function Step: Boolean;
    // Arrives in a moment, without returning to the window's messages.
    procedure Arrive;
    function Forward: Boolean;
    procedure Finish;
    property Area: TRect read FArea;
    property Before: HDC read FBefore;
    property After: HDC read FAfter;
  end;

procedure BlendPart(DC: HDC; X, Y, W, H: Integer; Source: HDC; SX, SY: Integer; Alpha: Single);

// Off when Windows itself is told not to animate, over remote desktop, and
// when the desktop is not composed.
function ScreenMotionAllowed: Boolean;

implementation

uses Winapi.Messages, Winapi.Dwmapi, System.Math, UiTween;

const
  ClassTitle = 'VLCModernScreenMotion';

  PW_CLIENTONLY = 1;

function PrintWindow(Wnd: HWND; DC: HDC; Flags: UINT): BOOL; stdcall; external user32;

function Clock: Double;
var Counter, Frequency: Int64;
begin
  QueryPerformanceCounter(Counter);
  QueryPerformanceFrequency(Frequency);
  Result := Counter * 1000.0 / Frequency;
end;

function Part(Elapsed, Duration: Double): Double;
begin
  Result := EnsureRange(Elapsed / Duration, 0.0, 1.0);
end;

// Sets off and lands softly, with no burst of speed on the way.
function Ease(P: Double): Double;
begin
  Result := (1 - Cos(Pi * P)) / 2;
end;

{ TGlide }

procedure TGlide.Start(AGoal: Integer; Now, Duration: Double);
begin
  Goal := AGoal;
  FFrom := 1 - AGoal;
  Value := FFrom;
  FSpeed := 0;
  FStart := Now;
  FDuration := Duration;
  FPull := 0;
  Done := False;
end;

procedure TGlide.Turn(AGoal: Integer; Now, Pull: Double);
begin
  Advance(Now);
  Goal := AGoal;
  FFrom := Value;
  FStart := Now;
  FPull := Pull;
  Done := False;
end;

procedure TGlide.Advance(Now: Double);
begin
  if Done then Exit;
  var T := Max(0, Now - FStart);
  if FPull = 0 then
  begin
    var P := Part(T, FDuration);
    Value := FFrom + (Goal - FFrom) * Ease(P);
    FSpeed := (Goal - FFrom) * Pi / 2 * Sin(Pi * P) / FDuration;
    Done := P >= 1;
  end
  else
  begin
    var Offset: Double;
    DrawnTo(FFrom - Goal, FSpeed, FPull, T, Offset, FSpeed);
    Value := EnsureRange(Goal + Offset, 0.0, 1.0);
    FFrom := Value;
    FStart := Now;
    Done := (Abs(Offset) < 0.0015) and (Abs(FSpeed) < 0.0001);
  end;
  if Done then begin Value := Goal; FSpeed := 0; end;
end;

function ScreenMotionAllowed: Boolean;
var Animate, Composed: BOOL;
begin
  Animate := True;
  SystemParametersInfo($1042 {SPI_GETCLIENTAREAANIMATION}, 0, @Animate, 0);
  Composed := False;
  Result := Animate and (GetSystemMetrics(SM_REMOTESESSION) = 0) and
    Succeeded(DwmIsCompositionEnabled(Composed)) and Composed;
end;

function NewCanvas(Screen: HDC; W, H: Integer; out Bitmap, Old: HGDIOBJ): HDC;
var Info: TBitmapInfo; Bits: Pointer;
begin
  FillChar(Info, SizeOf(Info), 0);
  Info.bmiHeader.biSize := SizeOf(TBitmapInfoHeader);
  Info.bmiHeader.biWidth := W;
  Info.bmiHeader.biHeight := -H;
  Info.bmiHeader.biPlanes := 1;
  Info.bmiHeader.biBitCount := 32;
  Old := 0;
  Result := 0;
  Bitmap := CreateDIBSection(Screen, Info, DIB_RGB_COLORS, Bits, 0, 0);
  if Bitmap = 0 then Exit;
  Result := CreateCompatibleDC(Screen);
  if Result = 0 then Exit;
  Old := SelectObject(Result, Bitmap);
end;

{ TShiftMotion }

procedure PutPicture(Wnd: HWND; DC: HDC; X, Y, W, H: Integer; Alpha: Single);
var Blend: TBlendFunction; Place, Origin: TPoint; Size: TSize;
begin
  Place := Point(X, Y); Origin := Point(0, 0);
  Size.cx := W; Size.cy := H;
  Blend.BlendOp := AC_SRC_OVER; Blend.BlendFlags := 0; Blend.AlphaFormat := 0;
  Blend.SourceConstantAlpha := Round(255 * EnsureRange(Alpha, 0.0, 1.0));
  UpdateLayeredWindow(Wnd, 0, @Place, @Size, DC, @Origin, 0, @Blend, ULW_ALPHA);
end;

procedure BlendPart(DC: HDC; X, Y, W, H: Integer; Source: HDC; SX, SY: Integer; Alpha: Single);
var Blend: TBlendFunction; Info: Winapi.Windows.TBitmap;
begin
  // AlphaBlend refuses anything outside the picture.
  if GetObject(GetCurrentObject(Source, OBJ_BITMAP), SizeOf(Info), @Info) = 0 then Exit;
  if SX < 0 then begin Dec(X, SX); Inc(W, SX); SX := 0; end;
  if SY < 0 then begin Dec(Y, SY); Inc(H, SY); SY := 0; end;
  W := Min(W, Info.bmWidth - SX);
  H := Min(H, Info.bmHeight - SY);
  if (W <= 0) or (H <= 0) or (Alpha <= 0) then Exit;
  if Alpha >= 1 then begin BitBlt(DC, X, Y, W, H, Source, SX, SY, SRCCOPY); Exit; end;
  Blend.BlendOp := AC_SRC_OVER; Blend.BlendFlags := 0; Blend.AlphaFormat := 0;
  Blend.SourceConstantAlpha := Round(255 * Alpha);
  Winapi.Windows.AlphaBlend(DC, X, Y, W, H, Source, SX, SY, W, H, Blend);
end;

procedure RegisterMotionClass;
var Info: TWndClass;
begin
  FillChar(Info, SizeOf(Info), 0);
  if GetClassInfo(HInstance, ClassTitle, Info) then Exit;
  FillChar(Info, SizeOf(Info), 0);
  Info.lpfnWndProc := @DefWindowProc;
  Info.hInstance := HInstance;
  Info.hbrBackground := GetStockObject(BLACK_BRUSH);
  Info.lpszClassName := ClassTitle;
  Winapi.Windows.RegisterClass(Info);
end;

destructor TShiftMotion.Destroy;
begin
  Finish;
  inherited;
end;

procedure TShiftMotion.Finish;

  procedure Drop(var DC: HDC; var Bits: HGDIOBJ; Old: HGDIOBJ);
  begin
    if DC <> 0 then begin SelectObject(DC, Old); DeleteDC(DC); end;
    if Bits <> 0 then DeleteObject(Bits);
    DC := 0; Bits := 0;
  end;

begin
  if FThread <> nil then
  begin
    FThread.Terminate;
    FThread.WaitFor;
    FreeAndNil(FThread);
  end;
  if FWindow <> 0 then DestroyWindow(FWindow);
  FWindow := 0;
  Drop(FBefore, FBeforeBits, FOldBefore);
  Drop(FAfter, FAfterBits, FOldAfter);
  Drop(FWork, FWorkBits, FOldWork);
  FFrame := nil;
end;

procedure TShiftMotion.Show(Alpha: Single);
begin
  PutPicture(FWindow, FWork, FArea.Left, FArea.Top, FArea.Width, FArea.Height, Alpha);
end;

function TShiftMotion.Cover(const Area: TRect; Source: HWND; OffX, OffY: Integer): Boolean;
begin
  Finish;
  Result := False;
  if Area.IsEmpty then Exit;
  FArea := Area;
  RegisterMotionClass;
  var Screen := GetDC(0);
  try
    FBefore := NewCanvas(Screen, Area.Width, Area.Height, FBeforeBits, FOldBefore);
    FAfter := NewCanvas(Screen, Area.Width, Area.Height, FAfterBits, FOldAfter);
    FWork := NewCanvas(Screen, Area.Width, Area.Height, FWorkBits, FOldWork);
    if (FBefore <> 0) and (FAfter <> 0) and (FWork <> 0) then
      if Source = 0 then Result := BitBlt(FBefore, 0, 0, Area.Width, Area.Height, Screen, Area.Left, Area.Top, SRCCOPY)
      else if (OffX = 0) and (OffY = 0) then Result := PrintWindow(Source, FBefore, PW_CLIENTONLY)
      else Result := Picture(FBefore, Source, -OffX, -OffY, OffX + Area.Width, OffY + Area.Height);
  finally ReleaseDC(0, Screen); end;
  if Result then
  begin
    BitBlt(FWork, 0, 0, Area.Width, Area.Height, FBefore, 0, 0, SRCCOPY);
    FWindow := CreateWindowEx(WS_EX_LAYERED or WS_EX_TRANSPARENT or WS_EX_TOPMOST or WS_EX_TOOLWINDOW or WS_EX_NOACTIVATE,
      ClassTitle, nil, WS_POPUP, Area.Left, Area.Top, Area.Width, Area.Height, 0, 0, HInstance, nil);
    Result := FWindow <> 0;
  end;
  if not Result then begin Finish; Exit; end;
  Show(1);
  ShowWindow(FWindow, SW_SHOWNOACTIVATE);
  DwmFlush;
end;

procedure TShiftMotion.Take(Source: HWND; X, Y, W, H: Integer);
begin
  if FAfter <> 0 then Picture(FAfter, Source, X, Y, W, H);
end;

function TShiftMotion.Picture(Target: HDC; Source: HWND; X, Y, W, H: Integer): Boolean;
var Bits, Old: HGDIOBJ;
begin
  Result := False;
  if (W <= 0) or (H <= 0) then Exit;
  var Screen := GetDC(0);
  var Copy := NewCanvas(Screen, W, H, Bits, Old);
  ReleaseDC(0, Screen);
  if Copy <> 0 then
  begin
    Result := PrintWindow(Source, Copy, PW_CLIENTONLY);
    BitBlt(Target, X, Y, W, H, Copy, 0, 0, SRCCOPY);
    SelectObject(Copy, Old);
    DeleteDC(Copy);
  end;
  if Bits <> 0 then DeleteObject(Bits);
end;

// The next picture of the screen.
procedure TShiftMotion.Await(var Last: Double);
begin
  if Failed(DwmFlush) or (Clock - Last < 3) then Sleep(8);
  Last := Clock;
end;

procedure TShiftMotion.Run(Fade: Integer);
begin
  var Last: Double := Clock;
  while not TThread.CheckTerminated do
  begin
    var P: Double := -1; // nothing new to draw
    var F: Double := 0;
    TMonitor.Enter(Self);
    try
      var Now := Clock;
      if FPhase = mpMoving then
      begin
        FGlide.Advance(Now);
        P := FGlide.Value;
        if FGlide.Done then
          if FGlide.Goal = 1 then begin FPhase := mpFading; FFadeStart := Now; end
          else FPhase := mpReturned;
      end
      else if FPhase = mpFading then
      begin
        F := Part(Now - FFadeStart, Fade);
        if F >= 1 then FPhase := mpOver;
      end;
    finally TMonitor.Exit(Self); end;
    if P >= 0 then begin FFrame(FWork, P); GdiFlush; Show(1); end
    else if F > 0 then Show(1 - F);
    if F >= 1 then Break;
    Await(Last);
  end;
end;

function TShiftMotion.Turn(Forward: Boolean): Boolean;
begin
  TMonitor.Enter(Self);
  try
    Result := (FThread <> nil) and (FPhase in [mpMoving, mpReturned]);
    if not Result or (FGlide.Goal = Ord(Forward)) then Exit;
    FGlide.Turn(Ord(Forward), Clock, TurnPull);
    FPhase := mpMoving;
  finally TMonitor.Exit(Self); end;
end;

function TShiftMotion.Returned: Boolean;
begin
  Result := (FThread <> nil) and (FPhase = mpReturned);
end;

function TShiftMotion.Running: Boolean;
begin
  Result := (FThread <> nil) and (FPhase <> mpOver);
end;

procedure TShiftMotion.Settled;
begin
  TMonitor.Enter(Self);
  try
    if FPhase <> mpReturned then Exit;
    FFadeStart := Clock;
    FPhase := mpFading;
  finally TMonitor.Exit(Self); end;
end;

procedure TShiftMotion.Drive(Duration: Integer; const Frame: TShiftFrame; Window: HWND; Msg: UINT);
begin
  if FWindow = 0 then Exit;
  FFrame := Frame;
  FPhase := mpMoving;
  FAsked := 0;
  FGlide.Start(1, Clock, Duration);
  var Worker: TThread := nil;
  Worker := TThread.CreateAnonymousThread(
    procedure
    begin
      var Last: Double := Clock;
      while not TThread.CheckTerminated do
      begin
        // One at a time: whatever else waits for the window comes in between.
        if InterlockedExchange(FAsked, 1) = 0 then PostMessage(Window, Msg, 0, 0);
        Await(Last);
      end;
    end);
  Worker.FreeOnTerminate := False;
  FThread := Worker;
  Worker.Start;
end;

function TShiftMotion.Step: Boolean;
begin
  InterlockedExchange(FAsked, 0);
  FGlide.Advance(Clock);
  FFrame(FWork, FGlide.Value);
  GdiFlush;
  Show(1);
  Result := FGlide.Done;
end;

procedure TShiftMotion.Arrive;
begin
  FGlide.Turn(FGlide.Goal, Clock, 3 * TurnPull);
  var Last: Double := Clock;
  var Limit := Last + 250;
  while not Step and (Last < Limit) do Await(Last);
end;

function TShiftMotion.Forward: Boolean;
begin
  Result := FGlide.Goal = 1;
end;

procedure TShiftMotion.Play(Duration, Fade: Integer; const Frame: TShiftFrame);
begin
  if FWindow = 0 then Exit;
  FFrame := Frame;
  FPhase := mpMoving;
  FGlide.Start(1, Clock, Duration);
  var Worker: TThread := nil;
  Worker := TThread.CreateAnonymousThread(
    procedure
    begin
      Run(Fade);
      Show(0);
    end);
  Worker.FreeOnTerminate := False;
  Worker.Priority := tpHigher;
  FThread := Worker;
  Worker.Start;
end;

end.
