unit MediaServiceSettings;

interface

function ReadMediaServiceSecret(const Name: string): string;
procedure WriteMediaServiceSecret(const Name, Value: string);

implementation

uses System.SysUtils, SettingsStore, PlayerPaths;

function EnvironmentName(const Name:string):string;
begin
  if Name='OpenSubtitlesKey' then Result:='OPENSUBTITLES_API_KEY'
  else if Name='OpenSubtitlesToken' then Result:='OPENSUBTITLES_TOKEN'
  else if Name='TMDBToken' then Result:='TMDB_ACCESS_TOKEN'
  else if Name='TranslationKey' then Result:='VLC_TRANSLATION_API_KEY'
  else raise EArgumentException.Create('Unknown media service credential');
end;

function ReadMediaServiceSecret(const Name:string):string;
begin
  var Env:=EnvironmentName(Name);
  var Settings:=TAppSettings.Create(PlayerDataPath('VLCModern.ini'));
  try
    Result:=Settings.ReadString('MediaServices',Name,'');
    // TAppSettings owns DPAPI and validated plaintext migration. Its ReadString
    // already returns clear text; decrypting/requiring the prefix here would
    // reject every correctly configured saved credential.
    if Result='' then Result:=Trim(GetEnvironmentVariable(Env));
  finally Settings.Free; end;
  if Length(Result)>8192 then raise EConvertError.Create('Service credential is too large');
  for var C in Result do if (C<' ') or (C=#127) then raise EConvertError.Create('Invalid service credential');
end;

procedure WriteMediaServiceSecret(const Name,Value:string);
begin
  EnvironmentName(Name);
  if Length(Value)>8192 then raise EArgumentException.Create('Service credential is too large');
  for var C in Value do if (C<' ') or (C=#127) then raise EArgumentException.Create('Invalid service credential');
  var Settings:=TAppSettings.Create(PlayerDataPath('VLCModern.ini'));
  try Settings.WriteString('MediaServices',Name,Trim(Value)); finally Settings.Free; end;
end;

end.
