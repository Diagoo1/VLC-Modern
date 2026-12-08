unit OwnedWorkerLifetime;

interface

uses Winapi.Windows, System.SysUtils;

// Registered workers own no VCL object or callback into a shutting-down form. Facade destruction only requests cancellation;
// process shutdown joins their REAL thread handles before RTL finalization.
procedure StartOwnedWorker(const Work, Cancel: TProc);
function ShutdownOwnedWorkers(TimeoutMS: Cardinal): Boolean;

implementation

uses System.Classes, System.SyncObjs, System.Generics.Collections;

type
  TOwnedWorkerEntry = class
    Worker: TThread;
    Cancel: TProc;
    destructor Destroy; override;
  end;

var Guard, ShutdownGuard: TCriticalSection;
    Entries: TObjectList<TOwnedWorkerEntry>;
    Closing: Boolean;

destructor TOwnedWorkerEntry.Destroy;
begin
  Worker.Free;
  inherited;
end;

procedure StartOwnedWorker(const Work, Cancel: TProc);
var Entry: TOwnedWorkerEntry;
begin
  if not Assigned(Work) or not Assigned(Cancel) then
    raise EArgumentNilException.Create('Owned work/cancellation');
  Entry := TOwnedWorkerEntry.Create;
  try
    Entry.Cancel := Cancel;
    Guard.Enter;
    try
      if Closing then raise EInvalidOperation.Create('Owned workers are shutting down');
      // Reap only exited threads: no UI-thread join on active native calls.
      for var I := Entries.Count - 1 downto 0 do
        if WaitForSingleObject(Entries[I].Worker.Handle, 0) = WAIT_OBJECT_0 then Entries.Delete(I);
      if Entries.Count >= 32 then raise EInvalidOperation.Create('Owned worker limit reached');
      Entry.Worker := TThread.CreateAnonymousThread(Work);
      Entry.Worker.FreeOnTerminate := False;
      Entry.Worker.Start;
      Entries.Add(Entry);
      Entry := nil;
    finally Guard.Leave; end;
  finally
    if Entry <> nil then
    begin
      try Cancel(); finally Entry.Free; end;
    end;
  end;
end;

function ShutdownOwnedWorkers(TimeoutMS: Cardinal): Boolean;
var Pending: TArray<TOwnedWorkerEntry>; Started, Elapsed: UInt64; Remaining: Cardinal;
begin
  // Normally called by the shutdown owner after closing the UI. Serialize
  // repeat/concurrent shutdown calls so the captured entry pointers stay valid.
  ShutdownGuard.Enter;
  try
  Guard.Enter;
  try
    Closing := True;
    Pending := Entries.ToArray;
  finally Guard.Leave; end;
  for var Entry in Pending do Entry.Cancel();
  Started := GetTickCount64;
  for var Entry in Pending do
  begin
    Remaining := TimeoutMS;
    if TimeoutMS <> INFINITE then
    begin
      Elapsed := GetTickCount64 - Started;
      if Elapsed >= TimeoutMS then Remaining := 0
      else Remaining := TimeoutMS - Cardinal(Elapsed);
    end;
    if WaitForSingleObject(Entry.Worker.Handle, Remaining) <> WAIT_OBJECT_0 then Exit(False);
  end;
  Guard.Enter;
  try Entries.Clear; finally Guard.Leave; end;
  Result := True;
  finally ShutdownGuard.Leave; end;
end;

initialization
  Guard := TCriticalSection.Create;
  ShutdownGuard := TCriticalSection.Create;
  Entries := TObjectList<TOwnedWorkerEntry>.Create(True);
finalization
  // Normally the DPR has already joined. This fallback also protects native
  // fixtures or startup exceptions that bypass the main form shutdown path.
  ShutdownOwnedWorkers(INFINITE);
  Entries.Free;
  ShutdownGuard.Free;
  Guard.Free;
end.
