unit UiTween;

interface

type
  // One continuous clock-based scalar transition. Reversal starts at the
  // interpolated *current* value, never at an old endpoint.
  TUiTween = record
  private
    FStartValue: Double;
    FCurrentValue: Double;
    FTargetValue: Double;
    FStartTick: UInt64;
    FDuration: UInt64;
    FActive: Boolean;
    FSmoothstep: Boolean;
    FSprings: Boolean;
    FSpeed: Double; // per ms
    FLow, FHigh: Double;
  public
    procedure Reset(const AValue: Double);
    procedure MoveTo(const ATarget: Double; const ANow: UInt64;
      const ADurationMs: UInt64 = 280; const ASmoothstep: Boolean = False);
    // Another target in the middle of a movement: it slows down, turns and goes
    // there from where it is, with the speed it has.
    procedure TurnTo(const ATarget: Double; const ANow: UInt64);
    function Advance(const ANow: UInt64): Boolean;
    property Value: Double read FCurrentValue;
    property Active: Boolean read FActive;
  end;

const
  TurnPull = 0.014; // per ms: how firmly a turned movement is drawn to its target

// A movement that lands without swinging: where it is and how fast, T ms after
// it was at Offset from its target with the given speed.
procedure DrawnTo(Offset, Speed, Pull, T: Double; out NewOffset, NewSpeed: Double);

implementation

uses System.Math;

procedure DrawnTo(Offset, Speed, Pull, T: Double; out NewOffset, NewSpeed: Double);
begin
  var Push := Speed + Pull * Offset;
  var Fade := Exp(-Pull * T);
  NewOffset := (Offset + Push * T) * Fade;
  NewSpeed := (Push - Pull * (Offset + Push * T)) * Fade;
end;

procedure TUiTween.TurnTo(const ATarget: Double; const ANow: UInt64);
begin
  Advance(ANow);
  if not FActive then begin MoveTo(ATarget, ANow); Exit; end;
  FLow := Min(FCurrentValue, Min(FTargetValue, ATarget));
  FHigh := Max(FCurrentValue, Max(FTargetValue, ATarget));
  FStartValue := FCurrentValue;
  FTargetValue := ATarget;
  FStartTick := ANow;
  FSprings := True;
end;

procedure TUiTween.Reset(const AValue: Double);
begin
  FStartValue := AValue;
  FCurrentValue := AValue;
  FTargetValue := AValue;
  FStartTick := 0;
  FDuration := 0;
  FSprings := False;
  FSpeed := 0;
  FActive := False;
end;

function TUiTween.Advance(const ANow: UInt64): Boolean;
var
  T, LeftPart, Ease: Double;
begin
  Result := FActive;
  if not FActive then Exit;
  if ANow <= FStartTick then Exit;
  if FSprings then
  begin
    // In steps of its own, so FSpeed is always the speed at this moment.
    DrawnTo(FStartValue - FTargetValue, FSpeed, TurnPull, ANow - FStartTick, T, FSpeed);
    FCurrentValue := EnsureRange(FTargetValue + T, FLow, FHigh);
    FStartValue := FCurrentValue;
    FStartTick := ANow;
    if (Abs(T) < 0.3) and (Abs(FSpeed) < 0.01) then
    begin
      FCurrentValue := FTargetValue;
      FActive := False;
      FSprings := False;
      FSpeed := 0;
    end;
    Exit;
  end;
  if ANow - FStartTick >= FDuration then
  begin
    FCurrentValue := FTargetValue;
    FActive := False;
    FSpeed := 0;
    Exit(True);
  end;
  T := (ANow - FStartTick) / Max(1.0, Double(FDuration));
  LeftPart := 1.0 - T;
  if FSmoothstep then Ease := T*T*(3.0-2.0*T)
  else Ease := 1.0 - LeftPart * LeftPart * LeftPart;
  FCurrentValue := FStartValue + (FTargetValue - FStartValue) * Ease;
  if FSmoothstep then Ease := 6.0 * T * LeftPart else Ease := 3.0 * LeftPart * LeftPart;
  FSpeed := (FTargetValue - FStartValue) * Ease / Max(1.0, Double(FDuration));
end;

procedure TUiTween.MoveTo(const ATarget: Double; const ANow,
  ADurationMs: UInt64; const ASmoothstep: Boolean);
begin
  Advance(ANow);
  FSmoothstep := ASmoothstep;
  FSprings := False;
  FSpeed := 0;
  FStartValue := FCurrentValue;
  FTargetValue := ATarget;
  FStartTick := ANow;
  if ADurationMs < 1 then FDuration := 1
  else FDuration := ADurationMs;
  FActive := Abs(FCurrentValue - FTargetValue) > 0.05;
  if not FActive then FCurrentValue := ATarget;
end;

end.
