unit MediaToolClip;

interface

uses System.SysUtils;

type
  TPreciseMediaClipSnapshot = record
    Finished, Saved, Cancelled: Boolean;
    Progress: Integer; // 0..99 while working; 100 only after verified commit.
    PositionMS, DurationMS, Bytes: Int64;
    Destination, ErrorCode: string;
  end;
  IPreciseMediaClip = interface
    ['{6A2D3B1A-F695-4E15-A7A3-BEC1715F25AA}']
    procedure Cancel;
    function Snapshot: TPreciseMediaClipSnapshot;
  end;

// Local finite SDR input, explicit selected interval, MP4 H.264/AAC output.
// File/runtime/probe work is worker-only. The job owns the shared decoder lease.
// Finished means all child processes, staging and that lease have been released.
function StartPreciseMediaClip(const Source, Destination: string;
  StartMS, EndMS: Int64; out ErrorText: string): IPreciseMediaClip;

implementation

uses Winapi.Windows, System.Classes, System.Math, System.StrUtils, System.SyncObjs,
  MediaToolRuntime, MediaToolProcess, MediaToolProbe, MediaToolOutput,
  OwnedWorkerLifetime, MediaWorkCoordinator, MediaIdentity;

const
  MinimumClipMS = 250;
  MaximumClipMS = 2*60*60*1000;
  MaximumSeekMS: Int64 = Int64(365)*86400000;
  MaximumClipBytes: Int64 = Int64(16)*1024*1024*1024;
  ClipTimeoutMS = 6*60*60*1000;

type
  TClipPlan = record
    Video, Audio: TMediaToolStream;
    HasAudio, KnownAudioDuration, KnownVideoDuration: Boolean;
    Width, Height: Integer;
    VideoStartMS, VideoDurationMS, AudioStartMS, AudioDurationMS: Int64;
    ToleranceMS: Int64;
  end;
  TPreciseMediaClip = class(TInterfacedObject, IPreciseMediaClip)
  private
    FGuard: TObject;
    // 0 working; 1 cancelled; 2 publishing; 3 saved. Cancellation is nonblocking
    // and cannot turn a successful atomic publish into a cancelled/saved result.
    FCommitState, FYielded: Integer;
    FSource, FDestination: string;
    FStartMS, FEndMS: Int64;
    FLease: IMediaWorkLease;
    FValue: TPreciseMediaClipSnapshot;
    function CancelRequested: Boolean;
    function ShouldStop: Boolean;
    procedure Fail(const MessageText: string);
    procedure ToolFailed(const Stage, Code: string);
    procedure Execute;
  public
    constructor Create(const Source, Destination: string; StartMS, EndMS: Int64;
      const Lease: IMediaWorkLease);
    destructor Destroy; override;
    procedure Start;
    procedure Cancel;
    function Snapshot: TPreciseMediaClipSnapshot;
  end;

function ClipLocalPath(const Path: string): Boolean;
begin
  Result:=False;
  if (Length(Path)<3) or (Length(Path)>16000) or Path.Contains(#0) or
    Path.Contains(#13) or Path.Contains(#10) or Path.Contains('://') then Exit;
  if not CharInSet(Path[1],['A'..'Z','a'..'z']) or (Path[2]<>':') or
    not CharInSet(Path[3],['\','/']) or (Pos(':',Copy(Path,3,MaxInt))<>0) then Exit;
  Result:=not MediaPathNeedsBackgroundIO(Path);
end;

function SupportedAACRate(Value: Integer): Boolean;
begin
  case Value of
    7350,8000,11025,12000,16000,22050,24000,32000,44100,48000,64000,88200,96000:
      Result:=True;
  else Result:=False;end;
end;

function PlanClip(const Info: TMediaToolProbeInfo; StartMS, EndMS: Int64;
  out Plan: TClipPlan; out ErrorText: string): Boolean;
var VideoStart, VideoEnd, AudioStart, AudioEnd: Int64; FPS: Double;
begin
  Result:=False;Plan:=Default(TClipPlan);ErrorText:='';
  if (Info.DurationMS<=0) or (StartMS>=Info.DurationMS) or (EndMS>Info.DurationMS) or
    not Info.FirstPlayableVideo(Plan.Video) or (Plan.Video.Index<0) then
  begin ErrorText:='Choose a finite video and a clip interval inside its duration.';Exit;end;
  if Plan.Video.IsHDR or ((Plan.Video.BitsPerRawSample<>0) and
    (Plan.Video.BitsPerRawSample<>8)) or not MatchText(Plan.Video.PixelFormat,
    ['yuv420p','yuvj420p','nv12','nv21','yuv422p','yuvj422p','yuv444p',
     'yuvj444p','yuyv422','uyvy422','rgb24','bgr24','rgba','bgra','argb','abgr','gray']) then
  begin
    ErrorText:='Precise MP4 clips require known 8-bit SDR video. Use Convert > HDR to SDR for HDR sources.';
    Exit;
  end;
  if (Plan.Video.Width<2) or (Plan.Video.Height<2) or
    (Plan.Video.Width>4096) or (Plan.Video.Height>4096) or
    (Int64(Plan.Video.Width)*Plan.Video.Height>Int64(4096)*2160) or
    Odd(Plan.Video.Width) or Odd(Plan.Video.Height) or (Plan.Video.Rotation mod 90<>0) then
  begin ErrorText:='The precise-clip path requires even dimensions within its 4K resource limit and a right-angle rotation.';Exit;end;
  Plan.Width:=Plan.Video.Width;Plan.Height:=Plan.Video.Height;
  if Abs(Plan.Video.Rotation) mod 180=90 then
  begin Plan.Width:=Plan.Video.Height;Plan.Height:=Plan.Video.Width;end;
  FPS:=MediaToolRational(Plan.Video.AverageFrameRate);
  if (FPS<=0) or IsNan(FPS) or IsInfinite(FPS) then FPS:=MediaToolRational(Plan.Video.FrameRate);
  Plan.ToleranceMS:=100;
  if (FPS>0) and not IsNan(FPS) and not IsInfinite(FPS) then
    Plan.ToleranceMS:=EnsureRange(Round(2000/Max(FPS,1.0)),Int64(80),Int64(250));
  VideoStart:=Plan.Video.StartMS-Info.StartMS;
  VideoEnd:=EndMS;Plan.KnownVideoDuration:=Plan.Video.DurationMS>0;
  if Plan.KnownVideoDuration then VideoEnd:=VideoStart+Plan.Video.DurationMS;
  if (VideoStart>=EndMS) or (VideoEnd<=StartMS) then
  begin ErrorText:='The selected interval contains no playable video.';Exit;end;
  Plan.VideoStartMS:=Max(Int64(0),VideoStart-StartMS);
  Plan.VideoDurationMS:=Min(EndMS,VideoEnd)-Max(StartMS,VideoStart);
  Plan.HasAudio:=Info.FirstAudio(Plan.Audio);
  if Plan.HasAudio then
  begin
    if (Plan.Audio.Index<0) or (Plan.Audio.Channels<1) or (Plan.Audio.Channels>8) or
      not SupportedAACRate(Plan.Audio.SampleRate) then
    begin ErrorText:='The selected audio stream is outside the bounded AAC export profile.';Exit;end;
    AudioStart:=Plan.Audio.StartMS-Info.StartMS;
    AudioEnd:=EndMS;Plan.KnownAudioDuration:=Plan.Audio.DurationMS>0;
    if Plan.KnownAudioDuration then AudioEnd:=AudioStart+Plan.Audio.DurationMS;
    Plan.HasAudio:=(AudioStart<EndMS) and (AudioEnd>StartMS);
    if Plan.HasAudio then
    begin
      Plan.AudioStartMS:=Max(Int64(0),AudioStart-StartMS);
      Plan.AudioDurationMS:=Min(EndMS,AudioEnd)-Max(StartMS,AudioStart);
    end;
  end;
  Result:=True;
end;

function ClipArguments(const Source, Temporary: string; StartMS, DurationMS: Int64;
  const Plan: TClipPlan): TArray<string>;
begin
  // Input -ss uses the demuxer's start-time origin, just as the player's relative
  // timeline does. Re-encoding keeps accurate seek enabled. Never reset the two
  // streams independently: that would destroy a real source audio offset.
  Result:=TArray<string>.Create('-nostdin','-hide_banner','-loglevel','error','-xerror',
    '-protocol_whitelist','file,pipe','-threads','2','-filter_threads','1',
    '-ss',FormatFloat('0.000',StartMS/1000.0,TFormatSettings.Invariant),'-i',Source,
    '-t',FormatFloat('0.000',DurationMS/1000.0,TFormatSettings.Invariant),
    '-map','0:'+IntToStr(Plan.Video.Index));
  if Plan.HasAudio then Result:=Result+['-map','0:'+IntToStr(Plan.Audio.Index)]
  else Result:=Result+['-an'];
  Result:=Result+['-sn','-dn','-vf','format=yuv420p','-c:v','libx264','-preset','veryfast',
    '-crf','20','-threads:v','2','-fps_mode','vfr'];
  if Plan.HasAudio then Result:=Result+['-c:a','aac','-b:a','192k',
    '-ar',IntToStr(Plan.Audio.SampleRate),'-ac',IntToStr(Plan.Audio.Channels)];
  Result:=Result+['-max_muxing_queue_size','1024','-map_metadata','-1','-map_chapters','-1',
    '-avoid_negative_ts','disabled','-movflags','+faststart','-fs',IntToStr(MaximumClipBytes),
    '-f','mp4','-progress','pipe:2','-y',Temporary];
end;

function ClipOutputMatches(const Info: TMediaToolProbeInfo; const Plan: TClipPlan;
  DurationMS: Int64): Boolean;
var Video, Audio: TMediaToolStream; VideoCount, AudioCount: Integer; AudioTolerance: Int64;
begin
  Result:=False;VideoCount:=0;AudioCount:=0;
  for var Item in Info.Streams do
    if SameText(Item.CodecType,'video') then Inc(VideoCount)
    else if SameText(Item.CodecType,'audio') then Inc(AudioCount)
    else Exit;
  if (VideoCount<>1) or (AudioCount<>Ord(Plan.HasAudio)) or
    not Info.FormatName.Contains('mp4') or not Info.FirstPlayableVideo(Video) or
    not SameText(Video.CodecName,'h264') or not SameText(Video.PixelFormat,'yuv420p') or
    Video.IsHDR or (Video.Width<>Plan.Width) or (Video.Height<>Plan.Height) or
    (Video.Rotation mod 360<>0) or (Video.DurationMS<=0) or (Info.DurationMS<=0) or
    (Abs(Info.DurationMS-DurationMS)>Plan.ToleranceMS) or
    (Abs(Video.StartMS-Plan.VideoStartMS)>Plan.ToleranceMS) or
    (Video.StartMS+Video.DurationMS>DurationMS+Plan.ToleranceMS) then Exit;
  if Plan.KnownVideoDuration and
    (Abs(Video.DurationMS-Plan.VideoDurationMS)>Plan.ToleranceMS) then Exit;
  if Plan.HasAudio then
  begin
    AudioTolerance:=Max(Max(Int64(100),Plan.ToleranceMS),
      (Int64(2048)*1000+Plan.Audio.SampleRate-1) div Plan.Audio.SampleRate);
    if not Info.FirstAudio(Audio) or not SameText(Audio.CodecName,'aac') or
      (Audio.Channels<>Plan.Audio.Channels) or (Audio.SampleRate<>Plan.Audio.SampleRate) or
      (Audio.DurationMS<=0) or (Abs(Audio.StartMS-Plan.AudioStartMS)>AudioTolerance) or
      (Audio.StartMS+Audio.DurationMS>DurationMS+AudioTolerance) then Exit;
    if Plan.KnownAudioDuration and
      (Abs(Audio.DurationMS-Plan.AudioDurationMS)>AudioTolerance) then Exit;
  end;
  Result:=True;
end;

constructor TPreciseMediaClip.Create(const Source, Destination: string;
  StartMS, EndMS: Int64; const Lease: IMediaWorkLease);
begin
  inherited Create;FGuard:=TObject.Create;
  FSource:=Source;FDestination:=Destination;FStartMS:=StartMS;FEndMS:=EndMS;FLease:=Lease;
  FValue.Destination:=Destination;FValue.DurationMS:=EndMS-StartMS;
end;

destructor TPreciseMediaClip.Destroy;
begin FLease:=nil;FGuard.Free;inherited;end;

procedure TPreciseMediaClip.Start;
var Keep: IPreciseMediaClip;
begin
  Keep:=Self;
  StartOwnedWorker(procedure begin Execute;end,procedure begin Keep.Cancel;end);
end;

procedure TPreciseMediaClip.Cancel;
begin TInterlocked.CompareExchange(FCommitState,1,0);end;

function TPreciseMediaClip.CancelRequested: Boolean;
begin Result:=TInterlocked.CompareExchange(FCommitState,0,0)=1;end;

function TPreciseMediaClip.ShouldStop: Boolean;
begin
  Result:=CancelRequested;if Result then Exit;
  if MediaWorkShouldYield(mwExport) then TInterlocked.Exchange(FYielded,1);
  Result:=TInterlocked.CompareExchange(FYielded,0,0)<>0;
end;

function TPreciseMediaClip.Snapshot: TPreciseMediaClipSnapshot;
begin TMonitor.Enter(FGuard);try Result:=FValue;finally TMonitor.Exit(FGuard);end;end;

procedure TPreciseMediaClip.Fail(const MessageText: string);
begin
  TMonitor.Enter(FGuard);
  try if FValue.ErrorCode='' then FValue.ErrorCode:=MessageText;
  finally TMonitor.Exit(FGuard);end;
end;

procedure TPreciseMediaClip.ToolFailed(const Stage, Code: string);
begin
  if CancelRequested then Exit;
  if TInterlocked.CompareExchange(FYielded,0,0)<>0 then
    Fail('Clip export stopped because playback needs the shared decoder resources. Retry after playback settles.')
  else Fail('Precise clip '+Stage+' failed ('+Code+'). The destination was not published.');
end;

procedure TPreciseMediaClip.Execute;
var Runtime: TMediaToolRuntime; InputInfo, OutputInfo: TMediaToolProbeInfo;
    Plan: TClipPlan; ErrorText, SourceKey, CurrentKey: string;
    Size, Modified, FinalBytes: Int64; Output: TAtomicMediaOutput;
    Options: TMediaToolRunOptions; Run: TMediaToolRunResult; Stop: TFunc<Boolean>;
begin
  Output:=nil;Stop:=function:Boolean begin Result:=ShouldStop;end;
  try
    try
      if ShouldStop then begin ToolFailed('preparation','cancelled');Exit;end;
      if not ResolveMediaToolRuntime(Runtime,ErrorText) then
      begin Fail('Import a verified FFmpeg/ffprobe package through Optional component versions before exporting a precise clip.');Exit;end;
      if not ReadMediaFileIdentity(FSource,SourceKey,Size,Modified) or (Size<=0) then
      begin Fail('The clip source is unavailable, empty, or a reparse point.');Exit;end;
      if not ProbeMediaTool(Runtime,FSource,Stop,InputInfo,ErrorText) then
      begin ToolFailed('source probe',ErrorText);Exit;end;
      if not PlanClip(InputInfo,FStartMS,FEndMS,Plan,ErrorText) then begin Fail(ErrorText);Exit;end;
      if ShouldStop then begin ToolFailed('preparation','cancelled');Exit;end;
      Output:=TAtomicMediaOutput.Create(FDestination,MaximumClipBytes);
      Options:=DefaultMediaToolRunOptions(ClipTimeoutMS);Options.ParseProgress:=True;
      Options.MemoryLimitMB:=1536;Options.ProcessLimit:=1;Options.MaximumOutputBytes:=4096;
      if not RunMediaToolProcess(Runtime.FFmpegPath,
        ClipArguments(FSource,Output.TemporaryPath,FStartMS,FEndMS-FStartMS,Plan),'',Options,Stop,
        procedure(const Progress:TMediaToolProgress)
        begin
          try Output.CheckQuota;
          except
            Fail('The clip output exceeded its disk quota or its staging file became unavailable.');
            raise;
          end;
          TMonitor.Enter(FGuard);
          try
            FValue.PositionMS:=EnsureRange(Progress.OutTimeMS,Int64(0),FValue.DurationMS);
            FValue.Progress:=Integer(FValue.PositionMS*95 div FValue.DurationMS);
            FValue.Bytes:=Max(Int64(0),Progress.TotalBytes);
          finally TMonitor.Exit(FGuard);end;
        end,Run) then begin ToolFailed('encoding',Run.ErrorCode);Exit;end;
      // RunMediaToolProcess has joined the entire child job before returning.
      Output.CheckQuota;
      if not ProbeMediaTool(Runtime,Output.TemporaryPath,Stop,OutputInfo,ErrorText) then
      begin ToolFailed('output probe',ErrorText);Exit;end;
      if not ClipOutputMatches(OutputInfo,Plan,FEndMS-FStartMS) then
      begin Fail('The clip failed its duration, video, audio or timestamp checks. The destination was not published.');Exit;end;
      if not ReadMediaFileIdentity(FSource,CurrentKey,Size,Modified) or (CurrentKey<>SourceKey) then
      begin Fail('The source changed during clip export. The destination was not published.');Exit;end;
      if ShouldStop then begin ToolFailed('verification','cancelled');Exit;end;
      FinalBytes:=Output.Bytes;
      // Cancellation wins until this atomic state transition. Publishing owns
      // the operation after it; Cancel never blocks the UI on FlushFileBuffers.
      if TInterlocked.CompareExchange(FCommitState,2,0)<>0 then Exit;
      Output.Commit;TInterlocked.Exchange(FCommitState,3);
      TMonitor.Enter(FGuard);
      try
        FValue.Saved:=True;FValue.Progress:=100;FValue.PositionMS:=FValue.DurationMS;
        FValue.Bytes:=FinalBytes;
      finally TMonitor.Exit(FGuard);end;
    except
      if not CancelRequested then
        Fail('Precise clip export could not complete. Check the selected runtime, free disk space and destination filename.');
    end;
  finally
    Output.Free;FLease:=nil;
    TMonitor.Enter(FGuard);
    try
      FValue.Cancelled:=CancelRequested;
      if FValue.Cancelled then FValue.ErrorCode:='';
      FValue.Finished:=True;
    finally TMonitor.Exit(FGuard);end;
  end;
end;

function StartPreciseMediaClip(const Source, Destination: string;
  StartMS, EndMS: Int64; out ErrorText: string): IPreciseMediaClip;
var LocalSource, LocalDestination: string; Lease: IMediaWorkLease;
    Job: TPreciseMediaClip;
begin
  Result:=nil;ErrorText:='';Lease:=nil;
  if (StartMS<0) or (EndMS<0) or (StartMS>MaximumSeekMS) or (EndMS>MaximumSeekMS) then
  begin ErrorText:='Choose a clip from 250 milliseconds to 2 hours within the source.';Exit;end;
  if (EndMS<=StartMS) or (EndMS-StartMS<MinimumClipMS) or (EndMS-StartMS>MaximumClipMS) then
  begin ErrorText:='Choose a clip from 250 milliseconds to 2 hours within the source.';Exit;end;
  if not ClipLocalPath(Source) or not ClipLocalPath(Destination) or
    not IsLocalMediaExtension(ExtractFileExt(Source)) or
    not SameText(ExtractFileExt(Destination),'.mp4') then
  begin ErrorText:='Precise clips require a local source file and a new local MP4 destination.';Exit;end;
  try LocalSource:=ExpandFileName(Source);LocalDestination:=ExpandFileName(Destination);
  except ErrorText:='The precise-clip path is invalid.';Exit;end;
  if SameText(LocalSource,LocalDestination) then
  begin ErrorText:='The clip destination must be different from its source.';Exit;end;
  if not TryAcquireMediaWork(mwExport,Lease) then
  begin ErrorText:='Clip export is deferred while playback or another decoder job uses the resource budget.';Exit;end;
  Job:=TPreciseMediaClip.Create(LocalSource,LocalDestination,StartMS,EndMS,Lease);Result:=Job;
  try Job.Start;
  except Result:=nil;ErrorText:='The bounded clip worker could not start.';end;
end;

end.
