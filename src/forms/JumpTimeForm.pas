unit JumpTimeForm;

interface

uses Winapi.Windows, Winapi.Messages, System.SysUtils, System.Classes, System.Types, Vcl.Graphics, Vcl.Controls, Vcl.StdCtrls,
  PromptWindows, CurvedControls;

type
  // Hours, minutes and seconds as large digits: typed, turned by the wheel or
  // the arrow keys, the lit pair being the one that changes.
  TTimeDial = class(TCustomControl)
  private
    FParts: array[0..2] of Integer;
    FPart, FTyped: Integer;
    FLimit: Int64;
    FOnChange: TNotifyEvent;
    function PartRect(Index: Integer): TRect;
    function GetSeconds: Int64;
    procedure SetSeconds(Value: Int64);
    procedure Turn(Amount: Integer);
    procedure Lit(Index: Integer);
    procedure Changed;
    procedure WMEraseBkgnd(var Msg: TWMEraseBkgnd); message WM_ERASEBKGND;
    procedure WMGetDlgCode(var Msg: TWMGetDlgCode); message WM_GETDLGCODE;
    procedure CMFocusChanged(var Msg: TMessage); message CM_FOCUSCHANGED;
  protected
    procedure Paint; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure KeyPress(var Key: Char); override;
  public
    constructor Create(AOwner: TComponent); override;
    property Seconds: Int64 read GetSeconds write SetSeconds;
    property OnChange: TNotifyEvent read FOnChange write FOnChange;
  end;

  TFrmJumpTime = class(TPromptWindow)
  private
    FDial: TTimeDial;
    FTrack: TPlayerSlider;
    FJump: TPlayerTextButton;
    FLength: Int64;
    FFollowing: Boolean;
    procedure DialChange(Sender: TObject);
    procedure TrackChange(Sender: TObject);
    procedure JumpClick(Sender: TObject);
  protected
    function Arrange: Integer; override;
    procedure DrawSheet(Canvas: TCanvas); override;
    procedure DoShow; override;
  public
    constructor Create(AOwner: TComponent); override;
  end;

var
  FrmJumpTime: TFrmJumpTime;

implementation

uses System.Math, MainForm, PremiumParts, PlayerLanguage;

function Clock(Value: Int64): string;
begin
  Result := Format('%d:%.2d:%.2d', [Value div 3600, Value mod 3600 div 60, Value mod 60]);
end;

{ TTimeDial }

constructor TTimeDial.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := ControlStyle + [csOpaque];
  DoubleBuffered := True;
  TabStop := True;
  FPart := 1;
end;

// A time reads from left to right in every language.
function TTimeDial.PartRect(Index: Integer): TRect;
begin
  var U: Single := CurrentPPI / 96;
  var Wide := Round(92 * U); var Gap := Round(22 * U);
  var Left := (Width - 3 * Wide - 2 * Gap) div 2 + Index * (Wide + Gap);
  Result := Rect(Left, Round(12 * U), Left + Wide, Round(78 * U));
end;

function TTimeDial.GetSeconds: Int64;
begin Result := Int64(FParts[0]) * 3600 + FParts[1] * 60 + FParts[2]; end;

procedure TTimeDial.SetSeconds(Value: Int64);
begin
  Value := EnsureRange(Value, 0, 99 * 3600 + 3599);
  FParts[0] := Value div 3600; FParts[1] := Value mod 3600 div 60; FParts[2] := Value mod 60;
  FTyped := 0;
  Invalidate;
end;

procedure TTimeDial.Changed;
begin
  if (FLimit > 0) and (Seconds > FLimit) then SetSeconds(FLimit);
  Invalidate;
  if Assigned(FOnChange) then FOnChange(Self);
end;

procedure TTimeDial.Turn(Amount: Integer);
const Weight: array[0..2] of Integer = (3600, 60, 1);
begin
  SetSeconds(Seconds + Amount * Weight[FPart]);
  Changed;
end;

procedure TTimeDial.Lit(Index: Integer);
begin
  FPart := EnsureRange(Index, 0, 2);
  FTyped := 0;
  Invalidate;
end;

procedure TTimeDial.WMEraseBkgnd(var Msg: TWMEraseBkgnd);
begin Msg.Result := 1; end;

procedure TTimeDial.WMGetDlgCode(var Msg: TWMGetDlgCode);
begin Msg.Result := DLGC_WANTARROWS or DLGC_WANTCHARS; end;

procedure TTimeDial.CMFocusChanged(var Msg: TMessage);
begin inherited; Invalidate; end;

procedure TTimeDial.Paint;
const Names: array[0..2] of string = ('Hours', 'Minutes', 'Seconds');
begin
  var U: Single := CurrentPPI / 96;
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := DP_COLOR_SURFACE;
  Canvas.FillRect(ClientRect);
  var G := SmoothGraphics(Canvas.Handle);
  try
    FillRound(G, ClientRect, 16 * U, MakeGDIColor(DP_COLOR_ELEVATED), CardLine);
    if Focused then FillRound(G, PartRect(FPart), 12 * U, MakeGDIColor(DP_COLOR_TEXT, 20), 0);
  finally G.Free; end;
  for var I := 0 to 2 do
  begin
    var R := PartRect(I);
    var Text := Format('%.2d', [FParts[I]]);
    var Colour := DP_COLOR_TEXT;
    if Focused and (I = FPart) then Colour := DP_COLOR_ACCENT;
    DrawWords(Canvas, Text, R, 32, Colour, DT_CENTER, False, True);
    if I > 0 then DrawWords(Canvas, ':', Rect(PartRect(I - 1).Right, R.Top, R.Left, R.Bottom - Round(6 * U)), 24, DP_COLOR_MUTED, DT_CENTER, False, True);
    DrawWords(Canvas, Translate(Names[I]), Rect(R.Left, R.Bottom + Round(2 * U), R.Right, R.Bottom + Round(24 * U)), 9, DP_COLOR_MUTED, DT_CENTER);
  end;
end;

procedure TTimeDial.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if CanFocus then SetFocus;
  for var I := 0 to 2 do
    if (X >= PartRect(I).Left) and (X < PartRect(I).Right) then Lit(I);
end;

function TTimeDial.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean;
begin
  Turn(Sign(WheelDelta));
  Result := True;
end;

procedure TTimeDial.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited;
  case Key of
    VK_LEFT: Lit(FPart - 1);
    VK_RIGHT: Lit(FPart + 1);
    VK_UP: Turn(1);
    VK_DOWN: Turn(-1);
    VK_DELETE: begin FParts[FPart] := 0; FTyped := 0; Changed; end;
  end;
end;

procedure TTimeDial.KeyPress(var Key: Char);
begin
  inherited;
  if Key = #8 then begin FParts[FPart] := FParts[FPart] div 10; FTyped := 0; Changed; Exit; end;
  if (Key = ':') or (Key = ' ') then begin Lit(FPart + 1); Exit; end;
  if not CharInSet(Key, ['0'..'9']) then Exit;
  var Typed := FTyped;
  var Digit := Ord(Key) - Ord('0');
  if Typed = 0 then FParts[FPart] := Digit else FParts[FPart] := FParts[FPart] * 10 + Digit;
  if FPart > 0 then FParts[FPart] := Min(59, FParts[FPart]);
  Changed;
  // Two digits, or one that takes no second: on to the next pair.
  if (Typed = 1) or ((FPart > 0) and (Digit > 5)) then
  begin
    if FPart < 2 then Lit(FPart + 1) else FTyped := 0;
  end
  else FTyped := 1;
end;

{ TFrmJumpTime }

constructor TFrmJumpTime.Create(AOwner: TComponent);
begin
  CreatePrompt(AOwner, Translate('Jump to Specific Time'), 420);
  FDial := TTimeDial.Create(Self);
  FDial.Parent := FSheet;
  FDial.OnChange := DialChange;
  FTrack := TPlayerSlider.Create(Self);
  FTrack.Parent := FSheet;
  FTrack.OnChange := TrackChange;
  FJump := Answer('Jump', True, mrNone);
  FJump.OnClick := JumpClick;
  AddTitle;
  Dress([]);
end;

function TFrmJumpTime.Arrange: Integer;
begin
  Place(FDial, 24, 14, FWide - 48, 112);
  Result := 14 + 112;
  FTrack.Visible := FLength > 0;
  if FTrack.Visible then
  begin
    Place(FTrack, 24, Result + 16, FWide - 48, 24);
    Inc(Result, 16 + 24 + 22);
  end;
  Inc(Result, 22);
  Answers(Result, [FJump]);
  Inc(Result, AnswerHeight + 20);
end;

procedure TFrmJumpTime.DrawSheet(Canvas: TCanvas);
begin
  inherited;
  if FLength <= 0 then Exit;
  var Line := Rect(S(28), S(164), FSheet.Width - S(28), S(184));
  DrawWords(Canvas, Clock(0), Line, 9, DP_COLOR_MUTED, DT_LEFT, False, True);
  DrawWords(Canvas, Clock(FLength), Line, 9, DP_COLOR_MUTED, DT_RIGHT, False, True);
end;

procedure TFrmJumpTime.DoShow;
begin
  var Now_: Int64 := 0;
  FLength := 0;
  if FrmMain.MediaPlayer <> nil then
  begin
    Now_ := Max(Int64(0), FrmMain.PlaybackPositionMS) div 1000;
    FLength := Max(Int64(0), FrmMain.PlaybackDurationMS) div 1000;
  end;
  FFollowing := True;
  try
    FDial.FLimit := FLength;
    FDial.Seconds := Now_;
    FDial.Lit(1);
    FTrack.Max := Max(1, FLength);
    FTrack.Position := Now_;
  finally FFollowing := False; end;
  inherited;
  ActiveControl := FDial;
end;

procedure TFrmJumpTime.DialChange(Sender: TObject);
begin
  if FFollowing then Exit;
  FFollowing := True;
  try FTrack.Position := FDial.Seconds; finally FFollowing := False; end;
end;

procedure TFrmJumpTime.TrackChange(Sender: TObject);
begin
  if FFollowing then Exit;
  FFollowing := True;
  try FDial.Seconds := FTrack.Position; finally FFollowing := False; end;
end;

procedure TFrmJumpTime.JumpClick(Sender: TObject);
begin
  if FrmMain.MediaPlayer <> nil then
  begin
    var Target := FDial.Seconds;
    if FLength > 0 then Target := Min(Target, FLength);
    FrmMain.SeekTo(Target * 1000);
  end;
  ModalResult := mrOk;
end;

end.
