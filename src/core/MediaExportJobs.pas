unit MediaExportJobs;

interface

uses Winapi.Windows, System.SysUtils, System.SyncObjs, LibVLC, MediaWorkCoordinator;

type
  // A job keeps the accepted native instance AND its DLL alive independently
  // of the current playback engine. Cancel also suppresses queued UI callbacks.
  IMediaExportJob = interface
    ['{FB7D2DE3-3416-4E4C-8FB9-91DFF9B53D1C}']
    procedure Cancel;
    function Cancelled: Boolean;
    function Finished: Boolean;
    function Deferred: Boolean;
    function WaitFor(TimeoutMS: Cardinal): Boolean;
    function Instance: Plibvlc_instance_t;
    function ModuleHandle: HMODULE;
    procedure CheckCancelled;
    procedure YieldForPlayback(Player: Plibvlc_media_player_t);
    function WaitFrame(Event: TEvent; TimeoutMS: Cardinal): Boolean;
    procedure Post(const Callback: TProc);
  end;

  TMediaExportWork = reference to procedure(const Job: IMediaExportJob);

// Called on the player owner thread while AInstance is still valid. Retention
// happens before the worker can run or the playback engine can be replaced.
function StartMediaExport(AInstance: Plibvlc_instance_t;
  const Work: TMediaExportWork): IMediaExportJob;

implementation

uses System.Classes, System.Math;

type
  TMediaExportJob = class(TInterfacedObject, IMediaExportJob)
  private
    FCancelled: Integer;
    FDeferred: Integer;
    FThreadHandle: THandle;
    FThreadID: DWORD;
    FInstance: Plibvlc_instance_t;
    FModule: HMODULE;
    FWorkLease: IMediaWorkLease;
    procedure Complete;
  public
    constructor Create(AInstance: Plibvlc_instance_t);
    destructor Destroy; override;
    procedure Cancel;
    function Cancelled: Boolean;
    function Finished: Boolean;
    function Deferred: Boolean;
    function WaitFor(TimeoutMS: Cardinal): Boolean;
    function Instance: Plibvlc_instance_t;
    function ModuleHandle: HMODULE;
    procedure CheckCancelled;
    procedure YieldForPlayback(Player: Plibvlc_media_player_t);
    function WaitFrame(Event: TEvent; TimeoutMS: Cardinal): Boolean;
    procedure Post(const Callback: TProc);
  end;

constructor TMediaExportJob.Create(AInstance: Plibvlc_instance_t);
begin
  inherited Create;
  if not TryAcquireMediaWork(mwExport,FWorkLease) then
    raise EInvalidOperation.Create('Capture is deferred while playback or another media job needs these resources');
  if (AInstance = nil) or not Assigned(libvlc_retain) or
    not Assigned(libvlc_release) then
    raise EInvalidOperation.Create('The playback runtime cannot retain a capture job');
  FModule := PinLibVLCModule;
  if FModule = 0 then raise EInvalidOperation.Create('The playback runtime could not be retained');
  libvlc_retain(AInstance);
  FInstance := AInstance;
end;

destructor TMediaExportJob.Destroy;
begin
  Complete;
  // Closing a duplicated handle never joins the current worker from its own
  // final reference release. The shutdown owner performs the explicit wait.
  if FThreadHandle <> 0 then CloseHandle(FThreadHandle);
  inherited;
end;

procedure TMediaExportJob.Complete;
begin
  // Worker cleanup has stopped/released every media player and callback buffer.
  // Public WaitFor/Finished use the duplicated native thread handle, so
  // shutdown also waits for anonymous-closure and RTL thread cleanup.
  if FInstance <> nil then
  begin
    libvlc_release(FInstance);
    FInstance := nil;
  end;
  if FModule <> 0 then
  begin
    FreeLibrary(FModule);
    FModule := 0;
  end;
  FWorkLease := nil;
end;

procedure TMediaExportJob.Cancel;
begin InterlockedExchange(FCancelled, 1); end;

function TMediaExportJob.Cancelled: Boolean;
begin Result := InterlockedCompareExchange(FCancelled, 0, 0) <> 0; end;

function TMediaExportJob.Finished: Boolean;
begin
  Result := (FThreadHandle <> 0) and
    (WaitForSingleObject(FThreadHandle, 0) = WAIT_OBJECT_0);
end;

function TMediaExportJob.Deferred: Boolean;
begin Result:=InterlockedCompareExchange(FDeferred,0,0)<>0; end;

function TMediaExportJob.WaitFor(TimeoutMS: Cardinal): Boolean;
begin
  // Work callbacks must not wait for their own thread to terminate.
  if (FThreadHandle = 0) or (GetCurrentThreadId = FThreadID) then Exit(False);
  Result := WaitForSingleObject(FThreadHandle, TimeoutMS) = WAIT_OBJECT_0;
end;

function TMediaExportJob.Instance: Plibvlc_instance_t;
begin Result := FInstance; end;

function TMediaExportJob.ModuleHandle: HMODULE;
begin Result := FModule; end;

procedure TMediaExportJob.CheckCancelled;
begin if Cancelled then raise EAbort.Create('Capture cancelled'); end;

procedure TMediaExportJob.YieldForPlayback(Player: Plibvlc_media_player_t);
begin
  CheckCancelled;
  if not MediaWorkShouldYield(mwExport) then Exit;
  if Player <> nil then libvlc_media_player_set_pause(Player, 1);
  InterlockedExchange(FDeferred,1);
  try
    while MediaWorkShouldYield(mwExport) do
    begin CheckCancelled; Sleep(50); end;
    CheckCancelled;
  finally
    InterlockedExchange(FDeferred,0);
    if (Player <> nil) and not Cancelled then libvlc_media_player_set_pause(Player, 0);
  end;
end;

function TMediaExportJob.WaitFrame(Event: TEvent; TimeoutMS: Cardinal): Boolean;
begin
  var Started := GetTickCount64;
  repeat
    CheckCancelled;
    var Elapsed := GetTickCount64 - Started;
    if Elapsed >= TimeoutMS then Exit(False);
    if Event.WaitFor(Cardinal(Min(UInt64(40), UInt64(TimeoutMS) - Elapsed))) = wrSignaled then
    begin CheckCancelled; Exit(True); end;
  until False;
end;

procedure TMediaExportJob.Post(const Callback: TProc);
begin
  if not Assigned(Callback) or Cancelled then Exit;
  var Lifetime: IMediaExportJob := Self;
  TThread.ForceQueue(nil,
    procedure
    begin
      if not Lifetime.Cancelled then Callback();
    end);
end;

function StartMediaExport(AInstance: Plibvlc_instance_t;
  const Work: TMediaExportWork): IMediaExportJob;
begin
  if not Assigned(Work) then raise EArgumentNilException.Create('Work');
  var Owner := TMediaExportJob.Create(AInstance);
  var Job: IMediaExportJob := Owner;
  var Worker := TThread.CreateAnonymousThread(
    procedure
    begin
      try
        try Work(Job); except on E: EAbort do ; end;
      finally Owner.Complete; end;
    end);
  try
    // Keep a waitable kernel handle independent of TThread.FreeOnTerminate.
    // Publish it before Start so even an immediate completion is observable.
    if not DuplicateHandle(GetCurrentProcess, Worker.Handle, GetCurrentProcess,
      @Owner.FThreadHandle, SYNCHRONIZE, False, 0) then RaiseLastOSError;
    Owner.FThreadID := Worker.ThreadID;
    Worker.Priority := tpLower;
    Worker.Start;
  except
    Job.Cancel;
    Worker.FreeOnTerminate := False;
    Worker.Free;
    raise;
  end;
  Result := Job;
end;

end.
