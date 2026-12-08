unit IPTVSubsystem;

interface

uses System.SysUtils;

// The core player never opens IPTV storage during startup. Only an explicit
// IPTV request invokes this on a worker, before constructing its form/services.
function EnsureIPTVSubsystemReady(const Cancel: TFunc<Boolean> = nil): Boolean;
function IPTVSubsystemReady: Boolean;
function IPTVSubsystemError: string;
function IPTVSubsystemNotice: string;
function IPTVActiveProfile: string;
procedure CacheIPTVActiveProfile(const ID: string);
// Call after all consumers have stopped. It is harmless if IPTV was never used.
procedure ReleaseIPTVSubsystem;

implementation

uses System.Classes, Winapi.Windows, System.SyncObjs, IPTVLibraryBackup, IPTVUserStateQueue,
  IPTVLibraryServices, IPTVLibraryRuntime;

var CompactionStarted: Integer = 0;

var
  InitLock, StatusLock: TCriticalSection;
  Ready: Integer;
  ErrorText, NoticeText, ProfileID: string;

function IPTVSubsystemReady: Boolean;
begin Result := InterlockedCompareExchange(Ready, 0, 0) = 1; end;

function IPTVSubsystemError: string;
begin
  StatusLock.Enter;
  try Result := ErrorText; finally StatusLock.Leave; end;
end;

function IPTVSubsystemNotice: string;
begin
  StatusLock.Enter;
  try Result := NoticeText; finally StatusLock.Leave; end;
end;

function IPTVActiveProfile: string;
begin
  StatusLock.Enter;
  try Result := ProfileID; finally StatusLock.Leave; end;
  if Result = '' then Result := 'default';
end;

procedure CacheIPTVActiveProfile(const ID: string);
begin
  StatusLock.Enter;
  try ProfileID := ID; finally StatusLock.Leave; end;
end;

function EnsureIPTVSubsystemReady(const Cancel: TFunc<Boolean>): Boolean;
begin
  if IPTVSubsystemReady then Exit(True);
  Result := False;
  InitLock.Enter;
  try
    if IPTVSubsystemReady then Exit(True);
    var MessageText := '';
    var RestoreNotice := '';
    try
      if Assigned(Cancel) and Cancel() then Exit;
      if not ApplyPendingIPTVLibraryRestore(RestoreNotice) then
        raise EInvalidOperation.Create(RestoreNotice);
      if Assigned(Cancel) and Cancel() then raise EAbort.Create('IPTV initialization cancelled');
      if not AcquireIPTVStateWriterLease then
        raise EInvalidOperation.Create(IPTVUserStateStatus.LastError);
      if not ReplayIPTVUserStateJournal(Cancel) then
        raise EInvalidOperation.Create(IPTVUserStateStatus.LastError);
      if Assigned(Cancel) and Cancel() then raise EAbort.Create('IPTV initialization cancelled');
      // Once per run, before any other library writer starts: drop playback
      // pages orphaned by older builds and compact only when most of the
      // file is free space (a one-time cost after updating).
      if InterlockedExchange(CompactionStarted, 1) = 0 then CompactIPTVLibraryStorage;
      // This also validates/open-migrates the DB while it is still off the UI.
      CacheIPTVActiveProfile(TLibraryIndex.ActiveProfile);
      StatusLock.Enter;
      try ErrorText := ''; NoticeText := RestoreNotice; finally StatusLock.Leave; end;
      InterlockedExchange(Ready, 1);
      Result := True;
    except
      on E: EAbort do MessageText := 'IPTV initialization was cancelled.';
      on E: EInvalidOperation do MessageText := E.Message;
      on E: Exception do MessageText := 'The IPTV library is unavailable. Check its data directory or recovery files. Local playback remains available.';
    end;
    if not Result then
    begin
      ReleaseIPTVStateWriterLease;
      ReleaseIPTVLibrarySession;
      StatusLock.Enter;
      try ErrorText := MessageText; NoticeText := ''; finally StatusLock.Leave; end;
    end;
  finally InitLock.Leave; end;
end;

procedure ReleaseIPTVSubsystem;
begin
  InitLock.Enter;
  try
    InterlockedExchange(Ready, 0);
    ReleaseIPTVStateWriterLease;
    ReleaseIPTVLibrarySession;
  finally InitLock.Leave; end;
end;

initialization
  // Locks only; no DLL, directory, database, network, restore or worker startup.
  InitLock := TCriticalSection.Create;
  StatusLock := TCriticalSection.Create;
finalization
  // DPR joins workers before reaching finalization.
  InitLock.Free;
  StatusLock.Free;
end.
