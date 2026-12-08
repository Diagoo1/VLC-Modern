unit IPTVRecordingRuntime;

interface

uses System.SysUtils, Winapi.Windows, LibVLC, IPTVMediaJobs;

type
  // Controller-thread owner of one optional secondary remux recorder. The
  // application keeps Instance alive until Close/Destroy has completed.
  TIPTVRecordingRuntime = class
  private
    FInstance: Plibvlc_instance_t;
    FPlayer: Plibvlc_media_player_t;
    FMedia: Plibvlc_media_t;
    FJobs: IIPTVRecordingJobs;
    FPlan: TRecordingPlan;
    FLastError: string;
    FStartedAt, FLastProgressAt, FLastDiskCheckAt: UInt64;
    FLastSize: Int64;
    FMarkedStarted: Boolean;
    FFileLease: THandle;
    function GetBusy: Boolean;
    function GetActiveID: string;
    procedure ReleasePlayer;
    procedure FinishActive(Success: Boolean; const Reason: string);
  public
    constructor Create(Instance: Plibvlc_instance_t; const Jobs: IIPTVRecordingJobs);
    destructor Destroy; override;
    function Start(const Plan: TRecordingPlan; const URL: string;
      const Options: TArray<string>): Boolean;
    procedure Tick;
    procedure Stop(const ID, Reason: string);
    procedure Close;
    property Busy: Boolean read GetBusy;
    property ActiveID: string read GetActiveID;
    property LastError: string read FLastError;
  end;

implementation

uses System.Classes, System.IOUtils, System.StrUtils,
  System.RegularExpressions, System.Net.URLClient, IPTVCatalogSupport, IPTVMuxProducer;

const ReserveBytes: Int64 = 32*Int64(1024)*1024;
      MaxRecordingBytes: Int64 = 16*Int64(1024)*1024*1024;

function SafeOutput(const P:TRecordingPlan):Boolean;
begin
  Result:=False;
  if not TRegEx.IsMatch(P.ID,'\A[0-9a-fA-F]{64}\z') or
    not TPath.IsPathRooted(P.OutputPath) or not TPath.IsPathRooted(P.Directory) or
    (Length(P.OutputPath)>32700) then Exit;
  for var C in P.OutputPath do
    if (Ord(C)<32) or CharInSet(C,['''','"','{','}']) then Exit;
  Result:=SameText(ExpandFileName(P.OutputPath),
    TPath.Combine(ExpandFileName(P.Directory),'iptv-'+P.ID+'.ts'));
end;

function SafeRecordingURL(const URL:string):Boolean;
begin
  Result:=False;
  if (URL='') or (Length(URL)>16384) or TRegEx.IsMatch(URL,'[\x00-\x20]') then Exit;
  if IsIPTVMuxNetworkSource(URL) then Exit(True);
  try
    var U:=TURI.Create(URL);
    Result:=(SameText(U.Scheme,'http') or SameText(U.Scheme,'https')) and
      (U.Host<>'') and (U.UserName='') and (U.Password='');
  except Result:=False;end;
end;

procedure AddOption(Media:Plibvlc_media_t;const Value:string);
begin
  var Text:=UTF8String(Value);
  libvlc_media_add_option(Media,PAnsiChar(Text));
end;

constructor TIPTVRecordingRuntime.Create(Instance:Plibvlc_instance_t;const Jobs:IIPTVRecordingJobs);
begin
  inherited Create;FInstance:=Instance;FJobs:=Jobs;FFileLease:=INVALID_HANDLE_VALUE;
end;

destructor TIPTVRecordingRuntime.Destroy;
begin Close;FJobs:=nil;inherited;end;

function TIPTVRecordingRuntime.GetBusy:Boolean;
begin Result:=FPlayer<>nil;end;
function TIPTVRecordingRuntime.GetActiveID:string;
begin Result:=FPlan.ID;end;

procedure TIPTVRecordingRuntime.ReleasePlayer;
begin
  // This order flushes the sout mux/file before a job checks its TS output.
  if FPlayer<>nil then
  begin
    if Assigned(libvlc_media_player_stop) then libvlc_media_player_stop(FPlayer);
    if Assigned(libvlc_media_player_release) then libvlc_media_player_release(FPlayer);
    FPlayer:=nil;
  end;
  if FMedia<>nil then
  begin
    if Assigned(libvlc_media_release) then libvlc_media_release(FMedia);
    FMedia:=nil;
  end;
  if FFileLease<>INVALID_HANDLE_VALUE then
  begin CloseHandle(FFileLease);FFileLease:=INVALID_HANDLE_VALUE;end;
end;

procedure TIPTVRecordingRuntime.FinishActive(Success:Boolean;const Reason:string);
begin
  var ID:=FPlan.ID;
  ReleasePlayer;
  FPlan:=Default(TRecordingPlan);FMarkedStarted:=False;
  FStartedAt:=0;FLastProgressAt:=0;FLastDiskCheckAt:=0;FLastSize:=0;
  if (FJobs<>nil) and (ID<>'') then FJobs.Finish(ID,Success,Reason);
end;

function TIPTVRecordingRuntime.Start(const Plan:TRecordingPlan;const URL:string;
  const Options:TArray<string>):Boolean;
begin
  Result:=False;FLastError:='';
  if Busy then begin FLastError:='recorder-busy';Exit;end;
  if (FInstance=nil) or (FJobs=nil) or not Assigned(libvlc_media_new_location) or
    not Assigned(libvlc_media_add_option) or not Assigned(libvlc_media_player_new_from_media) or
    not Assigned(libvlc_media_player_play) or not Assigned(libvlc_media_player_get_state) or
    not Assigned(libvlc_media_player_stop) or not Assigned(libvlc_media_player_release) or
    not Assigned(libvlc_media_release) then
  begin FLastError:='recorder-unavailable';Exit;end;
  if not Plan.Authorized or not SafeOutput(Plan) or not SafeRecordingURL(URL) then
  begin FLastError:='invalid-recording-input';Exit;end;
  var Current:=False;
  for var Row in FJobs.Snapshot do
    if (Row.Plan.ID=Plan.ID) and (Row.State=rsStarting) and Row.Plan.Authorized and
      (Row.Plan.SourceKey=Plan.SourceKey) and (Row.Plan.ItemKey=Plan.ItemKey) and
      SameText(Row.Plan.OutputPath,Plan.OutputPath) then begin Current:=True;Break;end;
  if not Current then begin FLastError:='stale-recording-request';Exit;end;
  try
    try
    TDirectory.CreateDirectory(Plan.Directory);
    FFileLease:=CreateFile(PChar(Plan.OutputPath+'.lock'),GENERIC_READ or GENERIC_WRITE,
      FILE_SHARE_READ,nil,OPEN_ALWAYS,FILE_ATTRIBUTE_NORMAL,0);
    if FFileLease=INVALID_HANDLE_VALUE then
    begin FLastError:='recording-file-busy';Exit;end;
    if TFile.Exists(Plan.OutputPath) then
    begin FLastError:='recording-file-exists';Exit;end;
    var Available,Total:Int64;
    if not GetDiskFreeSpaceEx(PChar(Plan.Directory),Available,Total,nil) or
      (Available<ReserveBytes*2) then begin FLastError:='recording-storage-low';Exit;end;
    var Address:=UTF8String(URL);
    FMedia:=libvlc_media_new_location(FInstance,PAnsiChar(Address));
    if FMedia=nil then begin FLastError:='recording-media-failed';Exit;end;
    var Path:=StringReplace(Plan.OutputPath,'\','/',[rfReplaceAll]);
    AddOption(FMedia,':sout=#std{access=file,mux=ts,dst="'+Path+'"}');
    AddOption(FMedia,':sout-all');
    AddOption(FMedia,':network-caching=1500');
    var Agent:='';var Referrer:='';
    for var Option in Options do
      if StartsStr(':http-user-agent=',Option) then Agent:=Copy(Option,18,MaxInt)
      else if StartsStr(':http-referrer=',Option) then Referrer:=Copy(Option,16,MaxInt);
    for var Option in PlaylistPlaybackOptions(Agent,Referrer) do AddOption(FMedia,Option);
    FPlayer:=libvlc_media_player_new_from_media(FMedia);
    if FPlayer=nil then begin FLastError:='recording-player-failed';Exit;end;
    if libvlc_media_player_play(FPlayer)<>0 then begin FLastError:='recording-play-failed';Exit;end;
    FPlan:=Plan;FStartedAt:=GetTickCount64;FLastProgressAt:=FStartedAt;
    FLastDiskCheckAt:=0;FLastSize:=0;FMarkedStarted:=False;Result:=True;
    except FLastError:='recording-start-failed';end;
  finally
    if not Result then ReleasePlayer;
  end;
end;

procedure TIPTVRecordingRuntime.Tick;
begin
  if not Busy then Exit;
  var NowTick:=GetTickCount64;
  var State:=libvlc_media_player_get_state(FPlayer);
  if State in [libvlc_Error,libvlc_Ended,libvlc_Stopped] then
  begin FinishActive(False,'recording-source-ended');Exit;end;
  if State=libvlc_Playing then
  begin
    if not FMarkedStarted then
    begin
      if not FJobs.MarkStarted(FPlan.ID) then
      begin FinishActive(False,'stale-recording-request');Exit;end;
      FMarkedStarted:=True;
    end;
  end
  else if not FMarkedStarted and (NowTick-FStartedAt>=30000) then
  begin FinishActive(False,'recording-open-timeout');Exit;end;
  try
    var Size:Int64:=0;
    if TFile.Exists(FPlan.OutputPath) then Size:=TFile.GetSize(FPlan.OutputPath);
    if Size<>FLastSize then begin FLastProgressAt:=NowTick;FLastSize:=Size;end;
    if Size>=MaxRecordingBytes then
    begin FinishActive(False,'recording-size-limit');Exit;end;
    if (NowTick-FLastProgressAt>=30000) and FMarkedStarted then
    begin FinishActive(False,'recording-output-stalled');Exit;end;
    if (FLastDiskCheckAt=0) or (NowTick-FLastDiskCheckAt>=5000) then
    begin
      FLastDiskCheckAt:=NowTick;
      var Available,Total:Int64;
      if not GetDiskFreeSpaceEx(PChar(FPlan.Directory),Available,Total,nil) or
        (Available<ReserveBytes) then FinishActive(False,'recording-storage-low');
    end;
  except FinishActive(False,'recording-storage-failed');end;
end;

procedure TIPTVRecordingRuntime.Stop(const ID,Reason:string);
begin
  if (ID='') or (ID<>FPlan.ID) then
  begin
    // A start can be cancelled while its resolver is still queued. Releasing
    // the job also makes a late Start fail the live-state check above.
    if (FJobs<>nil) and (ID<>'') then FJobs.Finish(ID,False,Reason);
    Exit;
  end;
  FinishActive((Reason='scheduled-end') and FMarkedStarted,Reason);
end;

procedure TIPTVRecordingRuntime.Close;
begin
  if FPlan.ID<>'' then FinishActive(False,'application-closed') else ReleasePlayer;
end;

end.
