unit OpenMediaForm;

// Open media: a file, a network link, a disc, a camera or the screen. The
// sources are a rail; beside it the cards of the chosen one, filling the page.

interface

uses PlayerChrome, CurvedControls, ComboMenus, SettingsStore, PremiumParts,
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Classes, System.StrUtils, System.Math,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.StdCtrls;

type
  TOpenSource = (osFile, osNetwork, osDisc, osCamera, osScreen);

  TFrmOpenMedia = class(TPlayerWindow)
    procedure FormCreate(Sender: TObject);
  private
    FSelectedMRL: string;
    FOptions: TStringList;
    FRail: TChoiceRail;
    FHeading: THeading;
    FCards: array[TOpenSource] of TArray<TPageCard>;
    FDiscs: array[0..2] of TGlyphTile;
    FRecent: array[0..1, 0..3] of TGlyphTile; // files, links
    FRecentPaths: array[0..1] of TArray<string>;
    FAreas: TArray<TRect>; // of the screen, from its own corner
    FDisc: Integer;
    FSubtitles: string;
    edtFile: TEdit;
    chkMenu: TPlayerCheckBox;
    cboNetworkURL, cboBuffer, cboDrives, cboCamera, cboMicrophone, cboSize, cboRate, cboArea, cboFps: TPlayerDropList;
    btnBrowse, btnSubtitles, btnPaste, btnPlay, btnCancel: TPlayerTextButton;
    procedure LayoutMedia;
    procedure SourceChanged(Sender: TObject);
    procedure ChooseDisc(Sender: TObject);
    procedure ChooseRecent(Sender: TObject);
    procedure ChooseArea(Sender: TObject);
    procedure BrowseFile(Sender: TObject);
    procedure BrowseSubtitles(Sender: TObject);
    procedure PasteLink(Sender: TObject);
    procedure PlayClick(Sender: TObject);
    procedure CancelClick(Sender: TObject);
    procedure EscapeCloses(Sender: TObject; var Key: Word; Shift: TShiftState);
    function GetIniPath: string;
    procedure PopulateDrives;
    procedure PopulateAreas;
    procedure LoadUrlHistory;
    procedure LoadRecent;
    procedure SaveUrlHistory(const AUrl: string);
    procedure WMDropFiles(var Msg: TWMDropFiles); message WM_DROPFILES;
  protected
    procedure DoShow; override;
  public
    procedure AfterConstruction; override;
    destructor Destroy; override;
    procedure Start(Source: TOpenSource);
    property SelectedMRL: string read FSelectedMRL;
    property Options: TStringList read FOptions;
  end;

var
  FrmOpenMedia: TFrmOpenMedia;

implementation

uses Winapi.ShellAPI, Winapi.GDIPAPI, Winapi.GDIPOBJ, Vcl.Clipbrd, Vcl.Dialogs, PlayerDialogs, PlayerLanguage, IconSets, CaptureDevices;

{$R *.dfm}

const
  Schemes: array[0..9] of string = ('http', 'https', 'rtsp', 'rtmp', 'mms', 'udp', 'rtp', 'srt', 'ftp', 'file');

function IsStreamAddress(const Text: string): Boolean;
begin
  var Mark := Pos('://', Text);
  Result := (Mark > 0) and (Length(Text) > Mark + 2) and MatchText(Copy(Text, 1, Mark - 1), Schemes);
end;

procedure TFrmOpenMedia.FormCreate(Sender: TObject);

  function Card(Source: TOpenSource; Glyph: TUiGlyph; const Title, Note: string): TPageCard;
  begin
    Result := TPageCard.Create(Self);
    Result.Parent := Self;
    Result.Tell(Glyph, Translate(Title), Translate(Note));
    FCards[Source] := FCards[Source] + [Result];
  end;

  function List(const Values: array of string; Custom: Boolean): TPlayerDropList;
  begin
    Result := TPlayerDropList.Create(Self);
    Result.Parent := Self;
    for var Value in Values do Result.Items.Add(Value);
    Result.AllowCustomInput := Custom;
    if Length(Values) > 0 then Result.ItemIndex := 0;
  end;

  function Button(const Text: string; Click: TNotifyEvent): TPlayerTextButton;
  begin
    Result := TPlayerTextButton.Create(Self);
    Result.Parent := Self;
    Result.Caption := Text;
    Result.OnClick := Click;
  end;

const
  DiscNames: array[0..2] of string = ('DVD', 'Audio CD', 'Blu-ray');
begin
  FOptions := TStringList.Create;
  FRail := TChoiceRail.Create(Self);
  FRail.Parent := Self;
  FRail.Add(ugFolder, Translate('File'), Translate('Video or music'));
  FRail.Add(ugGlobe, Translate('Network'), Translate('Links and streams'));
  FRail.Add(ugDisc, Translate('Disc'), 'DVD, CD, Blu-ray');
  FRail.Add(ugVideo, Translate('Camera'), Translate('Camera and microphone'));
  FRail.Add(ugScreen, Translate('Screen'), Translate('What is on your screen'));
  FRail.OnChange := SourceChanged;
  FHeading := THeading.Create(Self);
  FHeading.Parent := Self;

  // The cards first: they stand behind what is on them.
  Card(osFile, ugFilm, 'Media file', 'Choose it, or drop it on this window.');
  Card(osFile, ugCaptions, 'Subtitles', 'Optional: a subtitle file of your own.');
  Card(osFile, ugHistory, 'Recent files', 'Press one to choose it.');
  Card(osNetwork, ugLink, 'Link', 'A video, a live stream or a playlist.');
  Card(osNetwork, ugClock, 'Buffering', 'More steadies a slow connection.');
  Card(osNetwork, ugHistory, 'Recent links', 'Press one to choose it.');
  Card(osDisc, ugDisc, 'Disc type', 'What is in the drive.');
  Card(osDisc, ugDatabase, 'Drive', 'Where the disc is.');
  Card(osDisc, ugMenu, 'Disc menu', 'Off: straight to the film.');
  Card(osCamera, ugVideo, 'Camera', 'Where the picture comes from.');
  Card(osCamera, ugMic, 'Microphone', 'Where the sound comes from.');
  Card(osCamera, ugCrop, 'Picture size', 'Larger is sharper, and heavier.');
  Card(osCamera, ugFilm, 'Frames per second', 'More makes motion smoother.');
  Card(osScreen, ugScreen, 'Preview', 'The part that will play.');
  Card(osScreen, ugCrop, 'Area', 'All of it, or a part.');
  Card(osScreen, ugFilm, 'Frames per second', 'More makes motion smoother.');

  edtFile := TEdit.Create(Self);
  edtFile.Parent := Self;
  edtFile.BiDiMode := bdLeftToRight;
  btnBrowse := Button('Browse...', BrowseFile);
  btnBrowse.UseGlyph(ugFolder);
  btnSubtitles := Button('Browse...', BrowseSubtitles);

  cboNetworkURL := TPlayerDropList.Create(Self);
  cboNetworkURL.Parent := Self;
  cboNetworkURL.Editable := True;
  btnPaste := Button('Paste', PasteLink);
  btnPaste.UseGlyph(ugPaste);
  cboBuffer := List(['300 ms', '1000 ms', '1500 ms', '3000 ms', '5000 ms'], True);
  cboBuffer.ItemIndex := 2;

  for var I := 0 to High(FDiscs) do
  begin
    FDiscs[I] := TGlyphTile.Create(Self);
    FDiscs[I].Parent := Self;
    FDiscs[I].Glyph := ugDisc;
    if I = 1 then FDiscs[I].Glyph := ugMusic;
    if I = 2 then FDiscs[I].Glyph := ugMovies;
    FDiscs[I].Caption := DiscNames[I];
    FDiscs[I].Tag := I;
    FDiscs[I].Chosen := I = 0;
    FDiscs[I].OnClick := ChooseDisc;
  end;
  cboDrives := List([], False);
  chkMenu := TPlayerCheckBox.Create(Self);
  chkMenu.Parent := Self;
  chkMenu.Caption := '';
  chkMenu.Checked := True;
  FCards[osDisc][2].Switch := chkMenu;

  cboCamera := List([], False);
  cboMicrophone := List([], False);
  cboSize := List([Translate('Automatic'), '640 x 480', '1280 x 720', '1920 x 1080'], False);
  cboRate := List([Translate('Automatic'), '15', '24', '30', '60'], False);

  cboArea := List([], False);
  cboArea.OnChange := ChooseArea;
  cboFps := List(['15', '24', '30', '60'], True);
  cboFps.ItemIndex := 2;

  for var Kind := 0 to 1 do
    for var I := 0 to 3 do
    begin
      var Tile := TGlyphTile.Create(Self);
      Tile.Parent := Self;
      Tile.Beside := True;
      Tile.Glyph := ugPlay;
      if Kind = 1 then Tile.Glyph := ugGlobe;
      Tile.Tag := Kind * 4 + I;
      Tile.OnClick := ChooseRecent;
      FRecent[Kind, I] := Tile;
    end;

  btnCancel := Button('Cancel', CancelClick);
  btnCancel.Cancel := True;
  btnPlay := Button('Play', PlayClick);
  btnPlay.Default := True;
  btnPlay.UseGlyph(ugPlay);
  KeyPreview := True;
  OnKeyDown := EscapeCloses;
  PopulateDrives;
  LoadUrlHistory;
  LoadRecent;
end;

procedure TFrmOpenMedia.AfterConstruction;
begin
  inherited;
  ClientWidth := MulDiv(780, CurrentPPI, 96);
  ClientHeight := MulDiv(464, CurrentPPI, 96);
  ApplyPlayerAppearance(Self);
  for var Tile in FDiscs do PutOnCard(Tile);
  for var Kind := 0 to 1 do for var I := 0 to 3 do PutOnCard(FRecent[Kind, I]);
  for var C in [edtFile, btnBrowse, btnSubtitles, cboNetworkURL, btnPaste, cboBuffer, cboDrives, chkMenu, cboCamera,
    cboMicrophone, cboSize, cboRate, cboArea, cboFps] do PutOnCard(TControl(C));
  SourceChanged(nil);
end;

procedure TFrmOpenMedia.DoShow;
begin
  DragAcceptFiles(Handle, True);
  LayoutMedia;
  inherited;
end;

destructor TFrmOpenMedia.Destroy;
begin
  FOptions.Free;
  inherited;
end;

function TFrmOpenMedia.GetIniPath: string;
begin
  Result := ExtractFilePath(ParamStr(0)) + 'VLCModern.ini';
end;

procedure TFrmOpenMedia.Start(Source: TOpenSource);
begin
  FRail.ItemIndex := Ord(Source);
  SourceChanged(nil);
end;

procedure TFrmOpenMedia.SourceChanged(Sender: TObject);

  procedure Show(Source: TOpenSource; const Controls: array of TControl);
  begin
    for var C in Controls do
    begin
      var Shown := C;
      if (C is TEdit) and (C.Parent is TModernCardPanel) then Shown := C.Parent;
      Shown.Visible := Ord(Source) = FRail.ItemIndex;
    end;
  end;

begin
  case TOpenSource(FRail.ItemIndex) of
    osFile: FHeading.Tell(Translate('File'), Translate('Play a file from your computer.'));
    osNetwork: FHeading.Tell(Translate('Network stream'), Translate('Paste the link of a video, a live stream or a playlist.'));
    osDisc: FHeading.Tell(Translate('Disc'), Translate('Choose what is in the drive.'));
    osCamera:
    begin
      FHeading.Tell(Translate('Camera'), Translate('Watch what your camera sees.'));
      if cboCamera.Items.Count = 0 then
      begin
        // Asked for only when needed: a driver may take its time.
        for var Name in CaptureDeviceNames(ckCamera) do cboCamera.Items.Add(Name);
        if cboCamera.Items.Count = 0 then cboCamera.Items.Add(Translate('No camera found'));
        cboCamera.ItemIndex := 0;
        cboMicrophone.Items.Add(Translate('No sound'));
        for var Name in CaptureDeviceNames(ckMicrophone) do cboMicrophone.Items.Add(Name);
        cboMicrophone.ItemIndex := Min(1, cboMicrophone.Items.Count - 1);
      end;
    end;
    osScreen:
    begin
      FHeading.Tell(Translate('Screen'), Translate('Play what is on your screen, live.'));
      if FAreas = nil then PopulateAreas;
    end;
  end;
  for var Source := Low(TOpenSource) to High(TOpenSource) do
    for var Card in FCards[Source] do Card.Visible := Ord(Source) = FRail.ItemIndex;
  Show(osFile, [edtFile, btnBrowse, btnSubtitles]);
  Show(osNetwork, [cboNetworkURL, btnPaste, cboBuffer]);
  Show(osDisc, [FDiscs[0], FDiscs[1], FDiscs[2], cboDrives, chkMenu]);
  Show(osCamera, [cboCamera, cboMicrophone, cboSize, cboRate]);
  Show(osScreen, [cboArea, cboFps]);
  for var Kind := 0 to 1 do
    for var I := 0 to 3 do
      FRecent[Kind, I].Visible := (FRail.ItemIndex = Kind) and (I < Length(FRecentPaths[Kind]));
  LayoutMedia;
end;

procedure TFrmOpenMedia.LayoutMedia;

  function S(Value: Integer): Integer;
  begin Result := MulDiv(Value, CurrentPPI, 96); end;

  // From the leading edge, mirrored for a right-to-left language.
  procedure Place(Control: TControl; X, Y, W, H: Integer);
  begin
    if PlayerIsArabic then X := ClientWidth - X - W;
    if (Control is TEdit) and (Control.Parent is TModernCardPanel) then Control := Control.Parent;
    Control.SetBounds(X, Y, W, H);
  end;

const
  Top = 48; Gap = 10; Tall = 320;
var
  X, W, Y: Integer;

  // One card under the other; returns where it starts.
  function Lay(Card: TPageCard; Height: Integer): Integer;
  begin
    Result := Y;
    Place(Card, X, Y, W, S(Height));
    Inc(Y, S(Height + Gap));
  end;

  procedure AtEnd(Control: TControl; Card: TPageCard; Width, Height: Integer);
  begin Place(Control, X + W - S(14 + Width), Card.Top + (Card.Height - S(Height)) div 2, S(Width), S(Height)); end;

begin
  if (FRail = nil) or (FCards[osScreen] = nil) then Exit;
  Place(FRail, S(16), S(Top), S(244), ClientHeight - S(Top + 16));
  FRail.RowHeight := 80;
  X := S(280); W := ClientWidth - X - S(20);
  Place(FHeading, X + S(2), S(Top + 2), W, S(48));
  Y := S(Top + 58);
  var Source := TOpenSource(FRail.ItemIndex);
  var Cards := FCards[Source];
  var Inner := S(14); // from the edge of a card
  case Source of
    osFile, osNetwork:
    begin
      var At := Lay(Cards[0], 106) + S(CardBody + 1);
      var Field: TControl := edtFile; var Beside: TControl := btnBrowse;
      if Source = osNetwork then begin Field := cboNetworkURL; Beside := btnPaste; end;
      Place(Field, X + Inner, At, W - 2 * Inner - S(136), S(36));
      Place(Beside, X + W - Inner - S(126), At, S(126), S(36));
      Lay(Cards[1], 60);
      AtEnd(btnSubtitles, Cards[1], 126, 34);
      AtEnd(cboBuffer, Cards[1], 140, 34);
      At := Lay(Cards[2], Tall - 106 - 60 - 2 * Gap) + S(CardBody - 2);
      var Half := (W - 2 * Inner - S(8)) div 2;
      for var I := 0 to 3 do
        Place(FRecent[Ord(Source), I], X + Inner + (I mod 2) * (Half + S(8)), At + (I div 2) * S(38), Half, S(34));
    end;
    osDisc:
    begin
      var At := Lay(Cards[0], Tall - 2 * (60 + Gap)) + S(CardBody - 2);
      var Third := (W - 2 * Inner - 2 * S(10)) div 3;
      for var I := 0 to High(FDiscs) do
        Place(FDiscs[I], X + Inner + I * (Third + S(10)), At, Third, Cards[0].Height - S(CardBody + 14));
      Lay(Cards[1], 60); AtEnd(cboDrives, Cards[1], 240, 34);
      Lay(Cards[2], 60); AtEnd(chkMenu, Cards[2], 40, 30);
    end;
    osCamera:
    begin
      for var Card in Cards do Lay(Card, (Tall - 3 * Gap) div 4);
      AtEnd(cboCamera, Cards[0], 230, 34);
      AtEnd(cboMicrophone, Cards[1], 230, 34);
      AtEnd(cboSize, Cards[2], 160, 34);
      AtEnd(cboRate, Cards[3], 160, 34);
    end;
    osScreen:
    begin
      Lay(Cards[0], Tall - 2 * (60 + Gap));
      Lay(Cards[1], 60); AtEnd(cboArea, Cards[1], 230, 34);
      Lay(Cards[2], 60); AtEnd(cboFps, Cards[2], 140, 34);
    end;
  end;
  Y := ClientHeight - S(54);
  var Answer := S(AnswerWidth([btnCancel, btnPlay]));
  Place(btnPlay, X + W - Answer, Y, Answer, S(AnswerHeight));
  Place(btnCancel, X + W - 2 * Answer - S(AnswerGap), Y, Answer, S(AnswerHeight));
end;

procedure TFrmOpenMedia.ChooseRecent(Sender: TObject);
begin
  var Index := TControl(Sender).Tag;
  var Path := FRecentPaths[Index div 4][Index mod 4];
  if Index < 4 then edtFile.Text := Path else cboNetworkURL.Text := Path;
end;

procedure TFrmOpenMedia.BrowseFile(Sender: TObject);
begin
  var Dialog := TOpenDialog.Create(Self);
  try
    Dialog.Title := Translate('Open media');
    Dialog.Options := [ofFileMustExist, ofPathMustExist, ofEnableSizing];
    Dialog.Filter := Translate('Media files') + '|*.mp4;*.mkv;*.avi;*.mov;*.webm;*.wmv;*.flv;*.ts;*.m2ts;*.m4v;*.mpg;*.mp3;*.flac;*.wav;*.ogg;*.m4a;*.aac;*.opus;*.wma|' +
      Translate('All files') + '|*.*';
    if ExecutePlayerFileDialog(Dialog) then edtFile.Text := Dialog.FileName;
  finally Dialog.Free; end;
end;

procedure TFrmOpenMedia.BrowseSubtitles(Sender: TObject);
begin
  var Dialog := TOpenDialog.Create(Self);
  try
    Dialog.Title := Translate('Subtitles');
    Dialog.Options := [ofFileMustExist, ofPathMustExist, ofEnableSizing];
    Dialog.Filter := Translate('Subtitles') + '|*.srt;*.sub;*.ass;*.ssa;*.vtt;*.idx|' + Translate('All files') + '|*.*';
    if not ExecutePlayerFileDialog(Dialog) then Exit;
    FSubtitles := Dialog.FileName;
    FCards[osFile][1].Tell(ugCaptions, Translate('Subtitles'), ExtractFileName(FSubtitles));
  finally Dialog.Free; end;
end;

procedure TFrmOpenMedia.WMDropFiles(var Msg: TWMDropFiles);
var
  Name: array[0..32767] of Char;
begin
  try
    if DragQueryFile(Msg.Drop, 0, Name, Length(Name)) = 0 then Exit;
    var Path: string := Name;
    if not FileExists(Path) then Exit;
    if MatchText(ExtractFileExt(Path), ['.srt', '.sub', '.ass', '.ssa', '.vtt', '.idx']) then
    begin
      FSubtitles := Path;
      FCards[osFile][1].Tell(ugCaptions, Translate('Subtitles'), ExtractFileName(Path));
    end
    else edtFile.Text := Path;
    Start(osFile);
  finally DragFinish(Msg.Drop); end;
end;

procedure TFrmOpenMedia.PopulateAreas;
begin
  var All := Screen.DesktopRect;
  FAreas := [Rect(0, 0, All.Width, All.Height)];
  cboArea.Items.Add(Translate('Whole screen'));
  if Screen.MonitorCount > 1 then
    for var I := 0 to Screen.MonitorCount - 1 do
    begin
      var R := Screen.Monitors[I].BoundsRect;
      R.Offset(-All.Left, -All.Top);
      FAreas := FAreas + [R];
      cboArea.Items.Add(Translate('Screen') + ' ' + IntToStr(I + 1));
    end;
  // The last one follows the pointer.
  FAreas := FAreas + [Rect(0, 0, Min(1280, All.Width), Min(720, All.Height))];
  cboArea.Items.Add(Translate('Around the pointer'));
  cboArea.ItemIndex := 0;
  ChooseArea(nil);
end;

procedure TFrmOpenMedia.ChooseArea(Sender: TObject);
begin
  if (FAreas = nil) or (cboArea.ItemIndex < 0) then Exit;
  var Area := FAreas[cboArea.ItemIndex];
  var All := Screen.DesktopRect;
  if cboArea.ItemIndex = High(FAreas) then
    Area.SetLocation(EnsureRange(Mouse.CursorPos.X - All.Left - Area.Width div 2, 0, All.Width - Area.Width),
      EnsureRange(Mouse.CursorPos.Y - All.Top - Area.Height div 2, 0, All.Height - Area.Height));
  Area.Offset(All.Left, All.Top);
  // A small still of it, no more than the card shows.
  var H := MulDiv(156, CurrentPPI, 96);
  var W := Min(MulDiv(H, Area.Width, Max(1, Area.Height)), MulDiv(290, CurrentPPI, 96));
  H := Min(H, MulDiv(W, Area.Height, Max(1, Area.Width)));
  var Still := TBitmap.Create;
  var Desk := GetDC(0);
  try
    Still.PixelFormat := pf32bit;
    Still.SetSize(Max(1, W), Max(1, H));
    SetStretchBltMode(Still.Canvas.Handle, HALFTONE);
    SetBrushOrgEx(Still.Canvas.Handle, 0, 0, nil);
    if not StretchBlt(Still.Canvas.Handle, 0, 0, W, H, Desk, Area.Left, Area.Top, Area.Width, Area.Height, SRCCOPY) then Exit;
    FCards[osScreen][0].Picture := TGPBitmap.Create(Still.Handle, 0);
  finally
    ReleaseDC(0, Desk);
    Still.Free;
  end;
end;

procedure TFrmOpenMedia.LoadRecent;

  // A list of the player, or what works when it is still empty.
  procedure Fill(Kind: Integer; const Paths: TArray<string>; const Title, Note: string; const Chips: TArray<string>);
  begin
    FRecentPaths[Kind] := Copy(Paths, 0, 4);
    for var I := 0 to High(FRecentPaths[Kind]) do
    begin
      var Path := FRecentPaths[Kind][I];
      var Name := ExtractFileName(Path);
      if Kind = 1 then
      begin
        // The place only: a link may carry the key of an account.
        Name := Copy(Path, Pos('://', Path) + 3).Split(['/', '?'])[0];
        Name := Copy(Name, LastDelimiter('@', Name) + 1);
      end;
      FRecent[Kind, I].Caption := Name;
    end;
    if Paths <> nil then Exit;
    var Card := FCards[TOpenSource(Kind)][2];
    Card.Tell(ugInfo, Translate(Title), Translate(Note));
    Card.Chips := Chips;
  end;

begin
  var Files: TArray<string> := nil; var Links: TArray<string> := nil;
  var Ini := TAppSettings.Create(GetIniPath);
  var List := TStringList.Create;
  try
    Ini.ReadSectionValues('RecentMedia', List);
    for var I := 0 to List.Count - 1 do
      if (List.ValueFromIndex[I] <> '') and not List.ValueFromIndex[I].Contains('://') then
        Files := Files + [List.ValueFromIndex[I]];
  finally List.Free; Ini.Free; end;
  for var Url in cboNetworkURL.Items do Links := Links + [Url];
  Fill(0, Files, 'What it plays', 'Nearly every kind of video and music.',
    ['MP4', 'MKV', 'AVI', 'MOV', 'WebM', 'TS', 'MP3', 'FLAC', 'WAV', 'M4A', 'OGG', 'OPUS']);
  Fill(1, Links, 'What it plays', 'These kinds of links.',
    ['HTTP', 'HTTPS', 'HLS', 'DASH', 'RTSP', 'RTMP', 'RTP', 'UDP', 'SRT', 'MMS', 'FTP', 'M3U']);
end;

procedure TFrmOpenMedia.ChooseDisc(Sender: TObject);
begin
  FDisc := TControl(Sender).Tag;
  for var Tile in FDiscs do Tile.Chosen := Tile.Tag = FDisc;
  chkMenu.Enabled := FDisc <> 1; // music has none
end;

procedure TFrmOpenMedia.PasteLink(Sender: TObject);
begin
  if Clipboard.HasFormat(CF_UNICODETEXT) then
    cboNetworkURL.Text := Trim(Clipboard.AsText).Split([#13, #10])[0];
end;

procedure TFrmOpenMedia.EscapeCloses(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if Key = VK_ESCAPE then ModalResult := mrCancel;
end;

procedure TFrmOpenMedia.PopulateDrives;
var
  Info: TSHFileInfo;
begin
  // Disc drives first, then the removable ones; each with its name.
  for var Kind in [DRIVE_CDROM, DRIVE_REMOVABLE] do
    for var Letter := 'A' to 'Z' do
      if (GetLogicalDrives and (1 shl (Ord(Letter) - Ord('A'))) <> 0) and (GetDriveType(PChar(Letter + ':\')) = Kind) then
      begin
        var Name := Letter + ':\';
        // Only from the icon list of Windows: asking the disc itself may wait for it.
        if SHGetFileInfo(PChar(Name), FILE_ATTRIBUTE_DIRECTORY, Info, SizeOf(Info), SHGFI_TYPENAME) <> 0 then
          Name := Name + '   ' + Info.szTypeName;
        cboDrives.Items.Add(Name);
      end;
  if cboDrives.Items.Count = 0 then cboDrives.Items.Add('D:\');
  cboDrives.ItemIndex := 0;
end;

procedure TFrmOpenMedia.LoadUrlHistory;
var
  Ini: TAppSettings;
  I: Integer;
  Url: string;
begin
  Ini := TAppSettings.Create(GetIniPath);
  try
    cboNetworkURL.Items.Clear;
    for I := 1 to 10 do
    begin
      Url := Ini.ReadString('NetworkHistory', 'Url' + IntToStr(I), '');
      if Url <> '' then
        cboNetworkURL.Items.Add(Url);
    end;
    if cboNetworkURL.Items.Count > 0 then
      cboNetworkURL.Text := cboNetworkURL.Items[0];
  finally
    Ini.Free;
  end;
end;

procedure TFrmOpenMedia.SaveUrlHistory(const AUrl: string);
var
  Ini: TAppSettings;
  I: Integer;
begin
  if (AUrl = '') or (AUrl = 'https://') then Exit;
  Ini := TAppSettings.Create(GetIniPath);
  try
    // The link used last comes first.
    var Known := cboNetworkURL.Items.IndexOf(AUrl);
    if Known >= 0 then cboNetworkURL.Items.Delete(Known);
    cboNetworkURL.Items.Insert(0, AUrl);
    for I := 0 to cboNetworkURL.Items.Count - 1 do
    begin
      if I >= 10 then Break;
      Ini.WriteString('NetworkHistory', 'Url' + IntToStr(I + 1), cboNetworkURL.Items[I]);
    end;
  finally
    Ini.Free;
  end;
end;

procedure TFrmOpenMedia.PlayClick(Sender: TObject);
begin
  FOptions.Clear;
  case TOpenSource(FRail.ItemIndex) of
    osFile:
    begin
      FSelectedMRL := AnsiDequotedStr(Trim(edtFile.Text), '"');
      if FSelectedMRL = '' then begin BrowseFile(nil); Exit; end;
      if not FileExists(FSelectedMRL) then
      begin
        PlayerMessage('This file was not found.');
        Exit;
      end;
      if FSubtitles <> '' then FOptions.Add(':sub-file=' + FSubtitles);
    end;
    osNetwork:
    begin
      FSelectedMRL := Trim(cboNetworkURL.Text);
      if not IsStreamAddress(FSelectedMRL) then
      begin
        PlayerMessage('Please enter a valid network stream URL.');
        Exit;
      end;
      SaveUrlHistory(FSelectedMRL);
      var Buffer := StrToIntDef(Trim(ReplaceText(cboBuffer.Text, 'ms', '')), 1500);
      FOptions.Add(':network-caching=' + IntToStr(EnsureRange(Buffer, 0, 60000)));
    end;
    osDisc:
    begin
      var Kind := string(IfThen(FDisc = 0, 'dvd://', IfThen(FDisc = 1, 'cdda://', 'bluray://')));
      if (FDisc = 0) and not chkMenu.Checked then Kind := 'dvdsimple://';
      if (FDisc = 2) and not chkMenu.Checked then FOptions.Add(':no-bluray-menu');
      FSelectedMRL := Kind + Copy(cboDrives.Text, 1, 3);
    end;
    osCamera:
    begin
      FSelectedMRL := 'dshow://';
      if Length(CaptureDeviceNames(ckCamera)) > 0 then FOptions.Add(':dshow-vdev=' + cboCamera.Text);
      if cboMicrophone.ItemIndex > 0 then FOptions.Add(':dshow-adev=' + cboMicrophone.Text)
      else FOptions.Add(':dshow-adev=none');
      if cboSize.ItemIndex > 0 then FOptions.Add(':dshow-size=' + ReplaceText(cboSize.Text, ' ', ''));
      if cboRate.ItemIndex > 0 then FOptions.Add(':dshow-fps=' + cboRate.Text);
    end;
    osScreen:
    begin
      FSelectedMRL := 'screen://';
      FOptions.Add(Format(':screen-fps=%d', [EnsureRange(StrToIntDef(Trim(cboFps.Text), 30), 1, 120)]));
      if cboArea.ItemIndex > 0 then
      begin
        var Area := FAreas[cboArea.ItemIndex];
        FOptions.Add(Format(':screen-left=%d', [Area.Left]));
        FOptions.Add(Format(':screen-top=%d', [Area.Top]));
        FOptions.Add(Format(':screen-width=%d', [Area.Width]));
        FOptions.Add(Format(':screen-height=%d', [Area.Height]));
        if cboArea.ItemIndex = High(FAreas) then FOptions.Add(':screen-follow-mouse');
      end;
    end;
  end;
  ModalResult := mrOk;
end;

procedure TFrmOpenMedia.CancelClick(Sender: TObject);
begin
  ModalResult := mrCancel;
end;

end.
