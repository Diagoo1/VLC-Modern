unit PlaybackPerformance;

interface

type
  TPlaybackPerformanceAction = (paNone, paSuspendOptional, paLowerSource);
  TPlaybackPerformanceSample = record
    AtTick: UInt64;
    MediaTimeMS: Int64;
    DecodedVideo, DisplayedPictures, LostPictures: Int64;
    Playing, HasVideo, Buffering, Seeking, StatsValid: Boolean;
    // Nominal video frame rate; 0 = unknown (lost-counter-only measurement).
    FrameRate: Double;
  end;
  TPlaybackPerformanceState = record
  private
    FAnchor: TPlaybackPerformanceSample;
    FHaveAnchor, FOptionalSuspended, FUnderPressure: Boolean;
    FWarmUntil, FLastActionTick: UInt64;
    FPoorWindows, FHealthyWindows, FLowerAttempts: Integer;
    FLastDropRatio: Double;
    FPeakRate: Double; // best display rate measured in a clean window this session
    procedure Anchor(const Sample: TPlaybackPerformanceSample);
  public
    procedure Reset(NowTick: UInt64);
    // Seek, pause/resume, source-rendition restart: reset measurement, preserve
    // the same session's rate limit and automatic downgrade quota.
    procedure Discontinuity(NowTick: UInt64);
    function Observe(const Sample: TPlaybackPerformanceSample;
      AllowLowerSource: Boolean): TPlaybackPerformanceAction;
    property UnderPressure: Boolean read FUnderPressure;
    property LastDropRatio: Double read FLastDropRatio;
    property LowerAttempts: Integer read FLowerAttempts;
    property OptionalSuspended: Boolean read FOptionalSuspended;
  end;

implementation

uses System.Math;

procedure TPlaybackPerformanceState.Reset(NowTick: UInt64);
begin
  FAnchor := Default(TPlaybackPerformanceSample);
  FHaveAnchor := False; FOptionalSuspended := False; FUnderPressure := False;
  FWarmUntil := NowTick + 8000; FLastActionTick := 0;
  FPoorWindows := 0; FHealthyWindows := 0; FLowerAttempts := 0; FLastDropRatio := 0;
  FPeakRate := 0;
end;

procedure TPlaybackPerformanceState.Discontinuity(NowTick: UInt64);
begin
  FHaveAnchor := False; FPoorWindows := 0; FHealthyWindows := 0; FUnderPressure := False;
  FWarmUntil := NowTick + 3000;
end;

procedure TPlaybackPerformanceState.Anchor(const Sample: TPlaybackPerformanceSample);
begin FAnchor := Sample; FHaveAnchor := True; end;

function TPlaybackPerformanceState.Observe(const Sample: TPlaybackPerformanceSample;
  AllowLowerSource: Boolean): TPlaybackPerformanceAction;
var Decoded, Displayed, Lost, Frames, PositionDelta: Int64; Elapsed: UInt64;
begin
  Result := paNone;
  if not Sample.Playing or not Sample.HasVideo or Sample.Buffering or Sample.Seeking or
     not Sample.StatsValid or (Sample.DecodedVideo < 0) or
     (Sample.DisplayedPictures < 0) or (Sample.LostPictures < 0) then
  begin
    Discontinuity(Sample.AtTick);
    Exit;
  end;
  if (Sample.AtTick < FWarmUntil) or not FHaveAnchor then
  begin Anchor(Sample); Exit; end;
  if Sample.AtTick <= FAnchor.AtTick then Exit;
  Elapsed := Sample.AtTick - FAnchor.AtTick;
  if Elapsed < 5000 then Exit;
  // A suspended UI or reset/wrapped LibVLC counters cannot be a valid frame
  // window. No decision uses lifetime totals or derives GPU support from CPU.
  if (Elapsed > 15000) or (Sample.DecodedVideo < FAnchor.DecodedVideo) or
    (Sample.DisplayedPictures < FAnchor.DisplayedPictures) or
    (Sample.LostPictures < FAnchor.LostPictures) then
  begin Discontinuity(Sample.AtTick); Anchor(Sample); Exit; end;
  Decoded := Sample.DecodedVideo - FAnchor.DecodedVideo;
  Displayed := Sample.DisplayedPictures - FAnchor.DisplayedPictures;
  Lost := Sample.LostPictures - FAnchor.LostPictures;
  PositionDelta := Sample.MediaTimeMS - FAnchor.MediaTimeMS;
  Anchor(Sample);
  if (PositionDelta < 0) or (PositionDelta > Int64(Elapsed) * 4 + 2000) then
  begin Discontinuity(Sample.AtTick); Exit; end;
  Frames := Max(Decoded, Displayed + Lost);
  // LibVLC 3 does not count pictures the decoder discards before display as
  // lost, and its decoded counter is not one per picture. With a known frame
  // rate, the frames the elapsed media time required are the reference: a
  // starved 60 fps tile showing 13 pictures/s with ~1 lost/s is a 78% loss.
  // The reference is capped by the best display rate this session really
  // achieved, so a source whose nominal rate overstates its pictures (field
  // rate of interlaced IPTV, variable rate) is never reported as dropping.
  if (Sample.FrameRate >= 5) and (Sample.FrameRate <= 240) and (PositionDelta >= 1000) then
  begin
    var Shown := Displayed * 1000 / PositionDelta;
    if (Lost * 50 <= Max(Int64(1), Displayed)) and (Shown > FPeakRate) then
      FPeakRate := Min(Sample.FrameRate, Shown);
    if FPeakRate >= 5 then
    begin
      // A lower-rate rendition of the same session caps the earlier peak.
      var Expected := Round(PositionDelta * Min(FPeakRate, Sample.FrameRate) / 1000);
      if Expected >= 60 then
      begin
        Lost := Lost + Max(Int64(0), Expected - Displayed - Lost);
        Frames := Max(Expected, Displayed + Lost);
      end;
    end;
  end;
  if (Frames < 60) or (Frames > 100000) then
  begin FPoorWindows := 0; FHealthyWindows := 0; FUnderPressure := False; Exit; end;
  FLastDropRatio := Lost / Frames;
  if (FLastDropRatio >= 0.08) and (Lost >= 8) then
  begin
    FHealthyWindows := 0;
    FPoorWindows := Min(2, FPoorWindows + 1);
    if FPoorWindows >= 2 then FUnderPressure := True;
  end
  else if FLastDropRatio <= 0.02 then
  begin
    FPoorWindows := 0;
    FHealthyWindows := Min(2, FHealthyWindows + 1);
    if FHealthyWindows >= 2 then FUnderPressure := False;
  end
  else
  begin
    FHealthyWindows := 0;
    if FPoorWindows > 0 then Dec(FPoorWindows);
  end;
  if FPoorWindows < 2 then Exit;
  if FOptionalSuspended and ((Sample.AtTick < FLastActionTick) or
     (Sample.AtTick - FLastActionTick < 30000)) then Exit;
  if not FOptionalSuspended then
  begin
    FOptionalSuspended := True;
    Result := paSuspendOptional;
  end
  else if AllowLowerSource and (FLowerAttempts < 2) then
  begin
    Inc(FLowerAttempts);
    Result := paLowerSource;
  end;
  if Result <> paNone then
  begin
    FLastActionTick := Sample.AtTick;
    Discontinuity(Sample.AtTick);
    // Suspending optional work does not erase the pressure just measured. Two
    // healthy fresh windows are needed before admitting optional work again.
    if Result = paSuspendOptional then FUnderPressure := True;
  end;
end;

end.
