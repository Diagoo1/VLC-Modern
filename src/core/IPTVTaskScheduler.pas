unit IPTVTaskScheduler;

interface

uses System.SysUtils;

type
  TIPTVTaskPriority = (tpPlayback, tpForeground, tpBackground);
  IIPTVCancelToken = interface
    ['{78454BD3-83AE-4772-A81A-F5BDF9279614}']
    procedure Cancel;
    function Cancelled: Boolean;
    function WaitCancelled(TimeoutMS: Cardinal): Boolean;
  end;
  TIPTVTaskWork = reference to procedure(const Cancel: IIPTVCancelToken);
  TIPTVTaskCounts = record
    Workers, Running, Pending, Completed, Failed, Cancelled: Integer;
    Stopping: Boolean;
  end;

// Lazy three-worker pool. At most two of them wait for a server; the third is
// there for what is read from this computer, so a slow portal never holds the
// library back. At most one background task runs at a time; eight
// pending slots remain available to interactive work. A rejected submission
// returns nil; callers must settle
// their request/callback rather than starting another unbounded worker.
function ScheduleIPTVTask(const Key: string; Priority: TIPTVTaskPriority;
  const Work: TIPTVTaskWork): IIPTVCancelToken;
procedure CancelIPTVTasks(const KeyPrefix: string);
function IPTVTaskCounts: TIPTVTaskCounts;
function ShutdownIPTVTasks(TimeoutMS: Cardinal): Boolean;

implementation

uses Winapi.Windows, System.Classes, System.SyncObjs, System.Generics.Collections,
  System.StrUtils;

const WorkerLimit = 3; RemoteLimit = 2; QueueLimit = 64; ForegroundReserve = 8;

type
  TCancelToken = class(TInterfacedObject, IIPTVCancelToken)
  private
    FCancelled: Integer;
    FEvent: TEvent;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Cancel;
    function Cancelled: Boolean;
    function WaitCancelled(TimeoutMS: Cardinal): Boolean;
  end;
  TTaskEntry = class
    Key: string;
    Priority: TIPTVTaskPriority;
    Token: IIPTVCancelToken;
    Work: TIPTVTaskWork;
    Running: Boolean;
    function Local: Boolean;
  end;
  TTaskPool = class;
  TTaskWorker = class(TThread)
  private
    FPool: TTaskPool;
    FStarted: Boolean;
  protected
    procedure Execute; override;
  public
    constructor Create(Pool: TTaskPool);
    procedure StartWorker;
  end;
  TTaskPool = class
  private
    FLock: TCriticalSection;
    FWake: TEvent;
    FItems: TObjectList<TTaskEntry>;
    FWorkers: TObjectList<TTaskWorker>;
    FStopping: Boolean;
    FCompleted, FFailed, FCancelled: Integer;
    function Take: TTaskEntry;
    procedure Finish(Entry: TTaskEntry; Failed: Boolean);
    procedure WorkLoop;
  public
    constructor Create;
    destructor Destroy; override;
    function Submit(const Key: string; Priority: TIPTVTaskPriority;
      const Work: TIPTVTaskWork): IIPTVCancelToken;
    procedure CancelPrefix(const Prefix: string);
    function Counts: TIPTVTaskCounts;
    function Shutdown(TimeoutMS: Cardinal): Boolean;
  end;

var PoolLock: TCriticalSection; Pool: TTaskPool; ShuttingDown: Boolean;

// Pages, counts and categories of the library come from the disk.
function TTaskEntry.Local: Boolean;
begin
  Result := StartsStr('catalog:',Key) and not ContainsStr(Key,':probe:');
  for var Name in TArray<string>.Create('catalog-viewed:','catalog-latest:','library-user-state-','library-open:',
    'library-query:','playback-state:','offline-manager:','series-index:') do
    Result := Result or StartsStr(Name,Key);
end;

constructor TCancelToken.Create;
begin inherited Create; FEvent := TEvent.Create(nil, True, False, ''); end;
destructor TCancelToken.Destroy;
begin FEvent.Free; inherited; end;
procedure TCancelToken.Cancel;
begin TInterlocked.Exchange(FCancelled,1); FEvent.SetEvent; end;
function TCancelToken.Cancelled: Boolean;
begin Result := TInterlocked.CompareExchange(FCancelled,0,0)<>0; end;
function TCancelToken.WaitCancelled(TimeoutMS: Cardinal): Boolean;
begin Result := Cancelled or (FEvent.WaitFor(TimeoutMS)=wrSignaled); end;

constructor TTaskWorker.Create(Pool: TTaskPool);
begin inherited Create(True); FreeOnTerminate := False; FPool := Pool; end;
procedure TTaskWorker.StartWorker;
begin
  Start;
  FStarted := True;
end;
procedure TTaskWorker.Execute;
begin FPool.WorkLoop; end;

constructor TTaskPool.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FWake := TEvent.Create(nil,False,False,'');
  FItems := TObjectList<TTaskEntry>.Create(True);
  FWorkers := TObjectList<TTaskWorker>.Create(True);
  FWorkers.Capacity := WorkerLimit;
  // All shared state exists before a worker starts. If construction fails,
  // Destroy joins only started workers; TThread owns suspended-thread cleanup.
  for var I := 1 to WorkerLimit do
  begin
    var Worker := TTaskWorker.Create(Self);
    FWorkers.Add(Worker);
    Worker.StartWorker;
  end;
end;

destructor TTaskPool.Destroy;
begin
  if (FLock<>nil) and (FWake<>nil) and (FItems<>nil) and (FWorkers<>nil) then Shutdown(INFINITE);
  FWorkers.Free; FItems.Free; FWake.Free; FLock.Free;
  inherited;
end;

function TTaskPool.Submit(const Key: string; Priority: TIPTVTaskPriority;
  const Work: TIPTVTaskWork): IIPTVCancelToken;
begin
  Result := nil;
  if not Assigned(Work) or (Length(Key)>512) then Exit;
  FLock.Enter;
  try
    if FStopping then Exit;
    // A cancelled in-flight request cannot swallow its replacement. Reclaim
    // cancelled queued entries before checking the pending-work budget.
    for var I := FItems.Count-1 downto 0 do
      if not FItems[I].Running and FItems[I].Token.Cancelled then
      begin FItems.Delete(I); Inc(FCancelled); end;
    if Key<>'' then
      for var Entry in FItems do
        if (Entry.Key=Key) and not Entry.Token.Cancelled then
        begin
          if Ord(Priority)<Ord(Entry.Priority) then Entry.Priority:=Priority;
          Exit(Entry.Token);
        end;
    var Pending := 0;
    for var Entry in FItems do if not Entry.Running then Inc(Pending);
    if Pending>=QueueLimit then Exit;
    if (Priority=tpBackground) and (Pending>=QueueLimit-ForegroundReserve) then Exit;
    var Entry := TTaskEntry.Create;
    try
      Entry.Key := Key; Entry.Priority := Priority; Entry.Work := Work;
      Entry.Token := TCancelToken.Create;
      FItems.Add(Entry); Result := Entry.Token; Entry := nil;
    finally Entry.Free;end;
    FWake.SetEvent;
  finally FLock.Leave; end;
end;

function TTaskPool.Take: TTaskEntry;
begin
  Result := nil;
  FLock.Enter;
  try
    if FStopping then Exit;
    var BackgroundRunning:=False; var Remote:=0;
    for var Entry in FItems do
    begin
      if Entry.Running and (Entry.Priority=tpBackground) then BackgroundRunning:=True;
      if Entry.Running and not Entry.Local then Inc(Remote);
    end;
    for var Entry in FItems do
      if not Entry.Running and (Entry.Local or (Remote<RemoteLimit)) and not (BackgroundRunning and (Entry.Priority=tpBackground)) and
        ((Result=nil) or (Ord(Entry.Priority)<Ord(Result.Priority))) then
        Result := Entry;
    if Result<>nil then
    begin
      Result.Running := True;
      // Wake a second worker even when many submit signals coalesced.
      FWake.SetEvent;
    end;
  finally FLock.Leave; end;
end;

procedure TTaskPool.Finish(Entry: TTaskEntry; Failed: Boolean);
begin
  FLock.Enter;
  try
    if Entry.Token.Cancelled then Inc(FCancelled)
    else if Failed then Inc(FFailed) else Inc(FCompleted);
    FItems.Remove(Entry);
    FWake.SetEvent;
  finally FLock.Leave; end;
end;

procedure TTaskPool.WorkLoop;
begin
  while True do
  begin
    var Entry := Take;
    if Entry<>nil then
    begin
      var Failed := False;
      try
        if Entry.Priority=tpBackground then TThread.CurrentThread.Priority:=tpLower;
        try
          if not Entry.Token.Cancelled then Entry.Work(Entry.Token);
        finally TThread.CurrentThread.Priority:=tpNormal; end;
      except
        on E: EAbort do Entry.Token.Cancel;
        on E: Exception do Failed := True; // No raw URL or exception text is logged.
      end;
      Finish(Entry,Failed);
      Continue;
    end;
    FLock.Enter;
    try if FStopping then Exit; finally FLock.Leave; end;
    // Timeout only provides a shutdown wake fallback; no polling work runs here.
    FWake.WaitFor(1000);
  end;
end;

procedure TTaskPool.CancelPrefix(const Prefix: string);
begin
  FLock.Enter;
  try
    for var Entry in FItems do
      if (Prefix='') or StartsStr(Prefix,Entry.Key) then Entry.Token.Cancel;
    FWake.SetEvent;
  finally FLock.Leave; end;
end;

function TTaskPool.Counts: TIPTVTaskCounts;
begin
  Result := Default(TIPTVTaskCounts);
  FLock.Enter;
  try
    Result.Workers := FWorkers.Count; Result.Stopping := FStopping;
    Result.Completed := FCompleted; Result.Failed := FFailed; Result.Cancelled := FCancelled;
    for var Entry in FItems do
      if Entry.Running then Inc(Result.Running) else Inc(Result.Pending);
  finally FLock.Leave; end;
end;

function TTaskPool.Shutdown(TimeoutMS: Cardinal): Boolean;
begin
  FLock.Enter;
  try
    FStopping := True;
    for var Entry in FItems do Entry.Token.Cancel;
    FWake.SetEvent;
  finally FLock.Leave; end;
  var Started := GetTickCount64;
  for var Worker in FWorkers do
  begin
    if not Worker.FStarted then Continue;
    var Remaining := TimeoutMS;
    if TimeoutMS<>INFINITE then
    begin
      var Elapsed := GetTickCount64-Started;
      if Elapsed>=TimeoutMS then Remaining := 0 else Remaining := TimeoutMS-Cardinal(Elapsed);
    end;
    // Never terminate a worker while it owns a DB/file/HTTP resource.
    if WaitForSingleObject(Worker.Handle,Remaining)<>WAIT_OBJECT_0 then Exit(False);
    FWake.SetEvent;
  end;
  Result := True;
end;

function ScheduleIPTVTask(const Key: string; Priority: TIPTVTaskPriority;
  const Work: TIPTVTaskWork): IIPTVCancelToken;
begin
  Result := nil;
  if not Assigned(Work) or (Length(Key)>512) then Exit;
  PoolLock.Enter;
  try
    if ShuttingDown then Exit;
    if Pool=nil then Pool := TTaskPool.Create;
    Result := Pool.Submit(Key,Priority,Work);
  finally PoolLock.Leave; end;
end;

procedure CancelIPTVTasks(const KeyPrefix: string);
begin
  PoolLock.Enter;
  try if Pool<>nil then Pool.CancelPrefix(KeyPrefix); finally PoolLock.Leave; end;
end;

function IPTVTaskCounts: TIPTVTaskCounts;
begin
  Result := Default(TIPTVTaskCounts);
  PoolLock.Enter;
  try if Pool<>nil then Result := Pool.Counts; finally PoolLock.Leave; end;
end;

function ShutdownIPTVTasks(TimeoutMS: Cardinal): Boolean;
var Current: TTaskPool;
begin
  PoolLock.Enter;
  try ShuttingDown := True; Current := Pool; finally PoolLock.Leave; end;
  Result := (Current=nil) or Current.Shutdown(TimeoutMS);
end;

initialization
  PoolLock := TCriticalSection.Create;
finalization
  ShutdownIPTVTasks(INFINITE);
  Pool.Free;
  PoolLock.Free;
end.
