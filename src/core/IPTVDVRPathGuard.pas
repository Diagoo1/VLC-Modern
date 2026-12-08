unit IPTVDVRPathGuard;

interface

uses System.SysUtils;

// SCM loads its executable before any self-hash code can run. Installing an
// elevated-account service from a writable portable tree is therefore unsafe.
function IsIPTVDVRProtectedExecutable(const Executable:string):Boolean;
// Service-controller/elevated-helper writes to the owner's mutable profile
// must have only that owner's reduced file authority, including junctions.
function RunIPTVDVRRestrictedFileAction(const Action:TProc):Boolean;

implementation

uses Winapi.Windows, System.IOUtils, MediaToolToken;

type TDVRMapping=record Read,Write,Execute,All:DWORD;end;

function DVRFileSecurity(Name:PWideChar;Information:DWORD;Descriptor:Pointer;
  Bytes:DWORD;out Needed:DWORD):BOOL;stdcall;external advapi32 name 'GetFileSecurityW';
function DVRAccessCheck(Descriptor:Pointer;Token:THandle;Access:DWORD;
  var Mapping:TDVRMapping;Privileges:Pointer;var PrivilegeBytes:DWORD;
  out Granted:DWORD;out AccessStatus:BOOL):BOOL;stdcall;external advapi32 name 'AccessCheck';
function DVRDuplicateToken(Token:THandle;Level:Integer;out Duplicate:THandle):BOOL;stdcall;
  external advapi32 name 'DuplicateToken';
function DVRImpersonate(Token:THandle):BOOL;stdcall;external advapi32 name 'ImpersonateLoggedOnUser';
function DVRRevert:BOOL;stdcall;external advapi32 name 'RevertToSelf';

function ProtectedPath(const Path:string;Token:THandle;Directory,ApplicationDirectory:Boolean):Boolean;
begin
  Result:=False;
  var Attributes:=GetFileAttributes(PChar(Path));
  if (Attributes=INVALID_FILE_ATTRIBUTES) or ((Attributes and FILE_ATTRIBUTE_REPARSE_POINT)<>0) or
    (((Attributes and FILE_ATTRIBUTE_DIRECTORY)<>0)<>Directory) then Exit;
  var Needed:DWORD:=0;DVRFileSecurity(PChar(Path),7,nil,0,Needed); // owner + group + DACL
  if (Needed=0) or (Needed>65536) then Exit;
  var Descriptor:TBytes;SetLength(Descriptor,Needed);
  if not DVRFileSecurity(PChar(Path),7,@Descriptor[0],Needed,Needed) then Exit;
  var Mapping:TDVRMapping;Mapping.Read:=$120089;Mapping.Write:=$120116;
  Mapping.Execute:=$1200A0;Mapping.All:=$1F01FF;
  var Privileges:array[0..1023] of Byte;var PrivilegeBytes:DWORD:=SizeOf(Privileges);
  var Granted:DWORD:=0;var Allowed:BOOL:=False;
  if not DVRAccessCheck(@Descriptor[0],Token,$02000000,Mapping,@Privileges[0],
    PrivilegeBytes,Granted,Allowed) then Exit; // MAXIMUM_ALLOWED
  var Unsafe:DWORD:=STANDARD_RIGHTS_REQUIRED and $00010000 or WRITE_DAC or WRITE_OWNER;
  if Directory then
  begin
    Unsafe:=Unsafe or $40; // FILE_DELETE_CHILD would replace a protected descendant.
    if ApplicationDirectory then Unsafe:=Unsafe or $2 or $4; // add DLL/file/subdirectory
  end
  else Unsafe:=Unsafe or $2 or $4; // write/append executable bytes
  Result:=Allowed and ((Granted and Unsafe)=0);
end;

function IsIPTVDVRProtectedExecutable(const Executable:string):Boolean;
begin
  Result:=False;var Token,Impersonation:THandle;Token:=0;Impersonation:=0;
  try
    try
      var Path:=ExpandFileName(Executable);
      // Local fixed installation paths only, never a remote/mapped share.
      if (Length(Path)<4) or (Path[2]<>':') or (Path[3]<>'\') or
        (GetDriveType(PChar(Copy(Path,1,3)))<>DRIVE_FIXED) then Exit;
      if not CreateRestrictedMediaToken(Token) or not DVRDuplicateToken(Token,2,Impersonation) then Exit;
      if not ProtectedPath(Path,Impersonation,False,False) then Exit;
      Path:=ExtractFileDir(Path);var First:=True;var Depth:=0;
      while Path<>'' do
      begin
        Inc(Depth);if (Depth>128) or not ProtectedPath(Path,Impersonation,True,First) then Exit;
        First:=False;var Parent:=ExtractFileDir(Path);
        if (Parent='') or SameText(Parent,Path) then Break;Path:=Parent;
      end;
      Result:=True;
    except Result:=False;end;
  finally if Impersonation<>0 then CloseHandle(Impersonation);if Token<>0 then CloseHandle(Token);end;
end;

function RunIPTVDVRRestrictedFileAction(const Action:TProc):Boolean;
begin
  Result:=False;if not Assigned(Action) then Exit;
  var Token:THandle:=0;
  try
    if not CreateRestrictedMediaToken(Token) or not DVRImpersonate(Token) then Exit;
    try
      try Action();Result:=True;except Result:=False;end;
    finally
      // A failed revert remains reduced rather than silently gaining file
      // authority; the caller receives failure and cannot report success.
      if not DVRRevert then Result:=False;
    end;
  finally if Token<>0 then CloseHandle(Token);end;
end;

end.
