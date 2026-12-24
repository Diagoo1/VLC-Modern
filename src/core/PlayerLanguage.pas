unit PlayerLanguage;

interface

uses CurvedControls, System.SysUtils, System.Classes, Vcl.Controls, Winapi.GDIPOBJ;

const
  PlayerLanguageCodes: array[0..14] of string = ('system', 'en', 'ar', 'fr', 'de', 'es', 'ru',
    'it', 'nl', 'zh_cn', 'ja', 'ko', 'pt', 'tr', 'uk');
  PlayerLanguageNames: array[0..14] of string = ('Follow system', 'English',
    #$0627#$0644#$0639#$0631#$0628#$064A#$0629, 'Fran'#$00E7'ais', 'Deutsch',
    'Espa'#$00F1'ol', #$0420#$0443#$0441#$0441#$043A#$0438#$0439,
    'Italiano', 'Nederlands', #$7B80#$4F53#$4E2D#$6587, #$65E5#$672C#$8A9E,
    #$D55C#$AD6D#$C5B4, 'Portugu'#$00EA's', 'T'#$00FC'rk'#$00E7'e',
    #$0423#$043A#$0440#$0430#$0457#$043D#$0441#$044C#$043A#$0430);

procedure InitializePlayerLanguage;
function PlayerLanguageChoice: string;
function PlayerIsArabic: Boolean;
function ReadingOrder(const Text: string): Cardinal; // DT_RTLREADING only where there is Arabic to read
function PlayerIsEnglish: Boolean;
function PlayerUIFont: string;
function PlayerFontFamily: TGPFontFamily;
function Translate(const Source: string): string;
function SourceOf(const Text: string): string; // the English a translated text came from
function LocalizeMessageText(const Source: string): string;
function LocalizeWindowsError(Code: Cardinal): string;
function LocalizeExceptionText(E: Exception): string;
procedure LocalizeControls(Control: TControl);
// File-dialog filter: translates each description, keeps the patterns.
function LocalizeFilter(const Filter: string): string;
// Filters and titles of the open/save dialogs a form owns (DFM dialogs).
procedure LocalizeDialogs(Owner: TComponent);
procedure PlaceLocalized(Control: TControl; Left, Top, Width, Height: Integer);

implementation

uses
  Winapi.Windows, System.IOUtils, System.JSON, System.TypInfo,
  System.Generics.Collections, Vcl.Forms, Vcl.StdCtrls, Vcl.Graphics, Vcl.Dialogs, SettingsStore;

var
  Catalog: TJSONObject;
  CatalogMap, SourceMap: TDictionary<string, string>;
  Arabic, ArabicFontLoaded, LocalizeInterface: Boolean;
  ArabicRegular, ArabicBold: THandle;
  ArabicFontCollection: TGPPrivateFontCollection;

function PlayerLanguageChoice: string;
var
  Store: TAppSettings;
begin
  Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try
    Result := Store.ReadString('Interface', 'Language', 'system');
  finally
    Store.Free;
  end;
  for var Code in PlayerLanguageCodes do
    if Result = Code then Exit;
  Result := 'system';
end;

function LoadFont(const ResourceName: string): THandle;
var
  Resource: HRSRC;
  Count, Size: DWORD;
  Data: Pointer;
begin
  Result := 0;
  Resource := FindResource(HInstance, PChar(ResourceName), RT_RCDATA);
  if Resource = 0 then Exit;
  Size := SizeOfResource(HInstance, Resource);
  Data := LockResource(LoadResource(HInstance, Resource));
  if (Data <> nil) and (Size > 0) then
  begin
    Result := AddFontMemResourceEx(Data, Size, nil, @Count);
    ArabicFontCollection.AddMemoryFont(Data, Size);
  end;
end;

procedure InitializePlayerLanguage;
var
  Choice, ResourceName: string;
  Resource: TResourceStream;
  Data: TBytes;
  Parsed: TJSONValue;
begin
  Choice := PlayerLanguageChoice;
  if Choice = 'system' then
    case GetUserDefaultUILanguage and $03FF of
      LANG_ARABIC: Choice := 'ar';
      LANG_FRENCH: Choice := 'fr';
      LANG_GERMAN: Choice := 'de';
      LANG_SPANISH: Choice := 'es';
      LANG_RUSSIAN: Choice := 'ru';
      LANG_ITALIAN: Choice := 'it';
      LANG_DUTCH: Choice := 'nl';
      LANG_CHINESE:
        if (GetUserDefaultUILanguage = $0804) or (GetUserDefaultUILanguage = $1004) then
          Choice := 'zh_cn'
        else
          Choice := 'en';
      LANG_JAPANESE: Choice := 'ja';
      LANG_KOREAN: Choice := 'ko';
      LANG_PORTUGUESE: Choice := 'pt';
      LANG_TURKISH: Choice := 'tr';
      LANG_UKRAINIAN: Choice := 'uk';
    else
      Choice := 'en';
    end;
  ResourceName := 'PLAYER_LANG_' + UpperCase(Choice);
  Arabic := Choice = 'ar';
  LocalizeInterface := Choice <> 'en';
  if Arabic then
  begin
    ArabicFontCollection := TGPPrivateFontCollection.Create;
    ArabicRegular := LoadFont('PLAYER_FONT_REGULAR');
    ArabicBold := LoadFont('PLAYER_FONT_BOLD');
    ArabicFontLoaded := ArabicRegular <> 0;
  end;
  Resource := TResourceStream.Create(HInstance, ResourceName, RT_RCDATA);
  try
    SetLength(Data, Resource.Size);
    Resource.ReadBuffer(Data[0], Length(Data));
    Parsed := TJSONObject.ParseJSONValue(TEncoding.UTF8.GetString(Data));
    if Parsed is TJSONObject then
    begin
      Catalog := TJSONObject(Parsed);
      CatalogMap := TDictionary<string, string>.Create(Catalog.Count);
      for var Pair in Catalog do
        if Pair.JsonValue is TJSONString then
          CatalogMap.AddOrSetValue(Pair.JsonString.Value, TJSONString(Pair.JsonValue).Value);
    end
    else Parsed.Free;
  finally
    Resource.Free;
  end;
end;

function ReadingOrder(const Text: string): Cardinal;
begin
  // "D:\" and "1500 ms" would be turned round otherwise.
  Result := 0;
  for var Letter in Text do
    if (Ord(Letter) >= $0590) and (Ord(Letter) <= $08FF) then Exit($00020000);
end;

function PlayerIsArabic: Boolean;
begin
  Result := Arabic;
end;

function PlayerIsEnglish: Boolean;
begin
  Result := not LocalizeInterface;
end;

function PlayerUIFont: string;
begin
  if Arabic and ArabicFontLoaded then Result := 'Sidra Pro'
  else Result := 'Segoe UI';
end;

function PlayerFontFamily: TGPFontFamily;
begin
  if ArabicFontLoaded then
  begin
    Result := TGPFontFamily.Create('Sidra Pro', ArabicFontCollection);
    if Ord(Result.GetLastStatus) = 0 then Exit;
    Result.Free;
  end;
  Result := TGPFontFamily.Create('Segoe UI');
end;

function Translate(const Source: string): string;
var
  Mapped: string;
begin
  Result := Source;
  if CatalogMap = nil then Exit;
  if CatalogMap.TryGetValue(Source.Trim, Mapped) then Result := Mapped;
end;

function SourceOf(const Text: string): string;
begin
  Result := Text;
  if not LocalizeInterface or (CatalogMap = nil) then Exit;
  if SourceMap = nil then
  begin
    SourceMap := TDictionary<string, string>.Create(CatalogMap.Count);
    for var Pair in CatalogMap do SourceMap.AddOrSetValue(Pair.Value, Pair.Key);
  end;
  var Found: string;
  if SourceMap.TryGetValue(Text, Found) then Result := Found;
end;

function LocalizeMessageText(const Source: string): string;
  function LocalizeLine(const Line: string): string;
  begin
    Result := Translate(Line);
    if Result <> Line then Exit;
    for var I := Length(Line) - 1 downto 1 do
      if (I < Length(Line)) and (Line[I] = ':') and (Line[I + 1] = ' ') then
      begin
        var Prefix := Copy(Line, 1, I);
        var Localized := Translate(Prefix);
        if Localized <> Prefix then Exit(Localized + Copy(Line, I + 1, MaxInt));
      end;
  end;
var
  Start, I: Integer;
begin
  Result := Translate(Source);
  if not LocalizeInterface or (Result <> Source) then Exit;
  Result := '';
  Start := 1;
  for I := 1 to Length(Source) do
    if CharInSet(Source[I], [#10, #13]) then
    begin
      Result := Result + LocalizeLine(Copy(Source, Start, I - Start)) + Source[I];
      Start := I + 1;
    end;
  Result := Result + LocalizeLine(Copy(Source, Start, MaxInt));
end;

function LocalizeWindowsError(Code: Cardinal): string;
begin
  if not LocalizeInterface then Exit(SysErrorMessage(Code));
  case Code of
    ERROR_FILE_NOT_FOUND: Result := Translate('Windows could not find the file.');
    ERROR_PATH_NOT_FOUND: Result := Translate('Windows could not find the folder.');
    ERROR_ACCESS_DENIED: Result := Translate('Windows denied access. Check the file or folder permissions.');
    ERROR_SHARING_VIOLATION, ERROR_LOCK_VIOLATION:
      Result := Translate('The file is in use. Close the other program and try again.');
    ERROR_HANDLE_DISK_FULL, ERROR_DISK_FULL:
      Result := Translate('The drive is full. Free some space and try again.');
    ERROR_INVALID_NAME, ERROR_FILENAME_EXCED_RANGE:
      Result := Translate('The file or folder name is invalid.');
    ERROR_FILE_EXISTS, ERROR_ALREADY_EXISTS:
      Result := Translate('A file with that name already exists. Choose a new name.');
  else
    Result := Format(Translate('Windows error %d.'), [Code]);
  end;
end;

function LocalizeExceptionText(E: Exception): string;
begin
  if not Arabic then Exit(E.Message);
  if E is EOSError then Exit(LocalizeWindowsError(EOSError(E).ErrorCode));
  if E is EDirectoryNotFoundException then Exit(LocalizeWindowsError(ERROR_PATH_NOT_FOUND));
  if E is EFileNotFoundException then Exit(LocalizeWindowsError(ERROR_FILE_NOT_FOUND));
  if E is EFCreateError then
    Exit(Translate('Could not create the file. Check the path, available space and permissions.'));
  if E is EFOpenError then
    Exit(Translate('Could not open the file. Check the path and permissions.'));
  Result := LocalizeMessageText(E.Message);
end;

type
  TLocalizedControlAccess = class(TControl);

function LocalizeFilter(const Filter: string): string;
begin
  Result := Filter;
  if not LocalizeInterface or (Filter = '') then Exit;
  var Parts := Filter.Split(['|']);
  for var I := 0 to High(Parts) do
    if not Odd(I) then
    begin
      var Text := Parts[I];
      var Localized := Translate(Text);
      var Open := Text.LastIndexOf(' (');
      if (Localized = Text) and (Open > 0) and Text.EndsWith(')') then
      begin
        var Base := Translate(Text.Substring(0, Open));
        if Base <> Text.Substring(0, Open) then Localized := Base + Text.Substring(Open);
      end;
      Parts[I] := Localized;
    end;
  Result := string.Join('|', Parts);
end;

procedure LocalizeDialogs(Owner: TComponent);
begin
  if (Owner = nil) or not LocalizeInterface then Exit;
  for var I := 0 to Owner.ComponentCount - 1 do
    if Owner.Components[I] is TOpenDialog then
    begin
      var D := TOpenDialog(Owner.Components[I]);
      D.Filter := LocalizeFilter(D.Filter);
      if D.Title <> '' then D.Title := Translate(D.Title);
    end;
end;

procedure LocalizeControls(Control: TControl);
var
  CaptionInfo: PPropInfo;
  Source, Localized: string;
begin
  if not LocalizeInterface then Exit;
  if Arabic then
  begin
    if (Control is TComboBox) and SameText(Control.Name, 'cboNetworkURL') then
      Control.BiDiMode := bdLeftToRight
    else if Control is TCustomForm then
      Control.BiDiMode := bdRightToLeftReadingOnly;
  end;
  if not (Control is TCustomEdit) then
  begin
    CaptionInfo := GetPropInfo(Control, 'Caption');
    if CaptionInfo <> nil then
    begin
      Source := GetStrProp(Control, CaptionInfo);
      Localized := Translate(Source);
      if Source <> Localized then SetStrProp(Control, CaptionInfo, Localized);
    end;
  end;
  if Arabic and ((Control is TPlayerCheckBox) or (Control is TPlayerGraphicCheckBox)) and
     not TLocalizedControlAccess(Control).AutoSize then
  begin
    var MinimumHeight := MulDiv(21, Control.CurrentPPI, 96);
    if Control.Height < MinimumHeight then Control.Height := MinimumHeight;
  end;
  if Control.Hint <> '' then Control.Hint := Translate(Control.Hint);
  if ((Control is TCustomForm) or not TLocalizedControlAccess(Control).ParentFont) and
     (TLocalizedControlAccess(Control).Font.Name = 'Segoe UI') then
    TLocalizedControlAccess(Control).Font.Name := PlayerUIFont;
  if (Control is TLabel) and not TLocalizedControlAccess(Control).AutoSize and
     not TLabel(Control).WordWrap and (TLabel(Control).Caption <> '') then
  begin
    var LabelControl := TLabel(Control);
    LabelControl.Canvas.Font.Assign(LabelControl.Font);
    var TextHeight := LabelControl.Canvas.TextHeight(LabelControl.Caption) +
      MulDiv(2, Control.CurrentPPI, 96);
    if Control.Height < TextHeight then Control.Height := TextHeight;
  end;
  if Control is TWinControl then
    for var I := 0 to TWinControl(Control).ControlCount - 1 do
      LocalizeControls(TWinControl(Control).Controls[I]);
end;

procedure PlaceLocalized(Control: TControl; Left, Top, Width, Height: Integer);
begin
  if Arabic and Assigned(Control.Parent) then
    Left := Control.Parent.ClientWidth - Left - Width;
  Control.SetBounds(Left, Top, Width, Height);
end;

initialization

finalization
  SourceMap.Free;
  CatalogMap.Free;
  Catalog.Free;
  ArabicFontCollection.Free;
  if ArabicBold <> 0 then RemoveFontMemResourceEx(ArabicBold);
  if ArabicRegular <> 0 then RemoveFontMemResourceEx(ArabicRegular);

end.
