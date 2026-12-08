unit IPTVMultiview;

interface

uses System.SysUtils, Winapi.Windows, LibVLC;

type
  TMultiviewTile = record
    Active,Closing,Audible,StatsValid:Boolean;
    MediaTimeMS,DecodedVideo,DisplayedPictures,LostPictures:Int64;
    Width,Height:Cardinal;
    FrameRate:Double;
    SourceKey,ItemKey,ReasonCode:string;
    State:libvlc_state_t;
  end;
  // Controller-thread API. OpenTile does not resolve provider links: the caller
  // resolves/revalidates policy asynchronously before supplying an exact URL.
  // Keep the tile HWNDs alive until IsIdle after CloseAll. Native stop/release is
  // performed on a bounded worker per occupied slot, never on the UI thread.
  IIPTVMultiviewRuntime = interface
    ['{90C2D130-5AAD-4F62-BDD5-5D72F3966AA7}']
    function OpenTile(Index:Integer;Window:HWND;const SourceKey,ItemKey,URL:string;
      const Options:TArray<string>;out ReasonCode:string):Boolean;
    procedure CloseTile(Index:Integer);
    procedure CloseAll;
    procedure SelectAudio(Index:Integer);
    function Snapshot:TArray<TMultiviewTile>;
    function IsIdle:Boolean;
    function Capacity:Integer;
  end;

// Two tiles by default. Four must be explicitly requested on an appropriate
// device; there is no background multiview player and no extra decoding engine.
function NewIPTVMultiview(Instance:Plibvlc_instance_t;MaximumTiles:Integer=2):IIPTVMultiviewRuntime;

implementation

uses System.Classes, System.SyncObjs, System.StrUtils, System.RegularExpressions,
  IPTVPlaybackCore, IPTVCatalogSupport;

type
  TPlayerStop=procedure(Player:Plibvlc_media_player_t);cdecl;
  TPlayerRelease=procedure(Player:Plibvlc_media_player_t);cdecl;
  TMediaRelease=procedure(Media:Plibvlc_media_t);cdecl;
  TInstanceRelease=procedure(Instance:Plibvlc_instance_t);cdecl;
  TPlayerMute=procedure(Player:Plibvlc_media_player_t;Mute:Integer);cdecl;
  TPlayerState=function(Player:Plibvlc_media_player_t):libvlc_state_t;cdecl;
  TMediaStats=function(Media:Plibvlc_media_t;Stats:PLibVLCMediaStats):Integer;cdecl;
  TPlayerTime=function(Player:Plibvlc_media_player_t):Int64;cdecl;
  TPlayerSize=function(Player:Plibvlc_media_player_t;Track:Cardinal;Width,Height:PCardinal):Integer;cdecl;
  TMultiviewSlot=record
    Player:Plibvlc_media_player_t;
    Media:Plibvlc_media_t;
    Lease:IIPTVConnectionLease;
    Info:TMultiviewTile;
  end;
  TMultiviewRuntime=class(TInterfacedObject,IIPTVMultiviewRuntime)
  private
    FInstance:Plibvlc_instance_t;
    FModule:HMODULE;
    FLock:TCriticalSection;
    FSlots:TArray<TMultiviewSlot>;
    FOwner:string;
    FAudio:Integer;
    FStop:TPlayerStop;
    FReleasePlayer:TPlayerRelease;
    FReleaseMedia:TMediaRelease;
    FReleaseInstance:TInstanceRelease;
    FMute:TPlayerMute;
    FState:TPlayerState;
    FSize:TPlayerSize;
    FStats:TMediaStats;
    FTime:TPlayerTime;
  public
    constructor Create(Instance:Plibvlc_instance_t;MaximumTiles:Integer);
    destructor Destroy;override;
    function OpenTile(Index:Integer;Window:HWND;const SourceKey,ItemKey,URL:string;
      const Options:TArray<string>;out ReasonCode:string):Boolean;
    procedure CloseTile(Index:Integer);
    procedure CloseAll;
    procedure SelectAudio(Index:Integer);
    function Snapshot:TArray<TMultiviewTile>;
    function IsIdle:Boolean;
    function Capacity:Integer;
  end;

constructor TMultiviewRuntime.Create(Instance:Plibvlc_instance_t;MaximumTiles:Integer);
begin
  inherited Create;FAudio:=-1;FLock:=TCriticalSection.Create;
  if not (MaximumTiles in [2,4]) then raise EArgumentException.Create('Multiview supports two or four slots.');
  if (Instance=nil) or not Assigned(libvlc_media_new_location) or
    not Assigned(libvlc_media_player_new) or not Assigned(libvlc_media_player_set_media) or
    not Assigned(libvlc_media_player_set_hwnd) or not Assigned(libvlc_media_player_play) or
    not Assigned(libvlc_media_player_stop) or not Assigned(libvlc_media_player_release) or
    not Assigned(libvlc_media_release) or not Assigned(libvlc_audio_set_mute) or
    not Assigned(libvlc_media_player_get_state) or not Assigned(libvlc_video_get_size) or not Assigned(libvlc_retain) or not Assigned(libvlc_release) then
    raise EInvalidOpException.Create('The loaded LibVLC runtime does not support multiview.');
  FModule:=PinLibVLCModule;if FModule=0 then raise EInvalidOpException.Create('LibVLC could not be retained.');
  FStop:=libvlc_media_player_stop;FReleasePlayer:=libvlc_media_player_release;
  FReleaseMedia:=libvlc_media_release;FReleaseInstance:=libvlc_release;
  FMute:=libvlc_audio_set_mute;FState:=libvlc_media_player_get_state;FSize:=libvlc_video_get_size;
  FStats:=libvlc_media_get_stats; FTime:=libvlc_media_player_get_time;
  libvlc_retain(Instance);FInstance:=Instance;
  SetLength(FSlots,MaximumTiles);FOwner:='multiview-'+TGUID.NewGuid.ToString;
end;

destructor TMultiviewRuntime.Destroy;
begin
  // Defensive fallback for a caller that ignored CloseAll/IsIdle. Normal UI
  // teardown always closes asynchronously before releasing this interface.
  for var Slot in FSlots do
  begin
    if Slot.Player<>nil then begin FStop(Slot.Player);FReleasePlayer(Slot.Player);end;
    if Slot.Media<>nil then FReleaseMedia(Slot.Media);
  end;
  FSlots:=nil;
  if (FInstance<>nil) and Assigned(FReleaseInstance) then FReleaseInstance(FInstance);
  if FModule<>0 then FreeLibrary(FModule);
  FLock.Free;inherited;
end;

function TMultiviewRuntime.OpenTile(Index:Integer;Window:HWND;const SourceKey,ItemKey,URL:string;
  const Options:TArray<string>;out ReasonCode:string):Boolean;
var Lease:IIPTVConnectionLease;Media:Plibvlc_media_t;Player:Plibvlc_media_player_t;
  procedure AddOption(const Text:string);
  begin var Encoded:=UTF8String(Text);libvlc_media_add_option(Media,PAnsiChar(Encoded));end;
begin
  Result:=False;ReasonCode:='multiview-invalid-source';Media:=nil;Player:=nil;
  if (Index<0) or (Index>=Length(FSlots)) or (Window=0) or not IsWindow(Window) or
    (SourceKey='') or (Length(SourceKey)>256) or (ItemKey='') or (Length(ItemKey)>2048) or
    not IsHTTPReference(URL) or (Length(URL)>16384) or (Length(Options)>16) then Exit;
  FLock.Enter;
  try
    if FSlots[Index].Info.Active or FSlots[Index].Info.Closing then
    begin ReasonCode:='multiview-slot-in-use';Exit;end;
    // A unique owner is essential: same-owner re-acquisition in the global
    // lease registry is for replacing ONE stream, not opening another tile.
    Lease:=TryAcquireIPTVConnection(SourceKey,FOwner+'/'+IntToStr(Index));
    if Lease=nil then begin ReasonCode:='source-connection-limit';Exit;end;
    try
      var Address:=UTF8String(URL);Media:=libvlc_media_new_location(FInstance,PAnsiChar(Address));
      if Media=nil then raise EInvalidOpException.Create('Media unavailable');
      AddOption(':network-caching=1000');AddOption(':no-video-title-show');
      AddOption(':no-snapshot-preview');AddOption(':avcodec-hw=any');AddOption(':avcodec-threads=2');
      AddOption(':adaptive-maxwidth=1920');AddOption(':adaptive-maxheight=1080');
      AddOption(':preferred-resolution=720');
      // Only the existing, validated HTTP identity options may cross this
      // boundary. Playlist data can never inject sout, scripts or local paths.
      for var Option in Options do
      begin
        if not (StartsText(':http-user-agent=',Option) or StartsText(':http-referrer=',Option)) then Continue;
        if (Length(Option)>2080) or TRegEx.IsMatch(Option,'[\x00-\x1f\x7f]') then
          raise EArgumentException.Create('Invalid HTTP option');
        AddOption(Option);
      end;
      Player:=libvlc_media_player_new(FInstance);
      if Player=nil then raise EInvalidOpException.Create('Player unavailable');
      libvlc_media_player_set_media(Player,Media);libvlc_media_player_set_hwnd(Player,Pointer(Window));
      FMute(Player,1);
      if libvlc_media_player_play(Player)<>0 then raise EInvalidOpException.Create('Player unavailable');
      FSlots[Index].Player:=Player;FSlots[Index].Media:=Media;FSlots[Index].Lease:=Lease;
      FSlots[Index].Info:=Default(TMultiviewTile);FSlots[Index].Info.Active:=True;
      FSlots[Index].Info.SourceKey:=SourceKey;FSlots[Index].Info.ItemKey:=ItemKey;
      FSlots[Index].Info.State:=libvlc_Opening;
      if FAudio<0 then FAudio:=Index;
      FMute(Player,Ord(FAudio<>Index));Player:=nil;Media:=nil;ReasonCode:='';Result:=True;
    except
      // A play call that fails can still own native resources; preserve the
      // lease/slot for the same asynchronous close path as a playing tile.
      if Player<>nil then
      begin
        FSlots[Index].Player:=Player;FSlots[Index].Media:=Media;FSlots[Index].Lease:=Lease;
        FSlots[Index].Info.Active:=True;Player:=nil;Media:=nil;
      end;
      if Media<>nil then FReleaseMedia(Media);
      ReasonCode:='multiview-open-failed';FSlots[Index].Info.ReasonCode:=ReasonCode;
    end;
  finally FLock.Leave;end;
  if not Result then CloseTile(Index);
end;

procedure TMultiviewRuntime.CloseTile(Index:Integer);
begin
  if (Index<0) or (Index>=Length(FSlots)) then Exit;
  FLock.Enter;
  try
    if not FSlots[Index].Info.Active or FSlots[Index].Info.Closing then Exit;
    var Player:=FSlots[Index].Player;var Media:=FSlots[Index].Media;var Lease:=FSlots[Index].Lease;
    var Keep:IIPTVMultiviewRuntime:=Self;
    FSlots[Index].Info.Active:=False;FSlots[Index].Info.Closing:=True;
    if FAudio=Index then FAudio:=-1;
    FMute(Player,1);
    var Stop:=FStop;var ReleasePlayer:=FReleasePlayer;var ReleaseMedia:=FReleaseMedia;
    var Worker:=TThread.CreateAnonymousThread(
      procedure
      begin
        try
          if Player<>nil then begin Stop(Player);ReleasePlayer(Player);end;
          if Media<>nil then ReleaseMedia(Media);
        finally
          FLock.Enter;
          try
            var Reason:=FSlots[Index].Info.ReasonCode;
            // Drop both account references before publishing an idle slot.
            Lease:=nil;FSlots[Index]:=Default(TMultiviewSlot);FSlots[Index].Info.ReasonCode:=Reason;
          finally FLock.Leave;end;
          Keep:=nil;
        end;
      end);
    try Worker.Start;except
      Worker.Free;FSlots[Index].Info.Closing:=False;FSlots[Index].Info.Active:=True;
      FSlots[Index].Info.ReasonCode:='multiview-close-worker-unavailable';raise;
    end;
  finally FLock.Leave;end;
end;

procedure TMultiviewRuntime.CloseAll;
begin for var I:=0 to High(FSlots) do CloseTile(I);end;
procedure TMultiviewRuntime.SelectAudio(Index:Integer);
begin
  FLock.Enter;
  try
    FAudio:=-1;
    if (Index>=0) and (Index<Length(FSlots)) and FSlots[Index].Info.Active then FAudio:=Index;
    // Mute all first: switching never intentionally mixes two audio streams.
    for var I:=0 to High(FSlots) do if FSlots[I].Info.Active then FMute(FSlots[I].Player,1);
    if FAudio>=0 then FMute(FSlots[FAudio].Player,0);
  finally FLock.Leave;end;
end;
function TMultiviewRuntime.Snapshot:TArray<TMultiviewTile>;
var OverBudget:TArray<Integer>;
begin
  FLock.Enter;
  try
    SetLength(Result,Length(FSlots));
    for var I:=0 to High(FSlots) do
    begin
      if FSlots[I].Info.Active then
      begin
        FSlots[I].Info.State:=FState(FSlots[I].Player);
        FSlots[I].Info.Audible:=FAudio=I;
        FSlots[I].Info.StatsValid:=False;
        if Assigned(FTime) then FSlots[I].Info.MediaTimeMS:=FTime(FSlots[I].Player);
        if Assigned(FStats) and (FSlots[I].Media<>nil) then
        begin
          var Stats:=Default(TLibVLCMediaStats);
          FSlots[I].Info.StatsValid:=FStats(FSlots[I].Media,@Stats)<>0;
          if FSlots[I].Info.StatsValid then
          begin
            FSlots[I].Info.DecodedVideo:=Stats.DecodedVideo;
            FSlots[I].Info.DisplayedPictures:=Stats.DisplayedPictures;
            FSlots[I].Info.LostPictures:=Stats.LostPictures;
          end;
        end;
        if Assigned(libvlc_media_player_get_fps) then
          FSlots[I].Info.FrameRate:=libvlc_media_player_get_fps(FSlots[I].Player);
        FMute(FSlots[I].Player,Ord(FAudio<>I));
        if FSlots[I].Info.State=libvlc_Error then FSlots[I].Info.ReasonCode:='multiview-playback-failed';
        var Width,Height:Cardinal;Width:=0;Height:=0;
        if FSize(FSlots[I].Player,0,@Width,@Height)=0 then
        begin
          FSlots[I].Info.Width:=Width;FSlots[I].Info.Height:=Height;
          // Adaptive selection is advisory when the origin offers only UHD.
          // Enforce the real decoded dimensions as soon as VLC reports them.
          if (Width>1920) or (Height>1080) then
          begin
            FSlots[I].Info.ReasonCode:='multiview-resolution-limit';
            OverBudget:=OverBudget+[I];
          end;
        end;
      end;
      Result[I]:=FSlots[I].Info;
    end;
  finally FLock.Leave;end;
  for var Index in OverBudget do CloseTile(Index);
end;
function TMultiviewRuntime.IsIdle:Boolean;
begin
  Result:=True;FLock.Enter;
  try for var Slot in FSlots do if Slot.Info.Active or Slot.Info.Closing then Exit(False);
  finally FLock.Leave;end;
end;
function TMultiviewRuntime.Capacity:Integer;
begin Result:=Length(FSlots);end;
function NewIPTVMultiview(Instance:Plibvlc_instance_t;MaximumTiles:Integer):IIPTVMultiviewRuntime;
begin Result:=TMultiviewRuntime.Create(Instance,MaximumTiles);end;

end.
