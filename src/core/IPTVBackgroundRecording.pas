unit IPTVBackgroundRecording;

interface

uses System.SysUtils, IPTVMediaJobs, IPTVLibraryDB;

type
  TBackgroundRecordingStatus=record
    Known:Boolean;
    Code:string;
    UpdatedUTC:Int64;
    ExitCode:Integer;
  end;

// Call from the existing background scheduler after an explicit user opt-in.
// Plan must be an existing concrete persisted job (not a recurrence rule ID).
// Uses Task Scheduler 2.0, least privilege, THIS signed-in Windows user only.
// Does not install a service or store a Windows password. Wake is independent.
function RegisterIPTVBackgroundRecording(const Plan:TRecordingPlan;
  const Entry:TLibraryEntry;const ProfileID:string;ExplicitOptIn,WakeComputer:Boolean;
  out ReasonCode:string):Boolean;
function CancelIPTVBackgroundRecording(const ID:string;out ReasonCode:string):Boolean;
function ReadIPTVBackgroundRecordingStatus(const ID:string):TBackgroundRecordingStatus;
function HasIPTVBackgroundRecordingConsent(const ID:string):Boolean;
// DPR entrypoint BEFORE Application.Initialize and InstanceBroker. Only an
// exact --recording-worker <opaque ID> command is consumed. No player/network
// opens until the DPAPI ticket, current indexed item, profile and policy pass.
function TryRunIPTVBackgroundRecordingWorker(out ExitCode:Integer):Boolean;
function IPTVBackgroundWorkerArguments(const ID:string):string;
// Service planner only: grants are checked by its current-owner config before
// this exact concrete job ticket is written. No scheduled task is registered.
function PrepareIPTVBackgroundRecordingTicket(const Plan:TRecordingPlan;
  const Entry:TLibraryEntry;const ProfileID:string;ExplicitOptIn:Boolean;out ReasonCode:string):Boolean;
function RequestIPTVBackgroundRecordingStop(const ID:string):Boolean;
function RunPreparedIPTVBackgroundRecording(const ID:string;const Cancel:TFunc<Boolean>;
  out ReasonCode:string):Integer;

implementation

uses Winapi.Windows, Winapi.ActiveX, System.Win.ComObj, System.Variants,
  System.Classes, System.IOUtils, System.JSON, System.Hash, System.DateUtils,
  System.StrUtils, System.RegularExpressions, System.NetEncoding,
  IPTVLibraryRuntime, IPTVLibraryServices, IPTVChannelPolicy, PlaylistSource,
  IPTVProviders, IPTVProviderSettings, IPTVPlaybackCore, IPTVRecordingRuntime,
  IPTVTaskScheduler, RuntimeComponents, LibVLC, SettingsStore, IPTVLibraryBackup;
// IPTVLibraryBackup supplies a read-session lease only, never a restore in
// this worker. It protects the metadata/locator snapshot across native input.

const MaxTicketBytes=64*1024;
  WorkerArgument='--recording-worker';

type
  TBackgroundTicket=record
    ID,ProfileID,Executable,AccountIdentity:string;
    Plan:TRecordingPlan;
    Entry:TLibraryEntry;
  end;

function ConvertSidToStringSidW(SID:PSID;out Text:PWideChar):BOOL;stdcall;
  external 'advapi32.dll';

function ValidID(const ID:string):Boolean;
begin Result:=TRegEx.IsMatch(ID,'\A[0-9a-f]{64}\z');end;

function UTCNow:Int64;
begin Result:=DateTimeToUnix(TTimeZone.Local.ToUniversalTime(Now),True);end;

function StateDirectory:string;
begin Result:=IPTVCacheDirectory('background-recordings-v1');end;

function StatePath(const ID,Suffix:string):string;
begin
  if not ValidID(ID) then raise EArgumentException.Create('Invalid background recording ID');
  Result:=TPath.Combine(StateDirectory,ID+Suffix);
end;

function CurrentUserSID:string;
begin
  Result:='';var Token:THandle:=0;
  if not OpenProcessToken(GetCurrentProcess,TOKEN_QUERY,Token) then RaiseLastOSError;
  try
    var Size:DWORD:=0;GetTokenInformation(Token,TokenUser,nil,0,Size);
    if (Size=0) or (Size>65536) then raise EConvertError.Create('Invalid user token size');
    var Data:TBytes;SetLength(Data,Size);
    if not GetTokenInformation(Token,TokenUser,@Data[0],Size,Size) then RaiseLastOSError;
    var Text:PWideChar:=nil;
    if not ConvertSidToStringSidW(PTokenUser(@Data[0]).User.Sid,Text) then RaiseLastOSError;
    try Result:=Text;finally LocalFree(HLOCAL(Text));end;
  finally CloseHandle(Token);end;
end;

// IActionCollection.Item returns an IAction dispatch that does not expose
// Path/Arguments; those exist only on the IExecAction interface of the object.
function ExecActionDispatch(const Action:OleVariant):OleVariant;
const IID_IExecAction:TGUID='{4C3D624D-FD6B-49A3-B9B7-09CB3CD3F047}';
begin
  var Exec:IDispatch;Result:=Action;
  if (TVarData(Action).VType=varDispatch) and (IDispatch(Action)<>nil) and
    (IDispatch(Action).QueryInterface(IID_IExecAction,Exec)=S_OK) and (Exec<>nil) then Result:=Exec;
end;

// Task Scheduler stores the principal as a SID but reads it back as an account
// name (e.g. "user" or "DOMAIN\user"). Resolve it so verification compares SIDs.
function PrincipalMatchesSID(const UserId,SID:string):Boolean;
begin
  Result:=SameText(UserId,SID);
  if Result or (UserId='') or (SID='') then Exit;
  var SidSize:DWORD:=0;var DomainSize:DWORD:=0;var Use:SID_NAME_USE;
  LookupAccountNameW(nil,PWideChar(UserId),nil,SidSize,nil,DomainSize,Use);
  if (SidSize=0) or (SidSize>1024) or (DomainSize>1024) then Exit;
  var SidData:TBytes;SetLength(SidData,SidSize);var Domain:string;SetLength(Domain,DomainSize);
  if not LookupAccountNameW(nil,PWideChar(UserId),@SidData[0],SidSize,PWideChar(Domain),DomainSize,Use) then Exit;
  var Text:PWideChar:=nil;
  if not ConvertSidToStringSidW(@SidData[0],Text) then Exit;
  try Result:=SameText(string(Text),SID);finally LocalFree(HLOCAL(Text));end;
end;

function TaskName(const ID:string):string;
begin
  if not ValidID(ID) then raise EArgumentException.Create('Invalid background recording ID');
  Result:='VLCModern.DVR.'+Copy(THashSHA2.GetHashString(CurrentUserSID),1,16)+'.'+ID;
end;

function IPTVBackgroundWorkerArguments(const ID:string):string;
begin
  Result:='';if ValidID(ID) then Result:=WorkerArgument+' '+ID;
end;

procedure WriteProtectedJSON(const Path:string;Root:TJSONObject);
begin
  var Data:=ProtectIPTVData(TEncoding.UTF8.GetBytes(Root.ToJSON),True,MaxTicketBytes);
  if Length(Data)=0 then raise EConvertError.Create('Background recording protection failed');
  var Temp:=Path+'.'+TGUID.NewGuid.ToString+'.tmp';
  try
    var Output:=TFileStream.Create(Temp,fmCreate);
    try
      Output.WriteBuffer(Data[0],Length(Data));
      if not FlushFileBuffers(Output.Handle) then RaiseLastOSError;
    finally Output.Free;end;
    if not MoveFileEx(PChar(Temp),PChar(Path),MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then RaiseLastOSError;
  finally if TFile.Exists(Temp) then TFile.Delete(Temp);end;
end;

function ReadProtectedJSON(const Path:string):TJSONObject;
begin
  Result:=nil;
  if not TFile.Exists(Path) or (TFile.GetSize(Path)>MaxTicketBytes) then
    raise EConvertError.Create('Background recording state unavailable');
  var Data:=ProtectIPTVData(TFile.ReadAllBytes(Path),False,MaxTicketBytes);
  if Length(Data)=0 then raise EConvertError.Create('Background recording protection failed');
  var Root:=TJSONObject.ParseJSONValue(TEncoding.UTF8.GetString(Data));
  try
    if not (Root is TJSONObject) then raise EConvertError.Create('Invalid background recording state');
    Result:=TJSONObject(Root);Root:=nil;
  finally Root.Free;end;
end;

procedure SaveStatus(const ID,Code:string;ExitCode:Integer);
begin
  if not ValidID(ID) or not TRegEx.IsMatch(Code,'\A[a-z0-9-]{1,80}\z') then Exit;
  try
    var Root:=TJSONObject.Create;
    try
      Root.AddPair('format','vlc-background-status-1');Root.AddPair('code',Code);
      Root.AddPair('updated',IntToStr(UTCNow));Root.AddPair('exit',TJSONNumber.Create(ExitCode));
      WriteProtectedJSON(StatePath(ID,'.status'),Root);
    finally Root.Free;end;
  except end;
end;

function ReadIPTVBackgroundRecordingStatus(const ID:string):TBackgroundRecordingStatus;
begin
  Result:=Default(TBackgroundRecordingStatus);
  if not ValidID(ID) then Exit;
  try
    if TFile.Exists(StatePath(ID,'.cancel')) then
    begin
      Result.Known:=True;Result.Code:='background-recording-cancelled';Result.ExitCode:=0;
      Result.UpdatedUTC:=DateTimeToUnix(TFile.GetLastWriteTimeUtc(StatePath(ID,'.cancel')),True);Exit;
    end;
    var Root:=ReadProtectedJSON(StatePath(ID,'.status'));
    try
      if Root.GetValue<string>('format','')<>'vlc-background-status-1' then Exit;
      Result.Code:=Root.GetValue<string>('code','');
      Result.UpdatedUTC:=StrToInt64Def(Root.GetValue<string>('updated',''),-1);
      Result.ExitCode:=Root.GetValue<Integer>('exit',-1);
      Result.Known:=TRegEx.IsMatch(Result.Code,'\A[a-z0-9-]{1,80}\z') and
        (Result.UpdatedUTC>=0) and (Result.UpdatedUTC<=253402300799);
    finally Root.Free;end;
  except Result:=Default(TBackgroundRecordingStatus);end;
end;

function ValidTicket(const Ticket:TBackgroundTicket):Boolean;
begin
  var P:=Ticket.Plan;var E:=Ticket.Entry;
  Result:=ValidID(Ticket.ID) and (P.ID=Ticket.ID) and ValidLibraryKey(P.SourceKey) and ValidLibraryKey(P.ItemKey) and
    (Ticket.ProfileID<>'') and (Length(Ticket.ProfileID)<=128) and
    TPath.IsPathRooted(Ticket.Executable) and (Length(Ticket.Executable)<=32700) and
    SameText(ExpandFileName(Ticket.Executable),ExpandFileName(ParamStr(0))) and
    ((Ticket.AccountIdentity='') or ValidID(Ticket.AccountIdentity)) and
    TPath.IsPathRooted(P.Directory) and (Length(P.Directory)<=32700) and
    (P.StartUTC>=0) and (P.EndUTC>P.StartUTC) and (P.EndUTC<=253402300799) and
    (P.EndUTC-P.StartUTC<=86400) and (Length(P.Title)<=512) and
    (E.SourceKey=P.SourceKey) and (E.ItemKey=P.ItemKey) and (E.Kind='Live TV') and
    not E.Missing and (Length(E.Title)<=512) and (Length(E.CategoryKey)<=2048) and
    (Length(E.CanonicalKey)<=256) and (Length(E.ProviderID)<=2048);
  if not Result then Exit;
  for var C in P.Directory do
    if (Ord(C)<32) or CharInSet(C,['''','"','{','}']) then Exit(False);
end;

procedure SaveTicket(const Ticket:TBackgroundTicket);
begin
  var Root:=TJSONObject.Create;
  try
    Root.AddPair('format','vlc-background-recording-1');Root.AddPair('opted_in',TJSONBool.Create(True));
    Root.AddPair('id',Ticket.ID);Root.AddPair('profile',Ticket.ProfileID);Root.AddPair('exe',Ticket.Executable);
    Root.AddPair('account',Ticket.AccountIdentity);
    Root.AddPair('source',Ticket.Plan.SourceKey);Root.AddPair('item',Ticket.Plan.ItemKey);
    Root.AddPair('title',Ticket.Plan.Title);Root.AddPair('directory',Ticket.Plan.Directory);
    Root.AddPair('start',IntToStr(Ticket.Plan.StartUTC));Root.AddPair('end',IntToStr(Ticket.Plan.EndUTC));
    Root.AddPair('entry_title',Ticket.Entry.Title);Root.AddPair('category',Ticket.Entry.CategoryKey);
    Root.AddPair('provider',Ticket.Entry.ProviderID);Root.AddPair('canonical',Ticket.Entry.CanonicalKey);
    Root.AddPair('confidence',TJSONNumber.Create(Ticket.Entry.IdentityConfidence));
    // Locator credentials stay in the existing DPAPI catalog pages. A task
    // definition/command line contains only the opaque 64-character job ID.
    WriteProtectedJSON(StatePath(Ticket.ID,'.ticket'),Root);
  finally Root.Free;end;
end;

function LoadTicket(const ID:string;out Ticket:TBackgroundTicket):Boolean;
begin
  Result:=False;Ticket:=Default(TBackgroundTicket);
  if not ValidID(ID) then Exit;
  try
    var Root:=ReadProtectedJSON(StatePath(ID,'.ticket'));
    try
      if (Root.GetValue<string>('format','')<>'vlc-background-recording-1') or
        not Root.GetValue<Boolean>('opted_in',False) then Exit;
      Ticket.ID:=Root.GetValue<string>('id','');Ticket.Plan.ID:=Ticket.ID;
      Ticket.ProfileID:=Root.GetValue<string>('profile','');Ticket.Executable:=Root.GetValue<string>('exe','');
      Ticket.AccountIdentity:=Root.GetValue<string>('account','');
      Ticket.Plan.SourceKey:=Root.GetValue<string>('source','');Ticket.Plan.ItemKey:=Root.GetValue<string>('item','');
      Ticket.Plan.Title:=Root.GetValue<string>('title','');Ticket.Plan.Directory:=Root.GetValue<string>('directory','');
      Ticket.Plan.StartUTC:=StrToInt64Def(Root.GetValue<string>('start',''),-1);
      Ticket.Plan.EndUTC:=StrToInt64Def(Root.GetValue<string>('end',''),-1);
      Ticket.Entry.SourceKey:=Ticket.Plan.SourceKey;Ticket.Entry.ItemKey:=Ticket.Plan.ItemKey;
      Ticket.Entry.Kind:='Live TV';Ticket.Entry.Title:=Root.GetValue<string>('entry_title','');
      Ticket.Entry.CategoryKey:=Root.GetValue<string>('category','');
      Ticket.Entry.ProviderID:=Root.GetValue<string>('provider','');
      Ticket.Entry.CanonicalKey:=Root.GetValue<string>('canonical','');
      Ticket.Entry.IdentityConfidence:=Root.GetValue<Integer>('confidence',0);
      Result:=(Ticket.ID=ID) and ValidTicket(Ticket);
    finally Root.Free;end;
  except Result:=False;Ticket:=Default(TBackgroundTicket);end;
end;

function HasIPTVBackgroundRecordingConsent(const ID:string):Boolean;
begin
  var Ticket:TBackgroundTicket;
  Result:=LoadTicket(ID,Ticket) and (UTCNow<Ticket.Plan.EndUTC) and
    not TFile.Exists(StatePath(ID,'.cancel'));
end;

function PolicyAllowed(const Ticket:TBackgroundTicket;const Category:string):Boolean;
begin
  Result:=False;
  // Re-read the current metadata as well as the policy. A concurrent catalog
  // refresh cannot move this channel into a restricted category while the
  // worker keeps checking an obsolete, previously allowed category string.
  var Database:=TLibraryDatabase.Create;
  try
    var Current:TLibraryEntry;
    if (Database.ActiveProfile<>Ticket.ProfileID) or
      not Database.FindItem(Ticket.Plan.SourceKey,Ticket.Plan.ItemKey,Ticket.ProfileID,Current) or
      not LibraryEntryStillMatches(Ticket.Entry,Current) or
      (Current.ProviderID<>Ticket.Entry.ProviderID) or (Current.CategoryKey<>Category) or
      (Current.CategoryKey<>Ticket.Entry.CategoryKey) then Exit;
  finally Database.Free;end;
  var Policy:=TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),Ticket.Plan.SourceKey);
  try Result:=Policy.MayAccess(Category);finally Policy.Free;end;
end;

function RequestIPTVBackgroundRecordingStop(const ID:string):Boolean;
begin
  Result:=False;if not ValidID(ID) then Exit;
  try
    TDirectory.CreateDirectory(StateDirectory);
    var H:=CreateFile(PChar(StatePath(ID,'.cancel')),GENERIC_WRITE,FILE_SHARE_READ or FILE_SHARE_WRITE,
      nil,OPEN_ALWAYS,FILE_ATTRIBUTE_NORMAL,0);
    if H=INVALID_HANDLE_VALUE then Exit;
    try Result:=FlushFileBuffers(H);finally CloseHandle(H);end;
  except Result:=False;end;
end;

function PrepareIPTVBackgroundRecordingTicket(const Plan:TRecordingPlan;
  const Entry:TLibraryEntry;const ProfileID:string;ExplicitOptIn:Boolean;out ReasonCode:string):Boolean;
begin
  Result:=False;ReasonCode:='background-recording-opt-in-required';if not ExplicitOptIn then Exit;
  var Ticket:=Default(TBackgroundTicket);Ticket.ID:=Plan.ID;Ticket.Plan:=Plan;Ticket.Entry:=Entry;
  Ticket.ProfileID:=ProfileID;Ticket.Executable:=ExpandFileName(ParamStr(0));
  Ticket.AccountIdentity:=IPTVConnectionAccountIdentity(Plan.SourceKey);
  if not Plan.Authorized or not ValidTicket(Ticket) or (Plan.EndUTC<=UTCNow+2) or
    (Plan.StartUTC>UTCNow+31*86400) then begin ReasonCode:='background-recording-invalid-plan';Exit;end;
  var Guard:=INVALID_HANDLE_VALUE;
  try
    try
      TDirectory.CreateDirectory(StateDirectory);
      Guard:=CreateFile(PChar(StatePath(Plan.ID,'.lock')),GENERIC_READ or GENERIC_WRITE,0,nil,
        OPEN_ALWAYS,FILE_ATTRIBUTE_NORMAL or FILE_FLAG_OPEN_REPARSE_POINT,0);
      if Guard=INVALID_HANDLE_VALUE then begin ReasonCode:='background-recording-worker-busy';Exit;end;
      // A user's cancellation always wins. Rule occurrence IDs are stable;
      // the planner must not resurrect a cancelled existing occurrence.
      if TFile.Exists(StatePath(Plan.ID,'.cancel')) then begin ReasonCode:='background-recording-revoked';Exit;end;
      if not PolicyAllowed(Ticket,Entry.CategoryKey) then begin ReasonCode:='background-recording-policy-denied';Exit;end;
      SaveTicket(Ticket);Result:=True;ReasonCode:='background-recording-prepared';
    except ReasonCode:='background-recording-ticket-failed';end;
  finally if Guard<>INVALID_HANDLE_VALUE then CloseHandle(Guard);end;
end;

function RegisterIPTVBackgroundRecording(const Plan:TRecordingPlan;const Entry:TLibraryEntry;
  const ProfileID:string;ExplicitOptIn,WakeComputer:Boolean;out ReasonCode:string):Boolean;
begin
  Result:=False;ReasonCode:='background-recording-opt-in-required';
  if not ExplicitOptIn then Exit;
  var Ticket:=Default(TBackgroundTicket);Ticket.ID:=Plan.ID;Ticket.Plan:=Plan;Ticket.Entry:=Entry;
  Ticket.ProfileID:=ProfileID;Ticket.Executable:=ExpandFileName(ParamStr(0));
  Ticket.AccountIdentity:=IPTVConnectionAccountIdentity(Plan.SourceKey);
  ReasonCode:='background-recording-invalid-plan';
  if not Plan.Authorized or not ValidTicket(Ticket) or (Plan.EndUTC<=UTCNow+2) or
    (Plan.StartUTC>UTCNow+31*86400) then Exit;
  var Guard:=INVALID_HANDLE_VALUE;var ComInitialized:=False;var Registered:=False;
  var Service,Folder,Definition,Trigger,Action,Task,Checked,Actual,ExecAction:OleVariant;
  try
    try
      TDirectory.CreateDirectory(StateDirectory);
      Guard:=CreateFile(PChar(StatePath(Plan.ID,'.lock')),GENERIC_READ or GENERIC_WRITE,0,nil,
        OPEN_ALWAYS,FILE_ATTRIBUTE_NORMAL or FILE_FLAG_OPEN_REPARSE_POINT,0);
      if Guard=INVALID_HANDLE_VALUE then begin ReasonCode:='background-recording-busy';Exit;end;
      // This explicit new opt-in may replace a previous revocation. Never
      // clear a marker at the end: a cancellation arriving during native COM
      // registration must win and cannot be resurrected by this worker.
      if TFile.Exists(StatePath(Plan.ID,'.cancel')) then TFile.Delete(StatePath(Plan.ID,'.cancel'));
      var Saved:=NewIPTVRecordingJobs;var Persisted:=False;
      try
        for var Row in Saved.Snapshot do
          if (Row.Plan.ID=Plan.ID) and (Row.State in [rsScheduled,rsNeedsAuthorization]) and
            (Row.Plan.SourceKey=Plan.SourceKey) and (Row.Plan.ItemKey=Plan.ItemKey) and
            (Row.Plan.StartUTC=Plan.StartUTC) and (Row.Plan.EndUTC=Plan.EndUTC) and
            SameText(ExpandFileName(Row.Plan.Directory),ExpandFileName(Plan.Directory)) then
          begin Persisted:=True;Break;end;
      finally Saved:=nil;end;
      if not Persisted then begin ReasonCode:='background-recording-plan-not-persisted';Exit;end;
      if TFile.Exists(TPath.Combine(Plan.Directory,'iptv-'+Plan.ID+'.ts')) then
      begin ReasonCode:='background-recording-output-exists';Exit;end;
      var Current:TLibraryEntry;var Locator:TLibraryLocator;
      if not ReadVerifiedLibraryLocator(Entry,Current,Locator) or
        (Current.ProviderID<>Entry.ProviderID) or (Current.CategoryKey<>Entry.CategoryKey) or
        not PolicyAllowed(Ticket,Current.CategoryKey) then
      begin ReasonCode:='background-recording-policy-or-item-changed';Exit;end;
      var ActualAccount:=IPTVStoredPlaybackAccountIdentity(Locator.URL,Current.ProviderID,Locator.Portal,Locator.MAC);
      if (Ticket.AccountIdentity<>'') and (ActualAccount<>'') and (ActualAccount<>Ticket.AccountIdentity) then
      begin ReasonCode:='background-recording-account-changed';Exit;end;
      if (Ticket.AccountIdentity='') and (ActualAccount<>'') then
      begin
        if not BindIPTVConnectionAccount(Plan.SourceKey,ActualAccount) then
        begin ReasonCode:='background-recording-account-unavailable';Exit;end;
        Ticket.AccountIdentity:=ActualAccount;
      end;
      var HR:=CoInitializeEx(nil,COINIT_MULTITHREADED);
      if (HR<0) and (HR<>RPC_E_CHANGED_MODE) then OleCheck(HR);
      ComInitialized:=(HR=S_OK) or (HR=S_FALSE);
      Service:=CreateOleObject('Schedule.Service');Service.Connect;
      Folder:=Service.GetFolder('\');
      Definition:=Service.NewTask(0);
      var SID:=CurrentUserSID;
      Definition.RegistrationInfo.Author:=SID;
      Definition.RegistrationInfo.Description:='VLCModern optional recording for this signed-in user. No service.';
      Definition.Principal.UserId:=SID;Definition.Principal.LogonType:=3;
      Definition.Principal.RunLevel:=0;
      Definition.Settings.Compatibility:=2; // Task Scheduler 2.0 / Windows Vista+.
      Definition.Settings.Enabled:=True;Definition.Settings.Hidden:=False;
      Definition.Settings.MultipleInstances:=2; // IgnoreNew for this exact job.
      Definition.Settings.StartWhenAvailable:=True;Definition.Settings.WakeToRun:=WakeComputer;
      Definition.Settings.AllowDemandStart:=False;
      // Ordinary cancellation is cooperative and flushes the mux. The native
      // scheduler's duration limit is a last resort for a hung codec/process.
      Definition.Settings.AllowHardTerminate:=True;
      Definition.Settings.DisallowStartIfOnBatteries:=False;
      Definition.Settings.StopIfGoingOnBatteries:=False;
      Definition.Settings.ExecutionTimeLimit:='PT'+IntToStr(Plan.EndUTC-Plan.StartUTC+180)+'S';
      Definition.Settings.DeleteExpiredTaskAfter:='P1D';
      Definition.Settings.RestartInterval:='PT1M';Definition.Settings.RestartCount:=3;
      Trigger:=Definition.Triggers.Create(1); // One time trigger.
      var StartAt:=Plan.StartUTC-15;if StartAt<UTCNow+2 then StartAt:=UTCNow+2;
      Trigger.StartBoundary:=FormatDateTime('yyyy"-"mm"-"dd"T"hh":"nn":"ss"Z"',UnixToDateTime(StartAt,True));
      Trigger.EndBoundary:=FormatDateTime('yyyy"-"mm"-"dd"T"hh":"nn":"ss"Z"',UnixToDateTime(Plan.EndUTC,True));
      Trigger.Enabled:=True;
      Action:=Definition.Actions.Create(0);
      Action.Path:=Ticket.Executable;Action.Arguments:=IPTVBackgroundWorkerArguments(Plan.ID);
      Action.WorkingDirectory:=ExtractFileDir(Ticket.Executable);
      SaveTicket(Ticket);
      Task:=Folder.RegisterTaskDefinition(TaskName(Plan.ID),Definition,6,SID,EmptyParam,3,EmptyParam);
      Registered:=True;
      Checked:=Folder.GetTask(TaskName(Plan.ID));
      Actual:=Checked.Definition;
      if not Boolean(Checked.Enabled) or (Integer(Actual.Actions.Count)<>1) or
        (Integer(Actual.Principal.LogonType)<>3) or (Integer(Actual.Principal.RunLevel)<>0) or
        Boolean(Actual.Settings.Hidden) or not PrincipalMatchesSID(VarToStr(Actual.Principal.UserId),SID) then
      begin ReasonCode:='background-recording-task-verification-failed';Exit;end;
      ExecAction:=ExecActionDispatch(Actual.Actions.Item[1]);
      if not SameText(ExpandFileName(VarToStr(ExecAction.Path)),Ticket.Executable) or
        (VarToStr(ExecAction.Arguments)<>IPTVBackgroundWorkerArguments(Plan.ID)) then
      begin ReasonCode:='background-recording-task-verification-failed';Exit;end;
      if TFile.Exists(StatePath(Plan.ID,'.cancel')) then
      begin ReasonCode:='background-recording-revoked-during-registration';Exit;end;
      SaveStatus(Plan.ID,'background-recording-scheduled',0);
      ReasonCode:='';Result:=True;
    except
      {$IFDEF QA_HOOK}on E:Exception do ReasonCode:='background-recording-registration-failed '+E.ClassName+': '+E.Message;
      else{$ENDIF} ReasonCode:='background-recording-registration-failed';
    end;
  finally
    if not Result then
    begin
      if Registered then try Folder.DeleteTask(TaskName(Plan.ID),0);except end;
      // A failed native registration must not leave an executable consent.
      if Guard<>INVALID_HANDLE_VALUE then
        try if TFile.Exists(StatePath(Plan.ID,'.ticket')) then TFile.Delete(StatePath(Plan.ID,'.ticket'));except end;
    end;
    ExecAction:=Unassigned;Actual:=Unassigned;Checked:=Unassigned;Task:=Unassigned;Action:=Unassigned;
    Trigger:=Unassigned;Definition:=Unassigned;Folder:=Unassigned;Service:=Unassigned;
    if ComInitialized then CoUninitialize;
    if Guard<>INVALID_HANDLE_VALUE then CloseHandle(Guard);
  end;
end;

function CancelIPTVBackgroundRecording(const ID:string;out ReasonCode:string):Boolean;
begin
  Result:=False;ReasonCode:='background-recording-invalid-id';if not ValidID(ID) then Exit;
  var ComInitialized:=False;var Service,Folder:OleVariant;
  try
    try
      TDirectory.CreateDirectory(StateDirectory);
      // Cooperative revocation first. Do not terminate a recorder while its
      // native mux still owns the file; the worker observes this each tick.
      var Marker:=TFileStream.Create(StatePath(ID,'.cancel'),fmCreate);Marker.Free;
      if TFile.Exists(StatePath(ID,'.ticket')) then TFile.Delete(StatePath(ID,'.ticket'));
      var HR:=CoInitializeEx(nil,COINIT_MULTITHREADED);
      if (HR<0) and (HR<>RPC_E_CHANGED_MODE) then OleCheck(HR);
      ComInitialized:=(HR=S_OK) or (HR=S_FALSE);
      Service:=CreateOleObject('Schedule.Service');Service.Connect;Folder:=Service.GetFolder('\');
      try Folder.DeleteTask(TaskName(ID),0);
      except
        // Revocation remains effective if Task Scheduler is unavailable or
        // the one-shot task has already expired. No ticket can execute again.
        ReasonCode:='background-recording-revoked-task-cleanup-pending';
        SaveStatus(ID,ReasonCode,0);Exit(True);
      end;
      SaveStatus(ID,'background-recording-cancelled',0);ReasonCode:='';Result:=True;
    except ReasonCode:='background-recording-cancel-failed';end;
  finally
    Folder:=Unassigned;Service:=Unassigned;if ComInitialized then CoUninitialize;
  end;
end;

function RunWorker(const Ticket:TBackgroundTicket;out ReasonCode:string;const ExternalCancel:TFunc<Boolean> = nil):Integer;
var Jobs:IIPTVRecordingJobs;Runtime:TIPTVRecordingRuntime;Instance:Plibvlc_instance_t;
  Module:HMODULE;Guard:THandle;Locator:TLibraryLocator;Current:TLibraryEntry;
  Address,Category:string;Options:TArray<string>;ResolveCode:string;
  Active:Integer;Cancelled:TFunc<Boolean>;LibraryLease:Boolean;
begin
  Result:=2;ReasonCode:='background-recording-invalid-ticket';Jobs:=nil;Runtime:=nil;
  Instance:=nil;Module:=0;Guard:=INVALID_HANDLE_VALUE;Active:=1;LibraryLease:=False;
  Cancelled:=function:Boolean
    begin Result:=(InterlockedCompareExchange(Active,0,0)=0) or
      (UTCNow>=Ticket.Plan.EndUTC) or TFile.Exists(StatePath(Ticket.ID,'.cancel')) or
      not TFile.Exists(StatePath(Ticket.ID,'.ticket')) or
      (Assigned(ExternalCancel) and ExternalCancel());end;
  try
    var WaitUntil:=GetTickCount64+5000;
    repeat
      Guard:=CreateFile(PChar(StatePath(Ticket.ID,'.lock')),GENERIC_READ or GENERIC_WRITE,0,nil,
        OPEN_ALWAYS,FILE_ATTRIBUTE_NORMAL or FILE_FLAG_OPEN_REPARSE_POINT,0);
      if Guard<>INVALID_HANDLE_VALUE then Break;
      if GetTickCount64>=WaitUntil then begin ReasonCode:='background-recording-worker-busy';Exit(5);end;
      Sleep(50);
    until False;
    if Cancelled() then begin ReasonCode:='background-recording-expired-or-revoked';Exit(3);end;
    if UTCNow<Ticket.Plan.StartUTC-120 then begin ReasonCode:='background-recording-outside-window';Exit(3);end;
    var LibraryStatus:string;
    LibraryLease:=AcquireIPTVLibraryReadSession(LibraryStatus);
    if not LibraryLease then begin ReasonCode:='background-recording-library-recovery-required';Exit(3);end;
    Jobs:=NewIPTVRecordingJobs;
    if Jobs.PersistenceError<>'' then begin ReasonCode:='background-recording-state-busy';Exit(5);end;
    var Found:=False;var Plan:=Default(TRecordingPlan);
    for var Row in Jobs.Snapshot do
      if Row.Plan.ID=Ticket.ID then
      begin
        if Row.State=rsComplete then begin ReasonCode:='background-recording-already-complete';Exit(0);end;
        if not (Row.State in [rsScheduled,rsNeedsAuthorization]) then
        begin ReasonCode:='background-recording-plan-not-pending';Exit(3);end;
        Plan:=Row.Plan;Found:=True;Break;
      end;
    if not Found or (Plan.SourceKey<>Ticket.Plan.SourceKey) or (Plan.ItemKey<>Ticket.Plan.ItemKey) or
      (Plan.StartUTC<>Ticket.Plan.StartUTC) or (Plan.EndUTC<>Ticket.Plan.EndUTC) or
      not SameText(ExpandFileName(Plan.Directory),ExpandFileName(Ticket.Plan.Directory)) then
    begin ReasonCode:='background-recording-plan-changed';Exit(3);end;
    if not ReadVerifiedLibraryLocator(Ticket.Entry,Current,Locator,Cancelled) or
      (Current.ProviderID<>Ticket.Entry.ProviderID) or (Current.CategoryKey<>Ticket.Entry.CategoryKey) then
    begin ReasonCode:='background-recording-item-changed';Exit(3);end;
    Category:=Current.CategoryKey;
    if not PolicyAllowed(Ticket,Category) then begin ReasonCode:='background-recording-policy-denied';Exit(3);end;
    var ActualAccount:=IPTVStoredPlaybackAccountIdentity(Locator.URL,Current.ProviderID,Locator.Portal,Locator.MAC);
    if (ActualAccount<>'') and (Ticket.AccountIdentity<>'') and (ActualAccount<>Ticket.AccountIdentity) then
    begin ReasonCode:='background-recording-account-changed';Exit(3);end;
    if Ticket.AccountIdentity<>'' then
      if not BindIPTVConnectionAccount(Plan.SourceKey,Ticket.AccountIdentity) then
      begin ReasonCode:='background-recording-account-unavailable';Exit(3);end;
    var Settings:=TAppSettings.Create(ExtractFilePath(ParamStr(0))+'VLCModern_IPTV.ini');
    try SetIPTVConnectionLimit(Plan.SourceKey,Settings.ReadInteger('CoreConnections',Plan.SourceKey,1));
    finally Settings.Free;end;
    if Cancelled() then begin ReasonCode:='background-recording-expired-or-revoked';Exit(3);end;
    SetLibVLCPluginPath(PlaybackPluginsPath);
    if not LoadLibVLC('') then begin ReasonCode:='background-recording-runtime-unavailable';Exit(4);end;
    Module:=PinLibVLCModule;
    if Module=0 then begin ReasonCode:='background-recording-runtime-pin-failed';Exit(4);end;
    var ArgText:TArray<UTF8String>:=['--intf=dummy','--no-video-title-show','--quiet','--no-media-library'];
    var Args:TArray<PAnsiChar>;SetLength(Args,Length(ArgText));
    for var I:=0 to High(ArgText) do Args[I]:=PAnsiChar(ArgText[I]);
    Instance:=libvlc_new(Length(Args),@Args[0]);
    if Instance=nil then begin ReasonCode:='background-recording-runtime-init-failed';Exit(4);end;
    Runtime:=TIPTVRecordingRuntime.Create(Instance,Jobs);Jobs.BindJobAuthorization(Ticket.ID,True);
    var ResolvedAt:UInt64:=0;var PolicyAt:UInt64:=0;
    SaveStatus(Ticket.ID,'background-recording-starting',0);
    while UTCNow<=Plan.EndUTC+30 do
    begin
      var NowTick:=GetTickCount64;var NowUTC:=UTCNow;
      if TFile.Exists(StatePath(Ticket.ID,'.cancel')) or not TFile.Exists(StatePath(Ticket.ID,'.ticket')) or
        (Assigned(ExternalCancel) and ExternalCancel()) then Jobs.Cancel(Ticket.ID);
      if NowTick>=PolicyAt then
      begin
        PolicyAt:=NowTick+2000;
        if not PolicyAllowed(Ticket,Category) then Jobs.BindJobAuthorization(Ticket.ID,False);
      end;
      // Resolving happens on this worker before the controller callback, not
      // on a UI thread. Refresh a queued signed link after 30 seconds.
      if not Runtime.Busy and (NowUTC>=Plan.StartUTC-15) and not Cancelled() and
        ((ResolvedAt=0) or (NowTick-ResolvedAt>=30000)) then
      begin
        Address:='';Options:=Copy(Locator.Options);ResolveCode:='';
        try
          if not PolicyAllowed(Ticket,Category) then ResolveCode:='recording-policy-denied'
          else
          begin
            Address:=Locator.URL;
            if StartsText('xtream/live/',Current.ProviderID) then
              Address:=ResolveStoredXtreamLiveURL(Address,Current.ProviderID,Cancelled);
            if Locator.Portal<>'' then
            begin
              ApplyStalkerDeviceProfile(Locator.Portal,Locator.MAC);
              var Command:=Locator.URL;
              if StartsText('stalker-cmd://',Command) then
                Command:=TNetEncoding.URL.Decode(Copy(Command,Length('stalker-cmd://')+1,MaxInt));
              Address:=ResolveStalkerURL(Locator.Portal,Locator.MAC,Command,Cancelled);
              Options:=Options+[':http-user-agent='+StalkerStreamUserAgent];
            end;
            if Address='' then ResolveCode:='recording-resolution-failed';
          end;
        except ResolveCode:='recording-resolution-failed';end;
        ResolvedAt:=GetTickCount64;
      end;
      Jobs.Tick(UTCNow,
        function(P:TRecordingPlan):Boolean
        begin
          Result:=False;if P.ID<>Ticket.ID then Exit;
          if Cancelled() or not PolicyAllowed(Ticket,Category) then
          begin Jobs.Finish(P.ID,False,'recording-policy-or-window-ended');Exit(True);end;
          if (ResolvedAt=0) or (ResolveCode<>'') then
          begin Jobs.Finish(P.ID,False,'recording-resolution-failed');Exit(True);end;
          if not Runtime.Start(P,Address,Options) then
          begin Jobs.Finish(P.ID,False,Runtime.LastError);Exit(True);end;
          Result:=True;
        end,
        procedure(const ID,Reason:string)
        begin
          if Runtime.ActiveID=ID then Runtime.Stop(ID,Reason)
          else Jobs.Finish(ID,False,Reason);
        end,Ticket.ID);
      Runtime.Tick;
      if Runtime.Busy and (Locator.Portal<>'') then
        PulseStalkerPlayback(Locator.Portal,Locator.MAC,
          function:Boolean begin Result:=not Cancelled();end);
      for var Row in Jobs.Snapshot do
        if Row.Plan.ID=Ticket.ID then
          case Row.State of
            rsComplete:begin ReasonCode:='background-recording-complete';Exit(0);end;
            rsFailed:begin ReasonCode:=Row.ReasonCode;Exit(4);end;
            rsCancelled:begin ReasonCode:='background-recording-cancelled';Exit(0);end;
            rsNeedsAuthorization:begin ReasonCode:='background-recording-policy-denied';Exit(3);end;
          end;
      Sleep(200);
    end;
    ReasonCode:='background-recording-window-ended';Result:=4;
  finally
    InterlockedExchange(Active,0);
    // Stop/flush/release the native recorder BEFORE returning its account slot
    // and BEFORE releasing the LibVLC module/instance. No hidden service.
    Runtime.Free;Jobs:=nil;
    ShutdownIPTVTasks(INFINITE);
    if Instance<>nil then libvlc_release(Instance);
    if Module<>0 then FreeLibrary(Module);
    if IsLibVLCLoaded then UnloadLibVLC;
    if LibraryLease then ReleaseIPTVLibrarySession;
    if Guard<>INVALID_HANDLE_VALUE then CloseHandle(Guard);
  end;
end;

function RunPreparedIPTVBackgroundRecording(const ID:string;const Cancel:TFunc<Boolean>;
  out ReasonCode:string):Integer;
begin
  Result:=2;ReasonCode:='background-recording-invalid-ticket';
  var Ticket:TBackgroundTicket;if not LoadTicket(ID,Ticket) then Exit;
  try
    try Result:=RunWorker(Ticket,ReasonCode,Cancel);
    except Result:=4;ReasonCode:='background-recording-worker-failed';end;
  finally
    SaveStatus(ID,ReasonCode,Result);
    if Result<>5 then try System.SysUtils.DeleteFile(StatePath(ID,'.ticket'));except end;
  end;
end;

function TryRunIPTVBackgroundRecordingWorker(out ExitCode:Integer):Boolean;
begin
  Result:=(ParamCount>0) and SameText(ParamStr(1),WorkerArgument);ExitCode:=2;
  if not Result then Exit;
  if (ParamCount<>2) or not ValidID(ParamStr(2)) then Exit;
  var Ticket:TBackgroundTicket;var ID:=ParamStr(2);
  if not LoadTicket(ID,Ticket) then begin SaveStatus(ID,'background-recording-invalid-ticket',2);Exit;end;
  var Reason:='background-recording-worker-failed';
  try
    try ExitCode:=RunWorker(Ticket,Reason);
    except ExitCode:=4;Reason:='background-recording-worker-failed';end;
  finally
    SaveStatus(ID,Reason,ExitCode);
    // Busy queues may be retried by Task Scheduler while the window is valid.
    // Successful/expired/revoked terminal tickets cannot be replayed manually.
    if (ExitCode=0) or (UTCNow>=Ticket.Plan.EndUTC) then
      try if TFile.Exists(StatePath(ID,'.ticket')) then TFile.Delete(StatePath(ID,'.ticket'));except end;
  end;
end;

end.
