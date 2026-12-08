unit PlatformMediaDownload;

interface

uses System.SysUtils, YtDlpResolver, MediaToolProcess;

type
  TPlatformDownloadSnapshot = record
    Phase, ErrorText, Destination: string;
    Percent: Integer;
    DownloadedBytes: Int64;
    Finished, Success, Cancelled: Boolean;
  end;
  IPlatformDownloadJob = interface
    ['{C4F14460-F10F-478A-9355-578B7E36B651}']
    procedure Cancel;
    function WaitFor(TimeoutMS: Cardinal): Boolean;
    function Snapshot: TPlatformDownloadSnapshot;
  end;
  TPlatformDownloadProgress = reference to procedure(const Phase: string; Percent: Integer; Bytes: Int64);

function PlatformMediaDownloadSupported(const Media: TPlatformResolvedMedia; out Reason: string): Boolean;
function PlatformMuxArguments(const VideoFile, AudioFile, Destination: string; CommonStartMS:Int64=0): TArray<string>;
// Blocking worker API. HTTP credentials/stream URLs never reach FFmpeg argv.
function SavePlatformMedia(const Media: TPlatformResolvedMedia; const Destination: string;
  const Cancel: TFunc<Boolean>; const Progress: TPlatformDownloadProgress; out ErrorText: string): Boolean;
// One owned download worker, optional component outside the base EXE.
function StartPlatformMediaDownload(const Media: TPlatformResolvedMedia; const Destination: string;
  out ErrorText: string): IPlatformDownloadJob;
function ShutdownPlatformMediaDownloads(TimeoutMS: Cardinal): Boolean;

implementation

uses Winapi.Windows, System.Classes, System.SyncObjs, System.IOUtils, System.Math,
  System.Net.HttpClient, System.Net.URLClient, System.StrUtils, HTTPReceiveAdapter,
  PlatformMediaCatalog, MediaToolRuntime, MediaToolProbe, MediaToolOutput, MediaWorkCoordinator, IPTVHLSStage;

const MaximumDownloadBytes=Int64(64)*1024*1024*1024;
  DownloadDeadlineMS=6*60*60*1000;

type
  TPlatformSaveStream=class(TFileStream)
  private
    FCancel:TFunc<Boolean>;FDeadline:UInt64;FMaximum:Int64;
  public
    constructor Create(const Path:string;Maximum:Int64;Deadline:UInt64;const Cancel:TFunc<Boolean>);
    function Write(const Buffer;Count:LongInt):LongInt;override;
    procedure SetSize(const NewSize:Int64);override;
    procedure Check;
  end;
  TPlatformDownloadJob=class(TInterfacedObject,IPlatformDownloadJob)
  private
    FGuard:TCriticalSection;FThread:THandle;FCancelled:Integer;
    FMedia:TPlatformResolvedMedia;FValue:TPlatformDownloadSnapshot;FLease:IMediaWorkLease;
    function IsCancelled:Boolean;
    procedure Execute;
  public
    constructor Create(const Media:TPlatformResolvedMedia;const Destination:string;const Lease:IMediaWorkLease);
    destructor Destroy;override;
    procedure Start;
    procedure Cancel;
    function WaitFor(TimeoutMS:Cardinal):Boolean;
    function Snapshot:TPlatformDownloadSnapshot;
  end;

var ManagerGuard:TCriticalSection;CurrentJob:IPlatformDownloadJob;Stopping:Boolean;

function PlatformMediaDownloadSupported(const Media:TPlatformResolvedMedia;out Reason:string):Boolean;
begin
  Reason:='';Result:=False;
  if Media.IsLive then Reason:='Use the live recording workflow for live sources.'
  else if Media.AudioOnly then Reason:='This command saves a video with its audio; select a video rendition first.'
  else if (Media.StableID='') or not ValidPlatformHTTPURL(Media.URL) then Reason:='Open a resolved platform video first.'
  else if not MatchText(Media.Protocol,['http','https','m3u8','m3u8_native','hls']) then Reason:='This rendition transport is not supported by the current saver. Select a direct HTTP or finite HLS rendition.'
  else if not SafePlatformHeader(Media.UserAgent) or not SafePlatformHeader(Media.Referrer) then Reason:='The video headers are invalid.'
  else if (Media.AudioURL<>'') and (not ValidPlatformHTTPURL(Media.AudioURL) or
    not MatchText(Media.AudioProtocol,['http','https','m3u8','m3u8_native','hls']) or not SafePlatformHeader(Media.AudioUserAgent) or
    not SafePlatformHeader(Media.AudioReferrer)) then Reason:='The separate audio rendition is unsupported or invalid.';
  Result:=Reason='';
end;

function PlatformMuxArguments(const VideoFile,AudioFile,Destination:string;CommonStartMS:Int64):TArray<string>;
begin
  if (VideoFile='') or (Destination='') or VideoFile.Contains('://') or AudioFile.Contains('://') then
    raise EArgumentException.Create('Mux inputs must be staged local files');
  Result:=TArray<string>.Create('-hide_banner','-nostdin','-loglevel','error','-y',
    '-progress','pipe:1','-stats_period','0.5','-copyts',
    '-protocol_whitelist','file,pipe');
  if SameText(ExtractFileExt(VideoFile),'.m3u8') then
    Result:=Result+['-allowed_extensions','bin,m3u8','-extension_picky','0'];
  Result:=Result+['-i',VideoFile];
  if AudioFile<>'' then
  begin
    Result:=Result+['-protocol_whitelist','file,pipe'];
    if SameText(ExtractFileExt(AudioFile),'.m3u8') then
      Result:=Result+['-allowed_extensions','bin,m3u8','-extension_picky','0'];
    Result:=Result+['-i',AudioFile,'-map','0:v:0','-map','1:a:0'];
  end
  else Result:=Result+['-map','0:v:0','-map','0:a:0?'];
  Result:=Result+['-map_metadata','-1','-map_chapters','-1','-c','copy','-avoid_negative_ts','make_non_negative'];
  // A shared output offset preserves the relation between separate inputs.
  // -start_at_zero would independently zero each input and destroy that offset.
  if CommonStartMS<>0 then Result:=Result+['-output_ts_offset',FormatFloat('0.000',-CommonStartMS/1000.0,TFormatSettings.Invariant)];
  if SameText(ExtractFileExt(Destination),'.mp4') then
    Result:=Result+['-movflags','+faststart','-f','mp4']
  else if SameText(ExtractFileExt(Destination),'.mkv') then Result:=Result+['-f','matroska']
  else raise EArgumentException.Create('Choose MP4 or MKV output');
  Result:=Result+[Destination];
end;

constructor TPlatformSaveStream.Create(const Path:string;Maximum:Int64;Deadline:UInt64;const Cancel:TFunc<Boolean>);
begin inherited Create(Path,fmCreate or fmShareDenyWrite);FMaximum:=Maximum;FDeadline:=Deadline;FCancel:=Cancel;end;
procedure TPlatformSaveStream.Check;
begin
  if Assigned(FCancel) and FCancel() then raise EAbort.Create('Cancelled');
  if GetTickCount64>=FDeadline then raise EInOutError.Create('Download deadline');
end;
function TPlatformSaveStream.Write(const Buffer;Count:LongInt):LongInt;
begin
  Check;if (Count<0) or (Position>FMaximum-Count) then raise EWriteError.Create('Download quota');
  Result:=inherited Write(Buffer,Count);
end;
procedure TPlatformSaveStream.SetSize(const NewSize:Int64);
begin Check;if (NewSize<0) or (NewSize>FMaximum) then raise EWriteError.Create('Download quota');inherited SetSize(NewSize);end;

function Origin(const URL:string):string;
begin
  var URI:=TURI.Create(URL);Result:=LowerCase(URI.Scheme)+'://'+LowerCase(URI.Host)+':'+IntToStr(URI.Port);
end;
function RedirectAddress(const Base,Reference:string):string;
begin
  Result:=Reference;
  if StartsText('http://',Reference) or StartsText('https://',Reference) then Exit;
  if StartsStr('//',Reference) then begin Result:=TURI.Create(Base).Scheme+':'+Reference;Exit;end;
  var URI:=TURI.Create(Base);var Prefix:=URI.Scheme+'://'+URI.Host;
  if (URI.Port>0) and not ((SameText(URI.Scheme,'https') and (URI.Port=443)) or
    (SameText(URI.Scheme,'http') and (URI.Port=80))) then Prefix:=Prefix+':'+IntToStr(URI.Port);
  if StartsStr('/',Reference) then Result:=Prefix+Reference
  else if StartsStr('?',Reference) then Result:=Prefix+URI.Path+Reference
  else Result:=Prefix+Copy(URI.Path,1,LastDelimiter('/',URI.Path))+Reference;
end;

procedure DownloadInput(const URL,Agent,Referrer,Path,Phase:string;Deadline:UInt64;
  const Cancel:TFunc<Boolean>;const Progress:TPlatformDownloadProgress);
begin
  var Address:=URL;var FirstOrigin:=Origin(URL);var LastAt:=UInt64(0);
  for var Redirect:=0 to 5 do
  begin
    var Client:=THTTPClient.Create;var Stream:TPlatformSaveStream:=nil;var Meter:THTTPReceiveAdapter:=nil;
    try
      Client.SecureProtocols:=[THTTPSecureProtocol.TLS12];Client.HandleRedirects:=False;
      Client.ConnectionTimeout:=5000;Client.ResponseTimeout:=15000;
      Client.CustomHeaders['Accept-Encoding']:='identity';
      // New clients for each input/hop isolate cookies. Only exact-origin
      // headers are reused; a redirected CDN does not receive origin secrets.
      if Origin(Address)=FirstOrigin then
      begin
        if Agent<>'' then Client.UserAgent:=Agent;
        if Referrer<>'' then Client.CustomHeaders['Referer']:=Referrer;
      end;
      Stream:=TPlatformSaveStream.Create(Path,MaximumDownloadBytes,Deadline,Cancel);Stream.Check;
      Meter:=THTTPReceiveAdapter.Create(
        procedure(const Sender:TObject;ContentLength,ReadCount:Int64;var Abort:Boolean)
        begin
          try Stream.Check;except Abort:=True;end;
          Abort:=Abort or (ContentLength>MaximumDownloadBytes) or (ReadCount>MaximumDownloadBytes);
          if Abort then Exit;
          if MediaWorkShouldYield(mwDownload) then
          begin Sleep(50);try Stream.Check;except Abort:=True;end;end;
          if Assigned(Progress) and (GetTickCount64-LastAt>=200) then
          begin
            LastAt:=GetTickCount64;var Percent:=-1;
            if ContentLength>0 then Percent:=EnsureRange(Trunc(ReadCount*100.0/ContentLength),0,99);
            Progress(Phase,Percent,ReadCount);
          end;
        end);
      Client.OnReceiveData:=Meter.Receive;
      var Response:=Client.Get(Address,Stream);Stream.Check;
      if (Response.StatusCode=200) or (Response.StatusCode=206) then
      begin
        if (Stream.Size<=0) or ((Response.ContentLength>=0) and (Response.ContentLength<>Stream.Size)) then
          raise EReadError.Create('Incomplete download');
        if Response.StatusCode=206 then
        begin
          var Range:=Response.HeaderValue['Content-Range'];var Slash:=Pos('/',Range);var Total:Int64;
          if not StartsText('bytes 0-',Range) or (Slash=0) or
            not TryStrToInt64(Copy(Range,Slash+1,MaxInt),Total) or (Total<>Stream.Size) then
            raise EReadError.Create('Partial response');
        end;
        if not FlushFileBuffers(Stream.Handle) then RaiseLastOSError;
        Exit;
      end;
      if (Response.StatusCode<>301) and (Response.StatusCode<>302) and
        (Response.StatusCode<>303) and (Response.StatusCode<>307) and (Response.StatusCode<>308) then raise EReadError.Create('Provider HTTP failure');
      var Next:=RedirectAddress(Address,Response.HeaderValue['Location']);
      if (Redirect=5) or not ValidPlatformHTTPURL(Next) or
        (StartsText('https://',Address) and not StartsText('https://',Next)) then raise EReadError.Create('Redirect rejected');
      Address:=Next;
    finally Client.OnReceiveData:=nil;Client.Free;Meter.Free;Stream.Free;end;
  end;
end;

function SavePlatformMedia(const Media:TPlatformResolvedMedia;const Destination:string;
  const Cancel:TFunc<Boolean>;const Progress:TPlatformDownloadProgress;out ErrorText:string):Boolean;
var Output:TAtomicMediaOutput;VideoPath,AudioPath,WorkFolder:string;VideoStage,AudioStage:IIPTVHLSStage;
  TimedOut:Boolean;WorkCancel:TFunc<Boolean>;
begin
  Result:=False;ErrorText:='';Output:=nil;VideoPath:='';AudioPath:='';WorkFolder:='';TimedOut:=False;
  try
    try
      if not PlatformMediaDownloadSupported(Media,ErrorText) then Exit;
      if not MatchText(ExtractFileExt(Destination),['.mp4','.mkv']) then
      begin ErrorText:='Choose an MP4 or MKV destination.';Exit;end;
      var Runtime:TMediaToolRuntime;
      if not ResolveMediaToolRuntime(Runtime,ErrorText) then Exit;
      Output:=TAtomicMediaOutput.Create(Destination,MaximumDownloadBytes);
      WorkFolder:=TPath.Combine(ExtractFileDir(Output.TemporaryPath),'.vlc-download-'+TGUID.NewGuid.ToString);
      ForceDirectories(WorkFolder);VideoPath:=TPath.Combine(WorkFolder,'video.input');
      var Deadline:=GetTickCount64+DownloadDeadlineMS;
      WorkCancel:=function:Boolean
        begin
          TimedOut:=GetTickCount64>=Deadline;
          Result:=TimedOut or (Assigned(Cancel) and Cancel());
        end;
      var StageError:string;
      var StageOptions:TArray<string>:=nil;
      if Media.UserAgent<>'' then StageOptions:=StageOptions+[':http-user-agent='+Media.UserAgent];
      if Media.Referrer<>'' then StageOptions:=StageOptions+[':http-referrer='+Media.Referrer];
      if MatchText(Media.Protocol,['m3u8','m3u8_native','hls']) then
      begin
        if not StageIPTVHLSVOD(Media.URL,WorkFolder,StageOptions,WorkCancel,
          procedure(Count:Integer)
          begin if MediaWorkShouldYield(mwDownload) then Sleep(25);end,
          procedure(Done,Total:Int64)
          begin if Assigned(Progress) then Progress('Staging finite HLS video',-1,Done);end,
          VideoStage,StageError) then raise EReadError.Create('HLS video staging failed');
        VideoPath:=VideoStage.LocalPlaylist;
      end
      else DownloadInput(Media.URL,Media.UserAgent,Media.Referrer,VideoPath,'Downloading video',Deadline,WorkCancel,Progress);
      if Media.AudioURL<>'' then
      begin
        AudioPath:=TPath.Combine(WorkFolder,'audio.input');
        StageOptions:=nil;
        if Media.AudioUserAgent<>'' then StageOptions:=StageOptions+[':http-user-agent='+Media.AudioUserAgent];
        if Media.AudioReferrer<>'' then StageOptions:=StageOptions+[':http-referrer='+Media.AudioReferrer];
        if MatchText(Media.AudioProtocol,['m3u8','m3u8_native','hls']) then
        begin
          if not StageIPTVHLSVOD(Media.AudioURL,WorkFolder,StageOptions,WorkCancel,
            procedure(Count:Integer)
            begin if MediaWorkShouldYield(mwDownload) then Sleep(25);end,
            procedure(Done,Total:Int64)
            begin if Assigned(Progress) then Progress('Staging finite HLS audio',-1,Done);end,
            AudioStage,StageError) then raise EReadError.Create('HLS audio staging failed');
          AudioPath:=AudioStage.LocalPlaylist;
        end
        else DownloadInput(Media.AudioURL,Media.AudioUserAgent,Media.AudioReferrer,AudioPath,'Downloading separate audio',Deadline,WorkCancel,Progress);
      end;
      var VideoInfo,AudioInfo,FinalInfo:TMediaToolProbeInfo;var Video,Audio,FinalVideo,FinalAudio:TMediaToolStream;
      var Why:string;
      if not ProbeMediaTool(Runtime,VideoPath,WorkCancel,VideoInfo,Why,VideoStage<>nil) or not VideoInfo.FirstPlayableVideo(Video) then
        raise EReadError.Create('Video validation failed');
      if (Media.Height>0) and (Video.Height<Media.Height) then raise EReadError.Create('Source resolution changed');
      if AudioPath<>'' then
      begin
        if not ProbeMediaTool(Runtime,AudioPath,WorkCancel,AudioInfo,Why,AudioStage<>nil) or not AudioInfo.FirstAudio(Audio) then
          raise EReadError.Create('Audio validation failed');
      end
      else begin AudioInfo:=VideoInfo;VideoInfo.FirstAudio(Audio);end;
      var Expected:=Media.DurationMS;
      if (Expected>0) and (VideoInfo.DurationMS>0) and
        (VideoInfo.DurationMS<Expected-Max(Int64(250),Min(Int64(5000),Expected div 100))) then raise EReadError.Create('Video truncated');
      if (AudioPath<>'') and (Expected>0) and (AudioInfo.DurationMS>0) and
        (AudioInfo.DurationMS<Expected-Max(Int64(250),Min(Int64(5000),Expected div 100))) then raise EReadError.Create('Audio truncated');
      if Assigned(Progress) then Progress('Muxing original video and audio',0,0);
      var Options:=DefaultMediaToolRunOptions(60*60*1000);Options.ParseProgress:=True;
      var Run:TMediaToolRunResult;
      var CommonStart:=Video.StartMS;if Audio.CodecType='audio' then CommonStart:=Min(CommonStart,Audio.StartMS);
      if not RunMediaToolProcess(Runtime.FFmpegPath,PlatformMuxArguments(VideoPath,AudioPath,Output.TemporaryPath,CommonStart),
        WorkFolder,Options,WorkCancel,
        procedure(const Value:TMediaToolProgress)
        begin
          Output.CheckQuota;
          if Assigned(Progress) then
          begin
            var Percent:=-1;if Expected>0 then Percent:=EnsureRange(Trunc(Value.OutTimeMS*100.0/Expected),0,99);
            Progress('Muxing original video and audio',Percent,Value.TotalBytes);
          end;
        end,Run) then
      begin
        if Run.Cancelled then raise EAbort.Create('Cancelled');
        ErrorText:='The source could not be muxed into this container. MKV supports more codec combinations; no destination was published.';Exit;
      end;
      if not ProbeMediaTool(Runtime,Output.TemporaryPath,WorkCancel,FinalInfo,Why) or
        not FinalInfo.FirstPlayableVideo(FinalVideo) then raise EReadError.Create('Mux validation failed');
      if (FinalVideo.Width<>Video.Width) or (FinalVideo.Height<>Video.Height) or
        (FinalVideo.CodecName<>Video.CodecName) then raise EReadError.Create('Video changed during stream copy');
      if Audio.CodecType='audio' then
      begin
        if not FinalInfo.FirstAudio(FinalAudio) or (FinalAudio.CodecName<>Audio.CodecName) then
          raise EReadError.Create('Muxed audio missing');
        if Abs((FinalAudio.StartMS-FinalVideo.StartMS)-(Audio.StartMS-Video.StartMS))>250 then
          raise EReadError.Create('A/V timestamp alignment changed');
      end;
      if (Expected>0) and (FinalInfo.DurationMS<Expected-Max(Int64(250),Min(Int64(5000),Expected div 100))) then
        raise EReadError.Create('Mux duration incomplete');
      if WorkCancel() then raise EAbort.Create('Cancelled');
      var SavedBytes:=Output.Bytes;Output.Commit;Result:=True;
      if Assigned(Progress) then try Progress('Saved original video and audio',100,SavedBytes);except end;
    except
      on E:EAbort do
        if TimedOut then ErrorText:='The save reached its time limit; no destination was published.'
        else ErrorText:='Download cancelled; no destination was published.';
      on E:Exception do ErrorText:='The download or media verification failed; no destination was published. Reopen the source if its link expired.';
    end;
  finally
    Output.Free;VideoStage:=nil;AudioStage:=nil;
    if WorkFolder<>'' then try TDirectory.Delete(WorkFolder,True);except end;
  end;
end;

function PlatformDownloadThreadProc(Parameter:Pointer):Integer;
begin
  Result:=0;TPlatformDownloadJob(Parameter).Execute;
end;
constructor TPlatformDownloadJob.Create(const Media:TPlatformResolvedMedia;const Destination:string;const Lease:IMediaWorkLease);
begin
  inherited Create;FGuard:=TCriticalSection.Create;FMedia:=Media;FLease:=Lease;
  FValue.Destination:=Destination;FValue.Phase:='Queued';FValue.Percent:=-1;
end;
destructor TPlatformDownloadJob.Destroy;
begin
  Cancel;
  if FThread<>0 then begin WaitFor(INFINITE);CloseHandle(FThread);FThread:=0;end;
  FGuard.Free;inherited;
end;
procedure TPlatformDownloadJob.Start;
var ThreadID:Cardinal;
begin
  if FThread<>0 then raise EInvalidOperation.Create('Download already started');
  // BeginThread supplies Delphi thread-local RTL setup. No suspended thread can
  // survive a failed Start; a zero handle means no worker exists.
  FThread:=System.BeginThread(nil,0,@PlatformDownloadThreadProc,Self,0,ThreadID);
  if FThread=0 then RaiseLastOSError;
end;
procedure TPlatformDownloadJob.Cancel;
begin TInterlocked.Exchange(FCancelled,1);end;
function TPlatformDownloadJob.IsCancelled:Boolean;
begin Result:=TInterlocked.CompareExchange(FCancelled,0,0)<>0;end;
function TPlatformDownloadJob.WaitFor(TimeoutMS:Cardinal):Boolean;
begin Result:=(FThread=0) or (WaitForSingleObject(FThread,TimeoutMS)=WAIT_OBJECT_0);end;
function TPlatformDownloadJob.Snapshot:TPlatformDownloadSnapshot;
begin FGuard.Enter;try Result:=FValue;finally FGuard.Leave;end;end;
procedure TPlatformDownloadJob.Execute;
var Success:Boolean;ErrorText:string;
begin
  Success:=False;ErrorText:='Download failed.';
  try
    Success:=SavePlatformMedia(FMedia,FValue.Destination,
      function:Boolean begin Result:=IsCancelled;end,
      procedure(const Phase:string;Percent:Integer;Bytes:Int64)
      begin
        FGuard.Enter;try FValue.Phase:=Phase;FValue.Percent:=Percent;FValue.DownloadedBytes:=Bytes;finally FGuard.Leave;end;
      end,ErrorText);
  except ErrorText:='The download could not complete.';end;
  FLease:=nil;
  FGuard.Enter;
  try FValue.Success:=Success;FValue.Cancelled:=IsCancelled and not Success;
    FValue.ErrorText:=ErrorText;FValue.Finished:=True;
  finally FGuard.Leave;end;
end;

function StartPlatformMediaDownload(const Media:TPlatformResolvedMedia;const Destination:string;
  out ErrorText:string):IPlatformDownloadJob;
begin
  Result:=nil;ErrorText:='';
  if not PlatformMediaDownloadSupported(Media,ErrorText) then Exit;
  ManagerGuard.Enter;
  try
    if Stopping then begin ErrorText:='The player is shutting down.';Exit;end;
    if (CurrentJob<>nil) and not CurrentJob.WaitFor(0) then
    begin ErrorText:='A platform save is already active.';Exit;end;
    CurrentJob:=nil;var Lease:IMediaWorkLease;
    if not TryAcquireMediaWork(mwDownload,Lease) then begin ErrorText:='Another download owns the media-work slot.';Exit;end;
    var Owner:=TPlatformDownloadJob.Create(Media,Destination,Lease);
    CurrentJob:=Owner;
    try Owner.Start;except CurrentJob:=nil;ErrorText:='The download worker could not start.';Exit;end;
    Result:=CurrentJob;
  finally ManagerGuard.Leave;end;
end;

function ShutdownPlatformMediaDownloads(TimeoutMS:Cardinal):Boolean;
begin
  var Owner:IPlatformDownloadJob;
  ManagerGuard.Enter;try Stopping:=True;Owner:=CurrentJob;finally ManagerGuard.Leave;end;
  if Owner=nil then Exit(True);Owner.Cancel;Result:=Owner.WaitFor(TimeoutMS);
  if Result then begin ManagerGuard.Enter;try CurrentJob:=nil;finally ManagerGuard.Leave;end;end;
end;

initialization
  ManagerGuard:=TCriticalSection.Create;
finalization
  ShutdownPlatformMediaDownloads(INFINITE);ManagerGuard.Free;
end.
