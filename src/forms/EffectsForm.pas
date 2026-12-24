unit EffectsForm;

interface

uses PlayerChrome, SettingsStore,
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Classes,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls,
  Vcl.ComCtrls, Vcl.ExtCtrls, LibVLC, CurvedControls, ComboMenus, IconSets, EffectsView, SettingsStages;

type
  TFrmEffects = class(TPlayerWindow)
    PageControl1: TPageControl;
    tabAudio: TTabSheet;
    tabVideo: TTabSheet;
    tabSync: TTabSheet;

    // Audio Tab sub-pages
    PageControlAudio: TPageControl;
    tabEQ: TTabSheet;
    tabCompressor: TTabSheet;
    tabSpatializer: TTabSheet;
    tabStereoWidener: TTabSheet;

    // Equalizer Controls
    pnlAudioTop: TPanel;
    chkEnableEQ: TPlayerCheckBox;
    chk2Pass: TPlayerCheckBox;
    lblPreset: TLabel;
    cboPresets: TPlayerDropList;
    btnResetEQ: TPlayerTextButton;
    pnlBands: TPanel;
    lblPreamp: TLabel;
    lblPreampVal: TLabel;
    tbPreamp: TPlayerSlider;
    tbBand0: TPlayerSlider;
    tbBand1: TPlayerSlider;
    tbBand2: TPlayerSlider;
    tbBand3: TPlayerSlider;
    tbBand4: TPlayerSlider;
    tbBand5: TPlayerSlider;
    tbBand6: TPlayerSlider;
    tbBand7: TPlayerSlider;
    tbBand8: TPlayerSlider;
    tbBand9: TPlayerSlider;
    lblBand0: TLabel;
    lblBand1: TLabel;
    lblBand2: TLabel;
    lblBand3: TLabel;
    lblBand4: TLabel;
    lblBand5: TLabel;
    lblBand6: TLabel;
    lblBand7: TLabel;
    lblBand8: TLabel;
    lblBand9: TLabel;

    // Sub-tab toggles
    chkEnableCompressor: TPlayerCheckBox;
    chkEnableSpatializer: TPlayerCheckBox;
    chkEnableWidener: TPlayerCheckBox;

    // Video Tab
    pnlVideoAdjust: TPanel;
    chkEnableAdjust: TPlayerCheckBox;
    lblContrast: TLabel;
    lblContrastVal: TLabel;
    tbContrast: TPlayerSlider;
    lblBrightness: TLabel;
    lblBrightnessVal: TLabel;
    tbBrightness: TPlayerSlider;
    lblHue: TLabel;
    lblHueVal: TLabel;
    tbHue: TPlayerSlider;
    lblSaturation: TLabel;
    lblSaturationVal: TLabel;
    tbSaturation: TPlayerSlider;
    lblGamma: TLabel;
    lblGammaVal: TLabel;
    tbGamma: TPlayerSlider;
    btnResetVideo: TPlayerTextButton;

    // Sync Tab
    pnlSync: TPanel;
    grpAudioSync: TGroupBox;
    lblAudioDelay: TLabel;
    lblAudioDelayVal: TLabel;
    tbAudioDelay: TPlayerSlider;
    btnAudioDelayMinus: TPlayerTextButton;
    btnAudioDelayPlus: TPlayerTextButton;
    grpSubSync: TGroupBox;

    lblSubDelay: TLabel;
    lblSubDelayVal: TLabel;
    tbSubDelay: TPlayerSlider;
    btnSubDelayMinus: TPlayerTextButton;
    btnSubDelayPlus: TPlayerTextButton;

    pnlBottom: TPanel;
    btnSave: TPlayerTextButton;
    btnClose: TPlayerTextButton;

    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure chkEnableEQClick(Sender: TObject);
    procedure cboPresetsChange(Sender: TObject);
    procedure tbPreampChange(Sender: TObject);
    procedure tbBandChange(Sender: TObject);
    procedure btnResetEQClick(Sender: TObject);

    procedure chkEnableAdjustClick(Sender: TObject);
    procedure tbVideoAdjustChange(Sender: TObject);
    procedure btnResetVideoClick(Sender: TObject);

    procedure tbAudioDelayChange(Sender: TObject);
    procedure btnAudioDelayMinusClick(Sender: TObject);
    procedure btnAudioDelayPlusClick(Sender: TObject);
    procedure tbSubDelayChange(Sender: TObject);
    procedure btnSubDelayMinusClick(Sender: TObject);
    procedure btnSubDelayPlusClick(Sender: TObject);

    procedure btnSaveClick(Sender: TObject);
    procedure btnCloseClick(Sender: TObject);

    procedure chkEnableCompressorClick(Sender: TObject);
    procedure chkEnableSpatializerClick(Sender: TObject);
    procedure chkEnableWidenerClick(Sender: TObject);
    procedure OnGenericSliderChange(Sender: TObject);

  protected
    procedure CreateParams(var Params: TCreateParams); override;
  private
    FEqualizer: Plibvlc_equalizer_t;
    FBands: array[0..9] of TPlayerSlider;
    FCompressorControls: TList;
    FSpatializerControls: TList;
    FWidenerControls: TList;
    FUpdatingUI: Boolean;
    FPrepareEmbedded: Boolean;
    FBar: TEffectsBar;
    FView: TEqualizerView;
    FBarEmbedded: Boolean;
    FKeeper: TTimer;                 // a window of its own keeps every change at once
    FKept, FSeen: string;
    FHeads: TArray<TEffectHead>; // in the order of the bar
    FCards: TArray<TEffectCards>; // all pages after the equalizer
    // Picture and timing as they stand inside Settings.
    FStages: TArray<TGroupBox>;
    FAdjustSwitch: TPlayerCheckBox;
    FColours: TColourPicture;
    FLooks: TLookStrip;
    FTuning: TEffectCards;
    FTiming: TTimingPicture;
    FDelays: array[0..1] of TDelayBoard;
    FLooking: Boolean;
    procedure BuildStages;
    procedure ShowStages;
    procedure SwitchAdjust(Sender: TObject);
    procedure PickLook(Sender: TObject);
    function CurrentColours: TColours;
    procedure RefreshViews;
    procedure ResetCards(Sender: TObject);
    procedure BuildPremiumViews;
    procedure BarChange(Sender: TObject);
    procedure SyncBar(Sender: TObject);
    procedure ShowResetNotice;
    procedure LayoutEffects(Sender: TObject);
    procedure BuildAudioSubTabs;
    procedure ApplyEqualizer;
    procedure SyncUIFromEqualizer;
    procedure ApplyVideoAdjustments;
    procedure LoadEffects;
    procedure StoreEffects(Quiet: Boolean);
    function Choices: string;
    procedure KeepChoices(Sender: TObject);
    procedure CMDialogKey(var Msg: TCMDialogKey); message CM_DIALOGKEY;
  public
    constructor CreateForEmbedding(AOwner: TComponent);
    procedure AfterConstruction; override;
    procedure DoShow; override;
    procedure DoHide; override;
    procedure InitializeWithPlayer;
    procedure PrepareEffectTabs;
    procedure SyncSyncTab;
    procedure ApplyPresetIndex(AIndex: Integer);
    function RestoreSavedEQ(Enabled: Boolean): Boolean;
    function CaptureProfileEQ(out Preamp: Single; out Bands: TArray<Single>): Boolean;
    function ApplyProfileEQ(Preamp: Single; const Bands: TArray<Single>; Enabled: Boolean): Boolean;
  end;

var
  FrmEffects: TFrmEffects;

implementation

uses PageTransitions, PlayerDialogs, MainForm, SettingsCards, System.IniFiles, System.Math, PlayerLanguage;

{$R *.dfm}

constructor TFrmEffects.CreateForEmbedding(AOwner: TComponent);
begin
  FPrepareEmbedded := True;
  inherited Create(AOwner);
end;

procedure TFrmEffects.AfterConstruction;
begin
  inherited;
  DisableAlign;
  try
    LoadEffects;
    BorderStyle := bsSizeable;
    Constraints.MinWidth := MulDiv(720, CurrentPPI, 96);
    Constraints.MinHeight := MulDiv(450, CurrentPPI, 96);
    pnlBottom.Visible := False;
    ClientWidth := MulDiv(760, CurrentPPI, 96);
    ClientHeight := MulDiv(470, CurrentPPI, 96);
    BuildPremiumViews;
  finally
    EnableAlign;
  end;
  OnResize := LayoutEffects;
  if not FPrepareEmbedded then
  begin
    ApplyPlayerAppearance(Self);
    PrepareEffectTabs;
    LayoutEffects(nil);
  end;
end;

procedure TFrmEffects.RefreshViews;
begin
  for var Head in FHeads do Head.Refresh;
  for var Cards in FCards do Cards.Refresh;
  if FView <> nil then FView.Refresh;
  ShowStages;
end;

function TFrmEffects.CurrentColours: TColours;
begin
  Result.Contrast := tbContrast.Position;
  Result.Brightness := tbBrightness.Position;
  Result.Hue := tbHue.Position;
  Result.Saturation := tbSaturation.Position;
  Result.Gamma := tbGamma.Position;
end;

procedure TFrmEffects.ShowStages;
begin
  if FStages = nil then Exit;
  FAdjustSwitch.Checked := chkEnableAdjust.Checked;
  // Switched off, the picture is what it always was.
  FColours.Colours := Looks[0];
  if chkEnableAdjust.Checked then FColours.Colours := CurrentColours;
  FColours.Invalidate;
  if chkEnableAdjust.Checked then FLooks.Match(CurrentColours) else FLooks.ItemIndex := 0;
  FTuning.Refresh;
  FTiming.Refresh;
  for var Board in FDelays do Board.Refresh;
end;

procedure TFrmEffects.SwitchAdjust(Sender: TObject);
begin
  if chkEnableAdjust.Checked <> FAdjustSwitch.Checked then chkEnableAdjust.Checked := FAdjustSwitch.Checked;
end;

procedure TFrmEffects.PickLook(Sender: TObject);
begin
  var Look := FLooks.Chosen;
  if not chkEnableAdjust.Checked and (FLooks.ItemIndex > 0) then chkEnableAdjust.Checked := True;
  tbContrast.Position := Look.Contrast;
  tbBrightness.Position := Look.Brightness;
  tbHue.Position := Look.Hue;
  tbSaturation.Position := Look.Saturation;
  tbGamma.Position := Look.Gamma;
end;

procedure TFrmEffects.BuildStages;

  function Group(Page: TTabSheet; const Caption: string; Glyph: TUiGlyph): TGroupBox;
  begin
    Result := TGroupBox.Create(Self);
    Result.Parent := Page;
    Result.Caption := Translate(Caption);
    if PlayerIsArabic then Result.BiDiMode := bdRightToLeftReadingOnly;
    Result.SetBounds(0, Length(FStages) * 10, 400, 100); // the order on the page
    MakeCard(Result, Glyph);
    FStages := FStages + [Result];
  end;

  function Value(Slider: TPlayerSlider; Name, Shown: TLabel; Default: Integer): TEffectCard;
  begin
    Result.Slider := Slider; Result.Name := Translate(Name.Caption); Result.Value := Shown;
    Result.Default := Default; Result.Step := 0; Result.Glyph := ugAudio;
  end;

begin
  var Card := Group(tabVideo, 'Preview', ugEye);
  FColours := TColourPicture.Create(Self);
  ShowInCard(Card, FColours, False, 140, 420);
  FAdjustSwitch := TPlayerCheckBox.Create(Self);
  FAdjustSwitch.Caption := Translate('Adjust the picture');
  FAdjustSwitch.Checked := chkEnableAdjust.Checked;
  FAdjustSwitch.OnClick := SwitchAdjust;
  CornerInCard(Card, FAdjustSwitch);
  Card := Group(tabVideo, 'Ready-made looks', ugWand);
  FLooks := TLookStrip.Create(Self);
  FLooks.OnPick := PickLook;
  ShowInCard(Card, FLooks, False, 92, 92);
  Card := Group(tabVideo, 'Fine tuning', ugOptions);
  FTuning := TEffectCards.Create(Self);
  FTuning.Inside := True;
  FTuning.Attach([Value(tbBrightness, lblBrightness, lblBrightnessVal, 100),
    Value(tbContrast, lblContrast, lblContrastVal, 100), Value(tbSaturation, lblSaturation, lblSaturationVal, 100),
    Value(tbGamma, lblGamma, lblGammaVal, 100), Value(tbHue, lblHue, lblHueVal, 0)], 3, epNone);
  ShowInCard(Card, FTuning, False, 112, 112);

  Card := Group(tabSync, 'How they reach you', ugEye);
  FTiming := TTimingPicture.Create(Self);
  FTiming.Sliders[0] := tbAudioDelay;
  FTiming.Sliders[1] := tbSubDelay;
  ShowInCard(Card, FTiming, False, 126, 300);
  for var I := 0 to 1 do
  begin
    FDelays[I] := TDelayBoard.Create(Self);
    if I = 0 then
    begin
      Card := Group(tabSync, 'Sound', ugAudio);
      FDelays[I].Slider := tbAudioDelay;
      FDelays[I].Sooner := Translate('The sound comes %s sooner');
      FDelays[I].Later := Translate('The sound comes %s later');
    end
    else
    begin
      Card := Group(tabSync, 'Subtitles', ugCaptions);
      FDelays[I].Slider := tbSubDelay;
      FDelays[I].Sooner := Translate('The subtitles come %s sooner');
      FDelays[I].Later := Translate('The subtitles come %s later');
    end;
    PairCard(Card);
    ShowInCard(Card, FDelays[I], False, 122, 150);
  end;
  Card := Group(tabSync, 'While you watch', ugKeyboard);
  var Strip := TKeyStrip.Create(Self);
  Strip.Names := [Translate('Sound'), Translate('Subtitles'), Translate('Back to zero')];
  Strip.Keys := ['J K', 'G H', 'Shift J G'];
  ShowInCard(Card, Strip, False, 38, 38);
end;

procedure TFrmEffects.ResetCards(Sender: TObject);
begin
  for var Cards in FCards do
    if Cards.Parent = TControl(Sender).Parent then Cards.ResetAll;
  ShowResetNotice;
end;

procedure TFrmEffects.ShowResetNotice;
begin
  for var Head in FHeads do
    if Head.Showing then Head.Tell(Translate('Defaults restored'));
end;

procedure TFrmEffects.LayoutEffects(Sender: TObject);
begin
  if FHeads = nil then Exit;
  SyncBar(Self);
  cboPresets.BoundsRect := FHeads[0].FreeRect;
  var Embedded := Parent <> nil;
  if Embedded and (FStages = nil) then
  begin
    BuildStages;
    ShowStages;
    for var Page in [tabVideo, tabSync] do
    begin
      LocalizeControls(Page);
      PreparePlayerPageAppearance(Page, True);
    end;
  end;
  if FStages = nil then Exit;
  // The window of its own keeps its heads and cards.
  for var Stage in FStages do Stage.Visible := Embedded;
  for var I := 4 to 5 do FHeads[I].Visible := not Embedded;
  for var I := 3 to 4 do FCards[I].Visible := not Embedded;
  if Embedded and HandleAllocated and ((PageControl1.ActivePage = tabVideo) or (PageControl1.ActivePage = tabSync)) then
    ArrangeCards(PageControl1.ActivePage, PlayerIsArabic, 0,
      PageControl1.ActivePage.ClientOrigin.X - Parent.ClientOrigin.X);
end;

// One bar on top holds every page; the two rows of tabs behind it are not shown.
procedure TFrmEffects.BuildPremiumViews;

  procedure Air(Control: TControl; Top, Bottom: Integer);
  begin
    Control.AlignWithMargins := True;
    // The audio pages stand one frame deeper; all cards end on the edges of the bar.
    var Side := 2;
    if Control.Parent.Parent = PageControl1 then begin Side := 5; if Top < 10 then Inc(Top, 5); end;
    Side := MulDiv(Side, CurrentPPI, 96);
    Control.Margins.SetBounds(Side, MulDiv(Top, CurrentPPI, 96), Side, MulDiv(Bottom, CurrentPPI, 96));
  end;

  function AddHead(Page: TTabSheet; Glyph: TUiGlyph; const Title, Hint: string; Toggle, Chip: TPlayerCheckBox;
    OnReset: TNotifyEvent): TEffectHead;
  begin
    for var I := 0 to Page.ControlCount - 1 do Page.Controls[I].Visible := False;
    Result := TEffectHead.Create(Self);
    Result.Parent := Page;
    Air(Result, 6, 0);
    Result.Height := MulDiv(66, CurrentPPI, 96);
    Result.Align := alTop;
    Result.Setup(Glyph, Translate(Title), Translate(Hint), Toggle, Chip, OnReset);
    FHeads := FHeads + [Result];
  end;

  procedure PlaceBody(Page: TTabSheet; Body: TControl);
  begin
    Body.Parent := Page;
    Air(Body, 10, 10);
    Body.Align := alClient;
  end;

  procedure AddCards(Page: TTabSheet; const Items: TArray<TEffectCard>; Columns: Integer; Picture: TEffectPicture);
  begin
    var Cards := TEffectCards.Create(Self);
    PlaceBody(Page, Cards);
    Cards.Attach(Items, Columns, Picture);
    FCards := FCards + [Cards];
  end;

  function Card(Slider: TPlayerSlider; Name, Value: TLabel; Default: Integer; Step: Integer = 0;
    Glyph: TUiGlyph = ugAudio): TEffectCard;
  begin
    Result.Slider := Slider; Result.Name := Translate(Name.Caption); Result.Value := Value;
    Result.Default := Default; Result.Step := Step; Result.Glyph := Glyph;
  end;

  function RowCards(List: TList): TArray<TEffectCard>;
  begin
    Result := nil;
    for var I := 0 to List.Count div 3 - 1 do
    begin
      var Slider := TPlayerSlider(List[I * 3 + 1]);
      Result := Result + [Card(Slider, TLabel(List[I * 3]), TLabel(List[I * 3 + 2]), Slider.HelpContext)];
    end;
  end;

begin
  for var Pages in [PageControl1, PageControlAudio] do
  begin
    var Active := Pages.ActivePage;
    for var I := 0 to Pages.PageCount - 1 do Pages.Pages[I].TabVisible := False;
    Pages.ActivePage := Active;
    Pages.OnChange := SyncBar;
  end;
  FBar := TEffectsBar.Create(Self);
  FBar.Parent := Self;
  FBar.AlignWithMargins := True;
  FBar.Margins.SetBounds(MulDiv(8, CurrentPPI, 96), MulDiv(8, CurrentPPI, 96), MulDiv(8, CurrentPPI, 96), 0);
  FBar.Height := MulDiv(44, CurrentPPI, 96);
  FBar.Align := alTop;
  FBar.TabOrder := 0;
  FBar.OnChange := BarChange;

  var Names: TArray<string> := [];
  for var L in TArray<TLabel>.Create(lblPreamp, lblBand0, lblBand1, lblBand2, lblBand3, lblBand4,
    lblBand5, lblBand6, lblBand7, lblBand8, lblBand9) do Names := Names + [Translate(L.Caption)];

  var EqualizerHead := AddHead(tabEQ, ugEqualizer, 'Equalizer', 'Shape the sound to your taste.',
    chkEnableEQ, chk2Pass, btnResetEQClick);
  FHeads[0].OnResize := LayoutEffects;
  EqualizerHead.Room := 210;
  cboPresets.Parent := EqualizerHead;
  cboPresets.Visible := True;
  cboPresets.OnCard := True;
  FView := TEqualizerView.Create(Self);
  FView.Attach([tbPreamp, tbBand0, tbBand1, tbBand2, tbBand3, tbBand4, tbBand5, tbBand6, tbBand7,
    tbBand8, tbBand9], Names);
  PlaceBody(tabEQ, FView);

  AddHead(tabCompressor, ugCompressor, 'Compressor', 'Evens out loud and quiet parts.', chkEnableCompressor, nil, ResetCards);
  AddCards(tabCompressor, RowCards(FCompressorControls), 2, epCompressor);
  AddHead(tabSpatializer, ugSpatial, 'Spatializer', 'Adds the feel of a real room.', chkEnableSpatializer, nil, ResetCards);
  AddCards(tabSpatializer, RowCards(FSpatializerControls), 2, epRoom);
  AddHead(tabStereoWidener, ugWidener, 'Stereo Widener', 'Spreads the sound wider around you.', chkEnableWidener, nil, ResetCards);
  AddCards(tabStereoWidener, RowCards(FWidenerControls), 2, epWide);

  AddHead(tabVideo, ugPicture, 'Video Effects', 'Adjust the picture to suit your display.', chkEnableAdjust, nil, btnResetVideoClick);
  AddCards(tabVideo, [
    Card(tbContrast, lblContrast, lblContrastVal, 100), Card(tbBrightness, lblBrightness, lblBrightnessVal, 100),
    Card(tbHue, lblHue, lblHueVal, 0), Card(tbSaturation, lblSaturation, lblSaturationVal, 100),
    Card(tbGamma, lblGamma, lblGammaVal, 100)], 2, epImage);

  AddHead(tabSync, ugSync, 'Synchronization', 'Keep audio and subtitles in time with the video.', nil, nil, ResetCards);
  AddCards(tabSync, [Card(tbAudioDelay, lblAudioDelay, lblAudioDelayVal, 0, 50, ugAudio),
    Card(tbSubDelay, lblSubDelay, lblSubDelayVal, 0, 50, ugCaptions)], 1, epNone);
  SyncBar(nil);
end;

procedure TFrmEffects.BarChange(Sender: TObject);
begin
  if FBar.ItemIndex > 3 then SelectPageAnimated(PageControl1, FBar.ItemIndex - 3)
  else
  begin
    SelectPageAnimated(PageControl1, 0);
    SelectPageAnimated(PageControlAudio, FBar.ItemIndex);
  end;
end;

// Inside Settings the list at the side already chooses audio, picture or sync,
// so the bar shows the audio pages only.
procedure TFrmEffects.SyncBar(Sender: TObject);
begin
  if FBar = nil then Exit;
  var Embedded := Parent <> nil;
  if (FBarEmbedded <> Embedded) or (Sender = nil) then
  begin
    FBarEmbedded := Embedded;
    var Captions: TArray<string> := [Translate('Equalizer'), Translate('Compressor'), Translate('Spatializer'),
      Translate('Stereo Widener')];
    if not Embedded then Captions := Captions + [Translate('Video'), Translate('Synchronization')];
    FBar.SetItems(Captions, [ugEqualizer, ugCompressor, ugSpatial, ugWidener, ugPicture, ugSync]);
  end;
  var Page := Max(0, PageControl1.ActivePageIndex);
  FBar.Visible := not Embedded or (Page = 0);
  if (Sender <> Self) and Embedded and (Page > 0) then LayoutEffects(Self);
  if Page > 0 then FBar.ItemIndex := Page + 3 else FBar.ItemIndex := Max(0, PageControlAudio.ActivePageIndex);
end;

procedure TFrmEffects.DoShow;
begin
  SyncBar(Self);
  inherited;
  if Parent <> nil then Exit; // inside Settings its OK decides
  FKept := Choices;
  FSeen := FKept;
  if FKeeper = nil then
  begin
    FKeeper := TTimer.Create(Self);
    FKeeper.Interval := 450;
    FKeeper.OnTimer := KeepChoices;
  end;
  FKeeper.Enabled := True;
end;

procedure TFrmEffects.DoHide;
begin
  if (FKeeper <> nil) and FKeeper.Enabled then
  begin
    FKeeper.Enabled := False;
    if not GAppClosing and (Choices <> FKept) then StoreEffects(True);
  end;
  inherited;
end;

procedure TFrmEffects.CMDialogKey(var Msg: TCMDialogKey);
begin
  if (Msg.CharCode = VK_ESCAPE) and (Parent = nil) then
  begin
    Msg.Result := 1;
    Close;
  end
  else inherited;
end;

// Everything that is kept, as one text. The delays belong to the film that plays.
function TFrmEffects.Choices: string;

  procedure Add(List: TList);
  begin
    for var I := 0 to List.Count div 3 - 1 do Result := Result + IntToStr(TPlayerSlider(List[I * 3 + 1]).Position) + ',';
  end;

begin
  Result := '';
  for var Box in TArray<TPlayerCheckBox>.Create(chkEnableEQ, chk2Pass, chkEnableCompressor, chkEnableSpatializer,
    chkEnableWidener, chkEnableAdjust) do Result := Result + IntToStr(Ord(Box.Checked)) + ',';
  Add(FCompressorControls); Add(FSpatializerControls); Add(FWidenerControls);
  for var Slider in FBands do Result := Result + IntToStr(Slider.Position) + ',';
  for var Slider in TArray<TPlayerSlider>.Create(tbPreamp, tbContrast, tbBrightness, tbHue, tbSaturation, tbGamma) do
    Result := Result + IntToStr(Slider.Position) + ',';
end;

// Once a change stands still for a moment and the mouse has let go.
procedure TFrmEffects.KeepChoices(Sender: TObject);
begin
  if (GetCapture <> 0) or (Parent <> nil) then Exit;
  var Now := Choices;
  if Now = FKept then Exit;
  if Now <> FSeen then begin FSeen := Now; Exit; end;
  FKept := Now;
  StoreEffects(True);
end;

procedure TFrmEffects.PrepareEffectTabs;
begin
  for var I := 0 to PageControl1.PageCount - 1 do
    PreparePlayerPageAppearance(PageControl1.Pages[I]);
  for var I := 0 to PageControlAudio.PageCount - 1 do
    PreparePlayerPageAppearance(PageControlAudio.Pages[I]);
end;

procedure TFrmEffects.CreateParams(var Params: TCreateParams);
begin
  inherited;
end;

procedure TFrmEffects.FormCreate(Sender: TObject);
var
  I, PresetCount: Integer;
  PName: PAnsiChar;
begin
  FBands[0] := tbBand0;
  FBands[1] := tbBand1;
  FBands[2] := tbBand2;
  FBands[3] := tbBand3;
  FBands[4] := tbBand4;
  FBands[5] := tbBand5;
  FBands[6] := tbBand6;
  FBands[7] := tbBand7;
  FBands[8] := tbBand8;
  FBands[9] := tbBand9;

  FEqualizer := nil;
  FUpdatingUI := False;
  FCompressorControls := TList.Create;
  FSpatializerControls := TList.Create;
  FWidenerControls := TList.Create;

  BuildAudioSubTabs;

  if IsLibVLCLoaded and Assigned(libvlc_audio_equalizer_new) then
  begin
    FEqualizer := libvlc_audio_equalizer_new();
    cboPresets.Items.Clear;
    cboPresets.Items.Add('Flat (Default)');
    PresetCount := libvlc_audio_equalizer_get_preset_count();
    for I := 0 to PresetCount - 1 do
    begin
      PName := libvlc_audio_equalizer_get_preset_name(I);
      if PName <> nil then
        cboPresets.Items.Add(string(PName));
    end;
    cboPresets.ItemIndex := 0;
  end;
end;

procedure TFrmEffects.BuildAudioSubTabs;

  function AddParamRow(AParent: TWinControl; AList: TList; const AName: string;
    ATop, AMin, AMax, ADef: Integer; const AUnit: string): TPlayerSlider;
  var
    LblName, LblVal: TLabel;
    TB: TPlayerSlider;
  begin
    LblName := TLabel.Create(Self);
    LblName.Parent := AParent;
    LblName.Left := 24;
    LblName.Top := ATop + 5;
    LblName.Width := 130;
    LblName.Caption := AName;
    LblName.Font.Name := 'Segoe UI';
    LblName.Font.Size := 9;
    AList.Add(LblName);

    TB := TPlayerSlider.Create(Self);
    TB.Parent := AParent;
    TB.Left := 160;
    TB.Top := ATop;
    TB.Width := 290;
    TB.Height := 28;
    TB.Min := AMin;
    TB.Max := AMax;
    TB.HelpContext:=ADef;
    TB.Position := ADef;
    TB.OnChange := OnGenericSliderChange;
    AList.Add(TB);

    LblVal := TLabel.Create(Self);
    LblVal.Parent := AParent;
    LblVal.Left := 460;
    LblVal.Top := ATop + 5;
    LblVal.Width := 75;
    LblVal.Font.Name := 'Segoe UI';
    LblVal.Font.Size := 9;
    LblVal.Caption := Format('%d%s', [ADef, AUnit]);
    TB.Tag := NativeInt(LblVal);
    AList.Add(LblVal);

    Result := TB;
  end;

begin
  // --- 1. Dynamic Range Compressor Controls ---
  chkEnableCompressor.OnClick := chkEnableCompressorClick;
  AddParamRow(tabCompressor, FCompressorControls, 'RMS/Peak:', 42, 0, 100, 0, '%');
  AddParamRow(tabCompressor, FCompressorControls, 'Attack Time:', 72, 1, 400, 25, ' ms');
  AddParamRow(tabCompressor, FCompressorControls, 'Release Time:', 102, 2, 800, 100, ' ms');
  AddParamRow(tabCompressor, FCompressorControls, 'Threshold:', 132, -30, 0, -11, ' dB');
  AddParamRow(tabCompressor, FCompressorControls, 'Ratio:', 162, 1, 20, 4, ':1');
  AddParamRow(tabCompressor, FCompressorControls, 'Knee Radius:', 192, 1, 10, 3, ' dB');
  AddParamRow(tabCompressor, FCompressorControls, 'Makeup Gain:', 222, 0, 24, 7, ' dB');
  chkEnableCompressorClick(chkEnableCompressor);

  // --- 2. Spatializer Controls ---
  chkEnableSpatializer.OnClick := chkEnableSpatializerClick;
  AddParamRow(tabSpatializer, FSpatializerControls, 'Room Size:', 42, 0, 100, 50, '%');
  AddParamRow(tabSpatializer, FSpatializerControls, 'Width:', 72, 0, 100, 70, '%');
  AddParamRow(tabSpatializer, FSpatializerControls, 'Wet Level:', 102, 0, 100, 40, '%');
  AddParamRow(tabSpatializer, FSpatializerControls, 'Dry Level:', 132, 0, 100, 60, '%');
  AddParamRow(tabSpatializer, FSpatializerControls, 'Damping:', 162, 0, 100, 50, '%');
  chkEnableSpatializerClick(chkEnableSpatializer);

  // --- 3. Stereo Widener Controls ---
  chkEnableWidener.OnClick := chkEnableWidenerClick;
  AddParamRow(tabStereoWidener, FWidenerControls, 'Delay Time:', 42, 1, 100, 20, ' ms');
  AddParamRow(tabStereoWidener, FWidenerControls, 'Feedback:', 72, 0, 90, 30, '%');
  AddParamRow(tabStereoWidener, FWidenerControls, 'Crossfeed:', 102, 0, 80, 40, '%');
  AddParamRow(tabStereoWidener, FWidenerControls, 'Dry Mix:', 132, 0, 100, 50, '%');
  chkEnableWidenerClick(chkEnableWidener);
end;

procedure TFrmEffects.OnGenericSliderChange(Sender: TObject);
var
  TB: TPlayerSlider;
  Lbl: TLabel;
  UnitStr: string;
begin
  if not (Sender is TPlayerSlider) then Exit;
  TB := TPlayerSlider(Sender);
  Lbl := TLabel(TB.Tag);
  if Assigned(Lbl) then
  begin
    UnitStr := '';
    if Pos('ms', Lbl.Caption) > 0 then UnitStr := ' ms'
    else if Pos('dB', Lbl.Caption) > 0 then UnitStr := ' dB'
    else if Pos(':', Lbl.Caption) > 0 then UnitStr := ':1'
    else if Pos('%', Lbl.Caption) > 0 then UnitStr := '%';
    Lbl.Caption := Format('%d%s', [TB.Position, UnitStr]);
  end;
  RefreshViews;
end;

procedure TFrmEffects.chkEnableCompressorClick(Sender: TObject);
var
  I: Integer;
begin
  for I := 0 to FCompressorControls.Count - 1 do
    if TControl(FCompressorControls[I]) is TLabel then TControl(FCompressorControls[I]).Enabled := True
    else TControl(FCompressorControls[I]).Enabled := chkEnableCompressor.Checked;
  RefreshViews;
end;

procedure TFrmEffects.chkEnableSpatializerClick(Sender: TObject);
var
  I: Integer;
begin
  for I := 0 to FSpatializerControls.Count - 1 do
    if TControl(FSpatializerControls[I]) is TLabel then TControl(FSpatializerControls[I]).Enabled := True
    else TControl(FSpatializerControls[I]).Enabled := chkEnableSpatializer.Checked;
  RefreshViews;
end;

procedure TFrmEffects.chkEnableWidenerClick(Sender: TObject);
var
  I: Integer;
begin
  for I := 0 to FWidenerControls.Count - 1 do
    if TControl(FWidenerControls[I]) is TLabel then TControl(FWidenerControls[I]).Enabled := True
    else TControl(FWidenerControls[I]).Enabled := chkEnableWidener.Checked;
  RefreshViews;
end;

procedure TFrmEffects.FormDestroy(Sender: TObject);
begin
  OnResize:=nil;
  FreeAndNil(FCompressorControls);
  FreeAndNil(FSpatializerControls);
  FreeAndNil(FWidenerControls);
  if FEqualizer <> nil then
  begin
    libvlc_audio_equalizer_release(FEqualizer);
    FEqualizer := nil;
  end;
end;

function TFrmEffects.RestoreSavedEQ(Enabled: Boolean): Boolean;
var Store: TAppSettings; Preamp: Single; Bands: TArray<Single>;
begin
  // Restore only the global EQ vector. Loading the full effects form here
  // would also mutate video/DSP settings while selecting an audio device.
  Preamp := 0; SetLength(Bands, 10);
  try
    Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
    try
      Preamp := EnsureRange(Store.ReadInteger('EffectsValues', tbPreamp.Name, 0), -20, 20);
      for var I := 0 to 9 do
        Bands[I] := EnsureRange(Store.ReadInteger('EffectsValues', FBands[I].Name, 0), -20, 20);
    finally Store.Free; end;
  except
    // A missing/unreadable baseline is flat, never the previous device curve.
    Preamp := 0;
    for var I := 0 to 9 do Bands[I] := 0;
  end;
  Result := ApplyProfileEQ(Preamp, Bands, Enabled);
  if not Result then
  begin
    // If even a new native EQ cannot be created, detach the stale curve.
    chkEnableEQ.Checked := False;
    chkEnableEQClick(nil);
  end;
end;

function TFrmEffects.CaptureProfileEQ(out Preamp: Single; out Bands: TArray<Single>): Boolean;
begin
  Result := False; Preamp := 0; Bands := nil;
  if not IsLibVLCLoaded or (FEqualizer = nil) then Exit;
  if libvlc_audio_equalizer_get_band_count() <> 10 then Exit;
  Preamp := libvlc_audio_equalizer_get_preamp(FEqualizer);
  if IsNan(Preamp) or IsInfinite(Preamp) then Exit;
  Preamp := EnsureRange(Preamp, -20.0, 20.0);
  SetLength(Bands, 10);
  for var I := 0 to 9 do
  begin
    Bands[I] := libvlc_audio_equalizer_get_amp_at_index(FEqualizer, I);
    if IsNan(Bands[I]) or IsInfinite(Bands[I]) then
    begin Bands := nil; Exit; end;
    Bands[I] := EnsureRange(Bands[I], -20.0, 20.0);
  end;
  Result := True;
end;

function TFrmEffects.ApplyProfileEQ(Preamp: Single; const Bands: TArray<Single>; Enabled: Boolean): Boolean;
var NewEqualizer, Previous: Plibvlc_equalizer_t;
begin
  Result := False;
  if not IsLibVLCLoaded or (Length(Bands) <> 10) or
    IsNan(Preamp) or IsInfinite(Preamp) then Exit;
  if libvlc_audio_equalizer_get_band_count() <> 10 then Exit;
  for var Gain in Bands do if IsNan(Gain) or IsInfinite(Gain) then Exit;
  NewEqualizer := libvlc_audio_equalizer_new();
  if NewEqualizer = nil then Exit;
  try
    if libvlc_audio_equalizer_set_preamp(NewEqualizer, EnsureRange(Preamp, -20.0, 20.0)) <> 0 then Exit;
    for var I := 0 to 9 do
      if libvlc_audio_equalizer_set_amp_at_index(NewEqualizer, EnsureRange(Bands[I], -20.0, 20.0), I) <> 0 then Exit;
    // Keep the previous settings intact if validation or native setup fails.
    Previous := FEqualizer;
    FEqualizer := NewEqualizer; NewEqualizer := nil;
    if Previous <> nil then libvlc_audio_equalizer_release(Previous);
    FUpdatingUI := True;
    try chkEnableEQ.Checked := Enabled; finally FUpdatingUI := False; end;
    SyncUIFromEqualizer;
    chkEnableEQClick(nil); // central gate detaches EQ under passthrough/safe mode
    Result := True;
  finally
    if NewEqualizer <> nil then libvlc_audio_equalizer_release(NewEqualizer);
  end;
end;

procedure TFrmEffects.InitializeWithPlayer;
begin
  ApplyEqualizer;
  ApplyVideoAdjustments;
  SyncSyncTab;
end;

procedure TFrmEffects.chkEnableEQClick(Sender: TObject);
var
  I: Integer;
begin
  tbPreamp.Enabled := chkEnableEQ.Checked;
  cboPresets.Enabled := chkEnableEQ.Checked;
  for I := 0 to 9 do
    if Assigned(FBands[I]) then
      FBands[I].Enabled := chkEnableEQ.Checked;
  RefreshViews;
  ApplyEqualizer;
end;

procedure TFrmEffects.ApplyEqualizer;
begin
  if not Assigned(FrmMain) or (FrmMain.MediaPlayer = nil) or not Assigned(libvlc_media_player_set_equalizer) then
    Exit;

  if FrmMain.AudioEffectsPermitted and chkEnableEQ.Checked and (FEqualizer <> nil) then
    libvlc_media_player_set_equalizer(FrmMain.MediaPlayer, FEqualizer)
  else
    libvlc_media_player_set_equalizer(FrmMain.MediaPlayer, nil);
end;

procedure TFrmEffects.SyncUIFromEqualizer;
var
  I: Integer;
  Amp, Pre: Single;
begin
  if FEqualizer = nil then Exit;
  FUpdatingUI := True;
  try
    Pre := libvlc_audio_equalizer_get_preamp(FEqualizer);
    tbPreamp.Position := Round(Pre);

    for I := 0 to 9 do
    begin
      Amp := libvlc_audio_equalizer_get_amp_at_index(FEqualizer, I);
      FBands[I].Position := Round(Amp);
    end;
  finally
    FUpdatingUI := False;
  end;
end;

procedure TFrmEffects.cboPresetsChange(Sender: TObject);
var
  Idx: Integer;
begin
  if not IsLibVLCLoaded then Exit;
  Idx := cboPresets.ItemIndex;
  if Idx <= 0 then
  begin
    btnResetEQClick(nil);
    Exit;
  end;

  if FEqualizer <> nil then
    libvlc_audio_equalizer_release(FEqualizer);

  FEqualizer := libvlc_audio_equalizer_new_from_preset(Idx - 1);
  SyncUIFromEqualizer;
  ApplyEqualizer;
end;

procedure TFrmEffects.ApplyPresetIndex(AIndex: Integer);
begin
  if not IsLibVLCLoaded then Exit;
  chkEnableEQ.Checked := True;
  if AIndex < 0 then Exit;
  if (cboPresets <> nil) and (AIndex < cboPresets.Items.Count) then
    cboPresets.ItemIndex := AIndex;

  if AIndex = 0 then
  begin
    btnResetEQClick(nil);
    Exit;
  end;

  if FEqualizer <> nil then
    libvlc_audio_equalizer_release(FEqualizer);

  FEqualizer := libvlc_audio_equalizer_new_from_preset(AIndex - 1);
  SyncUIFromEqualizer;
  ApplyEqualizer;
end;

procedure TFrmEffects.tbPreampChange(Sender: TObject);
begin
  RefreshViews;
  if FUpdatingUI or (FEqualizer = nil) then Exit;
  libvlc_audio_equalizer_set_preamp(FEqualizer, tbPreamp.Position);
  ApplyEqualizer;
end;

procedure TFrmEffects.tbBandChange(Sender: TObject);
var
  TB: TPlayerSlider;
  BandIdx: Integer;
begin
  RefreshViews;
  if FUpdatingUI or (FEqualizer = nil) or not (Sender is TPlayerSlider) then Exit;
  TB := TPlayerSlider(Sender);
  BandIdx := TB.Tag;
  if (BandIdx >= 0) and (BandIdx <= 9) then
  begin
    libvlc_audio_equalizer_set_amp_at_index(FEqualizer, TB.Position, BandIdx);
    ApplyEqualizer;
  end;
end;

procedure TFrmEffects.btnResetEQClick(Sender: TObject);
var
  I: Integer;
begin
  if FEqualizer = nil then Exit;
  FUpdatingUI := True;
  try
    tbPreamp.Position := 0;
    libvlc_audio_equalizer_set_preamp(FEqualizer, 0.0);
    for I := 0 to 9 do
    begin
      FBands[I].Position := 0;
      libvlc_audio_equalizer_set_amp_at_index(FEqualizer, 0.0, I);
    end;
    cboPresets.ItemIndex := 0;
  finally
    FUpdatingUI := False;
  end;
  ApplyEqualizer;
  if Sender <> nil then ShowResetNotice;
end;

// ==================== VIDEO ADJUSTMENTS ====================

procedure TFrmEffects.chkEnableAdjustClick(Sender: TObject);
begin
  for var Slider in [tbContrast, tbBrightness, tbHue, tbSaturation, tbGamma] do
    Slider.Enabled := chkEnableAdjust.Checked;
  RefreshViews;
  ApplyVideoAdjustments;
end;

procedure TFrmEffects.ApplyVideoAdjustments;
var
  P: Plibvlc_media_player_t;
begin
  if not Assigned(FrmMain) or (FrmMain.MediaPlayer = nil) or not Assigned(libvlc_video_set_adjust_int) then
    Exit;

  P := FrmMain.MediaPlayer;

  if chkEnableAdjust.Checked then
  begin
    libvlc_video_set_adjust_int(P, libvlc_adjust_Enable, 1);
    libvlc_video_set_adjust_float(P, libvlc_adjust_Contrast, tbContrast.Position / 100.0);
    libvlc_video_set_adjust_float(P, libvlc_adjust_Brightness, tbBrightness.Position / 100.0);
    libvlc_video_set_adjust_float(P, libvlc_adjust_Hue, tbHue.Position);
    libvlc_video_set_adjust_float(P, libvlc_adjust_Saturation, tbSaturation.Position / 100.0);
    libvlc_video_set_adjust_float(P, libvlc_adjust_Gamma, tbGamma.Position / 100.0);
  end
  else
  begin
    if libvlc_video_get_adjust_int(P, libvlc_adjust_Enable) > 0 then
      libvlc_video_set_adjust_int(P, libvlc_adjust_Enable, 0);
  end;
end;

procedure TFrmEffects.tbVideoAdjustChange(Sender: TObject);
begin
  lblContrastVal.Caption := Format('%.2f', [tbContrast.Position / 100.0]);
  lblBrightnessVal.Caption := Format('%.2f', [tbBrightness.Position / 100.0]);
  lblHueVal.Caption := IntToStr(tbHue.Position) + #176;
  lblSaturationVal.Caption := Format('%.2f', [tbSaturation.Position / 100.0]);
  lblGammaVal.Caption := Format('%.2f', [tbGamma.Position / 100.0]);

  RefreshViews;
  if chkEnableAdjust.Checked then
    ApplyVideoAdjustments;
end;

procedure TFrmEffects.btnResetVideoClick(Sender: TObject);
begin
  FUpdatingUI := True;
  try
    tbContrast.Position := 100;
    tbBrightness.Position := 100;
    tbHue.Position := 0;
    tbSaturation.Position := 100;
    tbGamma.Position := 100;
    tbVideoAdjustChange(nil);
  finally
    FUpdatingUI := False;
  end;
  ApplyVideoAdjustments;
  if Sender <> nil then ShowResetNotice;
end;

// ==================== SYNCHRONIZATION ====================

procedure TFrmEffects.SyncSyncTab;
var
  AudDelay, SubDelay: Int64;
begin
  if not Assigned(FrmMain) or (FrmMain.MediaPlayer = nil) then Exit;
  AudDelay := libvlc_audio_get_delay(FrmMain.MediaPlayer) div 1000;
  SubDelay := libvlc_video_get_spu_delay(FrmMain.MediaPlayer) div 1000;

  tbAudioDelay.Position := AudDelay;
  lblAudioDelayVal.Caption := Format('%d ms', [AudDelay]);

  tbSubDelay.Position := SubDelay;
  lblSubDelayVal.Caption := Format('%d ms', [SubDelay]);
end;

procedure TFrmEffects.tbAudioDelayChange(Sender: TObject);
begin
  lblAudioDelayVal.Caption := Format('%d ms', [tbAudioDelay.Position]);
  RefreshViews;
  if Assigned(FrmMain) and (FrmMain.MediaPlayer <> nil) then
    libvlc_audio_set_delay(FrmMain.MediaPlayer, Int64(tbAudioDelay.Position) * 1000);
end;

procedure TFrmEffects.btnAudioDelayMinusClick(Sender: TObject);
begin
  tbAudioDelay.Position := tbAudioDelay.Position - 50;
end;

procedure TFrmEffects.btnAudioDelayPlusClick(Sender: TObject);
begin
  tbAudioDelay.Position := tbAudioDelay.Position + 50;
end;

procedure TFrmEffects.tbSubDelayChange(Sender: TObject);
begin
  lblSubDelayVal.Caption := Format('%d ms', [tbSubDelay.Position]);
  RefreshViews;
  if Assigned(FrmMain) and (FrmMain.MediaPlayer <> nil) then
    libvlc_video_set_spu_delay(FrmMain.MediaPlayer, Int64(tbSubDelay.Position) * 1000);
end;

procedure TFrmEffects.btnSubDelayMinusClick(Sender: TObject);
begin
  tbSubDelay.Position := tbSubDelay.Position - 50;
end;

procedure TFrmEffects.btnSubDelayPlusClick(Sender: TObject);
begin
  tbSubDelay.Position := tbSubDelay.Position + 50;
end;

procedure TFrmEffects.LoadEffects;
var Ini: TAppSettings;
  procedure LoadRows(List: TList; const Prefix: string);
  begin
    for var I := 0 to List.Count div 3 - 1 do
    begin
      var Slider := TPlayerSlider(List[I * 3 + 1]);
      Slider.Position := Ini.ReadInteger('AudioEffects', Prefix + IntToStr(I), Slider.Position);
      OnGenericSliderChange(Slider);
    end;
  end;
begin
  Ini := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try
    LoadRows(FCompressorControls, 'Compressor');
    LoadRows(FSpatializerControls, 'Spatializer');
    LoadRows(FWidenerControls, 'Widener');
    chkEnableCompressor.Checked := Ini.ReadBool('AudioEffects', 'Compressor', False);
    chkEnableSpatializer.Checked := Ini.ReadBool('AudioEffects', 'Spatializer', False);
    chkEnableWidener.Checked := Ini.ReadBool('AudioEffects', 'Widener', False);
    chk2Pass.Checked := Ini.ReadBool('AudioEffects', 'TwoPass', False);
    for var I := 0 to ComponentCount - 1 do
      if Components[I] is TPlayerSlider then
      begin
        var Slider := TPlayerSlider(Components[I]);
        if Slider.Name <> '' then Slider.Position := Ini.ReadInteger('EffectsValues', Slider.Name, Slider.Position);
      end;
    chkEnableEQ.Checked := Ini.ReadBool('AudioEffects', 'Equalizer', True);
    chkEnableEQClick(nil);
    chkEnableAdjust.Checked := Ini.ReadBool('AudioEffects', 'VideoAdjust', False);
    chkEnableAdjustClick(nil);
    if FEqualizer <> nil then
    begin
      libvlc_audio_equalizer_set_preamp(FEqualizer, tbPreamp.Position);
      for var I := 0 to 9 do libvlc_audio_equalizer_set_amp_at_index(FEqualizer, FBands[I].Position, I);
    end;
  finally Ini.Free; end;
end;

procedure TFrmEffects.btnSaveClick(Sender: TObject);
begin
  StoreEffects(False);
end;

procedure TFrmEffects.StoreEffects(Quiet: Boolean);
var Ini: TAppSettings; Before, After: string;

  // What LibVLC reads only when a film starts. A filter that is off changes nothing.
  function Filters: string;
  begin
    Result := BoolToStr(Ini.ReadBool('AudioEffects', 'TwoPass', False));
    for var Name in TArray<string>.Create('Compressor', 'Spatializer', 'Widener') do
      if Ini.ReadBool('AudioEffects', Name, False) then
      begin
        Result := Result + Name;
        for var I := 0 to 6 do Result := Result + ',' + Ini.ReadString('AudioEffects', Name + IntToStr(I), '');
      end;
  end;

  procedure SaveRows(List: TList; const Prefix: string);
  begin
    for var I := 0 to List.Count div 3 - 1 do
      Ini.WriteInteger('AudioEffects', Prefix + IntToStr(I), TPlayerSlider(List[I * 3 + 1]).Position);
  end;
begin
  Ini := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try
    Before := Filters;
    SaveRows(FCompressorControls, 'Compressor');
    SaveRows(FSpatializerControls, 'Spatializer');
    SaveRows(FWidenerControls, 'Widener');
    Ini.WriteBool('AudioEffects', 'Compressor', chkEnableCompressor.Checked);
    Ini.WriteBool('AudioEffects', 'Spatializer', chkEnableSpatializer.Checked);
    Ini.WriteBool('AudioEffects', 'Widener', chkEnableWidener.Checked);
    Ini.WriteBool('AudioEffects', 'TwoPass', chk2Pass.Checked);
    Ini.WriteBool('AudioEffects', 'Equalizer', chkEnableEQ.Checked);
    Ini.WriteBool('AudioEffects', 'VideoAdjust', chkEnableAdjust.Checked);
    for var I := 0 to ComponentCount - 1 do
      if (Components[I] is TPlayerSlider) and (Components[I].Name <> '') and
         not (Quiet and ((Components[I] = tbAudioDelay) or (Components[I] = tbSubDelay))) then
        Ini.WriteInteger('EffectsValues', Components[I].Name, TPlayerSlider(Components[I]).Position);
    After := Filters;
  finally Ini.Free; end;
  if Assigned(FrmMain) then
    if Before <> After then FrmMain.ApplyAudioEffects
    else FrmMain.ReloadPlayerPreferences;
  ApplyEqualizer;
  ApplyVideoAdjustments;
  if Assigned(FrmMain) and not Quiet then
    FrmMain.ShowOSD('Audio and video effects applied');
end;

procedure TFrmEffects.btnCloseClick(Sender: TObject);
begin
  Close;
end;

end.
