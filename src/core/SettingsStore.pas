unit SettingsStore;

interface

uses System.Classes, System.IniFiles, System.Win.Registry;

type
  TAppSettings = class(TCustomIniFile)
  private
    FProtectIPTV: Boolean;
    FStore: TCustomIniFile;
    FPortable: Boolean;
    function SensitiveIPTVKey(const Section, Ident: string): Boolean;
    procedure ProtectStoredSecrets;
  public
    constructor Create(const LegacyFile: string);
    destructor Destroy; override;
    function ReadString(const Section, Ident, Default: string): string; override;
    procedure WriteString(const Section, Ident, Value: string); override;
    function ReadInteger(const Section, Ident: string; Default: Integer): Integer; override;
    procedure WriteInteger(const Section, Ident: string; Value: Integer); override;
    function ReadInt64(const Section, Ident: string; Default: Int64): Int64; override;
    procedure WriteInt64(const Section, Ident: string; Value: Int64); override;
    function ReadBool(const Section, Ident: string; Default: Boolean): Boolean; override;
    procedure WriteBool(const Section, Ident: string; Value: Boolean); override;
    function ReadFloat(const Section, Ident: string; Default: Double): Double; override;
    procedure WriteFloat(const Section, Ident: string; Value: Double); override;
    function ReadDate(const Section, Ident: string; Default: TDateTime): TDateTime; override;
    procedure WriteDate(const Section, Ident: string; Value: TDateTime); override;
    function ReadDateTime(const Section, Ident: string; Default: TDateTime): TDateTime; override;
    procedure WriteDateTime(const Section, Ident: string; Value: TDateTime); override;
    function ReadTime(const Section, Ident: string; Default: TDateTime): TDateTime; override;
    procedure WriteTime(const Section, Ident: string; Value: TDateTime); override;
    procedure ReadSection(const Section: string; Strings: TStrings); override;
    procedure ReadSections(Strings: TStrings); overload; override;
    procedure ReadSections(const Section: string; Strings: TStrings); overload; override;
    procedure ReadSubSections(const Section: string; Strings: TStrings; Recurse: Boolean = False); override;
    procedure ReadSectionValues(const Section: string; Strings: TStrings); override;
    function SectionExists(const Section: string): Boolean; override;
    function ValueExists(const Section, Ident: string): Boolean; override;
    procedure EraseSection(const Section: string); override;
    procedure DeleteKey(const Section, Ident: string); override;
    procedure UpdateFile; override;
    // A saved secret that Windows can no longer open. It reads as empty and stays
    // stored until a new value replaces it.
    function SecretLocked(const Section, Ident: string): Boolean;
    function Snapshot: string;
    procedure Restore(const Data: string; AllowEmpty: Boolean = False);
    property Portable: Boolean read FPortable;
  end;

function SettingsRegistryRoot: string;

implementation

uses System.SysUtils, System.StrUtils, System.IOUtils, System.NetEncoding,
  Winapi.Windows, IPTVSecrets, PlayerPaths;

var SecretsChecked: TStringList; // stores whose old secrets are protected by now

type
  TPortableSettingsIni = class(TIniFile)
  public
    function ReadString(const Section, Ident, Default: string): string; override;
    procedure WriteString(const Section, Ident, Value: string); override;
    procedure ReadSectionValues(const Section: string; Strings: TStrings); override;
  end;

function TPortableSettingsIni.ReadString(const Section, Ident, Default: string): string;
var Buffer: TArray<Char>; Count: Cardinal;
begin
  // Some RTL TIniFile versions use a 2 KiB ReadString buffer. A DPAPI token may
  // exceed that size, so grow a bounded buffer instead of truncating ciphertext.
  SetLength(Buffer, 4096);
  repeat
    Count := GetPrivateProfileString(PChar(Section), PChar(Ident), PChar(Default),
      @Buffer[0], Length(Buffer), PChar(FileName));
    if Count < Cardinal(Length(Buffer) - 1) then Break;
    if Length(Buffer) >= 262144 then raise EReadError.Create('Portable settings value exceeds its limit');
    SetLength(Buffer, Length(Buffer) * 2);
  until False;
  SetString(Result, PChar(@Buffer[0]), Count);
  if Result.StartsWith('portable-utf8-v1:') then
    Result := TEncoding.UTF8.GetString(TNetEncoding.Base64.DecodeStringToBytes(Copy(Result, 18, MaxInt)));
end;

procedure TPortableSettingsIni.WriteString(const Section, Ident, Value: string);
begin
  if Length(Value) > 65536 then raise EWriteError.Create('Portable settings value exceeds its limit');
  if Value.Contains(#0) or Value.Contains(#13) or Value.Contains(#10) or
    (Trim(Value) <> Value) or Value.StartsWith('"') or Value.StartsWith('''') or
    Value.StartsWith('portable-utf8-v1:') then
    inherited WriteString(Section, Ident, 'portable-utf8-v1:' +
      TNetEncoding.Base64.EncodeBytesToString(TEncoding.UTF8.GetBytes(Value)).Replace(#13, '').Replace(#10, ''))
  else inherited WriteString(Section, Ident, Value);
end;

procedure TPortableSettingsIni.ReadSectionValues(const Section: string; Strings: TStrings);
var Keys: TStringList;
begin
  Keys := TStringList.Create;
  try
    ReadSection(Section, Keys); Strings.Clear;
    for var Key in Keys do Strings.Add(Key + '=' + ReadString(Section, Key, ''));
  finally Keys.Free; end;
end;

function SettingsRegistryRoot: string;
var TestID: string;
begin
  Result := 'Software\Orvana\VLCModern';
  TestID := GetEnvironmentVariable('VLC_SETTINGS_TEST_ID');
  if TestID <> '' then
  begin
    for var C in TestID do
      if not CharInSet(C, ['a'..'z', 'A'..'Z', '0'..'9', '-']) then
        raise EArgumentException.Create('Invalid isolated settings identifier');
    Result := Result + '\Tests\' + TestID;
  end;
end;

procedure CopyValues(Source, Target: TCustomIniFile);
var Sections, Keys, Values: TStringList;
begin
  Sections := TStringList.Create;
  Keys := TStringList.Create;
  Values := TStringList.Create;
  try
    Source.ReadSections(Sections);
    for var Section in Sections do
    begin
      Source.ReadSection(Section, Keys);
      Values.Clear;
      Source.ReadSectionValues(Section, Values);
      for var Key in Keys do
        Target.WriteString(Section, Key, Values.Values[Key]);
    end;
  finally Values.Free; Keys.Free; Sections.Free; end;
end;

constructor TAppSettings.Create(const LegacyFile: string);
var Legacy: TIniFile; StorePath: string;
begin
  FPortable := PlayerPortableMode;
  if FPortable then StorePath := PlayerDataPath(ExtractFileName(LegacyFile))
  else StorePath := SettingsRegistryRoot + '\' + ChangeFileExt(ExtractFileName(LegacyFile), '');
  inherited Create(StorePath);
  if FPortable then
  begin
    ForceDirectories(ExtractFileDir(StorePath));
    // Windows' profile API supports UTF-16 INI data only when the BOM already
    // exists. Create it once without truncating an existing portable profile.
    var Handle := CreateFile(PChar(StorePath), GENERIC_WRITE, FILE_SHARE_READ or FILE_SHARE_WRITE,
      nil, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, 0);
    if Handle <> INVALID_HANDLE_VALUE then
    try
      var BOM: Word := $FEFF; var Written: Cardinal;
      if not WriteFile(Handle, BOM, SizeOf(BOM), Written, nil) or (Written <> SizeOf(BOM)) then RaiseLastOSError;
    finally CloseHandle(Handle); end
    else if GetLastError <> ERROR_FILE_EXISTS then RaiseLastOSError;
    FStore := TPortableSettingsIni.Create(StorePath);
  end
  else FStore := TRegistryIniFile.Create(StorePath, KEY_READ or KEY_WRITE);
  FProtectIPTV := SameText(ChangeFileExt(ExtractFileName(LegacyFile),''),'VLCModern_IPTV');
  // Accounts saved by older builds may still be plain text in sections that are only read later
  // (profiles, fallback portal). Encrypt every existing secret once, verified, when the store opens.
  // Once for each store in a run: everything written later is protected as it
  // is written, and undoing every secret at each opening held the window.
  if FProtectIPTV then
  begin
    TMonitor.Enter(SecretsChecked);
    try
      if SecretsChecked.IndexOf(StorePath)<0 then
      begin
        ProtectStoredSecrets;
        SecretsChecked.Add(StorePath);
      end;
    finally TMonitor.Exit(SecretsChecked); end;
  end;
  // Explicit portable mode is isolated. It must not read/import another user's
  // registry profile or an arbitrary legacy file outside the portable data root.
  if FPortable then Exit;
  if not ReadBool('__Store', 'Migrated', False) then
  begin
    if FileExists(LegacyFile) then
    begin
      Legacy := TIniFile.Create(LegacyFile);
      try CopyValues(Legacy, Self); finally Legacy.Free; end;
    end;
    WriteBool('__Store', 'Migrated', True);
  end;
end;

destructor TAppSettings.Destroy;
begin
  FStore.Free;
  inherited;
end;

function TAppSettings.SensitiveIPTVKey(const Section,Ident:string):Boolean;
begin
  Result := (SameText(Section,'MediaServices') and
    (SameText(Ident,'OpenSubtitlesKey') or SameText(Ident,'OpenSubtitlesToken') or
     SameText(Ident,'TMDBToken') or SameText(Ident,'TranslationKey'))) or
    (FProtectIPTV and
    (SameText(Ident,'ServerUrl') or SameText(Ident,'UsernameOrMac') or
     SameText(Ident,'Password') or SameText(Ident,'Login') or
     SameText(Ident,'Serial') or SameText(Ident,'DeviceID') or
     SameText(Ident,'DeviceID2') or SameText(Ident,'Signature') or
     SameText(Ident,'Endpoint') or SameText(Ident,'Token')));
end;

procedure TAppSettings.ProtectStoredSecrets;
begin
  if not FProtectIPTV then Exit;
  var Sections:=TStringList.Create;var Keys:=TStringList.Create;
  try
    FStore.ReadSections(Sections);
    for var Section in Sections do
    begin
      Keys.Clear;FStore.ReadSection(Section,Keys);
      for var Ident in Keys do
        if SensitiveIPTVKey(Section,Ident) then ReadString(Section,Ident,'');
    end;
  finally Keys.Free;Sections.Free;end;
end;

function TAppSettings.ReadString(const Section,Ident,Default:string):string;
begin
  Result := FStore.ReadString(Section,Ident,Default);
  if IsProtectedIPTVSecret(Result) then
  begin
    // One lost key must not keep the whole window or library from opening.
    try Result := UnprotectIPTVSecret(Result); except Result := ''; end;
  end
  else if SensitiveIPTVKey(Section,Ident) and (Result<>'') and ValueExists(Section,Ident) then
  begin
    // Migrate only after DPAPI encryption and a verified round trip succeed.
    var ProtectedValue := ProtectIPTVSecret(Result);
    if UnprotectIPTVSecret(ProtectedValue)<>Result then
      raise EConvertError.Create('IPTV settings migration could not be verified');
    FStore.WriteString(Section,Ident,ProtectedValue.Replace(#13,'').Replace(#10,''));
  end;
end;

procedure TAppSettings.WriteString(const Section,Ident,Value:string);
begin
  // An empty value read from a locked secret does not wipe it when saved back.
  if SensitiveIPTVKey(Section,Ident) and (Value='') and SecretLocked(Section,Ident) then Exit;
  if SensitiveIPTVKey(Section,Ident) then
    FStore.WriteString(Section,Ident,ProtectIPTVSecret(Value).Replace(#13,'').Replace(#10,''))
  else FStore.WriteString(Section,Ident,Value);
end;

function TAppSettings.ReadInteger(const Section, Ident: string; Default: Integer): Integer;
begin Result := FStore.ReadInteger(Section, Ident, Default); end;
procedure TAppSettings.WriteInteger(const Section, Ident: string; Value: Integer);
begin FStore.WriteInteger(Section, Ident, Value); end;
function TAppSettings.ReadInt64(const Section, Ident: string; Default: Int64): Int64;
begin Result := FStore.ReadInt64(Section, Ident, Default); end;
procedure TAppSettings.WriteInt64(const Section, Ident: string; Value: Int64);
begin FStore.WriteInt64(Section, Ident, Value); end;
function TAppSettings.ReadBool(const Section, Ident: string; Default: Boolean): Boolean;
begin Result := FStore.ReadBool(Section, Ident, Default); end;
procedure TAppSettings.WriteBool(const Section, Ident: string; Value: Boolean);
begin FStore.WriteBool(Section, Ident, Value); end;
function TAppSettings.ReadFloat(const Section, Ident: string; Default: Double): Double;
begin Result := FStore.ReadFloat(Section, Ident, Default); end;
procedure TAppSettings.WriteFloat(const Section, Ident: string; Value: Double);
begin FStore.WriteFloat(Section, Ident, Value); end;
function TAppSettings.ReadDate(const Section, Ident: string; Default: TDateTime): TDateTime;
begin Result := FStore.ReadDate(Section, Ident, Default); end;
procedure TAppSettings.WriteDate(const Section, Ident: string; Value: TDateTime);
begin FStore.WriteDate(Section, Ident, Value); end;
function TAppSettings.ReadDateTime(const Section, Ident: string; Default: TDateTime): TDateTime;
begin Result := FStore.ReadDateTime(Section, Ident, Default); end;
procedure TAppSettings.WriteDateTime(const Section, Ident: string; Value: TDateTime);
begin FStore.WriteDateTime(Section, Ident, Value); end;
function TAppSettings.ReadTime(const Section, Ident: string; Default: TDateTime): TDateTime;
begin Result := FStore.ReadTime(Section, Ident, Default); end;
procedure TAppSettings.WriteTime(const Section, Ident: string; Value: TDateTime);
begin FStore.WriteTime(Section, Ident, Value); end;
procedure TAppSettings.ReadSection(const Section: string; Strings: TStrings);
begin FStore.ReadSection(Section, Strings); end;
procedure TAppSettings.ReadSections(Strings: TStrings);
begin FStore.ReadSections(Strings); end;
procedure TAppSettings.ReadSections(const Section: string; Strings: TStrings);
begin FStore.ReadSections(Section, Strings); end;
procedure TAppSettings.ReadSubSections(const Section: string; Strings: TStrings; Recurse: Boolean);
begin FStore.ReadSubSections(Section, Strings, Recurse); end;
procedure TAppSettings.ReadSectionValues(const Section: string; Strings: TStrings);
begin FStore.ReadSectionValues(Section, Strings); end;
function TAppSettings.SectionExists(const Section: string): Boolean;
begin Result := FStore.SectionExists(Section); end;
function TAppSettings.ValueExists(const Section, Ident: string): Boolean;
begin Result := FStore.ValueExists(Section, Ident); end;
procedure TAppSettings.EraseSection(const Section: string);
begin FStore.EraseSection(Section); end;
procedure TAppSettings.DeleteKey(const Section, Ident: string);
begin FStore.DeleteKey(Section, Ident); end;
procedure TAppSettings.UpdateFile;
begin FStore.UpdateFile; end;

function TAppSettings.SecretLocked(const Section, Ident: string): Boolean;
begin
  Result := False;
  var Value := FStore.ReadString(Section,Ident,'');
  if not IsProtectedIPTVSecret(Value) then Exit;
  try UnprotectIPTVSecret(Value); except Result := True; end;
end;

function TAppSettings.Snapshot: string;
var Memory: TMemIniFile; Lines, Sections, Keys: TStringList; Value: string;
begin
  Memory := TMemIniFile.Create('');
  Lines := TStringList.Create;
  Sections := TStringList.Create;
  Keys := TStringList.Create;
  try
    ReadSections(Sections);
    for var Section in Sections do
    begin
      ReadSection(Section,Keys);
      for var Key in Keys do
      begin
        Value := ReadString(Section,Key,'');
        // Snapshot is also used by export/backup callers. Keep each credential
        // sealed even when the caller does not add an outer protected envelope.
        if SensitiveIPTVKey(Section,Key) then
          // Some RTL Base64 encoders wrap long values. INI snapshots must keep
          // the entire protected blob on one physical line to restore it.
          Value := ProtectIPTVSecret(Value).Replace(#13,'').Replace(#10,'');
        if Value.Contains(#0) or Value.Contains(#13) or Value.Contains(#10) or
          (Trim(Value) <> Value) or Value.StartsWith('"') or Value.StartsWith('''') or
          Value.StartsWith('snapshot-utf8-v1:') then
          Value := 'snapshot-utf8-v1:' + TNetEncoding.Base64.EncodeBytesToString(
            TEncoding.UTF8.GetBytes(Value)).Replace(#13, '').Replace(#10, '');
        Memory.WriteString(Section,Key,Value);
      end;
    end;
    Memory.GetStrings(Lines);
    Result := Lines.Text;
  finally Keys.Free; Sections.Free; Lines.Free; Memory.Free; end;
end;

procedure TAppSettings.Restore(const Data: string; AllowEmpty: Boolean);
var Memory, Previous: TMemIniFile; Lines, Sections, Keys: TStringList; Value: string;
begin
  if ((Data='') and not AllowEmpty) or (Length(Data)>16*1024*1024) then
    raise EArgumentException.Create('Invalid settings snapshot size');
  Memory := TMemIniFile.Create('');
  Previous := TMemIniFile.Create('');
  Lines := TStringList.Create;
  Sections := TStringList.Create;
  Keys := TStringList.Create;
  try
    Lines.Text := Data;
    Memory.SetStrings(Lines);
    Memory.ReadSections(Sections);
    if ((Sections.Count=0) and ((Data<>'') or not AllowEmpty)) or (Sections.Count>4096) then
      raise EArgumentException.Create('Invalid settings snapshot sections');
    // Validate encryption and dimensions before changing the current registry.
    for var Section in Sections do
    begin
      if Length(Section)>1024 then raise EArgumentException.Create('Invalid settings section');
      Memory.ReadSection(Section,Keys);
      if Keys.Count>100000 then raise EArgumentException.Create('Settings section exceeds bounds');
      for var Key in Keys do
      begin
        Value := Memory.ReadString(Section, Key, '');
        if Value.StartsWith('snapshot-utf8-v1:') then
          Value := TEncoding.UTF8.GetString(TNetEncoding.Base64.DecodeStringToBytes(Copy(Value, 18, MaxInt)));
        if SensitiveIPTVKey(Section,Key) then
          Value := ProtectIPTVSecret(Value);
        Memory.WriteString(Section, Key, Value);
      end;
    end;
    CopyValues(Self,Previous);
    try
      ReadSections(Lines);
      for var Section in Lines do EraseSection(Section);
      CopyValues(Memory,Self);
    except
      ReadSections(Lines);
      for var Section in Lines do EraseSection(Section);
      CopyValues(Previous,Self);
      raise;
    end;
  finally Keys.Free; Sections.Free; Lines.Free; Previous.Free; Memory.Free; end;
end;

initialization
  SecretsChecked := TStringList.Create;
finalization
  FreeAndNil(SecretsChecked);
end.
