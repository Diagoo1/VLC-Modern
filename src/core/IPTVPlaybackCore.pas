unit IPTVPlaybackCore;

interface

uses System.SysUtils;

type
  IIPTVConnectionLease = interface
    ['{7C4BC7FC-C0EA-45E3-9883-DFDE8F93C529}']
    function SourceKey: string;
    function OwnerKey: string;
  end;
  TIPTVPlaybackState = (psIdle, psOpening, psBuffering, psPlaying, psPaused,
    psStopped, psEnded, psError);
  TPlaybackSample = record
    Tick: UInt64;
    State: TIPTVPlaybackState;
    PositionMS, DurationMS, ReadBytes, DecodedVideo, DecodedAudio,
      DisplayedFrames, LostFrames, DemuxBytes: Int64;
    StatsAvailable, VideoExpected: Boolean;
  end;
  TRecoveryAction = (raNone, raWait, raRetry, raRefreshLink, raOfferAlternative, raStop);
  TRecoveryDecision = record
    Action: TRecoveryAction;
    Attempt: Integer;
    DelayMS, NetworkCachingMS: Cardinal;
    ReasonCode: string;
  end;
  // Owned and sampled by the playback controller's thread; no timers, callbacks
  // or player pointers are owned by this state machine.
  TPlaybackRecovery = class
  private
    FSource, FItem, FReason: string;
    FActive, FLive, FFreshLink, FWaiting, FExhausted: Boolean;
    FStartedAt, FLastSampleAt, FActivityAt, FVideoAt, FRetryAt, FStableSince: UInt64;
    FLast: TPlaybackSample;
    FAttempts, FStalls: Integer;
    FCacheMS: Cardinal;
    FEvents: TArray<string>;
    procedure Event(const Code: string; Tick: UInt64);
  public
    procedure StartSession(const SourceKey, ItemKey: string; IsLive, NeedsFreshLink: Boolean; Tick: UInt64 = 0);
    procedure NotifyRestarted(Tick: UInt64 = 0);
    procedure StopSession;
    function Observe(const Sample: TPlaybackSample): TRecoveryDecision;
    function DiagnosticsJSON: string;
    property NetworkCachingMS: Cardinal read FCacheMS;
  end;

// Leases count streams, not metadata HTTP requests. Same owner re-acquisition
// references the same slot, allowing a controller to replace a handle safely.
procedure SetIPTVConnectionLimit(const SourceKey: string; Limit: Integer);
// Alias only the connection budget, never the catalog, policy or favorites
// identity. AccountIdentity is a provider/endpoint/account hash, not a secret.
function BindIPTVConnectionAccount(const SourceKey,AccountIdentity:string):Boolean;
function IPTVConnectionAccountIdentity(const SourceKey:string):string;
function IPTVConnectionLimit(const SourceKey: string): Integer;
{$IFDEF QA_HOOK}function QAIPTVLimitState(const SourceKey: string): string;{$ENDIF}
function IPTVConnectionsInUse(const SourceKey: string): Integer;
function TryAcquireIPTVConnection(const SourceKey, OwnerKey: string;
  Limit: Integer = 0): IIPTVConnectionLease;
// Remove URL paths, credentials, query strings and common secret assignments.
function RedactIPTVDiagnostic(const Text: string): string;

implementation

uses Winapi.Windows, System.SyncObjs, System.Generics.Collections,
  System.Math, System.Hash, System.JSON, System.RegularExpressions, IPTVAccountBudget;

const MaxAttempts=6; StableMS=30000; StallMS=20000; VideoStallMS=30000; OpenTimeoutMS=25000;

type
  TConnectionEntry = class
    Source, Owner: string;
    References: Integer;
    ProcessSlot:THandle;
    ProcessSlotIndex:Integer;
    destructor Destroy;override;
  end;
  TConnectionLease = class(TInterfacedObject, IIPTVConnectionLease)
  private
    FKey, FSource, FOwner: string;
  public
    constructor Create(const Key, Source, Owner: string);
    destructor Destroy; override;
    function SourceKey: string;
    function OwnerKey: string;
  end;

var LeaseLock: TCriticalSection;
    Leases: TObjectDictionary<string,TConnectionEntry>;
    Limits: TDictionary<string,Integer>;
    Accounts: TDictionary<string,string>;

function LeaseKey(const Source,Owner:string):string;
begin Result := THashSHA2.GetHashString(Source+#0+Owner); end;
destructor TConnectionEntry.Destroy;
begin
  if (ProcessSlot<>0) and (ProcessSlot<>INVALID_HANDLE_VALUE) then CloseHandle(ProcessSlot);
  inherited;
end;
constructor TConnectionLease.Create(const Key, Source, Owner:string);
begin inherited Create; FKey:=Key;FSource:=Source;FOwner:=Owner; end;
destructor TConnectionLease.Destroy;
begin
  LeaseLock.Enter;
  try
    var Entry:TConnectionEntry;
    if Leases.TryGetValue(FKey,Entry) then
    begin
      Dec(Entry.References);
      if Entry.References<=0 then Leases.Remove(FKey);
    end;
  finally LeaseLock.Leave; end;
  inherited;
end;
function TConnectionLease.SourceKey:string;
begin Result:=FSource; end;
function TConnectionLease.OwnerKey:string;
begin Result:=FOwner; end;

function BudgetKey(const Source:string):string;
begin
  if not Accounts.TryGetValue(Source,Result) then Result:='source:'+Source;
end;

function LoadAccountAlias(const Source:string):Boolean;
begin
  Result:=True;
  if Accounts.ContainsKey(Source) then Exit;
  if Accounts.Count>=256 then Exit(False);
  var Account:string;
  if not ReadKnownIPTVAccountAlias(Source,Account) then Exit(False);
  if Account<>'' then
  begin
    // Same invariant as explicit binding: never re-key a running old handle.
    for var Active in Leases.Values do if Active.Source=Source then Exit(False);
    Accounts.AddOrSetValue(Source,'account:'+Account);
  end;
end;

function EffectiveLimit(const Source:string):Integer;
begin
  Result:=8;var Found:=False;var Account:=BudgetKey(Source);
  for var Pair in Limits do
    if BudgetKey(Pair.Key)=Account then
    begin Result:=Min(Result,Pair.Value);Found:=True;end;
  if not Found then Result:=1;
end;

function BindIPTVConnectionAccount(const SourceKey,AccountIdentity:string):Boolean;
begin
  Result:=False;
  if (SourceKey='') or (Length(SourceKey)>256) or
    not TRegEx.IsMatch(AccountIdentity,'\A[0-9a-f]{64}\z') then Exit;
  LeaseLock.Enter;
  try
    if not LoadAccountAlias(SourceKey) then Exit;
    var Previous:string;
    if Accounts.TryGetValue(SourceKey,Previous) then
    begin
      if Previous='account:'+AccountIdentity then Exit(True);
      Exit; // A source/account alias is immutable across processes.
    end
    else if Accounts.Count>=256 then Exit;
    // Existing handles were locked under the old key. Do not move those
    // handles out of the cross-process budget halfway through playback.
    if not Accounts.ContainsKey(SourceKey) then
      for var Active in Leases.Values do if Active.Source=SourceKey then Exit;
    if not PersistIPTVAccountAlias(SourceKey,AccountIdentity) then Exit;
    Accounts.AddOrSetValue(SourceKey,'account:'+AccountIdentity);Result:=True;
  finally LeaseLock.Leave;end;
end;

function IPTVConnectionAccountIdentity(const SourceKey:string):string;
begin
  Result:='';LeaseLock.Enter;
  try
    if not LoadAccountAlias(SourceKey) then Exit;
    var Value:string;
    if Accounts.TryGetValue(SourceKey,Value) then Result:=Copy(Value,Length('account:')+1,MaxInt);
  finally LeaseLock.Leave;end;
end;

procedure SetIPTVConnectionLimit(const SourceKey:string;Limit:Integer);
begin
  if (SourceKey='') or (Length(SourceKey)>256) then Exit;
  LeaseLock.Enter;
  try
    if (Limits.Count<256) or Limits.ContainsKey(SourceKey) then
    begin
      Limit:=EnsureRange(Limit,1,8);
      // Per-source settings may be updated; all account aliases use the
      // minimum known source limit in every process. Never raise silently if
      // persisting a new shared allowance failed.
      if not PersistIPTVSourceConnectionLimit(SourceKey,Limit) then Limit:=1;
      Limits.AddOrSetValue(SourceKey,Limit);
      var Account:=BudgetKey(SourceKey);
      for var Active in Leases.Values do
        if BudgetKey(Active.Source)=Account then
          UpdateIPTVAccountSlotLimit(Active.ProcessSlot,Active.ProcessSlotIndex,EffectiveLimit(Active.Source));
    end;
  finally LeaseLock.Leave; end;
end;

function IPTVConnectionLimit(const SourceKey:string):Integer;
begin
  LeaseLock.Enter;
  try Result:=EffectiveLimit(SourceKey);
  finally LeaseLock.Leave; end;
end;

{$IFDEF QA_HOOK}
function QAIPTVLimitState(const SourceKey: string): string;
begin
  LeaseLock.Enter;
  try
    Result:=Format('pid=%d limits=%d accounts=%d bk#=%d',[GetCurrentProcessId,Limits.Count,Accounts.Count,BudgetKey(SourceKey).GetHashCode]);
    for var Pair in Limits do Result:=Result+Format(' [%d:%d bk#=%d]',[Pair.Key.GetHashCode,Pair.Value,BudgetKey(Pair.Key).GetHashCode]);
  finally LeaseLock.Leave;end;
end;
{$ENDIF}
function IPTVConnectionsInUse(const SourceKey:string):Integer;
begin
  Result:=0;
  LeaseLock.Enter;
  try
    var Account:=BudgetKey(SourceKey);
    for var Entry in Leases.Values do if BudgetKey(Entry.Source)=Account then Inc(Result);
  finally LeaseLock.Leave; end;
end;

function TryAcquireIPTVConnection(const SourceKey,OwnerKey:string;Limit:Integer):IIPTVConnectionLease;
begin
  Result:=nil;
  if (SourceKey='') or (OwnerKey='') or (Length(SourceKey)>256) or (Length(OwnerKey)>512) then Exit;
  var Key:=LeaseKey(SourceKey,OwnerKey);
  LeaseLock.Enter;
  try
    if not LoadAccountAlias(SourceKey) then Exit;
    var Entry:TConnectionEntry;
    if Leases.TryGetValue(Key,Entry) then
    begin
      Inc(Entry.References);
      try Result:=TConnectionLease.Create(Key,SourceKey,OwnerKey);
      except Dec(Entry.References); raise; end;
      Exit;
    end;
    var Configured:Integer;
    Configured:=EffectiveLimit(SourceKey);
    if Limit<=0 then Limit:=Configured else Limit:=Min(Limit,Configured);
    Limit:=EnsureRange(Limit,1,8);
    var Count:=0;
    var Account:=BudgetKey(SourceKey);
    for var Active in Leases.Values do if BudgetKey(Active.Source)=Account then Inc(Count);
    if (Count>=Limit) or (Leases.Count>=256) then Exit;
    var SlotIndex:Integer;var Slot:=AcquireIPTVAccountSlot(Account,Limit,SlotIndex);
    if Slot=INVALID_HANDLE_VALUE then Exit;
    try Entry:=TConnectionEntry.Create;except CloseHandle(Slot);raise;end;
    Entry.Source:=SourceKey;Entry.Owner:=OwnerKey;Entry.References:=1;
    Entry.ProcessSlot:=Slot;Entry.ProcessSlotIndex:=SlotIndex;
    try Leases.Add(Key,Entry);except Entry.Free;raise;end;
    try Result:=TConnectionLease.Create(Key,SourceKey,OwnerKey);
    except Leases.Remove(Key); raise; end;
  finally LeaseLock.Leave; end;
end;

function RedactIPTVDiagnostic(const Text:string):string;
begin
  Result:=Copy(Text,1,2048);
  Result:=TRegEx.Replace(Result,'(?i)https?://[^\s"<>]+','[network-url]');
  Result:=TRegEx.Replace(Result,'(?im)(authorization|proxy-authorization|cookie|set-cookie)\s*[:=][^\r\n]*','$1=[redacted]');
  Result:=TRegEx.Replace(Result,'(?i)("?(?:password|passwd|token|access_token|refresh_token|api_key|secret|mac|username)"?\s*[:=]\s*)(?:"[^"]*"|[^\s,;]+)','$1[redacted]');
  Result:=TRegEx.Replace(Result,'[\x00-\x08\x0b\x0c\x0e-\x1f]','');
end;

procedure TPlaybackRecovery.Event(const Code:string;Tick:UInt64);
begin
  if Length(FEvents)=32 then
  begin
    for var I:=1 to High(FEvents) do FEvents[I-1]:=FEvents[I];
    SetLength(FEvents,31);
  end;
  FEvents:=FEvents+[UIntToStr(Tick)+':'+Code];
end;

procedure TPlaybackRecovery.StartSession(const SourceKey,ItemKey:string;
  IsLive,NeedsFreshLink:Boolean;Tick:UInt64);
begin
  if Tick=0 then Tick:=GetTickCount64;
  if FActive and (FSource=SourceKey) and (FItem=ItemKey) then
  begin
    FLive:=IsLive;FFreshLink:=NeedsFreshLink;
    NotifyRestarted(Tick); Exit; // Automatic restarts must not reset the budget.
  end;
  StopSession;
  if (SourceKey='') or (ItemKey='') then Exit;
  FSource:=SourceKey;FItem:=ItemKey;FLive:=IsLive;FFreshLink:=NeedsFreshLink;
  FActive:=True;FCacheMS:=1000;
  if IsLive then FCacheMS:=750;
  NotifyRestarted(Tick); Event('session-started',Tick);
end;

procedure TPlaybackRecovery.NotifyRestarted(Tick:UInt64);
begin
  if Tick=0 then Tick:=GetTickCount64;
  FStartedAt:=Tick;FActivityAt:=Tick;FVideoAt:=Tick;FLastSampleAt:=0;
  FLast:=Default(TPlaybackSample);FWaiting:=False;FRetryAt:=0;FStableSince:=0;
end;

procedure TPlaybackRecovery.StopSession;
begin
  FActive:=False;FWaiting:=False;FExhausted:=False;FSource:='';FItem:='';FReason:='';
  FStartedAt:=0;FLastSampleAt:=0;FActivityAt:=0;FVideoAt:=0;FRetryAt:=0;
  FAttempts:=0;FStalls:=0;FCacheMS:=750;FEvents:=nil;
  FLast:=Default(TPlaybackSample);
end;

function TPlaybackRecovery.Observe(const Sample:TPlaybackSample):TRecoveryDecision;
begin
  Result:=Default(TRecoveryDecision);Result.NetworkCachingMS:=FCacheMS;
  if not FActive or FExhausted then Exit;
  var Tick:=Sample.Tick;if Tick=0 then Tick:=GetTickCount64;
  if (FLastSampleAt<>0) and (Tick-FLastSampleAt<500) then Exit;
  FLastSampleAt:=Tick;
  if Sample.State in [psIdle,psPaused,psStopped] then
  begin
    FActivityAt:=Tick;FVideoAt:=Tick;FWaiting:=False;FStableSince:=0;FLast:=Sample;Exit;
  end;
  // Natural VOD completion must never become an automatic replay.
  if (Sample.State=psEnded) and not FLive and
    ((Sample.DurationMS<=0) or (Sample.PositionMS>=Sample.DurationMS-5000)) then Exit;
  var Progress:=False;
  var VideoProgress:=False;
  if Sample.StatsAvailable then
  begin
    // Counter decrease is a decoder/counter reset and is not negative progress.
    // Demux bytes count too: adaptive (HLS) inputs keep ReadBytes flat, and with a recording
    // sout (#duplicate{dst=display,...}) decoding runs inside the sout so the decoder counters stay 0.
    Progress:=(Sample.ReadBytes<>FLast.ReadBytes) or (Sample.DecodedAudio<>FLast.DecodedAudio) or
      (Sample.DisplayedFrames<>FLast.DisplayedFrames) or (Sample.DemuxBytes<>FLast.DemuxBytes);
    VideoProgress:=Sample.DisplayedFrames<>FLast.DisplayedFrames;
  end
  else Progress:=(Sample.PositionMS>FLast.PositionMS) and (Sample.State=psPlaying);
  if Progress then FActivityAt:=Tick;
  if VideoProgress or not Sample.VideoExpected then FVideoAt:=Tick;
  var Reason:='';
  if Sample.State=psError then Reason:='player-error'
  else if Sample.State=psEnded then Reason:='unexpected-end'
  else if (Sample.State in [psOpening,psBuffering]) and (Tick-FStartedAt>=OpenTimeoutMS) and
    (Tick-FActivityAt>=StallMS) then Reason:='open-or-buffer-timeout'
  else if (Sample.State=psPlaying) and Sample.StatsAvailable and (Tick-FActivityAt>=StallMS) then Reason:='transport-stalled'
  else if (Sample.State=psPlaying) and Sample.StatsAvailable and Sample.VideoExpected and
    (FLast.DecodedVideo>0) and (Tick-FVideoAt>=VideoStallMS) then Reason:='video-stalled';
  FLast:=Sample;
  // The attempt budget belongs to one outage. Providers close healthy live
  // connections for hours on end; only a stream that keeps failing runs out.
  if (Reason='') and (Sample.State=psPlaying) and (Tick-FActivityAt<5000) then
  begin
    if FStableSince=0 then FStableSince:=Tick
    else if (FAttempts>0) and (Tick-FStableSince>=StableMS) then
    begin FAttempts:=0;Event('stable-again',Tick);end;
  end
  else FStableSince:=0;
  if Reason='' then
  begin
    if (Sample.State=psPlaying) and Progress then FWaiting:=False;
    Exit;
  end;
  if not FWaiting then
  begin
    if FAttempts>=MaxAttempts then
    begin
      FExhausted:=True;Result.Action:=raOfferAlternative;Result.Attempt:=FAttempts;
      Result.ReasonCode:='retry-budget-exhausted';Event(Result.ReasonCode,Tick);Exit;
    end;
    Inc(FStalls);FReason:=Reason;FWaiting:=True;
    var Delay:=Cardinal(1000 shl Min(FAttempts,4));
    if FAttempts=3 then Delay:=30000; // Short circuit cooldown, still bounded overall.
    FRetryAt:=Tick+Delay+Cardinal(Tick mod 251);
    FCacheMS:=Min(Cardinal(4000),FCacheMS+250);
    Event(Reason,Tick);
  end;
  Result.Attempt:=FAttempts;Result.ReasonCode:=FReason;Result.NetworkCachingMS:=FCacheMS;
  if Tick<FRetryAt then
  begin Result.Action:=raWait;Result.DelayMS:=Cardinal(FRetryAt-Tick);Exit; end;
  Inc(FAttempts);Result.Attempt:=FAttempts;
  if FFreshLink then Result.Action:=raRefreshLink else Result.Action:=raRetry;
  NotifyRestarted(Tick);Event('retry-'+IntToStr(FAttempts),Tick);
end;

function TPlaybackRecovery.DiagnosticsJSON:string;
begin
  var Root:=TJSONObject.Create;
  try
    Root.AddPair('schema',TJSONNumber.Create(1));
    Root.AddPair('source_hash',THashSHA2.GetHashString(FSource));
    Root.AddPair('item_hash',THashSHA2.GetHashString(FItem));
    Root.AddPair('active',TJSONBool.Create(FActive));Root.AddPair('live',TJSONBool.Create(FLive));
    Root.AddPair('attempts',TJSONNumber.Create(FAttempts));Root.AddPair('stalls',TJSONNumber.Create(FStalls));
    Root.AddPair('network_caching_ms',TJSONNumber.Create(FCacheMS));
    Root.AddPair('exhausted',TJSONBool.Create(FExhausted));
    var Events:=TJSONArray.Create;Root.AddPair('events',Events);
    for var Value in FEvents do Events.Add(Value);
    Result:=Root.ToJSON;
  finally Root.Free;end;
end;

initialization
  LeaseLock:=TCriticalSection.Create;
  Leases:=TObjectDictionary<string,TConnectionEntry>.Create([doOwnsValues]);
  Limits:=TDictionary<string,Integer>.Create;
  Accounts:=TDictionary<string,string>.Create;
finalization
  // Worker-held interfaces may outlive unit finalization. Keep these tiny
  // process-lifetime tables until the OS tears down outstanding workers.
end.
