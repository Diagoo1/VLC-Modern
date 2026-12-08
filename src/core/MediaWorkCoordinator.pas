unit MediaWorkCoordinator;

interface

type
  TMediaWorkKind = (mwArtwork, mwIndexing, mwPreview, mwExport, mwConversion, mwDownload);
  IMediaWorkLease = interface
    ['{621FB791-2E38-4249-A90F-C272DE9AB653}']
  end;
  TMediaWorkSnapshot = record
    Active, Heavy, Buffering, Constrained: Boolean;
    MultiviewInputs: Integer;
    Jobs: array[TMediaWorkKind] of Integer;
  end;

// Nonblocking admission. The caller owns the returned lease until ALL its
// native/worker work has stopped, including cancellation and error cleanup.
function TryAcquireMediaWork(Kind: TMediaWorkKind; out Lease: IMediaWorkLease): Boolean;
// A local-file seek preview is user-initiated, one tiny paused decoder: it is
// not optional background work, so playback buffering/startup pressure does
// not refuse or tear it down (owner: preview needed a pause or failed for
// seconds after opening a film or seeking). Multiview and the exclusive
// export/conversion slot still apply.
function TryAcquireLocalPreviewWork(out Lease: IMediaWorkLease): Boolean;
function LocalPreviewShouldYield: Boolean;
function MediaWorkShouldYield(Kind: TMediaWorkKind): Boolean;
procedure SetMediaForeground(Active, Heavy, Buffering: Boolean);
procedure SetMultiviewForeground(Inputs:Integer;Buffering:Boolean);
function MediaWorkSnapshot: TMediaWorkSnapshot;

implementation

uses Winapi.Windows, System.SysUtils, System.SyncObjs;

type
  TMediaWorkLease = class(TInterfacedObject, IMediaWorkLease)
  private
    FKind: TMediaWorkKind;
    FAcquired: Boolean;
  public
    constructor Create(Kind: TMediaWorkKind);
    destructor Destroy; override;
  end;

var
  Guard: TCriticalSection;
  State: TMediaWorkSnapshot;
  PressureUntil: UInt64;
  MainActive, MainHeavy, MainBuffering, MultiBuffering: Boolean;

constructor TMediaWorkLease.Create(Kind: TMediaWorkKind);
begin inherited Create; FKind := Kind; end;

destructor TMediaWorkLease.Destroy;
begin
  if FAcquired then
  begin
    Guard.Enter;
    try
      if State.Jobs[FKind] > 0 then Dec(State.Jobs[FKind]);
    finally Guard.Leave; end;
  end;
  inherited;
end;

function PressureLocked: Boolean;
begin
  Result := State.Active and ((State.MultiviewInputs>1) or State.Buffering or
    (State.Heavy and State.Constrained) or (GetTickCount64 < PressureUntil));
end;

function TryAcquireMediaWork(Kind: TMediaWorkKind; out Lease: IMediaWorkLease): Boolean;
begin
  // Clear before taking the guard: destroying the caller's prior lease also
  // takes this guard. Failed admission never starts an untracked worker.
  Lease := nil;
  Result := False;
  var Owner := TMediaWorkLease.Create(Kind);
  try
    Guard.Enter;
    try
      if (Kind in [mwPreview, mwExport, mwConversion]) and PressureLocked then Exit;
      if (Kind in [mwPreview, mwExport, mwConversion]) and
        ((State.Jobs[mwPreview] + State.Jobs[mwExport] + State.Jobs[mwConversion]) > 0) then Exit;
      case Kind of
        mwArtwork: if State.Jobs[Kind] >= 2 then Exit;
        mwIndexing, mwPreview, mwExport, mwConversion, mwDownload:
          if State.Jobs[Kind] >= 1 then Exit;
      end;
      Inc(State.Jobs[Kind]); Owner.FAcquired := True;
      Lease := Owner; Owner := nil; Result := True;
    finally Guard.Leave; end;
  finally Owner.Free; end;
end;

function TryAcquireLocalPreviewWork(out Lease: IMediaWorkLease): Boolean;
begin
  Lease := nil;
  Result := False;
  var Owner := TMediaWorkLease.Create(mwPreview);
  try
    Guard.Enter;
    try
      if State.Active and (State.MultiviewInputs > 1) then Exit;
      if (State.Jobs[mwPreview] + State.Jobs[mwExport] + State.Jobs[mwConversion]) > 0 then Exit;
      Inc(State.Jobs[mwPreview]); Owner.FAcquired := True;
      Lease := Owner; Owner := nil; Result := True;
    finally Guard.Leave; end;
  finally Owner.Free; end;
end;

function LocalPreviewShouldYield: Boolean;
begin
  Guard.Enter;
  try Result := State.Active and (State.MultiviewInputs > 1);
  finally Guard.Leave; end;
end;

function MediaWorkShouldYield(Kind: TMediaWorkKind): Boolean;
begin
  Guard.Enter;
  try
    Result := PressureLocked;
    if Kind = mwArtwork then
      // Already cached visible art may still be painted. Only new optional
      // requests use this signal; catalog counts never wait for images.
      Result := State.Active and ((State.MultiviewInputs>1) or State.Buffering or (GetTickCount64 < PressureUntil));
  finally Guard.Leave; end;
end;

procedure RefreshForeground;
begin
  State.Active:=MainActive or (State.MultiviewInputs>0);
  State.Heavy:=MainHeavy or (State.MultiviewInputs>1);
  State.Buffering:=MainBuffering or MultiBuffering;
  if State.Active and State.Buffering then PressureUntil:=GetTickCount64+2500
  else if not State.Active then PressureUntil:=0;
end;

procedure SetMediaForeground(Active,Heavy,Buffering:Boolean);
begin
  Guard.Enter;
  try
    MainActive:=Active; MainHeavy:=Heavy and Active; MainBuffering:=Buffering and Active;
    RefreshForeground;
  finally Guard.Leave; end;
end;

procedure SetMultiviewForeground(Inputs:Integer;Buffering:Boolean);
begin
  Guard.Enter;
  try
    if Inputs<0 then Inputs:=0 else if Inputs>4 then Inputs:=4;
    State.MultiviewInputs:=Inputs; MultiBuffering:=Buffering and (Inputs>0);
    RefreshForeground;
  finally Guard.Leave; end;
end;

function MediaWorkSnapshot: TMediaWorkSnapshot;
begin Guard.Enter; try Result := State; finally Guard.Leave; end; end;

procedure InitializeBudget;
var Memory: TMemoryStatusEx; CPU: TSystemInfo;
begin
  Guard := TCriticalSection.Create;
  Memory := Default(TMemoryStatusEx); Memory.dwLength := SizeOf(Memory);
  GetSystemInfo(CPU);
  State.Constrained := CPU.dwNumberOfProcessors <= 2;
  if GlobalMemoryStatusEx(Memory) then
    State.Constrained := State.Constrained or (Memory.ullTotalPhys < UInt64(4) * 1024 * 1024 * 1024);
end;

initialization
  InitializeBudget;
finalization
  // DPR joins export/conversion/library workers before unit finalization.
  Guard.Free;
end.
