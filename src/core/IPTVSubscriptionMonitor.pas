unit IPTVSubscriptionMonitor;

interface

uses System.SysUtils, System.Generics.Collections, IPTVSourceArchive;

type
  TSubscriptionHealth=(shUnknown,shActive,shExpiring,shExpired,shUnauthorized);
  TSubscriptionNotice=record
    Health:TSubscriptionHealth;
    ExpiresUTC:Int64;
    DaysRemaining:Integer;
    Code:string;
  end;
  TSubscriptionObservation=record
    NextPollTick:UInt64;
    NotificationKey:string;
    Notice:TSubscriptionNotice;
  end;
  // Controller-thread state only. Reuse RequestSubscription and its existing
  // cancellable worker; this class starts neither timers nor HTTP requests.
  TIPTVSubscriptionMonitor=class
  private
    FStates:TDictionary<string,TSubscriptionObservation>;
  public
    constructor Create;
    destructor Destroy;override;
    function ShouldRefresh(const SourceKey:string;Tick:UInt64):Boolean;
    function Observe(const SourceKey:string;const Info:TSubscription;HTTPStatus:Integer;
      NowUTC:Int64;Tick:UInt64;out Notice:TSubscriptionNotice):Boolean;
    function Snapshot(const SourceKey:string):TSubscriptionNotice;
    procedure Forget(const SourceKey:string);
  end;

function EvaluateIPTVSubscription(const Info:TSubscription;HTTPStatus:Integer;
  NowUTC:Int64):TSubscriptionNotice;

implementation

function EvaluateIPTVSubscription(const Info:TSubscription;HTTPStatus:Integer;
  NowUTC:Int64):TSubscriptionNotice;
begin
  Result:=Default(TSubscriptionNotice);Result.DaysRemaining:=-1;Result.ExpiresUTC:=-1;
  Result.Code:='subscription-status-unknown';
  if (HTTPStatus=401) or (HTTPStatus=403) then
  begin Result.Health:=shUnauthorized;Result.Code:='subscription-unauthorized';Exit;end;
  if (HTTPStatus<>200) or (NowUTC<0) or (NowUTC>253402300799) then Exit;
  var Status:=LowerCase(Trim(Info.Status));
  if (Status='disabled') or (Status='banned') or (Status='inactive') then
  begin Result.Health:=shUnauthorized;Result.Code:='subscription-inactive';Exit;end;
  if (Info.ExpiresUTC>0) and (Info.ExpiresUTC<=253402300799) then
  begin
    Result.ExpiresUTC:=Info.ExpiresUTC;Result.DaysRemaining:=Info.DaysRemaining(NowUTC);
    if NowUTC>=Info.ExpiresUTC then
    begin Result.Health:=shExpired;Result.Code:='subscription-expired';Exit;end;
  end;
  if Status='expired' then
  begin Result.Health:=shExpired;Result.Code:='subscription-expired';Exit;end;
  if (Result.DaysRemaining>=0) and (Result.DaysRemaining<=7) then
  begin Result.Health:=shExpiring;Result.Code:='subscription-expiring';end
  else if (Status='active') or (Result.DaysRemaining>7) then
  begin Result.Health:=shActive;Result.Code:='subscription-active';end;
end;

constructor TIPTVSubscriptionMonitor.Create;
begin inherited;FStates:=TDictionary<string,TSubscriptionObservation>.Create;end;
destructor TIPTVSubscriptionMonitor.Destroy;
begin FStates.Free;inherited;end;

function TIPTVSubscriptionMonitor.ShouldRefresh(const SourceKey:string;Tick:UInt64):Boolean;
begin
  Result:=False;
  if (SourceKey='') or (Length(SourceKey)>256) then Exit;
  var State:TSubscriptionObservation;
  if not FStates.TryGetValue(SourceKey,State) then
  begin
    if FStates.Count>=256 then Exit;
    State:=Default(TSubscriptionObservation);
  end;
  if Tick<State.NextPollTick then Exit;
  // Reserve immediately, including while a previous UI callback is pending.
  State.NextPollTick:=Tick+30*UInt64(60)*1000;
  FStates.AddOrSetValue(SourceKey,State);Result:=True;
end;

function TIPTVSubscriptionMonitor.Observe(const SourceKey:string;const Info:TSubscription;
  HTTPStatus:Integer;NowUTC:Int64;Tick:UInt64;out Notice:TSubscriptionNotice):Boolean;
begin
  Result:=False;Notice:=EvaluateIPTVSubscription(Info,HTTPStatus,NowUTC);
  if (SourceKey='') or (Length(SourceKey)>256) then Exit;
  var State:TSubscriptionObservation;
  if not FStates.TryGetValue(SourceKey,State) then
  begin
    if FStates.Count>=256 then Exit;
    State:=Default(TSubscriptionObservation);
  end;
  State.Notice:=Notice;
  State.NextPollTick:=Tick+30*UInt64(60)*1000;
  if Notice.Health=shUnknown then
  begin
    State.NextPollTick:=Tick+5*UInt64(60)*1000;
    FStates.AddOrSetValue(SourceKey,State);Exit;
  end;
  var Bucket:=0;
  if Notice.Health=shExpiring then
    if Notice.DaysRemaining<=1 then Bucket:=1
    else if Notice.DaysRemaining<=3 then Bucket:=3 else Bucket:=7;
  var Key:=IntToStr(Ord(Notice.Health))+':'+IntToStr(Notice.ExpiresUTC)+':'+IntToStr(Bucket);
  Result:=(Notice.Health in [shExpiring,shExpired,shUnauthorized]) and
    (Key<>State.NotificationKey);
  State.NotificationKey:=Key;
  FStates.AddOrSetValue(SourceKey,State);
end;

function TIPTVSubscriptionMonitor.Snapshot(const SourceKey:string):TSubscriptionNotice;
begin
  var State:TSubscriptionObservation;
  if FStates.TryGetValue(SourceKey,State) then Result:=State.Notice
  else
  begin
    Result:=Default(TSubscriptionNotice);Result.DaysRemaining:=-1;
    Result.ExpiresUTC:=-1;Result.Code:='subscription-status-unknown';
  end;
end;

procedure TIPTVSubscriptionMonitor.Forget(const SourceKey:string);
begin FStates.Remove(SourceKey);end;

end.
