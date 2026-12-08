unit IPTVDVRService;

{$ALIGN 8}

interface

uses Winapi.Windows, System.SysUtils;

// Consumed before VCL/InstanceBroker. Exact opaque IDs only; ordinary launches
// never install, start or configure an OS service.
function TryRunIPTVDVRServiceCommand(out ExitCode:Integer):Boolean;
// UI dispatch after explicit configuration/choice. Returns after launching the
// native UAC helper, not a fabricated service-install success.
function LaunchIPTVDVRServiceAction(Owner:HWND;const Action,ID:string;out ErrorCode:string):Boolean;
function IPTVDVRNativeServiceState(const ID:string):string;

implementation

uses IPTVSecrets, Winapi.ActiveX, Winapi.ShellAPI, System.Classes, System.IOUtils, System.SyncObjs,
  System.Win.Registry, System.StrUtils, System.RegularExpressions, System.Math,
  IPTVDVRServiceConfig, IPTVDVRPlanner, IPTVDVRPathGuard, MediaToolProcess, MediaToolToken;

const ScConnect=$0001;ScCreate=$0002;ServiceQueryConfig=$0001;ServiceChangeConfig=$0002;
  ServiceQueryStatus=$0004;ServiceStart=$0010;ServiceStop=$0020;ServiceDelete=$00010000;
  ServiceOwnProcess=$10;ServiceAutoStart=2;ServiceErrorNormal=1;ServiceNoChange=$FFFFFFFF;
  ServiceStopped=1;ServiceStartPending=2;ServiceStopPending=3;ServiceRunning=4;
  ServiceAcceptStop=1;ServiceAcceptShutdown=4;ServiceControlStop=1;ServiceControlInterrogate=4;ServiceControlShutdown=5;
  ServiceConfigDelayedAutoStart=3;ServiceConfigDescription=1;

type
  TDVRServiceStatus=record ServiceType,CurrentState,ControlsAccepted,Win32ExitCode,
    ServiceSpecificExitCode,CheckPoint,WaitHint:DWORD;end;
  TDVRServiceConfig=record ServiceType,StartType,ErrorControl:DWORD;BinaryPath,LoadOrderGroup:PWideChar;
    TagID:DWORD;Dependencies,StartName,DisplayName:PWideChar;end;
  PDVRServiceConfig=^TDVRServiceConfig;
  TDVRServiceMain=procedure(Count:DWORD;Arguments:Pointer);stdcall;
  TDVRServiceTable=record Name:PWideChar;Main:TDVRServiceMain;end;
  TDVRServiceHandler=function(Control,EventType:DWORD;EventData,Context:Pointer):DWORD;stdcall;
  TDVRUnicodeString=record Length,MaximumLength:Word;Buffer:PWideChar;end;
  PDVRUnicodeString=^TDVRUnicodeString;
  TDVRLSAAttributes=record Length:ULONG;RootDirectory:THandle;ObjectName:Pointer;Attributes:ULONG;
    SecurityDescriptor,SecurityQualityOfService:Pointer;end;
  TDVRCredUI=record Size:DWORD;Parent:HWND;MessageText,CaptionText:PWideChar;Banner:HBITMAP;end;
  EServiceFailure=class(Exception);

function DVROpenSCManager(Machine,Database:PWideChar;Access:DWORD):THandle;stdcall;external advapi32 name 'OpenSCManagerW';
function DVROpenService(Manager:THandle;Name:PWideChar;Access:DWORD):THandle;stdcall;external advapi32 name 'OpenServiceW';
function DVRCloseService(Handle:THandle):BOOL;stdcall;external advapi32 name 'CloseServiceHandle';
function DVRCreateService(Manager:THandle;Name,DisplayName:PWideChar;Access,Kind,Start,Error:DWORD;
  Binary,Group:PWideChar;Tag:Pointer;Dependencies,Account,Password:PWideChar):THandle;stdcall;
  external advapi32 name 'CreateServiceW';
function DVRChangeService(Handle:THandle;Kind,Start,Error:DWORD;Binary,Group:PWideChar;Tag:Pointer;
  Dependencies,Account,Password,DisplayName:PWideChar):BOOL;stdcall;external advapi32 name 'ChangeServiceConfigW';
function DVRChangeService2(Handle:THandle;Level:DWORD;Info:Pointer):BOOL;stdcall;external advapi32 name 'ChangeServiceConfig2W';
function DVRQueryService(Handle:THandle;Buffer:Pointer;Size:DWORD;out Needed:DWORD):BOOL;stdcall;external advapi32 name 'QueryServiceConfigW';
function DVRQueryStatus(Handle:THandle;out Status:TDVRServiceStatus):BOOL;stdcall;external advapi32 name 'QueryServiceStatus';
function DVRStartService(Handle:THandle;Count:DWORD;Arguments:Pointer):BOOL;stdcall;external advapi32 name 'StartServiceW';
function DVRControlService(Handle:THandle;Control:DWORD;out Status:TDVRServiceStatus):BOOL;stdcall;external advapi32 name 'ControlService';
function DVRDeleteService(Handle:THandle):BOOL;stdcall;external advapi32 name 'DeleteService';
function DVRServiceDispatcher(Table:Pointer):BOOL;stdcall;external advapi32 name 'StartServiceCtrlDispatcherW';
function DVRRegisterHandler(Name:PWideChar;Handler:TDVRServiceHandler;Context:Pointer):THandle;stdcall;
  external advapi32 name 'RegisterServiceCtrlHandlerExW';
function DVRSetStatus(Handle:THandle;const Status:TDVRServiceStatus):BOOL;stdcall;external advapi32 name 'SetServiceStatus';
function DVRStringSID(Text:PWideChar;out SID:PSID):BOOL;stdcall;external advapi32 name 'ConvertStringSidToSidW';
function DVRLSAOpen(SystemName:Pointer;var Attributes:TDVRLSAAttributes;Access:ULONG;out Policy:THandle):LongInt;stdcall;
  external advapi32 name 'LsaOpenPolicy';
function DVRLSAClose(Policy:THandle):LongInt;stdcall;external advapi32 name 'LsaClose';
function DVRLSAEnumerate(Policy:THandle;SID:PSID;out Rights:Pointer;out Count:ULONG):LongInt;stdcall;
  external advapi32 name 'LsaEnumerateAccountRights';
function DVRLSAAdd(Policy:THandle;SID:PSID;Rights:Pointer;Count:ULONG):LongInt;stdcall;external advapi32 name 'LsaAddAccountRights';
function DVRLSARemove(Policy:THandle;SID:PSID;All:BOOL;Rights:Pointer;Count:ULONG):LongInt;stdcall;
  external advapi32 name 'LsaRemoveAccountRights';
function DVRLSAFree(Buffer:Pointer):LongInt;stdcall;external advapi32 name 'LsaFreeMemory';
function DVRLSAWinError(Status:LongInt):ULONG;stdcall;external advapi32 name 'LsaNtStatusToWinError';
function DVRCredPrompt(var Info:TDVRCredUI;AuthError:DWORD;var PackageID:ULONG;Input:Pointer;InputBytes:ULONG;
  out Output:Pointer;out OutputBytes:ULONG;var Save:BOOL;Flags:DWORD):DWORD;stdcall;
  external 'credui.dll' name 'CredUIPromptForWindowsCredentialsW';
function DVRCredPack(Flags:DWORD;UserName,Password:PWideChar;Buffer:Pointer;var Bytes:DWORD):BOOL;stdcall;
  external 'credui.dll' name 'CredPackAuthenticationBufferW';
function DVRCredUnpack(Flags:DWORD;Buffer:Pointer;Bytes:DWORD;UserName:PWideChar;var UserChars:DWORD;
  Domain:PWideChar;var DomainChars:DWORD;Password:PWideChar;var PasswordChars:DWORD):BOOL;stdcall;
  external 'credui.dll' name 'CredUnPackAuthenticationBufferW';
function DVRLogon(UserName,Domain,Password:PWideChar;Kind,Provider:DWORD;out Token:THandle):BOOL;stdcall;
  external advapi32 name 'LogonUserW';
function DVROpenCurrentUser(Access:DWORD;out Key:HKEY):LongInt;stdcall;external advapi32 name 'RegOpenCurrentUser';
function DVROverrideKey(Key,Replacement:HKEY):LongInt;stdcall;external advapi32 name 'RegOverridePredefKey';

var ServiceID,ServiceNameText:string;ServiceStopEvent:TEvent;ServiceStatusHandle:THandle;
  ServiceCheckpoint:Integer;ServiceStopping:Integer;ServiceExitCode:Integer;
  ServiceReportedState:Integer;

procedure ReducedStatus(const ID,Code:string;NativeCode:Cardinal=0);
begin
  RunIPTVDVRRestrictedFileAction(procedure begin WriteIPTVDVRServiceStatus(ID,Code,NativeCode);end);
end;

procedure ClearStopMarker(const ID:string);
begin
  var Removed:=False;
  var Ran:=RunIPTVDVRRestrictedFileAction(procedure
    begin
      var Path:=IPTVDVRStopPath(ID);Removed:=not TFile.Exists(Path) or System.SysUtils.DeleteFile(Path);
    end);
  if not Ran or not Removed then raise EServiceFailure.Create('dvr-stop-marker-inaccessible');
end;

function DisableReduced(const ID:string):Boolean;
begin
  var Disabled:=False;
  Result:=RunIPTVDVRRestrictedFileAction(procedure begin Disabled:=DisableIPTVDVRConfiguration(ID);end) and Disabled;
end;

function BinaryCommand(const Config:TIPTVDVRConfig):string;
begin
  if (Pos('"',Config.Executable)>0) or (Pos(#0,Config.Executable)>0) then raise EServiceFailure.Create('dvr-invalid-executable');
  Result:='"'+Config.Executable+'" --iptv-dvr-service '+Config.ID;
end;

function RegistryPath(const ID:string):string;
begin Result:='SYSTEM\CurrentControlSet\Services\'+IPTVDVRServiceName(ID)+'\Parameters';end;

procedure SaveInstalledBinding(const Config:TIPTVDVRConfig;AddedService,AddedQuota:Boolean);
begin
  var Registry:=TRegistry.Create(KEY_READ or KEY_WRITE or KEY_WOW64_64KEY);
  try
    Registry.RootKey:=HKEY_LOCAL_MACHINE;
    if not Registry.OpenKey(RegistryPath(Config.ID),True) then RaiseLastOSError;
    // Only the elevated explicit installer can replace this machine binding.
    // It contains no provider passwords, locators, DPAPI blobs or Windows secret.
    Registry.WriteString('OwnerSID',Config.OwnerSID);Registry.WriteString('Executable',Config.Executable);
    Registry.WriteString('ExecutableSHA256',Config.ExecutableSHA256);
    Registry.WriteString('DataRoot',Config.DataRoot);Registry.WriteString('CacheRoot',Config.CacheRoot);
    var OldService:=Registry.ValueExists('AddedServiceLogon') and Registry.ReadBool('AddedServiceLogon');
    var OldQuota:=Registry.ValueExists('AddedIncreaseQuota') and Registry.ReadBool('AddedIncreaseQuota');
    Registry.WriteBool('AddedServiceLogon',AddedService or OldService);
    Registry.WriteBool('AddedIncreaseQuota',AddedQuota or OldQuota);
  finally Registry.Free;end;
end;

function InstalledBindingMatches(const Config:TIPTVDVRConfig):Boolean;
begin
  Result:=False;var Registry:=TRegistry.Create(KEY_READ or KEY_WOW64_64KEY);
  try
    try
      Registry.RootKey:=HKEY_LOCAL_MACHINE;if not Registry.OpenKeyReadOnly(RegistryPath(Config.ID)) then Exit;
      Result:=(Registry.ReadString('OwnerSID')=Config.OwnerSID) and
        SameText(Registry.ReadString('Executable'),Config.Executable) and
        (Registry.ReadString('ExecutableSHA256')=Config.ExecutableSHA256) and
        SameText(Registry.ReadString('DataRoot'),Config.DataRoot) and
        SameText(Registry.ReadString('CacheRoot'),Config.CacheRoot);
    except Result:=False;end;
  finally Registry.Free;end;
end;

function ServiceIdentityMatches(Handle:THandle;const Config:TIPTVDVRConfig):Boolean;
begin
  Result:=False;var Needed:DWORD:=0;DVRQueryService(Handle,nil,0,Needed);
  if (Needed<SizeOf(TDVRServiceConfig)) or (Needed>65536) then Exit;
  var Buffer:TBytes;SetLength(Buffer,Needed);
  if not DVRQueryService(Handle,@Buffer[0],Needed,Needed) then Exit;
  var Data:=PDVRServiceConfig(@Buffer[0]);
  Result:=(Data.ServiceType=ServiceOwnProcess) and
    SameText(string(Data.BinaryPath),BinaryCommand(Config)) and
    SameText(string(Data.StartName),Config.AccountName);
end;

procedure Checked(Value:Boolean);
begin if not Value then RaiseLastOSError;end;
procedure CheckedLSA(Value:LongInt);
begin if Value<>0 then begin SetLastError(DVRLSAWinError(Value));RaiseLastOSError;end;end;

procedure SetAccountRight(const SIDText,Name:string;Add:Boolean;out Changed:Boolean);
begin
  Changed:=False;var SID:PSID:=nil;var Policy:THandle:=0;
  Checked(DVRStringSID(PChar(SIDText),SID));
  try
    var Attributes:=Default(TDVRLSAAttributes);Attributes.Length:=SizeOf(Attributes);
    CheckedLSA(DVRLSAOpen(nil,Attributes,$800 or $10,Policy));
    var Rights:Pointer:=nil;var Count:ULONG:=0;var Exists:=False;
    var Status:=DVRLSAEnumerate(Policy,SID,Rights,Count);
    if (Status<>0) and (DVRLSAWinError(Status)<>ERROR_FILE_NOT_FOUND) then CheckedLSA(Status);
    if Status=0 then
    try
      if Count>4096 then raise EServiceFailure.Create('dvr-account-rights-limit');
      for var I:=0 to Integer(Count)-1 do
      begin
        var Right:=PDVRUnicodeString(NativeUInt(Rights)+NativeUInt(I)*SizeOf(TDVRUnicodeString));
        var Text:string;SetString(Text,Right.Buffer,Right.Length div SizeOf(WideChar));
        if SameText(Text,Name) then Exists:=True;
      end;
    finally DVRLSAFree(Rights);end;
    if Exists=Add then Exit;
    var Right:TDVRUnicodeString;Right.Buffer:=PChar(Name);
    Right.Length:=Length(Name)*SizeOf(WideChar);Right.MaximumLength:=Right.Length+SizeOf(WideChar);
    if Add then CheckedLSA(DVRLSAAdd(Policy,SID,@Right,1))
    else CheckedLSA(DVRLSARemove(Policy,SID,False,@Right,1));
    Changed:=True;
  finally if Policy<>0 then DVRLSAClose(Policy);if SID<>nil then LocalFree(HLOCAL(SID));end;
end;

procedure WaitStopped(Handle:THandle);
begin
  var Status:TDVRServiceStatus;Checked(DVRQueryStatus(Handle,Status));
  if Status.CurrentState=ServiceStopped then Exit;
  if not DVRControlService(Handle,ServiceControlStop,Status) and
    (GetLastError<>ERROR_SERVICE_NOT_ACTIVE) then RaiseLastOSError;
  var Deadline:=GetTickCount64+60000;
  repeat
    Checked(DVRQueryStatus(Handle,Status));if Status.CurrentState=ServiceStopped then Exit;
    if GetTickCount64>=Deadline then raise EServiceFailure.Create('dvr-stop-timeout');Sleep(100);
  until False;
end;

function InstallWithCredentials(const Config:TIPTVDVRConfig;out ErrorCode:string):Boolean;
begin
  Result:=False;ErrorCode:='dvr-install-cancelled';
  if not IsIPTVDVRProtectedExecutable(Config.Executable) then
  begin ErrorCode:='dvr-protected-installation-directory-required';Exit;end;
  var Info:=Default(TDVRCredUI);Info.Size:=SizeOf(Info);
  var Caption:='VLC Modern — background DVR';
  var MessageText:='Use the Windows password for '+Config.AccountName+
    '. The service runs after logout as this account. The password is passed only to Windows Service Control Manager.';
  Info.CaptionText:=PChar(Caption);Info.MessageText:=PChar(MessageText);
  var UserName,Domain,Password:array[0..512] of WideChar;
  FillChar(UserName,SizeOf(UserName),0);FillChar(Domain,SizeOf(Domain),0);FillChar(Password,SizeOf(Password),0);
  var CredentialPayload:TBytes;var Needed:DWORD:=0;
  DVRCredPack(0,PChar(Config.AccountName),'',nil,Needed);
  if (Needed=0) or (Needed>65536) then begin ErrorCode:='dvr-credential-pack-failed';Exit;end;
  SetLength(CredentialPayload,Needed);Checked(DVRCredPack(0,PChar(Config.AccountName),'',@CredentialPayload[0],Needed));
  var Auth:Pointer:=nil;var AuthBytes,PackageID:ULONG;var Save:BOOL:=False;PackageID:=0;AuthBytes:=0;
  var Manager,Service,Token:THandle;Manager:=0;Service:=0;Token:=0;
  var AddedService:=False;var AddedQuota:=False;var Created:=False;var Installed:=False;
  var Executable:TFileStream:=nil;
  try
    try
      var Code:=DVRCredPrompt(Info,0,PackageID,@CredentialPayload[0],Needed,Auth,AuthBytes,Save,1); // CREDUIWIN_GENERIC; never save.
      if Code=ERROR_CANCELLED then Exit;
      if Code<>0 then begin SetLastError(Code);RaiseLastOSError;end;
      if (Auth=nil) or (AuthBytes=0) or (AuthBytes>65536) then raise EServiceFailure.Create('dvr-credentials-invalid');
      var UserChars:DWORD:=Length(UserName);var DomainChars:DWORD:=Length(Domain);var PasswordChars:DWORD:=Length(Password);
      Checked(DVRCredUnpack(0,Auth,AuthBytes,@UserName[0],UserChars,@Domain[0],DomainChars,@Password[0],PasswordChars));
      if Password[0]=#0 then raise EServiceFailure.Create('dvr-windows-password-required');
      var Login:string:=PWideChar(@UserName[0]);var Realm:string:=PWideChar(@Domain[0]);
      var At:=Pos('\',Login);
      if At>0 then begin Realm:=Copy(Login,1,At-1);Login:=Copy(Login,At+1,MaxInt);end;
      var DomainPointer:PWideChar:=nil;if Realm<>'' then DomainPointer:=PChar(Realm);
      Checked(DVRLogon(PChar(Login),DomainPointer,@Password[0],2,0,Token));
      if IPTVDVRTokenSID(Token)<>Config.OwnerSID then raise EServiceFailure.Create('dvr-same-owner-account-required');
      CloseHandle(Token);Token:=0;
      Executable:=AcquireIPTVDVRExecutable(Config);
      Manager:=DVROpenSCManager(nil,nil,ScConnect or ScCreate);Checked(Manager<>0);
      Service:=DVROpenService(Manager,PChar(IPTVDVRServiceName(Config.ID)),ServiceQueryConfig or ServiceQueryStatus or
        ServiceChangeConfig or ServiceStart or ServiceStop or ServiceDelete);
      if (Service=0) and (GetLastError<>ERROR_SERVICE_DOES_NOT_EXIST) then RaiseLastOSError;
      if (Service<>0) and not ServiceIdentityMatches(Service,Config) then raise EServiceFailure.Create('dvr-service-identity-mismatch');
      if Service<>0 then WaitStopped(Service);
      // SCM needs service logon; CreateProcessAsUser needs increase-quota for
      // the restricted same-owner child. No debug/backup/assign-primary grant.
      SetAccountRight(Config.OwnerSID,'SeServiceLogonRight',True,AddedService);
      SetAccountRight(Config.OwnerSID,'SeIncreaseQuotaPrivilege',True,AddedQuota);
      var Binary:=BinaryCommand(Config);var Name:=IPTVDVRServiceName(Config.ID);
      if Service=0 then
      begin
        Service:=DVRCreateService(Manager,PChar(Name),'VLC Modern background DVR',ServiceQueryConfig or ServiceQueryStatus or
          ServiceChangeConfig or ServiceStart or ServiceStop or ServiceDelete,ServiceOwnProcess,ServiceAutoStart,ServiceErrorNormal,
          PChar(Binary),nil,nil,nil,PChar(Config.AccountName),@Password[0]);
        Checked(Service<>0);Created:=True;
      end
      else Checked(DVRChangeService(Service,ServiceOwnProcess,ServiceAutoStart,ServiceErrorNormal,
        PChar(Binary),nil,nil,nil,PChar(Config.AccountName),@Password[0],nil));
      var Delayed:BOOL:=True;Checked(DVRChangeService2(Service,ServiceConfigDelayedAutoStart,@Delayed));
      var Description:PWideChar:='Records only explicitly consented VLC Modern recurring/EPG rules under their Windows owner. Includes a restricted worker and current channel-policy checks.';
      Checked(DVRChangeService2(Service,ServiceConfigDescription,@Description));
      if not ServiceIdentityMatches(Service,Config) then raise EServiceFailure.Create('dvr-service-readback-mismatch');
      SaveInstalledBinding(Config,AddedService,AddedQuota);Installed:=True;
      ClearStopMarker(Config.ID);
      Checked(DVRStartService(Service,0,nil));Result:=True;ErrorCode:='dvr-service-installed-starting';
    except
      on E:EOSError do ErrorCode:='dvr-native-install-error-'+UIntToStr(E.ErrorCode);
      on E:EServiceFailure do ErrorCode:=E.Message;
      on E:Exception do ErrorCode:='dvr-install-failed';
    end;
  finally
    if not Installed then
    begin
      if Created and (Service<>0) then DVRDeleteService(Service);
      var Ignored:Boolean;
      if AddedQuota then try SetAccountRight(Config.OwnerSID,'SeIncreaseQuotaPrivilege',False,Ignored);except end;
      if AddedService then try SetAccountRight(Config.OwnerSID,'SeServiceLogonRight',False,Ignored);except end;
    end;
    if Token<>0 then CloseHandle(Token);
    if Service<>0 then DVRCloseService(Service);if Manager<>0 then DVRCloseService(Manager);
    Executable.Free;SecureZeroMemory(@Password[0],SizeOf(Password));
    if Length(CredentialPayload)>0 then SecureZeroMemory(@CredentialPayload[0],Length(CredentialPayload));
    if Auth<>nil then begin if AuthBytes<=65536 then SecureZeroMemory(Auth,AuthBytes);CoTaskMemFree(Auth);end;
  end;
end;

function ControlInstalled(const Config:TIPTVDVRConfig;const Action:string;out ErrorCode:string):Boolean;
begin
  Result:=False;ErrorCode:='dvr-service-control-failed';
  var Manager:=DVROpenSCManager(nil,nil,ScConnect);if Manager=0 then Exit;
  var Service:THandle:=0;
  try
    try
      var Access:=ServiceQueryConfig or ServiceQueryStatus;
      if Action='start' then Access:=Access or ServiceStart else Access:=Access or ServiceStop;
      if Action='remove' then Access:=Access or ServiceDelete;
      Service:=DVROpenService(Manager,PChar(IPTVDVRServiceName(Config.ID)),Access);
      if (Service=0) and (Action='remove') and (GetLastError=ERROR_SERVICE_DOES_NOT_EXIST) then
      begin
        Result:=DisableReduced(Config.ID);
        if Result then ErrorCode:='dvr-service-not-installed' else ErrorCode:='dvr-config-disable-failed';Exit;
      end;
      Checked(Service<>0);
      if not ServiceIdentityMatches(Service,Config) then raise EServiceFailure.Create('dvr-service-identity-mismatch');
      if Action='start' then
      begin
        if not Config.Enabled or not InstalledBindingMatches(Config) then raise EServiceFailure.Create('dvr-reconfigure-required');
        var Executable:=AcquireIPTVDVRExecutable(Config);
        try
          if not IsIPTVDVRProtectedExecutable(Config.Executable) then
            raise EServiceFailure.Create('dvr-protected-installation-directory-required');
          ClearStopMarker(Config.ID);
          if not DVRStartService(Service,0,nil) and (GetLastError<>ERROR_SERVICE_ALREADY_RUNNING) then RaiseLastOSError;
        finally Executable.Free;end;
        ErrorCode:='dvr-service-starting';
      end
      else
      begin
        WaitStopped(Service);ErrorCode:='dvr-service-stopped';
        if Action='remove' then
        begin
          if not DisableReduced(Config.ID) then raise EServiceFailure.Create('dvr-config-disable-failed');
          Checked(DVRDeleteService(Service));
          // Account rights can be shared by other services installed later.
          // Do not silently revoke an account-wide right during uninstall.
          // The administrator can review/remove these account rights through
          // Local Security Policy after checking its other installed services.
          ErrorCode:='dvr-service-removed';
        end;
      end;
      Result:=True;
    except
      on E:EOSError do ErrorCode:='dvr-native-control-error-'+UIntToStr(E.ErrorCode);
      on E:EServiceFailure do ErrorCode:=E.Message;
      on E:Exception do ErrorCode:='dvr-service-control-failed';
    end;
  finally if Service<>0 then DVRCloseService(Service);DVRCloseService(Manager);end;
end;

function IPTVDVRNativeServiceState(const ID:string):string;
begin
  Result:='dvr-not-installed';var Manager:THandle:=0;var Service:THandle:=0;
  try
    try
      Manager:=DVROpenSCManager(nil,nil,ScConnect);if Manager=0 then Exit('dvr-service-status-denied');
      Service:=DVROpenService(Manager,PChar(IPTVDVRServiceName(ID)),ServiceQueryStatus);
      if Service=0 then Exit;
      var Status:TDVRServiceStatus;if not DVRQueryStatus(Service,Status) then Exit('dvr-service-status-unavailable');
      case Status.CurrentState of
        ServiceStopped:Result:='dvr-stopped';ServiceStartPending:Result:='dvr-starting';
        ServiceStopPending:Result:='dvr-stopping';ServiceRunning:Result:='dvr-running';
      else Result:='dvr-native-state-'+UIntToStr(Status.CurrentState);end;
    except Result:='dvr-service-status-unavailable';end;
  finally if Service<>0 then DVRCloseService(Service);if Manager<>0 then DVRCloseService(Manager);end;
end;

procedure ReportService(State,Error:DWORD);
begin
  InterlockedExchange(ServiceReportedState,Integer(State));
  var Status:=Default(TDVRServiceStatus);Status.ServiceType:=ServiceOwnProcess;
  Status.CurrentState:=State;Status.Win32ExitCode:=Error;
  if State=ServiceRunning then Status.ControlsAccepted:=ServiceAcceptStop or ServiceAcceptShutdown;
  if (State=ServiceStartPending) or (State=ServiceStopPending) then
  begin Status.CheckPoint:=InterlockedIncrement(ServiceCheckpoint);Status.WaitHint:=60000;end;
  DVRSetStatus(ServiceStatusHandle,Status);
end;

function ServiceHandler(Control,EventType:DWORD;EventData,Context:Pointer):DWORD;stdcall;
begin
  Result:=NO_ERROR;
  try
    var State:=InterlockedCompareExchange(ServiceReportedState,0,0);
    if State=ServiceStopped then Exit;
    if (Control=ServiceControlStop) or (Control=ServiceControlShutdown) then
    begin
      InterlockedExchange(ServiceStopping,1);ReportService(ServiceStopPending,NO_ERROR);
      ServiceStopEvent.SetEvent;
    end
    else if Control=ServiceControlInterrogate then ReportService(State,NO_ERROR);
  except Result:=ERROR_GEN_FAILURE;end;
end;

procedure ServiceMain(Count:DWORD;Arguments:Pointer);stdcall;
begin
  ServiceStatusHandle:=DVRRegisterHandler(PChar(ServiceNameText),ServiceHandler,nil);
  if ServiceStatusHandle=0 then begin ServiceExitCode:=GetLastError;Exit;end;
  ReportService(ServiceStartPending,NO_ERROR);var NativeError:Cardinal:=NO_ERROR;
  var Executable:TFileStream:=nil;
  try
    try
      var Config:TIPTVDVRConfig;var Error:string;
      if not ReadIPTVDVRConfiguration(ServiceID,Config,Error) or not Config.Enabled or
        not InstalledBindingMatches(Config) then raise EServiceFailure.Create('dvr-owner-profile-or-install-binding-invalid');
      Executable:=AcquireIPTVDVRExecutable(Config);
      ClearStopMarker(ServiceID);
      ReportService(ServiceRunning,NO_ERROR);ReducedStatus(ServiceID,'dvr-service-running');
      while ServiceStopEvent.WaitFor(0)<>wrSignaled do
      begin
        if not ReadIPTVDVRConfiguration(ServiceID,Config,Error) or not Config.Enabled or
          not InstalledBindingMatches(Config) then Break;
        var RunOptions:=DefaultMediaToolRunOptions(26*60*60*1000);
        RunOptions.RestrictCurrentUser:=True;RunOptions.MemoryLimitMB:=512;RunOptions.ProcessLimit:=1;
        var StopAt:UInt64:=0;var NextStatus:UInt64:=0;
        var Cancel:TFunc<Boolean>:=function:Boolean
          begin
            Result:=False;
            if ServiceStopEvent.WaitFor(0)<>wrSignaled then Exit;
            var Tick:=GetTickCount64;
            if StopAt=0 then
            begin
              StopAt:=Tick;
              RunIPTVDVRRestrictedFileAction(procedure
                begin TFile.WriteAllText(IPTVDVRStopPath(ServiceID),'stop',TEncoding.ASCII);end);
            end;
            if Tick>=NextStatus then begin ReportService(ServiceStopPending,NO_ERROR);NextStatus:=Tick+2000;end;
            // Recorder receives cooperative cancellation and can flush/release.
            // Contained process termination remains the bounded last resort.
            Result:=Tick-StopAt>=45000;
          end;
        var Run:TMediaToolRunResult;
        var OK:=RunMediaToolProcess(Config.Executable,['--iptv-dvr-planner',ServiceID],
          ExtractFileDir(Config.Executable),RunOptions,Cancel,nil,Run);
        if not OK and not Run.Cancelled then
          ReducedStatus(ServiceID,'dvr-restricted-worker-failed',Run.ExitCode);
        if ServiceStopEvent.WaitFor(15000)=wrSignaled then Break;
      end;
    except
      on E:EOSError do begin NativeError:=E.ErrorCode;ReducedStatus(ServiceID,'dvr-service-native-failed',NativeError);end;
      on E:Exception do begin NativeError:=ERROR_INVALID_DATA;ReducedStatus(ServiceID,'dvr-service-start-failed',NativeError);end;
    end;
  finally
    Executable.Free;ServiceExitCode:=NativeError;
    ReportService(ServiceStopped,NativeError);
  end;
end;

function LaunchIPTVDVRServiceAction(Owner:HWND;const Action,ID:string;out ErrorCode:string):Boolean;
begin
  Result:=False;ErrorCode:='dvr-invalid-action';
  if not TRegEx.IsMatch(ID,'\A[0-9a-f]{64}\z') or
    not ((Action='install') or (Action='start') or (Action='stop') or (Action='remove')) then Exit;
  var Parameters:='--iptv-dvr-'+Action+' '+ID;var Exe:=ExpandFileName(ParamStr(0));
  var Info:=Default(TShellExecuteInfo);Info.cbSize:=SizeOf(Info);
  Info.fMask:=SEE_MASK_NOCLOSEPROCESS or SEE_MASK_FLAG_NO_UI;Info.Wnd:=Owner;
  Info.lpVerb:='runas';Info.lpFile:=PChar(Exe);Info.lpParameters:=PChar(Parameters);Info.nShow:=SW_SHOWNORMAL;
  Result:=ShellExecuteEx(@Info);
  if Result then
  begin if Info.hProcess<>0 then CloseHandle(Info.hProcess);ErrorCode:='dvr-native-helper-launched';end
  else if GetLastError=ERROR_CANCELLED then ErrorCode:='dvr-uac-cancelled'
  else ErrorCode:='dvr-uac-helper-failed';
end;

function TryRunIPTVDVRServiceCommand(out ExitCode:Integer):Boolean;
begin
  Result:=False;ExitCode:=2;if ParamCount=0 then Exit;
  var Command:=LowerCase(ParamStr(1));
  if not ((Command='--iptv-dvr-service') or (Command='--iptv-dvr-planner') or
    (Command='--iptv-dvr-install') or (Command='--iptv-dvr-start') or
    (Command='--iptv-dvr-stop') or (Command='--iptv-dvr-remove')) then Exit;
  Result:=True;
  if (ParamCount<>2) or not TRegEx.IsMatch(ParamStr(2),'\A[0-9a-f]{64}\z') then Exit;
  // This dedicated process never impersonates another account. Bind HKCU to
  // an explicitly opened owner hive before any TAppSettings/registry access;
  // restore the predefined mapping only after its workers have joined.
  var OwnerHive:HKEY:=0;
  var Status:=DVROpenCurrentUser(KEY_READ or KEY_WRITE,OwnerHive);
  if Status<>ERROR_SUCCESS then begin ExitCode:=Status;Exit;end;
  Status:=DVROverrideKey(HKEY_CURRENT_USER,OwnerHive);
  if Status<>ERROR_SUCCESS then begin RegCloseKey(OwnerHive);ExitCode:=Status;Exit;end;
  try
  var ID:=ParamStr(2);
  if Command='--iptv-dvr-service' then
  begin
    ServiceID:=ID;ServiceNameText:=IPTVDVRServiceName(ID);ServiceExitCode:=2;
    var Table:array[0..1] of TDVRServiceTable;FillChar(Table,SizeOf(Table),0);
    Table[0].Name:=PChar(ServiceNameText);Table[0].Main:=ServiceMain;
    // Dispatcher owns both ServiceMain and control callbacks. Keep their event
    // alive until the dispatcher itself returns, not merely until main exits.
    ServiceStopEvent:=TEvent.Create(nil,True,False,'');
    try
      if not DVRServiceDispatcher(@Table[0]) then ExitCode:=GetLastError else ExitCode:=ServiceExitCode;
    finally FreeAndNil(ServiceStopEvent);end;
    Exit;
  end;
  var Config:TIPTVDVRConfig;var Error:string;
  if not ReadIPTVDVRConfiguration(ID,Config,Error) then
  begin
    if Command<>'--iptv-dvr-planner' then MessageBox(0,
      'The DVR configuration must be created and installed by the same Windows account that owns this library.',
      'VLC Modern background DVR',MB_OK or MB_ICONERROR);
    Exit;
  end;
  if Command='--iptv-dvr-planner' then
  begin
    var Token:THandle:=0;
    if not OpenProcessToken(GetCurrentProcess,TOKEN_QUERY,Token) then Exit;
    try if not IsRestrictedMediaToken(Token) or not InstalledBindingMatches(Config) then Exit;
    finally CloseHandle(Token);end;
    ExitCode:=RunIPTVDVRPlannerCycle(Config,nil);Exit;
  end;
  var COM:=CoInitializeEx(nil,COINIT_APARTMENTTHREADED);var OK:=False;
  try
    if Command='--iptv-dvr-install' then OK:=InstallWithCredentials(Config,Error)
    else OK:=ControlInstalled(Config,Copy(Command,12,MaxInt),Error);
    if OK then ExitCode:=0 else ExitCode:=4;
    ReducedStatus(ID,Error,ExitCode);
    var Flags:=MB_OK or MB_ICONINFORMATION;if not OK then Flags:=MB_OK or MB_ICONERROR;
    MessageBox(0,PChar(Error),'VLC Modern background DVR',Flags);
  finally if (COM=S_OK) or (COM=S_FALSE) then CoUninitialize;end;
  finally DVROverrideKey(HKEY_CURRENT_USER,0);RegCloseKey(OwnerHive);end;
end;

end.
