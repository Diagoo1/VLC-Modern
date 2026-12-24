unit FileAssociations;

// What Windows knows about the player: the files it can open, the entries of the
// right-click menu and the default player. Everything is written for this user
// only and taken away again when it is switched off.

interface

type
  TMediaKind = (mkVideo, mkAudio, mkPlaylists);
  TMediaKinds = set of TMediaKind;
  TMenuEntry = (mePlay, meAdd, meFolder);
  TMenuEntries = set of TMenuEntry;

  TAssociationChoice = record
    Kinds: TMediaKinds;
    Entries: TMenuEntries;
    class function Load: TAssociationChoice; static;
    procedure Save;
  end;

function MediaExtensions(Kind: TMediaKind): TArray<string>;
// Brings Windows in line with the saved choice; nothing is written when it is
// already so. A portable copy leaves no trace until something is chosen.
procedure SyncAssociations;
// The same after the start, beside the window.
procedure SyncAssociationsLater;
// How many of these types this player opens now, by double click.
function DefaultTypes(Kind: TMediaKind): Integer;
// The page of Windows where the default player is chosen.
function ChooseDefaultPlayer: Boolean;

implementation

uses Winapi.Windows, Winapi.ShlObj, Winapi.ShLwApi, Winapi.ShellAPI, Winapi.ActiveX, System.Classes, System.SysUtils,
  System.Win.Registry, SettingsStore, PlayerPaths, PlayerLanguage;

const
  ProgId = 'VLCModern.MediaFile';
  Classes_ = 'Software\Classes\';
  Capabilities = 'Software\Orvana\VLCModern\Capabilities';
  PlayVerb = 'VLCModern.Play';
  AddVerb = 'VLCModern.Add';
  Layout = '2'; // of the entries below: a new number writes them again

function MediaExtensions(Kind: TMediaKind): TArray<string>;
begin
  case Kind of
    mkVideo: Result := ['.mp4', '.mkv', '.avi', '.mov', '.wmv', '.flv', '.webm', '.ts', '.m2ts', '.vob', '.3gp', '.mpg', '.mpeg', '.ogv'];
    mkAudio: Result := ['.mp3', '.flac', '.wav', '.aac', '.m4a', '.ogg', '.wma', '.opus'];
  else Result := ['.m3u', '.m3u8', '.pls'];
  end;
end;

function Store: TAppSettings;
begin Result := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini'); end;

class function TAssociationChoice.Load: TAssociationChoice;
begin
  Result.Kinds := [];
  Result.Entries := [];
  var Ini := Store;
  try
    if Ini.ReadBool('Associations', 'Video', True) then Include(Result.Kinds, mkVideo);
    if Ini.ReadBool('Associations', 'Audio', True) then Include(Result.Kinds, mkAudio);
    if Ini.ReadBool('Associations', 'Playlists', True) then Include(Result.Kinds, mkPlaylists);
    var Usual := not PlayerPortableMode;
    if Ini.ReadBool('Associations', 'MenuPlay', Usual) then Include(Result.Entries, mePlay);
    if Ini.ReadBool('Associations', 'MenuAdd', Usual) then Include(Result.Entries, meAdd);
    if Ini.ReadBool('Associations', 'MenuFolder', Usual) then Include(Result.Entries, meFolder);
  finally Ini.Free; end;
end;

procedure TAssociationChoice.Save;
begin
  var Ini := Store;
  try
    Ini.WriteBool('Associations', 'Video', mkVideo in Kinds);
    Ini.WriteBool('Associations', 'Audio', mkAudio in Kinds);
    Ini.WriteBool('Associations', 'Playlists', mkPlaylists in Kinds);
    Ini.WriteBool('Associations', 'MenuPlay', mePlay in Entries);
    Ini.WriteBool('Associations', 'MenuAdd', meAdd in Entries);
    Ini.WriteBool('Associations', 'MenuFolder', meFolder in Entries);
  finally Ini.Free; end;
end;

// Tests write beside their own settings, never where Windows looks.
function Prefix: string;
begin
  Result := '';
  if GetEnvironmentVariable('VLC_SETTINGS_TEST_ID') <> '' then Result := SettingsRegistryRoot + '\AssociationFixture\';
end;

// Setup has already told Windows which files this very copy opens.
function KnownByMachine: Boolean;
begin
  Result := False;
  if Prefix <> '' then Exit;
  var Reg := TRegistry.Create(KEY_READ);
  try
    Reg.RootKey := HKEY_LOCAL_MACHINE;
    Result := Reg.OpenKeyReadOnly(Classes_ + ProgId + '\shell\open\command') and
      Reg.ReadString('').StartsWith('"' + ParamStr(0) + '"', True);
  finally Reg.Free; end;
end;

procedure Write(const Choice: TAssociationChoice; const PlayWords, AddWords: string; Announce: Boolean);
var Reg: TRegistry; Root, App: string;

  procedure Put(const Key, Name, Value: string);
  begin
    if not Reg.OpenKey(Root + Key, True) then raise EInOutError.Create('Could not register media file types.');
    try Reg.WriteString(Name, Value); finally Reg.CloseKey; end;
  end;

  procedure Drop(const Key: string);
  begin
    if Reg.KeyExists(Root + Key) then Reg.DeleteKey(Root + Key);
  end;

  procedure DropValue(const Key, Name: string);
  begin
    if not Reg.KeyExists(Root + Key) or not Reg.OpenKey(Root + Key, False) then Exit;
    try if Reg.ValueExists(Name) then Reg.DeleteValue(Name); finally Reg.CloseKey; end;
  end;

  // Folders of the registry that only this player had filled.
  procedure Tidy(const Key: string);
  var Info: TRegKeyInfo;
  begin
    if not Reg.KeyExists(Root + Key) or not Reg.OpenKey(Root + Key, False) then Exit;
    var Empty := Reg.GetKeyInfo(Info) and (Info.NumSubKeys = 0) and (Info.NumValues = 0);
    Reg.CloseKey;
    if Empty then Reg.DeleteKey(Root + Key);
  end;

  procedure Verb(const Place, Name, Words, Command: string; Wanted: Boolean);
  begin
    var Key := Classes_ + Place + '\shell\' + Name;
    if Wanted then
    begin
      Put(Key, '', Words);
      Put(Key, 'Icon', '"' + App + '",0');
      Put(Key, 'MultiSelectModel', 'Player');
      Put(Key + '\command', '', Command);
      Exit;
    end;
    Drop(Key);
    Tidy(Classes_ + Place + '\shell');
    Tidy(Classes_ + Place);
  end;

begin
  Root := Prefix;
  App := ParamStr(0);
  var Known := KnownByMachine;
  Reg := TRegistry.Create(KEY_READ or KEY_WRITE);
  try
    Reg.RootKey := HKEY_CURRENT_USER;
    // Older versions had the second entry here; it stands for all files now.
    Drop(Classes_ + ProgId + '\shell\enqueue');
    if not Known then
    begin
      Put(Classes_ + ProgId, '', 'VLC Modern media');
      Put(Classes_ + ProgId + '\DefaultIcon', '', '"' + App + '",0');
      DropValue(Classes_ + ProgId + '\shell\open', '');
      Put(Classes_ + ProgId + '\shell\open\command', '', '"' + App + '" "%1"');
      Put(Capabilities, 'ApplicationName', 'VLC Modern');
      Put(Capabilities, 'ApplicationDescription', 'Video and audio player');
      Put('Software\RegisteredApplications', 'VLC Modern', Capabilities);
    end;
    for var Kind := Low(TMediaKind) to High(TMediaKind) do
      for var Ext in MediaExtensions(Kind) do
      begin
        var Wanted := Kind in Choice.Kinds;
        if Wanted and not Known then
        begin
          // Offered under Open with; the present default of a type stays.
          Put(Classes_ + Ext + '\OpenWithProgids', ProgId, '');
          Put(Capabilities + '\FileAssociations', Ext, ProgId);
        end
        else if not Wanted then
        begin
          DropValue(Classes_ + Ext + '\OpenWithProgids', ProgId);
          Tidy(Classes_ + Ext + '\OpenWithProgids');
          Tidy(Classes_ + Ext);
          DropValue(Capabilities + '\FileAssociations', Ext);
        end;
        Verb('SystemFileAssociations\' + Ext, PlayVerb, PlayWords, '"' + App + '" "%1"', Wanted and (mePlay in Choice.Entries));
        Verb('SystemFileAssociations\' + Ext, AddVerb, AddWords, '"' + App + '" /add "%1"', Wanted and (meAdd in Choice.Entries));
      end;
    Verb('Directory', PlayVerb, PlayWords, '"' + App + '" "%1"', Choice.Entries >= [meFolder, mePlay]);
    Verb('Directory', AddVerb, AddWords, '"' + App + '" /add "%1"', Choice.Entries >= [meFolder, meAdd]);
    Tidy(Classes_ + 'SystemFileAssociations');
  finally Reg.Free; end;
  if Announce and (Root = '') then SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST, nil, nil);
end;

// What was written last, in one line: the copy, the words and the choice.
function Stamp(const Choice: TAssociationChoice; const Words: string): string;
begin
  Result := Layout + '|' + ParamStr(0) + '|' + Words + '|' + IntToStr(Byte(Choice.Kinds)) + '|' + IntToStr(Byte(Choice.Entries));
end;

function Outdated(const Choice: TAssociationChoice; const Mark: string): Boolean;
begin
  var Ini := Store;
  try
    var Last := Ini.ReadString('Associations', 'Written', '');
    Result := Last <> Mark;
    if (Last = '') and PlayerPortableMode and (Choice.Entries = []) then Result := False;
  finally Ini.Free; end;
end;

procedure Remember(const Mark: string);
begin
  var Ini := Store;
  try Ini.WriteString('Associations', 'Written', Mark); finally Ini.Free; end;
end;

procedure SyncAssociations;
begin
  var Choice := TAssociationChoice.Load;
  var PlayWords := Translate('Play with VLC Modern');
  var AddWords := Translate('Add to VLC Modern playlist');
  var Mark := Stamp(Choice, PlayWords);
  if not Outdated(Choice, Mark) then Exit;
  Write(Choice, PlayWords, AddWords, True);
  Remember(Mark);
end;

procedure SyncAssociationsLater;
begin
  var Choice := TAssociationChoice.Load;
  var PlayWords := Translate('Play with VLC Modern');
  var AddWords := Translate('Add to VLC Modern playlist');
  var Mark := Stamp(Choice, PlayWords);
  // A portable copy may be one of many: it changes nothing by merely starting.
  if PlayerPortableMode or not Outdated(Choice, Mark) then Exit;
  TThread.CreateAnonymousThread(procedure
    begin
      try
        Write(Choice, PlayWords, AddWords, True);
        Remember(Mark);
      except end; // tried again at the next start
    end).Start;
end;

function DefaultTypes(Kind: TMediaKind): Integer;
var Name: array[0..1023] of Char; Size: DWORD;
begin
  Result := 0;
  for var Ext in MediaExtensions(Kind) do
  begin
    Size := Length(Name);
    if Succeeded(AssocQueryString(0, ASSOCSTR_EXECUTABLE, PChar(Ext), 'open', @Name[0], @Size)) and
      SameText(Name, ParamStr(0)) then Inc(Result);
  end;
end;

function ChooseDefaultPlayer: Boolean;
var Pages: IApplicationAssociationRegistrationUI;
begin
  // A portable copy is known to Windows from here on, or it is not in the list.
  if not KnownByMachine and (Prefix = '') then
  begin
    var Choice := TAssociationChoice.Load;
    var PlayWords := Translate('Play with VLC Modern');
    Write(Choice, PlayWords, Translate('Add to VLC Modern playlist'), True);
    Remember(Stamp(Choice, PlayWords));
  end;
  if TOSVersion.Check(10) then
  begin
    var Scope := 'registeredAppUser';
    if KnownByMachine then Scope := 'registeredAppMachine';
    Exit(ShellExecute(0, 'open', PChar('ms-settings:defaultapps?' + Scope + '=VLC%20Modern'), nil, nil, SW_SHOWNORMAL) > 32);
  end;
  Result := Succeeded(CoCreateInstance(CLSID_ApplicationAssociationRegistrationUI, nil, CLSCTX_INPROC_SERVER,
    IID_IApplicationAssociationRegistrationUI, Pages)) and Succeeded(Pages.LaunchAdvancedAssociationUI('VLC Modern'));
end;

end.
