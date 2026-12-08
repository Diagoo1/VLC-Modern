unit VideoHDRExport;

interface

uses System.SysUtils, MediaToolProbe;

type
  THDRExportSnapshot = record
    Finished, Cancelled, Succeeded: Boolean;
    PositionMS, DurationMS, Bytes: Int64;
    Destination, ErrorCode: string;
    SourcePeakNits: Integer;
  end;
  IHDRExportJob = interface
    ['{CAAA6C4D-9914-4DD9-8A9D-B24B8B18EB19}']
    procedure Cancel;
    function Snapshot: THDRExportSnapshot;
  end;

// Pure validated filter builder. Peak=0 accepts measured mastering/CLL metadata;
// absent peak metadata requires an explicit user-selected source peak.
function BuildHDRSDRFilter(const Stream: TMediaToolStream; MaximumHeight,
  RequestedPeakNits: Integer; out Filter, ErrorText: string; out PeakNits: Integer): Boolean;
function StartHDRSDRExport(const Source, Destination: string; MaximumHeight,
  SourcePeakNits: Integer; out Job: IHDRExportJob; out ErrorText: string): Boolean;

implementation

uses Winapi.Windows, System.Classes, System.SyncObjs, System.Math, System.JSON,
  OwnedWorkerLifetime, MediaToolRuntime, MediaToolProcess, MediaToolOutput,
  MediaWorkCoordinator, MediaIdentity;

function MetadataPeak(const JSON:string):Integer;
var Root:TJSONValue;MaxCLL,Mastering:Double;
  function Number(Obj:TJSONObject;const Name:string):Double;
  var Value:TJSONValue;
  begin Value:=Obj.GetValue(Name);Result:=0;if Value<>nil then Result:=MediaToolRational(Value.Value);end;
begin
  Result:=0;Root:=nil;MaxCLL:=0;Mastering:=0;
  if Length(JSON)>65536 then Exit;
  try
    Root:=TJSONObject.ParseJSONValue(JSON);if not (Root is TJSONArray) then Exit;
    for var Row in TJSONArray(Root) do if Row is TJSONObject then
    begin
      MaxCLL:=Max(MaxCLL,Number(TJSONObject(Row),'max_content'));
      Mastering:=Max(Mastering,Number(TJSONObject(Row),'max_luminance'));
    end;
    if (MaxCLL>=100) and (MaxCLL<=10000) then Result:=Round(MaxCLL)
    else if (Mastering>=100) and (Mastering<=10000) then Result:=Round(Mastering);
  finally Root.Free;end;
end;

function BuildHDRSDRFilter(const Stream:TMediaToolStream;MaximumHeight,RequestedPeakNits:Integer;
  out Filter,ErrorText:string;out PeakNits:Integer):Boolean;
var Range,Transfer:string;
begin
  Result:=False;Filter:='';ErrorText:='';PeakNits:=0;
  if (Stream.Width<2) or (Stream.Height<2) or (Stream.Width>8192) or (Stream.Height>8192) or
    ((MaximumHeight<>480) and (MaximumHeight<>720) and (MaximumHeight<>1080) and (MaximumHeight<>1440) and (MaximumHeight<>2160)) then begin ErrorText:='hdr_dimensions';Exit;end;
  if Stream.HasDolbyVision then begin ErrorText:='dolby_vision_mapping_unavailable';Exit;end;
  if not SameText(Stream.ColorPrimaries,'bt2020') or
    not SameText(Stream.ColorSpace,'bt2020nc') then begin ErrorText:='hdr_color_metadata_required';Exit;end;
  Transfer:=LowerCase(Stream.ColorTransfer);
  if (Transfer<>'smpte2084') and (Transfer<>'arib-std-b67') then begin ErrorText:='hdr_transfer_required';Exit;end;
  if SameText(Stream.ColorRange,'tv') then Range:='limited'
  else if SameText(Stream.ColorRange,'pc') then Range:='full'
  else begin ErrorText:='hdr_range_metadata_required';Exit;end;
  if RequestedPeakNits=0 then PeakNits:=MetadataPeak(Stream.SideDataJSON) else PeakNits:=RequestedPeakNits;
  if (PeakNits<100) or (PeakNits>10000) then begin ErrorText:='hdr_peak_required_100_to_10000_nits';Exit;end;
  Filter:='zscale=pin=2020:tin='+Transfer+':min=2020_ncl:rin='+Range+':p=2020:t=linear:m=gbr:r=full:npl=100,'+
    // desat=0 (G093): with desat=2 this ffmpeg build lifts neutral greys above
    // 1.0 after the curve, clipping every highlight from ~350 nits to white
    // and overshooting limited-range luma (236). desat=0 follows Hable exactly.
    'format=gbrpf32le,zscale=p=709,tonemap=tonemap=hable:desat=0:peak='+
    FloatToStr(PeakNits/100,TFormatSettings.Invariant)+
    ',zscale=t=709:m=709:r=limited:dither=error_diffusion,'+
    'scale=w=-2:h=''trunc(min(ih,'+IntToStr(MaximumHeight)+')/2)*2'':flags=bicubic,'+
    // Hable reaches 1.001 at the peak: keep luma inside limited range (16-235).
    'format=yuv420p,limiter=min=16:max=235:planes=1,sidedata=mode=delete';
  Result:=True;
end;

type
  THDRExportJob=class(TInterfacedObject,IHDRExportJob)
  private
    FGuard:TObject;FCancel:Integer;FSource,FDestination:string;FHeight,FPeak:Integer;
    FValue:THDRExportSnapshot;
    function Cancelled:Boolean;
    procedure Execute;
    procedure Fail(const Code:string);
  public
    constructor Create(const Source,Destination:string;Height,Peak:Integer);
    destructor Destroy;override;
    procedure Start;
    procedure Cancel;
    function Snapshot:THDRExportSnapshot;
  end;
constructor THDRExportJob.Create(const Source,Destination:string;Height,Peak:Integer);
begin inherited Create;FGuard:=TObject.Create;FSource:=Source;FDestination:=Destination;FHeight:=Height;FPeak:=Peak;FValue.Destination:=Destination;end;
destructor THDRExportJob.Destroy;
begin FGuard.Free;inherited;end;
function THDRExportJob.Cancelled:Boolean;
begin Result:=TInterlocked.CompareExchange(FCancel,0,0)<>0;end;
procedure THDRExportJob.Cancel;
begin TInterlocked.Exchange(FCancel,1);end;
procedure THDRExportJob.Fail(const Code:string);
begin TMonitor.Enter(FGuard);try FValue.ErrorCode:=Code;finally TMonitor.Exit(FGuard);end;end;
function THDRExportJob.Snapshot:THDRExportSnapshot;
begin TMonitor.Enter(FGuard);try Result:=FValue;finally TMonitor.Exit(FGuard);end;end;
procedure THDRExportJob.Start;
var Keep:IHDRExportJob;
begin Keep:=Self;StartOwnedWorker(procedure begin Execute;end,procedure begin Keep.Cancel;end);end;
procedure THDRExportJob.Execute;
var Runtime:TMediaToolRuntime;Info,OutputInfo:TMediaToolProbeInfo;Video,OutVideo:TMediaToolStream;
  ErrorText,Filter:string;Peak:Integer;Options:TMediaToolRunOptions;Run:TMediaToolRunResult;
  Output:TAtomicMediaOutput;Lease:IMediaWorkLease;IsCancelled:TFunc<Boolean>;
begin
  Output:=nil;Lease:=nil;IsCancelled:=function:Boolean begin Result:=Cancelled;end;
  try
    try
      if not TryAcquireMediaWork(mwConversion,Lease) then begin Fail('conversion_deferred_resource_budget');Exit;end;
      if not ResolveMediaToolRuntime(Runtime,ErrorText) then begin Fail(ErrorText);Exit;end;
      if not ProbeMediaTool(Runtime,FSource,IsCancelled,Info,ErrorText) then begin Fail(ErrorText);Exit;end;
      if not Info.FirstPlayableVideo(Video) or (Info.DurationMS<=0) then begin Fail('hdr_finite_video_required');Exit;end;
      if not BuildHDRSDRFilter(Video,FHeight,FPeak,Filter,ErrorText,Peak) then begin Fail(ErrorText);Exit;end;
      for var Name in TArray<string>.Create('zscale','tonemap','scale','format','sidedata') do
        if not MediaToolHasFilter(Runtime,Name,IsCancelled) then begin Fail('required_filter_'+Name);Exit;end;
      TMonitor.Enter(FGuard);try FValue.DurationMS:=Info.DurationMS;FValue.SourcePeakNits:=Peak;finally TMonitor.Exit(FGuard);end;
      Output:=TAtomicMediaOutput.Create(FDestination,Int64(32)*1024*1024*1024);
      Options:=DefaultMediaToolRunOptions(24*60*60*1000);Options.ParseProgress:=True;
      Options.MemoryLimitMB:=1536;
      if not RunMediaToolProcess(Runtime.FFmpegPath,
        ['-nostdin','-hide_banner','-loglevel','error','-protocol_whitelist','file,pipe','-i',FSource,'-map','0:'+IntToStr(Video.Index),'-map','0:a:0?',
         '-sn','-dn','-vf',Filter,'-c:v','libx264','-preset','veryfast','-crf','21','-threads','2',
         '-c:a','aac','-b:a','192k','-color_primaries','bt709','-color_trc','bt709','-colorspace','bt709',
         '-color_range','tv','-map_metadata','-1','-map_chapters','-1','-movflags','+faststart',
         '-f','mp4','-progress','pipe:2','-y',Output.TemporaryPath],
         '',Options,IsCancelled,
         procedure(const Progress:TMediaToolProgress)
         begin
           Output.CheckQuota;
           if MediaWorkShouldYield(mwConversion) then raise Exception.Create('conversion_yielded_resource_budget');
           TMonitor.Enter(FGuard);try FValue.PositionMS:=Progress.OutTimeMS;FValue.Bytes:=Progress.TotalBytes;finally TMonitor.Exit(FGuard);end;
         end,Run) then begin Fail(Run.ErrorCode);Exit;end;
      Output.CheckQuota;
      if not ProbeMediaTool(Runtime,Output.TemporaryPath,IsCancelled,OutputInfo,ErrorText) then begin Fail(ErrorText);Exit;end;
      if not OutputInfo.FirstVideo(OutVideo) or OutVideo.IsHDR or (OutVideo.PixelFormat<>'yuv420p') or
        (OutVideo.ColorTransfer<>'bt709') or (OutVideo.ColorPrimaries<>'bt709') or
        (OutVideo.ColorSpace<>'bt709') or (OutVideo.ColorRange<>'tv') or
        (OutVideo.Height>FHeight) or (Abs(OutputInfo.DurationMS-Info.DurationMS)>Max(Int64(2000),Info.DurationMS div 100)) then
      begin Fail('hdr_output_verification_failed');Exit;end;
      if Cancelled then Exit;
      var FinalBytes:=Output.Bytes;Output.Commit;
      TMonitor.Enter(FGuard);try FValue.Succeeded:=True;FValue.Bytes:=FinalBytes;finally TMonitor.Exit(FGuard);end;
    except Fail('hdr_export_failed');end;
  finally
    Output.Free;Lease:=nil;
    TMonitor.Enter(FGuard);try FValue.Cancelled:=Cancelled;FValue.Finished:=True;finally TMonitor.Exit(FGuard);end;
  end;
end;
function StartHDRSDRExport(const Source,Destination:string;MaximumHeight,SourcePeakNits:Integer;
  out Job:IHDRExportJob;out ErrorText:string):Boolean;
var Value:THDRExportJob;
begin
  Job:=nil;Result:=False;ErrorText:='';
  if (Length(Source)>32767) or (Length(Destination)>32767) or (Length(Source)<3) or (Length(Destination)<3) or
    Source.Contains(#0) or Destination.Contains(#0) or (Source[2]<>':') or (Destination[2]<>':') or
    MediaPathNeedsBackgroundIO(Source) or MediaPathNeedsBackgroundIO(Destination) then
  begin ErrorText:='hdr_local_file_scope';Exit;end;
  if SameText(ExpandFileName(Source),ExpandFileName(Destination)) or
    not SameText(ExtractFileExt(Destination),'.mp4') then begin ErrorText:='hdr_output_path';Exit;end;
  if ((MaximumHeight<>480) and (MaximumHeight<>720) and (MaximumHeight<>1080) and (MaximumHeight<>1440) and (MaximumHeight<>2160)) or
    ((SourcePeakNits<>0) and ((SourcePeakNits<100) or (SourcePeakNits>10000))) then
  begin ErrorText:='hdr_options';Exit;end;
  Value:=THDRExportJob.Create(Source,Destination,MaximumHeight,SourcePeakNits);Job:=Value;
  try Value.Start;Result:=True;except Job:=nil;ErrorText:='hdr_worker_unavailable';end;
end;
end.
