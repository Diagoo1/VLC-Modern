unit SeekPreviewService;

interface

uses System.SysUtils, SeekPreviewModel;

type
  ISeekPreviewService = interface
    ['{C055B972-A09F-4A8D-87CF-E9D2AF6292AC}']
    procedure Request(const Value:TSeekPreviewRequest);
    procedure Suspend;
    function TryTake(out Frame:TSeekPreviewFrame):Boolean;
    procedure Close;
    function Finished:Boolean;
    function DiagnosticState:string;
  end;

// Creation, Request, Suspend and TryTake perform no filesystem/network/decode
// work. The one lazy owned worker keeps only the newest pending request.
function NewSeekPreviewService:ISeekPreviewService;

implementation

uses Winapi.Windows, System.Classes, System.SyncObjs, System.IOUtils,
  System.Hash, System.Math, System.StrUtils, OwnedWorkerLifetime, PlayerPaths,
  SeekPreviewCache, SeekPreviewFetch, SeekPreviewImage, SeekPreviewManifest,
  SeekPreviewFrames, MediaWorkCoordinator;

const
  DebounceMS=180;
  LocalDebounceMS=60;
  // Only local files keep a warm decoder (see SeekPreviewFrames). Keeping it
  // for a minute lets the pointer leave and return to the bar without paying
  // the file open/index parse again.
  // The installed build kept the local preview decoder for the whole file;
  // ten idle minutes keeps re-hover instant and still frees an abandoned one.
  WarmDecoderIdleMS=600000;
  ManifestByteLimit=1024*1024;
  ImageLifetimeMS:UInt64=15*60*1000;
  FrameLifetimeMS:UInt64=7*24*60*60*1000;

type
  TPreviewMemoryEntry=record
    Key:string;Data:TBytes;Expires,Stamp:UInt64;
  end;
  TPreviewMiss=record Key:string;UntilTick:UInt64;end;
  TPreviewManifestEntry=record
    Key:string;Tracks:TArray<TSeekPreviewTrack>;Expires,Stamp:UInt64;
  end;
  TSeekPreviewService=class(TInterfacedObject,ISeekPreviewService)
  private
    FGuard:TCriticalSection;
    FWake:TEvent;
    FStarted,FClosing,FExited,FHasPending,FActive,FHasResult:Boolean;
    FGeneration,FNotBefore,FLastComplete,FStamp,FQuickTicket,FActiveTicket:UInt64;
    FLastSucceeded:Boolean;
    FLastKey,FStatus,FActiveSource,FLastOutcome:string;
    FActiveTarget,FActiveDuration:Int64;
    FPending:TSeekPreviewRequest;
    FResult:TSeekPreviewFrame;
    FRequests,FReady,FImages,FDecoded:Int64;
    FDisk:TSeekPreviewDiskCache;
    FImageCache:array[0..1] of TPreviewMemoryEntry;
    FFrameCache:array[0..31] of TPreviewMemoryEntry;
    FManifestCache:array[0..1] of TPreviewManifestEntry;
    FMisses:array[0..15] of TPreviewMiss;
    function RecentMiss(const Key:string):Boolean;
    procedure RememberMiss(const Key:string);
    function Cancelled(Ticket:UInt64):Boolean;
    procedure Work;
    function MemoryGet(var Entries:array of TPreviewMemoryEntry;const Key:string;out Data:TBytes):Boolean;
    procedure MemoryPut(var Entries:array of TPreviewMemoryEntry;const Key:string;
      const Data:TBytes;Lifetime:UInt64);
    function ManifestGet(const Key:string;out Tracks:TArray<TSeekPreviewTrack>):Boolean;
    procedure ManifestPut(const Key:string;const Tracks:TArray<TSeekPreviewTrack>);
    function ResolveCue(const Track:TSeekPreviewTrack;TargetMS:Int64;Depth:Integer;AllowFetch:Boolean;
      const Cancel:TFunc<Boolean>;out Cue:TSeekPreviewCue;out Effective:TSeekPreviewTrack):Boolean;
    function ImageFrame(const Request:TSeekPreviewRequest;const Track:TSeekPreviewTrack;
      const Cancel:TFunc<Boolean>;out Frame:TSeekPreviewFrame):Boolean;
    function CachedImage(const Value:TSeekPreviewRequest;const Cancel:TFunc<Boolean>;
      out Frame:TSeekPreviewFrame):Boolean;
    function Process(const Value:TSeekPreviewRequest;const Cancel:TFunc<Boolean>;
      out Frame:TSeekPreviewFrame):Boolean;
  public
    constructor Create;
    destructor Destroy;override;
    procedure Request(const Value:TSeekPreviewRequest);
    procedure Suspend;
    function TryTake(out Frame:TSeekPreviewFrame):Boolean;
    procedure Close;
    function Finished:Boolean;
    function DiagnosticState:string;
  end;

function RequestKey(const Value:TSeekPreviewRequest):string;
begin
  Result:=Value.SourceID+#0+Value.MediaPath+#0+IntToStr(Value.TargetMS)+#0+
    IntToStr(Ord(Value.Kind))+#0+IntToStr(Ord(Value.LowResource))+
    IntToStr(Ord(Value.PlaybackBusy))+IntToStr(Ord(Value.AudioOnly))+
    IntToStr(Ord(Value.IsLive))+IntToStr(Ord(Value.CanSeek))+IntToStr(Ord(Value.NetworkDecodeAllowed))+#0+
    IntToStr(Value.DurationMS)+#0+UIntToStr(Value.SourceWidth)+':'+UIntToStr(Value.SourceHeight)+':'+
    UIntToStr(Value.SourceSARNum)+':'+UIntToStr(Value.SourceSARDen)+':'+IntToStr(Value.SourceOrientation);
  Result:=Result+#0+Value.HeaderOrigin+#0+Value.UserAgent+#0+Value.Referrer;
  for var Header in Value.Headers do Result:=Result+#0+Header.Name+#0+Header.Value;
  // Metadata arrays are immutable snapshots. Inspect at most eight descriptors
  // on the UI thread, never every cue or any file.
  for var Track in Value.Tracks do
  begin
    Result:=Result+#0+Track.ID+#0+Track.ManifestURL+#0+IntToStr(Length(Track.Cues));
    Result:=Result+#0+Track.HeaderOrigin+#0+Track.UserAgent+#0+Track.Referrer;
    for var Header in Track.Headers do Result:=Result+#0+Header.Name+#0+Header.Value;
    if Length(Track.Cues)>0 then Result:=Result+#0+Track.Cues[0].URL+#0+Track.Cues[High(Track.Cues)].URL;
  end;
end;

function InheritedTrack(const Track:TSeekPreviewTrack;const Request:TSeekPreviewRequest):TSeekPreviewTrack;
var RequestOrigin,TrackOrigin:string;CanInherit:Boolean;
begin
  Result:=Track;
  RequestOrigin:=SeekPreviewOrigin(Request.HeaderOrigin);
  if RequestOrigin='' then RequestOrigin:=SeekPreviewOrigin(Request.MediaPath);
  TrackOrigin:=SeekPreviewOrigin(Result.HeaderOrigin);
  CanInherit:=(Result.HeaderOrigin='') or ((RequestOrigin<>'') and (TrackOrigin=RequestOrigin));
  if Result.HeaderOrigin='' then
  begin
    Result.HeaderOrigin:=Request.HeaderOrigin;
    if Result.HeaderOrigin='' then Result.HeaderOrigin:=Request.MediaPath;
  end;
  if CanInherit then
  begin
    if Result.UserAgent='' then Result.UserAgent:=Request.UserAgent;
    if Result.Referrer='' then Result.Referrer:=Request.Referrer;
    if Length(Result.Headers)=0 then Result.Headers:=Request.Headers;
  end;
end;

function LocalTracks(const Source:TSeekPreviewRequest):TArray<TSeekPreviewTrack>;
var Paths:TArray<string>;Identity:string;Track:TSeekPreviewTrack;
begin
  Result:=nil;
  if (Source.Kind<>pskLocal) or (Source.MediaPath='') or Source.MediaPath.Contains('://') then Exit;
  Paths:=[Source.MediaPath+'.vtt',ChangeFileExt(Source.MediaPath,'.thumbnails.vtt'),ChangeFileExt(Source.MediaPath,'.vtt')];
  for var Path in Paths do
    if SeekPreviewLocalIdentity(Path,Identity) then
    begin
      Track:=Default(TSeekPreviewTrack);Track.Kind:=ptkWebVTT;
      Track.ID:='local-sidecar';Track.ManifestURL:=Path;
      Result:=Result+[Track];
    end;
end;

constructor TSeekPreviewService.Create;
begin
  inherited Create;FGuard:=TCriticalSection.Create;
  FWake:=TEvent.Create(nil,False,False,'');FExited:=True;FStatus:='idle';
end;

destructor TSeekPreviewService.Destroy;
begin
  // The owned worker/registry retains the service until its work is finished.
  Close;FDisk.Free;FWake.Free;FGuard.Free;inherited;
end;

procedure TSeekPreviewService.Request(const Value:TSeekPreviewRequest);
var Key:string;Start:Boolean;Keep:ISeekPreviewService;Normalized:TSeekPreviewRequest;
begin
  if (Value.SourceID='') or (Length(Value.SourceID)>2048) or (Value.TargetMS<0) or
    (Length(Value.Tracks)>SeekPreviewMaximumTracks) or (Length(Value.Headers)>32) then
  begin Suspend;Exit;end;
  for var Track in Value.Tracks do
    if (Length(Track.Headers)>32) or (Length(Track.Cues)>SeekPreviewMaximumCues) or
      (Length(Track.ManifestURL)>32700) then begin Suspend;Exit;end;
  Normalized:=Value;
  if (Normalized.Kind<>pskTimeShift) and (Normalized.DurationMS>0) and
    (Normalized.TargetMS>=Normalized.DurationMS) then Normalized.TargetMS:=Normalized.DurationMS-1;
  Key:=RequestKey(Normalized);Start:=False;
  FGuard.Enter;
  try
    if FClosing then Exit;
    // A failed attempt (file still opening, video size not known yet) may be
    // retried almost at once; only a delivered picture is kept for 1.5 s.
    if (Key=FLastKey) and (FHasPending or (FActive and (FActiveTicket=FGeneration)) or
      ((FLastComplete<>0) and (GetTickCount64-FLastComplete<IfThen(FLastSucceeded,UInt64(1500),UInt64(250))))) then Exit;
    // A hand-held pointer never rests on one exact millisecond. While a frame is
    // already being decoded for this source, a nearby target keeps that decode
    // running instead of cancelling it on every pixel of jitter (which starved
    // the preview of ever finishing a frame).
    // A decode cancelled by a leave/suspend no longer counts: returning to the
    // same spot must start a new decode, not wait for a discarded one.
    if FActive and (FActiveTicket=FGeneration) and not FHasPending and (Normalized.Kind<>pskTimeShift) and
      (Normalized.SourceID=FActiveSource) and
      (Abs(Normalized.TargetMS-FActiveTarget)<=Min(Int64(5000),Max(Int64(1000),FActiveDuration div 100))) then Exit;
    // Local scrubbing is throttled, not debounced: a decode already running for
    // this file finishes and is shown while the pointer keeps moving, and the
    // newest target follows it at once. Debouncing (and cancelling) on every
    // pointer move showed no picture until the pointer stopped.
    var LocalFollow:=((Normalized.Kind=pskLocal) or Normalized.Film) and
      ((FActive and (Normalized.SourceID=FActiveSource)) or
       (FHasPending and ((FPending.Kind=pskLocal) or FPending.Film) and (FPending.SourceID=Normalized.SourceID)));
    var KeepActive:=((Normalized.Kind=pskLocal) or Normalized.Film) and FActive and (Normalized.SourceID=FActiveSource);
    var KeepDue:=LocalFollow and FHasPending;
    FLastKey:=Key;if not KeepActive then Inc(FGeneration);Inc(FRequests);FPending:=Normalized;
    // A warm local decoder answers in one seek, so local files need only a
    // short settle time; network/manifest work keeps the longer debounce.
    FHasPending:=True;
    if Normalized.Kind=pskLocal then
    begin
      if not KeepDue then
        // No settle delay: the first hover position decodes at once (a newer
        // target while it runs is followed, not cancelled).
        FNotBefore:=GetTickCount64;
    end
    else if not KeepDue then FNotBefore:=GetTickCount64+DebounceMS;
    if not KeepActive then begin FHasResult:=False;FResult:=Default(TSeekPreviewFrame);end;
    FStatus:='pending';
    if not FStarted then begin FStarted:=True;FExited:=False;Start:=True;end;
  finally FGuard.Leave;end;
  if Start then
  begin
    Keep:=Self;
    try
      StartOwnedWorker(
        procedure
        begin if Keep<>nil then Work;end,
        procedure
        begin Keep.Close;end);
    except
      FGuard.Enter;
      try FStarted:=False;FExited:=True;FHasPending:=False;FLastComplete:=GetTickCount64;FStatus:='worker-unavailable';
      finally FGuard.Leave;end;
    end;
  end;
  FWake.SetEvent;
end;

procedure TSeekPreviewService.Suspend;
begin
  FGuard.Enter;
  try
    Inc(FGeneration);FHasPending:=False;FPending:=Default(TSeekPreviewRequest);
    FHasResult:=False;FResult:=Default(TSeekPreviewFrame);FLastKey:='';FStatus:='suspended';
  finally FGuard.Leave;end;
  FWake.SetEvent;
end;

procedure TSeekPreviewService.Close;
begin
  if FGuard=nil then Exit;
  FGuard.Enter;
  try
    if FClosing then Exit;
    FClosing:=True;Inc(FGeneration);FHasPending:=False;FPending:=Default(TSeekPreviewRequest);
    FHasResult:=False;FResult:=Default(TSeekPreviewFrame);FStatus:='closed';
  finally FGuard.Leave;end;
  if FWake<>nil then FWake.SetEvent;
end;

function TSeekPreviewService.Finished:Boolean;
begin FGuard.Enter;try Result:=FExited;finally FGuard.Leave;end;end;
function TSeekPreviewService.TryTake(out Frame:TSeekPreviewFrame):Boolean;
begin
  Frame:=Default(TSeekPreviewFrame);FGuard.Enter;
  try
    Result:=FHasResult and not FClosing;
    if Result then begin Frame:=FResult;FResult:=Default(TSeekPreviewFrame);FHasResult:=False;end;
  finally FGuard.Leave;end;
end;
function TSeekPreviewService.DiagnosticState:string;
begin
  FGuard.Enter;
  try Result:=Format('preview:%s;last=%s;requests=%d;ready=%d;images=%d;decoded=%d;pending=%s;active=%s',
    [FStatus,FLastOutcome,FRequests,FReady,FImages,FDecoded,BoolToStr(FHasPending,True),BoolToStr(FActive,True)]);
  finally FGuard.Leave;end;
end;
function TSeekPreviewService.Cancelled(Ticket:UInt64):Boolean;
begin
  FGuard.Enter;
  try Result:=FClosing or (FGeneration<>Ticket);
  finally FGuard.Leave;end;
end;

function TSeekPreviewService.MemoryGet(var Entries:array of TPreviewMemoryEntry;
  const Key:string;out Data:TBytes):Boolean;
begin
  Result:=False;Data:=nil;
  for var I:=0 to High(Entries) do
    if (Entries[I].Key=Key) and (Entries[I].Expires>GetTickCount64) and (Length(Entries[I].Data)>0) then
    begin Inc(FStamp);Entries[I].Stamp:=FStamp;Data:=Entries[I].Data;Exit(True);end;
end;
procedure TSeekPreviewService.MemoryPut(var Entries:array of TPreviewMemoryEntry;
  const Key:string;const Data:TBytes;Lifetime:UInt64);
var Slot:Integer;
begin
  if (High(Entries)<0) or (Length(Data)=0) then Exit;
  Slot:=0;
  for var I:=0 to High(Entries) do
  begin
    if (Entries[I].Key=Key) or (Entries[I].Key='') or (Entries[I].Expires<=GetTickCount64) then
    begin Slot:=I;Break;end;
    if Entries[I].Stamp<Entries[Slot].Stamp then Slot:=I;
  end;
  Inc(FStamp);Entries[Slot].Key:=Key;Entries[Slot].Data:=Data;
  Entries[Slot].Stamp:=FStamp;Entries[Slot].Expires:=GetTickCount64+Lifetime;
end;
function TSeekPreviewService.RecentMiss(const Key:string):Boolean;
begin
  Result:=False;
  for var Entry in FMisses do
    if (Entry.Key=Key) and (Entry.UntilTick>GetTickCount64) then Exit(True);
end;
procedure TSeekPreviewService.RememberMiss(const Key:string);
var Slot:Integer;
begin
  Slot:=0;
  for var I:=0 to High(FMisses) do
  begin
    if (FMisses[I].Key=Key) or (FMisses[I].UntilTick<=GetTickCount64) then begin Slot:=I;Break;end;
    if FMisses[I].UntilTick<FMisses[Slot].UntilTick then Slot:=I;
  end;
  FMisses[Slot].Key:=Key;FMisses[Slot].UntilTick:=GetTickCount64+5000;
end;

function TSeekPreviewService.ManifestGet(const Key:string;out Tracks:TArray<TSeekPreviewTrack>):Boolean;
begin
  Result:=False;Tracks:=nil;
  for var I:=0 to High(FManifestCache) do
    if (FManifestCache[I].Key=Key) and (FManifestCache[I].Expires>GetTickCount64) then
    begin Inc(FStamp);FManifestCache[I].Stamp:=FStamp;Tracks:=FManifestCache[I].Tracks;Exit(True);end;
end;
procedure TSeekPreviewService.ManifestPut(const Key:string;const Tracks:TArray<TSeekPreviewTrack>);
var Slot,Count:Integer;
begin
  if Length(Tracks)>SeekPreviewMaximumTracks then Exit;
  Count:=0;
  for var Track in Tracks do
  begin Inc(Count,Length(Track.Cues));if Count>SeekPreviewMaximumCues then Exit;end;
  Slot:=0;
  for var I:=0 to High(FManifestCache) do
  begin
    if (FManifestCache[I].Key=Key) or (FManifestCache[I].Key='') or (FManifestCache[I].Expires<=GetTickCount64) then
    begin Slot:=I;Break;end;
    if FManifestCache[I].Stamp<FManifestCache[Slot].Stamp then Slot:=I;
  end;
  Inc(FStamp);FManifestCache[Slot].Key:=Key;FManifestCache[Slot].Tracks:=Tracks;
  FManifestCache[Slot].Stamp:=FStamp;FManifestCache[Slot].Expires:=GetTickCount64+60000;
end;

function TSeekPreviewService.ResolveCue(const Track:TSeekPreviewTrack;TargetMS:Int64;Depth:Integer;AllowFetch:Boolean;
  const Cancel:TFunc<Boolean>;out Cue:TSeekPreviewCue;out Effective:TSeekPreviewTrack):Boolean;
var Key,FinalLocation,ErrorCode,Identity,Text:string;Data:TBytes;
  Tracks:TArray<TSeekPreviewTrack>;Parsed,Child:TSeekPreviewTrack;
begin
  Result:=False;Cue:=Default(TSeekPreviewCue);Effective:=Default(TSeekPreviewTrack);
  if Cancel() or (Depth>2) or (Length(Track.Cues)>SeekPreviewMaximumCues) then Exit;
  if Track.Kind=ptkCues then
  begin
    if FindSeekPreviewCue(Track,TargetMS,Cue) then begin Effective:=Track;Exit(True);end;
    Exit;
  end;
  if Track.ManifestURL='' then Exit;
  Key:=SeekPreviewAssetKey(Track.ManifestURL,Track);
  if not ValidSeekPreviewURL(Track.ManifestURL) then
  begin
    if not SeekPreviewLocalIdentity(Track.ManifestURL,Identity) then Exit;
    Key:=THashSHA2.GetHashString(Key+#0+Identity);
  end;
  Key:=THashSHA2.GetHashString(Key+#0+IntToStr(Ord(Track.Kind)));
  if not ManifestGet(Key,Tracks) then
  begin
    if not AllowFetch or RecentMiss(Key) then Exit;
    if not FetchSeekPreviewAsset(Track.ManifestURL,Track,ManifestByteLimit,Cancel,Data,FinalLocation,ErrorCode) then
    begin if not Cancel() then RememberMiss(Key);Exit;end;
    Text:=TEncoding.UTF8.GetString(Data);
    if Track.Kind=ptkWebVTT then
    begin
      if not ParseSeekPreviewWebVTT(Text,FinalLocation,Parsed,ErrorCode) then
      begin if not Cancel() then RememberMiss(Key);Exit;end;
      Tracks:=[Parsed];
    end
    else if Track.Kind=ptkHLS then
    begin if not ParseSeekPreviewHLS(Text,FinalLocation,Tracks,ErrorCode) then
      begin if not Cancel() then RememberMiss(Key);Exit;end;end
    else if Track.Kind=ptkDASH then
    begin if not ParseSeekPreviewDASH(Text,FinalLocation,Tracks,ErrorCode) then
      begin if not Cancel() then RememberMiss(Key);Exit;end;end
    else Exit;
    if Length(Tracks)>SeekPreviewMaximumTracks then Exit;
    for var I:=0 to High(Tracks) do
    begin
      // Redirects never elevate original credentials to the returned origin.
      Tracks[I].HeaderOrigin:=Track.HeaderOrigin;Tracks[I].Headers:=Track.Headers;
      Tracks[I].UserAgent:=Track.UserAgent;Tracks[I].Referrer:=Track.Referrer;
    end;
    ManifestPut(Key,Tracks);
  end;
  for Child in Tracks do
  begin
    if Cancel() then Exit;
    if ResolveCue(Child,TargetMS,Depth+1,AllowFetch,Cancel,Cue,Effective) then Exit(True);
  end;
end;

function TSeekPreviewService.ImageFrame(const Request:TSeekPreviewRequest;const Track:TSeekPreviewTrack;
  const Cancel:TFunc<Boolean>;out Frame:TSeekPreviewFrame):Boolean;
var Cue:TSeekPreviewCue;Effective:TSeekPreviewTrack;ImageKey,FrameKey,Identity,FinalLocation,ErrorCode:string;
  Data,Pixels:TBytes;Lease:IMediaWorkLease;WasCached:Boolean;Memory:TMemoryStatusEx;
begin
  Result:=False;Frame:=Default(TSeekPreviewFrame);
  if not ResolveCue(Track,Request.TargetMS,0,not Request.PlaybackBusy and not MediaWorkShouldYield(mwArtwork),Cancel,Cue,Effective) then Exit;
  ImageKey:=SeekPreviewAssetKey(Cue.URL,Effective);
  if not ValidSeekPreviewURL(Cue.URL) then
  begin
    if not SeekPreviewLocalIdentity(Cue.URL,Identity) then Exit;
    ImageKey:=THashSHA2.GetHashString(ImageKey+#0+Identity);
  end;
  ImageKey:=THashSHA2.GetHashString(Request.SourceID+#0+ImageKey);
  FrameKey:=THashSHA2.GetHashString('image-frame-v1'+#0+ImageKey+#0+
    Format('%d:%d:%d:%d',[Cue.X,Cue.Y,Cue.Width,Cue.Height]));
  if MemoryGet(FFrameCache,FrameKey,Pixels) then
  begin
    Frame.SourceID:=Request.SourceID;Frame.PositionMS:=Request.TargetMS;
    Frame.Pixels:=Pixels;Frame.Status:='ready-image-memory';Exit(True);
  end;
  if (FDisk<>nil) and FDisk.Read(pckFrame,FrameKey,Pixels) then
  begin
    MemoryPut(FFrameCache,FrameKey,Pixels,ImageLifetimeMS);
    Frame.SourceID:=Request.SourceID;Frame.PositionMS:=Request.TargetMS;
    Frame.Pixels:=Pixels;Frame.Status:='ready-image-disk';Exit(True);
  end;
  WasCached:=MemoryGet(FImageCache,ImageKey,Data);
  if not WasCached and (FDisk<>nil) then WasCached:=FDisk.Read(pckImage,ImageKey,Data);
  if not WasCached and (Request.PlaybackBusy or MediaWorkShouldYield(mwArtwork) or RecentMiss(ImageKey)) then Exit;
  Memory:=Default(TMemoryStatusEx);Memory.dwLength:=SizeOf(Memory);
  if GlobalMemoryStatusEx(Memory) and (Memory.ullAvailPhys<UInt64(64)*1024*1024) then Exit;
  if not TryAcquireMediaWork(mwArtwork,Lease) then Exit;
  try
    if not WasCached then
      if not FetchSeekPreviewAsset(Cue.URL,Effective,SeekPreviewImageByteLimit,Cancel,Data,FinalLocation,ErrorCode) then
      begin if not Cancel() then RememberMiss(ImageKey);Exit;end;
    if Cancel() then Exit;
    if not DecodeSeekPreviewImage(Data,Cue,Cancel,Pixels) then
    begin if not Cancel() then RememberMiss(ImageKey);Exit;end;
    if Cancel() then Exit;
    MemoryPut(FImageCache,ImageKey,Data,ImageLifetimeMS);
    MemoryPut(FFrameCache,FrameKey,Pixels,ImageLifetimeMS);
    if FDisk<>nil then
    begin
      if not WasCached then FDisk.Write(pckImage,ImageKey,Data,15*60);
      FDisk.Write(pckFrame,FrameKey,Pixels,15*60);
    end;
    Frame.SourceID:=Request.SourceID;Frame.PositionMS:=Request.TargetMS;
    Frame.Pixels:=Pixels;Frame.Status:='ready-image';Result:=True;
  finally Lease:=nil;end;
end;

function TSeekPreviewService.CachedImage(const Value:TSeekPreviewRequest;
  const Cancel:TFunc<Boolean>;out Frame:TSeekPreviewFrame):Boolean;
var Track,Prepared,Effective:TSeekPreviewTrack;Cue:TSeekPreviewCue;
  ImageKey,FrameKey:string;Pixels:TBytes;
begin
  Result:=False;Frame:=Default(TSeekPreviewFrame);
  if Value.AudioOnly or not Value.CanSeek or Cancel() then Exit;
  for Track in Value.Tracks do
  begin
    // Local identity checks belong to the ordinary worker path. A ready
    // provider image has no file access/decode work and can bypass debounce.
    if (Track.Kind<>ptkCues) and not ValidSeekPreviewURL(Track.ManifestURL) then Continue;
    Prepared:=InheritedTrack(Track,Value);
    if not ResolveCue(Prepared,Value.TargetMS,0,False,Cancel,Cue,Effective) or
      not ValidSeekPreviewURL(Cue.URL) then Continue;
    ImageKey:=SeekPreviewAssetKey(Cue.URL,Effective);
    ImageKey:=THashSHA2.GetHashString(Value.SourceID+#0+ImageKey);
    FrameKey:=THashSHA2.GetHashString('image-frame-v1'+#0+ImageKey+#0+
      Format('%d:%d:%d:%d',[Cue.X,Cue.Y,Cue.Width,Cue.Height]));
    if MemoryGet(FFrameCache,FrameKey,Pixels) then
    begin
      Frame.Pixels:=Pixels;Frame.PositionMS:=Value.TargetMS;
      Frame.SourceID:=Value.SourceID;Frame.Status:='ready-image-memory-fast';Exit(True);
    end;
  end;
end;

function TSeekPreviewService.Process(const Value:TSeekPreviewRequest;const Cancel:TFunc<Boolean>;
  out Frame:TSeekPreviewFrame):Boolean;
var Tracks:TArray<TSeekPreviewTrack>;Track,PreparedTrack:TSeekPreviewTrack;Request:TSeekPreviewRequest;
  CacheKey,Identity,AfterIdentity:string;Pixels:TBytes;LocalCache:Boolean;
begin
  Result:=False;Frame:=Default(TSeekPreviewFrame);Frame.SourceID:=Value.SourceID;
  Frame.PositionMS:=Value.TargetMS;Frame.Status:='time-only';
  if Cancel() or Value.AudioOnly or not Value.CanSeek or (Value.Kind=pskNone) then Exit;
  Tracks:=Value.Tracks;
  if (Length(Tracks)=0) and (Value.Kind=pskLocal) then Tracks:=LocalTracks(Value);
  for Track in Tracks do
  begin
    if Cancel() then Exit;
    PreparedTrack:=InheritedTrack(Track,Value);
    if ImageFrame(Value,PreparedTrack,Cancel,Frame) then
    begin FGuard.Enter;try Inc(FImages);finally FGuard.Leave;end;Exit(True);end;
  end;
  Frame.SourceID:=Value.SourceID;Frame.PositionMS:=Value.TargetMS;Frame.Status:='time-only';
  Request:=Value;
  if Request.Kind<>pskTimeShift then Request.TargetMS:=(Request.TargetMS div 500)*500;
  // One picture for every few seconds of a film: a place seen once is there at once.
  if Request.Film then
  begin
    var Every:=EnsureRange(Request.DurationMS div 400000*1000,Int64(4000),Int64(20000));
    Request.TargetMS:=Request.TargetMS div Every*Every;
    var FilmKey:=THashSHA2.GetHashString('film-frame-v1'+#0+Request.SourceID+#0+IntToStr(Request.DurationMS div 1000)+#0+IntToStr(Request.TargetMS));
    Result:=MemoryGet(FFrameCache,FilmKey,Pixels) or ((FDisk<>nil) and FDisk.Read(pckFrame,FilmKey,Pixels));
    if Result then begin Frame.Pixels:=Pixels;Frame.Status:='ready-frame-cache';end
    else if not Cancel() and ExtractSeekPreviewFrame(Request,Cancel,Frame) then
    begin
      Result:=Length(Frame.Pixels)=SeekPreviewWidth*SeekPreviewHeight*4;
      if Result and (FDisk<>nil) then FDisk.Write(pckFrame,FilmKey,Frame.Pixels,7*24*3600);
    end;
    if Result then MemoryPut(FFrameCache,FilmKey,Frame.Pixels,FrameLifetimeMS);
    Frame.SourceID:=Value.SourceID;Frame.PositionMS:=Value.TargetMS;Exit;
  end;
  LocalCache:=(Request.Kind=pskLocal) and SeekPreviewLocalIdentity(Request.MediaPath,Identity);
  CacheKey:='';
  if LocalCache then
  begin
    CacheKey:=THashSHA2.GetHashString('local-frame-v4'+#0+Request.SourceID+#0+Identity+#0+IntToStr(Request.TargetMS)+#0+
      UIntToStr(Request.SourceWidth)+':'+UIntToStr(Request.SourceHeight)+':'+
      UIntToStr(Request.SourceSARNum)+':'+UIntToStr(Request.SourceSARDen)+':'+IntToStr(Request.SourceOrientation));
    if MemoryGet(FFrameCache,CacheKey,Pixels) or ((FDisk<>nil) and FDisk.Read(pckFrame,CacheKey,Pixels)) then
    begin
      if not SeekPreviewLocalIdentity(Request.MediaPath,AfterIdentity) or (AfterIdentity<>Identity) then Exit;
      MemoryPut(FFrameCache,CacheKey,Pixels,FrameLifetimeMS);
      Frame.Pixels:=Pixels;Frame.PositionMS:=Request.TargetMS;Frame.Status:='ready-frame-cache';Exit(True);
    end;
  end;
  if Cancel() then Exit;
  if not ExtractSeekPreviewFrame(Request,Cancel,Frame) then
  begin Frame.SourceID:=Value.SourceID;Frame.PositionMS:=Value.TargetMS;Exit;end;
  if Cancel() or (Length(Frame.Pixels)<>SeekPreviewWidth*SeekPreviewHeight*4) then
  begin Frame.Pixels:=nil;Exit;end;
  Frame.SourceID:=Value.SourceID;
  if LocalCache and SeekPreviewLocalIdentity(Request.MediaPath,AfterIdentity) and (AfterIdentity=Identity) then
  begin
    MemoryPut(FFrameCache,CacheKey,Frame.Pixels,FrameLifetimeMS);
    if FDisk<>nil then FDisk.Write(pckFrame,CacheKey,Frame.Pixels,7*24*3600);
  end;
  // Network and timeshift decode results are never persisted: source validators
  // and ring windows belong to the exact active operation, not a URL alone.
  FGuard.Enter;try Inc(FDecoded);finally FGuard.Leave;end;
  Result:=True;
end;

procedure TSeekPreviewService.Work;
var Value:TSeekPreviewRequest;Frame:TSeekPreviewFrame;Ticket,AttemptDeadline,NowTick:UInt64;
  HaveWork,Success,QuickOnly:Boolean;WaitMS:Cardinal;Cancel:TFunc<Boolean>;
begin
  try
    try FDisk:=TSeekPreviewDiskCache.Create(PlayerCachePath('SeekPreview'));except FDisk:=nil;end;
    while True do
    begin
      HaveWork:=False;QuickOnly:=False;WaitMS:=1000;
      FGuard.Enter;
      try
        if FClosing then Break;
        NowTick:=GetTickCount64;
        if FHasPending then
          if NowTick>=FNotBefore then
          begin
            Value:=FPending;FPending:=Default(TSeekPreviewRequest);Ticket:=FGeneration;
            FHasPending:=False;FActive:=True;HaveWork:=True;FStatus:='working';
            FActiveSource:=Value.SourceID;FActiveTarget:=Value.TargetMS;FActiveDuration:=Value.DurationMS;FActiveTicket:=Ticket;
          end
          else if FQuickTicket<>FGeneration then
          begin
            Value:=FPending;Ticket:=FGeneration;FQuickTicket:=Ticket;
            HaveWork:=True;QuickOnly:=True;
          end
          else WaitMS:=Cardinal(Min(UInt64(250),FNotBefore-NowTick));
      finally FGuard.Leave;end;
      if not HaveWork then
      begin
        ReleaseIdleSeekPreviewDecoder(WarmDecoderIdleMS);
        FWake.WaitFor(Max(Cardinal(1),WaitMS));Continue;
      end;
      AttemptDeadline:=GetTickCount64+10000;
      Cancel:=function:Boolean begin Result:=Cancelled(Ticket) or (GetTickCount64>=AttemptDeadline);end;
      Success:=False;Frame:=Default(TSeekPreviewFrame);
      try
        if QuickOnly then Success:=CachedImage(Value,Cancel,Frame)
        else Success:=Process(Value,Cancel,Frame);
      except Frame:=Default(TSeekPreviewFrame);Frame.Status:='time-only:preview-error';end;
      if not QuickOnly or Success then
      begin
        if Frame.Status='' then Frame.Status:='time-only';
        Frame.SourceID:=Value.SourceID;
        if not Success then Frame.Pixels:=nil;
        FGuard.Enter;
        try
          if not QuickOnly then begin FActive:=False;FLastOutcome:=Frame.Status;end;
          if not FClosing and (FGeneration=Ticket) then
          begin
            if QuickOnly then
            begin FHasPending:=False;FPending:=Default(TSeekPreviewRequest);Inc(FImages);end;
            if Success then Inc(FReady);
            FLastComplete:=GetTickCount64;FLastSucceeded:=Success;FStatus:=Frame.Status;FResult:=Frame;FHasResult:=True;
          end;
        finally FGuard.Leave;end;
      end;
      Value:=Default(TSeekPreviewRequest);Frame:=Default(TSeekPreviewFrame);Cancel:=nil;
    end;
  finally
    ReleaseIdleSeekPreviewDecoder(0);
    FreeAndNil(FDisk);
    for var I:=0 to High(FImageCache) do FImageCache[I]:=Default(TPreviewMemoryEntry);
    for var I:=0 to High(FFrameCache) do FFrameCache[I]:=Default(TPreviewMemoryEntry);
    for var I:=0 to High(FManifestCache) do FManifestCache[I]:=Default(TPreviewManifestEntry);
    for var I:=0 to High(FMisses) do FMisses[I]:=Default(TPreviewMiss);
    FGuard.Enter;
    try FActive:=False;FExited:=True;
    finally FGuard.Leave;end;
  end;
end;

function NewSeekPreviewService:ISeekPreviewService;
begin Result:=TSeekPreviewService.Create;end;

end.
