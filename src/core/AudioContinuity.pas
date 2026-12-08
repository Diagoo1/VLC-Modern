unit AudioContinuity;

interface

uses System.SysUtils, MediaToolProbe;

type
  TPCMContinuitySnapshot = record
    Ready, Paused, Finished, Cancelled: Boolean;
    Source, NextSource, ErrorCode: string;
    SampleRate, Channels, Transitions, Queued: Cardinal;
    PositionMS, DurationMS: Int64;
    RenderedFrames, UnderrunFrames: UInt64;
  end;
  IPCMContinuity = interface
    ['{9D2E3D0D-2126-4C84-85E2-9C62E97A3CF3}']
    procedure Cancel;
    procedure SetPaused(Value: Boolean);
    procedure SetVolume(Value: Integer);
    function QueueNext(const Source: string): Boolean;
    function Snapshot: TPCMContinuitySnapshot;
  end;

// Optional, exclusive AUDIO-ONLY PCM mode. Caller first stops LibVLC audio.
// A single WASAPI clock consumes both decoded sources; no timer-volume mixing.
// Passthrough/DSP/video/rate-change modes must remain on ordinary playback.
function StartPCMContinuity(const Source, NextSource, EndpointID: string;
  FadeMS: Cardinal; Passthrough: Boolean; out Session: IPCMContinuity;
  out ErrorText: string): Boolean;
function PCMDecodeFilter(const Audio:TMediaToolStream;OutputRate:Cardinal):string;

implementation

uses Winapi.Windows, System.Classes, System.SyncObjs, System.Math,
  MediaNativeApi, OwnedWorkerLifetime, MediaToolRuntime, MediaToolProcess,
  MediaIdentity;

type
  TPCMContinuity = class(TInterfacedObject, IPCMContinuity)
  private
    FGuard: TObject;
    FStop: TEvent;
    FAPI: TMediaNativeAPI;
    FRuntime: TMediaToolRuntime;
    FAudio: Pointer;
    FInfo: TNativeAudioInfo;
    FValue: TPCMContinuitySnapshot;
    FEndpoint, FInitial, FPendingNext: string;
    FSlotSource: array[0..1] of string;
    FSlotDuration: array[0..1] of Int64;
    FDecoderActive: array[0..1] of Boolean;
    FGeneration, FFadeMS: Cardinal;
    FPaused: Boolean;
    FCancelled: Integer;
    FVolume: Integer;
    procedure Execute;
    procedure Decode(const Source: string; Slot, Generation: Cardinal);
    procedure StartDecoder(const Source: string; Slot: Cardinal);
    procedure Fail(const Code: string);
    function Stopped: Boolean;
  public
    constructor Create(const Source, NextSource, Endpoint: string; FadeMS: Cardinal);
    destructor Destroy; override;
    procedure Start;
    procedure Cancel;
    procedure SetPaused(Value: Boolean);
    procedure SetVolume(Value: Integer);
    function QueueNext(const Source: string): Boolean;
    function Snapshot: TPCMContinuitySnapshot;
  end;

function LocalPCMSource(const Source:string):Boolean;
begin
  Result:=(Length(Source)>3) and (Length(Source)<=32767) and not Source.Contains(#0) and
    (Source[2]=':') and not MediaPathNeedsBackgroundIO(Source);
end;

function SinglePCMAudio(const Info:TMediaToolProbeInfo;out Audio:TMediaToolStream;
  out ErrorText:string):Boolean;
var Video,Stream:TMediaToolStream;Count:Integer;
begin
  Result:=False;ErrorText:='pcm_audio_only';
  if Info.FirstPlayableVideo(Video) or not Info.FirstAudio(Audio) then Exit;
  Count:=0;
  for Stream in Info.Streams do if SameText(Stream.CodecType,'audio') then Inc(Count);
  if Count<>1 then begin ErrorText:='pcm_single_audio_track_required';Exit;end;
  ErrorText:='';Result:=True;
end;

function PCMDecodeFilter(const Audio:TMediaToolStream;OutputRate:Cardinal):string;
var Limit:Int64;
begin
  Result:='aresample='+UIntToStr(OutputRate);
  // MP4 AAC can expose its last padded AAC block after the initial skip. An
  // exact sample-clock duration is an edit boundary, not a millisecond guess.
  if SameText(Audio.CodecName,'aac') and Audio.HasDurationTS and (Audio.DurationTS>0) and
    (Audio.SampleRate>=8000) and (Audio.SampleRate<=768000) and
    (Audio.TimeBase='1/'+IntToStr(Audio.SampleRate)) and
    (Audio.DurationTS<=Int64(365)*86400*Audio.SampleRate) and (OutputRate<=192000) then
  begin
    Limit:=(Audio.DurationTS*OutputRate+Audio.SampleRate div 2) div Audio.SampleRate;
    if Limit>0 then Result:=Result+',atrim=end_sample='+IntToStr(Limit);
  end;
end;

constructor TPCMContinuity.Create(const Source,NextSource,Endpoint:string;FadeMS:Cardinal);
begin
  inherited Create;FGuard:=TObject.Create;FStop:=TEvent.Create(nil,True,False,'');
  FInitial:=Source;FPendingNext:=NextSource;FEndpoint:=Endpoint;FFadeMS:=FadeMS;FVolume:=100;
  FValue.Source:=Source;FValue.NextSource:=NextSource;
end;
destructor TPCMContinuity.Destroy;
begin FStop.Free;FGuard.Free;inherited;end;
function TPCMContinuity.Stopped:Boolean;
begin Result:=FStop.WaitFor(0)=wrSignaled;end;
procedure TPCMContinuity.Cancel;
begin TInterlocked.Exchange(FCancelled,1);FStop.SetEvent;end;
procedure TPCMContinuity.Fail(const Code:string);
begin TMonitor.Enter(FGuard);try FValue.ErrorCode:=Code;finally TMonitor.Exit(FGuard);end;end;
procedure TPCMContinuity.SetPaused(Value:Boolean);
begin TMonitor.Enter(FGuard);try FPaused:=Value;finally TMonitor.Exit(FGuard);end;end;
procedure TPCMContinuity.SetVolume(Value:Integer);
begin TMonitor.Enter(FGuard);try FVolume:=EnsureRange(Value,0,100);finally TMonitor.Exit(FGuard);end;end;
function TPCMContinuity.QueueNext(const Source:string):Boolean;
begin
  Result:=False;if not LocalPCMSource(Source) then Exit;
  TMonitor.Enter(FGuard);
  try
    if Stopped or FValue.Finished or (FPendingNext<>'') or (FValue.Queued<>0) then Exit;
    FPendingNext:=Source;FValue.NextSource:=Source;Result:=True;
  finally TMonitor.Exit(FGuard);end;
end;
function TPCMContinuity.Snapshot:TPCMContinuitySnapshot;
begin TMonitor.Enter(FGuard);try Result:=FValue;finally TMonitor.Exit(FGuard);end;end;
procedure TPCMContinuity.Start;
var Keep:IPCMContinuity;
begin
  Keep:=Self;
  StartOwnedWorker(procedure begin try Execute;except Fail('pcm_worker_failed');Cancel;end;end,
    procedure begin Keep.Cancel;end);
end;

procedure TPCMContinuity.StartDecoder(const Source:string;Slot:Cardinal);
var Generation:Cardinal;Keep:IPCMContinuity;
begin
  Inc(FGeneration);if FGeneration=0 then Inc(FGeneration);Generation:=FGeneration;
  if FAPI.AudioPrepare(FAudio,Slot,Generation)=0 then raise Exception.Create('pcm_slot_busy');
  TMonitor.Enter(FGuard);
  try FDecoderActive[Slot]:=True;FSlotSource[Slot]:=Source;finally TMonitor.Exit(FGuard);end;
  Keep:=Self;
  try
    StartOwnedWorker(
      procedure
      begin
        try
          try Decode(Source,Slot,Generation);except Fail('pcm_decoder_failed');end;
        finally
          FAPI.AudioEnd(FAudio,Slot,Generation);
          TMonitor.Enter(FGuard);try FDecoderActive[Slot]:=False;finally TMonitor.Exit(FGuard);end;
          // Keep is captured by this closure and its cancellation lease.
        end;
        if Keep=nil then Exit;
      end,
      procedure begin Keep.Cancel;end);
  except
    FAPI.AudioEnd(FAudio,Slot,Generation);
    TMonitor.Enter(FGuard);try FDecoderActive[Slot]:=False;finally TMonitor.Exit(FGuard);end;
    raise;
  end;
end;

procedure TPCMContinuity.Decode(const Source:string;Slot,Generation:Cardinal);
var Info:TMediaToolProbeInfo;Audio:TMediaToolStream;ErrorText:string;
  Options:TMediaToolRunOptions;Run:TMediaToolRunResult;Carry:TBytes;FrameBytes:Integer;
  Cancelled:TFunc<Boolean>;ProducedFrames:Int64;
begin
  Cancelled:=function:Boolean begin Result:=Stopped;end;
  if Stopped then Exit;
  if not ProbeMediaTool(FRuntime,Source,Cancelled,Info,ErrorText) then begin Fail(ErrorText);Exit;end;
  if not SinglePCMAudio(Info,Audio,ErrorText) then begin Fail(ErrorText);Exit;end;
  TMonitor.Enter(FGuard);try FSlotDuration[Slot]:=Info.DurationMS;finally TMonitor.Exit(FGuard);end;
  FrameBytes:=Integer(FInfo.Channels)*SizeOf(Single);
  ProducedFrames:=0;
  Options:=DefaultMediaToolRunOptions(24*60*60*1000);Options.MemoryLimitMB:=384;
  Options.StdoutSink:=
    procedure(const Data:TBytes;Count:Integer)
    var Combined:TBytes;Complete,Position,Accepted:Integer;
    begin
      if (Count<0) or (Count>65536) then raise Exception.Create('pcm_chunk_limit');
      SetLength(Combined,Length(Carry)+Count);
      if Length(Carry)>0 then Move(Carry[0],Combined[0],Length(Carry));
      if Count>0 then Move(Data[0],Combined[Length(Carry)],Count);
      Complete:=Length(Combined) div FrameBytes;Position:=0;
      while Position<Complete do
      begin
        if Stopped then raise Exception.Create('cancelled');
        Accepted:=FAPI.AudioPush(FAudio,Slot,Generation,@Combined[Position*FrameBytes],Complete-Position);
        if Accepted=0 then FStop.WaitFor(10) else Inc(Position,Accepted);
        Inc(ProducedFrames,Accepted);
      end;
      Carry:=Copy(Combined,Complete*FrameBytes,Length(Combined) mod FrameBytes);
    end;
  if not RunMediaToolProcess(FRuntime.FFmpegPath,
    ['-nostdin','-hide_banner','-loglevel','error','-protocol_whitelist','file,pipe','-i',Source,'-map','0:a:0','-vn','-sn','-dn',
     '-threads','1','-af',PCMDecodeFilter(Audio,FInfo.Rate),'-ac',IntToStr(FInfo.Channels),
     '-channel_layout','0x'+IntToHex(FInfo.ChannelMask,1),'-ar',IntToStr(FInfo.Rate),'-f','f32le','pipe:1'],
     '',Options,Cancelled,nil,Run) and not Stopped then Fail(Run.ErrorCode)
  else if (Length(Carry)<>0) and not Stopped then Fail('pcm_incomplete_frame');
  if not Stopped and (ProducedFrames>0) then
  begin TMonitor.Enter(FGuard);try FSlotDuration[Slot]:=ProducedFrames*1000 div FInfo.Rate;finally TMonitor.Exit(FGuard);end;end;
end;

procedure TPCMContinuity.Execute;
var ErrorText:string;Error:Integer;State:TNativeAudioSnapshot;Next:string;
  Active:Boolean;Info:TMediaToolProbeInfo;Audio:TMediaToolStream;Cancelled:TFunc<Boolean>;
begin
  Cancelled:=function:Boolean begin Result:=Stopped;end;
  try
    if not TryLoadMediaNative(FAPI,ErrorText) or not ResolveMediaToolRuntime(FRuntime,ErrorText) then
    begin Fail(ErrorText);Exit;end;
    if not ProbeMediaTool(FRuntime,FInitial,Cancelled,Info,ErrorText) then begin Fail(ErrorText);Exit;end;
    if not SinglePCMAudio(Info,Audio,ErrorText) then begin Fail(ErrorText);Exit;end;
    if Stopped then Exit;
    FInfo:=Default(TNativeAudioInfo);FInfo.Size:=SizeOf(FInfo);
    FAudio:=FAPI.AudioOpen(PChar(FEndpoint),FFadeMS,FInfo,Error);
    if FAudio=nil then begin Fail('wasapi_open_'+IntToHex(Error,8));Exit;end;
    try
      StartDecoder(FInitial,0);
      repeat
        Next:='';
        State:=Default(TNativeAudioSnapshot);State.Size:=SizeOf(State);FAPI.AudioSnapshot(FAudio,State);
        TMonitor.Enter(FGuard);
        try
          FValue.Ready:=True;FValue.SampleRate:=FInfo.Rate;FValue.Channels:=FInfo.Channels;
          FValue.Source:=FSlotSource[State.ActiveSlot];FValue.DurationMS:=FSlotDuration[State.ActiveSlot];FValue.Transitions:=State.Transitions;
          FValue.PositionMS:=Int64(State.PositionFrames)*1000 div FInfo.Rate;
          FValue.RenderedFrames:=State.RenderedFrames;FValue.UnderrunFrames:=State.UnderrunFrames;
          FValue.Paused:=FPaused;FValue.Queued:=State.Queued;
          if (State.Queued=0) and not FDecoderActive[State.ActiveSlot xor 1] then
          begin Next:=FPendingNext;FPendingNext:='';if Next='' then FValue.NextSource:='';end;
          FAPI.AudioPause(FAudio,Ord(FPaused));FAPI.AudioVolume(FAudio,FVolume/100);
        finally TMonitor.Exit(FGuard);end;
        if Next<>'' then StartDecoder(Next,State.ActiveSlot xor 1);
        if (State.Finished<>0) and (Next='') then Break;
        Error:=FAPI.AudioPump(FAudio,20);
        if Error<0 then begin Fail('wasapi_device_'+IntToHex(Error,8));Break;end;
      until Stopped;
    finally
      // Stop producers first. The actual child processes are joined by the
      // process runner before Decode releases its active flag. No fake timeout.
      FStop.SetEvent;
      repeat
        TMonitor.Enter(FGuard);try Active:=FDecoderActive[0] or FDecoderActive[1];finally TMonitor.Exit(FGuard);end;
        if Active then Sleep(10);
      until not Active;
      FAPI.AudioClose(FAudio);FAudio:=nil;
    end;
  finally
    TMonitor.Enter(FGuard);try FValue.Finished:=True;FValue.Cancelled:=TInterlocked.CompareExchange(FCancelled,0,0)<>0;finally TMonitor.Exit(FGuard);end;
  end;
end;

function StartPCMContinuity(const Source,NextSource,EndpointID:string;FadeMS:Cardinal;
  Passthrough:Boolean;out Session:IPCMContinuity;out ErrorText:string):Boolean;
var Value:TPCMContinuity;
begin
  Result:=False;Session:=nil;ErrorText:='';
  if Passthrough then begin ErrorText:='pcm_passthrough_excluded';Exit;end;
  if not LocalPCMSource(Source) or ((NextSource<>'') and not LocalPCMSource(NextSource)) then
  begin ErrorText:='pcm_local_audio_only';Exit;end;
  if (FadeMS>2000) or (Length(EndpointID)>4096) or EndpointID.Contains(#0) then
  begin ErrorText:='pcm_invalid_options';Exit;end;
  Value:=TPCMContinuity.Create(Source,NextSource,EndpointID,FadeMS);Session:=Value;
  try Value.Start;Result:=True;except Session:=nil;ErrorText:='pcm_worker_unavailable';end;
end;
end.
