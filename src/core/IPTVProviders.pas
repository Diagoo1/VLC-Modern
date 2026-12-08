unit IPTVProviders;

interface

uses System.SysUtils, System.JSON;

type
  TIPTVProviderKind = (pkPlaylist, pkXtream, pkStalker);
  TIPTVProviderCapability = (pcLive, pcMovies, pcSeries, pcGuide,
    pcProviderSearch, pcProviderPages, pcArchive, pcAccountInfo);
  TIPTVProviderCapabilities = set of TIPTVProviderCapability;
  TProviderConnection = record
    Kind: TIPTVProviderKind;
    BaseURL, Username, Password, OutputFormat: string;
    // SourceKey is the established caller-owned identity. Parsing a URL never
    // migrates favorites, policies, history, or an account to a new identity.
    OriginalSource, SourceKey: string;
    function EncodedUsername: string;
    function EncodedPassword: string;
    function APIURL(const Action: string = ''): string;
  end;
  TProviderAccount = record
    Available, Authorized, AuthorizationKnown, Trial, ServerOffsetKnown: Boolean;
    Status, Timezone: string;
    ExpiresUTC, ServerUTC: Int64;
    ActiveConnections, MaximumConnections, ServerOffsetMinutes: Integer;
    AllowedOutputFormats: TArray<string>;
  end;
  TStalkerProfile = record
    // Optional, provider-supplied values. Empty fields are not invented.
    Endpoint, Login, Password, Serial, DeviceID, DeviceID2, Signature: string;
  end;

function ProviderCapabilities(Kind: TIPTVProviderKind): TIPTVProviderCapabilities;
function TryParseXtreamSource(const Source: string; out Connection: TProviderConnection): Boolean;
function ProviderJSONText(Value: TJSONValue; const Path: string; const Fallback: string = ''): string;
function ParseProviderAccount(Value: TJSONValue): TProviderAccount;
function ProviderAuthExpired(Value: TJSONValue): Boolean;
function ProviderAuthFailureBody(const Body:string):Boolean;
procedure ConfigureStalkerProfile(const Portal, MAC: string; const Profile: TStalkerProfile);
function StalkerProfileFor(const Portal, MAC: string): TStalkerProfile;
function EncodeProviderComponent(const Text: string): string;
function EncodeStalkerCommand(const Text: string): string;
// Worker settings APIs. A preference never changes the source/favorites key.
function GetXtreamOutputPreference(const Source: string): string;
procedure SetXtreamOutputPreference(const Source, Preference: string);
function SelectXtreamLiveFormat(const Allowed: TArray<string>; const Preference: string): string;
// Connection budget identity only. Does not include password/output preference
// and never changes the established source or favorites key.
function IPTVProviderAccountIdentity(const Source:string;const MAC:string=''):string;
function IPTVStoredPlaybackAccountIdentity(const URL,ProviderID,Portal,MAC:string):string;

implementation

uses System.Net.URLClient, System.NetEncoding, System.StrUtils,
  System.Generics.Collections, System.SyncObjs, System.DateUtils,
  System.RegularExpressions, System.Math, System.Hash, SettingsStore;

var Profiles: TDictionary<string,TStalkerProfile>;
  ProfilesLock: TCriticalSection;

function IPTVProviderAccountIdentity(const Source,MAC:string):string;
begin
  Result:='';
  try
    var Connection:TProviderConnection;var Address:string;var Login:string;var Kind:string;
    if MAC='' then
    begin
      if not TryParseXtreamSource(Source,Connection) then Exit;
      Address:=Connection.BaseURL;Login:=Connection.Username;Kind:='xtream';
    end
    else
    begin
      if not TRegEx.IsMatch(MAC,'\A[0-9A-Fa-f]{2}(?::[0-9A-Fa-f]{2}){5}\z') then Exit;
      Address:=Source;Login:=UpperCase(MAC);Kind:='stalker';
    end;
    var URI:=TURI.Create(Address);
    if not (SameText(URI.Scheme,'http') or SameText(URI.Scheme,'https')) or
      (URI.Host='') or (URI.UserName<>'') or (URI.Password<>'') or
      (URI.Query<>'') or (URI.Fragment<>'') then Exit;
    var Port:=URI.Port;
    if Port<=0 then if SameText(URI.Scheme,'https') then Port:=443 else Port:=80;
    Result:=THashSHA2.GetHashString(Kind+#0+LowerCase(URI.Scheme)+#0+
      LowerCase(URI.Host)+#0+IntToStr(Port)+#0+URI.Path.TrimRight(['/'])+#0+Login);
  except Result:='';end;
end;

function IPTVStoredPlaybackAccountIdentity(const URL,ProviderID,Portal,MAC:string):string;
begin
  Result:='';
  if Portal<>'' then Exit(IPTVProviderAccountIdentity(Portal,MAC));
  if (Length(URL)>16384) or not StartsStr('xtream/live/',ProviderID) then Exit;
  var Parts:=TRegEx.Match(URL,'^(.+)/live/([^/?#]+)/([^/?#]+)/([^/?#]+)\.(ts|m3u8|rtmp)$');
  if not Parts.Success or (ProviderID<>'xtream/live/'+Parts.Groups[4].Value) then Exit;
  Result:=IPTVProviderAccountIdentity(Parts.Groups[1].Value+'/get.php?username='+Parts.Groups[2].Value+
    '&password='+Parts.Groups[3].Value+'&type=m3u_plus&output=ts');
end;

function EncodeProviderComponent(const Text: string): string;
const Hex: array[0..15] of Char = '0123456789ABCDEF';
begin
  Result := '';
  for var B in TEncoding.UTF8.GetBytes(Text) do
    if ((B>=Ord('A')) and (B<=Ord('Z'))) or ((B>=Ord('a')) and (B<=Ord('z'))) or
      ((B>=Ord('0')) and (B<=Ord('9'))) or (B in [45,46,95,126]) then
      Result := Result+Char(B)
    else Result := Result+'%'+Hex[B shr 4]+Hex[B and 15];
end;

function EncodeStalkerCommand(const Text: string): string;
const Hex: array[0..15] of Char = '0123456789ABCDEF';
begin
  if (Length(Text)>16384) or TRegEx.IsMatch(Text,'[\x00-\x1F\x7F]') then
    raise EArgumentException.Create('Invalid portal command.');
  Result := '';
  // MAG sends query-safe punctuation and existing percent sequences raw.
  // PHP applies ONE form decode: + becomes a space, %3A becomes a colon.
  // Separators (&, # and ;) are encoded so a command cannot add parameters.
  for var B in TEncoding.UTF8.GetBytes(Text) do
    if ((B>=Ord('A')) and (B<=Ord('Z'))) or ((B>=Ord('a')) and (B<=Ord('z'))) or
      ((B>=Ord('0')) and (B<=Ord('9'))) or
      (B in [33,36,37,40,41,42,43,44,45,46,47,58,61,63,64,91,93,95,126]) then
      Result := Result+Char(B)
    else Result := Result+'%'+Hex[B shr 4]+Hex[B and 15];
end;

function XtreamPreferenceKey(const Source:string):string;
var Connection:TProviderConnection;
begin
  if not TryParseXtreamSource(Source,Connection) then
    raise EArgumentException.Create('A valid Xtream source is required.');
  Result := THashSHA2.GetHashString(Connection.BaseURL+#0+Connection.Username);
end;

function GetXtreamOutputPreference(const Source:string):string;
var Settings:TAppSettings;
begin
  var Key := XtreamPreferenceKey(Source);
  Settings := TAppSettings.Create(ExtractFilePath(ParamStr(0))+'VLCModern_IPTV.ini');
  try Result := LowerCase(Trim(Settings.ReadString('CoreXtreamFormats',Key,'auto')));
  finally Settings.Free; end;
  if not ((Result='auto') or (Result='ts') or (Result='m3u8')) then Result := 'auto';
end;

procedure SetXtreamOutputPreference(const Source,Preference:string);
var Settings:TAppSettings;
begin
  var Choice := LowerCase(Trim(Preference));
  if not ((Choice='auto') or (Choice='ts') or (Choice='m3u8')) then
    raise EArgumentException.Create('Choose auto, ts or m3u8.');
  var Key := XtreamPreferenceKey(Source);
  Settings := TAppSettings.Create(ExtractFilePath(ParamStr(0))+'VLCModern_IPTV.ini');
  try Settings.WriteString('CoreXtreamFormats',Key,Choice);
  finally Settings.Free; end;
end;

function SelectXtreamLiveFormat(const Allowed:TArray<string>; const Preference:string):string;
var Known:TArray<string>; Value,Choice:string;
begin
  Known := nil;
  for var Item in Allowed do
  begin
    Value := LowerCase(Trim(Item));
    if (Value='ts') or (Value='m3u8') or (Value='rtmp') then
    begin
      var Present := False;
      for var Existing in Known do if Existing=Value then begin Present := True; Break; end;
      if not Present then Known := Known+[Value];
    end;
  end;
  Choice := LowerCase(Trim(Preference));
  if (Choice='ts') or (Choice='m3u8') then
  begin
    if Length(Known)=0 then Exit(Choice);
    for var Item in Known do if Item=Choice then Exit(Choice);
    Exit(Known[0]);
  end;
  for var Item in Known do if Item='m3u8' then Exit('m3u8');
  for var Item in Known do if Item='ts' then Exit('ts');
  if Length(Known)>0 then Exit(Known[0]);
  Result := 'm3u8';
end;

function TProviderConnection.EncodedUsername: string;
begin Result := EncodeProviderComponent(Username); end;

function TProviderConnection.EncodedPassword: string;
begin Result := EncodeProviderComponent(Password); end;

function TProviderConnection.APIURL(const Action: string): string;
begin
  Result := BaseURL+'/player_api.php?username='+EncodedUsername+'&password='+EncodedPassword;
  if Action<>'' then Result := Result+'&action='+EncodeProviderComponent(Action);
end;

function ProviderCapabilities(Kind: TIPTVProviderKind): TIPTVProviderCapabilities;
begin
  case Kind of
    pkXtream: Result := [pcLive,pcMovies,pcSeries,pcGuide,pcArchive,pcAccountInfo];
    pkStalker: Result := [pcLive,pcMovies,pcSeries,pcGuide,pcProviderSearch,pcProviderPages,pcArchive];
  else Result := [pcLive,pcMovies,pcSeries,pcGuide,pcArchive]; end;
  // Archive additionally requires per-item retention/template metadata.
  // Xtream's complete-array endpoints do not provide network pagination.
end;

function TryParseXtreamSource(const Source: string; out Connection: TProviderConnection): Boolean;
var URI:TURI; Fields:TDictionary<string,string>; Target,Query,Key,Value:string;
  At,Slash,EqualsAt:Integer;
begin
  Result := False; Connection := Default(TProviderConnection);
  if (Length(Source)>16384) or TRegEx.IsMatch(Source,'[\x00-\x20\\]') then Exit;
  try
    URI := TURI.Create(Source);
    if not (SameText(URI.Scheme,'http') or SameText(URI.Scheme,'https')) or
      (URI.Host='') or (URI.Username<>'') or (URI.Password<>'') or (URI.Fragment<>'') then Exit;
    At := Pos('?',Source); if At=0 then Exit;
    Target := Copy(Source,1,At-1); Query := Copy(Source,At+1,MaxInt);
    Slash := LastDelimiter('/',Target); if Slash<=Pos('://',Target)+2 then Exit;
    if not (SameText(Copy(Target,Slash+1,MaxInt),'get.php') or
      SameText(Copy(Target,Slash+1,MaxInt),'player_api.php')) then Exit;
    Fields := TDictionary<string,string>.Create;
    try
      for var Part in Query.Split(['&'],TStringSplitOptions.ExcludeEmpty) do
      begin
        EqualsAt := Pos('=',Part); if EqualsAt=0 then Continue;
        Key := LowerCase(TNetEncoding.URL.Decode(Copy(Part,1,EqualsAt-1)));
        Value := TNetEncoding.URL.Decode(Copy(Part,EqualsAt+1,MaxInt));
        if (Key='username') or (Key='password') or (Key='output') or (Key='type') then
        begin
          if Fields.ContainsKey(Key) then Exit; // No ambiguous duplicate credentials.
          if TRegEx.IsMatch(Value,'[\x00-\x1F\x7F]') then Exit;
          Fields.Add(Key,Value);
        end;
      end;
      if not Fields.TryGetValue('username',Connection.Username) or (Connection.Username='') or
        not Fields.TryGetValue('password',Connection.Password) or (Connection.Password='') then Exit;
      if Fields.TryGetValue('type',Value) and not (SameText(Value,'m3u_plus') or SameText(Value,'m3u')) then Exit;
      Connection.OutputFormat := 'ts';
      if Fields.TryGetValue('output',Value) then
      begin
        Value := LowerCase(Value);
        if not ((Value='ts') or (Value='m3u8')) then Exit;
        Connection.OutputFormat := Value;
      end;
      Connection.Kind := pkXtream;
      Connection.OriginalSource := Source;
      Connection.BaseURL := Copy(Target,1,Slash-1);
      Result := True;
    finally Fields.Free; end;
  except Result := False; end;
  if not Result then Connection := Default(TProviderConnection);
end;

function ProviderJSONText(Value:TJSONValue; const Path,Fallback:string):string;
var V:TJSONValue;
begin
  Result := Fallback; if Value=nil then Exit;
  V := Value.FindValue(Path);
  if (V is TJSONString) or (V is TJSONNumber) or (V is TJSONBool) then Result := V.Value;
end;

function ParseProviderAccount(Value:TJSONValue):TProviderAccount;
var Wall:TDateTime; Stamp:Int64; Text:string;
begin
  Result := Default(TProviderAccount);
  if (Value=nil) or not (Value.FindValue('user_info') is TJSONObject) then Exit;
  Result.Available := True;
  Result.ActiveConnections := -1; Result.MaximumConnections := -1;
  Result.Status := Copy(ProviderJSONText(Value,'user_info.status'),1,128);
  Text := LowerCase(Trim(ProviderJSONText(Value,'user_info.auth')));
  Result.AuthorizationKnown := (Text='1') or (Text='true') or (Text='0') or
    (Text='false') or (Trim(Result.Status)<>'');
  if Trim(Result.Status)<>'' then Result.Authorized := SameText(Trim(Result.Status),'active')
  else Result.Authorized := (Text='1') or (Text='true');
  if (Text='0') or (Text='false') then Result.Authorized := False;
  Text := LowerCase(Trim(ProviderJSONText(Value,'user_info.is_trial')));
  Result.Trial := (Text='1') or (Text='true');
  Result.ExpiresUTC := StrToInt64Def(ProviderJSONText(Value,'user_info.exp_date'),0);
  if (Result.ExpiresUTC<0) or (Result.ExpiresUTC>253402300799) then Result.ExpiresUTC := 0;
  if (Result.ExpiresUTC>0) and (Result.ExpiresUTC<=DateTimeToUnix(Now,False)) then
  begin Result.Authorized := False; Result.AuthorizationKnown := True; end;
  Result.ActiveConnections := EnsureRange(StrToIntDef(ProviderJSONText(Value,'user_info.active_cons'),-1),-1,1000000);
  Result.MaximumConnections := EnsureRange(StrToIntDef(ProviderJSONText(Value,'user_info.max_connections'),-1),-1,1000000);
  Result.Timezone := Copy(ProviderJSONText(Value,'server_info.timezone'),1,128);
  Stamp := StrToInt64Def(ProviderJSONText(Value,'server_info.timestamp_now'),0);
  if (Stamp>0) and (Stamp<=253402300799) then Result.ServerUTC := Stamp;
  Text := ProviderJSONText(Value,'server_info.time_now');
  if (Result.ServerUTC>0) and TRegEx.IsMatch(Text,'^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}$') then
    try
      Wall := EncodeDate(StrToInt(Copy(Text,1,4)),StrToInt(Copy(Text,6,2)),StrToInt(Copy(Text,9,2)))+
        EncodeTime(StrToInt(Copy(Text,12,2)),StrToInt(Copy(Text,15,2)),StrToInt(Copy(Text,18,2)),0);
      Stamp := DateTimeToUnix(Wall,True)-Result.ServerUTC;
      if (Abs(Stamp)<=14*3600) and (Abs(Stamp mod 60)<=2) then
      begin Result.ServerOffsetMinutes := Round(Stamp/60); Result.ServerOffsetKnown := True; end;
    except end;
  var Formats := Value.FindValue('user_info.allowed_output_formats');
  if Formats is TJSONArray then
    for var Item in TJSONArray(Formats) do
      if (Item is TJSONString) and (Length(Result.AllowedOutputFormats)<3) then
      begin
        Text := LowerCase(Trim(Item.Value));
        if not ((Text='ts') or (Text='m3u8') or (Text='rtmp')) then Continue;
        var Present := False;
        for var Existing in Result.AllowedOutputFormats do
          if Existing=Text then begin Present := True; Break; end;
        if not Present then Result.AllowedOutputFormats := Result.AllowedOutputFormats+[Text];
      end;
end;

function ProviderAuthFailureBody(const Body:string):Boolean;
begin
  Result := (Length(Trim(Body))<=64) and TRegEx.IsMatch(Trim(Body),
    '^(?:authorization\s+failed[.!]*(?:\s+[0-9]+)?|access\s+denied[.!]*|unauthorized\s+request[.!]*)$',
    [roIgnoreCase]);
end;

function ProviderAuthExpired(Value:TJSONValue):Boolean;
begin
  Result := False; if Value=nil then Exit;
  if (Value is TJSONString) and ProviderAuthFailureBody(Value.Value) then Exit(True);
  if ProviderAuthFailureBody(ProviderJSONText(Value,'js')) then Exit(True);
  var Auth := LowerCase(Trim(ProviderJSONText(Value,'user_info.auth')));
  if (Auth='0') or (Auth='false') then Exit(True);
  for var Path in TArray<string>.Create('error','message','js.error','js.message','js.msg') do
  begin
    var Message := LowerCase(Trim(ProviderJSONText(Value,Path)));
    if ProviderAuthFailureBody(Message) then Exit(True);
    if (Length(Message)<=200) and TRegEx.IsMatch(Message,
      '(?:authorization\s+failed|access\s+denied|unauthorized\s+request|auth\s+failed|invalid\s+token|token\s+expired|\bunauthorized\b)') then Exit(True);
    if (Message='authorization failed') or (Message='authentication failed') or
      (Message='unauthorized') or (Message='token expired') or (Message='invalid token') or
      (Message='access denied') then Exit(True);
  end;
  // Do not interpret arbitrary status integers as auth failures: provider
  // variants reuse those values for paging, subscriptions and empty results.
end;

procedure ConfigureStalkerProfile(const Portal,MAC:string; const Profile:TStalkerProfile);
begin
  if (Length(Portal)>4096) or (Length(MAC)>64) then raise EArgumentException.Create('Invalid portal identity.');
  for var S in TArray<string>.Create(Profile.Endpoint,Profile.Login,Profile.Password,
    Profile.Serial,Profile.DeviceID,Profile.DeviceID2,Profile.Signature) do
    if (Length(S)>4096) or TRegEx.IsMatch(S,'[\x00-\x1F\x7F]') then
      raise EArgumentException.Create('Invalid portal profile field.');
  ProfilesLock.Enter;
  try
    if not Profiles.ContainsKey(Portal+#0+UpperCase(MAC)) and (Profiles.Count>=64) then
      raise EInvalidOpException.Create('Portal profile limit reached.');
    Profiles.AddOrSetValue(Portal+#0+UpperCase(MAC),Profile);
  finally ProfilesLock.Leave; end;
end;

function StalkerProfileFor(const Portal,MAC:string):TStalkerProfile;
begin
  ProfilesLock.Enter;
  try if not Profiles.TryGetValue(Portal+#0+UpperCase(MAC),Result) then Result := Default(TStalkerProfile);
  finally ProfilesLock.Leave; end;
end;

initialization
  ProfilesLock := TCriticalSection.Create;
  Profiles := TDictionary<string,TStalkerProfile>.Create;
finalization
  Profiles.Free;
  ProfilesLock.Free;
end.
