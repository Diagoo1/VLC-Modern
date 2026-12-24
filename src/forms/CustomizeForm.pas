unit CustomizeForm;

interface

uses System.SysUtils, System.Classes, Vcl.Graphics, Vcl.Controls, SheetWindow, CurvedControls, PremiumParts;

type
  TFrmCustomize = class(TSheetWindow)
  private
    FCards: TArray<TPageCard>;
    FReset: TPlayerTextButton;
    FLoading: Boolean;
    procedure LoadSettings;
    procedure Switched(Sender: TObject);
    procedure ResetClick(Sender: TObject);
  protected
    function Arrange: Integer; override;
    procedure DrawSheet(Canvas: TCanvas); override;
  public
    constructor Create(AOwner: TComponent); override;
  end;

implementation

uses IconSets, SettingsStore, MainForm, PlayerLanguage;

type
  TPart = record Key, Title, Note: string; Glyph: TUiGlyph; end;

const
  Parts: array[0..7] of TPart = (
    (Key: 'ShowMenuBar'; Title: 'Menu bar'; Note: 'Media, Playback, Audio...'; Glyph: ugMenu),
    (Key: 'ShowLiveTVBtn'; Title: 'Live TV button'; Note: 'Beside the menus.'; Glyph: ugTV),
    (Key: 'ShowSeekBar'; Title: 'Seek bar'; Note: 'Where the film is.'; Glyph: ugPlay),
    (Key: 'ShowTime'; Title: 'Time'; Note: 'Played and whole length.'; Glyph: ugClock),
    (Key: 'ShowSpeedBtn'; Title: 'Speed button'; Note: 'Slower or faster.'; Glyph: ugJump),
    (Key: 'ShowEqualizerBtn'; Title: 'Equalizer button'; Note: 'Opens the sound settings.'; Glyph: ugEqualizer),
    (Key: 'ShowPlaylistBtn'; Title: 'Playlist button'; Note: 'Opens the playlist.'; Glyph: ugList),
    (Key: 'ShowFullscreenBtn'; Title: 'Full screen button'; Note: 'The film on the whole screen.'; Glyph: ugFullscreen));

constructor TFrmCustomize.Create(AOwner: TComponent);
begin
  CreateSheet(AOwner, 'Customize Interface', 620);
  var Switches: TArray<TControl> := nil;
  for var Part in Parts do
  begin
    var Card := NewCard(Part.Glyph, Translate(Part.Title), Translate(Part.Note));
    Card.Switch := TPlayerCheckBox.Create(Self);
    Card.Switch.Parent := FSheet;
    Card.Switch.Caption := '';
    Card.Switch.OnClick := Switched;
    FCards := FCards + [Card];
    Switches := Switches + [Card.Switch];
  end;
  FReset := NewButton('Reset settings', ResetClick);
  FReset.UseGlyph(ugReset);
  LoadSettings;
  Dress(Switches);
end;

function TFrmCustomize.Arrange: Integer;
begin
  var Wide := (FWide - 2 * SheetEdge - SheetGap) div 2;
  for var I := 0 to High(FCards) do
  begin
    var X := SheetEdge + (I mod 2) * (Wide + SheetGap);
    var Y := StripHigh + (I div 2) * (62 + SheetGap);
    Place(FCards[I], X, Y, Wide, 62);
    Place(FCards[I].Switch, X + Wide - 54, Y + 16, 40, 30);
  end;
  Strip([FReset]);
  Result := StripHigh + 4 * (62 + SheetGap) - SheetGap + SheetEdge;
end;

procedure TFrmCustomize.DrawSheet(Canvas: TCanvas);
begin
  DrawStrip(Canvas, Translate('Every change shows in the player at once.'));
end;

procedure TFrmCustomize.LoadSettings;
begin
  FLoading := True;
  var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try
    for var I := 0 to High(Parts) do FCards[I].Switch.Checked := Store.ReadBool('Interface', Parts[I].Key, True);
  finally Store.Free; FLoading := False; end;
end;

procedure TFrmCustomize.Switched(Sender: TObject);
begin
  if FLoading then Exit;
  var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try
    for var I := 0 to High(Parts) do Store.WriteBool('Interface', Parts[I].Key, FCards[I].Switch.Checked);
  finally Store.Free; end;
  if Assigned(FrmMain) then FrmMain.ApplyInterfaceCustomization;
end;

procedure TFrmCustomize.ResetClick(Sender: TObject);
begin
  FLoading := True;
  try for var Card in FCards do Card.Switch.Checked := True; finally FLoading := False; end;
  Switched(nil);
end;

end.
