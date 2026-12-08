unit IPTVChannelPolicy;

interface

uses System.SysUtils, System.Generics.Collections;

type
  TChannelPolicy = class
  private
    FPath, FMutexName: string;
    FUnlockedUntil: UInt64;
    FUnlockedKey, FStoredKey: string;
    FHidden, FRestricted, FDecisions: TDictionary<string,Boolean>;
    FValid, FOpen: Boolean;
    FRevision: string;
    function SyncUnlockState: Boolean;
    function Apply(Action: Integer; const CategoryID, Pin, NewPin: string;
      Flag: Boolean): Boolean;
  public
    constructor Create(const PolicyDirectory, SourceKey: string);
    destructor Destroy; override;
    function Refresh: Boolean;
    function MayAccessCached(const CategoryID: string): Boolean;
    function HasLimits: Boolean;
    function SetPIN(const CurrentPin, NewPin: string): Boolean;
    function Unlock(const Pin: string): Boolean;
    procedure Relock;
    function SetHidden(const CategoryID: string; Hidden: Boolean; const Pin: string): Boolean;
    function SetRestricted(const CategoryID: string; Restricted: Boolean; const Pin: string): Boolean;
    function MayAccess(const CategoryID: string): Boolean;
  end;

implementation

uses Winapi.Windows, System.Hash, System.JSON, System.IOUtils, System.Classes,
  System.RegularExpressions, System.DateUtils, System.SyncObjs;

const
  ReadAction = 0;
  PinAction = 1;
  UnlockAction = 2;
  HideAction = 3;
  RestrictAction = 4;
  LockAction = 5;
  Iterations = 210000;


type
  TPolicyGrant = record
    Key: string;
    UntilTick: UInt64;
  end;
var
  GrantLock: TCriticalSection;
  Grants: TDictionary<string,TPolicyGrant>;

procedure RevokeGrant(const Scope: string);
begin
  GrantLock.Enter;
  try Grants.Remove(Scope); finally GrantLock.Leave; end;
end;

procedure AllowGrant(const Scope, Key: string; UntilTick: UInt64);
begin
  var Grant := Default(TPolicyGrant);
  Grant.Key := Key; Grant.UntilTick := UntilTick;
  GrantLock.Enter;
  try Grants.AddOrSetValue(Scope,Grant); finally GrantLock.Leave; end;
end;

function FindGrant(const Scope: string; out Grant: TPolicyGrant): Boolean;
begin
  Grant := Default(TPolicyGrant);
  GrantLock.Enter;
  try
    Result := Grants.TryGetValue(Scope,Grant);
    if Result and (GetTickCount64>=Grant.UntilTick) then
    begin Grants.Remove(Scope); Grant := Default(TPolicyGrant); Result := False; end;
  finally GrantLock.Leave; end;
end;

function BCryptOpenAlgorithmProvider(out Handle: Pointer; Algorithm, ProviderName: PWideChar;
  Flags: ULONG): LongInt; stdcall; external 'bcrypt.dll';
function BCryptCloseAlgorithmProvider(Handle: Pointer; Flags: ULONG): LongInt;
  stdcall; external 'bcrypt.dll';
function BCryptGenRandom(Handle: Pointer; Buffer: PByte; Length, Flags: ULONG): LongInt;
  stdcall; external 'bcrypt.dll';
function BCryptDeriveKeyPBKDF2(Handle: Pointer; Password: PByte; PasswordLength: ULONG;
  Salt: PByte; SaltLength: ULONG; Count: UInt64; Key: PByte; KeyLength, Flags: ULONG): LongInt;
  stdcall; external 'bcrypt.dll';

function HexOf(const Bytes: TBytes): string;
begin
  Result := '';
  for var B in Bytes do Result := Result + IntToHex(B, 2);
end;

function PinKey(const Pin, SaltHex: string): string;
begin
  Result := '';
  if not TRegEx.IsMatch(Pin, '^[0-9]{4,12}$') or not TRegEx.IsMatch(SaltHex, '^[0-9A-F]{32}$') then Exit;
  var Password := TEncoding.UTF8.GetBytes(Pin);
  var Salt: TBytes;
  SetLength(Salt, 16);
  for var I := 0 to 15 do Salt[I] := StrToInt('$' + Copy(SaltHex, 2*I + 1, 2));
  var Handle: Pointer;
  if BCryptOpenAlgorithmProvider(Handle, 'SHA256', nil, 8) < 0 then Exit;
  try
    var Key: TBytes;
    SetLength(Key, 32);
    if BCryptDeriveKeyPBKDF2(Handle,@Password[0],Length(Password),@Salt[0],16,
      Iterations,@Key[0],32,0) >= 0 then Result := HexOf(Key);
    FillChar(Key[0], Length(Key), 0);
  finally
    FillChar(Password[0], Length(Password), 0);
    BCryptCloseAlgorithmProvider(Handle, 0);
  end;
end;

function Matches(const Actual, Expected: string): Boolean;
begin
  if (Length(Actual) <> 64) or (Length(Expected) <> 64) then Exit(False);
  var Difference := 0;
  for var I := 1 to 64 do Difference := Difference or (Ord(Actual[I]) xor Ord(Expected[I]));
  Result := Difference = 0;
end;

constructor TChannelPolicy.Create(const PolicyDirectory, SourceKey: string);
begin
  inherited Create;
  if (SourceKey = '') or not TPath.IsPathRooted(PolicyDirectory) then
    raise EArgumentException.Create('Scoped policy directory required');
  var ID := THashSHA2.GetHashString(SourceKey);
  FMutexName := 'Local\VLCModernPolicy' + ID;
  FPath := TPath.Combine(PolicyDirectory, ID + '.policy');
  FHidden := TDictionary<string,Boolean>.Create;
  FRestricted := TDictionary<string,Boolean>.Create;
  FDecisions := TDictionary<string,Boolean>.Create;
  Refresh;
end;

destructor TChannelPolicy.Destroy;
begin
  FDecisions.Free; FRestricted.Free; FHidden.Free;
  inherited;
end;

function TChannelPolicy.Refresh: Boolean;
begin
  var Previous := FRevision;
  FValid := False; FOpen := False; FStoredKey := '';
  FRevision := 'invalid';
  FHidden.Clear; FRestricted.Clear; FDecisions.Clear;
  try
    if GetFileAttributes(PChar(FPath))=INVALID_FILE_ATTRIBUTES then
    begin
      var ErrorCode := GetLastError;
      if (ErrorCode=ERROR_FILE_NOT_FOUND) or (ErrorCode=ERROR_PATH_NOT_FOUND) then
      begin FValid := True; FOpen := True; FRevision := 'absent'; end;
    end
    else if TFile.GetSize(FPath)<=1024*1024 then
    begin
      var Text := TFile.ReadAllText(FPath,TEncoding.UTF8);
      var Obj := TJSONObject.ParseJSONValue(Text);
      try
        if (Obj is TJSONObject) and (Obj.GetValue<string>('schema','')='1') then
        begin
          var Key := Obj.GetValue<string>('key');
          var Salt := Obj.GetValue<string>('salt');
          var Hidden := Obj.FindValue('hidden');
          var Restricted := Obj.FindValue('restricted');
          if (Hidden is TJSONObject) and (Restricted is TJSONObject) and
             (((Key='') and (Salt='')) or (TRegEx.IsMatch(Key,'^[0-9A-F]{64}$') and
                TRegEx.IsMatch(Salt,'^[0-9A-F]{32}$'))) then
          begin
            for var Pair in TJSONObject(Hidden) do FHidden.AddOrSetValue(Pair.JsonString.Value,True);
            for var Pair in TJSONObject(Restricted) do FRestricted.AddOrSetValue(Pair.JsonString.Value,True);
            FStoredKey := Key;
            FValid := True;
            SyncUnlockState;
            FRevision := THashSHA2.GetHashString(Text)+IntToStr(Ord(FOpen));
          end;
        end;
      finally Obj.Free; end;
    end;
  except FValid := False; FRevision := 'invalid'; end;
  Result := Previous<>FRevision;
end;

function TChannelPolicy.SyncUnlockState: Boolean;
begin
  var WasOpen := FOpen;
  var Grant: TPolicyGrant;
  FUnlockedKey := ''; FUnlockedUntil := 0;
  if FindGrant(FMutexName,Grant) then
  begin FUnlockedKey := Grant.Key; FUnlockedUntil := Grant.UntilTick; end;
  FOpen := FValid and ((FStoredKey='') or
    ((FStoredKey=FUnlockedKey) and (GetTickCount64<FUnlockedUntil)));
  Result := WasOpen<>FOpen;
  if Result then FDecisions.Clear;
end;

function TChannelPolicy.HasLimits: Boolean;
begin
  SyncUnlockState;
  Result := not FValid or (FHidden.Count>0) or (not FOpen and (FRestricted.Count>0));
end;

function TChannelPolicy.MayAccessCached(const CategoryID: string): Boolean;
begin
  if not FValid then Exit(False);
  if not HasLimits then Exit(True);
  // An unresolved category cannot establish that it is allowed.
  if CategoryID='' then Exit(False);
  if FDecisions.TryGetValue(CategoryID,Result) then Exit;
  var ID := THashSHA2.GetHashString(CategoryID);
  Result := not FHidden.ContainsKey(ID) and (FOpen or not FRestricted.ContainsKey(ID));
  FDecisions.AddOrSetValue(CategoryID,Result);
end;

procedure ReplacePair(Obj: TJSONObject; const Name, Value: string);
begin
  Obj.RemovePair(Name).Free;
  Obj.AddPair(Name, Value);
end;

function TChannelPolicy.Apply(Action: Integer; const CategoryID, Pin, NewPin: string;
  Flag: Boolean): Boolean;
begin
  Result := False;
  var Lock := CreateMutex(nil, False, PChar(FMutexName));
  if Lock = 0 then Exit;
  try
    if not (WaitForSingleObject(Lock,5000) in [WAIT_OBJECT_0, WAIT_ABANDONED]) then Exit;
    try
      if Action = LockAction then
      begin
        FUnlockedKey := '';
        FUnlockedUntil := 0;
        RevokeGrant(FMutexName);
        Exit(True);
      end;
      try
        var Obj: TJSONObject;
        if TFile.Exists(FPath) then
        begin
          if TFile.GetSize(FPath) > 1024*1024 then Exit;
          var Parsed := TJSONObject.ParseJSONValue(TFile.ReadAllText(FPath,TEncoding.UTF8));
          if not (Parsed is TJSONObject) then begin Parsed.Free; Exit; end;
          Obj := TJSONObject(Parsed);
        end
        else
        begin
          Obj := TJSONObject.Create;
          Obj.AddPair('schema','1');
          Obj.AddPair('salt','');
          Obj.AddPair('key','');
          Obj.AddPair('attempts','0');
          Obj.AddPair('retryUTC','0');
          Obj.AddPair('hidden',TJSONObject.Create);
          Obj.AddPair('restricted',TJSONObject.Create);
        end;
        try
          if Obj.GetValue<string>('schema') <> '1' then Exit;
          var Salt := Obj.GetValue<string>('salt');
          var Key := Obj.GetValue<string>('key');
          if ((Salt = '') <> (Key = '')) or
             ((Key <> '') and (not TRegEx.IsMatch(Key,'^[0-9A-F]{64}$') or
             not TRegEx.IsMatch(Salt,'^[0-9A-F]{32}$'))) then Exit;
          var Hidden := Obj.GetValue('hidden') as TJSONObject;
          var Restricted := Obj.GetValue('restricted') as TJSONObject;
          if (Hidden = nil) or (Restricted = nil) then Exit;
          var Category := THashSHA2.GetHashString(CategoryID);
          var Attempts := StrToInt(Obj.GetValue<string>('attempts'));
          var RetryUTC := StrToInt64(Obj.GetValue<string>('retryUTC'));
          if (Attempts < 0) or (Attempts > 5) or (RetryUTC < 0) then Exit;
          if Action = ReadAction then
          begin
            if Hidden.GetValue(Category) <> nil then Exit(False);
            if (Key = '') or (Restricted.GetValue(Category) = nil) then Exit(True);
            if (Key <> FUnlockedKey) or (GetTickCount64 >= FUnlockedUntil) then Exit(False);
            Exit(True);
          end;
          var NowUTC := DateTimeToUnix(Now,False);
          if (Key <> '') and (RetryUTC > NowUTC) then Exit;
          var Verified := (Key = '') or Matches(PinKey(Pin,Salt), Key);
          if not Verified then
          begin
            Inc(Attempts);
            if Attempts >= 5 then
            begin
              Attempts := 0;
              ReplacePair(Obj,'retryUTC',IntToStr(NowUTC+60));
            end;
            ReplacePair(Obj,'attempts',IntToStr(Attempts));
          end
          else
          begin
            ReplacePair(Obj,'attempts','0');
            ReplacePair(Obj,'retryUTC','0');
            case Action of
              PinAction:
                begin
                  if NewPin = '' then begin Salt := ''; Key := ''; end
                  else
                  begin
                    var Bytes: TBytes;
                    SetLength(Bytes,16);
                    if BCryptGenRandom(nil,@Bytes[0],16,2) < 0 then Exit;
                    Salt := HexOf(Bytes);
                    Key := PinKey(NewPin,Salt);
                    if Key = '' then Exit;
                  end;
                  ReplacePair(Obj,'salt',Salt);
                  ReplacePair(Obj,'key',Key);
                end;
              HideAction,RestrictAction:
                begin
                  if (CategoryID = '') or ((Action=RestrictAction) and Flag and (Key='')) then Exit;
                  var Collection := Hidden;
                  if Action = RestrictAction then Collection := Restricted;
                  Collection.RemovePair(Category).Free;
                  if Flag then Collection.AddPair(Category,'1');
                end;
            end;
          end;
          TDirectory.CreateDirectory(ExtractFileDir(FPath));
          TFile.WriteAllText(FPath+'.tmp',Obj.ToJSON,TEncoding.UTF8);
          if not MoveFileEx(PChar(FPath+'.tmp'),PChar(FPath),
            MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then Exit;
          if Verified and (Action = UnlockAction) then
          begin
            FUnlockedKey := Key;
            FUnlockedUntil := GetTickCount64 + 300000;
            AllowGrant(FMutexName,Key,FUnlockedUntil);
          end;
          if Verified and (Action = PinAction) then
          begin FUnlockedKey := ''; FUnlockedUntil := 0; RevokeGrant(FMutexName); end;
          Result := Verified;
        finally
          Obj.Free;
        end;
      except
        Result := False;
      end;
    finally
      ReleaseMutex(Lock);
    end;
  finally
    CloseHandle(Lock);
  end;
end;

function TChannelPolicy.SetPIN(const CurrentPin, NewPin: string): Boolean;
begin Result := Apply(PinAction,'',CurrentPin,NewPin,False); Refresh; end;
function TChannelPolicy.Unlock(const Pin: string): Boolean;
begin Result := Apply(UnlockAction,'',Pin,'',False); Refresh; end;
procedure TChannelPolicy.Relock;
begin Apply(LockAction,'','','',False); Refresh; end;
function TChannelPolicy.SetHidden(const CategoryID: string; Hidden: Boolean; const Pin: string): Boolean;
begin Result := Apply(HideAction,CategoryID,Pin,'',Hidden); Refresh; end;
function TChannelPolicy.SetRestricted(const CategoryID: string; Restricted: Boolean; const Pin: string): Boolean;
begin Result := Apply(RestrictAction,CategoryID,Pin,'',Restricted); Refresh; end;
function TChannelPolicy.MayAccess(const CategoryID: string): Boolean;
begin Refresh; Result := MayAccessCached(CategoryID); end;
initialization
  GrantLock := TCriticalSection.Create;
  Grants := TDictionary<string,TPolicyGrant>.Create;
finalization
  Grants.Free;
  GrantLock.Free;
end.

