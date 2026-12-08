unit IPTVMuxProducer;

interface

uses System.SysUtils;

// Worker-only native transport demux + stream-copy TS mux. No transcoding and
// no second account lease. The caller keeps its single source lease until this
// function has joined the process tree, including cancellation/error paths.
function IsIPTVMuxNetworkSource(const URL:string):Boolean;
procedure IngestIPTVNetworkMux(const URL,Directory:string;
  const Cancel:TFunc<Boolean>;const Append:TProc<TBytes,Integer>);

implementation

uses Winapi.Windows, System.Classes, System.StrUtils, System.RegularExpressions, System.IOUtils,
  MediaToolRuntime, MediaToolProcess;

function IsIPTVMuxNetworkSource(const URL:string):Boolean;
begin
  Result:=(Length(URL)<=16384) and not TRegEx.IsMatch(URL,'[\x00-\x20\x7f#]') and
    TRegEx.IsMatch(URL,'\A(?:rtsp|rtsps|udp|rtp)://[^/]+(?:/.*)?\z',[roIgnoreCase]);
end;

procedure IngestIPTVNetworkMux(const URL,Directory:string;
  const Cancel:TFunc<Boolean>;const Append:TProc<TBytes,Integer>);
begin
  if not IsIPTVMuxNetworkSource(URL) or not TPath.IsPathRooted(Directory) or
    not Assigned(Append) then raise EArgumentException.Create('timeshift-mux-invalid-input');
  var Runtime:TMediaToolRuntime;var Error:string;
  if not ResolveMediaToolRuntime(Runtime,Error) then
    raise EInvalidOperation.Create('timeshift-media-tools-unavailable');
  var Arguments:TArray<string>:=['-hide_banner','-nostdin','-loglevel','error',
    '-fflags','+genpts+discardcorrupt','-probesize','2097152','-analyzeduration','3000000'];
  if StartsText('rtsp://',URL) or StartsText('rtsps://',URL) then
  begin
    if StartsText('rtsp://',URL) then
      Arguments:=Arguments+['-rtsp_transport','tcp+udp','-rtsp_flags','prefer_tcp']
    else
      Arguments:=Arguments+['-rtsp_transport','tcp'];
    Arguments:=Arguments+['-protocol_whitelist','rtsp,rtsps,tcp,tls,udp,rtp,crypto'];
  end
  else if StartsText('udp://',URL) then
    Arguments:=Arguments+['-protocol_whitelist','udp,rtp','-buffer_size','1048576',
      '-fifo_size','4096','-overrun_nonfatal','1']
  else Arguments:=Arguments+['-protocol_whitelist','rtp,udp','-buffer_size','1048576'];
  Arguments:=Arguments+['-i',URL,'-map','0:v:0?','-map','0:a:0?',
    '-sn','-dn','-c','copy','-avoid_negative_ts','make_zero',
    '-mpegts_flags','+resend_headers','-muxdelay','0','-f','mpegts','pipe:1'];
  var Options:=DefaultMediaToolRunOptions(24*60*60*1000);
  Options.MemoryLimitMB:=256;Options.ProcessLimit:=1;Options.MaximumOutputBytes:=65536;
  var Started:=GetTickCount64;var LastData:=Started;var Received:=False;var Stalled:=False;
  Options.StdoutSink:=procedure(const Bytes:TBytes;Count:Integer)
    begin
      if (Count<0) or (Count>Length(Bytes)) then raise EStreamError.Create('timeshift-mux-invalid-output');
      if Count=0 then Exit;
      Append(Bytes,Count);Received:=True;LastData:=GetTickCount64;
    end;
  var Stopped:TFunc<Boolean>:=function:Boolean
    begin
      Result:=Assigned(Cancel) and Cancel();
      if Result then Exit;
      Stalled:=((not Received) and (GetTickCount64-Started>30000)) or
        (Received and (GetTickCount64-LastData>20000));
      Result:=Stalled;
    end;
  var Run:TMediaToolRunResult;
  var Ok:=RunMediaToolProcess(Runtime.FFmpegPath,Arguments,Directory,Options,Stopped,nil,Run);
  if not Ok then
  begin
    if Assigned(Cancel) and Cancel() then raise EAbort.Create('timeshift-cancelled');
    if Stalled then raise EStreamError.Create('timeshift-network-mux-stalled');
    raise EStreamError.Create('timeshift-network-mux-failed');
  end;
  if not Received then raise EStreamError.Create('timeshift-network-mux-empty');
  // A live UDP/RTP/RTSP origin has no natural end: FFmpeg exiting cleanly (server
  // teardown/BYE or a closed RTSP connection) is an input end the player must report,
  // not a silent end-of-media that falls into ordinary auto-next/stop handling.
  if Assigned(Cancel) and Cancel() then raise EAbort.Create('timeshift-cancelled');
  raise EStreamError.Create('timeshift-network-mux-ended');
end;

end.
