unit LibraryWatchService;

interface

uses System.SysUtils;

type
  ILibraryWatchService = interface
    ['{E2CE4314-3E3D-47DD-BC75-CE81304C83E1}']
    procedure Cancel;
    function TakeDirtyRoots: TArray<string>;
    function Snapshot: string;
  end;

// One native worker for at most 32 explicitly selected roots. Notifications
// invalidate a whole root; the existing incremental scanner owns DB mutation.
// The facade never joins a native/network operation on the VCL thread.
function StartLibraryWatch(const Roots:TArray<string>):ILibraryWatchService;

implementation

uses Winapi.Windows, System.Classes, System.SyncObjs,
  System.Generics.Collections, System.IOUtils, MediaIdentity, OwnedWorkerLifetime;

const
  MaxWatchRoots=32;
  QuietMS=2000;
  MaxDirtyDelayMS=30000;
  RetryMS=30000;
  NetworkRefreshMS=300000;

type
  TWatchedRoot=record
    Path:string;
    Handle:THandle;
    LastEvent,FirstEvent,NextRetry,NextRefresh:UInt64;
    Dirty,Remote:Boolean;
  end;
  TLibraryWatchState=class(TInterfacedObject,ILibraryWatchService)
  private
    FStop:THandle;
    FGuard:TCriticalSection;
    FRoots:TArray<TWatchedRoot>;
    FReady:TDictionary<string,Boolean>;
    FStatus:string;
    procedure Publish(const Path:string);
  public
    constructor Create(const Roots:TArray<string>);
    destructor Destroy;override;
    procedure Cancel;
    function TakeDirtyRoots:TArray<string>;
    function Snapshot:string;
    procedure Run;
  end;

constructor TLibraryWatchState.Create(const Roots:TArray<string>);
begin
  inherited Create;
  if (Length(Roots)=0) or (Length(Roots)>MaxWatchRoots) then
    raise EArgumentException.Create('Choose between 1 and 32 library folders to monitor.');
  FGuard:=TCriticalSection.Create;
  FReady:=TDictionary<string,Boolean>.Create;
  FStop:=CreateEvent(nil,True,False,nil);
  if FStop=0 then RaiseLastOSError;
  for var Path in Roots do
  begin
    if (Trim(Path)='') or (Length(Path)>2048) or Path.Contains(#0) or Path.Contains('://') then
      raise EArgumentException.Create('Invalid library watch folder.');
    var Name:=TPath.GetFullPath(Path);
    for var Existing in FRoots do
      if SameText(Existing.Path,Name) then
        raise EArgumentException.Create('A library folder was selected twice.');
    var Item:=Default(TWatchedRoot);
    Item.Path:=Name; Item.Handle:=INVALID_HANDLE_VALUE;
    Item.Remote:=MediaPathNeedsBackgroundIO(Name);
    // Periodic rescan is also the fallback for network providers that do not
    // implement notifications. The first invalidation catches offline changes;
    // every actual scan is incremental, asynchronous and resource-admitted.
    Item.NextRefresh:=GetTickCount64+NetworkRefreshMS;
    FRoots:=FRoots+[Item];
  end;
  FStatus:='Starting folder notifications';
end;

destructor TLibraryWatchState.Destroy;
begin
  Cancel;
  for var Root in FRoots do
    if Root.Handle<>INVALID_HANDLE_VALUE then FindCloseChangeNotification(Root.Handle);
  if FStop<>0 then CloseHandle(FStop);
  FReady.Free; FGuard.Free;
  inherited;
end;

procedure TLibraryWatchState.Cancel;
begin if FStop<>0 then SetEvent(FStop); end;

procedure TLibraryWatchState.Publish(const Path:string);
begin
  FGuard.Enter;
  try if FReady.Count<MaxWatchRoots then FReady.AddOrSetValue(Path,True);
  finally FGuard.Leave;end;
end;

function TLibraryWatchState.TakeDirtyRoots:TArray<string>;
begin
  FGuard.Enter;
  try Result:=FReady.Keys.ToArray; FReady.Clear;
  finally FGuard.Leave;end;
end;

function TLibraryWatchState.Snapshot:string;
begin FGuard.Enter;try Result:=FStatus;finally FGuard.Leave;end;end;

procedure TLibraryWatchState.Run;
var Handles:array[0..MaxWatchRoots] of THandle;
    Map:array[0..MaxWatchRoots] of Integer;
    Count,Ready,Index:Integer; WaitResult:Cardinal; NowTick:UInt64;
begin
  try
    SetThreadPriority(GetCurrentThread,THREAD_PRIORITY_BELOW_NORMAL);
    for var Root in FRoots do Publish(Root.Path);
    while WaitForSingleObject(FStop,0)<>WAIT_OBJECT_0 do
    begin
      NowTick:=GetTickCount64;Count:=1;Handles[0]:=FStop;Map[0]:=-1;Ready:=0;
      for var I:=0 to High(FRoots) do
      begin
        if WaitForSingleObject(FStop,0)=WAIT_OBJECT_0 then Exit;
        if (FRoots[I].Handle=INVALID_HANDLE_VALUE) and (NowTick>=FRoots[I].NextRetry) then
        begin
          FRoots[I].NextRetry:=NowTick+RetryMS;
          FRoots[I].Handle:=FindFirstChangeNotification(PChar(FRoots[I].Path),True,
            FILE_NOTIFY_CHANGE_FILE_NAME or FILE_NOTIFY_CHANGE_DIR_NAME or
            FILE_NOTIFY_CHANGE_SIZE or FILE_NOTIFY_CHANGE_LAST_WRITE);
        end;
        if FRoots[I].Handle<>INVALID_HANDLE_VALUE then
        begin Handles[Count]:=FRoots[I].Handle;Map[Count]:=I;Inc(Count);Inc(Ready);end;
        if FRoots[I].Dirty and (((NowTick-FRoots[I].LastEvent)>=QuietMS) or
          ((NowTick-FRoots[I].FirstEvent)>=MaxDirtyDelayMS)) then
        begin Publish(FRoots[I].Path);FRoots[I].Dirty:=False;end;
        if (FRoots[I].Remote or (FRoots[I].Handle=INVALID_HANDLE_VALUE)) and
          (NowTick>=FRoots[I].NextRefresh) then
        begin
          Publish(FRoots[I].Path);FRoots[I].NextRefresh:=NowTick+NetworkRefreshMS;
        end;
      end;
      FGuard.Enter;
      try FStatus:=Format('%d of %d folders use notifications; unavailable providers retry in the background.',[Ready,Length(FRoots)]);
      finally FGuard.Leave;end;
      WaitResult:=WaitForMultipleObjects(Count,@Handles[0],False,250);
      if WaitResult=WAIT_OBJECT_0 then Exit;
      if WaitResult=WAIT_FAILED then
      begin
        // Recreate invalid handles without interpreting a broken watcher as a
        // successful/deleting library scan. Scanner completion rules still apply.
        for var I:=0 to High(FRoots) do
          if FRoots[I].Handle<>INVALID_HANDLE_VALUE then
          begin FindCloseChangeNotification(FRoots[I].Handle);FRoots[I].Handle:=INVALID_HANDLE_VALUE;end;
        if WaitForSingleObject(FStop,1000)=WAIT_OBJECT_0 then Exit;
        Continue;
      end;
      if (WaitResult>WAIT_OBJECT_0) and (WaitResult<WAIT_OBJECT_0+Cardinal(Count)) then
      begin
        Index:=Map[Integer(WaitResult-WAIT_OBJECT_0)];NowTick:=GetTickCount64;
        if not FRoots[Index].Dirty then FRoots[Index].FirstEvent:=NowTick;
        FRoots[Index].Dirty:=True;FRoots[Index].LastEvent:=NowTick;
        if not FindNextChangeNotification(FRoots[Index].Handle) then
        begin
          FindCloseChangeNotification(FRoots[Index].Handle);
          FRoots[Index].Handle:=INVALID_HANDLE_VALUE;
          FRoots[Index].NextRetry:=NowTick+RetryMS;
        end;
      end;
    end;
  finally
    for var I:=0 to High(FRoots) do
      if FRoots[I].Handle<>INVALID_HANDLE_VALUE then
      begin FindCloseChangeNotification(FRoots[I].Handle);FRoots[I].Handle:=INVALID_HANDLE_VALUE;end;
    FGuard.Enter;try FStatus:='Folder monitoring stopped';finally FGuard.Leave;end;
  end;
end;

function StartLibraryWatch(const Roots:TArray<string>):ILibraryWatchService;
begin
  var State:=TLibraryWatchState.Create(Roots);
  Result:=State;
  var Keep:=Result;
  try
    StartOwnedWorker(
      procedure begin if Keep<>nil then State.Run;end,
      procedure begin Keep.Cancel;end);
  except Result:=nil;raise;end;
end;

end.
