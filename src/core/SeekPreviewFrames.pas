unit SeekPreviewFrames;

interface

uses System.SysUtils, SeekPreviewModel;

// Synchronous worker-only extraction. No VCL references, callbacks or messages.
// Owns the decoder budget, any extra provider lease, child tree and input slice
// until everything has really stopped. Failure leaves Pixels empty.
// Worker-only file identity, shared by the engine cache and decoder validation.
function ReadSeekPreviewFileIdentity(const Path:string;out Identity:string):Boolean;
function SeekPreviewDecodeAllowed(LowResource,PlaybackBusy,ForegroundActive:Boolean;
  AvailableMemoryMB:UInt64):Boolean;

// Local previews keep one paused decoder open between hover positions (worker
// thread only). The service releases it when the pointer has been idle.
procedure ReleaseIdleSeekPreviewDecoder(IdleMS:UInt64);
var SeekPreviewClosing:Boolean; // set once when the player closes: stop at once
function ExtractSeekPreviewFrame(const Request: TSeekPreviewRequest;
  const Cancel: TFunc<Boolean>; out Frame: TSeekPreviewFrame): Boolean;

implementation

uses Winapi.Windows, System.Classes, System.SyncObjs, System.Math, System.StrUtils, System.Hash,
  MediaToolRuntime, MediaToolProbe, MediaToolProcess, MediaWorkCoordinator,
  MediaIdentity, VideoHDRExport, LibVLC, SeekPreviewRangeBridge, PlatformStreamBridge;

const
  FrameBytes = SeekPreviewWidth * SeekPreviewHeight * 4;
  PreviewTimeoutMS = 10000;
  // Containers only. A remote file cannot turn ffprobe/FFmpeg into a playlist
  // client that follows arbitrary nested network or filesystem references.
  PreviewFormats = 'mov,matroska,webm,avi,mpegts,mpeg,mpegvideo,asf,flv,ogg,rm';

type
  TPreviewVLCBindings = record
    NewInstance:function(Count:Integer;Args:PPAnsiChar):Plibvlc_instance_t;cdecl;
    ReleaseInstance:procedure(Instance:Plibvlc_instance_t);cdecl;
    NewMedia:function(Instance:Plibvlc_instance_t;Path:PAnsiChar):Plibvlc_media_t;cdecl;
    NewLocation:function(Instance:Plibvlc_instance_t;MRL:PAnsiChar):Plibvlc_media_t;cdecl;
    AddOption:procedure(Media:Plibvlc_media_t;Option:PAnsiChar);cdecl;
    ReleaseMedia:procedure(Media:Plibvlc_media_t);cdecl;
    NewPlayer:function(Instance:Plibvlc_instance_t):Plibvlc_media_player_t;cdecl;
    SetMedia:procedure(Player:Plibvlc_media_player_t;Media:Plibvlc_media_t);cdecl;
    Play:function(Player:Plibvlc_media_player_t):Integer;cdecl;
    Stop:procedure(Player:Plibvlc_media_player_t);cdecl;
    ReleasePlayer:procedure(Player:Plibvlc_media_player_t);cdecl;
    Seekable:function(Player:Plibvlc_media_player_t):Integer;cdecl;
    SetTime:procedure(Player:Plibvlc_media_player_t;Time:Int64);cdecl;
    GetTime:function(Player:Plibvlc_media_player_t):Int64;cdecl;
    SetCallbacks:procedure(Player:Plibvlc_media_player_t;Lock,Unlock,Display,Opaque:Pointer);cdecl;
    SetFormat:procedure(Player:Plibvlc_media_player_t;Chroma:PAnsiChar;Width,Height,Pitch:Cardinal);cdecl;
    SetPause:procedure(Player:Plibvlc_media_player_t;Paused:Integer);cdecl;
  end;
  TPreviewVLCContext = class
  public
    Guard:TCriticalSection;
    Buffer,ReadyPixels:TBytes;
    Plane:Pointer;
    Ready:Boolean;
    FrameSerial:UInt64;
    Width,Height,ByteCount:Integer;
    Player:Plibvlc_media_player_t;
    API:TPreviewVLCBindings;
    constructor Create(DecodedWidth,DecodedHeight:Integer);
    destructor Destroy;override;
  end;

constructor TPreviewVLCContext.Create(DecodedWidth,DecodedHeight:Integer);
begin
  inherited Create;Guard:=TCriticalSection.Create;
  Width:=DecodedWidth;Height:=DecodedHeight;ByteCount:=Width*Height*4;
  SetLength(Buffer,ByteCount+31);
  Plane:=Pointer((NativeUInt(@Buffer[0])+31) and not NativeUInt(31));
  SetLength(ReadyPixels,ByteCount);
end;
destructor TPreviewVLCContext.Destroy;
begin Guard.Free;inherited;end;

function PreviewVLCLock(Opaque:Pointer;Planes:PPointer):Pointer;cdecl;
begin
  Result:=nil;
  var Context:=TPreviewVLCContext(Opaque);
  Context.Guard.Enter;Planes^:=Context.Plane;
end;
procedure PreviewVLCUnlock(Opaque,Picture:Pointer;Planes:PPointer);cdecl;
begin
  var Context:=TPreviewVLCContext(Opaque);
  try
    Move(Context.Plane^,Context.ReadyPixels[0],Context.ByteCount);
    Inc(Context.FrameSerial);
    Context.Ready:=True;
  finally Context.Guard.Leave;end;
end;

function LoadPreviewVLC(Module:HMODULE;out API:TPreviewVLCBindings):Boolean;
begin
  API:=Default(TPreviewVLCBindings);
  @API.NewInstance:=GetProcAddress(Module,'libvlc_new');
  @API.ReleaseInstance:=GetProcAddress(Module,'libvlc_release');
  @API.NewMedia:=GetProcAddress(Module,'libvlc_media_new_path');
  @API.NewLocation:=GetProcAddress(Module,'libvlc_media_new_location');
  @API.AddOption:=GetProcAddress(Module,'libvlc_media_add_option');
  @API.ReleaseMedia:=GetProcAddress(Module,'libvlc_media_release');
  @API.NewPlayer:=GetProcAddress(Module,'libvlc_media_player_new');
  @API.SetMedia:=GetProcAddress(Module,'libvlc_media_player_set_media');
  @API.Play:=GetProcAddress(Module,'libvlc_media_player_play');
  @API.Stop:=GetProcAddress(Module,'libvlc_media_player_stop');
  @API.ReleasePlayer:=GetProcAddress(Module,'libvlc_media_player_release');
  @API.Seekable:=GetProcAddress(Module,'libvlc_media_player_is_seekable');
  @API.SetTime:=GetProcAddress(Module,'libvlc_media_player_set_time');
  @API.GetTime:=GetProcAddress(Module,'libvlc_media_player_get_time');
  @API.SetCallbacks:=GetProcAddress(Module,'libvlc_video_set_callbacks');
  @API.SetFormat:=GetProcAddress(Module,'libvlc_video_set_format');
  @API.SetPause:=GetProcAddress(Module,'libvlc_media_player_set_pause');
  Result:=Assigned(API.NewInstance) and Assigned(API.ReleaseInstance) and
    Assigned(API.NewMedia) and Assigned(API.NewLocation) and Assigned(API.AddOption) and Assigned(API.ReleaseMedia) and
    Assigned(API.NewPlayer) and Assigned(API.SetMedia) and Assigned(API.Play) and
    Assigned(API.Stop) and Assigned(API.ReleasePlayer) and Assigned(API.Seekable) and
    Assigned(API.SetTime) and Assigned(API.GetTime) and Assigned(API.SetCallbacks) and Assigned(API.SetFormat) and Assigned(API.SetPause);
end;

procedure FitPreviewDimensions(SourceWidth,SourceHeight:Cardinal;SAR:Double;
  Rotation:Integer;out Width,Height:Integer);
var DisplayWidth,DisplayHeight,Ratio,Swap:Double;
begin
  if IsNan(SAR) or IsInfinite(SAR) or (SAR<1/64) or (SAR>64) then SAR:=1;
  DisplayWidth:=SourceWidth*SAR;DisplayHeight:=SourceHeight;
  if Abs(Rotation) mod 180=90 then
  begin Swap:=DisplayWidth;DisplayWidth:=DisplayHeight;DisplayHeight:=Swap;end;
  Ratio:=Min(SeekPreviewWidth/DisplayWidth,SeekPreviewHeight/DisplayHeight);
  Width:=EnsureRange(Trunc(DisplayWidth*Ratio),1,SeekPreviewWidth);
  Height:=EnsureRange(Trunc(DisplayHeight*Ratio),1,SeekPreviewHeight);
end;

type
  TWarmPreview = record
    Key:string;Module:HMODULE;API:TPreviewVLCBindings;Instance:Plibvlc_instance_t;
    Media:Plibvlc_media_t;Player:Plibvlc_media_player_t;Context:TPreviewVLCContext;LastUse:UInt64;
    LastPixels:TBytes;LastTargetMS:Int64;Lease:IInterface;Film:Boolean;
  end;
var
  Warm:TWarmPreview;
  WarmGuard:TCriticalSection;
  // The film's address is asked through a bridge of its own. It keeps the
  // beginning of the file, so a decoder opened again starts sooner.
  FilmBridge:IPlatformStreamBridge;FilmPath:string;FilmTrouble:Integer;FilmRestUntil:UInt64;
const
  FilmIdleMS=20000; // the server's second connection is given back soon

function PreviewShouldYield(const Request:TSeekPreviewRequest):Boolean;
begin
  if Request.Kind=pskLocal then Result:=LocalPreviewShouldYield
  else Result:=MediaWorkShouldYield(mwPreview);
end;

procedure ReleasePreviewParts(const API:TPreviewVLCBindings;Module:HMODULE;Instance:Plibvlc_instance_t;
  Media:Plibvlc_media_t;Player:Plibvlc_media_player_t;Context:TPreviewVLCContext);
begin
  // All calls use captured function pointers from this pinned module. A
  // simultaneous clearing of the application's global bindings cannot break
  // cleanup. Callback buffers stay alive until native stop/release joins.
  if Player<>nil then begin API.Stop(Player);API.SetMedia(Player,nil);API.ReleasePlayer(Player);end;
  Context.Free;
  if Media<>nil then API.ReleaseMedia(Media);
  if Instance<>nil then API.ReleaseInstance(Instance);
  if Module<>0 then FreeLibrary(Module);
end;

procedure ReleaseWarmPreview;
begin
  if Warm.Player=nil then Exit;
  var Old:=Warm;Warm:=Default(TWarmPreview);
  ReleasePreviewParts(Old.API,Old.Module,Old.Instance,Old.Media,Old.Player,Old.Context);
end;

procedure ReleaseIdleSeekPreviewDecoder(IdleMS:UInt64);
begin
  if not WarmGuard.TryEnter then Exit;
  try
    if Warm.Film then IdleMS:=Min(IdleMS,UInt64(FilmIdleMS));
    if (Warm.Player<>nil) and (GetTickCount64-Warm.LastUse>=IdleMS) then ReleaseWarmPreview;
    if IdleMS=0 then begin FilmBridge:=nil;FilmPath:='';end;
  finally WarmGuard.Leave;end;
end;

procedure CopyPreviewPixels(Context:TPreviewVLCContext;out Pixels:TBytes);
begin
  SetLength(Pixels,FrameBytes);FillChar(Pixels[0],FrameBytes,0);
  var Left:=(SeekPreviewWidth-Context.Width) div 2;
  var Top:=(SeekPreviewHeight-Context.Height) div 2;
  for var Row:=0 to Context.Height-1 do
    Move(Context.ReadyPixels[Row*Context.Width*4],
      Pixels[((Top+Row)*SeekPreviewWidth+Left)*4],Context.Width*4);
  for var I:=0 to SeekPreviewWidth*SeekPreviewHeight-1 do Pixels[I*4+3]:=255;
end;

// Seek the paused warm decoder: LibVLC 3 renders one forced picture for a seek
// while paused, so a new position costs one seek+decode, not a new instance,
// a new file open and an index parse (0.5-1 s for a large MP4).
// The decoder must stay paused: get_time reports the target at once, while a
// running output first shows the pictures still queued from the OLD position.
// Accepting one of those showed the wrong scene for most hover positions.
function SamePreviewPicture(const A,B:TBytes):Boolean;
begin
  if (Length(A)=0) or (Length(A)<>Length(B)) then Exit(False);
  var Sum:=Int64(0);var Count:=0;var I:=0;
  while I<Length(A) do begin Inc(Sum,Abs(Integer(A[I])-B[I]));Inc(Count);Inc(I,7);end;
  Result:=Sum<Int64(Count)*3;
end;

function WarmVLCFrame(const Request:TSeekPreviewRequest;const Cancel:TFunc<Boolean>;
  out Pixels:TBytes;out Reason:string):Boolean;
var Started,SeekSerial,DoubtUntil:UInt64;Nudges:Integer;Dropped:Boolean;
begin
  Result:=False;Pixels:=nil;Reason:='warm_timeout';Nudges:=0;DoubtUntil:=0;Dropped:=False;
  var Context:=Warm.Context;
  Context.Guard.Enter;try Context.Ready:=False;SeekSerial:=Context.FrameSerial;finally Context.Guard.Leave;end;
  Warm.API.SetTime(Warm.Player,Request.TargetMS);
  Started:=GetTickCount64;
  repeat
    // A cancelled seek still delivers its picture. Wait for it (briefly), or it
    // would arrive during the next request and be taken for that position.
    if Assigned(Cancel) and Cancel() then Dropped:=True;
    if Dropped and (GetTickCount64-Started>=UInt64(IfThen(Request.Film,2500,400))) then
    begin Reason:='cancelled';Pixels:=nil;Warm.LastUse:=GetTickCount64;Exit;end;
    if PreviewShouldYield(Request) then
      if Request.Film then Dropped:=True
      else begin Reason:='yield';ReleaseWarmPreview;Exit;end;
    var Fresh:=False;
    Context.Guard.Enter;
    try
      if Context.Ready and (Context.FrameSerial>SeekSerial) then
      begin CopyPreviewPixels(Context,Pixels);SeekSerial:=Context.FrameSerial;Fresh:=True;end;
    finally Context.Guard.Leave;end;
    // The same picture as the previous, distant position is probably a late one
    // of that position (or both share a key picture): wait a moment for another.
    if Fresh and (DoubtUntil=0) and (Abs(Request.TargetMS-Warm.LastTargetMS)>2000) and
      SamePreviewPicture(Pixels,Warm.LastPixels) then
    begin DoubtUntil:=GetTickCount64+120;Fresh:=False;end;
    if Fresh or ((DoubtUntil<>0) and (GetTickCount64>=DoubtUntil)) then
    begin
      Warm.LastUse:=GetTickCount64;Warm.LastPixels:=Pixels;Warm.LastTargetMS:=Request.TargetMS;
      if Dropped then begin Pixels:=nil;Reason:='cancelled';Exit;end;
      Exit(True);
    end;
    // LibVLC 3 occasionally drops the forced picture of a paused seek: seek again.
    if not Request.Film and (Nudges<2) and (GetTickCount64-Started>=UInt64(700*(Nudges+1))) then
    begin
      Inc(Nudges);
      Warm.API.SetTime(Warm.Player,Request.TargetMS);
    end;
    Sleep(5);
  until GetTickCount64-Started>=UInt64(IfThen(Request.Film,7000,2000));
  Pixels:=nil;
  Reason:=Format('warm_timeout_f%d_t%d',[Context.FrameSerial-SeekSerial,Warm.API.GetTime(Warm.Player)]);
  // A paused seek that never rendered leaves the decoder in an unknown state.
  ReleaseWarmPreview;
end;

function LockedLocalVLCFrame(const Request:TSeekPreviewRequest;const Cancel:TFunc<Boolean>;
  out Pixels:TBytes;out Reason:string):Boolean;
var Module:HMODULE;API:TPreviewVLCBindings;Instance:Plibvlc_instance_t;
  Media:Plibvlc_media_t;Player:Plibvlc_media_player_t;Context:TPreviewVLCContext;
  Names:array[0..6] of UTF8String;Args:array[0..6] of PAnsiChar;
  Source,Option:UTF8String;Started,SeekSerial,DroppedAt,Limit:UInt64;DidSeek:Boolean;WarmKey:string;
begin
  Pixels:=nil;Result:=False;
  Reason:=Format('gate_w%dh%do%d_l%d_b%d',[Request.SourceWidth,Request.SourceHeight,Request.SourceOrientation,
    Ord(Request.LowResource),Ord(Request.PlaybackBusy)]);
  // Without the optional media toolchain, direct online files (VOD, platform
  // progressive streams) are decoded with a second libvlc instance. The caller
  // has already obtained the provider connection lease for these.
  if not ((Request.Kind=pskLocal) or
    ((Request.Kind in [pskRemote,pskPlatform]) and Request.NetworkDecodeAllowed)) or
    (Request.SourceWidth=0) or (Request.SourceHeight=0) or
    (not Request.Film and ((Request.SourceWidth>1920) or (Request.SourceHeight>1920) or
      (UInt64(Request.SourceWidth)*Request.SourceHeight>UInt64(1920)*1080))) or
    (Request.SourceWidth>4096) or (Request.SourceHeight>4096) or
    // One 176x100 single-thread decoder is light enough for every machine
    // locally (the installed build had no such gate); remote work still yields.
    (Request.LowResource and (Request.Kind<>pskLocal)) or
    (Request.SourceOrientation<0) or (Request.SourceOrientation>7) or
    Request.PlaybackBusy or
    ((Request.Kind=pskLocal) and MediaPathNeedsBackgroundIO(Request.MediaPath)) then
  begin ReleaseWarmPreview;Exit;end;
  // Only local files stay open between positions. A remote decoder would keep
  // a provider connection open outside the per-request connection lease.
  // Keyed by the decoder's real output geometry: SAR reads 0 (unknown) for the
  // first moments of playback and 1:1 later, which used to throw the warm
  // decoder away and reopen the file on the first hover.
  var KeySAR:=1.0;
  if (Request.SourceSARNum>0) and (Request.SourceSARDen>0) then KeySAR:=Request.SourceSARNum/Request.SourceSARDen;
  var KeyRotation:=0;if Request.SourceOrientation>=4 then KeyRotation:=90;
  var KeyWidth,KeyHeight:Integer;
  FitPreviewDimensions(Request.SourceWidth,Request.SourceHeight,KeySAR,KeyRotation,KeyWidth,KeyHeight);
  WarmKey:='';
  if (Request.Kind=pskLocal) or Request.Film then
    WarmKey:=Format('%s'#0'%dx%d'#0'%d',[Request.MediaPath,KeyWidth,KeyHeight,Request.SourceOrientation]);
  if (Warm.Player<>nil) and (Warm.Key<>WarmKey) then ReleaseWarmPreview;
  if (WarmKey<>'') and (Warm.Player<>nil) then
  begin
    if WarmVLCFrame(Request,Cancel,Pixels,Reason) then Exit(True);
    if Warm.Player<>nil then Exit; // cancelled: the warm decoder stays usable
    if not StartsText('warm_timeout',Reason) then Exit;
  end;
  if Request.Film and ((FilmBridge=nil) or (FilmPath<>Request.MediaPath)) then
  begin
    FilmBridge:=nil;FilmPath:='';
    var Agent:=Request.UserAgent;if Agent='' then Agent:='VLC/3.0.24 LibVLC/3.0.24';
    Reason:='bridge';if not StartFilmBridge(Request.MediaPath,Agent,Request.Referrer,FilmBridge) then Exit;
    FilmPath:=Request.MediaPath;
  end;
  Reason:='no_module';Module:=PinLibVLCModule;if Module=0 then Exit;
  Instance:=nil;Media:=nil;Player:=nil;Context:=nil;
  try
    Reason:='bindings';if not LoadPreviewVLC(Module,API) then Exit;
    Reason:='cancelled';if Assigned(Cancel) and Cancel() then Exit;
    Reason:='open';
    Names[0]:='--no-audio';Names[1]:='--no-spu';Names[2]:='--no-osd';
    Names[3]:='--no-video-title-show';Names[4]:='--no-sub-autodetect-file';
    // Local previews show the key picture at or before the pointer, as mpv's
    // thumbfast and MPC-HC do. The exact position needs every picture since
    // that one decoded first, up to seconds of work on a slow machine. One
    // thread: frame threading holds the first picture back until all are fed.
    Names[5]:='--avcodec-threads=1';
    Names[6]:='--quiet';
    for var I:=Low(Names) to High(Names) do Args[I]:=PAnsiChar(Names[I]);
    Instance:=API.NewInstance(Length(Args),@Args[0]);if Instance=nil then Exit;
    // A URL is an MRL: libvlc_media_new_path would treat it as a file name and
    // never contact the server, so every remote preview timed out.
    Source:=UTF8Encode(Request.MediaPath);
    if Request.Film then Source:=UTF8Encode(FilmBridge.URL);
    if Request.Kind=pskLocal then Media:=API.NewMedia(Instance,PAnsiChar(Source))
    else Media:=API.NewLocation(Instance,PAnsiChar(Source));
    if Media=nil then Exit;
    Option:=':no-audio';API.AddOption(Media,PAnsiChar(Option));
    Option:=':no-spu';API.AddOption(Media,PAnsiChar(Option));
    Option:=':avcodec-threads=1';API.AddOption(Media,PAnsiChar(Option));
    if WarmKey<>'' then
    begin
      Option:=':input-fast-seek';API.AddOption(Media,PAnsiChar(Option));
      Option:=':avcodec-fast';API.AddOption(Media,PAnsiChar(Option));
      Option:=':avcodec-skiploopfilter=4';API.AddOption(Media,PAnsiChar(Option));
    end;
    Option:=':avcodec-hw=none';API.AddOption(Media,PAnsiChar(Option));
    Option:=':start-time='+UTF8Encode(FormatFloat('0.000',Request.TargetMS/1000,TFormatSettings.Invariant));
    API.AddOption(Media,PAnsiChar(Option));
    if Request.Film then
    begin
      // One picture needs little: the film being watched keeps the line.
      Option:=':network-caching=300';API.AddOption(Media,PAnsiChar(Option));
      Option:=':prefetch-buffer-size=1024';API.AddOption(Media,PAnsiChar(Option));
    end
    else if Request.Kind<>pskLocal then
    begin
      Option:=':network-caching=1500';API.AddOption(Media,PAnsiChar(Option));
      if Request.UserAgent<>'' then
      begin Option:=':http-user-agent='+UTF8Encode(Request.UserAgent);API.AddOption(Media,PAnsiChar(Option));end;
      if Request.Referrer<>'' then
      begin Option:=':http-referrer='+UTF8Encode(Request.Referrer);API.AddOption(Media,PAnsiChar(Option));end;
    end;
    Player:=API.NewPlayer(Instance);if Player=nil then Exit;
    var SAR:=1.0;
    if (Request.SourceSARNum>0) and (Request.SourceSARDen>0) then
      SAR:=Request.SourceSARNum/Request.SourceSARDen;
    var Width,Height:Integer;
    var Rotation:=0;if Request.SourceOrientation>=4 then Rotation:=90;
    // LibVLC applies its native orientation to the pixels. The output size
    // must use the corresponding display axes; no second pixel rotation.
    FitPreviewDimensions(Request.SourceWidth,Request.SourceHeight,SAR,Rotation,Width,Height);
    Context:=TPreviewVLCContext.Create(Width,Height);Context.API:=API;Context.Player:=Player;
    API.SetCallbacks(Player,@PreviewVLCLock,@PreviewVLCUnlock,nil,Context);
    API.SetFormat(Player,'RV32',Context.Width,Context.Height,Context.Width*4);
    API.SetMedia(Player,Media);if API.Play(Player)<>0 then Exit;
    // A local file already opens at the target (:start-time). Seeking there
    // again decoded the same group of pictures twice before the first picture.
    Started:=GetTickCount64;DidSeek:=WarmKey<>'';SeekSerial:=0;Reason:='timeout';
    // A slow or busy machine may need seconds for the first picture. Giving up
    // (or dropping everything because the pointer left the bar) only starts
    // the same work again, so a local decoder is opened to the end and kept.
    DroppedAt:=0;Limit:=2500;if WarmKey<>'' then Limit:=9000;
    repeat
      if Assigned(Cancel) and Cancel() then
      begin
        if DroppedAt=0 then DroppedAt:=GetTickCount64;
        if (WarmKey='') or SeekPreviewClosing or (GetTickCount64-DroppedAt>=3000) then
        begin Reason:='cancelled';Exit;end;
      end;
      if PreviewShouldYield(Request) then begin Reason:='yield';Exit;end;
      if not DidSeek and (API.Seekable(Player)<>0) then
      begin
        Context.Guard.Enter;try Context.Ready:=False;finally Context.Guard.Leave;end;
        API.SetTime(Player,Request.TargetMS);
        Context.Guard.Enter;try Context.Ready:=False;SeekSerial:=Context.FrameSerial;finally Context.Guard.Leave;end;
        DidSeek:=True;
      end;
      var FrameTimeMS:=API.GetTime(Player);
      Context.Guard.Enter;
      try
        // A local decoder starts on the key picture of its :start-time, so its
        // first picture is the right one however late it comes.
        if DidSeek and Context.Ready and ((WarmKey<>'') or ((Context.FrameSerial>=SeekSerial+2) and
          (FrameTimeMS>=0) and (Abs(FrameTimeMS-Request.TargetMS)<=700))) then
        begin CopyPreviewPixels(Context,Pixels);Result:=True;end;
      finally Context.Guard.Leave;end;
      if Result then Break;
      Sleep(15);
    until GetTickCount64-Started>=Limit;
    if not Result then
      Reason:=Format('timeout_s%d_f%d_t%d',[Ord(DidSeek),Context.FrameSerial-SeekSerial,API.GetTime(Player)])
    else if WarmKey<>'' then
    begin
      // Keep this local decoder paused for the next hover position.
      // Let the pause land: a late picture must not answer the next request.
      API.SetPause(Player,1);Sleep(40);
      Warm.Key:=WarmKey;Warm.Film:=Request.Film;Warm.Module:=Module;Warm.API:=API;Warm.Instance:=Instance;Warm.Media:=Media;
      Warm.Player:=Player;Warm.Context:=Context;Warm.LastUse:=GetTickCount64;
      Warm.LastPixels:=Pixels;Warm.LastTargetMS:=Request.TargetMS;
      Module:=0;Instance:=nil;Media:=nil;Player:=nil;Context:=nil;
      if DroppedAt<>0 then begin Pixels:=nil;Reason:='cancelled';Result:=False;end;
    end;
  finally
    ReleasePreviewParts(API,Module,Instance,Media,Player,Context);
  end;
end;

function LocalVLCFrame(const Request:TSeekPreviewRequest;const Cancel:TFunc<Boolean>;
  out Pixels:TBytes;out Reason:string):Boolean;
begin
  WarmGuard.Enter;
  try Result:=LockedLocalVLCFrame(Request,Cancel,Pixels,Reason);
  finally WarmGuard.Leave;end;
end;

function ValidLocalInput(const Source:string):Boolean;
begin
  Result:=(Source<>'') and (Length(Source)<=32767) and not Source.Contains('://') and
    not Source.Contains(#0) and not Source.Contains(#13) and not Source.Contains(#10);
  if not Result then Exit;
  // Reject Windows device namespaces and alternate data streams. UNC files
  // and mapped NAS paths remain eligible on the worker.
  Result:=not StartsText('\\.\',Source) and not StartsText('\\?\',Source) and
    ((StartsStr('\\',Source) and (Pos(':',Source)=0)) or
     ((Length(Source)>=3) and CharInSet(Source[1],['a'..'z','A'..'Z']) and
      (Source[2]=':') and CharInSet(Source[3],['\','/']) and (Pos(':',Copy(Source,3,MaxInt))=0)));
end;

function ReadSeekPreviewFileIdentity(const Path:string;out Identity:string):Boolean;
var Handle:THandle;Info:TByHandleFileInformation;
begin
  Identity:='';Result:=False;if not ValidLocalInput(Path) then Exit;
  Handle:=CreateFile(PChar(Path),FILE_READ_ATTRIBUTES,FILE_SHARE_READ or FILE_SHARE_WRITE or FILE_SHARE_DELETE,
    nil,OPEN_EXISTING,FILE_FLAG_OPEN_REPARSE_POINT,0);
  if Handle=INVALID_HANDLE_VALUE then Exit;
  try
    if (GetFileType(Handle)<>FILE_TYPE_DISK) or not GetFileInformationByHandle(Handle,Info) or
      ((Info.dwFileAttributes and (FILE_ATTRIBUTE_DIRECTORY or FILE_ATTRIBUTE_REPARSE_POINT))<>0) or
      ((Info.nFileSizeHigh=0) and (Info.nFileSizeLow=0)) then Exit;
    Identity:=THashSHA2.GetHashString(NormalizedMediaPath(Path)+#0+
      IntToHex(Info.dwVolumeSerialNumber,8)+IntToHex(Info.nFileIndexHigh,8)+IntToHex(Info.nFileIndexLow,8)+
      IntToHex(Info.nFileSizeHigh,8)+IntToHex(Info.nFileSizeLow,8)+
      IntToHex(Info.ftLastWriteTime.dwHighDateTime,8)+IntToHex(Info.ftLastWriteTime.dwLowDateTime,8));
    Result:=True;
  finally CloseHandle(Handle);end;
end;

function SeekPreviewDecodeAllowed(LowResource,PlaybackBusy,ForegroundActive:Boolean;
  AvailableMemoryMB:UInt64):Boolean;
begin
  Result:=not PlaybackBusy;
  if Result and LowResource then Result:=not ForegroundActive and (AvailableMemoryMB>=512);
end;

function PreviewProbe(const Runtime:TMediaToolRuntime;const Source,Protocols:string;
  const Cancel:TFunc<Boolean>;out Info:TMediaToolProbeInfo):Boolean;
var Run:TMediaToolRunResult;
begin
  var Options:=DefaultMediaToolRunOptions(4000);Options.MemoryLimitMB:=256;
  Options.ProcessLimit:=1;Options.CaptureOutput:=True;Options.MaximumOutputBytes:=1024*1024;
  var Arguments:TArray<string>:=TArray<string>.Create('-v','error','-protocol_whitelist',Protocols,'-format_whitelist',PreviewFormats,
     '-probesize','2097152','-analyzeduration','2000000','-threads','1',
     '-show_entries',MediaProbeEntries,'-of','json');
  if Protocols='http,tcp' then Arguments:=Arguments+['-http_proxy',''];
  Arguments:=Arguments+['-i',Source];
  Result:=RunMediaToolProcess(Runtime.FFprobePath,Arguments,
    '',Options,Cancel,nil,Run) and ParseMediaToolProbe(Run.Output,Info);
end;

function ExtractSeekPreviewFrame(const Request:TSeekPreviewRequest;
  const Cancel:TFunc<Boolean>;out Frame:TSeekPreviewFrame):Boolean;
var Work:IMediaWorkLease;NetworkLease:IInterface;Input:ISeekPreviewInput;
  Bridge:ISeekPreviewRangeBridge;Runtime:TMediaToolRuntime;Info:TMediaToolProbeInfo;
  Video:TMediaToolStream;Source,Protocols,ErrorText,KeyBefore,KeyAfter,Filter,ColorFilter:string;
  PositionMS:Int64;
  Started:UInt64;BaseStop,Stop:TFunc<Boolean>;Pixels:TBytes;Count:Integer;Peak:Integer;
  Options:TMediaToolRunOptions;Run:TMediaToolRunResult;Remote,OwnedSlice,TransportSeek:Boolean;
  Memory:TMemoryStatusEx;AvailableMB:UInt64;
begin
  Frame:=Default(TSeekPreviewFrame);Frame.SourceID:=Request.SourceID;
  Frame.PositionMS:=Request.TargetMS;Frame.Status:='preview_unavailable';Result:=False;
  Work:=nil;NetworkLease:=nil;Input:=nil;Bridge:=nil;Started:=GetTickCount64;
  Source:=Request.MediaPath;PositionMS:=Request.TargetMS;KeyBefore:='';OwnedSlice:=False;
  BaseStop:=function:Boolean
    begin Result:=(Assigned(Cancel) and Cancel()) or (GetTickCount64-Started>=PreviewTimeoutMS) or
      PreviewShouldYield(Request);end;
  Stop:=function:Boolean
    begin Result:=BaseStop() or ((Bridge<>nil) and not Bridge.Healthy);end;
  try
    try
      AvailableMB:=0;Memory:=Default(TMemoryStatusEx);Memory.dwLength:=SizeOf(Memory);
      if GlobalMemoryStatusEx(Memory) then AvailableMB:=Memory.ullAvailPhys div (1024*1024);
      if (Request.SourceID='') or Request.AudioOnly or not Request.CanSeek or
        (PositionMS<0) or (PositionMS>Int64(365)*86400000) or
        not SeekPreviewDecodeAllowed(Request.LowResource and (Request.Kind<>pskLocal),Request.PlaybackBusy,MediaWorkSnapshot.Active,AvailableMB) then
        begin Frame.Status:='preview_deferred';Exit;end;
      if Request.Kind=pskLocal then
      begin
        if not TryAcquireLocalPreviewWork(Work) then begin Frame.Status:='preview_deferred';Exit;end;
      end
      else if not TryAcquireMediaWork(mwPreview,Work) then begin Frame.Status:='preview_deferred';Exit;end;
      if Stop() then Exit;
      Remote:=Request.Kind in [pskRemote,pskPlatform];
      if Request.Kind=pskTimeShift then
      begin
        if not Assigned(Request.MaterializeInput) then Exit;
        Input:=Request.MaterializeInput(Request.TargetMS,Stop);if Input=nil then
        begin Frame.Status:='preview_window_expired';Exit;end;
        Source:=Input.Path;PositionMS:=Input.PositionMS;OwnedSlice:=True;Remote:=False;
      end;
      if not Remote then
      begin
        if not ReadSeekPreviewFileIdentity(Source,KeyBefore) then begin Frame.Status:='preview_source_unavailable';Exit;end;
      end;
      // Local files: the warm LibVLC decoder (one seek on an already open
      // file) answers first, as the installed build did. Spawning ffprobe +
      // ffmpeg per position is only the fallback (HDR, >1080p, VLC failure).
      if not OwnedSlice and not Remote then
      begin
        if LocalVLCFrame(Request,Stop,Pixels,ErrorText) then
        begin
          if not Stop() and ReadSeekPreviewFileIdentity(Source,KeyAfter) and (KeyAfter=KeyBefore) then
          begin Frame.Pixels:=Pixels;Frame.Status:='ready_local_vlc';Result:=True;end;
          Exit;
        end;
        if Stop() then Exit;
      end;
      if Request.Film and Remote and Request.NetworkDecodeAllowed and Assigned(Request.AcquireNetworkLease) then
      begin
        if GetTickCount64<FilmRestUntil then begin Frame.Status:='preview_film_rest';Exit;end;
        var Cut:=0;if Assigned(Request.Drops) then Cut:=Request.Drops();
        var Opened:=Warm.Player=nil;
        NetworkLease:=Warm.Lease;if NetworkLease=nil then NetworkLease:=Request.AcquireNetworkLease();
        if NetworkLease=nil then begin Frame.Status:='preview_provider_connection_limit';Exit;end;
        if FilmPath<>Request.MediaPath then FilmTrouble:=0;
        Result:=LocalVLCFrame(Request,Stop,Pixels,ErrorText);
        if Warm.Player<>nil then Warm.Lease:=NetworkLease;
        if Result then begin Frame.Pixels:=Pixels;Frame.Status:='ready_film';end
        else Frame.Status:='preview_film_'+ErrorText;
        // A server that answers with nothing, or cuts the film each time a
        // picture is asked for, is left alone for a while.
        if Result and (not Opened or not Assigned(Request.Drops) or (Request.Drops()=Cut)) then FilmTrouble:=0
        else if Opened and (ErrorText<>'cancelled') and (ErrorText<>'yield') then Inc(FilmTrouble);
        if FilmTrouble>=5 then begin FilmTrouble:=0;FilmRestUntil:=GetTickCount64+10*60*1000;ReleaseIdleSeekPreviewDecoder(1);end;
        if Result or not StartsText('gate',ErrorText) then Exit;
      end;
      if not ResolveMediaToolRuntime(Runtime,ErrorText) then
      begin
        if not OwnedSlice and not Remote then
        begin
          if LocalVLCFrame(Request,Stop,Pixels,ErrorText) then
          begin
            if not Stop() and ReadSeekPreviewFileIdentity(Source,KeyAfter) and (KeyAfter=KeyBefore) then
            begin Frame.Pixels:=Pixels;Frame.Status:='ready_local_vlc';Result:=True;end;
          end
          else Frame.Status:='preview_local_vlc_'+ErrorText;
        end
        else if Remote and not Request.IsLive and Request.NetworkDecodeAllowed and
          Assigned(Request.AcquireNetworkLease) then
        begin
          NetworkLease:=Request.AcquireNetworkLease();
          if NetworkLease=nil then Frame.Status:='preview_provider_connection_limit'
          else if not Stop() and LocalVLCFrame(Request,Stop,Pixels,ErrorText) and not Stop() then
          begin Frame.Pixels:=Pixels;Frame.Status:='ready_remote_vlc';Result:=True;end
          else Frame.Status:='preview_remote_vlc_'+ErrorText;
        end
        else Frame.Status:='preview_tools_required';
        Exit;
      end;
      Protocols:='file,pipe';
      if Remote then
      begin
        if Request.IsLive or not Request.NetworkDecodeAllowed or
          not Assigned(Request.AcquireNetworkLease) then begin Frame.Status:='preview_extra_connection_not_allowed';Exit;end;
        NetworkLease:=Request.AcquireNetworkLease();
        if NetworkLease=nil then begin Frame.Status:='preview_provider_connection_limit';Exit;end;
        if not StartSeekPreviewRangeBridge(Request,BaseStop,Bridge,ErrorText) then
        begin Frame.Status:=ErrorText;Exit;end;
        Source:=Bridge.URL;Protocols:='http,tcp';
      end;
      if Stop() or not PreviewProbe(Runtime,Source,Protocols,Stop,Info) or
        not Info.FirstPlayableVideo(Video) or (Video.Width<2) or (Video.Height<2) or
        (Video.Width>4096) or (Video.Height>4096) or
        (Int64(Video.Width)*Video.Height>Int64(4096)*2160) or (Video.Rotation mod 90<>0) then
      begin Frame.Status:='preview_video_not_eligible';Exit;end;
      if not OwnedSlice and ((Info.DurationMS<=0) or (PositionMS>=Info.DurationMS)) then
      begin Frame.Status:='preview_outside_duration';Exit;end;
      // -ss before input is relative to the container start. FFmpeg's default
      // accurate seek discards keyframe preroll and handles B-frames/VFR. Never
      // add Info.StartMS again, which shifts non-zero-start files twice.
      Filter:='';
      if Video.IsHDR then
      begin
        if not BuildHDRSDRFilter(Video,480,0,ColorFilter,ErrorText,Peak) then
        begin Frame.Status:='preview_hdr_metadata_required';Exit;end;
        Filter:=ColorFilter+',';
      end;
      // Aspect fit is done without the optional pad filter (not present in the
      // existing small media bundle). Decode at the fitted dimensions, then
      // letterbox into the fixed BGRA card in Pascal.
      var SAR:=MediaToolRational(StringReplace(Video.SampleAspectRatio,':','/',[]));
      var Width,Height:Integer;
      FitPreviewDimensions(Video.Width,Video.Height,SAR,Video.Rotation,Width,Height);
      var Expected:=Width*Height*4;
      Filter:=Filter+'scale='+IntToStr(Width)+':'+IntToStr(Height)+':flags=fast_bilinear,format=bgra';
      TransportSeek:=SameText(Info.FormatName,'mpegts') or OwnedSlice;
      if TransportSeek then
      begin
        var FPS:=MediaToolRational(Video.AverageFrameRate);
        var Tolerance:=750.0;if FPS>0 then Tolerance:=EnsureRange(1500/FPS,750.0,5000.0);
        Filter:='select=between(t\,'+FormatFloat('0.000',(Info.StartMS+PositionMS)/1000,TFormatSettings.Invariant)+
          '\,'+FormatFloat('0.000',(Info.StartMS+PositionMS+Tolerance)/1000,TFormatSettings.Invariant)+'),'+Filter;
      end;
      SetLength(Pixels,Expected);Count:=0;
      Options:=DefaultMediaToolRunOptions(5000);Options.MemoryLimitMB:=384;Options.ProcessLimit:=1;
      if Request.LowResource then Options.MemoryLimitMB:=256;
      Options.StreamLimitBytes:=Expected;Options.MaximumOutputBytes:=16384;
      Options.StdoutSink:=procedure(const Data:TBytes;Bytes:Integer)
        begin
          if Stop() or (Bytes<0) or (Count>Expected-Bytes) then raise EAbort.Create('preview_cancelled_or_frame_limit');
          if Bytes>0 then Move(Data[0],Pixels[Count],Bytes);Inc(Count,Bytes);
        end;
      var Arguments:TArray<string>:=TArray<string>.Create('-nostdin','-hide_banner','-loglevel','error',
        '-protocol_whitelist',Protocols,'-format_whitelist',PreviewFormats,'-probesize','2097152',
        '-analyzeduration','2000000','-threads','1');
      if Remote then Arguments:=Arguments+['-http_proxy',''];
      if TransportSeek then
        Arguments:=Arguments+['-copyts','-noaccurate_seek','-ss',
          FormatFloat('0.000',Max(Int64(0),PositionMS-8000)/1000,TFormatSettings.Invariant)]
      else Arguments:=Arguments+['-ss',FormatFloat('0.000',PositionMS/1000,TFormatSettings.Invariant)];
      Arguments:=Arguments+['-i',Source,
        '-map','0:'+IntToStr(Video.Index),'-an','-sn','-dn','-threads','1','-filter_threads','1',
        '-vf',Filter,'-frames:v','1','-vsync','0','-f','rawvideo','pipe:1'];
      if not RunMediaToolProcess(Runtime.FFmpegPath,Arguments,'',Options,Stop,nil,Run) or
        (Count<>Expected) or Stop() then begin Frame.Status:='preview_frame_not_available';Exit;end;
      if OwnedSlice and not Input.StillValid then
      begin Frame.Status:='preview_window_expired';Exit;end;
      if not Remote and (not ReadSeekPreviewFileIdentity(Source,KeyAfter) or (KeyAfter<>KeyBefore)) then
      begin Frame.Status:='preview_source_changed';Exit;end;
      SetLength(Frame.Pixels,FrameBytes);FillChar(Frame.Pixels[0],FrameBytes,0);
      for var I:=0 to SeekPreviewWidth*SeekPreviewHeight-1 do Frame.Pixels[I*4+3]:=255;
      var Left:=(SeekPreviewWidth-Width) div 2;var Top:=(SeekPreviewHeight-Height) div 2;
      for var Row:=0 to Height-1 do
        Move(Pixels[Row*Width*4],Frame.Pixels[((Top+Row)*SeekPreviewWidth+Left)*4],Width*4);
      for var I:=0 to SeekPreviewWidth*SeekPreviewHeight-1 do Frame.Pixels[I*4+3]:=255;
      Frame.Status:='ready_decoded';Result:=True;
    except Frame.Pixels:=nil;Frame.Status:='preview_worker_failed';Result:=False;end;
  finally
    // Destroy/join proxy and child before releasing the provider-account lease.
    // Input keeps a ring snapshot alive until ffprobe/FFmpeg have both joined.
    Bridge:=nil;Input:=nil;NetworkLease:=nil;Work:=nil;Stop:=nil;BaseStop:=nil;
    if not Result then Frame.Pixels:=nil;
  end;
end;

initialization
  WarmGuard:=TCriticalSection.Create;
finalization
  ReleaseWarmPreview;
  FilmBridge:=nil;
  WarmGuard.Free;
end.
