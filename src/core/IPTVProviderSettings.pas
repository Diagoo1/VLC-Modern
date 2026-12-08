unit IPTVProviderSettings;

interface

uses System.SysUtils, IPTVProviders;

function StalkerDeviceSection(const Portal,MAC:string):string;
procedure ApplyStalkerDeviceProfile(const Portal,MAC:string);
// Returns only a saved, exactly scope-matched original provider connection.
// Never guesses an account/API host from a CDN playback URL.
function ReadSavedIPTVSource(const Scope:string;out Source,MAC:string):Boolean;

implementation

uses System.Hash, System.Classes, System.StrUtils, System.NetEncoding,
  System.RegularExpressions, SettingsStore, IPTVCatalogSupport;

function ReadSavedIPTVSource(const Scope:string;out Source,MAC:string):Boolean;
begin
  Result:=False;Source:='';MAC:='';
  if not TRegEx.IsMatch(Scope,'\A[0-9a-fA-F]{64}\z') then Exit;
  var Store:=TAppSettings.Create(ExtractFilePath(ParamStr(0))+'VLCModern_IPTV.ini');
  var IDs:=TStringList.Create;
  try
    Store.ReadSection('Profiles',IDs);if IDs.Count>256 then Exit;
    for var ID in IDs do
    begin
      var Section:='Profile_'+ID;var Kind:=Store.ReadString(Section,'Type','');
      var Endpoint:=Trim(Store.ReadString(Section,'ServerUrl',''));
      var Login:=Trim(Store.ReadString(Section,'UsernameOrMac',''));
      if SameText(Kind,'StalkerMac') then
      begin
        if SameText(THashSHA2.GetHashString(Endpoint+#0+UpperCase(Login)),Scope) then
        begin Source:=Endpoint;MAC:=Login;Exit(True);end;
      end
      else
      begin
        if SameText(Kind,'Xtream') then
          Endpoint:=Endpoint.TrimRight(['/'])+'/get.php?username='+TNetEncoding.URL.Encode(Login)+
            '&password='+TNetEncoding.URL.Encode(Trim(Store.ReadString(Section,'Password','')))+
            '&type=m3u_plus&output=ts'
        else if SameText(Kind,'LocalFile') and (Endpoint<>'') then Endpoint:=ExpandFileName(Endpoint)
        else if not SameText(Kind,'M3UUrl') then Continue;
        if SameText(ScopedPlaylistKey(Endpoint,False),Scope) or
          (SameText(Kind,'Xtream') and SameText(ScopedPlaylistKey(Endpoint,True),Scope)) then
        begin Source:=Endpoint;Exit(True);end;
      end;
    end;
  finally IDs.Free;Store.Free;end;
end;

function StalkerDeviceSection(const Portal,MAC:string):string;
begin Result := 'IPTVDevice_'+THashSHA2.GetHashString(Portal+#0+UpperCase(Trim(MAC))); end;

procedure ApplyStalkerDeviceProfile(const Portal,MAC:string);
var Store:TAppSettings; Profile:TStalkerProfile; Section:string;
begin
  Profile := Default(TStalkerProfile); Section := StalkerDeviceSection(Portal,MAC);
  try
    Store := TAppSettings.Create(ExtractFilePath(ParamStr(0))+'VLCModern_IPTV.ini');
    try
      if not Store.SectionExists(Section) then Exit; // retain an explicitly configured in-memory profile
      Profile.Endpoint := Store.ReadString(Section,'Endpoint','');
      Profile.Login := Store.ReadString(Section,'Login','');
      Profile.Password := Store.ReadString(Section,'Password','');
      Profile.Serial := Store.ReadString(Section,'Serial','');
      Profile.DeviceID := Store.ReadString(Section,'DeviceID','');
      Profile.DeviceID2 := Store.ReadString(Section,'DeviceID2','');
      Profile.Signature := Store.ReadString(Section,'Signature','');
    finally Store.Free; end;
    ConfigureStalkerProfile(Portal,MAC,Profile);
  except
    // Corrupt protected fields must not silently downgrade to a different
    // device profile. Never expose protected values or filenames in errors.
    raise EConvertError.Create('The saved provider profile could not be read.');
  end;
end;

end.
