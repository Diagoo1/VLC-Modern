unit NetworkForm;

// Media > Browse Network: shared folders of this network and FTP servers in one
// window. A name and password live in memory only.

interface

uses System.SysUtils, System.Classes, Vcl.Forms, Vcl.Controls, Vcl.StdCtrls, SheetWindow, CurvedControls, PremiumParts,
  NetworkBrowse;

type
  // Files to queue; Chosen is the one to play now, or -1 for all of them.
  TPlayFound = reference to procedure(const Files: TBrowseEntries; Chosen: Integer; const User, Password: string);

procedure ShowNetworkBrowser(Owner: TForm; const Play: TPlayFound);

implementation

uses Winapi.Windows, System.StrUtils, System.Math, Vcl.Graphics, IconSets, PlayerListSkin, PlayerLanguage;

type
  TPlaceKind = (pkShared, pkFtp);

  TNetworkWindow = class(TSheetWindow)
  private
    FRail: TChoiceRail;
    FHeading: THeading;
    FPlaceCard, FListCard: TPageCard;
    FAddress: array[TPlaceKind] of TEdit;
    FUser, FPassword: TEdit;
    FGo, FUp, FPlay, FAll: TPlayerTextButton;
    FList: TListBox;
    FEntries: TBrowseEntries;
    FFolder: array[TPlaceKind] of string; // what is shown, '' for nothing yet
    FPlace: TFtpLocation;
    FState: string;
    FStateGlyph: TUiGlyph;
    FTurn: Integer;
    FPlayFound: TPlayFound;
    FMediaCount, FNamed: Integer;
    function Kind: TPlaceKind;
    function UpFolder: string; // '' at the top
    procedure KindChanged(Sender: TObject);
    procedure Go(Sender: TObject);
    procedure Up(Sender: TObject);
    procedure Open(Sender: TObject);
    procedure PlayAll(Sender: TObject);
    procedure Picked(Sender: TObject);
    procedure Read(const Folder: string; const Place: TFtpLocation);
    procedure Tell(Glyph: TUiGlyph; const Words: string);
    procedure Refresh;
  protected
    function Arrange: Integer; override;
    procedure DrawSheet(Canvas: TCanvas); override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    function SetFocusedControl(Control: TWinControl): Boolean; override;
  end;

var
  Window: TNetworkWindow;
  LastAddress: array[TPlaceKind] of string = ('\\', 'ftp://');

function SizeWords(Bytes: Int64): string;
begin
  if Bytes <= 0 then Exit('');
  if Bytes >= Int64(1) shl 30 then Result := FormatFloat('0.0', Bytes / (Int64(1) shl 30), TFormatSettings.Invariant) + ' GB'
  else if Bytes >= 1 shl 20 then Result := FormatFloat('0', Bytes / (1 shl 20), TFormatSettings.Invariant) + ' MB'
  else Result := IntToStr(Max(1, Bytes div 1024)) + ' KB';
end;

constructor TNetworkWindow.Create(AOwner: TComponent);
begin
  CreateSheet(AOwner, 'Browse Network', 800);
  FRail := TChoiceRail.Create(Self);
  FRail.Parent := FSheet;
  FRail.RowHeight := 72;
  FRail.Add(ugRouter, Translate('Shared folders'), Translate('Computers on this network'));
  FRail.Add(ugServer, Translate('FTP server'), Translate('Files on a server'));
  FRail.OnChange := KindChanged;
  FHeading := THeading.Create(Self);
  FHeading.Parent := FSheet;
  FPlaceCard := NewCard(ugLink, '', '');
  for var Which := Low(TPlaceKind) to High(TPlaceKind) do FAddress[Which] := NewEdit(LastAddress[Which], True);
  FUser := NewEdit('', True);
  FUser.TextHint := Translate('Username');
  FPassword := NewEdit('', True);
  FPassword.PasswordChar := '*';
  FPassword.TextHint := Translate('Password');
  FGo := NewButton('Open', Go);
  FGo.Default := True;
  FUp := NewButton('', Up);
  FUp.UseGlyph(ugBack);
  FUp.IconOnly := True;
  FUp.Hint := 'Up one folder';
  FUp.ShowHint := True;
  FList := NewList(function(Index: Integer): TUiGlyph
    begin
      Result := ugFilm;
      if Index >= Length(FEntries) then Exit;
      if FEntries[Index].Folder then Exit(ugFolder);
      Result := GlyphOfFile(FEntries[Index].Name);
    end,
    function(Index: Integer): string
    begin
      Result := '';
      if (Index < Length(FEntries)) and not FEntries[Index].Folder then Result := SizeWords(FEntries[Index].Size);
    end);
  FList.OnClick := Picked;
  FList.OnDblClick := Open;
  FPlay := NewButton('Play', Open);
  FPlay.UseGlyph(ugPlay);
  FAll := NewButton('Add all', PlayAll);
  FAll.UseGlyph(ugAdd);
  Dress([FAddress[pkShared], FAddress[pkFtp], FUser, FPassword, FGo]);
  KindChanged(nil);
end;

destructor TNetworkWindow.Destroy;
begin
  Window := nil;
  inherited;
end;

// Enter opens the address, or the row when the list has the keyboard.
function TNetworkWindow.SetFocusedControl(Control: TWinControl): Boolean;
begin
  Result := inherited;
  if (FList = nil) or (FPlay = nil) or not ((Control = FList) or (Control is TEdit)) then Exit;
  var Rows := Control = FList;
  FGo.Default := not Rows;
  FPlay.Default := Rows;
  FPlay.IsAccent := Rows;
end;

function TNetworkWindow.UpFolder: string;
begin
  Result := '';
  if FFolder[Kind] = '' then Exit;
  if Kind = pkFtp then
  begin
    if FPlace.Dir <> '/' then Result := FtpParentDir(FPlace.Dir);
    Exit;
  end;
  Result := ExtractFileDir(ExcludeTrailingPathDelimiter(FFolder[Kind]));
  if (Length(Result) < 3) or (Pos('\', Copy(Result, 3, MaxInt)) = 0) then Result := ''; // stops at \\server\share
end;

function TNetworkWindow.Kind: TPlaceKind;
begin Result := TPlaceKind(FRail.ItemIndex); end;

function TNetworkWindow.Arrange: Integer;
const
  High = 520; X = 240;
begin
  var Wide := FWide - X - SheetEdge;
  Place(FRail, SheetEdge, 12, 210, High - 12 - SheetEdge);
  Place(FHeading, X + 2, 12, Wide, 48);
  var Tall := 106 + 44 * Ord(Kind = pkFtp);
  Place(FPlaceCard, X, 66, Wide, Tall);
  Place(FAddress[Kind], X + 14, 121, Wide - 28 - 126, 36);
  Place(FGo, X + Wide - 130, 121, 116, 36);
  var Half := (Wide - 28 - 10) div 2;
  Place(FUser, X + 14, 165, Half, 36);
  Place(FPassword, X + 24 + Half, 165, Half, 36);
  var Top := 66 + Tall + SheetGap;
  Place(FUp, X, Top, 34, 34);
  Place(FList, X, Top + 42, Wide, High - SheetEdge - Top - 42);
  var Right := FWide - SheetEdge;
  Place(FPlay, Right - 104, Top, 104, 34);
  var All := ButtonWide(FAll, 104);
  Place(FAll, Right - 112 - All, Top, All, 34);
  FNamed := Wide - 46 - 112 - (All + 8) * Ord(FAll.Visible);
  Result := High;
end;

procedure TNetworkWindow.DrawSheet(Canvas: TCanvas);
begin
  var Near: Cardinal := DT_LEFT;
  if PlayerIsArabic then Near := DT_RIGHT;
  var Top := 66 + 106 + 44 * Ord(Kind = pkFtp) + SheetGap;
  var Wide := FWide - 240 - SheetEdge;
  if FFolder[Kind] <> '' then
  begin
    DrawWords(Canvas, FFolder[Kind], Spot(240 + 46, Top, FNamed - 6, 34), 10, DP_COLOR_TEXT, Near, True, True);
  end
  else
  begin
    // Nothing to list yet: say what to do, or what is going on.
    DrawNothing(Canvas, Spot(240, Top, Wide, 520 - SheetEdge - Top), FStateGlyph, FState);
  end;
end;

procedure TNetworkWindow.Refresh;

  procedure Show(Control: TControl; Value: Boolean);
  begin
    if (Control is TEdit) and (Control.Parent is TModernCardPanel) then Control := Control.Parent;
    Control.Visible := Value;
  end;

begin
  var Shown := FFolder[Kind] <> '';
  Show(FAddress[pkShared], Kind = pkShared);
  Show(FAddress[pkFtp], Kind = pkFtp);
  Show(FUser, Kind = pkFtp);
  Show(FPassword, Kind = pkFtp);
  ShowPlayerList(FList, Shown);
  FUp.Visible := Shown;
  FUp.Enabled := UpFolder <> '';
  FPlay.Visible := Shown;
  FAll.Visible := Shown and (FMediaCount > 0);
  Picked(nil);
  Fit;
end;

procedure TNetworkWindow.KindChanged(Sender: TObject);
begin
  Inc(FTurn);
  FFolder[Kind] := '';
  FEntries := nil;
  FList.Items.Clear;
  if Kind = pkShared then
  begin
    FHeading.Tell(Translate('Shared folders'), Translate('Plays straight from another computer or a network drive.'));
    FPlaceCard.Tell(ugFolder, Translate('Network folder'), Translate('For example \\server\movies'));
  end
  else
  begin
    FHeading.Tell(Translate('FTP server'), Translate('Plays straight from the server.'));
    FPlaceCard.Tell(ugServer, Translate('Server'), Translate('Leave the name empty when the server asks for none.'));
  end;
  Tell(ugFolder, Translate('Write the address, then press Open.'));
end;

procedure TNetworkWindow.Tell(Glyph: TUiGlyph; const Words: string);
begin
  FStateGlyph := Glyph;
  FState := Words;
  Refresh;
end;

procedure TNetworkWindow.Picked(Sender: TObject);
begin
  var At := FList.ItemIndex;
  FPlay.Enabled := (FFolder[Kind] <> '') and (At >= 0);
  if FPlay.Enabled and FEntries[At].Folder then FPlay.Caption := Translate('Open')
  else FPlay.Caption := Translate('Play');
end;

procedure TNetworkWindow.Go(Sender: TObject);
var Place: TFtpLocation; User: string;
begin
  var Text := Trim(FAddress[Kind].Text);
  if Kind = pkShared then
  begin
    if not StartsStr('\\', Text) or StartsStr('\\?\', Text) or StartsStr('\\.\', Text) or (Length(Text) < 3) or
      (Length(Text) > 2048) or Text.Contains(#0) then
    begin FFolder[Kind] := ''; Tell(ugWarning, Translate('Enter a network path such as \\server\share')); Exit; end;
    Read(Text, Place);
  end
  else
  begin
    if not ParseFtpAddress(Text, Place, User) then
    begin FFolder[Kind] := ''; Tell(ugWarning, Translate('The FTP address is not valid.')); Exit; end;
    if (User <> '') and (Trim(FUser.Text) = '') then FUser.Text := User;
    Read('', Place);
  end;
end;

procedure TNetworkWindow.Read(const Folder: string; const Place: TFtpLocation);
begin
  Inc(FTurn);
  var Turn := FTurn;
  var Which := Kind;
  var Where := Folder; var There := Place;
  var User := Trim(FUser.Text); var Password := FPassword.Text;
  FFolder[Which] := '';
  FList.Items.Clear;
  Tell(ugSync, Translate('Reading network folder...'));
  TThread.CreateAnonymousThread(procedure
    begin
      var Found: TBrowseEntries := nil;
      var Problem := '';
      try
        if Which = pkFtp then Found := ListFtpFolder(There, User, Password) else Found := ListSmbFolder(Where);
      except on E: Exception do Problem := E.Message; end;
      TThread.Queue(nil, TThreadProcedure(procedure
        begin
          if (Window = nil) or (Window.FTurn <> Turn) then Exit;
          if Problem <> '' then begin Window.Tell(ugWarning, Translate(Problem)); Exit; end;
          Window.FEntries := Found;
          Window.FPlace := There;
          Window.FFolder[Which] := Where;
          if Which = pkFtp then
          begin
            Window.FFolder[Which] := There.Host + There.Dir;
            LastAddress[Which] := 'ftp://' + There.Host + IfThen(There.Port <> 21, ':' + IntToStr(There.Port), '') + There.Dir;
          end
          else LastAddress[Which] := Where;
          Window.FAddress[Which].Text := LastAddress[Which];
          Window.FMediaCount := 0;
          Window.FList.Items.BeginUpdate;
          try
            for var Entry in Found do
            begin
              Window.FList.Items.Add(Entry.Name);
              if not Entry.Folder then Inc(Window.FMediaCount);
            end;
          finally Window.FList.Items.EndUpdate; end;
          if Found = nil then
          begin
            // Still a folder one can go up from.
            Window.Refresh;
            Exit;
          end;
          Window.FList.ItemIndex := 0;
          Window.Refresh;
          if Window.FList.CanFocus then Window.ActiveControl := Window.FList;
        end));
    end).Start;
end;

procedure TNetworkWindow.Up(Sender: TObject);
begin
  var Above := UpFolder;
  if Above = '' then Exit;
  if Kind = pkShared then begin Read(Above, FPlace); Exit; end;
  var Place := FPlace;
  Place.Dir := Above;
  Read('', Place);
end;

procedure TNetworkWindow.Open(Sender: TObject);
begin
  var At := FList.ItemIndex;
  if (At < 0) or (At >= Length(FEntries)) then Exit;
  if FEntries[At].Folder then
  begin
    if Kind = pkFtp then
    begin
      var Below := FPlace;
      Below.Dir := FPlace.Dir + FEntries[At].Name + '/';
      Read('', Below);
    end
    else Read(FEntries[At].Path, FPlace);
    Exit;
  end;
  var User := ''; if Kind = pkFtp then User := Trim(FUser.Text);
  FPlayFound(FEntries, At, User, FPassword.Text);
  ModalResult := mrOk;
end;

procedure TNetworkWindow.PlayAll(Sender: TObject);
begin
  var User := ''; if Kind = pkFtp then User := Trim(FUser.Text);
  FPlayFound(FEntries, -1, User, FPassword.Text);
  ModalResult := mrOk;
end;

procedure ShowNetworkBrowser(Owner: TForm; const Play: TPlayFound);
begin
  if Window <> nil then begin Window.BringToFront; Exit; end;
  Window := TNetworkWindow.Create(Owner);
  try
    Window.FPlayFound := Play;
    Window.ActiveControl := Window.FAddress[pkShared];
    Window.ShowModal;
  finally Window.Free; end;
end;

end.
