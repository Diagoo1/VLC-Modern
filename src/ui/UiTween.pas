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
  public
    procedure Reset(const AValue: Double);
    procedure MoveTo(const ATarget: Double; const ANow: UInt64;
      const ADurationMs: UInt64 = 280; const ASmoothstep: Boolean = False);
    function Advance(const ANow: UInt64): Boolean;
    property Value: Double read FCurrentValue;
    property Active: Boolean read FActive;
  end;

implementation

uses System.Math;

procedure TUiTween.Reset(const AValue: Double);
begin
  FStartValue := AValue;
  FCurrentValue := AValue;
  FTargetValue := AValue;
  FStartTick := 0;
  FDuration := 0;
  FActive := False;
end;

function TUiTween.Advance(const ANow: UInt64): Boolean;
var
  T, LeftPart, Ease: Double;
begin
  Result := FActive;
  if not FActive then Exit;
  if ANow <= FStartTick then Exit;
  if ANow - FStartTick >= FDuration then
  begin
    FCurrentValue := FTargetValue;
    FActive := False;
    Exit(True);
  end;
  T := (ANow - FStartTick) / Max(1.0, Double(FDuration));
  LeftPart := 1.0 - T;
  if FSmoothstep then Ease := T*T*(3.0-2.0*T)
  else Ease := 1.0 - LeftPart * LeftPart * LeftPart;
  FCurrentValue := FStartValue + (FTargetValue - FStartValue) * Ease;
end;

procedure TUiTween.MoveTo(const ATarget: Double; const ANow,
  ADurationMs: UInt64; const ASmoothstep: Boolean);
begin
  Advance(ANow);
  FSmoothstep := ASmoothstep;
  FStartValue := FCurrentValue;
  FTargetValue := ATarget;
  FStartTick := ANow;
  if ADurationMs < 1 then FDuration := 1
  else FDuration := ADurationMs;
  FActive := Abs(FCurrentValue - FTargetValue) > 0.05;
  if not FActive then FCurrentValue := ATarget;
end;

end.
