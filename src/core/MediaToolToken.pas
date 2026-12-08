unit MediaToolToken;

interface

uses Winapi.Windows;

// Used only by the optional service controller. Same user/profile; reduced
// authority. Fails closed rather than silently starting an elevated worker.
function IsRestrictedMediaToken(Token:THandle):Boolean;
function CreateRestrictedMediaToken(out Token:THandle):Boolean;
function CreateMediaTokenEnvironment(Token:THandle;out Environment:Pointer):Boolean;
procedure DestroyMediaTokenEnvironment(Environment:Pointer);
function CreateRestrictedMediaProcess(Token:THandle;ApplicationName,CommandLine:PWideChar;
  InheritHandles:Boolean;Flags:Cardinal;Environment:Pointer;Directory:PWideChar;
  var Startup:TStartupInfoW;out Process:TProcessInformation):Boolean;

implementation

uses System.SysUtils;

type
  TMediaSIDAttributes=record SID:Pointer;Attributes:Cardinal;end;
  PMediaSIDAttributes=^TMediaSIDAttributes;
  TMediaGroups=record Count:Cardinal;First:TMediaSIDAttributes;end;
  PMediaGroups=^TMediaGroups;
  TMediaLUID=record Low:Cardinal;High:Longint;end;
  TMediaPrivilege=record LUID:TMediaLUID;Attributes:Cardinal;end;
  PMediaPrivilege=^TMediaPrivilege;

const TokenQuery=8;TokenDuplicate=2;TokenAssignPrimary=1;TokenAdjustDefault=$80;
  GroupOwner=$8;GroupEnabled=$4;GroupDenyOnly=$10;GroupIntegrity=$20;
  DisableMaxPrivilege=$1;

function MediaOpenToken(Process:THandle;Access:Cardinal;out Token:THandle):BOOL;stdcall;
  external 'advapi32.dll' name 'OpenProcessToken';
function MediaGetToken(Token:THandle;InfoClass:Integer;Buffer:Pointer;Bytes:Cardinal;out Needed:Cardinal):BOOL;stdcall;
  external 'advapi32.dll' name 'GetTokenInformation';
function MediaSetToken(Token:THandle;InfoClass:Integer;Buffer:Pointer;Bytes:Cardinal):BOOL;stdcall;
  external 'advapi32.dll' name 'SetTokenInformation';
function MediaRestrictToken(Existing:THandle;Flags,DisableCount:Cardinal;Disable:Pointer;
  DeleteCount:Cardinal;Delete:Pointer;RestrictCount:Cardinal;Restrict:Pointer;out Token:THandle):BOOL;stdcall;
  external 'advapi32.dll' name 'CreateRestrictedToken';
function MediaStringSID(Text:PWideChar;out SID:Pointer):BOOL;stdcall;
  external 'advapi32.dll' name 'ConvertStringSidToSidW';
function MediaPrivilegeValue(SystemName,PrivilegeName:PWideChar;out LUID:TMediaLUID):BOOL;stdcall;
  external 'advapi32.dll' name 'LookupPrivilegeValueW';
function MediaEnvironment(out Environment:Pointer;Token:THandle;Inherit:BOOL):BOOL;stdcall;
  external 'userenv.dll' name 'CreateEnvironmentBlock';
function MediaFreeEnvironment(Environment:Pointer):BOOL;stdcall;
  external 'userenv.dll' name 'DestroyEnvironmentBlock';
function MediaProcessAsUser(Token:THandle;ApplicationName,CommandLine:PWideChar;
  ProcessSecurity,ThreadSecurity:Pointer;Inherit:BOOL;Flags:Cardinal;Environment:Pointer;
  Directory:PWideChar;var Startup:TStartupInfoW;out Process:TProcessInformation):BOOL;stdcall;
  external 'advapi32.dll' name 'CreateProcessAsUserW';

function TokenBuffer(Token:THandle;InfoClass:Integer;out Bytes:TBytes):Boolean;
begin
  Result:=False;Bytes:=nil;var Needed:Cardinal:=0;
  MediaGetToken(Token,InfoClass,nil,0,Needed);
  if (Needed<SizeOf(Cardinal)) or (Needed>1024*1024) then Exit;
  SetLength(Bytes,Needed);Result:=MediaGetToken(Token,InfoClass,@Bytes[0],Needed,Needed);
  if not Result then Bytes:=nil;
end;
function NTAuthority(SID:Pointer):Boolean;
begin
  Result:=False;if not IsValidSid(SID) then Exit;
  var Authority:=GetSidIdentifierAuthority(SID);
  Result:=(Authority.Value[0]=0) and (Authority.Value[1]=0) and (Authority.Value[2]=0) and
    (Authority.Value[3]=0) and (Authority.Value[4]=0) and (Authority.Value[5]=5);
end;
function PrivilegedGroup(const Group:TMediaSIDAttributes):Boolean;
begin
  Result:=(Group.Attributes and GroupOwner)<>0;
  if Result or not NTAuthority(Group.SID) then Exit;
  var Count:=GetSidSubAuthorityCount(Group.SID)^;if Count<1 then Exit;
  var Last:=GetSidSubAuthority(Group.SID,Count-1)^;
  if (Count=1) and (Last=114) then Exit(True); // local account + administrator membership
  if (Count=2) and (GetSidSubAuthority(Group.SID,0)^=32) then
    Result:=(Last=544) or (Last=547) or (Last=548) or (Last=549) or (Last=550) or (Last=551) or (Last=552) or (Last=556)
  else if (Count>=4) and (GetSidSubAuthority(Group.SID,0)^=21) then
    Result:=(Last=512) or (Last=518) or (Last=519) or (Last=520) or (Last=526) or (Last=527);
end;
function GroupList(const Bytes:TBytes;out Count:Cardinal;out First:Pointer):Boolean;
begin
  Result:=False;First:=nil;Count:=0;if Length(Bytes)<SizeOf(TMediaGroups) then Exit;
  var Groups:=PMediaGroups(@Bytes[0]);Count:=Groups.Count;
  var Offset:=NativeUInt(@Groups.First)-NativeUInt(Groups);
  if (Count>4096) or (UInt64(Offset)+UInt64(Count)*SizeOf(TMediaSIDAttributes)>UInt64(Length(Bytes))) then Exit;
  First:=@Groups.First;Result:=True;
end;
function IsRestrictedMediaToken(Token:THandle):Boolean;
var UserData,GroupsData,IntegrityData,Privileges:TBytes;Needed,Value,Count:Cardinal;
  First:Pointer;NotifyLUID:TMediaLUID;
  function TokenDWORD(InfoClass:Integer;out Data:Cardinal):Boolean;
  begin
    Data:=0;Needed:=0;
    // Some Windows builds report 1 byte for boolean-like classes (TokenHasRestrictions
    // on Windows 11 26200). Data is pre-zeroed, so 1..4 bytes is a valid little-endian DWORD.
    Result:=MediaGetToken(Token,InfoClass,@Data,SizeOf(Data),Needed) and (Needed>=1) and (Needed<=SizeOf(Data));
  end;
begin
  Result:=False;
  try
    // IsTokenRestricted only checks restricting SIDs; our token deliberately
    // uses deny-only groups + removed privileges, preserving same-user DPAPI.
    if (Token=0) or not TokenDWORD(21,Value) or (Value=0) then Exit; // TokenHasRestrictions
    if not TokenDWORD(15,Value) or (Value<>0) then Exit; // never SANDBOX_INERT
    if not TokenDWORD(26,Value) or (Value<>0) then Exit; // never UIAccess
    if not TokenDWORD(8,Value) or (Value<>1) then Exit; // primary token
    if not TokenBuffer(Token,1,UserData) or (Length(UserData)<SizeOf(TMediaSIDAttributes)) then Exit;
    var UserSID:=PMediaSIDAttributes(@UserData[0]).SID;if not IsValidSid(UserSID) then Exit;
    if NTAuthority(UserSID) then
    begin
      var SIDCount:=GetSidSubAuthorityCount(UserSID)^;
      // Domain/local user accounts have S-1-5-21-...-RID. Service/system,
      // anonymous and virtual service identities are not accepted here.
      if (SIDCount<>5) or (GetSidSubAuthority(UserSID,0)^<>21) then Exit;
    end
    else
    begin
      var Authority:=GetSidIdentifierAuthority(UserSID);
      // Azure AD user SIDs (S-1-12-1-...) are user identities too.
      if (Authority.Value[0]<>0) or (Authority.Value[1]<>0) or (Authority.Value[2]<>0) or
        (Authority.Value[3]<>0) or (Authority.Value[4]<>0) or (Authority.Value[5]<>12) or
        (GetSidSubAuthorityCount(UserSID)^<>5) or (GetSidSubAuthority(UserSID,0)^<>1) then Exit;
    end;
    if not TokenBuffer(Token,25,IntegrityData) or (Length(IntegrityData)<SizeOf(TMediaSIDAttributes)) then Exit;
    var SID:=PMediaSIDAttributes(@IntegrityData[0]).SID;
    if not IsValidSid(SID) or (GetSidSubAuthorityCount(SID)^<>1) then Exit;
    var Authority:=GetSidIdentifierAuthority(SID);
    if (Authority.Value[0]<>0) or (Authority.Value[1]<>0) or (Authority.Value[2]<>0) or
      (Authority.Value[3]<>0) or (Authority.Value[4]<>0) or (Authority.Value[5]<>16) or
      (GetSidSubAuthority(SID,0)^>$2000) then Exit;
    if not TokenBuffer(Token,2,GroupsData) or not GroupList(GroupsData,Count,First) then Exit;
    for var I:=0 to Integer(Count)-1 do
    begin
      var Group:=PMediaSIDAttributes(NativeUInt(First)+NativeUInt(I)*SizeOf(TMediaSIDAttributes))^;
      if not IsValidSid(Group.SID) then Exit;
      if PrivilegedGroup(Group) and (((Group.Attributes and GroupEnabled)<>0) or
        ((Group.Attributes and GroupDenyOnly)=0)) then Exit;
    end;
    if not MediaPrivilegeValue(nil,'SeChangeNotifyPrivilege',NotifyLUID) then Exit;
    if not TokenBuffer(Token,3,Privileges) then Exit;
    Count:=PCardinal(@Privileges[0])^;
    if (Count>4096) or (UInt64(SizeOf(Cardinal))+UInt64(Count)*SizeOf(TMediaPrivilege)>UInt64(Length(Privileges))) then Exit;
    for var I:=0 to Integer(Count)-1 do
    begin
      var Privilege:=PMediaPrivilege(NativeUInt(@Privileges[0])+SizeOf(Cardinal)+NativeUInt(I)*SizeOf(TMediaPrivilege))^;
      // A disabled but retained privilege could be re-enabled. Require removal.
      if (Privilege.LUID.Low<>NotifyLUID.Low) or (Privilege.LUID.High<>NotifyLUID.High) then Exit;
    end;
    Result:=True;
  except Result:=False;end;
end;
function CreateRestrictedMediaToken(out Token:THandle):Boolean;
var Original:THandle;UserData,GroupsData,IntegrityData:TBytes;Disabled:TArray<TMediaSIDAttributes>;MediumSID:Pointer;
begin
  Result:=False;Token:=0;Original:=0;MediumSID:=nil;
  try
    try
      if not MediaOpenToken(GetCurrentProcess,TokenQuery or TokenDuplicate or TokenAssignPrimary or TokenAdjustDefault,Original) then Exit;
      if not TokenBuffer(Original,1,UserData) then Exit;
      var UserSID:=PMediaSIDAttributes(@UserData[0]).SID;if not IsValidSid(UserSID) then Exit;
      // A user-bound DVR config is never run as SYSTEM/LocalService/NetworkService.
      if NTAuthority(UserSID) and (GetSidSubAuthorityCount(UserSID)^=1) and
        (GetSidSubAuthority(UserSID,0)^>=18) and (GetSidSubAuthority(UserSID,0)^<=20) then Exit;
      if not TokenBuffer(Original,2,GroupsData) then Exit;
      var Count:Cardinal;var First:Pointer;if not GroupList(GroupsData,Count,First) then Exit;
      for var I:=0 to Integer(Count)-1 do
      begin
        var Group:=PMediaSIDAttributes(NativeUInt(First)+NativeUInt(I)*SizeOf(TMediaSIDAttributes))^;
        if not IsValidSid(Group.SID) then Exit;
        if PrivilegedGroup(Group) then begin Group.Attributes:=0;Disabled:=Disabled+[Group];end;
      end;
      var DisablePointer:Pointer:=nil;if Length(Disabled)>0 then DisablePointer:=@Disabled[0];
      // No SANDBOX_INERT flag: AppLocker/Software Restriction Policy stays active.
      if not MediaRestrictToken(Original,DisableMaxPrivilege,Length(Disabled),DisablePointer,0,nil,0,nil,Token) then Exit;
      if not TokenBuffer(Original,25,IntegrityData) then Exit;
      var IntegritySID:=PMediaSIDAttributes(@IntegrityData[0]).SID;
      if not IsValidSid(IntegritySID) or (GetSidSubAuthorityCount(IntegritySID)^<1) then Exit;
      var IntegrityRID:=GetSidSubAuthority(IntegritySID,GetSidSubAuthorityCount(IntegritySID)^-1)^;
      if IntegrityRID>$2000 then
      begin
        if not MediaStringSID('S-1-16-8192',MediumSID) then Exit;
        var LabelInfo:TMediaSIDAttributes;LabelInfo.SID:=MediumSID;LabelInfo.Attributes:=GroupIntegrity;
        if not MediaSetToken(Token,25,@LabelInfo,SizeOf(LabelInfo)+GetLengthSid(MediumSID)) then Exit;
      end;
      var RestrictedUser:TBytes;
      if not TokenBuffer(Token,1,RestrictedUser) or not EqualSid(UserSID,PMediaSIDAttributes(@RestrictedUser[0]).SID) then Exit;
      var FinalGroups:TBytes;
      if not TokenBuffer(Token,2,FinalGroups) or not GroupList(FinalGroups,Count,First) then Exit;
      for var I:=0 to Integer(Count)-1 do
      begin
        var Group:=PMediaSIDAttributes(NativeUInt(First)+NativeUInt(I)*SizeOf(TMediaSIDAttributes))^;
        if PrivilegedGroup(Group) and (((Group.Attributes and GroupEnabled)<>0) or ((Group.Attributes and GroupDenyOnly)=0)) then Exit;
      end;
      Result:=IsRestrictedMediaToken(Token);
    except Result:=False;end;
  finally
    if MediumSID<>nil then LocalFree(HLOCAL(MediumSID));
    if Original<>0 then CloseHandle(Original);
    if not Result and (Token<>0) then begin CloseHandle(Token);Token:=0;end;
  end;
end;
function CreateMediaTokenEnvironment(Token:THandle;out Environment:Pointer):Boolean;
begin Environment:=nil;Result:=MediaEnvironment(Environment,Token,False);end;
procedure DestroyMediaTokenEnvironment(Environment:Pointer);
begin if Environment<>nil then MediaFreeEnvironment(Environment);end;
function CreateRestrictedMediaProcess(Token:THandle;ApplicationName,CommandLine:PWideChar;
  InheritHandles:Boolean;Flags:Cardinal;Environment:Pointer;Directory:PWideChar;
  var Startup:TStartupInfoW;out Process:TProcessInformation):Boolean;
begin
  Result:=MediaProcessAsUser(Token,ApplicationName,CommandLine,nil,nil,InheritHandles,
    Flags or CREATE_UNICODE_ENVIRONMENT,Environment,Directory,Startup,Process);
end;

end.
