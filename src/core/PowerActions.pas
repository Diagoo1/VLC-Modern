unit PowerActions;

// Power helpers for the "after playback" and scheduled actions, plus the
// display/sleep inhibitor used while media plays. Windows 7 SP1 APIs only;
// no elevation: SE_SHUTDOWN_NAME is held (disabled) by every interactive user.

interface

function SuspendComputer(Hibernate: Boolean): Boolean;
// Starts the standard Windows shutdown countdown (cancellable with
// CancelPendingShutdown or "shutdown /a").
function ShutdownComputer(DelaySeconds: Cardinal; const Reason: string): Boolean;
function CancelPendingShutdown: Boolean;
function HibernateAvailable: Boolean;
// 0 = nothing requested, 1 = keep the system awake, 2 = system and display.
procedure SetPlaybackPowerRequest(Level: Integer);

implementation

uses Winapi.Windows, System.SysUtils;

const
  ES_SYSTEM_REQUIRED_ = $00000001;
  ES_DISPLAY_REQUIRED_ = $00000002;
  ES_CONTINUOUS_ = $80000000;
  SHTDN_REASON_MAJOR_OTHER = $00000000;
  SHTDN_REASON_FLAG_PLANNED = $80000000;

type
  TSetSuspendState = function(Hibernate, ForceCritical, DisableWakeEvent: BOOLEAN): BOOLEAN; stdcall;
  TIsPwrHibernateAllowed = function: BOOLEAN; stdcall;

var
  CurrentLevel: Integer = 0;

function InitiateSystemShutdownExW(lpMachineName, lpMessage: PWideChar; dwTimeout: DWORD;
  bForceAppsClosed, bRebootAfterShutdown: BOOL; dwReason: DWORD): BOOL; stdcall; external advapi32;
function AbortSystemShutdownW(lpMachineName: PWideChar): BOOL; stdcall; external advapi32;

function EnableShutdownPrivilege: Boolean;
var Token: THandle; Privileges: TTokenPrivileges; Ignored: DWORD;
begin
  Result := False;
  if not OpenProcessToken(GetCurrentProcess, TOKEN_ADJUST_PRIVILEGES or TOKEN_QUERY, Token) then Exit;
  try
    if not LookupPrivilegeValue(nil, 'SeShutdownPrivilege', Privileges.Privileges[0].Luid) then Exit;
    Privileges.PrivilegeCount := 1;
    Privileges.Privileges[0].Attributes := SE_PRIVILEGE_ENABLED;
    Ignored := 0;
    Result := AdjustTokenPrivileges(Token, False, Privileges, 0, nil, Ignored) and
      (GetLastError = ERROR_SUCCESS);
  finally CloseHandle(Token); end;
end;

function PowrProf(const Name: string): Pointer;
var Module: HMODULE;
begin
  Module := GetModuleHandle('powrprof.dll');
  if Module = 0 then Module := LoadLibrary('powrprof.dll');
  if Module = 0 then Exit(nil);
  Result := GetProcAddress(Module, PChar(Name));
end;

function HibernateAvailable: Boolean;
var Allowed: TIsPwrHibernateAllowed;
begin
  @Allowed := PowrProf('IsPwrHibernateAllowed');
  Result := Assigned(Allowed) and Allowed;
end;

function SuspendComputer(Hibernate: Boolean): Boolean;
var Suspend: TSetSuspendState;
begin
  @Suspend := PowrProf('SetSuspendState');
  if not Assigned(Suspend) then Exit(False);
  EnableShutdownPrivilege;
  Result := Suspend(Hibernate, False, False);
end;

function ShutdownComputer(DelaySeconds: Cardinal; const Reason: string): Boolean;
begin
  EnableShutdownPrivilege;
  // Not forced: Windows asks applications with unsaved work, as with Start > Shut down.
  Result := InitiateSystemShutdownExW(nil, PWideChar(Reason), DelaySeconds, False, False,
    SHTDN_REASON_MAJOR_OTHER or SHTDN_REASON_FLAG_PLANNED);
end;

function CancelPendingShutdown: Boolean;
begin
  EnableShutdownPrivilege;
  Result := AbortSystemShutdownW(nil);
end;

procedure SetPlaybackPowerRequest(Level: Integer);
begin
  if Level = CurrentLevel then Exit;
  CurrentLevel := Level;
  case Level of
    1: SetThreadExecutionState(ES_CONTINUOUS_ or ES_SYSTEM_REQUIRED_);
    2: SetThreadExecutionState(ES_CONTINUOUS_ or ES_SYSTEM_REQUIRED_ or ES_DISPLAY_REQUIRED_);
  else
    SetThreadExecutionState(ES_CONTINUOUS_);
  end;
end;

end.
