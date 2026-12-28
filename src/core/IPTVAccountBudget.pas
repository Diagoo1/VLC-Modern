unit IPTVAccountBudget;

interface

uses Winapi.Windows;

// One OS-owned byte-range lock per stream, shared by GUI/headless processes
// for the current Windows user. CloseHandle releases it on any thread and the
// OS releases it on process death; unlike a semaphore it cannot leak a count.
// INVALID_HANDLE_VALUE means busy/unavailable; never silently runs unbudgeted.
function AcquireIPTVAccountSlot(const AccountKey:string;Limit:Integer;out SlotIndex:Integer):THandle;
function UpdateIPTVAccountSlotLimit(Handle:THandle;SlotIndex,Limit:Integer):Boolean;
function ReadKnownIPTVAccountAlias(const SourceKey:string;out AccountIdentity:string):Boolean;
function PersistIPTVAccountAlias(const SourceKey,AccountIdentity:string):Boolean;
function PersistIPTVSourceConnectionLimit(const SourceKey:string;Limit:Integer):Boolean;

implementation

uses System.SysUtils, System.Classes, System.IOUtils, System.Hash, System.JSON,
  System.RegularExpressions, IPTVSecrets;

function BudgetDirectory:string;
begin
  var Root:=GetEnvironmentVariable('LOCALAPPDATA');
  if not TPath.IsPathRooted(Root) then raise EInvalidOperation.Create('Account budget directory unavailable');
  Result:=TPath.Combine(Root,'VLCModern\IPTV\connection-leases');
end;

function ReadAliases(const Path:string):TJSONObject;
begin
  Result:=nil;
  if not TFile.Exists(Path) then Exit(TJSONObject.Create);
  if TFile.GetSize(Path)>128*1024 then raise EConvertError.Create('Account alias storage limit');
  var ProtectedText:=TFile.ReadAllText(Path,TEncoding.UTF8);
  if not IsProtectedIPTVSecret(ProtectedText) then raise EConvertError.Create('Account alias protection required');
  var Clear:='';
  try Clear:=UnprotectIPTVSecret(ProtectedText);
  except if SetAsideLockedFile(Path) then Exit(TJSONObject.Create);raise;end;
  var Root:=TJSONObject.ParseJSONValue(Clear);
  try
    if not (Root is TJSONObject) or (TJSONObject(Root).Count>256) then
      raise EConvertError.Create('Invalid account aliases');
    for var Pair in TJSONObject(Root) do
      if (Pair.JsonString.Value='') or (Length(Pair.JsonString.Value)>256) or
        not (Pair.JsonValue is TJSONString) or
        not TRegEx.IsMatch(Pair.JsonValue.Value,'\A[0-9a-f]{64}\z') then
        raise EConvertError.Create('Invalid account alias');
    Result:=TJSONObject(Root);Root:=nil;
  finally Root.Free;end;
end;

function ReadKnownIPTVAccountAlias(const SourceKey:string;out AccountIdentity:string):Boolean;
begin
  Result:=False;AccountIdentity:='';
  try
    var Root:=ReadAliases(TPath.Combine(BudgetDirectory,'aliases.state'));
    try AccountIdentity:=Root.GetValue<string>(SourceKey,'');Result:=True;finally Root.Free;end;
  except AccountIdentity:='';Result:=False;end;
end;

function PersistIPTVAccountAlias(const SourceKey,AccountIdentity:string):Boolean;
begin
  Result:=False;
  if (SourceKey='') or (Length(SourceKey)>256) or
    not TRegEx.IsMatch(AccountIdentity,'\A[0-9a-f]{64}\z') then Exit;
  var Guard:=INVALID_HANDLE_VALUE;var Temp:='';
  try
    try
      var Directory:=BudgetDirectory;TDirectory.CreateDirectory(Directory);
      var Path:=TPath.Combine(Directory,'aliases.state');
      Guard:=CreateFile(PChar(Path+'.lock'),GENERIC_READ or GENERIC_WRITE,0,nil,
        OPEN_ALWAYS,FILE_ATTRIBUTE_NORMAL or FILE_FLAG_OPEN_REPARSE_POINT,0);
      if Guard=INVALID_HANDLE_VALUE then Exit;
      var Root:=ReadAliases(Path);
      try
        var Previous:=Root.GetValue<string>(SourceKey,'');
        // A stable source may not silently migrate an existing budget to a
        // different account; caller must register its actual new source key.
        if Previous<>'' then Exit(Previous=AccountIdentity);
        if Root.Count>=256 then Exit;
        Root.AddPair(SourceKey,AccountIdentity);
        var Bytes:=TEncoding.UTF8.GetBytes(ProtectIPTVSecret(Root.ToJSON));
        Temp:=Path+'.'+TGUID.NewGuid.ToString+'.tmp';
        var Output:=TFileStream.Create(Temp,fmCreate);
        try
          Output.WriteBuffer(Bytes[0],Length(Bytes));
          if not FlushFileBuffers(Output.Handle) then RaiseLastOSError;
        finally Output.Free;end;
        if not MoveFileEx(PChar(Temp),PChar(Path),MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then RaiseLastOSError;
        Result:=True;
      finally Root.Free;end;
    except Result:=False;end;
  finally
    if Guard<>INVALID_HANDLE_VALUE then CloseHandle(Guard);
    if (Temp<>'') and TFile.Exists(Temp) then try TFile.Delete(Temp);except end;
  end;
end;

function ReadSourceLimits(const Path:string):TJSONObject;
begin
  Result:=nil;
  if not TFile.Exists(Path) then Exit(TJSONObject.Create);
  if TFile.GetSize(Path)>128*1024 then raise EConvertError.Create('Connection limit storage bound');
  var Text:=TFile.ReadAllText(Path,TEncoding.UTF8);
  if not IsProtectedIPTVSecret(Text) then raise EConvertError.Create('Connection limit protection required');
  var Clear:='';
  try Clear:=UnprotectIPTVSecret(Text);
  except if SetAsideLockedFile(Path) then Exit(TJSONObject.Create);raise;end;
  var Root:=TJSONObject.ParseJSONValue(Clear);
  try
    if not (Root is TJSONObject) or (TJSONObject(Root).Count>256) then
      raise EConvertError.Create('Invalid connection limits');
    for var Pair in TJSONObject(Root) do
      if (Pair.JsonString.Value='') or (Length(Pair.JsonString.Value)>256) or
        not (Pair.JsonValue is TJSONNumber) or
        (StrToIntDef(Pair.JsonValue.Value,0)<1) or (StrToIntDef(Pair.JsonValue.Value,0)>8) then
        raise EConvertError.Create('Invalid connection limit');
    Result:=TJSONObject(Root);Root:=nil;
  finally Root.Free;end;
end;

function PersistIPTVSourceConnectionLimit(const SourceKey:string;Limit:Integer):Boolean;
begin
  Result:=False;
  if (SourceKey='') or (Length(SourceKey)>256) or (Limit<1) or (Limit>8) then Exit;
  var Guard:=INVALID_HANDLE_VALUE;var Temp:='';
  try
    try
      var Directory:=BudgetDirectory;TDirectory.CreateDirectory(Directory);
      var Path:=TPath.Combine(Directory,'limits.state');
      Guard:=CreateFile(PChar(Path+'.lock'),GENERIC_READ or GENERIC_WRITE,0,nil,
        OPEN_ALWAYS,FILE_ATTRIBUTE_NORMAL or FILE_FLAG_OPEN_REPARSE_POINT,0);
      if Guard=INVALID_HANDLE_VALUE then Exit;
      var Root:=ReadSourceLimits(Path);
      try
        var Previous:=Root.GetValue<Integer>(SourceKey,0);
        if Previous=Limit then Exit(True);
        if (Previous=0) and (Root.Count>=256) then Exit;
        Root.RemovePair(SourceKey).Free;
        Root.AddPair(SourceKey,TJSONNumber.Create(Limit));
        var Bytes:=TEncoding.UTF8.GetBytes(ProtectIPTVSecret(Root.ToJSON));
        Temp:=Path+'.'+TGUID.NewGuid.ToString+'.tmp';
        var Output:=TFileStream.Create(Temp,fmCreate);
        try
          Output.WriteBuffer(Bytes[0],Length(Bytes));
          if not FlushFileBuffers(Output.Handle) then RaiseLastOSError;
        finally Output.Free;end;
        if not MoveFileEx(PChar(Temp),PChar(Path),MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then RaiseLastOSError;
        Result:=True;
      finally Root.Free;end;
    except Result:=False;end;
  finally
    if Guard<>INVALID_HANDLE_VALUE then CloseHandle(Guard);
    if (Temp<>'') and TFile.Exists(Temp) then try TFile.Delete(Temp);except end;
  end;
end;

function SharedLimit(const AccountKey:string;Requested:Integer):Integer;
begin
  Result:=Requested;
  var Aliases:=ReadAliases(TPath.Combine(BudgetDirectory,'aliases.state'));
  try
    var Limits:=ReadSourceLimits(TPath.Combine(BudgetDirectory,'limits.state'));
    try
      for var Pair in Limits do
      begin
        var Account:=Aliases.GetValue<string>(Pair.JsonString.Value,'');
        if Account='' then Account:='source:'+Pair.JsonString.Value else Account:='account:'+Account;
        if (Account=AccountKey) and (StrToInt(Pair.JsonValue.Value)<Result) then
          Result:=StrToInt(Pair.JsonValue.Value);
      end;
    finally Limits.Free;end;
  finally Aliases.Free;end;
end;

function BudgetLockFileEx(FileHandle:THandle;Flags,Reserved,CountLow,CountHigh:DWORD;
  Overlapped:POverlapped):BOOL;stdcall;external 'kernel32.dll' name 'LockFileEx';
function BudgetUnlockFileEx(FileHandle:THandle;Reserved,CountLow,CountHigh:DWORD;
  Overlapped:POverlapped):BOOL;stdcall;external 'kernel32.dll' name 'UnlockFileEx';
function BudgetSetFilePointerEx(FileHandle:THandle;Distance:Int64;NewPosition:PInt64;
  Method:DWORD):BOOL;stdcall;external 'kernel32.dll' name 'SetFilePointerEx';

function LockByte(Handle:THandle;Index:Integer):Boolean;
begin
  var Overlap:=Default(TOverlapped);Overlap.Offset:=Index;
  Result:=BudgetLockFileEx(Handle,LOCKFILE_EXCLUSIVE_LOCK or LOCKFILE_FAIL_IMMEDIATELY,0,1,0,@Overlap);
end;
function UnlockByte(Handle:THandle;Index:Integer):Boolean;
begin
  var Overlap:=Default(TOverlapped);Overlap.Offset:=Index;
  Result:=BudgetUnlockFileEx(Handle,0,1,0,@Overlap);
end;

function UpdateIPTVAccountSlotLimit(Handle:THandle;SlotIndex,Limit:Integer):Boolean;
begin
  Result:=False;
  if (Handle=0) or (Handle=INVALID_HANDLE_VALUE) or (SlotIndex<0) or (SlotIndex>7) or
    (Limit<1) or (Limit>8) or not LockByte(Handle,8) then Exit;
  try
    var Value:=Byte(Limit);var Written:DWORD;
    Result:=BudgetSetFilePointerEx(Handle,16+SlotIndex,nil,FILE_BEGIN) and
      WriteFile(Handle,Value,1,Written,nil) and (Written=1);
  finally if not UnlockByte(Handle,8) then Result:=False;end;
end;

function AcquireIPTVAccountSlot(const AccountKey:string;Limit:Integer;out SlotIndex:Integer):THandle;
begin
  Result:=INVALID_HANDLE_VALUE;SlotIndex:=-1;
  if (AccountKey='') or (Length(AccountKey)>512) or (Limit<1) or (Limit>8) then Exit;
  var Handle:=INVALID_HANDLE_VALUE;
  try
    try
    var Directory:=BudgetDirectory;
    TDirectory.CreateDirectory(Directory);
    Limit:=SharedLimit(AccountKey,Limit);
    var Path:=TPath.Combine(Directory,THashSHA2.GetHashString(AccountKey)+'.slots');
    Handle:=CreateFile(PChar(Path),GENERIC_READ or GENERIC_WRITE,FILE_SHARE_READ or FILE_SHARE_WRITE,
      nil,OPEN_ALWAYS,FILE_ATTRIBUTE_NORMAL or FILE_FLAG_OPEN_REPARSE_POINT,0);
    if Handle=INVALID_HANDLE_VALUE then Exit;
    var Info:TByHandleFileInformation;
    if not GetFileInformationByHandle(Handle,Info) or
      ((Info.dwFileAttributes and (FILE_ATTRIBUTE_DIRECTORY or FILE_ATTRIBUTE_REPARSE_POINT))<>0) then Exit;
    // Slot eight serializes allocation/counting, with no wait on the UI.
    // Native kernel locks, not plaintext contents, are the authority.
    if not LockByte(Handle,8) then Exit;
    var FreeSlot:=-1;var Occupied:=0;var Effective:=Limit;
    for var I:=0 to 7 do
      if LockByte(Handle,I) then
      begin
        if FreeSlot<0 then FreeSlot:=I
        else if not UnlockByte(Handle,I) then Exit;
      end
      else
      begin
        if GetLastError<>ERROR_LOCK_VIOLATION then Exit;
        Inc(Occupied);
        // Each active handle publishes the limit under which it was opened.
        // A second process with a more generous setting must not bypass a
        // still-active process's stricter allowance. Stale free-slot bytes are
        // ignored; only an actual kernel-locked slot contributes authority.
        var ActiveLimit:Byte;var ReadCount:DWORD;
        if not BudgetSetFilePointerEx(Handle,16+I,nil,FILE_BEGIN) or
          not ReadFile(Handle,ActiveLimit,1,ReadCount,nil) or (ReadCount<>1) or
          (ActiveLimit<1) or (ActiveLimit>8) then Exit;
        if ActiveLimit<Effective then Effective:=ActiveLimit;
      end;
    if (Occupied>=Effective) or (FreeSlot<0) then Exit;
    var SavedLimit:=Byte(Limit);var Written:DWORD;
    if not BudgetSetFilePointerEx(Handle,16+FreeSlot,nil,FILE_BEGIN) or
      not WriteFile(Handle,SavedLimit,1,Written,nil) or (Written<>1) then Exit;
    if not UnlockByte(Handle,8) then Exit;
    Result:=Handle;SlotIndex:=FreeSlot;Handle:=INVALID_HANDLE_VALUE;
    except Result:=INVALID_HANDLE_VALUE;end;
  finally
    // Closing also releases every provisional slot on ALL error paths.
    if Handle<>INVALID_HANDLE_VALUE then CloseHandle(Handle);
  end;
end;

end.
