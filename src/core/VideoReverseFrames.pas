unit VideoReverseFrames;

interface

uses System.SysUtils;

type
  TReverseFrameStatus = record
    Finished, Cancelled, Ready: Boolean;
    TimestampUS, PTS: Int64; // TimestampUS is relative to container start.
    Width, Height: Cardinal;
    ErrorCode: string;
  end;
  IReverseFrameJob = interface
    ['{D55BCC9A-A23C-42DD-BA69-FA6EC8551634}']
    procedure Cancel;
    function Snapshot: TReverseFrameStatus;
    function TakeFrame(out Pixels: TBytes; out Status: TReverseFrameStatus): Boolean;
  end;

// Exact previous display-frame stepping, including VFR/B frames. Index and
// decode are bounded worker jobs. This does not promise realtime 4K reverse.
function StartReverseFrame(const Source: string; BeforeUS: Int64;
  MaximumWidth, MaximumHeight: Cardinal; out Job: IReverseFrameJob;
  out ErrorText: string): Boolean;
function StartAdjacentFrame(const Source: string; AtUS: Int64; Forward: Boolean;
  MaximumWidth, MaximumHeight: Cardinal; out Job: IReverseFrameJob;
  out ErrorText: string; const AnchorImage: string = ''): Boolean;

implementation

uses Winapi.Windows, System.Classes, System.SyncObjs, System.Math,
  MediaToolRuntime, MediaToolProbe, MediaToolProcess, MediaWorkCoordinator,
  OwnedWorkerLifetime, MediaIdentity, VideoHDRExport;

type
  // Owner decision (G090): consecutive steps on one file reuse the probe and
  // the ffprobe frame index instead of re-indexing a 45 s window per press.
  // One entry, memory only, keyed by path + size + last write time.
  TReverseIndexCache=record
    Source:string;Size,WriteTime:Int64;
    Info:TMediaToolProbeInfo;Video:TMediaToolStream;
    Frames:TArray<TMediaToolFrame>;FirstUS,EndUS:Int64;
  end;
var
  IndexCacheLock:TCriticalSection;
  IndexCache:TReverseIndexCache;

function FileIdentity(const Path:string;out Size,WriteTime:Int64):Boolean;
var Data:TWin32FileAttributeData;
begin
  Result:=GetFileAttributesEx(PChar(Path),GetFileExInfoStandard,@Data);
  if not Result then Exit;
  Size:=Int64(Data.nFileSizeHigh) shl 32 or Data.nFileSizeLow;
  WriteTime:=Int64(Data.ftLastWriteTime.dwHighDateTime) shl 32 or Data.ftLastWriteTime.dwLowDateTime;
end;

// A cached index serves a step when it still holds >= 10 s of frames before
// the requested time (or starts at the media start) and reaches past it.
function TryCachedIndex(const Source:string;BeforeUS:Int64;out Entry:TReverseIndexCache):Boolean;
var Size,WriteTime:Int64;
begin
  Result:=False;
  if not FileIdentity(Source,Size,WriteTime) then Exit;
  IndexCacheLock.Enter;
  try
    if (IndexCache.Source<>Source) or (IndexCache.Size<>Size) or (IndexCache.WriteTime<>WriteTime) then Exit;
    var AbsUS:=BeforeUS+IndexCache.Info.StartMS*1000;
    if ((AbsUS-IndexCache.FirstUS>=10000000) or (IndexCache.FirstUS<=IndexCache.Info.StartMS*1000)) and
      (AbsUS+1000000<=IndexCache.EndUS) then begin Entry:=IndexCache;Result:=True;end;
  finally IndexCacheLock.Leave;end;
end;

procedure StoreCachedIndex(const Entry:TReverseIndexCache);
begin
  IndexCacheLock.Enter;
  try IndexCache:=Entry;finally IndexCacheLock.Leave;end;
end;

type
  TReverseFrameJob=class(TInterfacedObject,IReverseFrameJob)
  private
    FGuard:TObject;FCancel:Integer;FSource,FAnchor:string;FBeforeUS:Int64;FMaxWidth,FMaxHeight:Cardinal;FForward:Boolean;
    FValue:TReverseFrameStatus;FPixels:TBytes;
    function Cancelled:Boolean;
    procedure Fail(const Code:string);
    procedure Execute;
  public
    constructor Create(const Source:string;BeforeUS:Int64;Forward:Boolean;Width,Height:Cardinal);
    destructor Destroy;override;
    procedure Start;
    procedure Cancel;
    function Snapshot:TReverseFrameStatus;
    function TakeFrame(out Pixels:TBytes;out Status:TReverseFrameStatus):Boolean;
  end;
constructor TReverseFrameJob.Create(const Source:string;BeforeUS:Int64;Forward:Boolean;Width,Height:Cardinal);
begin inherited Create;FGuard:=TObject.Create;FSource:=Source;FBeforeUS:=BeforeUS;FForward:=Forward;FMaxWidth:=Width;FMaxHeight:=Height;end;
destructor TReverseFrameJob.Destroy;
begin FGuard.Free;inherited;end;
function TReverseFrameJob.Cancelled:Boolean;
begin Result:=TInterlocked.CompareExchange(FCancel,0,0)<>0;end;
procedure TReverseFrameJob.Cancel;
begin TInterlocked.Exchange(FCancel,1);end;
procedure TReverseFrameJob.Fail(const Code:string);
begin TMonitor.Enter(FGuard);try FValue.ErrorCode:=Code;finally TMonitor.Exit(FGuard);end;end;
function TReverseFrameJob.Snapshot:TReverseFrameStatus;
begin TMonitor.Enter(FGuard);try Result:=FValue;finally TMonitor.Exit(FGuard);end;end;
function TReverseFrameJob.TakeFrame(out Pixels:TBytes;out Status:TReverseFrameStatus):Boolean;
begin
  Pixels:=nil;TMonitor.Enter(FGuard);
  try Status:=FValue;Result:=FValue.Ready and (Length(FPixels)>0);if Result then begin Pixels:=FPixels;FPixels:=nil;FValue.Ready:=False;end;
  finally TMonitor.Exit(FGuard);end;
end;
procedure TReverseFrameJob.Start;
var Keep:IReverseFrameJob;
begin Keep:=Self;StartOwnedWorker(procedure begin Execute;end,procedure begin Keep.Cancel;end);end;
// G090: LibVLC 3 reports an input time that lags the frame on screen, so a
// first step anchored to it lands several frames off. The caller passes a
// snapshot of the displayed frame; the indexed frames near the reported time
// are decoded at 64x36 gray and the best zero-mean match becomes the anchor.
function RefineAnchorFromSnapshot(const Runtime:TMediaToolRuntime;const Source,Anchor:string;
  const Video:TMediaToolStream;const Frames:TArray<TMediaToolFrame>;ReportedAbsUS:Int64;
  const IsCancelled:TFunc<Boolean>;out AnchorAbsUS:Int64):Boolean;
const W=64;H=36;N=W*H;
var Options:TMediaToolRunOptions;Run:TMediaToolRunResult;Want:TBytes;Got:TBytes;Count:Integer;
  Window:TArray<TMediaToolFrame>;SeekUS:Int64;
  function ZeroMeanSAD(const A:TBytes;AOff:Integer;const B:TBytes):Int64;
  var MA,MB:Int64;
  begin
    MA:=0;MB:=0;for var I:=0 to N-1 do begin Inc(MA,A[AOff+I]);Inc(MB,B[I]);end;
    Result:=0;for var I:=0 to N-1 do Inc(Result,Abs((Int64(A[AOff+I])*N-MA)-(Int64(B[I])*N-MB)));
  end;
  function ReadGray(const Args:TArray<string>;Limit:Integer;out Data:TBytes):Boolean;
  var Filled:Integer;Buffer:TBytes;
  begin
    SetLength(Buffer,Limit);Filled:=0;
    Options:=DefaultMediaToolRunOptions(60000);Options.MemoryLimitMB:=512;Options.StreamLimitBytes:=Limit;
    Options.StdoutSink:=procedure(const D:TBytes;C:Integer)
      begin
        if IsCancelled() then raise Exception.Create('anchor_cancelled');
        if (C<0) or (Filled>Limit-C) then raise Exception.Create('anchor_limit');
        if C>0 then Move(D[0],Buffer[Filled],C);Inc(Filled,C);
      end;
    Result:=RunMediaToolProcess(Runtime.FFmpegPath,Args,'',Options,IsCancelled,nil,Run);
    SetLength(Buffer,Filled);Data:=Buffer;
  end;
begin
  Result:=False;AnchorAbsUS:=ReportedAbsUS;Window:=nil;
  for var F in Frames do
    if F.HasTimestamp and (F.TimestampUS>=ReportedAbsUS-100000) and (F.TimestampUS<=ReportedAbsUS+1000000) then
    begin
      var At:=Length(Window);SetLength(Window,At+1);
      while (At>0) and (Window[At-1].TimestampUS>F.TimestampUS) do begin Window[At]:=Window[At-1];Dec(At);end;
      Window[At]:=F;
    end;
  if (Length(Window)<2) or (Length(Window)>120) then Exit;
  SeekUS:=Low(Int64);
  for var F in Frames do if F.KeyFrame and (F.TimestampUS<=Window[0].TimestampUS) and (F.TimestampUS>SeekUS) then SeekUS:=F.TimestampUS;
  if SeekUS=Low(Int64) then Exit;
  if not ReadGray(['-nostdin','-hide_banner','-loglevel','error','-i',Anchor,'-vf','scale='+IntToStr(W)+':'+IntToStr(H)+',format=gray',
    '-frames:v','1','-f','rawvideo','pipe:1'],N,Want) or (Length(Want)<>N) then Exit;
  Count:=Length(Window);
  if not ReadGray(['-nostdin','-hide_banner','-loglevel','error','-protocol_whitelist','file,pipe','-copyts','-seek_timestamp','1','-noaccurate_seek',
    '-ss',FormatFloat('0.000000',SeekUS/1000000,TFormatSettings.Invariant),'-i',Source,
    '-map','0:'+IntToStr(Video.Index),'-an','-sn','-dn','-threads','1','-filter_threads','1',
    '-vf','settb=expr='+Video.TimeBase+',select=between(pts\,'+IntToStr(Window[0].BestEffortTimestamp)+'\,'+
      IntToStr(Window[Count-1].BestEffortTimestamp)+'),scale='+IntToStr(W)+':'+IntToStr(H)+',format=gray',
    '-vsync','0','-frames:v',IntToStr(Count),'-f','rawvideo','pipe:1'],N*Count,Got) or (Length(Got)<>N*Count) then Exit;
  var Best:=High(Int64);var BestIndex:=-1;
  for var I:=0 to Count-1 do
  begin
    var Score:=ZeroMeanSAD(Got,I*N,Want);
    if Score<Best then begin Best:=Score;BestIndex:=I;end;
  end;
  if BestIndex<0 then Exit;
  AnchorAbsUS:=Window[BestIndex].TimestampUS;Result:=True;
end;

procedure TReverseFrameJob.Execute;
var Runtime:TMediaToolRuntime;Info:TMediaToolProbeInfo;Video:TMediaToolStream;
  Frames:TArray<TMediaToolFrame>;Target:TMediaToolFrame;HaveTarget,Covered:Boolean;
  Options:TMediaToolRunOptions;Run:TMediaToolRunResult;IsCancelled:TFunc<Boolean>;
  ErrorText,Interval,Filter,ColorFilter:string;Peak:Integer;BeforeAbsUS,SeekUS,FirstUS:Int64;
  Width,Height:Integer;Scale:Double;Pixels:TBytes;ByteCount,Expected:Integer;Lease:IMediaWorkLease;
begin
  IsCancelled:=function:Boolean begin Result:=Cancelled;end;Lease:=nil;
  try
    try
      if not TryAcquireMediaWork(mwPreview,Lease) then begin Fail('reverse_deferred_resource_budget');Exit;end;
      if not ResolveMediaToolRuntime(Runtime,ErrorText) then begin Fail(ErrorText);Exit;end;
      var Cached:TReverseIndexCache;
      if TryCachedIndex(FSource,FBeforeUS,Cached) then
      begin
        Info:=Cached.Info;Video:=Cached.Video;Frames:=Cached.Frames;
        BeforeAbsUS:=FBeforeUS+Info.StartMS*1000;
      end
      else
      begin
        if not ProbeMediaTool(Runtime,FSource,IsCancelled,Info,ErrorText) then begin Fail(ErrorText);Exit;end;
        if not Info.FirstPlayableVideo(Video) or (Info.DurationMS<=0) or (Video.Width<2) or (Video.Height<2) or
          (Video.Width>8192) or (Video.Height>8192) or (MediaToolRational(Video.TimeBase)<=0) then
        begin Fail('reverse_indexable_video_required');Exit;end;
        for var C in Video.TimeBase do if not CharInSet(C,['0'..'9','/']) then begin Fail('reverse_timebase_invalid');Exit;end;
        BeforeAbsUS:=FBeforeUS+Info.StartMS*1000;
        FirstUS:=Max(Info.StartMS*1000,BeforeAbsUS-15000000);
        // Absolute end avoids ffprobe's %+duration being based on the earlier
        // keyframe actually sought, which can select the wrong prior GOP.
        Interval:=FormatFloat('0.000000',FirstUS/1000000,TFormatSettings.Invariant)+'%'+
          FormatFloat('0.000000',(BeforeAbsUS+30000000)/1000000,TFormatSettings.Invariant);
        Options:=DefaultMediaToolRunOptions(120000);Options.CaptureOutput:=True;Options.MaximumOutputBytes:=8*1024*1024;
        if not RunMediaToolProcess(Runtime.FFprobePath,
          ['-v','error','-protocol_whitelist','file,pipe','-select_streams',IntToStr(Video.Index),'-read_intervals',Interval,
           '-show_frames','-show_entries',MediaFrameEntries,'-of','json','-i',FSource],
          '',Options,IsCancelled,nil,Run) or not ParseMediaToolFrames(Run.Output,20000,Frames) then
        begin Fail('reverse_index_limit_or_decode_failure');Exit;end;
        // The index is reusable up to its last frame (or the media end).
        var Entry:=Default(TReverseIndexCache);
        if FileIdentity(FSource,Entry.Size,Entry.WriteTime) and (Length(Frames)>0) then
        begin
          Entry.Source:=FSource;Entry.Info:=Info;Entry.Video:=Video;Entry.Frames:=Frames;Entry.FirstUS:=FirstUS;
          Entry.EndUS:=Frames[High(Frames)].TimestampUS;
          for var Frame in Frames do if Frame.TimestampUS>Entry.EndUS then Entry.EndUS:=Frame.TimestampUS;
          if Entry.EndUS>=Info.StartMS*1000+Info.DurationMS*1000-1000000 then Entry.EndUS:=High(Int64) div 2;
          StoreCachedIndex(Entry);
        end;
      end;
      if (FAnchor<>'') and FileExists(FAnchor) then
      begin
        var Refined:Int64;
        if RefineAnchorFromSnapshot(Runtime,FSource,FAnchor,Video,Frames,BeforeAbsUS,IsCancelled,Refined) then
          BeforeAbsUS:=Refined;
        if Cancelled then Exit;
      end;
      HaveTarget:=False;Covered:=False;Target:=Default(TMediaToolFrame);SeekUS:=Info.StartMS*1000;
      for var Frame in Frames do
      begin
        if Frame.TimestampUS>=BeforeAbsUS then Covered:=True;
        if Frame.HasTimestamp and
          ((FForward and (Frame.TimestampUS>BeforeAbsUS) and (not HaveTarget or (Frame.TimestampUS<Target.TimestampUS))) or
           (not FForward and (Frame.TimestampUS<BeforeAbsUS) and (not HaveTarget or (Frame.TimestampUS>Target.TimestampUS)))) then
          begin Target:=Frame;HaveTarget:=True;end;
      end;
      // End-of-media is a valid boundary only when the requested time reaches
      // the probed finite duration. Other missing coverage is never guessed.
      Covered:=Covered or (FBeforeUS>=Info.DurationMS*1000);
      if not HaveTarget or not Covered then begin Fail('reverse_no_preceding_indexed_frame');Exit;end;
      for var Frame in Frames do if Frame.KeyFrame and (Frame.TimestampUS<=Target.TimestampUS) and
        (Frame.TimestampUS>SeekUS) then SeekUS:=Frame.TimestampUS;
      Width:=Video.Width;Height:=Video.Height;
      if Abs(Video.Rotation) mod 180=90 then begin Width:=Video.Height;Height:=Video.Width;end;
      Scale:=Min(1.0,Min(FMaxWidth/Width,FMaxHeight/Height));Width:=Max(2,Trunc(Width*Scale));Height:=Max(2,Trunc(Height*Scale));
      Expected:=Width*Height*4;if Expected>3840*2160*4 then begin Fail('reverse_frame_memory_limit');Exit;end;
      Filter:='settb=expr='+Video.TimeBase+',select=eq(pts\,'+IntToStr(Target.BestEffortTimestamp)+'),';
      if Video.IsHDR then
      begin
        if not BuildHDRSDRFilter(Video,2160,0,ColorFilter,ErrorText,Peak) then begin Fail(ErrorText);Exit;end;
        Filter:=Filter+ColorFilter+',';
      end;
      Filter:=Filter+'scale='+IntToStr(Width)+':'+IntToStr(Height)+':flags=bicubic,format=bgra';
      SetLength(Pixels,Expected);ByteCount:=0;
      Options:=DefaultMediaToolRunOptions(120000);Options.MemoryLimitMB:=1024;Options.StreamLimitBytes:=Expected;
      Options.StdoutSink:=procedure(const Data:TBytes;Count:Integer)
        begin
          if Cancelled or MediaWorkShouldYield(mwPreview) then raise Exception.Create('reverse_cancelled_or_yielded');
          if (Count<0) or (ByteCount>Expected-Count) then raise Exception.Create('reverse_frame_limit');
          if Count>0 then Move(Data[0],Pixels[ByteCount],Count);Inc(ByteCount,Count);
        end;
      if not RunMediaToolProcess(Runtime.FFmpegPath,
        ['-nostdin','-hide_banner','-loglevel','error','-protocol_whitelist','file,pipe','-copyts','-seek_timestamp','1','-noaccurate_seek',
         '-ss',FormatFloat('0.000000',SeekUS/1000000,TFormatSettings.Invariant),'-i',FSource,
         '-map','0:'+IntToStr(Video.Index),'-an','-sn','-dn','-threads','1','-filter_threads','1','-vf',Filter,
         '-frames:v','1','-vsync','0','-f','rawvideo','pipe:1'],
         '',Options,IsCancelled,nil,Run) or (ByteCount<>Expected) then begin Fail('reverse_exact_frame_decode_failed');Exit;end;
      if Cancelled then Exit;
      TMonitor.Enter(FGuard);
      try
        FPixels:=Pixels;FValue.Ready:=True;FValue.Width:=Width;FValue.Height:=Height;
        FValue.TimestampUS:=Max(Int64(0),Target.TimestampUS-Info.StartMS*1000);FValue.PTS:=Target.BestEffortTimestamp;
      finally TMonitor.Exit(FGuard);end;
    except Fail('reverse_worker_failed');end;
  finally
    if FAnchor<>'' then System.SysUtils.DeleteFile(FAnchor);
    Lease:=nil;TMonitor.Enter(FGuard);try FValue.Cancelled:=Cancelled;FValue.Finished:=True;finally TMonitor.Exit(FGuard);end;
  end;
end;
function StartAdjacentFrame(const Source:string;AtUS:Int64;Forward:Boolean;MaximumWidth,MaximumHeight:Cardinal;
  out Job:IReverseFrameJob;out ErrorText:string;const AnchorImage:string):Boolean;
var Value:TReverseFrameJob;
begin
  Job:=nil;Result:=False;ErrorText:='';
  if (Length(Source)<3) or (Length(Source)>32767) or Source.Contains(#0) or (Source[2]<>':') or
    MediaPathNeedsBackgroundIO(Source) then begin ErrorText:='reverse_local_file_scope';Exit;end;
  if (AtUS<0) or ((AtUS=0) and not Forward) or (AtUS>Int64(365)*86400000000) or (MaximumWidth<2) or (MaximumWidth>3840) or
    (MaximumHeight<2) or (MaximumHeight>2160) then begin ErrorText:='reverse_options';Exit;end;
  Value:=TReverseFrameJob.Create(Source,AtUS,Forward,MaximumWidth,MaximumHeight);Value.FAnchor:=AnchorImage;Job:=Value;
  try Value.Start;Result:=True;except Job:=nil;ErrorText:='reverse_worker_unavailable';end;
end;
function StartReverseFrame(const Source:string;BeforeUS:Int64;MaximumWidth,MaximumHeight:Cardinal;
  out Job:IReverseFrameJob;out ErrorText:string):Boolean;
begin Result:=StartAdjacentFrame(Source,BeforeUS,False,MaximumWidth,MaximumHeight,Job,ErrorText);end;

initialization
  IndexCacheLock:=TCriticalSection.Create;
finalization
  IndexCache:=Default(TReverseIndexCache);
  IndexCacheLock.Free;
end.
