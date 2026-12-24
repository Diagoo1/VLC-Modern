unit PreferencesForm;

interface

uses ScreenMotion, PageReflow, PlayerChrome, SettingsStore, DockThemes, SettingsPictures, SettingsStages, ComponentsWindow, FileAssociations,
  Vcl.AppEvnts, Winapi.Windows, Winapi.Messages, Winapi.ShlObj, Winapi.Dwmapi, System.IOUtils, System.SysUtils, System.Classes, System.IniFiles, System.Math,
  System.Generics.Collections, System.Win.Registry, Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs,
  Vcl.StdCtrls, Vcl.ComCtrls, Vcl.ExtCtrls, CurvedControls, AdvancedSettings, SettingsNavigation, ComboMenus, UiTween, IconSets;

const
  WM_NAVIGATIONSTEP = WM_APP + $5B;

type
  TFrmPreferences = class(TPlayerWindow)
    pnlLeft: TPanel;
    lblCategoriesTitle: TLabel;
    treeCategories: TTreeView;
    pnlMain: TPanel;
    PageControlPages: TPageControl;
    pnlBottom: TPanel;
    btnReset: TPlayerTextButton;
    btnApply: TPlayerTextButton;
    btnSave: TPlayerTextButton;
    btnCancel: TPlayerTextButton;

    // Tab 0: General
    tabGeneral: TTabSheet;
    grpStartup: TGroupBox;
    chkSingleInstance: TPlayerCheckBox;
    lblTheme: TLabel;
    cboTheme: TPlayerDropList;
    chkRememberSize: TPlayerCheckBox;
    chkCloseToTray: TPlayerCheckBox;
    chkStartFullscreen: TPlayerCheckBox;
    chkBossKeyHide: TPlayerCheckBox;
    chkCinemaMode: TPlayerCheckBox;
    chkShowMenuBar: TPlayerCheckBox;
    chkShowTitleBar: TPlayerCheckBox;
    grpOSD: TGroupBox;
    chkShowOSD: TPlayerCheckBox;
    chkShowFilename: TPlayerCheckBox;
    lblOsdDuration: TLabel;
    cboOsdDuration: TPlayerDropList;
    lblOsdSize: TLabel;
    cboOsdSize: TPlayerDropList;
    grpMouse: TGroupBox;
    lblSingleClick: TLabel;
    cboSingleClick: TPlayerDropList;
    lblDblClick: TLabel;
    cboDblClick: TPlayerDropList;
    chkWheelVolume: TPlayerCheckBox;

    // Tab 1: Playback
    tabPlayback: TTabSheet;
    grpPlaybackGen: TGroupBox;
    lblResume: TLabel;
    cboResume: TPlayerDropList;
    lblAfterPlayback: TLabel;
    cboAfterPlayback: TPlayerDropList;
    chkSaveHistory: TPlayerCheckBox;
    chkAutoPlayNext: TPlayerCheckBox;
    grpSpeedJump: TGroupBox;
    lblJumpShort: TLabel;
    cboJumpShort: TPlayerDropList;
    lblJumpMedium: TLabel;
    cboJumpMedium: TPlayerDropList;
    lblJumpLong: TLabel;
    cboJumpLong: TPlayerDropList;
    grpSeries: TGroupBox;
    lblSkipOpening: TLabel;
    cboSkipOpening: TPlayerDropList;
    lblSkipEnding: TLabel;
    cboSkipEnding: TPlayerDropList;
    chkScaletempo: TPlayerCheckBox;
    chkShowSpeedOSD: TPlayerCheckBox;

    // Tab 2: Video
    tabVideo: TTabSheet;
    grpFraming: TGroupBox;
    grpHardware: TGroupBox;
    lblHwAccel: TLabel;
    cboHwAccel: TPlayerDropList;
    chkZeroCopy: TPlayerCheckBox;
    grpVideoOut: TGroupBox;
    lblVout: TLabel;
    cboVout: TPlayerDropList;
    lblDeinterlace: TLabel;
    cboDeinterlace: TPlayerDropList;

    // Tab 3: Audio
    tabAudio: TTabSheet;
    grpAudioOut: TGroupBox;
    lblAout: TLabel;
    cboAout: TPlayerDropList;
    lblChannels: TLabel;
    cboChannels: TPlayerDropList;
    chkRememberVolume: TPlayerCheckBox;
    chkNormalizer: TPlayerCheckBox;
    grpVolumeDef, grpTracks: TGroupBox;
    lblDefVolVal: TLabel;
    tbDefaultVol: TPlayerSlider;

    // Tab 4: Subtitles
    tabSubtitles: TTabSheet;
    grpSubStyle: TGroupBox;
    lblSubFont: TLabel;
    cboSubFont: TPlayerDropList;
    lblSubSize: TLabel;
    cboSubSize: TPlayerDropList;
    lblSubEncoding: TLabel;
    cboSubEncoding: TPlayerDropList;
    chkSubBold: TPlayerCheckBox;
    chkSubAutoLoad: TPlayerCheckBox;

    // Tab 5: Network & IPTV
    tabNetwork: TTabSheet;
    grpStreamBuffer: TGroupBox;
    grpLiveTV, grpServices: TGroupBox;
    chkListenBrainz, chkDiscord: TPlayerCheckBox;
    chkHlsHardware: TPlayerCheckBox;
    grpUserAgent: TGroupBox;
    lblUserAgent: TLabel;
    cboUserAgent: TPlayerDropList;
    chkKeepIPTVOpen: TPlayerCheckBox;

    // Tab 6: Associations
    tabAssociations: TTabSheet;
    grpFileTypes: TGroupBox;
    chkAssocVideo: TPlayerCheckBox;
    chkAssocAudio: TPlayerCheckBox;
    chkAssocPlaylists: TPlayerCheckBox;
    btnRegisterAssoc: TPlayerTextButton;

    procedure FormCreate(Sender: TObject);
    procedure treeCategoriesChange(Sender: TObject; Node: TTreeNode);
    procedure btnResetClick(Sender: TObject);
    procedure btnApplyClick(Sender: TObject);
    procedure btnSaveClick(Sender: TObject);
    procedure btnCancelClick(Sender: TObject);
    procedure tbDefaultVolChange(Sender: TObject);
    procedure btnRegisterAssocClick(Sender: TObject);
  protected
    procedure CreateParams(var Params: TCreateParams); override;
  private
    FNavMotion: TShiftMotion;
    FNavReflow: TPageReflow;
    FNavWidth: Integer;  // before the movement
    FNavPlace: TRect;
    FMediaTiles: array[TMediaKind] of TMediaTile;
    FMenuSwitches: array[TMenuEntry] of TPlayerCheckBox;
    FMenuGroup, FDefaultGroup, FPartsGroup: TGroupBox;
    FMenuPicture: TMenuPicture;
    FMenuNote, FDefaultNote: TLabel;
    FDefaultButton, FNotesButton: TPlayerTextButton;
    FVersion: TVersionPicture;
    FJumps: TJumpPicture;
    FSpeakers: TSpeakerPicture;
    FBuffer: TBufferBoard;
    FParts: array[TComponentPart] of TPartTile;
    FNavigation: TSettingsNavigation;
    FNavigationToggle: TModernVectorButton;
    FNavigationCollapsed: Boolean;
      FUpdatePage: TTabSheet;
    FUpdateScheduleGroup, FUpdateCheckGroup: TGroupBox;
    FUpdateButton: TPlayerTextButton;
    FUpdateStatus: TLabel;
    FUpdateProgress: TModernCardPanel;
    FDockPage: TTabSheet;
    FDockPreviewGroup, FDockGroup: TGroupBox;
    FDockLabels: array[0..7] of TLabel;
    FDockChoices: array[0..7] of TPlayerDropList;
    FDockSyncing: Boolean;
    FUpdateSchedule, FUpdateDay, FUpdateHour: TPlayerDropList;
    FLayoutBusy, FReady: Boolean;
    FEnterFullscreen: TPlayerCheckBox;
    FComponentsButton: TPlayerTextButton;
    FLanguageLabel: TLabel;
    FLanguage: TPlayerDropList;
    FPageHeader: TPanel;
    FPageTitle, FPageHint: TLabel;
    FAdvanced: TAdvancedSettings;
    FPreparingAdvanced: Boolean;
    FPreloadStep: Integer;
    FPreloader: TTimer;
    FPageLoaded: array[0..6] of Boolean;
    FEffectsPage: TTabSheet;
    FEffectsBounds: TRect;
    FEffectsBorder: TFormBorderStyle;
    FEffectsMinWidth, FEffectsMinHeight: Integer;
    procedure DressPage(Index: Integer);
    procedure FitTitle;
    procedure ShowJumps(Sender: TObject);
    procedure ShowSpeakers(Sender: TObject);
    procedure ShowVolume(Sender: TObject);
    procedure BuildAssociations;
    procedure KeepAssociations;
    procedure LayoutAssociations;
    procedure ShowAssociations(Sender: TObject);
    procedure TellDefaults;
    procedure ChooseDefaults(Sender: TObject);
    procedure WindowActive(var Msg: TWMActivate); message WM_ACTIVATE;
    procedure TellParts;
    procedure OpenNotes(Sender: TObject);
    procedure OpenComponents(Sender: TObject);
    procedure PrepareActivePage(Sender:TObject);
    procedure LoadPagePreferences(PageIndex:Integer);
    procedure BuildUpdatePage;
    procedure BuildControlBarPage;
    procedure LayoutControlBarPage;
    procedure LayoutUpdatePage;
    procedure ControlBarChanged(Sender: TObject);
    procedure ApplyControlBar(Save: Boolean);
    procedure UpdateScheduleChanged(Sender: TObject);

    procedure NavigationClick(Sender: TObject);
    procedure AttachEffects(Sender: TObject);
    procedure PrepareEffects;
    procedure LayoutSettings(Sender: TObject);
    procedure LayoutNavigation;
    procedure ArrangeNavigation(Collapsed: Boolean; Width: Integer);
    procedure EndNavigation;
    procedure NavigationStep(var Msg: TMessage); message WM_NAVIGATIONSTEP;
    procedure NavigationPress(var Msg: TMsg; var Handled: Boolean);
    procedure ToggleNavigation(Sender: TObject);
    function GetIniPath: string;
  public
    procedure OpenUpdates;
    procedure OpenControlBar;
    procedure SyncControlBar;
    destructor Destroy; override;
    procedure AfterConstruction; override;
    procedure EnsurePage(PageIndex:Integer);
    function PrepareNextPage: Boolean;
    procedure Preload(Sender: TObject);
    procedure DetachEffects(Sender: TObject);
    procedure LoadPreferences;
    procedure SavePreferences;
  end;

var
  FrmPreferences: TFrmPreferences;

implementation

uses PlayerDialogs, MainForm, EffectsForm, SettingsCards, PageTransitions, RuntimeComponents, PlayerLanguage, AboutForm, Winapi.ActiveX, Winapi.ShellAPI, LibVLC;

{$R *.dfm}

procedure TFrmPreferences.CreateParams(var Params: TCreateParams);
begin
  inherited;
  // Not WS_EX_COMPOSITED: with it a window maximised out of sight kept whole
  // pages unpainted on the screen. Every change of layout has its own cover.
end;

type TDeferredPageAccess=class(TTabSheet);

procedure SelectStoredChoice(Combo:TPlayerDropList; const Value:string);
begin
  var Index:=Combo.Items.IndexOf(Value);
  if Index<0 then Index:=Combo.Items.Add(Value);
  Combo.ItemIndex:=Index;
end;

procedure TFrmPreferences.AfterConstruction;
begin
  inherited;
  if PlayerIsArabic then BiDiMode := bdRightToLeftReadingOnly;
  Font.Name := PlayerUIFont;
  Font.Quality := fqClearTypeNatural;

  PopupMode := pmExplicit;
  PopupParent := Application.MainForm;
  DisableAlign;
  try
  Constraints.MinWidth := MulDiv(880, CurrentPPI, 96);
  Constraints.MinHeight := MulDiv(640, CurrentPPI, 96);
  ClientWidth := MulDiv(960, CurrentPPI, 96);
  ClientHeight := Max(MulDiv(640, CurrentPPI, 96),
    Min(MulDiv(724, CurrentPPI, 96), Screen.MonitorFromWindow(Application.MainForm.Handle).WorkareaRect.Height - MulDiv(24, CurrentPPI, 96)));
  pnlLeft.Width := MulDiv(262, CurrentPPI, 96);
  if PlayerIsArabic then pnlLeft.Align := alRight;
  FEnterFullscreen:=TPlayerCheckBox.Create(Self);
  FEnterFullscreen.Parent:=grpMouse;
  FEnterFullscreen.Caption:='Enter toggles fullscreen';
  FEnterFullscreen.SetBounds(280,chkWheelVolume.Top,250,24);
  FLanguageLabel := TLabel.Create(Self);
  FLanguageLabel.Parent := grpStartup;
  FLanguageLabel.Caption := Translate('Language');
  FLanguageLabel.SetBounds(cboTheme.Left, MulDiv(92, CurrentPPI, 96), cboTheme.Width, 22);
  FLanguage := TPlayerDropList.Create(Self);
  FLanguage.Name := 'InterfaceLanguage';
  FLanguage.Parent := grpStartup;
  FLanguage.SetBounds(cboTheme.Left, MulDiv(116, CurrentPPI, 96), cboTheme.Width, cboTheme.Height);
  FLanguage.Items.BeginUpdate;
  try
  FLanguage.Items.Add(Translate(PlayerLanguageNames[0]));
  for var I := 1 to High(PlayerLanguageNames) do
    FLanguage.Items.Add(PlayerLanguageNames[I]);
  finally FLanguage.Items.EndUpdate; end;
  for var I := 0 to cboTheme.Items.Count - 1 do
    cboTheme.Items[I] := Translate(cboTheme.Items[I]);
  FPageHeader := TPanel.Create(Self);
  FPageHeader.Parent := pnlMain;
  FPageHeader.Align := alTop;
  FPageHeader.Height := MulDiv(74, CurrentPPI, 96);
  FPageHeader.BevelOuter := bvNone;
  FComponentsButton := TPlayerTextButton.Create(Self);
  btnReset.Caption := 'Reset';
  btnReset.UseGlyph(ugReset);
  btnReset.Parent := FPageHeader;
  // OK and Cancel stand at the end of the page; the list beside it goes down to the edge.
  pnlBottom.HelpKeyword := 'answers';
  pnlBottom.Parent := pnlMain;
  btnApply.Visible := False;
  btnReset.Hint := 'Restore all preferences to their defaults';
  btnReset.ShowHint := True;
  FComponentsButton.Parent := FPageHeader;
  FComponentsButton.UseGlyph(ugPuzzle);
  FComponentsButton.Caption := 'Components';
  FComponentsButton.Hint := 'Manage playback plugins and FFmpeg';
  FComponentsButton.ShowHint := True;
  FComponentsButton.OnClick := OpenComponents;
  tabNetwork.Caption := 'Network and TV';
  FPageLoaded[0]:=True;
  for var Caption in ['Video processing','Audio leveling','Subtitle appearance'] do
  begin
    var Page:=TTabSheet.Create(Self); Page.PageControl:=PageControlPages; Page.Caption:=Caption;
  end;
  FEffectsPage := TTabSheet.Create(Self);
  FEffectsPage.PageControl := PageControlPages;
  FEffectsPage.Caption := 'Effects and synchronization';
  // Both are there from the start and filled later: hiding the tab of a new
  // page would close the page that is being looked at.
  FDockPage := TTabSheet.Create(Self);
  FDockPage.PageControl := PageControlPages;
  FDockPage.Caption := Translate('Control Bar');
  FUpdatePage := TTabSheet.Create(Self);
  FUpdatePage.PageControl := PageControlPages;
  FUpdatePage.Caption := Translate('Updates');
  for var I := 0 to PageControlPages.PageCount - 1 do PageControlPages.Pages[I].TabVisible := False;
  treeCategories.Visible := False;
  FNavigation := TSettingsNavigation.Create(Self);
  FNavigation.Parent := pnlLeft;
  FNavigation.Font.Size := 10;
  FNavigation.OnClick := NavigationClick;
  FNavigation.Title := Translate('Menu');
  FNavigation.Items.BeginUpdate;
  try
  for var I := 0 to FEffectsPage.PageIndex - 1 do
    FNavigation.Items.Add(Translate(PageControlPages.Pages[I].Caption));
  FNavigation.Items.Add(Translate('Equalizer and audio filters'));
  FNavigation.Items.Add(Translate('Picture adjustments'));
  FNavigation.Items.Add(Translate('Audio and subtitle timing'));
  FNavigation.Items.Add(Translate('Control Bar'));
  FNavigation.Items.Add(Translate('Updates'));
  finally FNavigation.Items.EndUpdate; end;
  FNavigation.ItemIndex := 0;
  FNavigationToggle := TModernVectorButton.Create(Self);
  FNavigationToggle.Parent := FNavigation;
  FNavigationToggle.Name := 'SettingsNavigationToggle';
  FNavigationToggle.Caption := '';
  FNavigationToggle.IconKind := ikMenu;
  FNavigationToggle.PremiumIcon := True;
  FNavigationToggle.Hint := Translate('Categories');
  FNavigationToggle.ShowHint := True;
  FNavigationToggle.OnClick := ToggleNavigation;
  TApplicationEvents.Create(Self).OnMessage := NavigationPress;
  PageControlPages.ActivePageIndex := 0;
  lblCategoriesTitle.Visible := False;
  // Make the native page control a stable composited child. During sidebar
  // animation it travels with pnlMain but never resizes dozens of HWNDs.
  PageControlPages.Align := alNone;
  FPageTitle := TLabel.Create(Self);
  FPageTitle.Parent := FPageHeader;
  FPageTitle.SetBounds(MulDiv(22, CurrentPPI, 96), MulDiv(10, CurrentPPI, 96), 500, MulDiv(34, CurrentPPI, 96));
  FPageTitle.Font.Size := 18;
  FPageTitle.Font.Style := [fsBold];
  FPageTitle.Caption := 'General';
  FPageHint := TLabel.Create(Self);
  FPageHint.Parent := FPageHeader;
  FPageHint.SetBounds(MulDiv(23, CurrentPPI, 96), MulDiv(50, CurrentPPI, 96), 600, MulDiv(20, CurrentPPI, 96));
  FPageHint.Caption := 'Window behavior, on-screen messages and mouse controls.';
  OnShow := AttachEffects;
  FPreloader := TTimer.Create(Self);
  FPreloader.Interval := 60;
  FPreloader.OnTimer := Preload;
  if PlayerIsArabic then
  begin
    FPageTitle.AutoSize := False;
    FPageTitle.Alignment := taRightJustify;
    FPageHint.AutoSize := False;
    FPageHint.Alignment := taRightJustify;
  end;
  MakeCard(grpStartup, ugWindow);
  MakeCard(grpOSD, ugInfo);
  MakeCard(grpMouse, ugCursor);
  PageControlPages.OnChange:=PrepareActivePage;
  LoadPagePreferences(0);
  ApplyPlayerAppearance(Self);
  OnResize := LayoutSettings;
  FNavigation.DoubleBuffered := False; // Its own retained backbuffer.
  pnlLeft.DoubleBuffered := False;       // Avoid nested framebuffer copies.
  PageControlPages.DoubleBuffered := False; // Native settings fields paint once.
  pnlMain.DoubleBuffered := False;      // Avoid compositing the full native page on every resize.
  FPageHint.Font.Color := DP_COLOR_MUTED;
  lblCategoriesTitle.Font.Color := DP_COLOR_MUTED;
  finally
    EnableAlign;
  end;
  FReady := True;
  LayoutSettings(nil);
end;

procedure TFrmPreferences.OpenComponents(Sender: TObject);
begin
  ShowRuntimeComponents(Self);
end;

procedure TFrmPreferences.OpenUpdates;
begin
  FNavigation.ItemIndex := FNavigation.Items.Count - 1;
  NavigationClick(FNavigation);

end;

procedure TFrmPreferences.UpdateScheduleChanged(Sender: TObject);
begin
  FUpdateDay.Enabled := FUpdateSchedule.ItemIndex = 2;
  FUpdateHour.Enabled := FUpdateSchedule.ItemIndex in [1..3];
end;

const
  PartGlyphs: array[TComponentPart] of TUiGlyph = (ugWand, ugPlay, ugPuzzle);
  PartTitles: array[TComponentPart] of string = ('Video tools (FFmpeg)', 'YouTube playback', 'Full playback plugins');

procedure TFrmPreferences.BuildUpdatePage;
  function S(Value: Integer): Integer;
  begin Result := MulDiv(Value, CurrentPPI, 96); end;
  function Choice(const Caption: string; X, Y: Integer): TPlayerDropList;
  begin
    var LabelControl := TLabel.Create(Self);
    LabelControl.Parent := FUpdateScheduleGroup;
    LabelControl.Caption := Translate(Caption);
    LabelControl.AutoSize := False;
    if PlayerIsArabic then LabelControl.Alignment := taRightJustify;
    LabelControl.SetBounds(S(X), S(Y), S(225), S(23)); // the cards mirror it
    Result := TPlayerDropList.Create(Self);
    Result.Parent := FUpdateScheduleGroup;
    Result.SetBounds(S(X), S(Y + 25), S(225), S(34));
  end;
begin
  var PanelWidth := Max(S(490), FUpdatePage.ClientWidth - S(36));
  FUpdateScheduleGroup := TGroupBox.Create(Self);
  FUpdateScheduleGroup.Parent := FUpdatePage;
  FUpdateScheduleGroup.Caption := Translate('Update schedule');
  PlaceLocalized(FUpdateScheduleGroup, S(12), S(214), PanelWidth, S(176));
  FUpdateSchedule := Choice('Automatic update checks', 18, 26);
  for var Value in ['On startup', 'Every day', 'Every week', 'Every month', 'Never'] do
    FUpdateSchedule.Items.Add(Translate(Value));
  FUpdateDay := Choice('Day of the week', 254, 26);
  for var Day in ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'] do
    FUpdateDay.Items.Add(Translate(Day));
  FUpdateHour := Choice('Check at (local time)', 18, 100);
  for var Hour := 0 to 23 do FUpdateHour.Items.Add(Format('%.2d:00', [Hour]));
  FUpdateCheckGroup := TGroupBox.Create(Self);
  FUpdateCheckGroup.Parent := FUpdatePage;
  FUpdateCheckGroup.Caption := '';
  PlaceLocalized(FUpdateCheckGroup, S(12), S(14), PanelWidth, S(137));
  var UpdateCard := FUpdateCheckGroup;
  var CheckButton := TPlayerTextButton.Create(Self);
  CheckButton.Parent := UpdateCard;
  CheckButton.Caption := Translate('Check for updates');
  CheckButton.IsAccent := True;
  PlaceLocalized(CheckButton, S(18), S(74), S(216), S(36));
  var Status := TLabel.Create(Self);
  Status.Parent := UpdateCard;
  Status.AutoSize := False;
  Status.WordWrap := True;
  if PlayerIsArabic then Status.Alignment := taRightJustify;
  Status.Caption := Translate('Check for a newer release of VLC Modern.');
  PlaceLocalized(Status, S(18), S(28), PanelWidth - S(36), S(37));
  var ProgressFrame := TModernCardPanel.Create(Self);
  ProgressFrame.Parent := UpdateCard;
  ProgressFrame.CardColor := DP_COLOR_ELEVATED;
  ProgressFrame.BorderColor := DP_COLOR_BORDER;
  ProgressFrame.CornerRadius := 10;
  PlaceLocalized(ProgressFrame, S(250), S(74), Max(S(100), PanelWidth - S(269)), S(36));
  ProgressFrame.Visible := False;
  var Percent := TLabel.Create(Self);
  Percent.Parent := ProgressFrame;
  Percent.AutoSize := False;
  Percent.Alignment := taCenter;
  Percent.Layout := tlCenter;
  Percent.Caption := '0%';
  Percent.SetBounds(ProgressFrame.Width-S(52), 0, S(48), S(36));
  var Track := TShape.Create(Self);
  Track.Parent := ProgressFrame;
  Track.SetBounds(S(12), S(15), Max(1, ProgressFrame.Width-S(68)), S(6));
  Track.Shape := stRoundRect;
  Track.Pen.Style := psClear;
  Track.Brush.Color := DP_COLOR_BORDER;
  Track.Visible := False;
  var Fill := TShape.Create(Self);
  Fill.Parent := ProgressFrame;
  Fill.BoundsRect := Track.BoundsRect;
  Fill.Width := 0;
  Fill.Shape := stRoundRect;
  Fill.Pen.Style := psClear;
  Fill.Brush.Color := DP_COLOR_ACCENT;
  Fill.Visible := False;
  var Updater := TFrmAbout.Create(Self);
  Updater.AttachUpdateControls(Self, CheckButton, Status, Track, Fill, ProgressFrame, Percent);
  FUpdateSchedule.OnChange := UpdateScheduleChanged;
  FUpdateButton := CheckButton;
  FUpdateStatus := Status;
  FUpdateProgress := ProgressFrame;
  FVersion := TVersionPicture.Create(Self);
  FVersion.Parent := UpdateCard;
  Status.Parent := FVersion; // drawn over it
  Status.Transparent := True;
  FVersion.Version := RunningVersionTag.Substring(1);
  var Edition := InstalledEdition;
  if Edition = '' then Edition := Translate('Portable');
  FVersion.Chips := [Edition, 'LibVLC ' + string(AnsiString(libvlc_get_version())).Split([' '])[0], 'Windows 7 ' + #$2013 + ' 11'];
  FNotesButton := TPlayerTextButton.Create(Self);
  FNotesButton.Parent := UpdateCard;
  FNotesButton.Caption := Translate('What is new');
  FNotesButton.OnClick := OpenNotes;
  FPartsGroup := TGroupBox.Create(Self);
  FPartsGroup.Parent := FUpdatePage;
  FPartsGroup.Caption := Translate('Parts of the player');
  FPartsGroup.SetBounds(0, S(500), PanelWidth, S(150));
  for var Part := Low(TComponentPart) to High(TComponentPart) do
  begin
    FParts[Part] := TPartTile.Create(Self);
    FParts[Part].Parent := FPartsGroup;
    FParts[Part].Glyph := PartGlyphs[Part];
    FParts[Part].Title := Translate(PartTitles[Part]);
    FParts[Part].OnClick := OpenComponents;
  end;
  MakeCard(FUpdateScheduleGroup, ugCalendar);
  MakeCard(FUpdateCheckGroup, ugUpdate, True);
  MakeCard(FPartsGroup, ugPuzzle, True);
  FillCard(FUpdateCheckGroup, 140, 170);
  FillCard(FPartsGroup, 160, 210);
  TellParts;
  var Ini := TAppSettings.Create(GetIniPath);
  try
    FUpdateSchedule.ItemIndex := EnsureRange(Ini.ReadInteger('Updates','Schedule',0),0,4);
    FUpdateDay.ItemIndex := EnsureRange(Ini.ReadInteger('Updates','Day',2)-1,0,6);
    FUpdateHour.ItemIndex := EnsureRange(Ini.ReadInteger('Updates','Hour',12),0,23);
    var Last := Ini.ReadDateTime('Updates', 'LastCheck', 0);
    if Last > 1 then Status.Caption := Format(Translate('Last checked: %s'), [FormatDateTime('ddddd  t', Last)]);
  finally Ini.Free; end;
  UpdateScheduleChanged(nil);
  PreparePlayerPageAppearance(FUpdatePage, True);
  LayoutUpdatePage;
end;

procedure TFrmPreferences.LayoutUpdatePage;

  function S(Value: Integer): Integer;
  begin Result := MulDiv(Value, CurrentPPI, 96); end;

begin
  if FUpdateCheckGroup = nil then Exit;
  ArrangeCards(FUpdatePage, PlayerIsArabic, ClientWidth - MulDiv(262, CurrentPPI, 96));
  var Wide := FUpdateCheckGroup.ClientWidth;
  var Tall := FUpdateCheckGroup.ClientHeight;
  var Side := Max(FUpdateButton.NeededWidth, FNotesButton.NeededWidth) + S(28);
  PlaceLocalized(FVersion, S(16), S(12), Wide - Side - S(48), Tall - S(24));
  PlaceLocalized(FUpdateStatus, S(106), FVersion.Height div 2 + S(22), FVersion.Width - S(106), S(36));
  PlaceLocalized(FUpdateButton, Wide - S(18) - Side, Tall div 2 - S(39), Side, S(34));
  PlaceLocalized(FNotesButton, Wide - S(18) - Side, Tall div 2 + S(5), Side, S(34));
  PlaceLocalized(FUpdateProgress, Wide - S(18) - Side, Tall div 2 + S(5), Side, S(34));
  FUpdateProgress.BringToFront;
  var Tile := (Wide - S(32) - 2 * S(10)) div 3;
  for var Part := Low(TComponentPart) to High(TComponentPart) do
    PlaceLocalized(FParts[Part], S(16) + (2 - Ord(Part)) * (Tile + S(10)), S(44), Tile, FPartsGroup.ClientHeight - S(60));
end;

const
  DockLabels: array[0..7] of string = ('Bar Layout', 'Icon Style', 'Button Shape',
    'Button Background', 'Button Frame', 'Play Button', 'Icon Size', 'Icon Color');

procedure TFrmPreferences.OpenControlBar;
begin
  FNavigation.ItemIndex := FNavigation.Items.Count - 2;
  NavigationClick(FNavigation);
end;

procedure TFrmPreferences.BuildControlBarPage;

  function Group(const Caption: string; Top, Height: Integer): TGroupBox;
  begin
    Result := TGroupBox.Create(Self);
    Result.Parent := FDockPage;
    Result.Caption := Translate(Caption);
    Result.SetBounds(MulDiv(12, CurrentPPI, 96), MulDiv(Top, CurrentPPI, 96), 400, MulDiv(Height, CurrentPPI, 96));
  end;

begin
  FDockPreviewGroup := Group('Preview', 14, 116);
  FDockGroup := Group('Buttons and icons', 146, 312);
  if Assigned(FrmMain) then FrmMain.CreateDockSample(FDockPreviewGroup);
  for var I := 0 to High(DockLabels) do
  begin
    FDockLabels[I] := TLabel.Create(Self);
    FDockLabels[I].Parent := FDockGroup;
    FDockLabels[I].AutoSize := False;
    FDockLabels[I].Caption := Translate(DockLabels[I]);
    if PlayerIsArabic then FDockLabels[I].Alignment := taRightJustify;
    FDockChoices[I] := TPlayerDropList.Create(Self);
    FDockChoices[I].Parent := FDockGroup;
    FDockChoices[I].Name := 'ControlBarChoice' + IntToStr(I);
    FDockChoices[I].OnChange := ControlBarChanged;
    var Choices: TArray<string>;
    case I of
      0: begin Choices := []; for var Name in DockStyleNames do Choices := Choices + [Name]; end;
      1: begin
           Choices := ['Modern'];
           for var Family in IconFamilyNames do Choices := Choices + [Family];
         end;
      2: Choices := ['Original', 'Circle', 'Rounded', 'Square'];
      3: Choices := ['On hover', 'Always', 'No background'];
      4: Choices := ['No frame', 'Thin frame'];
      5: Choices := ['Filled', 'Tinted', 'Outlined', 'Plain'];
      6: Choices := ['Small', 'Normal', 'Large'];
      7: Choices := ['Text Color', 'Accent Color'];
    end;
    for var Name in Choices do FDockChoices[I].Items.Add(Translate(Name));
  end;
  MakeCard(FDockPreviewGroup, ugPlay, True);
  MakeCard(FDockGroup, ugOptions);
  // Names above their lists, for the card layout to find.
  for var I := 0 to High(FDockChoices) do
  begin
    FDockLabels[I].SetBounds((I mod 2) * 200, (I div 2) * MulDiv(80, CurrentPPI, 96), 100, 20);
    FDockChoices[I].SetBounds((I mod 2) * 200, (I div 2) * MulDiv(80, CurrentPPI, 96) + 24, 100, 34);
  end;
  LayoutControlBarPage;
  PreparePlayerPageAppearance(FDockPage, True);
  SyncControlBar;
  LayoutControlBarPage;
end;

procedure TFrmPreferences.LayoutControlBarPage;

  function S(Value: Integer): Integer;
  begin Result := MulDiv(Value, CurrentPPI, 96); end;

begin
  if FDockGroup = nil then Exit;
  // Room for the tallest bar: the page stays still when another one is chosen.
  var Tallest := 0;
  for var High in DockStyleHeights do Tallest := Max(Tallest, High - 12);
  FDockPreviewGroup.Height := S(44 + Tallest + 16);
  ArrangeCards(FDockPage, PlayerIsArabic, ClientWidth - MulDiv(262, CurrentPPI, 96));
  if Assigned(FrmMain) then
    FrmMain.LayoutDockSample(Rect(S(18), S(44), FDockPreviewGroup.ClientWidth - S(18), FDockPreviewGroup.ClientHeight - S(16)));
end;

procedure TFrmPreferences.SyncControlBar;
begin
  if (FDockGroup = nil) or not Assigned(FrmMain) then Exit;
  FDockSyncing := True;
  try
    FDockChoices[0].ItemIndex := Ord(FrmMain.DockStyle);
    FDockChoices[1].ItemIndex := Ord(DockLook.Icons);
    FDockChoices[2].ItemIndex := Ord(DockLook.Shape);
    FDockChoices[3].ItemIndex := Ord(DockLook.Back);
    FDockChoices[4].ItemIndex := Ord(DockLook.Frame);
    FDockChoices[5].ItemIndex := Ord(DockLook.Play);
    FDockChoices[6].ItemIndex := DockLook.IconSize;
    FDockChoices[7].ItemIndex := Ord(DockLook.AccentIcons);
  finally FDockSyncing := False; end;
end;

// Shown at once in the sample and in the player behind; kept only on Save.
procedure TFrmPreferences.ControlBarChanged(Sender: TObject);
begin
  if not FDockSyncing then ApplyControlBar(False);
end;

procedure TFrmPreferences.ApplyControlBar(Save: Boolean);
var Look: TDockLook;
begin
  if not Assigned(FrmMain) then Exit;
  for var Choice in FDockChoices do if Choice.ItemIndex < 0 then Exit;
  Look.Icons := TDockIcons(FDockChoices[1].ItemIndex);
  Look.Shape := TDockShape(FDockChoices[2].ItemIndex);
  Look.Back := TDockBack(FDockChoices[3].ItemIndex);
  Look.Frame := FDockChoices[4].ItemIndex = 1;
  Look.Play := TDockPlay(FDockChoices[5].ItemIndex);
  Look.IconSize := FDockChoices[6].ItemIndex;
  Look.AccentIcons := FDockChoices[7].ItemIndex = 1;
  FrmMain.SetDockLook(TDockStyle(FDockChoices[0].ItemIndex), Look, Save);
  LayoutControlBarPage;
end;

procedure TFrmPreferences.NavigationClick(Sender: TObject);
const Hints: array[0..13] of string = (
  'Window behavior, on-screen messages and mouse controls.',
  'Skipping, resuming and what happens at the end.',
  'Shape of the picture, decoding and output.',
  'Speakers, volume and the language of the sound.',
  'Subtitle fonts, language, placement and tracks.',
  'Smooth streams, live TV and sharing.',
  'File types and the right-click menu of Windows.',
  'Sharpness, noise, grain and orientation, with a preview.',
  'Keep loudness even and make listening easier.',
  'Text colors, outlines and dual subtitles.',
  'Shape the sound with equalization and audio filters.',
  'Adjust the picture to suit your display.',
  'Keep audio and subtitles in time with the video.',
  'Choose the icons, shape and style of the buttons under the video.');
var Started, Finished, Frequency: Int64;
begin
  var PreviousPage := PageControlPages.ActivePage;
  // Everything is put in its place first and shown in one step; a page that
  // moved or filled up on the screen looked like a shake.
  if FNavigation.ItemIndex < 0 then Exit;
  var Hold := Showing and pnlMain.HandleAllocated;
  if Hold then SendMessage(pnlMain.Handle, WM_SETREDRAW, 0, 0);
  var TimingLog := GetEnvironmentVariable('VLC_PREFERENCES_TIMING_LOG');
  if TimingLog <> '' then QueryPerformanceCounter(Started);
  try
    EnsurePage(FNavigation.ItemIndex);
    if (FNavigation.ItemIndex in [3,4]) and Assigned(FAdvanced) then FAdvanced.QueueRefresh;
    FPageTitle.Caption := FNavigation.Items[FNavigation.ItemIndex];
    FitTitle;
    if FNavigation.ItemIndex <= High(Hints) then FPageHint.Caption := Translate(Hints[FNavigation.ItemIndex]);
    if FNavigation.ItemIndex = FNavigation.Items.Count - 1 then
    begin
      if FUpdateScheduleGroup = nil then BuildUpdatePage;
      FPageHint.Caption := Translate('Check for new versions and choose when to check automatically.');
      PageControlPages.ActivePageIndex := FUpdatePage.PageIndex;
    end
    else if FNavigation.ItemIndex = FNavigation.Items.Count - 2 then
    begin
      if FDockGroup = nil then BuildControlBarPage;
      PageControlPages.ActivePageIndex := FDockPage.PageIndex;
    end
    else if FNavigation.ItemIndex < FEffectsPage.PageIndex then PageControlPages.ActivePageIndex := FNavigation.ItemIndex
    else
    begin
      AttachEffects(nil);
      PageControlPages.ActivePageIndex := FEffectsPage.PageIndex;
      if Assigned(FrmEffects) then
      begin
        var EffectIndex := FNavigation.ItemIndex - FEffectsPage.PageIndex;
        SelectPageAnimated(FrmEffects.PageControl1, EffectIndex);
      end;
    end;
    // Setting ActivePageIndex in code raises no OnChange: size the page now, or
    // it keeps the width it had before the sidebar was collapsed or expanded.
    if PageControlPages.ActivePage <> PreviousPage then
    begin
      PageControlPages.Realign;
      PrepareActivePage(nil);
    end;
  finally
    if Hold then
    begin
      SendMessage(pnlMain.Handle, WM_SETREDRAW, 1, 0);
      RedrawWindow(pnlMain.Handle, nil, 0, RDW_INVALIDATE or RDW_ERASE or RDW_ALLCHILDREN or RDW_UPDATENOW);
    end;
  end;
  if TimingLog <> '' then
  begin
    RedrawWindow(PageControlPages.Handle, nil, 0, RDW_UPDATENOW or RDW_ALLCHILDREN);
    Winapi.Dwmapi.DwmFlush;
    QueryPerformanceCounter(Finished);
    QueryPerformanceFrequency(Frequency);
    System.IOUtils.TFile.AppendAllText(TimingLog,
      Format('%s to composed page: %.2f ms', [FPageTitle.Caption,
        (Finished - Started) * 1000.0 / Frequency]) + sLineBreak);
  end;
end;

// The rail and the page beside it move as one: in every step the page is as wide
// as the rail leaves it. The first frame is what was there, the last one what
// stays, so nothing jumps at either end. Pressed again on the way, it turns.
procedure TFrmPreferences.ToggleNavigation(Sender: TObject);
begin
  if (FNavMotion <> nil) and FNavMotion.Turn(not FNavMotion.Forward) then Exit;
  EndNavigation;
  var OldWidth := pnlLeft.Width;
  var NewWidth := MulDiv(262, CurrentPPI, 96);
  if not FNavigationCollapsed then NewWidth := MulDiv(66, CurrentPPI, 96);
  var Motion := TShiftMotion.Create;
  FNavMotion := Motion;
  FNavWidth := OldWidth;
  var Corner := ClientToScreen(Point(0, 0));
  FNavPlace := Bounds(Corner.X, Corner.Y, ClientWidth, ClientHeight);
  // Only what moves is covered: the round corners of the window are not.
  var Body := Rect(Min(pnlLeft.Left, pnlMain.Left), pnlLeft.Top,
    Max(pnlLeft.BoundsRect.Right, pnlMain.BoundsRect.Right), pnlLeft.BoundsRect.Bottom);
  var Moving := Showing and ScreenMotionAllowed and
    Motion.Cover(Bounds(Corner.X + Body.Left, Corner.Y + Body.Top, Body.Width, Body.Height), Handle, Body.Left, Body.Top);
  if Moving then FNavReflow := TPageReflow.Create(Self, pnlMain, Body);
  ArrangeNavigation(not FNavigationCollapsed, NewWidth);
  if not Moving then begin FreeAndNil(FNavMotion); Exit; end;
  var Reflow := FNavReflow;
  Reflow.Settle;
  RedrawWindow(Handle, nil, 0, RDW_UPDATENOW or RDW_ALLCHILDREN);
  Motion.Take(Handle, -Body.Left, -Body.Top, ClientWidth, ClientHeight);
  var Rail := pnlLeft.BoundsRect;
  Rail.Offset(-Body.Left, -Body.Top);
  var RTL := pnlLeft.Align = alRight;
  var Nav := FNavigation.BoundsRect;
  var Margin := pnlLeft.ClientWidth - Nav.Width;
  var Toggle := FNavigationToggle.BoundsRect;
  Body.Offset(-Body.Left, -Body.Top);
  Motion.Drive(380,
    procedure(DC: HDC; P: Single)
    begin
      if P >= 1 then begin BitBlt(DC, 0, 0, Body.Width, Body.Height, Motion.After, 0, 0, SRCCOPY); Exit; end;
      if P <= 0 then begin BitBlt(DC, 0, 0, Body.Width, Body.Height, Motion.Before, 0, 0, SRCCOPY); Exit; end;
      var W := Round(OldWidth + (NewWidth - OldWidth) * P);
      var Brush := CreateSolidBrush(ColorToRGB(DP_COLOR_SURFACE));
      FillRect(DC, Body, Brush);
      DeleteObject(Brush);
      Reflow.Draw(DC, Motion.Before, Motion.After, P);
      FNavigation.Render(W - Margin, Nav.Height);
      var X := Nav.Left;
      if RTL then X := Body.Right - W + Nav.Left;
      BitBlt(DC, X, Rail.Top + Nav.Top, W - Margin, Nav.Height, FNavigation.Picture.Canvas.Handle, 0, 0, SRCCOPY);
      // The menu button keeps its place in the rail.
      BitBlt(DC, Rail.Left + Nav.Left + Toggle.Left, Rail.Top + Nav.Top + Toggle.Top, Toggle.Width, Toggle.Height, Motion.After,
        Rail.Left + Nav.Left + Toggle.Left, Rail.Top + Nav.Top + Toggle.Top, SRCCOPY);
    end, Handle, WM_NAVIGATIONSTEP);
end;

procedure TFrmPreferences.ArrangeNavigation(Collapsed: Boolean; Width: Integer);
begin
  FNavigationCollapsed := Collapsed;
  pnlLeft.Width := Width;
  FNavigation.Compact := Collapsed;
  LayoutSettings(nil);
end;

procedure TFrmPreferences.NavigationStep(var Msg: TMessage);
begin
  if FNavMotion = nil then Exit;
  var Corner := ClientToScreen(Point(0, 0));
  // The picture cannot follow a window that is moved or closed.
  if FNavMotion.Step or not Showing or (FNavPlace <> Bounds(Corner.X, Corner.Y, ClientWidth, ClientHeight)) then EndNavigation;
end;

procedure TFrmPreferences.EndNavigation;
begin
  if FNavMotion = nil then Exit;
  var Motion := FNavMotion;
  FNavMotion := nil;
  if not Motion.Forward then
  begin
    // Back where it began: the window follows under the last picture.
    ArrangeNavigation(not FNavigationCollapsed, FNavWidth);
    if Showing then RedrawWindow(Handle, nil, 0, RDW_UPDATENOW or RDW_ALLCHILDREN);
  end;
  Motion.Free;
  FreeAndNil(FNavReflow);
  FNavigation.Invalidate;
end;

// Something else is pressed while the side moves: it arrives first, so what is
// pressed is what is seen.
procedure TFrmPreferences.NavigationPress(var Msg: TMsg; var Handled: Boolean);
begin
  if FNavMotion = nil then Exit;
  case Msg.message of
    WM_LBUTTONDOWN, WM_LBUTTONDBLCLK:
      if (Msg.hwnd = FNavigation.Handle) and
        FNavigationToggle.BoundsRect.Contains(Point(SmallInt(LoWord(Msg.lParam)), SmallInt(HiWord(Msg.lParam)))) then Exit;
    WM_RBUTTONDOWN, WM_RBUTTONDBLCLK, WM_MBUTTONDOWN, WM_MBUTTONDBLCLK, WM_XBUTTONDOWN, WM_MOUSEWHEEL,
    WM_NCLBUTTONDOWN, WM_NCRBUTTONDOWN, WM_KEYDOWN, WM_SYSKEYDOWN: ;
  else Exit;
  end;
  var Place := Point(SmallInt(LoWord(Msg.lParam)), SmallInt(HiWord(Msg.lParam)));
  Winapi.Windows.ClientToScreen(Msg.hwnd, Place);
  FNavMotion.Arrive;
  var Returned := not FNavMotion.Forward;
  EndNavigation;
  if not Returned or (Msg.message < WM_MOUSEFIRST) or (Msg.message = WM_MOUSEWHEEL) then Exit;
  // The layout under the pointer is another one now.
  var Target := WindowFromPoint(Place);
  var At := Place;
  if (Target = 0) or (GetWindowThreadProcessId(Target, nil) <> GetCurrentThreadId) or
    not Winapi.Windows.ScreenToClient(Target, At) then begin Handled := True; Exit; end;
  Msg.hwnd := Target;
  Msg.lParam := MakeLParam(Word(At.X), Word(At.Y));
end;

procedure TFrmPreferences.LayoutNavigation;
begin
  var Gap := MulDiv(12, CurrentPPI, 96);
  if Assigned(FNavigation) then
  begin
    var HeaderHeight := MulDiv(33, CurrentPPI, 96);
    var ToggleTop := Gap - Gap div 2;
    // Above the icons, whose column never moves.
    var ToggleLeft := MulDiv(27, CurrentPPI, 96) - HeaderHeight div 2;
    if PlayerIsArabic then ToggleLeft := pnlLeft.ClientWidth - Gap - ToggleLeft - HeaderHeight;
    if (FNavigationToggle.Left <> ToggleLeft) or (FNavigationToggle.Top <> ToggleTop) or
       (FNavigationToggle.Width <> HeaderHeight) or (FNavigationToggle.Height <> HeaderHeight) then
      FNavigationToggle.SetBounds(ToggleLeft, ToggleTop, HeaderHeight, HeaderHeight);
    var NavLeft := Gap div 2;
    var NavTop := Gap div 2;
    var NavWidth := Max(1, pnlLeft.ClientWidth - Gap);
    var NavHeight := Max(1, pnlLeft.ClientHeight - Gap - NavTop);
    if (FNavigation.Left <> NavLeft) or (FNavigation.Top <> NavTop) or
       (FNavigation.Width <> NavWidth) or (FNavigation.Height <> NavHeight) then
      FNavigation.SetBounds(NavLeft, NavTop, NavWidth, NavHeight);
  end;
end;

// A long name of a page is written smaller rather than under the buttons.
procedure TFrmPreferences.FitTitle;
begin
  if (FPageTitle = nil) or (FComponentsButton = nil) then Exit;
  var Room := Min(btnReset.Left, FComponentsButton.Left) - MulDiv(32, CurrentPPI, 96);
  if PlayerIsArabic then
    Room := FPageHeader.ClientWidth - Max(btnReset.Left + btnReset.Width, FComponentsButton.Left + FComponentsButton.Width) - MulDiv(32, CurrentPPI, 96);
  var Size := 18;
  Canvas.Font.Assign(FPageTitle.Font);
  Canvas.Font.Size := Size;
  while (Size > 11) and (Canvas.TextWidth(FPageTitle.Caption) > Room) do
  begin
    Dec(Size);
    Canvas.Font.Size := Size;
  end;
  if FPageTitle.Font.Size <> Size then FPageTitle.Font.Size := Size;
  if not PlayerIsArabic then
  begin
    FPageTitle.EllipsisPosition := epEndEllipsis;
    FPageTitle.AutoSize := Canvas.TextWidth(FPageTitle.Caption) <= Room;
    if not FPageTitle.AutoSize then FPageTitle.Width := Room;
  end;
  // It stays on the line of the buttons.
  var Y := MulDiv(10, CurrentPPI, 96) + (18 - Size) * CurrentPPI div 120;
  if FPageTitle.Top <> Y then FPageTitle.Top := Y;
end;

procedure TFrmPreferences.LayoutSettings(Sender: TObject);
var W, H, Gap: Integer;
begin
  if FLayoutBusy or not FReady then Exit;
  FLayoutBusy:=True;
  var ActiveOnly := Sender = PageControlPages;
  if not ActiveOnly then DisableAlign;
  try
  H := MulDiv(AnswerHeight, CurrentPPI, 96);
  Gap := MulDiv(12, CurrentPPI, 96);
  if not ActiveOnly then
  begin
    if pnlBottom.Height <> H + Gap + Gap div 2 then pnlBottom.Height := H + Gap + Gap div 2;
    var Air := MulDiv(23, CurrentPPI, 96); // where the cards of a page begin
    W := MulDiv(AnswerWidth([btnCancel, btnSave]), CurrentPPI, 96);
    PlaceLocalized(btnSave, pnlBottom.ClientWidth - Air - W, Gap div 2, W, H);
    PlaceLocalized(btnCancel, pnlBottom.ClientWidth - Air - 2 * W - MulDiv(AnswerGap, CurrentPPI, 96), Gap div 2, W, H);
    var Tool := MulDiv(34, CurrentPPI, 96);
    var X := FPageHeader.ClientWidth - Air;
    for var Button in TArray<TPlayerTextButton>.Create(FComponentsButton, btnReset) do
    begin
      W := Button.NeededWidth + MulDiv(14, CurrentPPI, 96);
      Dec(X, W);
      PlaceLocalized(Button, X, MulDiv(10, CurrentPPI, 96), W, Tool);
      Dec(X, MulDiv(8, CurrentPPI, 96));
    end;
    FitTitle;
  end;
  // Maintain a single continuous geometry for the native page. A13 kept
  // PageControlPages at the expanded width during the entire rail tween and
  // resized it by ~245px on the final frame. The page is a single HWND; its
  // active GroupBoxes and their existing interactive children follow below.
  // Geometry is calculated from the actual, already-interpolated pnlMain width.
  var PageH := Max(1, pnlMain.ClientHeight - FPageHeader.Height - pnlBottom.Height);
  var PageW := Max(1, pnlMain.ClientWidth);
  if (PageControlPages.Top <> FPageHeader.Height) or
     (PageControlPages.Width <> PageW) or (PageControlPages.Height <> PageH) then
    PageControlPages.SetBounds(0, FPageHeader.Height, PageW, PageH);
  if PlayerIsArabic then
  begin
    var HeaderWidth := Max(0, FPageHeader.ClientWidth - Gap * 4);
    if FPageTitle.Width <> HeaderWidth then FPageTitle.Width := HeaderWidth;
    if FPageHint.Width <> HeaderWidth then FPageHint.Width := HeaderWidth;
  end;
  LayoutNavigation;
  if Assigned(FPageTitle) and Assigned(FPageHint) then
  begin
    // Fixed Cairo header: moving two VCL labels each frame created visible
    // text flicker. The content page itself performs the short entrance.
    var TitleLeft := MulDiv(22,CurrentPPI,96);
    var HintLeft := MulDiv(23,CurrentPPI,96);
    if FPageTitle.Left <> TitleLeft then FPageTitle.Left := TitleLeft;
    if FPageHint.Left <> HintLeft then FPageHint.Left := HintLeft;
  end;
  // Only the page on the screen; the others follow when they are opened.
  var Page := PageControlPages.ActivePage;
  if Page = FUpdatePage then LayoutUpdatePage
  else if Page = FDockPage then LayoutControlBarPage
  else if Page = tabAssociations then LayoutAssociations
  else if (Page <> nil) and (Page <> FEffectsPage) then ArrangeCards(Page, PlayerIsArabic, ClientWidth - MulDiv(262, CurrentPPI, 96));
  finally
    if not ActiveOnly then EnableAlign;
    FLayoutBusy := False;
  end;
end;

destructor TFrmPreferences.Destroy;
begin
  FreeAndNil(FNavMotion);
  FreeAndNil(FNavReflow);
  OnResize:=nil; OnShow:=nil; OnHide:=nil;
  DetachEffects(nil);
  inherited;
end;

procedure TFrmPreferences.AttachEffects(Sender: TObject);
begin
  if not Showing or (FNavigation = nil) or (FEffectsPage = nil) or
     (FNavigation.ItemIndex < FEffectsPage.PageIndex) then Exit;
  PrepareEffects;
  FrmEffects.SyncSyncTab; // delays may have been changed by the keys since
  FrmEffects.Show;
end;

procedure TFrmPreferences.PrepareEffects;
begin
  if FEffectsPage = nil then Exit;
  if not Assigned(FrmEffects) then FrmEffects := TFrmEffects.CreateForEmbedding(FrmMain);
  if FrmEffects.Parent = FEffectsPage then Exit;
  FEffectsBounds := FrmEffects.BoundsRect;
  FEffectsBorder := FrmEffects.BorderStyle;
  FEffectsMinWidth:=FrmEffects.Constraints.MinWidth; FEffectsMinHeight:=FrmEffects.Constraints.MinHeight;
  FrmEffects.Hide;
  var Resize := FrmEffects.OnResize;
  FrmEffects.OnResize := nil;
  try
    FrmEffects.Constraints.MinWidth := 0;
    FrmEffects.Constraints.MinHeight := 0;
    FrmEffects.BorderStyle := bsNone;
    FrmEffects.Parent := FEffectsPage;
    FrmEffects.Align := alClient;
    ApplyPlayerAppearance(FrmEffects);
  finally
    FrmEffects.OnResize := Resize;
  end;
  if Assigned(Resize) then Resize(FrmEffects);
end;

procedure TFrmPreferences.DetachEffects(Sender: TObject);
begin
  if not Assigned(FEffectsPage) or not Assigned(FrmEffects) or (FrmEffects.Parent <> FEffectsPage) then Exit;
  FrmEffects.Hide;
  FrmEffects.Parent := nil;
  FrmEffects.Align := alNone;
  FrmEffects.BorderStyle := FEffectsBorder;
  FrmEffects.Constraints.MinWidth:=FEffectsMinWidth; FrmEffects.Constraints.MinHeight:=FEffectsMinHeight;
  FrmEffects.BoundsRect := FEffectsBounds;
end;

function TFrmPreferences.GetIniPath: string;
begin
  Result := ExtractFilePath(ParamStr(0)) + 'VLCModern.ini';
end;

const
  SkipTimes: array[0..5] of Integer = (0, 30, 60, 90, 120, 180); // seconds; 0 = off

procedure SelectSkip(Combo: TPlayerDropList; On_: Boolean; Seconds: Integer);
begin
  Combo.ItemIndex := 0;
  if not On_ then Exit;
  for var I := 1 to High(SkipTimes) do if SkipTimes[I] = Seconds then Combo.ItemIndex := I;
  if Combo.ItemIndex > 0 then Exit;
  // A time of its own, set elsewhere, stays as it is.
  while Combo.Items.Count > Length(SkipTimes) do Combo.Items.Delete(Combo.Items.Count - 1);
  Combo.ItemIndex := Combo.Items.AddObject(ShortTime(Seconds * 1000), TObject(NativeInt(Seconds)));
end;

function SkipSeconds(Combo: TPlayerDropList): Integer;
begin
  if Combo.ItemIndex > High(SkipTimes) then Exit(Integer(NativeInt(Combo.Items.Objects[Combo.ItemIndex])));
  Result := SkipTimes[Max(0, Combo.ItemIndex)];
end;

procedure TFrmPreferences.DressPage(Index: Integer);
var Device: TDisplayDevice;
begin
  case Index of
    1:
      begin
        MakeCard(grpSpeedJump, ugJump);
        MakeCard(grpPlaybackGen, ugHistory);
        MakeCard(grpSeries, ugFilm);
        FJumps := TJumpPicture.Create(Self);
        ShowInCard(grpSpeedJump, FJumps, False, 112, 230);
        PairCard(grpPlaybackGen);
        PairCard(grpSeries);
        for var Combo in [cboJumpShort, cboJumpMedium, cboJumpLong] do Combo.OnChange := ShowJumps;
        for var Combo in [cboSkipOpening, cboSkipEnding] do
          for var I := 1 to High(SkipTimes) do Combo.Items[I] := ShortTime(SkipTimes[I] * 1000);
      end;
    2:
      begin
        MakeCard(grpFraming, ugCrop);
        MakeCard(grpHardware, ugChip);
        MakeCard(grpVideoOut, ugScreen);
        PairCard(grpHardware);
        PairCard(grpVideoOut);
        // Which card does the work.
        FillChar(Device, SizeOf(Device), 0);
        Device.cb := SizeOf(Device);
        if EnumDisplayDevices(nil, 0, Device, 0) then
        begin
          var Name := TLabel.Create(Self);
          Name.Parent := grpHardware;
          Name.Caption := string(Device.DeviceString);
          Name.HelpKeyword := 'quiet';
        end;
      end;
    3:
      begin
        MakeCard(grpAudioOut, ugAudio);
        MakeCard(grpVolumeDef, ugEqualizer);
        MakeCard(grpTracks, ugMusic);
        FSpeakers := TSpeakerPicture.Create(Self);
        ShowInCard(grpAudioOut, FSpeakers, True, 172, 280);
        PairCard(grpVolumeDef);
        PairCard(grpTracks);
        cboChannels.OnChange := ShowSpeakers;
        chkRememberVolume.OnClick := ShowVolume;
      end;
    5:
      begin
        MakeCard(grpStreamBuffer, ugDatabase);
        MakeCard(grpLiveTV, ugTV);
        MakeCard(grpUserAgent, ugGlobe);
        MakeCard(grpServices, ugPeople);
        FBuffer := TBufferBoard.Create(Self);
        ShowInCard(grpStreamBuffer, FBuffer, False, 176, 250);
        PairCard(grpLiveTV);
        PairCard(grpUserAgent);
      end;
  end;
end;

procedure TFrmPreferences.ShowJumps(Sender: TObject);
const
  Short: array[0..2] of Integer = (3, 5, 10);
  Medium: array[0..2] of Integer = (10, 30, 60);
  Long: array[0..2] of Integer = (30, 60, 300);
begin
  FJumps.Steps[0] := Short[EnsureRange(cboJumpShort.ItemIndex, 0, 2)];
  FJumps.Steps[1] := Medium[EnsureRange(cboJumpMedium.ItemIndex, 0, 2)];
  FJumps.Steps[2] := Long[EnsureRange(cboJumpLong.ItemIndex, 0, 2)];
  FJumps.Invalidate;
end;

procedure TFrmPreferences.ShowSpeakers(Sender: TObject);
begin
  FSpeakers.Mode := Max(0, cboChannels.ItemIndex);
  FSpeakers.Invalidate;
end;

// The slider counts only when the last volume is not kept.
procedure TFrmPreferences.ShowVolume(Sender: TObject);
begin
  tbDefaultVol.Enabled := not chkRememberVolume.Checked;
  if tbDefaultVol.Enabled then lblDefVolVal.Font.Color := DP_COLOR_TEXT
  else lblDefVolVal.Font.Color := DP_COLOR_MUTED;
end;

procedure TFrmPreferences.EnsurePage(PageIndex:Integer);
var Resource:TResourceStream; Binary:TMemoryStream; Reader:TReader; Store:TAppSettings;
begin
  if (PageIndex>=1) and (PageIndex<=6) and not FPageLoaded[PageIndex] then
  begin
    var Page:=PageControlPages.Pages[PageIndex];
    Resource:=TResourceStream.Create(HInstance,'PREF_'+UpperCase(Page.Name),RT_RCDATA);
    Binary:=TMemoryStream.Create;
    try
      ObjectTextToBinary(Resource,Binary); Binary.Position:=0;
      Reader:=TReader.Create(Binary,4096);
      try
        Reader.Root:=Self; Reader.Owner:=Self; Reader.Parent:=PageControlPages;
        Reader.BeginReferences;
        try Reader.ReadSignature; Reader.ReadComponent(Page); Reader.FixupReferences;
        finally Reader.EndReferences; end;
      finally Reader.Free; end;
    finally Binary.Free; Resource.Free; end;
    // Streamed fragments contain 96-DPI design coordinates. Their parent page
    // already has the monitor PPI, so VCL does not scale these late children.
    TDeferredPageAccess(Page).ScaleControls(CurrentPPI,96);
    if (PageIndex = 5) and PlayerIsArabic then
      chkKeepIPTVOpen.Caption := 'إبقاء نافذة IPTV مفتوحة أثناء التشغيل';
    FPageLoaded[PageIndex]:=True;
    case PageIndex of
      1, 2, 3, 5: DressPage(PageIndex);
      4: MakeCard(grpSubStyle, ugText);
      6: BuildAssociations;
    end;
    LoadPagePreferences(PageIndex);
    if not FPreparingAdvanced then
    begin
      LocalizeControls(Page);
      PreparePlayerPageAppearance(Page, True);
      // These wait for the rest of their cards, which is made below.
      if not (PageIndex in [2, 3, 4]) then LayoutSettings(nil);
    end;
  end;
  if (PageIndex in [2,3,4,7,8,9]) and (FAdvanced=nil) and not FPreparingAdvanced then
  begin
    FPreparingAdvanced:=True;
    try
      EnsurePage(2); EnsurePage(3); EnsurePage(4);
      FAdvanced:=TAdvancedSettings.CreatePages(Self,tabVideo,tabAudio,tabSubtitles,
        PageControlPages.Pages[7], PageControlPages.Pages[8], PageControlPages.Pages[9]);
      Store:=TAppSettings.Create(GetIniPath);
      try FAdvanced.Load(Store); finally Store.Free; end;
      for var I := 2 to 9 do
      begin
        LocalizeControls(PageControlPages.Pages[I]);
        PreparePlayerPageAppearance(PageControlPages.Pages[I], True);
      end;
      LayoutSettings(nil);
    finally FPreparingAdvanced:=False; end;
  end;
end;

function TFrmPreferences.PrepareNextPage: Boolean;
const
  WarmPages: array[0..8] of Integer = (2, 3, 4, 7, 8, 9, 1, 5, 6);
  procedure PrepareHandles(Parent: TWinControl);
  begin
    Parent.HandleNeeded;
    for var I := 0 to Parent.ControlCount - 1 do
      if Parent.Controls[I] is TWinControl then
        PrepareHandles(TWinControl(Parent.Controls[I]));
  end;
begin
  if FPreloadStep = 0 then
  begin
    PrepareEffects;
    Inc(FPreloadStep);
    Exit(True);
  end;
  if FPreloadStep <= Length(WarmPages) then
  begin
    var Page := WarmPages[FPreloadStep - 1];
    EnsurePage(Page);
    PrepareHandles(PageControlPages.Pages[Page]);
    Inc(FPreloadStep);
  end;
  Result := FPreloadStep <= Length(WarmPages);
  if Result then Exit;
  if FDockGroup = nil then BuildControlBarPage;
  if FUpdateScheduleGroup = nil then BuildUpdatePage;
end;

// The pages are built one by one while nothing is pressed or moved, so the
// first visit to each is as quick as the next.
procedure TFrmPreferences.Preload(Sender: TObject);
var Last: TLastInputInfo;
begin
  if not Showing or not IsWindowEnabled(Handle) then Exit;
  Last.cbSize := SizeOf(Last);
  if GetLastInputInfo(Last) and (GetTickCount - Last.dwTime < 200) then Exit;
  if not PrepareNextPage then FPreloader.Enabled := False;
end;

procedure TFrmPreferences.PrepareActivePage(Sender:TObject);
begin
  EnsurePage(PageControlPages.ActivePageIndex);
  LayoutSettings(PageControlPages);
end;

procedure TFrmPreferences.LoadPreferences;
begin
  LoadPagePreferences(-1);
  if Assigned(FAdvanced) then begin
    var Store:=TAppSettings.Create(GetIniPath);
    try FAdvanced.Load(Store); finally Store.Free; end;
  end;
end;

procedure TFrmPreferences.FormCreate(Sender: TObject);
begin
  DoubleBuffered := False;
  if Assigned(pnlBottom) then pnlBottom.DoubleBuffered := True;
  if Assigned(pnlLeft) then pnlLeft.DoubleBuffered := False;
  if Assigned(PageControlPages) then PageControlPages.DoubleBuffered := False;
  if Assigned(FPageHeader) then FPageHeader.DoubleBuffered := True;
end;

procedure TFrmPreferences.treeCategoriesChange(Sender: TObject; Node: TTreeNode);
var
  PageIdx: Integer;
begin
  if Node = nil then Exit;
  PageIdx := Integer(Node.Data);
  if (PageIdx >= 7) and Assigned(FEffectsPage) then
  begin
    PageControlPages.ActivePage := FEffectsPage;
    if Assigned(FrmEffects) then
    begin
      var EffectIndex := PageIdx - 7;
      FrmEffects.PageControl1.ActivePageIndex := EffectIndex;
    end;
    Exit;
  end;
  if (PageIdx >= 0) and (PageIdx < PageControlPages.PageCount) then
    PageControlPages.ActivePageIndex := PageIdx;
end;

procedure TFrmPreferences.tbDefaultVolChange(Sender: TObject);
begin
  lblDefVolVal.Caption := Format('%d%%', [tbDefaultVol.Position]);
end;

procedure TFrmPreferences.LoadPagePreferences(PageIndex:Integer);
var
  Ini: TAppSettings;
begin
  Ini := TAppSettings.Create(GetIniPath);
  try
    if (PageIndex < 0) and Assigned(FUpdateCheckGroup) then
    begin
      FUpdateSchedule.ItemIndex := EnsureRange(Ini.ReadInteger('Updates','Schedule',0),0,4);
      FUpdateDay.ItemIndex := EnsureRange(Ini.ReadInteger('Updates','Day',2)-1,0,6);
      FUpdateHour.ItemIndex := EnsureRange(Ini.ReadInteger('Updates','Hour',12),0,23);
      UpdateScheduleChanged(nil);
    end;
    // General
    if ((PageIndex<0) or (PageIndex=0)) and FPageLoaded[0] then begin
    cboTheme.ItemIndex := EnsureRange(Ini.ReadInteger('Interface', 'Theme', 0), 0, 2);
    if Assigned(FLanguage) then
    begin
      var Choice := PlayerLanguageChoice;
      FLanguage.ItemIndex := 0;
      for var I := 1 to High(PlayerLanguageCodes) do
        if Choice = PlayerLanguageCodes[I] then FLanguage.ItemIndex := I;
    end;
    chkSingleInstance.Checked := Ini.ReadBool('General', 'SingleInstance', True);
    chkRememberSize.Checked := Ini.ReadBool('General', 'RememberSize', True);
    chkCloseToTray.Checked := Ini.ReadBool('General', 'CloseToTray', False);
    chkStartFullscreen.Checked := Ini.ReadBool('General', 'StartFullscreen', False);
    chkBossKeyHide.Checked := Ini.ReadBool('General', 'BossKeyHide', True);
    chkShowMenuBar.Checked := Ini.ReadBool('Interface', 'ShowMenuBar', True);
    chkShowTitleBar.Checked := Ini.ReadBool('Interface', 'ShowTitleBar', True);
    if Assigned(FrmMain) then
    begin
      chkCinemaMode.Checked := FrmMain.IsBorderless;
    end
    else
      chkCinemaMode.Checked := False;
    chkShowOSD.Checked := Ini.ReadBool('General', 'ShowOSD', True);
    chkShowFilename.Checked := Ini.ReadBool('General', 'ShowFilename', True);
    cboOsdDuration.ItemIndex := Ini.ReadInteger('General', 'OsdDuration', 1);
    cboOsdSize.ItemIndex := Ini.ReadInteger('General', 'OsdSize', 1);
    cboSingleClick.ItemIndex := Ini.ReadInteger('General', 'SingleClick', 0);
    cboDblClick.ItemIndex := Ini.ReadInteger('General', 'DblClick', 0);
    chkWheelVolume.Checked := Ini.ReadBool('General', 'WheelVolume', True);
    if FEnterFullscreen<>nil then FEnterFullscreen.Checked:=Ini.ReadBool('General','EnterFullscreen',True);

    end;
    // Playback
    if ((PageIndex<0) or (PageIndex=1)) and FPageLoaded[1] then begin
    cboResume.ItemIndex := Ini.ReadInteger('Playback', 'Resume', 0);
    cboAfterPlayback.ItemIndex := Ini.ReadInteger('Playback', 'AfterPlayback', 0);
    chkSaveHistory.Checked := Ini.ReadBool('Playback', 'SaveHistory', True);
    chkAutoPlayNext.Checked := Ini.ReadBool('Playback', 'AutoPlayNext', True);
    cboJumpShort.ItemIndex := Ini.ReadInteger('Playback', 'JumpShort', 1);
    cboJumpMedium.ItemIndex := Ini.ReadInteger('Playback', 'JumpMedium', 1);
    cboJumpLong.ItemIndex := Ini.ReadInteger('Playback', 'JumpLong', 1);
    chkScaletempo.Checked := Ini.ReadBool('Playback', 'Scaletempo', True);
    chkShowSpeedOSD.Checked := Ini.ReadBool('Playback', 'ShowSpeedOSD', True);
    SelectSkip(cboSkipOpening, Ini.ReadBool('Playback', 'SkipOpening', False), Ini.ReadInteger('Playback', 'SkipOpeningSeconds', 90));
    SelectSkip(cboSkipEnding, Ini.ReadBool('Playback', 'SkipEnding', False), Ini.ReadInteger('Playback', 'SkipEndingSeconds', 60));
    ShowJumps(nil);

    end;
    // Video
    if ((PageIndex<0) or (PageIndex=2)) and FPageLoaded[2] then begin
    cboHwAccel.ItemIndex := Ini.ReadInteger('Video', 'HwAccel', 0);
    chkZeroCopy.Checked := Ini.ReadBool('Video', 'ZeroCopy', True);
    cboVout.ItemIndex := Ini.ReadInteger('Video', 'Vout', 0);
    cboDeinterlace.ItemIndex := Ini.ReadInteger('Video', 'Deinterlace', 1);

    end;
    // Audio
    if ((PageIndex<0) or (PageIndex=3)) and FPageLoaded[3] then begin
    cboAout.ItemIndex := Ini.ReadInteger('Audio', 'Aout', 0);
    cboChannels.ItemIndex := Ini.ReadInteger('Audio', 'ChannelMode', 0);
    chkRememberVolume.Checked := Ini.ReadBool('Audio', 'RememberVolume', True);
    chkNormalizer.Checked := Ini.ReadBool('Audio', 'Normalizer', False);
    tbDefaultVol.Position := Ini.ReadInteger('Audio', 'DefaultVolume', 100);
    lblDefVolVal.Caption := Format('%d%%', [tbDefaultVol.Position]);
    ShowSpeakers(nil);
    ShowVolume(nil);

    end;
    // Subtitles
    if ((PageIndex<0) or (PageIndex=4)) and FPageLoaded[4] then begin
    SelectStoredChoice(cboSubFont,Ini.ReadString('Subtitles', 'Font', 'Segoe UI'));
    cboSubSize.ItemIndex := Ini.ReadInteger('Subtitles', 'Size', 1);
    cboSubEncoding.ItemIndex := Ini.ReadInteger('Subtitles', 'Encoding', 0);
    chkSubBold.Checked := Ini.ReadBool('Subtitles', 'Bold', True);
    chkSubAutoLoad.Checked := Ini.ReadBool('Subtitles', 'AutoLoad', True);

    end;
    // Network & IPTV
    if ((PageIndex<0) or (PageIndex=5)) and FPageLoaded[5] then begin
    FBuffer.ItemIndex := Ini.ReadInteger('Network', 'BufferPreset', 1);
    chkHlsHardware.Checked := Ini.ReadBool('Network', 'HlsHardware', True);
    SelectStoredChoice(cboUserAgent,Ini.ReadString('Network', 'UserAgent', 'VLC/3.0.18 LibVLC/3.0.18'));
    chkListenBrainz.Checked := Ini.ReadBool('Audio', 'ListenBrainzEnabled', False);
    chkDiscord.Checked := Assigned(FrmMain) and FrmMain.DiscordWanted;
    chkKeepIPTVOpen.Checked := Ini.ReadBool('Network', 'KeepIPTVOpen', False);

    end;
    // Associations
    if ((PageIndex<0) or (PageIndex=6)) and FPageLoaded[6] then begin
    var Choice := TAssociationChoice.Load;
    for var Kind := Low(TMediaKind) to High(TMediaKind) do FMediaTiles[Kind].Checked := Kind in Choice.Kinds;
    for var Entry := Low(TMenuEntry) to High(TMenuEntry) do FMenuSwitches[Entry].Checked := Entry in Choice.Entries;
    ShowAssociations(nil);
    TellDefaults;
    end;
  finally
    Ini.Free;
  end;
end;

procedure TFrmPreferences.SavePreferences;
var
  Ini: TAppSettings;
begin
  Ini := TAppSettings.Create(GetIniPath);
  try
    if Assigned(FDockGroup) then ApplyControlBar(True);
    if Assigned(FUpdateCheckGroup) then
    begin
      Ini.WriteInteger('Updates','Schedule',FUpdateSchedule.ItemIndex);
      Ini.WriteInteger('Updates','Day',FUpdateDay.ItemIndex+1);
      Ini.WriteInteger('Updates','Hour',FUpdateHour.ItemIndex);
    end;
    // General
    if FPageLoaded[0] then begin
    Ini.WriteInteger('Interface', 'Theme', cboTheme.ItemIndex);
    if FLanguage.ItemIndex >= 0 then
      Ini.WriteString('Interface', 'Language', PlayerLanguageCodes[FLanguage.ItemIndex]);
    Ini.WriteBool('General', 'SingleInstance', chkSingleInstance.Checked);
    Ini.WriteBool('General', 'RememberSize', chkRememberSize.Checked);
    Ini.WriteBool('General', 'CloseToTray', chkCloseToTray.Checked);
    Ini.WriteBool('General', 'StartFullscreen', chkStartFullscreen.Checked);
    Ini.WriteBool('General', 'BossKeyHide', chkBossKeyHide.Checked);
    Ini.WriteBool('Interface', 'ShowMenuBar', chkShowMenuBar.Checked);
    Ini.WriteBool('Interface', 'ShowTitleBar', chkShowTitleBar.Checked);

    if Assigned(FrmMain) then
    begin
      FrmMain.IsBorderless := chkCinemaMode.Checked;
      FrmMain.MenuBarVisible := chkShowMenuBar.Checked;
      FrmMain.TitleBarVisible := chkShowTitleBar.Checked;
    end;
    Ini.WriteBool('General', 'ShowOSD', chkShowOSD.Checked);
    Ini.WriteBool('General', 'ShowFilename', chkShowFilename.Checked);
    Ini.WriteInteger('General', 'OsdDuration', cboOsdDuration.ItemIndex);
    Ini.WriteInteger('General', 'OsdSize', cboOsdSize.ItemIndex);
    Ini.WriteInteger('General', 'SingleClick', cboSingleClick.ItemIndex);
    Ini.WriteInteger('General', 'DblClick', cboDblClick.ItemIndex);
    Ini.WriteBool('General', 'WheelVolume', chkWheelVolume.Checked);
    Ini.WriteBool('General','EnterFullscreen',FEnterFullscreen.Checked);

    end;
    // Playback
    if FPageLoaded[1] then begin
    Ini.WriteInteger('Playback', 'Resume', cboResume.ItemIndex);
    Ini.WriteInteger('Playback', 'AfterPlayback', cboAfterPlayback.ItemIndex);
    Ini.WriteBool('Playback', 'SaveHistory', chkSaveHistory.Checked);
    Ini.WriteBool('Playback', 'AutoPlayNext', chkAutoPlayNext.Checked);
    Ini.WriteInteger('Playback', 'JumpShort', cboJumpShort.ItemIndex);
    Ini.WriteInteger('Playback', 'JumpMedium', cboJumpMedium.ItemIndex);
    Ini.WriteInteger('Playback', 'JumpLong', cboJumpLong.ItemIndex);
    Ini.WriteBool('Playback', 'Scaletempo', chkScaletempo.Checked);
    Ini.WriteBool('Playback', 'ShowSpeedOSD', chkShowSpeedOSD.Checked);
    Ini.WriteBool('Playback', 'SkipOpening', SkipSeconds(cboSkipOpening) > 0);
    if SkipSeconds(cboSkipOpening) > 0 then Ini.WriteInteger('Playback', 'SkipOpeningSeconds', SkipSeconds(cboSkipOpening));
    Ini.WriteBool('Playback', 'SkipEnding', SkipSeconds(cboSkipEnding) > 0);
    if SkipSeconds(cboSkipEnding) > 0 then Ini.WriteInteger('Playback', 'SkipEndingSeconds', SkipSeconds(cboSkipEnding));

    end;
    // Video
    if FPageLoaded[2] then begin
    Ini.WriteInteger('Video', 'HwAccel', cboHwAccel.ItemIndex);
    Ini.WriteBool('Video', 'ZeroCopy', chkZeroCopy.Checked);
    Ini.WriteInteger('Video', 'Vout', cboVout.ItemIndex);
    Ini.WriteInteger('Video', 'Deinterlace', cboDeinterlace.ItemIndex);

    end;
    // Audio
    if FPageLoaded[3] then begin
    Ini.WriteInteger('Audio', 'Aout', cboAout.ItemIndex);
    Ini.WriteInteger('Audio', 'ChannelMode', cboChannels.ItemIndex);
    Ini.WriteBool('Audio', 'RememberVolume', chkRememberVolume.Checked);
    Ini.WriteBool('Audio', 'Normalizer', chkNormalizer.Checked);
    Ini.WriteInteger('Audio', 'DefaultVolume', tbDefaultVol.Position);

    end;
    // Subtitles
    if FPageLoaded[4] then begin
    Ini.WriteString('Subtitles', 'Font', cboSubFont.Text);
    Ini.WriteInteger('Subtitles', 'Size', cboSubSize.ItemIndex);
    Ini.WriteInteger('Subtitles', 'Encoding', cboSubEncoding.ItemIndex);
    Ini.WriteBool('Subtitles', 'Bold', chkSubBold.Checked);
    Ini.WriteBool('Subtitles', 'AutoLoad', chkSubAutoLoad.Checked);

    end;
    // Network & IPTV
    if FPageLoaded[5] then begin
    Ini.WriteInteger('Network', 'BufferPreset', FBuffer.ItemIndex);
    Ini.WriteBool('Network', 'HlsHardware', chkHlsHardware.Checked);
    Ini.WriteString('Network', 'UserAgent', cboUserAgent.Text);
    Ini.WriteBool('Audio', 'ListenBrainzEnabled', chkListenBrainz.Checked);
    if Assigned(FrmMain) and (FrmMain.DiscordWanted <> chkDiscord.Checked) then FrmMain.FeatureDiscordClick(nil);
    Ini.WriteBool('Network', 'KeepIPTVOpen', chkKeepIPTVOpen.Checked);

    end;
    // Associations
    if FPageLoaded[6] then KeepAssociations;
    if Assigned(FAdvanced) then FAdvanced.Save(Ini);
  finally
    Ini.Free;
  end;
end;

procedure TFrmPreferences.btnApplyClick(Sender: TObject);
begin
  SavePreferences;
  if Assigned(FrmEffects) and (FrmEffects.Parent = FEffectsPage) then FrmEffects.btnSaveClick(nil);
  if Assigned(FrmMain) then FrmMain.ReloadPlayerPreferences;
  if Assigned(FrmMain) then
    FrmMain.ShowOSD('Preferences saved successfully.');
end;

procedure TFrmPreferences.btnSaveClick(Sender: TObject);
begin
  SavePreferences;
  if Assigned(FrmEffects) and (FrmEffects.Parent = FEffectsPage) then FrmEffects.btnSaveClick(nil);
  if Assigned(FrmMain) then FrmMain.ReloadPlayerPreferences;
  if FPageLoaded[6] then
    try SyncAssociations; except on E: Exception do PlayerMessage(E.Message); end;
  ModalResult := mrOk;
end;

procedure TFrmPreferences.btnCancelClick(Sender: TObject);
begin
  LoadPreferences;
  ModalResult := mrCancel;
end;

procedure TFrmPreferences.btnResetClick(Sender: TObject);
begin
  if FDockGroup = nil then BuildControlBarPage;
  for var I := 0 to High(FDockChoices) do FDockChoices[I].ItemIndex := Ord(I = 6);
  ControlBarChanged(nil);
  for var I:=1 to 9 do EnsurePage(I);
  FEnterFullscreen.Checked:=True;
  cboTheme.ItemIndex := 0;
  FLanguage.ItemIndex := 0;
  chkSingleInstance.Checked := True;
  chkRememberSize.Checked := True;
  chkCloseToTray.Checked := False;
  chkStartFullscreen.Checked := False;
  chkBossKeyHide.Checked := True;
  chkCinemaMode.Checked := False;
  chkShowMenuBar.Checked := True;
  chkShowTitleBar.Checked := True;

  if Assigned(FrmMain) then
    FrmMain.ResetInterfaceDefaults;
  chkShowOSD.Checked := True;
  chkShowFilename.Checked := True;
  cboOsdDuration.ItemIndex := 1;
  cboOsdSize.ItemIndex := 1;
  cboSingleClick.ItemIndex := 0;
  cboDblClick.ItemIndex := 0;
  chkWheelVolume.Checked := True;

  cboResume.ItemIndex := 0;
  cboAfterPlayback.ItemIndex := 0;
  chkSaveHistory.Checked := True;
  chkAutoPlayNext.Checked := True;
  cboJumpShort.ItemIndex := 1;
  cboJumpMedium.ItemIndex := 1;
  cboJumpLong.ItemIndex := 1;
  chkScaletempo.Checked := True;
  chkShowSpeedOSD.Checked := True;

  cboHwAccel.ItemIndex := 0;
  chkZeroCopy.Checked := True;
  cboVout.ItemIndex := 0;
  cboDeinterlace.ItemIndex := 1;

  cboAout.ItemIndex := 0;
  cboChannels.ItemIndex := 0;
  chkRememberVolume.Checked := True;
  chkNormalizer.Checked := False;
  chkListenBrainz.Checked := False;
  chkDiscord.Checked := False;
  cboSkipOpening.ItemIndex := 0;
  cboSkipEnding.ItemIndex := 0;
  tbDefaultVol.Position := 100;
  lblDefVolVal.Caption := '100%';

  SelectStoredChoice(cboSubFont,'Segoe UI');
  cboSubSize.ItemIndex := 1;
  cboSubEncoding.ItemIndex := 0;
  chkSubBold.Checked := True;
  chkSubAutoLoad.Checked := True;

  for var Tile in FMediaTiles do Tile.Checked := True;
  for var Switch in FMenuSwitches do Switch.Checked := True;
  ShowAssociations(nil);

  FBuffer.ItemIndex := 1;
  ShowJumps(nil);
  ShowSpeakers(nil);
  chkHlsHardware.Checked := True;
  SelectStoredChoice(cboUserAgent,'VLC/3.0.18 LibVLC/3.0.18');
  chkKeepIPTVOpen.Checked := False;

  if Assigned(FAdvanced) then FAdvanced.Reset;
  PlayerMessage('Default settings restored. Press OK to save them.');
end;

procedure TFrmPreferences.BuildAssociations;
const
  Glyphs: array[TMediaKind] of TUiGlyph = (ugFilm, ugMusic, ugList);
  Names: array[TMediaKind] of string = ('Video', 'Audio', 'Playlists');
  Entries: array[TMenuEntry] of string = ('Play with VLC Modern', 'Add to VLC Modern playlist', 'Also for folders');

  function Group(const Caption: string; Top: Integer; Glyph: TUiGlyph): TGroupBox;
  begin
    Result := TGroupBox.Create(Self);
    Result.Parent := tabAssociations;
    Result.Caption := Caption;
    Result.SetBounds(0, Top, 400, 100);
    MakeCard(Result, Glyph, True);
  end;

  function Words(Parent: TGroupBox): TLabel;
  begin
    Result := TLabel.Create(Self);
    Result.Parent := Parent;
    Result.AutoSize := False;
    Result.WordWrap := True;
    if PlayerIsArabic then Result.Alignment := taRightJustify;
  end;

begin
  // What the page was made of before; the names stay for the stored design.
  chkAssocVideo.Visible := False;
  chkAssocAudio.Visible := False;
  chkAssocPlaylists.Visible := False;
  btnRegisterAssoc.Visible := False;
  grpFileTypes.Caption := 'File types';
  MakeCard(grpFileTypes, ugFileLink, True);
  for var Kind := Low(TMediaKind) to High(TMediaKind) do
  begin
    FMediaTiles[Kind] := TMediaTile.Create(Self);
    FMediaTiles[Kind].Parent := grpFileTypes;
    FMediaTiles[Kind].Glyph := Glyphs[Kind];
    FMediaTiles[Kind].Title := Translate(Names[Kind]);
    FMediaTiles[Kind].Types := MediaExtensions(Kind);
    FMediaTiles[Kind].OnClick := ShowAssociations;
  end;
  FMenuGroup := Group('Right-click menu of Windows', 1000, ugCursor);
  for var Entry := Low(TMenuEntry) to High(TMenuEntry) do
  begin
    FMenuSwitches[Entry] := TPlayerCheckBox.Create(Self);
    FMenuSwitches[Entry].Parent := FMenuGroup;
    FMenuSwitches[Entry].Caption := Entries[Entry];
    FMenuSwitches[Entry].OnClick := ShowAssociations;
  end;
  FMenuPicture := TMenuPicture.Create(Self);
  FMenuPicture.Parent := FMenuGroup;
  FMenuNote := Words(FMenuGroup);
  if TOSVersion.Check(10) and (TOSVersion.Build >= 22000) then
    FMenuNote.Caption := 'Windows 11 lists them under Show more options.';
  FDefaultGroup := Group('Default player', 2000, ugStar);
  FDefaultNote := Words(FDefaultGroup);
  FDefaultButton := TPlayerTextButton.Create(Self);
  FDefaultButton.Parent := FDefaultGroup;
  FDefaultButton.Caption := 'Choose in Windows';
  FDefaultButton.OnClick := ChooseDefaults;
end;

procedure TFrmPreferences.LayoutAssociations;

  function S(Value: Integer): Integer;
  begin Result := MulDiv(Value, CurrentPPI, 96); end;

begin
  if FMenuGroup = nil then Exit;
  // On a low screen the tiles give way first.
  var Room := tabAssociations.ClientHeight - S(2 + 174 + 12 + 86 + 12);
  grpFileTypes.Height := EnsureRange(Room, S(176), S(250));
  FMenuGroup.Height := S(174);
  FDefaultGroup.Height := S(86);
  ArrangeCards(tabAssociations, PlayerIsArabic, ClientWidth - S(262));
  var Wide := grpFileTypes.ClientWidth;
  var Tile := (Wide - S(32) - 2 * S(10)) div 3;
  for var Kind := Low(TMediaKind) to High(TMediaKind) do
    PlaceLocalized(FMediaTiles[Kind], S(16) + Ord(Kind) * (Tile + S(10)), S(44), Tile, grpFileTypes.ClientHeight - S(60));
  var Half := Max(S(250), (Wide - S(18)) div 2);
  for var Entry := Low(TMenuEntry) to High(TMenuEntry) do
    PlaceLocalized(FMenuSwitches[Entry], S(18), S(43 + 28 * Ord(Entry)), Wide - Half - S(50), S(28));
  PlaceLocalized(FMenuNote, S(18), S(131), Wide - Half - S(50), S(38));
  PlaceLocalized(FMenuPicture, Wide - Half - S(16), S(16), Half, S(142));
  var Button := FDefaultButton.NeededWidth + S(20);
  PlaceLocalized(FDefaultButton, Wide - S(16) - Button, S(26), Button, S(34));
  PlaceLocalized(FDefaultNote, S(18), S(46), Wide - Button - S(52), S(24));
end;

procedure TFrmPreferences.ShowAssociations(Sender: TObject);
begin
  FMenuPicture.ShowPlay := FMenuSwitches[mePlay].Checked;
  FMenuPicture.ShowAdd := FMenuSwitches[meAdd].Checked;
  FMenuPicture.Invalidate;
end;

procedure TFrmPreferences.KeepAssociations;
begin
  var Choice := Default(TAssociationChoice);
  for var Kind := Low(TMediaKind) to High(TMediaKind) do if FMediaTiles[Kind].Checked then Include(Choice.Kinds, Kind);
  for var Entry := Low(TMenuEntry) to High(TMenuEntry) do if FMenuSwitches[Entry].Checked then Include(Choice.Entries, Entry);
  Choice.Save;
end;

// Windows answers for each type; asked beside the window.
procedure TFrmPreferences.TellDefaults;
begin
  var Page := Self;
  TThread.CreateAnonymousThread(procedure
    begin
      CoInitialize(nil);
      var Mine := 0; var All := 0;
      try
        for var Kind := Low(TMediaKind) to High(TMediaKind) do
        begin
          Inc(Mine, DefaultTypes(Kind));
          Inc(All, Length(MediaExtensions(Kind)));
        end;
      finally CoUninitialize; end;
      TThread.Queue(nil, TThreadProcedure(procedure
        begin
          if (FrmPreferences <> Page) or (FDefaultNote = nil) then Exit;
          if Mine = 0 then FDefaultNote.Caption := Translate('Another program opens your files by double click.')
          else if Mine = All then FDefaultNote.Caption := Translate('VLC Modern opens all of these files by double click.')
          else FDefaultNote.Caption := Format(Translate('VLC Modern opens %d of %d types by double click.'), [Mine, All]);
        end));
    end).Start;
end;

procedure TFrmPreferences.ChooseDefaults(Sender: TObject);
begin
  if not ChooseDefaultPlayer then PlayerMessage('Windows could not open its default apps page.');
end;

// Back from Windows Settings: what was chosen there is told here.
procedure TFrmPreferences.WindowActive(var Msg: TWMActivate);
begin
  inherited;
  if (Msg.Active <> WA_INACTIVE) and Showing and (PageControlPages.ActivePage = tabAssociations) then TellDefaults;
end;

procedure TFrmPreferences.TellParts;
const Marks: array[TComponentPart] of string = ('FFmpeg', 'YouTube', 'LibVLC');
begin
  var Page := Self;
  LookAtComponents(procedure(Facts: TAllComponentFacts)
    begin
      if (FrmPreferences <> Page) or (FPartsGroup = nil) then Exit;
      for var Part := Low(TComponentPart) to High(TComponentPart) do
      begin
        FParts[Part].Note := Facts[Part].Version;
        FParts[Part].Here := Facts[Part].Installed and not Facts[Part].Restart;
        if Facts[Part].Restart then FParts[Part].State := Translate('Restart required')
        else if Facts[Part].Installed then FParts[Part].State := Translate('Installed')
        else FParts[Part].State := Translate('Not installed');
        FParts[Part].Invalidate;
      end;
    end);
end;

procedure TFrmPreferences.OpenNotes(Sender: TObject);
begin
  if ShellExecute(Handle, 'open', 'https://github.com/Diagoo1/VLC-Modern/releases', nil, nil, SW_SHOWNORMAL) <= 32 then
    PlayerMessage('Windows could not open this link.');
end;

procedure TFrmPreferences.btnRegisterAssocClick(Sender: TObject);
begin
  ChooseDefaults(nil);
end;

end.
