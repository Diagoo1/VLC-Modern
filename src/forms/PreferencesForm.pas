unit PreferencesForm;

interface

uses PlayerChrome, SettingsStore,
  Winapi.Windows, Winapi.Messages, Winapi.ShlObj, Winapi.Dwmapi, System.IOUtils, System.SysUtils, System.Classes, System.IniFiles, System.Math,
  System.Generics.Collections, System.Win.Registry, Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs,
  Vcl.StdCtrls, Vcl.ComCtrls, Vcl.ExtCtrls, CurvedControls, AdvancedSettings, SettingsNavigation, ComboMenus, UiTween;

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
    chkScaletempo: TPlayerCheckBox;
    chkShowSpeedOSD: TPlayerCheckBox;

    // Tab 2: Video
    tabVideo: TTabSheet;
    grpHardware: TGroupBox;
    lblHwAccel: TLabel;
    cboHwAccel: TPlayerDropList;
    chkZeroCopy: TPlayerCheckBox;
    grpVideoOut: TGroupBox;
    lblVout: TLabel;
    cboVout: TPlayerDropList;
    lblDeinterlace: TLabel;
    cboDeinterlace: TPlayerDropList;
    chkAspectAuto: TPlayerCheckBox;

    // Tab 3: Audio
    tabAudio: TTabSheet;
    grpAudioOut: TGroupBox;
    lblAout: TLabel;
    cboAout: TPlayerDropList;
    lblChannels: TLabel;
    cboChannels: TPlayerDropList;
    chkRememberVolume: TPlayerCheckBox;
    chkNormalizer: TPlayerCheckBox;
    grpVolumeDef: TGroupBox;
    lblDefaultVolume: TLabel;
    lblDefVolVal: TLabel;
    tbDefaultVol: TPlayerSlider;
    chkListenBrainz: TPlayerCheckBox;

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
    lblNetCache: TLabel;
    cboNetCache: TPlayerDropList;
    lblLiveEdge: TLabel;
    cboLiveEdge: TPlayerDropList;
    chkHlsHardware: TPlayerCheckBox;
    grpUserAgent: TGroupBox;
    lblUserAgent: TLabel;
    cboUserAgent: TPlayerDropList;
    chkPassReferer, chkKeepIPTVOpen: TPlayerCheckBox;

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
    FNavigation: TSettingsNavigation;
    FNavigationToggle: TModernVectorButton;
    FNavigationTimer: TTimer;
    FNavigationCollapsed: Boolean;
    FNavigationMotion: TUiTween;
    // One shared clock drives the rail and the native, fully interactive cards.
    // No snapshots and no per-card timers.
    FPageMotion: TUiTween;
    FPageMotionPage: TTabSheet;
    FGroupDesignTop: TDictionary<TGroupBox, Integer>;
    FGroupDesignLeft: TDictionary<TGroupBox, Integer>;
    FUpdatePage: TTabSheet;
    FUpdateScheduleGroup, FUpdateCheckGroup: TGroupBox;
    FUpdateSchedule, FUpdateDay, FUpdateHour: TPlayerDropList;

    FRightColumns: TList<TControl>;
    FDesignLeft: TDictionary<TControl, Integer>;
    FLayoutBusy: Boolean;
    FEnterFullscreen: TPlayerCheckBox;
    FComponentsButton: TPlayerTextButton;
    FLanguageLabel: TLabel;
    FLanguage: TPlayerDropList;
    FPageHeader: TPanel;
    FPageTitle, FPageHint: TLabel;
    FAdvanced: TAdvancedSettings;
    FPreparingAdvanced: Boolean;
    FPreloadStep: Integer;
    FPageLoaded: array[0..6] of Boolean;
    FEffectsPage: TTabSheet;
    FEffectsBounds: TRect;
    FEffectsBorder: TFormBorderStyle;
    FEffectsMinWidth, FEffectsMinHeight: Integer;
    procedure StartPageMotion;
    procedure PositionPageMotion;
    procedure OpenComponents(Sender: TObject);
    procedure PrepareActivePage(Sender:TObject);
    procedure LoadPagePreferences(PageIndex:Integer);
    procedure RememberColumns(Page:TTabSheet);
    procedure BuildUpdatePage;
    procedure UpdateScheduleChanged(Sender: TObject);

    procedure NavigationClick(Sender: TObject);
    procedure AttachEffects(Sender: TObject);
    procedure PrepareEffects;
    procedure LayoutSettings(Sender: TObject);
    procedure LayoutNavigation;
    procedure ToggleNavigation(Sender: TObject);
    procedure AnimateNavigation(Sender: TObject);
    function GetIniPath: string;
  public
    procedure OpenUpdates;
    destructor Destroy; override;
    procedure AfterConstruction; override;
    procedure EnsurePage(PageIndex:Integer);
    function PrepareNextPage: Boolean;
    procedure PrepareInitialPages;
    procedure DetachEffects(Sender: TObject);
    procedure LoadPreferences;
    procedure SavePreferences;
  end;

var
  FrmPreferences: TFrmPreferences;

implementation

uses FileAssociations, PlayerDialogs, MainForm, EffectsForm, PageTransitions, RuntimeComponents, PlayerLanguage, AboutForm;

{$R *.dfm}

procedure TFrmPreferences.CreateParams(var Params: TCreateParams);
begin
  inherited;
  // Present the rail and native settings controls in one composed window.
  Params.ExStyle := Params.ExStyle or WS_EX_COMPOSITED;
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
  ClientHeight := MulDiv(660, CurrentPPI, 96);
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
  FComponentsButton := TPlayerTextButton.Create(Self);
  btnReset.Caption := 'Reset';
  btnReset.Hint := 'Restore all preferences to their defaults';
  btnReset.ShowHint := True;
  FComponentsButton.Parent := pnlBottom;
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
  for var I := 0 to PageControlPages.PageCount - 1 do PageControlPages.Pages[I].TabVisible := False;
  treeCategories.Visible := False;
  FNavigation := TSettingsNavigation.Create(Self);
  FNavigation.Parent := pnlLeft;
  FNavigation.Font.Size := 10;
  FNavigation.OnClick := NavigationClick;
  FNavigation.Items.BeginUpdate;
  try
  for var I := 0 to PageControlPages.PageCount - 2 do
    FNavigation.Items.Add(Translate(PageControlPages.Pages[I].Caption));
  FNavigation.Items.Add(Translate('Equalizer and audio filters'));
  FNavigation.Items.Add(Translate('Picture adjustments'));
  FNavigation.Items.Add(Translate('Audio and subtitle timing'));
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
  FNavigationTimer := TTimer.Create(Self);
  FNavigationTimer.Enabled := False;
  // Leave time for the native controls to paint between timer messages.
  FNavigationTimer.Interval := 10;
  FNavigationTimer.OnTimer := AnimateNavigation;
  FPageMotion.Reset(1);
  PageControlPages.ActivePageIndex := 0;
  lblCategoriesTitle.Visible := False;
  // Make the native page control a stable composited child. During sidebar
  // animation it travels with pnlMain but never resizes dozens of HWNDs.
  PageControlPages.Align := alNone;
  FPageHeader := TPanel.Create(Self);
  FPageHeader.Parent := pnlMain;
  FPageHeader.Align := alTop;
  FPageHeader.Height := MulDiv(74, CurrentPPI, 96);
  FPageHeader.BevelOuter := bvNone;
  FPageTitle := TLabel.Create(Self);
  FPageTitle.Parent := FPageHeader;
  FPageTitle.SetBounds(MulDiv(22, CurrentPPI, 96), MulDiv(10, CurrentPPI, 96), 500, MulDiv(34, CurrentPPI, 96));
  FPageTitle.Font.Size := 18;
  FPageTitle.Font.Style := [fsBold];
  FPageTitle.Caption := 'General';
  FPageHint := TLabel.Create(Self);
  FPageHint.Parent := FPageHeader;
  FPageHint.SetBounds(MulDiv(23, CurrentPPI, 96), MulDiv(50, CurrentPPI, 96), 600, MulDiv(20, CurrentPPI, 96));
  FPageHint.Caption := 'Make the player feel like yours.';
  OnShow := AttachEffects;
  FRightColumns := TList<TControl>.Create;
  FDesignLeft := TDictionary<TControl, Integer>.Create;
  FGroupDesignTop := TDictionary<TGroupBox, Integer>.Create;
  FGroupDesignLeft := TDictionary<TGroupBox, Integer>.Create;
  if PlayerIsArabic then
  begin
    FPageTitle.AutoSize := False;
    FPageTitle.Alignment := taRightJustify;
    FPageHint.AutoSize := False;
    FPageHint.Alignment := taRightJustify;
  end;
  RememberColumns(tabGeneral);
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
  LayoutSettings(nil);
  // Correct start for the very first page-only animation, even if no sidebar
  // toggle has yet occurred.
  FNavigationMotion.Reset(pnlLeft.Width);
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

// A little air between a section title and what is under it. Content moves down
// only into the space the group already has, so nothing grows or shifts.
procedure AirSections(Page: TWinControl; PPI: Integer); forward;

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
    PlaceLocalized(LabelControl, S(X), S(Y), S(225), S(23));
    Result := TPlayerDropList.Create(Self);
    Result.Parent := FUpdateScheduleGroup;
    PlaceLocalized(Result, S(X), S(Y + 25), S(225), S(34));
  end;
begin
  FUpdatePage := TTabSheet.Create(Self);
  FUpdatePage.PageControl := PageControlPages;
  FUpdatePage.TabVisible := False;
  FUpdatePage.Caption := Translate('Updates');
  var PanelWidth := Max(S(490), FUpdatePage.ClientWidth - S(36));
  FUpdateScheduleGroup := TGroupBox.Create(Self);
  FUpdateScheduleGroup.Parent := FUpdatePage;
  FUpdateScheduleGroup.Caption := Translate('Update schedule');
  PlaceLocalized(FUpdateScheduleGroup, S(12), S(14), PanelWidth, S(176));
  FUpdateScheduleGroup.Anchors := [akLeft, akTop, akRight];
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
  FUpdateCheckGroup.Caption := Translate('Check and install');
  PlaceLocalized(FUpdateCheckGroup, S(12), S(214), PanelWidth, S(137));
  FUpdateCheckGroup.Anchors := [akLeft, akTop, akRight];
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
  AirSections(FUpdatePage, CurrentPPI);
  for var SectionIndex := 0 to FUpdatePage.ControlCount - 1 do
    if (FUpdatePage.Controls[SectionIndex] is TGroupBox) and Assigned(FGroupDesignTop) then
      FGroupDesignTop.AddOrSetValue(TGroupBox(FUpdatePage.Controls[SectionIndex]),
        MulDiv(FUpdatePage.Controls[SectionIndex].Top, 96, CurrentPPI));
  var Ini := TAppSettings.Create(GetIniPath);
  try
    FUpdateSchedule.ItemIndex := EnsureRange(Ini.ReadInteger('Updates','Schedule',0),0,4);
    FUpdateDay.ItemIndex := EnsureRange(Ini.ReadInteger('Updates','Day',2)-1,0,6);
    FUpdateHour.ItemIndex := EnsureRange(Ini.ReadInteger('Updates','Hour',12),0,23);
  finally Ini.Free; end;
  UpdateScheduleChanged(nil);
  PreparePlayerPageAppearance(FUpdatePage, True);
  // The Updates cards are dynamically created (not streamed from a tab DFM).
  // Retain their original vertical offsets for native, reversible entrance.
  FGroupDesignTop.AddOrSetValue(FUpdateScheduleGroup,
    MulDiv(FUpdateScheduleGroup.Top, 96, CurrentPPI));
  FGroupDesignTop.AddOrSetValue(FUpdateCheckGroup,
    MulDiv(FUpdateCheckGroup.Top, 96, CurrentPPI));
end;

function SettingsMotionTime: UInt64;
var Counter, Frequency: Int64;
begin
  QueryPerformanceCounter(Counter);
  QueryPerformanceFrequency(Frequency);
  Result := UInt64(Counter * 1000 div Frequency);
end;

procedure TFrmPreferences.NavigationClick(Sender: TObject);
const Hints: array[0..12] of string = (
  'Window behavior, on-screen messages and mouse controls.',
  'Resume playback, choose jump distances and playback behavior.',
  'Decoder, video output and picture framing.',
  'Output, volume, preferred language and audio tracks.',
  'Subtitle fonts, language, placement and tracks.',
  'Stream buffering and network request options.',
  'Choose which media types open with VLC Modern.',
  'Orientation, sharpening and smooth color gradients.',
  'Keep loudness consistent with ReplayGain.',
  'Text colors, outlines and dual subtitles.',
  'Shape the sound with equalization and audio filters.',
  'Adjust the picture to suit your display.',
  'Keep audio and subtitles in time with the video.');
var Started, Finished, Frequency: Int64;
begin
  var PreviousPage := PageControlPages.ActivePage;
  var TimingLog := GetEnvironmentVariable('VLC_PREFERENCES_TIMING_LOG');
  if TimingLog <> '' then QueryPerformanceCounter(Started);
  if FNavigation.ItemIndex < 0 then Exit;
  try
    EnsurePage(FNavigation.ItemIndex);
    if (FNavigation.ItemIndex in [3,4]) and Assigned(FAdvanced) then FAdvanced.QueueRefresh;
    FPageTitle.Caption := FNavigation.Items[FNavigation.ItemIndex];
    if FNavigation.ItemIndex <= High(Hints) then FPageHint.Caption := Translate(Hints[FNavigation.ItemIndex]);
    if FNavigation.ItemIndex = FNavigation.Items.Count - 1 then
    begin
      if FUpdatePage = nil then BuildUpdatePage;
      FPageHint.Caption := Translate('Check for new versions and choose when to check automatically.');
      PageControlPages.ActivePageIndex := FUpdatePage.PageIndex;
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
    // The old page-switch path invalidated the same deep VCL tree twice,
    // forcing Cairo controls to erase/repaint. The page control paints its
    // newly active page; animate its native group panels on the common clock.
    if PageControlPages.ActivePage <> PreviousPage then StartPageMotion;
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

procedure TFrmPreferences.StartPageMotion;
begin
  // A rapid second section switch continues from the current interpolated
  // position instead of teleporting the new page back to its start offset.
  var MotionNow := SettingsMotionTime;
  if FPageMotion.Active then FPageMotion.Advance(MotionNow)
  else FPageMotion.Reset(0);
  FPageMotionPage := PageControlPages.ActivePage;
  // All native Settings controls move through ONE PageControl HWND. Moving
  // individual GroupBoxes/child HWNDs 60 times a second caused Cairo jitter.
  FPageMotion.MoveTo(1, MotionNow, 245);
  PositionPageMotion;
  if Assigned(FNavigationTimer) then FNavigationTimer.Enabled := True;
end;

procedure TFrmPreferences.PositionPageMotion;
var
  Offset: Integer;
begin
  if not Assigned(PageControlPages) then Exit;
  Offset := 0;
  if FPageMotion.Active and (FPageMotionPage = PageControlPages.ActivePage) then
  begin
    Offset := Round((1.0 - FPageMotion.Value) * MulDiv(12, CurrentPPI, 96));
    if PlayerIsArabic then Offset := -Offset;
  end;
  // A single HWND move is materially cheaper than repositioning every
  // Settings GroupBox and each edit/dropdown/checkbox during every tick.
  if PageControlPages.Left <> Offset then PageControlPages.Left := Offset;
end;

procedure TFrmPreferences.ToggleNavigation(Sender: TObject);
begin
  FNavigationCollapsed := not FNavigationCollapsed;
  var MotionNow := SettingsMotionTime;
  // Reverse from the width already committed to the native controls.
  FNavigationMotion.Reset(pnlLeft.Width);

  var Target := 262;
  if FNavigationCollapsed then Target := 66;
  FNavigationMotion.MoveTo(MulDiv(Target, CurrentPPI, 96), MotionNow, 285);
  FNavigationTimer.Enabled := True;
end;

procedure TFrmPreferences.AnimateNavigation(Sender: TObject);
var
  NavWidthChanged, Profile: Boolean;
  Started, LayoutDone, PaintDone, Frequency: Int64;
  NewWidth: Integer;
  Timing: TDwmTimingInfo;
begin
  Profile := IsConsole and (GetEnvironmentVariable('VLC_SETTINGS_FRAME_PROFILE') <> '');
  if Profile then QueryPerformanceCounter(Started);

  var NowTick := SettingsMotionTime;
  FNavigationMotion.Advance(NowTick);
  FPageMotion.Advance(NowTick);
  NewWidth := Round(FNavigationMotion.Value);
  if FNavigationMotion.Active then
  begin
    var EndWidth := MulDiv(262, CurrentPPI, 96);
    if FNavigationCollapsed then EndWidth := MulDiv(66, CurrentPPI, 96);
    // Commit the endpoint in the preceding layout pass, so one remaining
    // pixel does not schedule its own native-control resize and repaint.
    if Abs(NewWidth-EndWidth) <= 2 then
    begin
      NewWidth := EndWidth;
      FNavigationMotion.Reset(EndWidth);
    end;
  end;
  NavWidthChanged := (pnlLeft.Width <> NewWidth) and
    (not FNavigationMotion.Active or (Abs(pnlLeft.Width-NewWidth) > 1));
  if not NavWidthChanged then NewWidth := pnlLeft.Width;
  if NavWidthChanged then pnlLeft.Width := NewWidth;
  FNavigation.Compact := NewWidth <= MulDiv(70, CurrentPPI, 96);
  // A13 postponed the *entire* native page reflow until the final tick.
  // This made a 245px card-width jump after the rail had already stopped.
  // A14 uses the SAME TUiTween clock and performs a bounded, active-page-only
  // layout transaction at each changed width. The page, card borders and
  // native input geometry therefore agree within the current frame.
  if NavWidthChanged then LayoutSettings(FNavigationTimer)
  else PositionPageMotion;
  // No synchronous offscreen-page sweep on the last animation frame.
  // A full layout here caused a last-frame pause even after the card jump was
  // fixed. Previously loaded pages are reconciled when they become active.
  FNavigationTimer.Enabled := FNavigationMotion.Active or FPageMotion.Active;
  if Profile then
  begin
    QueryPerformanceCounter(LayoutDone);
    if GetEnvironmentVariable('VLC_SETTINGS_FRAME_PROFILE') = '1' then
      RedrawWindow(Handle, nil, 0, RDW_UPDATENOW or RDW_ALLCHILDREN);
    QueryPerformanceCounter(PaintDone);
    QueryPerformanceFrequency(Frequency);
    Writeln(Format('FRAME start_us=%d layout_us=%d paint_us=%d rail=%d',
      [Started * 1000000 div Frequency,
       (LayoutDone - Started) * 1000000 div Frequency,
       (PaintDone - LayoutDone) * 1000000 div Frequency, NewWidth]));
    Timing := Default(TDwmTimingInfo);
    Timing.cbSize := SizeOf(Timing);
    if Succeeded(DwmGetCompositionTimingInfo(0, Timing)) then
      Writeln(Format('DWM frame=%d presented_us=%d refresh_us=%d dropped=%d',
        [Int64(Timing.cFrameDisplayed), Int64(Timing.qpcFrameDisplayed) * 1000000 div Frequency,
         Int64(Timing.qpcRefreshPeriod) * 1000000 div Frequency, Int64(Timing.cFramesDropped)]));
  end;
end;

procedure TFrmPreferences.LayoutNavigation;
begin
  var Gap := MulDiv(12, CurrentPPI, 96);
  if Assigned(FNavigation) then
  begin
    var HeaderHeight := MulDiv(33, CurrentPPI, 96);
    var CollapseWidth := MulDiv(66, CurrentPPI, 96);
    var ExpandWidth := MulDiv(262, CurrentPPI, 96);
    var Mix := EnsureRange((pnlLeft.ClientWidth - CollapseWidth) /
      Max(1.0, Double(ExpandWidth - CollapseWidth)), 0.0, 1.0);
    var ExpandedLeft := Gap;
    if PlayerIsArabic then ExpandedLeft := ExpandWidth - Gap - HeaderHeight;
    var CollapsedLeft := (CollapseWidth - HeaderHeight) div 2;
    // Interpolate between FIXED endpoint positions. Recomputing the collapsed
    // center from each transient width made the button move out, then back.
    var ToggleLeft := Round(CollapsedLeft + (ExpandedLeft - CollapsedLeft) * Mix) - Gap div 2;
    var ToggleTop := Gap - Gap div 2;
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

// Every field label keeps the same clear gap above its drop-down. Only the
// label moves (up), so no page grows. Safe to run repeatedly.
procedure SpaceFieldLabels(Root: TWinControl; PPI: Integer);
var Field: TControl; LabelControl: TLabel;
begin
  var Gap := MulDiv(7, PPI, 96);
  for var I := 0 to Root.ControlCount - 1 do
  begin
    if Root.Controls[I] is TWinControl then
      SpaceFieldLabels(TWinControl(Root.Controls[I]), PPI);
    if not (Root.Controls[I] is TLabel) then Continue;
    LabelControl := TLabel(Root.Controls[I]);
    if LabelControl.WordWrap then Continue;
    // Sidra Pro / Segoe UI line height, which may be less than the control's.
    var TextHeight := MulDiv(Abs(LabelControl.Font.Height), 147, 100);
    for var J := 0 to Root.ControlCount - 1 do
    begin
      Field := Root.Controls[J];
      if not ((Field is TPlayerDropList) or (Field is TComboBox)) then Continue;
      if (Field.Left >= LabelControl.Left + LabelControl.Width) or
         (LabelControl.Left >= Field.Left + Field.Width) then Continue;
      var Distance := Field.Top - LabelControl.Top;
      if (Distance <= 0) or (Distance >= TextHeight + Gap) or
         (Distance > MulDiv(40, PPI, 96)) then Continue;
      LabelControl.AutoSize := False;
      LabelControl.SetBounds(LabelControl.Left, Field.Top - Gap - TextHeight,
        LabelControl.Width, TextHeight);
      Break;
    end;
  end;
end;

procedure TFrmPreferences.LayoutSettings(Sender: TObject);
  procedure PlaceIfChanged(Control: TControl; X, Y, W, H: Integer);
  begin
    if PlayerIsArabic and Assigned(Control.Parent) then
      X := Control.Parent.ClientWidth - X - W;
    if (Control.Left <> X) or (Control.Top <> Y) or
       (Control.Width <> W) or (Control.Height <> H) then
      Control.SetBounds(X, Y, W, H);
  end;
var W, H, Gap, Half, Margin: Integer; Group: TGroupBox; Child: TControl;
begin
  if FLayoutBusy or (FRightColumns=nil) then Exit;
  FLayoutBusy:=True;
  // Only the *settled* pass adjusts all tabs and the footer. Active frames
  // touch just the page currently on screen; never DisableAlign/EnableAlign
  // on the entire form 60 times/second (the original A11 jitter source).
  var ActiveOnly := Sender = FNavigationTimer;
  if not ActiveOnly then DisableAlign;
  try
  W := MulDiv(96, CurrentPPI, 96);
  H := MulDiv(32, CurrentPPI, 96);
  Gap := MulDiv(12, CurrentPPI, 96);
  if not ActiveOnly then
  begin
  if pnlBottom.Height <> H + Gap * 2 then pnlBottom.Height := H + Gap * 2;
  // The band spans the full window (PlayerChrome); keep the buttons the
  // same 18 px from both window edges.
  var Inset := MulDiv(6, CurrentPPI, 96);
  if pnlBottom.Left > 0 then Inset := 0;
  var CancelLeft := pnlBottom.ClientWidth - W - Gap - Inset;
  var ButtonStep := -(W + Gap);
  var SideWidth := MulDiv(262, CurrentPPI, 96) - Gap * 2;
  var FooterLeft := pnlLeft.Left - pnlBottom.Left + Gap;
  if PlayerIsArabic then
  begin
    CancelLeft := Gap + Inset;
    ButtonStep := W + Gap;
    FooterLeft := pnlBottom.ClientWidth - SideWidth - Gap - Inset;
  end;
  btnCancel.SetBounds(CancelLeft, Gap, W, H);
  btnSave.SetBounds(CancelLeft + ButtonStep, Gap, W, H);
  btnApply.SetBounds(CancelLeft + ButtonStep * 2, Gap, W, H);
  var ActionWidth := (SideWidth - Gap) div 2;
  if PlayerIsArabic then
  begin
    btnReset.Caption := Translate('Reset settings');
    var ResetWidth := SideWidth - Gap - ActionWidth;
    btnReset.SetBounds(FooterLeft, Gap, ResetWidth, H);
    FComponentsButton.SetBounds(FooterLeft + ResetWidth + Gap, Gap, ActionWidth, H);
  end
  else
  begin
    FComponentsButton.SetBounds(FooterLeft, Gap, ActionWidth, H);
    btnReset.SetBounds(FooterLeft + ActionWidth + Gap, Gap, SideWidth - Gap - ActionWidth, H);
  end;
  end;
  // Maintain a single continuous geometry for the native page. A13 kept
  // PageControlPages at the expanded width during the entire rail tween and
  // resized it by ~245px on the final frame. The page is a single HWND; its
  // active GroupBoxes and their existing interactive children follow below.
  // Geometry is calculated from the actual, already-interpolated pnlMain width.
  var PageH := Max(1, pnlMain.ClientHeight - FPageHeader.Height);
  var PageW := Max(1, pnlMain.ClientWidth);
  if (PageControlPages.Top <> FPageHeader.Height) or
     (PageControlPages.Width <> PageW) or (PageControlPages.Height <> PageH) then
    PageControlPages.SetBounds(PageControlPages.Left, FPageHeader.Height, PageW, PageH);
  if PlayerIsArabic then
  begin
    var HeaderWidth := Max(0, FPageHeader.ClientWidth - Gap * 4);
    if FPageTitle.Width <> HeaderWidth then FPageTitle.Width := HeaderWidth;
    if FPageHint.Width <> HeaderWidth then FPageHint.Width := HeaderWidth;
  end;
  LayoutNavigation;
  PositionPageMotion;
  if Assigned(FPageTitle) and Assigned(FPageHint) then
  begin
    // Fixed Cairo header: moving two VCL labels each frame created visible
    // text flicker. The content page itself performs the short entrance.
    var TitleLeft := MulDiv(22,CurrentPPI,96);
    var HintLeft := MulDiv(23,CurrentPPI,96);
    if FPageTitle.Left <> TitleLeft then FPageTitle.Left := TitleLeft;
    if FPageHint.Left <> HintLeft then FPageHint.Left := HintLeft;
  end;
  // Keep both columns aligned continuously with the current page width.
  // Effects retains its independent responsive layout.
  Margin := MulDiv(18, CurrentPPI, 96);

  for var P := 0 to PageControlPages.PageCount - 1 do
    if ((not ActiveOnly) or (P = PageControlPages.ActivePageIndex)) and (PageControlPages.Pages[P] <> FEffectsPage) and (PageControlPages.Pages[P] <> FUpdatePage) then
      for var I := 0 to PageControlPages.Pages[P].ControlCount - 1 do
        if PageControlPages.Pages[P].Controls[I] is TGroupBox then
        begin
          Group := TGroupBox(PageControlPages.Pages[P].Controls[I]);
          var PageWidth := PageControlPages.Pages[P].ClientWidth;
          var GroupWidth := System.Math.Max(0, PageWidth - Gap * 3);
          var GroupLeft := Gap;
          var DesignLeft := 0;
          if (not PlayerIsArabic) and FGroupDesignLeft.TryGetValue(Group, DesignLeft) then
            GroupLeft := MulDiv(DesignLeft, CurrentPPI, 96);
          if PlayerIsArabic then GroupLeft := PageWidth - GroupWidth - Gap;
          var GroupTop := Group.Top;
          var DesignTop := 0;
          if FGroupDesignTop.TryGetValue(Group, DesignTop) then
            GroupTop := MulDiv(DesignTop, CurrentPPI, 96);
          // Width, left column and right column share the same frame geometry.
          // Only values that actually changed issue SetBounds.
          if (Group.Left <> GroupLeft) or (Group.Top <> GroupTop) or
             (Group.Width <> GroupWidth) then
            Group.SetBounds(GroupLeft, GroupTop, GroupWidth, Group.Height);
          Half := Group.ClientWidth div 2;
          for var J := 0 to Group.ControlCount - 1 do
          begin
            Child := Group.Controls[J];
            if (Group = grpSpeedJump) or (Child = chkWheelVolume) or
               (Child = FEnterFullscreen) or (Child = tbDefaultVol) or
               (Child = lblDefVolVal) then Continue;
            var LogicalLeft := Child.Left;
            var ChildWidth := Child.Width;
            var Mirror := PlayerIsArabic and FDesignLeft.ContainsKey(Child);
            if Mirror then LogicalLeft := MulDiv(FDesignLeft[Child], CurrentPPI, 96);
            if (Group <> grpSpeedJump) and FRightColumns.Contains(Child) then
              LogicalLeft := Half + Margin div 2;
            if (Group = grpStartup) and (Child is TPlayerCheckBox) then
              ChildWidth := Max(0, Half - Margin * 3 div 2);
            if (Child is TPlayerDropList) and (Group <> grpSpeedJump) then
              if Child = cboUserAgent then
                ChildWidth := Group.ClientWidth - LogicalLeft - Margin
              else ChildWidth := Half - Margin * 3 div 2;
            if Mirror then
            begin
              if Child is TPlayerCheckBox then
                ChildWidth := Max(0, Min(ChildWidth, Group.ClientWidth - LogicalLeft - Margin));
              LogicalLeft := Max(0, Group.ClientWidth - LogicalLeft - ChildWidth);
            end;
            if (Child.Left <> LogicalLeft) or (Child.Width <> ChildWidth) then
              Child.SetBounds(LogicalLeft, Child.Top, ChildWidth, Child.Height);
          end;
        end;
  // Updates uses custom two-column controls; move the whole existing cards,
  // never remake or resize their interactive children during the entrance.
  if (FUpdatePage <> nil) and (PageControlPages.ActivePage = FUpdatePage) and
     (FPageMotionPage = FUpdatePage) then
    for var I := 0 to FUpdatePage.ControlCount - 1 do
      if FUpdatePage.Controls[I] is TGroupBox then
      begin
        var UpdateGroup := TGroupBox(FUpdatePage.Controls[I]);
        var UpdateTop := UpdateGroup.Top;
        var OriginalTop := 0;
        if FGroupDesignTop.TryGetValue(UpdateGroup, OriginalTop) then
        begin
          UpdateTop := MulDiv(OriginalTop, CurrentPPI, 96);
          if UpdateGroup.Top <> UpdateTop then UpdateGroup.Top := UpdateTop;
        end;
      end;
  if not ActiveOnly then chkWheelVolume.Caption := Translate('Mouse wheel adjusts volume');
  if (not ActiveOnly) or (PageControlPages.ActivePage = tabGeneral) then
  begin
    PlaceIfChanged(chkWheelVolume, Margin, chkWheelVolume.Top,
      grpMouse.ClientWidth div 2-Margin*2, chkWheelVolume.Height);
    PlaceIfChanged(FEnterFullscreen, grpMouse.ClientWidth div 2+Margin div 2,
      FEnterFullscreen.Top, grpMouse.ClientWidth div 2-Margin*2, FEnterFullscreen.Height);
  end;
  if Assigned(tbDefaultVol) and ((not ActiveOnly) or (grpVolumeDef.Parent=PageControlPages.ActivePage)) then begin
  PlaceIfChanged(tbDefaultVol, Margin, tbDefaultVol.Top,
    grpVolumeDef.ClientWidth - Margin * 2 - MulDiv(64, CurrentPPI, 96), tbDefaultVol.Height);
  PlaceIfChanged(lblDefVolVal, grpVolumeDef.ClientWidth - Margin - MulDiv(48, CurrentPPI, 96),
    lblDefVolVal.Top, lblDefVolVal.Width, lblDefVolVal.Height);
  end;
  if Assigned(cboJumpShort) and ((not ActiveOnly) or (grpSpeedJump.Parent=PageControlPages.ActivePage)) then begin
  // This section has three columns, not the two-column layout used elsewhere.
  W := (grpSpeedJump.ClientWidth - Margin * 2 - Gap * 2) div 3;
  PlaceIfChanged(cboJumpShort, Margin, cboJumpShort.Top, W, cboJumpShort.Height);
  PlaceIfChanged(cboJumpMedium, Margin + W + Gap, cboJumpMedium.Top, W, cboJumpMedium.Height);
  PlaceIfChanged(cboJumpLong, Margin + (W + Gap) * 2, cboJumpLong.Top, W, cboJumpLong.Height);
  lblJumpShort.Left := cboJumpShort.Left;
  lblJumpMedium.Left := cboJumpMedium.Left;
  lblJumpLong.Left := cboJumpLong.Left;
  end;
  SpaceFieldLabels(PageControlPages, CurrentPPI);
  finally
    if not ActiveOnly then EnableAlign;
    FLayoutBusy := False;
  end;
end;

destructor TFrmPreferences.Destroy;
begin
  OnResize:=nil; OnShow:=nil; OnHide:=nil;
  DetachEffects(nil);
  if Assigned(FNavigationTimer) then FNavigationTimer.Enabled := False;
  FreeAndNil(FGroupDesignLeft);
  FreeAndNil(FGroupDesignTop);
  FreeAndNil(FDesignLeft);
  FreeAndNil(FRightColumns);
  inherited;
end;

procedure TFrmPreferences.AttachEffects(Sender: TObject);
begin
  if not Showing or (FNavigation = nil) or (FEffectsPage = nil) or
     (FNavigation.ItemIndex < FEffectsPage.PageIndex) then Exit;
  PrepareEffects;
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
    FrmEffects.pnlBottom.Visible := False;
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
  FrmEffects.pnlBottom.Visible := True;
end;

function TFrmPreferences.GetIniPath: string;
begin
  Result := ExtractFilePath(ParamStr(0)) + 'VLCModern.ini';
end;

procedure AirSections(Page: TWinControl; PPI: Integer);
var Fresh: TList<TGroupBox>;
begin
  Fresh := TList<TGroupBox>.Create;
  try
    // Top to bottom, so growth above pushes the sections below it. Page.Tag
    // carries that growth to sections created later (AdvancedSettings).
    for var I := 0 to Page.ControlCount - 1 do
      if (Page.Controls[I] is TGroupBox) and
         (TGroupBox(Page.Controls[I]).HelpKeyword <> 'aired') then
      begin
        var Index := 0;
        while (Index < Fresh.Count) and (Fresh[Index].Top <= Page.Controls[I].Top) do Inc(Index);
        Fresh.Insert(Index, TGroupBox(Page.Controls[I]));
      end;
    for var Group in Fresh do
    begin
      Group.HelpKeyword := 'aired';
      Group.Top := Group.Top + Page.Tag;
      // Only a field label sits tight under the title; check boxes have room.
      var First: TControl := nil;
      var Bottom := 0;
      for var J := 0 to Group.ControlCount - 1 do
      begin
        if (First = nil) or (Group.Controls[J].Top < First.Top) then First := Group.Controls[J];
        Bottom := System.Math.Max(Bottom, Group.Controls[J].BoundsRect.Bottom);
      end;
      if not (First is TLabel) then Continue;
      var Shift := MulDiv(6, PPI, 96);
      var Grow := System.Math.Max(0, Bottom + Shift + MulDiv(6, PPI, 96) - Group.Height);
      Group.DisableAlign;
      try
        Group.Height := Group.Height + Grow;
        for var J := 0 to Group.ControlCount - 1 do
          Group.Controls[J].Top := Group.Controls[J].Top + Shift;
      finally
        Group.EnableAlign;
      end;
      Page.Tag := Page.Tag + Grow;
    end;
  finally
    Fresh.Free;
  end;
end;

procedure TFrmPreferences.RememberColumns(Page:TTabSheet);
begin
  if FRightColumns=nil then Exit;
  AirSections(Page, CurrentPPI);
  for var I:=0 to Page.ControlCount-1 do
    if Page.Controls[I] is TGroupBox then
    begin
      var Group:=TGroupBox(Page.Controls[I]);
      if Assigned(FGroupDesignTop) and not FGroupDesignTop.ContainsKey(Group) then
        FGroupDesignTop.Add(Group, MulDiv(Group.Top, 96, CurrentPPI));
      if Assigned(FGroupDesignLeft) and not FGroupDesignLeft.ContainsKey(Group) then
        FGroupDesignLeft.Add(Group, MulDiv(Group.Left, 96, CurrentPPI));
      for var J := 0 to Group.ControlCount - 1 do
      begin
        var Child := Group.Controls[J];
        if FDesignLeft.ContainsKey(Child) then Continue;
        FDesignLeft.Add(Child, MulDiv(Child.Left, 96, CurrentPPI));
        if Child.Left >= MulDiv(250, CurrentPPI, 96) then FRightColumns.Add(Child);
      end;
    end;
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
    if PageIndex=1 then begin
      cboResume.Items[0]:='Resume automatically'; cboResume.Items[1]:='Ask before resuming';
      cboResume.Items[2]:='Always start from the beginning';
    end;
    LoadPagePreferences(PageIndex);
    if not FPreparingAdvanced then
    begin
      LocalizeControls(Page);
      PreparePlayerPageAppearance(Page, True);
      RememberColumns(Page);
      LayoutSettings(nil);
    end;
  end;
  if (PageIndex in [2,3,4,7,8,9]) and (FAdvanced=nil) and not FPreparingAdvanced then
  begin
    FPreparingAdvanced:=True;
    try
      EnsurePage(2); EnsurePage(3); EnsurePage(4);
      FAdvanced:=TAdvancedSettings.CreatePages(Self,tabVideo,tabAudio,tabSubtitles,
        PageControlPages.Pages[7], PageControlPages.Pages[8], PageControlPages.Pages[9]);
      chkAspectAuto.Visible:=False;
      Store:=TAppSettings.Create(GetIniPath);
      try FAdvanced.Load(Store); finally Store.Free; end;
      for var I := 2 to 9 do
      begin
        LocalizeControls(PageControlPages.Pages[I]);
        PreparePlayerPageAppearance(PageControlPages.Pages[I], True);
        RememberColumns(PageControlPages.Pages[I]);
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
end;

procedure TFrmPreferences.PrepareInitialPages;
begin
  for var I := 1 to 3 do PrepareNextPage;
end;

procedure TFrmPreferences.PrepareActivePage(Sender:TObject);
begin
  EnsurePage(PageControlPages.ActivePageIndex);
  // An offscreen tab may still have its previous width after sidebar motion.
  // Size only the newly selected tab now, instead of resizing all hidden tabs
  // during the rail animation or forcing a full layout at the final tick.
  if Assigned(FNavigationTimer) and Assigned(FRightColumns) then
    LayoutSettings(FNavigationTimer);
  SpaceFieldLabels(PageControlPages, CurrentPPI);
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
    if (PageIndex < 0) and Assigned(FUpdatePage) then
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

    end;
    // Video
    if ((PageIndex<0) or (PageIndex=2)) and FPageLoaded[2] then begin
    cboHwAccel.ItemIndex := Ini.ReadInteger('Video', 'HwAccel', 0);
    chkZeroCopy.Checked := Ini.ReadBool('Video', 'ZeroCopy', True);
    cboVout.ItemIndex := Ini.ReadInteger('Video', 'Vout', 0);
    cboDeinterlace.ItemIndex := Ini.ReadInteger('Video', 'Deinterlace', 1);
    chkAspectAuto.Checked := Ini.ReadBool('Video', 'AspectAuto', True);

    end;
    // Audio
    if ((PageIndex<0) or (PageIndex=3)) and FPageLoaded[3] then begin
    cboAout.ItemIndex := Ini.ReadInteger('Audio', 'Aout', 0);
    cboChannels.ItemIndex := Ini.ReadInteger('Audio', 'ChannelMode', 0);
    chkRememberVolume.Checked := Ini.ReadBool('Audio', 'RememberVolume', True);
    chkNormalizer.Checked := Ini.ReadBool('Audio', 'Normalizer', False);
    chkListenBrainz.Checked := Ini.ReadBool('Audio', 'ListenBrainzEnabled', False);
    tbDefaultVol.Position := Ini.ReadInteger('Audio', 'DefaultVolume', 100);
    lblDefVolVal.Caption := Format('%d%%', [tbDefaultVol.Position]);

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
    cboNetCache.ItemIndex := Ini.ReadInteger('Network', 'CacheBuffer', 1);
    cboLiveEdge.ItemIndex := Ini.ReadInteger('Network', 'LiveEdge', 0);
    chkHlsHardware.Checked := Ini.ReadBool('Network', 'HlsHardware', True);
    SelectStoredChoice(cboUserAgent,Ini.ReadString('Network', 'UserAgent', 'VLC/3.0.18 LibVLC/3.0.18'));
    chkPassReferer.Checked := Ini.ReadBool('Network', 'PassReferer', True);
    chkKeepIPTVOpen.Checked := Ini.ReadBool('Network', 'KeepIPTVOpen', False);

    end;
    // Associations
    if ((PageIndex<0) or (PageIndex=6)) and FPageLoaded[6] then begin
    chkAssocVideo.Checked := Ini.ReadBool('Associations', 'Video', True);
    chkAssocAudio.Checked := Ini.ReadBool('Associations', 'Audio', True);
    chkAssocPlaylists.Checked := Ini.ReadBool('Associations', 'Playlists', True);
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
    if Assigned(FUpdatePage) then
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

    end;
    // Video
    if FPageLoaded[2] then begin
    Ini.WriteInteger('Video', 'HwAccel', cboHwAccel.ItemIndex);
    Ini.WriteBool('Video', 'ZeroCopy', chkZeroCopy.Checked);
    Ini.WriteInteger('Video', 'Vout', cboVout.ItemIndex);
    Ini.WriteInteger('Video', 'Deinterlace', cboDeinterlace.ItemIndex);
    Ini.WriteBool('Video', 'AspectAuto', chkAspectAuto.Checked);

    end;
    // Audio
    if FPageLoaded[3] then begin
    Ini.WriteInteger('Audio', 'Aout', cboAout.ItemIndex);
    Ini.WriteInteger('Audio', 'ChannelMode', cboChannels.ItemIndex);
    Ini.WriteBool('Audio', 'RememberVolume', chkRememberVolume.Checked);
    Ini.WriteBool('Audio', 'Normalizer', chkNormalizer.Checked);
    Ini.WriteBool('Audio', 'ListenBrainzEnabled', chkListenBrainz.Checked);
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
    Ini.WriteInteger('Network', 'CacheBuffer', cboNetCache.ItemIndex);
    Ini.WriteInteger('Network', 'LiveEdge', cboLiveEdge.ItemIndex);
    Ini.WriteBool('Network', 'HlsHardware', chkHlsHardware.Checked);
    Ini.WriteString('Network', 'UserAgent', cboUserAgent.Text);
    Ini.WriteBool('Network', 'PassReferer', chkPassReferer.Checked);
    Ini.WriteBool('Network', 'KeepIPTVOpen', chkKeepIPTVOpen.Checked);

    end;
    // Associations
    if FPageLoaded[6] then begin
    Ini.WriteBool('Associations', 'Video', chkAssocVideo.Checked);
    Ini.WriteBool('Associations', 'Audio', chkAssocAudio.Checked);
    Ini.WriteBool('Associations', 'Playlists', chkAssocPlaylists.Checked);
    end;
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
  ModalResult := mrOk;
end;

procedure TFrmPreferences.btnCancelClick(Sender: TObject);
begin
  LoadPreferences;
  ModalResult := mrCancel;
end;

procedure TFrmPreferences.btnResetClick(Sender: TObject);
begin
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
  chkAspectAuto.Checked := True;

  cboAout.ItemIndex := 0;
  cboChannels.ItemIndex := 0;
  chkRememberVolume.Checked := True;
  chkNormalizer.Checked := False;
  chkListenBrainz.Checked := False;
  tbDefaultVol.Position := 100;
  lblDefVolVal.Caption := '100%';

  SelectStoredChoice(cboSubFont,'Segoe UI');
  cboSubSize.ItemIndex := 1;
  cboSubEncoding.ItemIndex := 0;
  chkSubBold.Checked := True;
  chkSubAutoLoad.Checked := True;

  cboNetCache.ItemIndex := 1;
  cboLiveEdge.ItemIndex := 0;
  chkHlsHardware.Checked := True;
  SelectStoredChoice(cboUserAgent,'VLC/3.0.18 LibVLC/3.0.18');
  chkPassReferer.Checked := True;
  chkKeepIPTVOpen.Checked := False;

  if Assigned(FAdvanced) then FAdvanced.Reset;
  PlayerMessage('Default settings restored. Select Apply or OK to save.');
end;

procedure TFrmPreferences.btnRegisterAssocClick(Sender:TObject);
begin
  var Count:=RegisterPlayerAssociations(ParamStr(0),chkAssocVideo.Checked,chkAssocAudio.Checked,chkAssocPlaylists.Checked);
  if Count=0 then PlayerMessage('Select at least one media group to register.')
  else PlayerMessage('VLC Modern is available in Open with. Choose your default player in Windows Settings.');
end;

end.
