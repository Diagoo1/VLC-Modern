unit IPTVDVRServiceConfig;

interface

uses Winapi.Windows, System.SysUtils, System.Classes, IPTVMediaJobs;

type
  TIPTVDVRGrantKind=(dgRecurring,dgSeries);
  TIPTVDVRGrant=record
    Kind:TIPTVDVRGrantKind;
    ID,Signature,SourceKey,ItemKey,CategoryKey,ProviderID,Directory:string;
  end;
  TIPTVDVRConfig=record
    ID,OwnerSID,AccountName,Executable,ExecutableSHA256,DataRoot,CacheRoot,ProfileID:string;
    Enabled,RefreshGuides:Boolean;
    Grants:TArray<TIPTVDVRGrant>;
  end;

function IPTVDVRTokenSID(Token:THandle=0):string;
function IPTVDVRConfigurationID:string;
function IPTVDVRServiceName(const ID:string):string;
function IPTVDVRConfigPath(const ID:string):string;
function IPTVDVRStopPath(const ID:string):string;
function IPTVDVRRuleSignature(const Rule:TRecordingRule):string;overload;
function IPTVDVRRuleSignature(const Rule:TRecordingSeriesRule):string;overload;
function PrepareIPTVDVRConfiguration(const Rules:TArray<TRecordingRule>;
  const Series:TArray<TRecordingSeriesRule>;const ProfileID:string;
  ExplicitOptIn,RefreshGuides:Boolean;out Config:TIPTVDVRConfig;out ErrorCode:string):Boolean;
function ReadIPTVDVRConfiguration(const ID:string;out Config:TIPTVDVRConfig;out ErrorCode:string):Boolean;
function DisableIPTVDVRConfiguration(const ID:string):Boolean;
// Holds a deny-write/delete file handle while the pinned executable is used.
function AcquireIPTVDVRExecutable(const Config:TIPTVDVRConfig):TFileStream;
procedure WriteIPTVDVRServiceStatus(const ID,Code:string;NativeCode:Cardinal=0);
function ReadIPTVDVRServiceStatus(const ID:string):string;

implementation

uses System.IOUtils, System.JSON, System.Hash, System.RegularExpressions,
  System.DateUtils, System.Generics.Collections, PlaylistSource, PlayerPaths,
  IPTVLibraryDB, IPTVChannelPolicy;

const MaximumConfig=256*1024;

function DVRSIDText(SID:PSID;out Text:PWideChar):BOOL;stdcall;
  external advapi32 name 'ConvertSidToStringSidW';
function DVRUserName(NameFormat:Integer;Buffer:PWideChar;var Size:ULONG):BOOL;stdcall;
  external 'secur32.dll' name 'GetUserNameExW';

function ValidID(const ID:string):Boolean;
begin Result:=TRegEx.IsMatch(ID,'\A[0-9a-f]{64}\z');end;

function IPTVDVRTokenSID(Token:THandle):string;
begin
  Result:='';var Owned:=Token=0;
  if Owned then if not OpenProcessToken(GetCurrentProcess,TOKEN_QUERY,Token) then RaiseLastOSError;
  try
    var Size:DWORD:=0;GetTokenInformation(Token,TokenUser,nil,0,Size);
    if (Size=0) or (Size>65536) then raise EReadError.Create('dvr-token-invalid');
    var Bytes:TBytes;SetLength(Bytes,Size);
    if not GetTokenInformation(Token,TokenUser,@Bytes[0],Size,Size) then RaiseLastOSError;
    var Text:PWideChar:=nil;
    if not DVRSIDText(PTokenUser(@Bytes[0]).User.Sid,Text) then RaiseLastOSError;
    try Result:=Text;finally LocalFree(HLOCAL(Text));end;
  finally if Owned then CloseHandle(Token);end;
end;

function IPTVDVRConfigurationID:string;
begin Result:=LowerCase(THashSHA2.GetHashString(IPTVDVRTokenSID+#0+LowerCase(ExpandFileName(ParamStr(0)))));end;
function IPTVDVRServiceName(const ID:string):string;
begin
  if not ValidID(ID) then raise EArgumentException.Create('dvr-invalid-id');
  Result:='VLCModern.DVR.'+Copy(ID,1,32);
end;
function IPTVDVRConfigPath(const ID:string):string;
begin
  if not ValidID(ID) then raise EArgumentException.Create('dvr-invalid-id');
  Result:=TPath.Combine(IPTVCacheDirectory('dvr-service-v1'),ID+'.state');
end;
function IPTVDVRStopPath(const ID:string):string;
begin Result:=ChangeFileExt(IPTVDVRConfigPath(ID),'.stop');end;

function IPTVDVRRuleSignature(const Rule:TRecordingRule):string;
begin
  Result:=LowerCase(THashSHA2.GetHashString(Rule.ID+#0+Rule.Template.SourceKey+#0+
    Rule.Template.ItemKey+#0+ExpandFileName(Rule.Template.Directory)+#0+
    IntToStr(Rule.Template.StartUTC)+#0+IntToStr(Rule.Template.EndUTC)+#0+
    IntToStr(Rule.Weekdays)+#0+IntToStr(Ord(Rule.Enabled))));
end;
function IPTVDVRRuleSignature(const Rule:TRecordingSeriesRule):string;
begin
  Result:=LowerCase(THashSHA2.GetHashString(Rule.ID+#0+Rule.SourceKey+#0+Rule.ItemKey+#0+
    Rule.ChannelID+#0+Rule.MatchTitle+#0+ExpandFileName(Rule.Directory)+#0+
    IntToStr(Rule.PaddingBeforeSeconds)+#0+IntToStr(Rule.PaddingAfterSeconds)+#0+
    IntToStr(Ord(Rule.NewEpisodesOnly))+#0+IntToStr(Ord(Rule.Enabled))));
end;

function StreamSHA(Input:TStream):string;
begin
  var Hash:=THashSHA2.Create;var Bytes:TBytes;SetLength(Bytes,65536);Input.Position:=0;
  if (Input.Size<1) or (Input.Size>512*Int64(1024)*1024) then raise EReadError.Create('dvr-executable-size-limit');
  while Input.Position<Input.Size do
  begin var N:=Input.Read(Bytes[0],Length(Bytes));if N<=0 then raise EReadError.Create('dvr-executable-read-failed');Hash.Update(Bytes[0],N);end;
  Result:=LowerCase(Hash.HashAsString);Input.Position:=0;
end;

function AcquireIPTVDVRExecutable(const Config:TIPTVDVRConfig):TFileStream;
begin
  Result:=nil;
  if not SameText(Config.Executable,ExpandFileName(ParamStr(0))) or not ValidID(Config.ExecutableSHA256) then
    raise EArgumentException.Create('dvr-executable-binding-invalid');
  var Attr:=GetFileAttributes(PChar(Config.Executable));
  if (Attr=INVALID_FILE_ATTRIBUTES) or ((Attr and (FILE_ATTRIBUTE_DIRECTORY or FILE_ATTRIBUTE_REPARSE_POINT))<>0) then
    raise EReadError.Create('dvr-executable-path-invalid');
  var Input:=TFileStream.Create(Config.Executable,fmOpenRead or fmShareDenyWrite);
  try
    if StreamSHA(Input)<>Config.ExecutableSHA256 then raise EReadError.Create('dvr-executable-changed-reinstall-required');
    Result:=Input;Input:=nil;
  finally Input.Free;end;
end;

function ConfigJSON(const Config:TIPTVDVRConfig):TJSONObject;
begin
  Result:=TJSONObject.Create;
  Result.AddPair('format','vlc-dvr-service-1');Result.AddPair('id',Config.ID);
  Result.AddPair('owner',Config.OwnerSID);Result.AddPair('account',Config.AccountName);
  Result.AddPair('executable',Config.Executable);Result.AddPair('sha256',Config.ExecutableSHA256);
  Result.AddPair('data_root',Config.DataRoot);Result.AddPair('cache_root',Config.CacheRoot);
  Result.AddPair('profile',Config.ProfileID);Result.AddPair('enabled',TJSONBool.Create(Config.Enabled));
  Result.AddPair('refresh_guides',TJSONBool.Create(Config.RefreshGuides));
  var Rows:=TJSONArray.Create;Result.AddPair('grants',Rows);
  for var G in Config.Grants do
  begin
    var Row:=TJSONObject.Create;Rows.AddElement(Row);Row.AddPair('id',G.ID);
    Row.AddPair('kind',TJSONNumber.Create(Ord(G.Kind)));Row.AddPair('signature',G.Signature);
    Row.AddPair('source',G.SourceKey);Row.AddPair('item',G.ItemKey);Row.AddPair('category',G.CategoryKey);
    Row.AddPair('provider',G.ProviderID);Row.AddPair('directory',G.Directory);
  end;
end;

procedure SaveConfig(const Config:TIPTVDVRConfig);
begin
  var Path:=IPTVDVRConfigPath(Config.ID);TDirectory.CreateDirectory(ExtractFileDir(Path));
  var Lock:=CreateFile(PChar(Path+'.lock'),GENERIC_READ or GENERIC_WRITE,0,nil,OPEN_ALWAYS,FILE_ATTRIBUTE_NORMAL,0);
  if Lock=INVALID_HANDLE_VALUE then raise EWriteError.Create('dvr-config-busy');
  try
    var Root:=ConfigJSON(Config);
    try
      var Bytes:=ProtectIPTVData(TEncoding.UTF8.GetBytes(Root.ToJSON),True,MaximumConfig);
      if Length(Bytes)=0 then raise EWriteError.Create('dvr-config-dpapi-failed');
      var Temp:=Path+'.tmp';
      try
        var Output:=TFileStream.Create(Temp,fmCreate);
        try Output.WriteBuffer(Bytes[0],Length(Bytes));if not FlushFileBuffers(Output.Handle) then RaiseLastOSError;
        finally Output.Free;end;
        if not MoveFileEx(PChar(Temp),PChar(Path),MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then RaiseLastOSError;
      finally System.SysUtils.DeleteFile(Temp);end;
    finally Root.Free;end;
  finally CloseHandle(Lock);end;
end;

function PrepareIPTVDVRConfiguration(const Rules:TArray<TRecordingRule>;
  const Series:TArray<TRecordingSeriesRule>;const ProfileID:string;
  ExplicitOptIn,RefreshGuides:Boolean;out Config:TIPTVDVRConfig;out ErrorCode:string):Boolean;
begin
  Result:=False;Config:=Default(TIPTVDVRConfig);ErrorCode:='dvr-explicit-opt-in-required';
  if not ExplicitOptIn then Exit;
  if (Length(Rules)+Length(Series)=0) or (Length(Rules)>32) or (Length(Series)>32) then
  begin ErrorCode:='dvr-enabled-rules-required';Exit;end;
  try
    Config.ID:=IPTVDVRConfigurationID;Config.OwnerSID:=IPTVDVRTokenSID;
    var Account:array[0..512] of WideChar;var Size:ULONG:=Length(Account);
    if not DVRUserName(2,@Account[0],Size) then RaiseLastOSError;
    Config.AccountName:=PWideChar(@Account[0]);Config.Executable:=ExpandFileName(ParamStr(0));
    var Input:=TFileStream.Create(Config.Executable,fmOpenRead or fmShareDenyWrite);
    try Config.ExecutableSHA256:=StreamSHA(Input);finally Input.Free;end;
    Config.DataRoot:=ExpandFileName(PlayerDataPath(''));Config.CacheRoot:=ExpandFileName(IPTVCacheDirectory(''));
    Config.ProfileID:=ProfileID;Config.Enabled:=True;Config.RefreshGuides:=RefreshGuides;
    var DB:=TLibraryDatabase.Create;
    var Seen:=TDictionary<string,Boolean>.Create;
    try
      if DB.ActiveProfile<>ProfileID then raise EInvalidOperation.Create('dvr-profile-changed');
      for var Kind:=0 to 1 do
      begin
        var Count:=Length(Rules);if Kind=1 then Count:=Length(Series);
        for var I:=0 to Count-1 do
        begin
          var G:=Default(TIPTVDVRGrant);G.Kind:=TIPTVDVRGrantKind(Kind);
          if Kind=0 then
          begin
            if not Rules[I].Enabled then Continue;
            G.ID:=Rules[I].ID;G.Signature:=IPTVDVRRuleSignature(Rules[I]);
            G.SourceKey:=Rules[I].Template.SourceKey;G.ItemKey:=Rules[I].Template.ItemKey;
            G.Directory:=ExpandFileName(Rules[I].Template.Directory);
          end
          else
          begin
            if not Series[I].Enabled then Continue;
            G.ID:=Series[I].ID;G.Signature:=IPTVDVRRuleSignature(Series[I]);
            G.SourceKey:=Series[I].SourceKey;G.ItemKey:=Series[I].ItemKey;G.Directory:=ExpandFileName(Series[I].Directory);
          end;
          if not ValidID(G.ID) or Seen.ContainsKey(G.ID) or not TPath.IsPathRooted(G.Directory) then
            raise EArgumentException.Create('dvr-rule-invalid');
          var Entry:TLibraryEntry;
          if not DB.FindItem(G.SourceKey,G.ItemKey,ProfileID,Entry) or Entry.Missing or (Entry.Kind<>'Live TV') then
            raise EInvalidOperation.Create('dvr-rule-channel-missing');
          var Policy:=TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),G.SourceKey);
          try if not Policy.MayAccess(Entry.CategoryKey) then raise EInvalidOperation.Create('dvr-rule-policy-denied');
          finally Policy.Free;end;
          G.CategoryKey:=Entry.CategoryKey;G.ProviderID:=Entry.ProviderID;
          Seen.Add(G.ID,True);Config.Grants:=Config.Grants+[G];
        end;
      end;
      if Length(Config.Grants)=0 then raise EInvalidOperation.Create('dvr-enabled-rules-required');
    finally Seen.Free;DB.Free;end;
    SaveConfig(Config);System.SysUtils.DeleteFile(IPTVDVRStopPath(Config.ID));Result:=True;ErrorCode:='';
  except on E:Exception do begin Config:=Default(TIPTVDVRConfig);ErrorCode:='dvr-config-prepare-failed';end;end;
end;

function ReadIPTVDVRConfiguration(const ID:string;out Config:TIPTVDVRConfig;out ErrorCode:string):Boolean;
begin
  Result:=False;Config:=Default(TIPTVDVRConfig);ErrorCode:='dvr-config-invalid';
  var Root:TJSONValue:=nil;
  try
    try
      if not ValidID(ID) or (ID<>IPTVDVRConfigurationID) then Exit;
      var Path:=IPTVDVRConfigPath(ID);
      if not TFile.Exists(Path) or (TFile.GetSize(Path)>MaximumConfig) then Exit;
      var Bytes:=ProtectIPTVData(TFile.ReadAllBytes(Path),False,MaximumConfig);
      Root:=TJSONObject.ParseJSONValue(TEncoding.UTF8.GetString(Bytes));
      if not (Root is TJSONObject) or (Root.GetValue<string>('format','')<>'vlc-dvr-service-1') or
        (Root.GetValue<string>('id','')<>ID) then Exit;
      Config.ID:=ID;Config.OwnerSID:=Root.GetValue<string>('owner','');
      Config.AccountName:=Root.GetValue<string>('account','');Config.Executable:=Root.GetValue<string>('executable','');
      Config.ExecutableSHA256:=Root.GetValue<string>('sha256','');Config.DataRoot:=Root.GetValue<string>('data_root','');
      Config.CacheRoot:=Root.GetValue<string>('cache_root','');Config.ProfileID:=Root.GetValue<string>('profile','');
      Config.Enabled:=Root.GetValue<Boolean>('enabled',False);Config.RefreshGuides:=Root.GetValue<Boolean>('refresh_guides',False);
      if (Config.OwnerSID<>IPTVDVRTokenSID) or not SameText(Config.Executable,ExpandFileName(ParamStr(0))) or
        not SameText(Config.DataRoot,ExpandFileName(PlayerDataPath(''))) or
        not SameText(Config.CacheRoot,ExpandFileName(IPTVCacheDirectory(''))) or
        not ValidID(Config.ExecutableSHA256) or (Config.ProfileID='') or (Length(Config.ProfileID)>128) or
        (Config.AccountName='') or (Length(Config.AccountName)>512) then Exit;
      var Rows:=Root.FindValue('grants');
      if not (Rows is TJSONArray) or (TJSONArray(Rows).Count<1) or (TJSONArray(Rows).Count>64) then Exit;
      var Seen:=TDictionary<string,Boolean>.Create;
      try
        for var Row in TJSONArray(Rows) do
        begin
          if not (Row is TJSONObject) then Exit;
          var G:=Default(TIPTVDVRGrant);var Kind:=Row.GetValue<Integer>('kind',-1);
          if not (Kind in [0,1]) then Exit;G.Kind:=TIPTVDVRGrantKind(Kind);
          G.ID:=Row.GetValue<string>('id','');G.Signature:=Row.GetValue<string>('signature','');
          G.SourceKey:=Row.GetValue<string>('source','');G.ItemKey:=Row.GetValue<string>('item','');
          G.CategoryKey:=Row.GetValue<string>('category','');G.ProviderID:=Row.GetValue<string>('provider','');
          G.Directory:=Row.GetValue<string>('directory','');
          if not ValidID(G.ID) or not ValidID(G.Signature) or not ValidLibraryKey(G.SourceKey) or
            not ValidLibraryKey(G.ItemKey) or (Length(G.CategoryKey)>2048) or (Length(G.ProviderID)>2048) or
            not TPath.IsPathRooted(G.Directory) or (Length(G.Directory)>32700) or Seen.ContainsKey(G.ID) then Exit;
          Seen.Add(G.ID,True);Config.Grants:=Config.Grants+[G];
        end;
      finally Seen.Free;end;
      Result:=True;ErrorCode:='';
    except Result:=False;end;
  finally Root.Free;if not Result then Config:=Default(TIPTVDVRConfig);end;
end;

function DisableIPTVDVRConfiguration(const ID:string):Boolean;
begin
  Result:=False;var Config:TIPTVDVRConfig;var Error:string;
  try
    if not ReadIPTVDVRConfiguration(ID,Config,Error) then Exit;
    Config.Enabled:=False;SaveConfig(Config);Result:=True;
  except Result:=False;end;
end;

procedure WriteIPTVDVRServiceStatus(const ID,Code:string;NativeCode:Cardinal);
begin
  try
    if not ValidID(ID) or not TRegEx.IsMatch(Code,'\A[a-z0-9-]{1,128}\z') then Exit;
    var Path:=ChangeFileExt(IPTVDVRConfigPath(ID),'.status');var Temp:=Path+'.'+TGUID.NewGuid.ToString+'.tmp';
    try
      var Text:=Code+#10+UIntToStr(NativeCode)+#10+IntToStr(DateTimeToUnix(TTimeZone.Local.ToUniversalTime(Now),True));
      TFile.WriteAllText(Temp,Text,TEncoding.UTF8);
      MoveFileEx(PChar(Temp),PChar(Path),MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH);
    finally System.SysUtils.DeleteFile(Temp);end;
  except
    // Diagnostic persistence must never escape an SCM callback or prevent
    // native child/input cleanup when the profile volume is full/unavailable.
  end;
end;

function ReadIPTVDVRServiceStatus(const ID:string):string;
begin
  Result:='dvr-not-configured';
  try
    var Path:=ChangeFileExt(IPTVDVRConfigPath(ID),'.status');
    if TFile.Exists(Path) and (TFile.GetSize(Path)<=1024) then Result:=TFile.ReadAllText(Path,TEncoding.UTF8);
  except Result:='dvr-status-unavailable';end;
end;

end.
