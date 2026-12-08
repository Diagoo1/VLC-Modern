unit PlayerMotion;

interface

uses System.Classes, Vcl.ExtCtrls;

type
  TPlayerMotion = class(TComponent)
  private
    FEnabled: Boolean;
    FOnFrame: TNotifyEvent;
    procedure SetEnabled(Value: Boolean);
  public
    destructor Destroy; override;
    property Enabled: Boolean read FEnabled write SetEnabled;
    property OnFrame: TNotifyEvent read FOnFrame write FOnFrame;
  end;

function MotionProgress(Started: Int64; DurationMs: Cardinal): Double;
function SmoothMotion(Progress: Double): Double;

implementation

uses System.Diagnostics, System.Generics.Collections, System.Math;

type
  TFrameTimer = class(TTimer)
  public
    procedure Tick(Sender: TObject);
  end;

var
  FrameTimer: TFrameTimer;
  ActiveMotions: TList<TPlayerMotion>;

function MotionProgress(Started: Int64; DurationMs: Cardinal): Double;
begin
  Result := EnsureRange((TStopwatch.GetTimeStamp - Started) * 1000.0 /
    (TStopwatch.Frequency * DurationMs), 0.0, 1.0);
end;

function SmoothMotion(Progress: Double): Double;
begin
  Result := Sqr(Progress) * (3 - 2 * Progress);
end;

procedure TFrameTimer.Tick(Sender: TObject);
begin
  for var Motion in ActiveMotions.ToArray do
    if ActiveMotions.Contains(Motion) and Assigned(Motion.FOnFrame) then
      Motion.FOnFrame(Motion);
end;

procedure TPlayerMotion.SetEnabled(Value: Boolean);
begin
  if FEnabled = Value then Exit;
  FEnabled := Value;
  if Value then
  begin
    if FrameTimer = nil then
    begin
      ActiveMotions := TList<TPlayerMotion>.Create;
      FrameTimer := TFrameTimer.Create(nil);
      FrameTimer.Enabled := False;
      FrameTimer.Interval := 16;
      FrameTimer.OnTimer := FrameTimer.Tick;
    end;
    ActiveMotions.Add(Self);
  end
  else
    ActiveMotions.Remove(Self);
  FrameTimer.Enabled := ActiveMotions.Count > 0;
end;

destructor TPlayerMotion.Destroy;
begin
  Enabled := False;
  inherited;
end;

initialization
  FrameTimer := nil;

finalization
  FrameTimer.Free;
  ActiveMotions.Free;
end.

