unit IPTVHLSRemux;

interface

uses System.SysUtils, IPTVHLSDownload;

function RemuxIPTVHLSVOD(const URL,Target,Identity,ExpectedSHA256:string;
  const Options:TArray<string>;const Cancel:TFunc<Boolean>;
  const Throttle:TProc<Integer>;const Progress:THLSProgress;
  const Details:THLSDetails;out ErrorCode:string):THLSResult;
procedure IngestIPTVHLSMux(const URL,Directory:string;const Options:TArray<string>;
  const Cancel:TFunc<Boolean>;const Append:TProc<TBytes,Integer>);
function IPTVAdvancedHLSAvailable:Boolean;

implementation

uses Winapi.Windows, System.Classes, System.IOUtils, System.Math,
  System.Hash, System.StrUtils, System.SyncObjs, System.RegularExpressions,
  IPTVHLSStage, MediaToolRuntime, MediaToolProcess, MediaToolProbe, MediaToolOutput;

const MaximumOutput:Int64=16*Int64(1024)*1024*1024;

function IPTVAdvancedHLSAvailable:Boolean;
begin var Runtime:TMediaToolRuntime;var Error:string;Result:=ResolveMediaToolRuntime(Runtime,Error);end;

function RemuxIPTVHLSVOD(const URL,Target,Identity,ExpectedSHA256:string;
  const Options:TArray<string>;const Cancel:TFunc<Boolean>;
  const Throttle:TProc<Integer>;const Progress:THLSProgress;
  const Details:THLSDetails;out ErrorCode:string):THLSResult;
begin
  Result:=hrUnavailable;ErrorCode:='';
  var Stage:IIPTVHLSStage;var Output:TAtomicMediaOutput:=nil;
  try
    try
      var Runtime:TMediaToolRuntime;
      if not ResolveMediaToolRuntime(Runtime,ErrorCode) then
      begin ErrorCode:='hls-approved-media-tools-required';Exit(hrUnsupported);end;
      var Extension:=LowerCase(ExtractFileExt(Target));var Format:string;
      if Extension='.ts' then Format:='mpegts' else if Extension='.mp4' then Format:='mp4'
      else if Extension='.mkv' then Format:='matroska'
      else begin ErrorCode:='hls-output-container-not-supported';Exit(hrUnsupported);end;
      if (ExpectedSHA256<>'') and not TRegEx.IsMatch(ExpectedSHA256,'\A[0-9a-fA-F]{64}\z') then
      begin ErrorCode:='hls-invalid-expected-digest';Exit(hrInvalid);end;
      if Assigned(Details) then Details('hls-staging-resources',0,0);
      if not StageIPTVHLSVODCheckpoint(URL,ExtractFileDir(Target),Identity,Options,Cancel,Throttle,
        procedure(Done,Total:Int64) begin if Assigned(Progress) then Progress(Done,Total);end,Stage,ErrorCode) then
      begin
        if ErrorCode='hls-paused' then Exit(hrPaused);
        if (Pos('drm-',ErrorCode)>0) or (Pos('not-supported',ErrorCode)>0) then Exit(hrUnsupported);
        Exit(hrUnavailable);
      end;
      if Assigned(Details) then Details('hls-remuxing-local-media',0,0);
      Output:=TAtomicMediaOutput.Create(Target,MaximumOutput);
      var Arguments:TArray<string>:=['-hide_banner','-nostdin','-loglevel','error','-y',
        '-protocol_whitelist','file,pipe','-allowed_extensions','bin,m3u8','-extension_picky','0','-fflags','+genpts',
        '-i',Stage.LocalPlaylist,'-map','0:v:0?','-map','0:a:0?',
        '-sn','-dn','-c','copy','-avoid_negative_ts','make_zero','-max_interleave_delta','10000000'];
      if Format='mp4' then Arguments:=Arguments+['-movflags','+faststart'];
      if Format='mpegts' then Arguments:=Arguments+['-mpegts_flags','+resend_headers'];
      Arguments:=Arguments+['-fs',IntToStr(MaximumOutput),'-progress','pipe:1','-f',Format,Output.TemporaryPath];
      var RunOptions:=DefaultMediaToolRunOptions(24*60*60*1000);
      RunOptions.MemoryLimitMB:=256;RunOptions.ProcessLimit:=1;RunOptions.ParseProgress:=True;
      var OverQuota:=False;var Run:TMediaToolRunResult;
      var Stop:TFunc<Boolean>:=function:Boolean
        begin
          Result:=Assigned(Cancel) and Cancel();
          if not Result then begin OverQuota:=Output.Bytes>=MaximumOutput;Result:=OverQuota;end;
        end;
      if not RunMediaToolProcess(Runtime.FFmpegPath,Arguments,ExtractFileDir(Target),RunOptions,Stop,
        procedure(const P:TMediaToolProgress)
        begin Output.CheckQuota;end,Run) then
      begin
        if Assigned(Cancel) and Cancel() then begin ErrorCode:='hls-paused';Exit(hrPaused);end;
        if OverQuota then ErrorCode:='hls-output-byte-limit' else ErrorCode:='hls-remux-failed';
        Exit(hrUnavailable);
      end;
      Output.CheckQuota;
      if Assigned(Details) then Details('hls-validating-output',0,0);
      var Info:TMediaToolProbeInfo;var Video,Audio:TMediaToolStream;
      if not ProbeMediaTool(Runtime,Output.TemporaryPath,Cancel,Info,ErrorCode) or
        not Info.FirstPlayableVideo(Video) then
      begin ErrorCode:='hls-output-video-validation-failed';Exit(hrInvalid);end;
      // A successful process exit alone is not completion. Verify the actual
      // container and full planned duration before publishing the user file.
      var Duration:=Stage.DurationMilliseconds;
      if (Info.DurationMS<=0) or (Abs(Info.DurationMS-Duration)>Max(Int64(1000),Duration div 100)) or
        ((Format='mpegts') and (Info.FormatName<>'mpegts')) or
        ((Format='mp4') and (Pos('mp4',Info.FormatName)=0)) or
        ((Format='matroska') and (Pos('matroska',Info.FormatName)=0)) then
      begin ErrorCode:='hls-output-duration-or-container-mismatch';Exit(hrInvalid);end;
      if ExpectedSHA256<>'' then
      begin
        var Input:=TFileStream.Create(Output.TemporaryPath,fmOpenRead or fmShareDenyWrite);
        try
          var Hash:=THashSHA2.Create;var Buffer:TBytes;SetLength(Buffer,65536);
          while Input.Position<Input.Size do
          begin
            if Assigned(Cancel) and Cancel() then begin ErrorCode:='hls-paused';Exit(hrPaused);end;
            var N:=Input.Read(Buffer[0],Length(Buffer));if N<=0 then raise EReadError.Create('hls-output-read-failed');
            Hash.Update(Buffer[0],N);
          end;
          if not SameText(Hash.HashAsString,ExpectedSHA256) then
          begin ErrorCode:='hls-output-integrity-mismatch';Exit(hrInvalid);end;
        finally Input.Free;end;
      end;
      if Assigned(Cancel) and Cancel() then begin ErrorCode:='hls-paused';Exit(hrPaused);end;
      Output.Commit;Stage.DiscardCheckpoint;ErrorCode:='';Result:=hrComplete;
      if Assigned(Progress) then Progress(Output.Bytes,Output.Bytes);
      if Assigned(Details) then Details('hls-complete',1,1);
    except
      on E:EAbort do begin Result:=hrPaused;ErrorCode:='hls-paused';end;
      on E:Exception do begin Result:=hrUnavailable;ErrorCode:='hls-remux-unavailable';end;
    end;
  finally Output.Free;Stage:=nil;end;
end;

procedure IngestIPTVHLSMux(const URL,Directory:string;const Options:TArray<string>;
  const Cancel:TFunc<Boolean>;const Append:TProc<TBytes,Integer>);
begin
  if not Assigned(Append) then raise EArgumentException.Create('timeshift-hls-missing-sink');
  var Runtime:TMediaToolRuntime;var Error:string;
  if not ResolveMediaToolRuntime(Runtime,Error) then
    raise EInvalidOperation.Create('timeshift-approved-media-tools-required');
  var Stage:IIPTVHLSStage;var StopEvent:=TEvent.Create(nil,True,False,'');
  var RefreshThread:TThread:=nil;var Failed:Integer:=0;var Ended:Integer:=0;var RefreshError:='';
  var Stop:TFunc<Boolean>:=function:Boolean
    begin Result:=(StopEvent.WaitFor(0)=wrSignaled) or (Assigned(Cancel) and Cancel());end;
  try
    if not StageIPTVHLSLive(URL,Directory,Options,Stop,Stage,Error) then
    begin
      if Assigned(Cancel) and Cancel() then raise EAbort.Create('timeshift-cancelled');
      raise EStreamError.Create('timeshift-'+Error);
    end;
    if Stage.HasEndList then InterlockedExchange(Ended,1)
    else
    begin
      RefreshThread:=TThread.CreateAnonymousThread(
        procedure
        begin
          try
            while not Stop() do
            begin
              var Waited:Cardinal:=0;var Delay:=Stage.ReloadDelayMS;
              while (Waited<Delay) and not Stop() do
              begin StopEvent.WaitFor(Min(Cardinal(100),Delay-Waited));Inc(Waited,Min(Cardinal(100),Delay-Waited));end;
              if Stop() then Break;
              if not Stage.Refresh(RefreshError) then
              begin if not Stop() then InterlockedExchange(Failed,1);Break;end;
              if Stage.HasEndList then begin InterlockedExchange(Ended,1);Break;end;
            end;
          except RefreshError:='hls-refresh-failed';InterlockedExchange(Failed,1);end;
        end);
      RefreshThread.FreeOnTerminate:=False;
      try RefreshThread.Start;except FreeAndNil(RefreshThread);raise;end;
    end;
    var Arguments:TArray<string>:=['-hide_banner','-nostdin','-loglevel','error',
      '-protocol_whitelist','file,pipe','-allowed_extensions','bin,m3u8','-extension_picky','0','-fflags','+genpts+discardcorrupt',
      '-i',Stage.LocalPlaylist,'-map','0:v:0?','-map','0:a:0?',
      '-sn','-dn','-c','copy','-avoid_negative_ts','make_zero','-mpegts_flags','+resend_headers',
      '-muxdelay','0','-f','mpegts','pipe:1'];
    var RunOptions:=DefaultMediaToolRunOptions(24*60*60*1000);
    RunOptions.MemoryLimitMB:=256;RunOptions.ProcessLimit:=1;
    var Started:=GetTickCount64;var LastData:=Started;var Received:=False;var Stalled:=False;
    RunOptions.StdoutSink:=procedure(const Bytes:TBytes;Count:Integer)
      begin
        if (Count<0) or (Count>Length(Bytes)) then raise EStreamError.Create('timeshift-hls-invalid-output');
        if Count=0 then Exit;Append(Bytes,Count);Received:=True;LastData:=GetTickCount64;
      end;
    var RunStop:TFunc<Boolean>:=function:Boolean
      begin
        Result:=Stop() or (InterlockedCompareExchange(Failed,0,0)<>0);
        if Result then Exit;
        Stalled:=((not Received) and (GetTickCount64-Started>30000)) or
          (Received and (GetTickCount64-LastData>Stage.StallTimeoutMS));
        Result:=Stalled;
      end;
    var Run:TMediaToolRunResult;
    var Success:=RunMediaToolProcess(Runtime.FFmpegPath,Arguments,Directory,RunOptions,RunStop,nil,Run);
    // Joining the origin fetcher precedes return, so the parent can release
    // its account lease and publish InputStopped with no active upstream.
    StopEvent.SetEvent;
    if RefreshThread<>nil then begin RefreshThread.WaitFor;FreeAndNil(RefreshThread);end;
    if Assigned(Cancel) and Cancel() then raise EAbort.Create('timeshift-cancelled');
    if InterlockedCompareExchange(Failed,0,0)<>0 then raise EStreamError.Create('timeshift-'+RefreshError);
    if Stalled then raise EStreamError.Create('timeshift-hls-mux-stalled');
    if not Success or not Received or (InterlockedCompareExchange(Ended,0,0)=0) then
      raise EStreamError.Create('timeshift-hls-mux-ended');
  finally
    StopEvent.SetEvent;
    if RefreshThread<>nil then begin RefreshThread.WaitFor;RefreshThread.Free;end;
    Stage:=nil;StopEvent.Free;
  end;
end;

end.
