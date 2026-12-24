unit AdvancedSettings;

interface

uses CurvedControls, System.Classes, Vcl.Controls, Vcl.ComCtrls, Vcl.StdCtrls, Vcl.ExtCtrls, SettingsStore, ComboMenus, PicturePreview, SettingsPictures, SettingsStages;

type
  TAdvancedSettings = class(TComponent)
  private
    Aspect, Crop, Zoom, AudioLanguage, SubLanguage, SubMargin: TPlayerDropList;
    AudioTrack, SubTrack, Device: TPlayerDropList;
    Transform, ReplayGain, ReplayPreamp, ReplayDefault: TPlayerDropList;
    Sharpen, Deband, Denoise, Grain, Upscale: TPlayerDropList;
    Sample: TPicturePreview;
    Frame_: TFramePicture;
    Levels_: TLevelPicture;
    Lines: array[0..1] of TSubtitlePicture;
    NightMode, ClearVoices, HeadphoneSpace, NoVocals: TPlayerCheckBox;
    Font_, Size_: TPlayerDropList; // on the subtitle page itself
    Bold_: TPlayerCheckBox;
    TextColor, OutlineSize, Shadow, Background: TPlayerDropList;
    PeakProtection: TPlayerCheckBox;
    DeviceIDs: TStringList;
    FLoading: Boolean;
    FDevicePlayer: Pointer;
    RefreshTimer: TTimer;
    RefreshRemaining: Integer;
    procedure LoadExternal(Sender: TObject);
    procedure RefreshAfterLoad(Sender: TObject);
    procedure SelectRuntime(Sender: TObject);
    procedure ShowSample(Sender: TObject);
    procedure ShowLevels(Sender: TObject);
    procedure ShowLines(Sender: TObject);
    procedure ShowFrame(Sender: TObject);
  public
    constructor CreatePages(AOwner: TComponent; VideoPage, AudioPage, SubtitlePage,
      ProcessingPage, LevelingPage, AppearancePage: TTabSheet);
    destructor Destroy; override;
    procedure Load(Store: TAppSettings);
    procedure Save(Store: TAppSettings);
    procedure RefreshTracks;
    procedure QueueRefresh;
    procedure Reset;
  end;

implementation

uses System.SysUtils, System.Math, Winapi.Windows, MainForm, LibVLC, Vcl.Dialogs, PlayerDialogs, PlayerLanguage, IconSets, SettingsCards;

constructor TAdvancedSettings.CreatePages(AOwner: TComponent; VideoPage, AudioPage, SubtitlePage,
  ProcessingPage, LevelingPage, AppearancePage: TTabSheet);
  function Group(Page: TTabSheet; const Caption: string; Top, Height: Integer; Glyph: TUiGlyph): TGroupBox;
  begin
    Result := TGroupBox.Create(Self);
    Result.Parent := Page;
    Result.Caption := Caption;
    Result.SetBounds(MulDiv(12, Page.CurrentPPI, 96), MulDiv(Top, Page.CurrentPPI, 96),
      MulDiv(546, Page.CurrentPPI, 96), MulDiv(Height, Page.CurrentPPI, 96));
    MakeCard(Result, Glyph);
  end;
  function Choice(Parent: TGroupBox; const Caption, Values: string; X, Y: Integer; Editable: Boolean = False): TPlayerDropList;
  var LabelControl: TLabel; D: Integer;
  begin
    D := Parent.CurrentPPI;
    LabelControl := TLabel.Create(Self);
    LabelControl.Parent := Parent;
    LabelControl.Caption := Caption;
    LabelControl.SetBounds(MulDiv(X, D, 96), MulDiv(Y, D, 96), MulDiv(240, D, 96), MulDiv(18, D, 96));
    Result := TPlayerDropList.Create(Self);
    Result.Parent := Parent;
    Result.AllowCustomInput := Editable;
    Result.Items.Delimiter := '|';
    Result.Items.StrictDelimiter := True;
    Result.Items.DelimitedText := Values;
    Result.SetBounds(MulDiv(X, D, 96), MulDiv(Y + 22, D, 96), MulDiv(240, D, 96), MulDiv(30, D, 96));
    if Result.Items.Count > 0 then Result.ItemIndex := 0;
  end;
  procedure LoadButton(Parent: TGroupBox; const Caption: string; Audio: Boolean);
  begin
    var Button := TPlayerTextButton.Create(Self);
    Button.Parent := Parent;
    Button.Caption := Caption;
    Button.Tag := Ord(Audio);
    Button.SetBounds(MulDiv(280, Parent.CurrentPPI, 96), MulDiv(48, Parent.CurrentPPI, 96),
      MulDiv(240, Parent.CurrentPPI, 96), MulDiv(30, Parent.CurrentPPI, 96));
    Button.OnClick := LoadExternal;
  end;
  // A card at the top of its page that takes the room the others leave.
  function Picture(Page: TTabSheet; const Name: string; Part: TWinControl; Least, Most: Integer): TGroupBox;
  begin
    Result := TGroupBox.Create(Self);
    Result.Parent := Page;
    Result.Caption := Name;
    Result.SetBounds(0, -10, MulDiv(546, Page.CurrentPPI, 96), MulDiv(Least, Page.CurrentPPI, 96));
    MakeCard(Result, ugEye, True);
    FillCard(Result, Least, Most);
    Part.Parent := Result;
    Part.SetBounds(MulDiv(16, Page.CurrentPPI, 96), MulDiv(44, Page.CurrentPPI, 96),
      MulDiv(514, Page.CurrentPPI, 96), MulDiv(Least - 60, Page.CurrentPPI, 96));
    Part.Anchors := [akLeft, akTop, akRight, akBottom];
  end;
  function Switch(Parent: TGroupBox; const Caption: string; X, Y: Integer): TPlayerCheckBox;
  begin
    Result := TPlayerCheckBox.Create(Self);
    Result.Parent := Parent;
    Result.Caption := Caption;
    Result.SetBounds(MulDiv(X, Parent.CurrentPPI, 96), MulDiv(Y, Parent.CurrentPPI, 96), MulDiv(240, Parent.CurrentPPI, 96), MulDiv(24, Parent.CurrentPPI, 96));
  end;
begin
  inherited Create(AOwner);
  DeviceIDs := TStringList.Create;
  var Video := AOwner.FindComponent('grpFraming') as TGroupBox;
  Aspect := Choice(Video, 'Aspect ratio', 'Default|16:9|4:3|16:10|1:1|2.21:1|2.35:1|2.39:1', 18, 26);
  Crop := Choice(Video, 'Crop', Aspect.Items.DelimitedText, 18, 106);
  Zoom := Choice(Video, 'Video size', 'Fit window|50%|100%|150%|200%', 18, 186);
  Frame_ := TFramePicture.Create(Self);
  ShowInCard(Video, Frame_, True, 172, 330);
  for var List in TArray<TPlayerDropList>.Create(Aspect, Crop, Zoom) do List.OnChange := ShowFrame;
  // The device first: the other choices of the card are about it.
  Device := Choice(AOwner.FindComponent('grpAudioOut') as TGroupBox, 'Audio output device', 'System default', 18, 2);
  Device.OnChange := SelectRuntime;
  var Tracks := AOwner.FindComponent('grpTracks') as TGroupBox;
  AudioLanguage := Choice(Tracks, 'Preferred language codes (next file)', 'Automatic|ara,ar|eng,en|ara,ar,eng,en', 18, 26, False);
  AudioTrack := Choice(Tracks, 'Audio track', '', 18, 106);
  AudioTrack.OnChange := SelectRuntime;
  LoadButton(Tracks, 'Load external audio...', True);
  Tracks.Controls[Tracks.ControlCount - 1].SetBounds(MulDiv(18, Tracks.CurrentPPI, 96), MulDiv(190, Tracks.CurrentPPI, 96), 200, 30);
  var Subtitles := Group(SubtitlePage, 'Language and placement (next file)', 196, 102, ugLanguage);
  SubLanguage := Choice(Subtitles, 'Preferred language codes', 'Automatic|ara,ar|eng,en|ara,ar,eng,en', 18, 26, False);
  SubMargin := Choice(Subtitles, 'Raise subtitles above bottom edge', '0 px|20 px|40 px|60 px|80 px|100 px|120 px|140 px|160 px|180 px|200 px', 280, 26);
  var CurrentSub := Group(SubtitlePage, 'Current media', 310, 102, ugCaptions);
  SubTrack := Choice(CurrentSub, 'Subtitle track', '', 18, 26);
  SubTrack.OnChange := SelectRuntime;
  LoadButton(CurrentSub, 'Load subtitle file...', False);
  RefreshTimer := TTimer.Create(Self);
  RefreshTimer.Enabled := False;
  RefreshTimer.Interval := 250;
  RefreshTimer.OnTimer := RefreshAfterLoad;
  var Looks := TGroupBox.Create(Self);
  Looks.Parent := ProcessingPage;
  Looks.Caption := 'Preview';
  Looks.SetBounds(MulDiv(12, Looks.CurrentPPI, 96), MulDiv(12, Looks.CurrentPPI, 96), MulDiv(546, Looks.CurrentPPI, 96), MulDiv(222, Looks.CurrentPPI, 96));
  MakeCard(Looks, ugEye, True);
  FillCard(Looks, 200, 250);
  Sample := TPicturePreview.Create(Self);
  Sample.Parent := Looks;
  Sample.SetBounds(MulDiv(16, Looks.CurrentPPI, 96), MulDiv(44, Looks.CurrentPPI, 96), MulDiv(514, Looks.CurrentPPI, 96), MulDiv(162, Looks.CurrentPPI, 96));
  Sample.Anchors := [akLeft, akTop, akRight, akBottom];
  const Levels = 'Off|Low|Medium|High';
  var Processing := Group(ProcessingPage, 'Detail and clarity (next file)', 240, 214, ugWand);
  Sharpen := Choice(Processing, 'Sharpen detail', Levels, 18, 30);
  Denoise := Choice(Processing, 'Reduce noise', Levels, 280, 30);
  Deband := Choice(Processing, 'Smooth color banding', Levels, 18, 118);
  Grain := Choice(Processing, 'Film grain', Levels, 280, 118);
  Processing := Group(ProcessingPage, 'Orientation and size (next file)', 470, 110, ugRotate);
  Transform := Choice(Processing, 'Rotate or mirror', 'Original|Rotate 90 degrees|Rotate 180 degrees|Rotate 270 degrees|Mirror horizontally|Flip vertically|Transpose|Anti-transpose', 18, 30);
  Upscale := Choice(Processing, 'Enlarging small videos', 'Standard|Graphics card|Super resolution (NVIDIA, Intel)', 280, 30);
  for var List in TArray<TPlayerDropList>.Create(Sharpen, Denoise, Deband, Grain, Transform) do List.OnChange := ShowSample;
  Levels_ := TLevelPicture.Create(Self);
  Picture(LevelingPage, 'Preview', Levels_, 176, 250);
  var Leveling := Group(LevelingPage, 'ReplayGain (next file)', 12, 252, ugSpatial);
  ReplayGain := Choice(Leveling, 'Loudness metadata', 'Off|Track gain|Album gain', 18, 30);
  ReplayPreamp := Choice(Leveling, 'Preamp for tagged audio', '-12 dB|-9 dB|-6 dB|-3 dB|0 dB|+3 dB|+6 dB|+9 dB|+12 dB', 280, 30);
  ReplayDefault := Choice(Leveling, 'Gain when tags are missing', '-12 dB|-9 dB|-6 dB|-3 dB|0 dB|+3 dB|+6 dB|+9 dB|+12 dB', 18, 112);
  PeakProtection := TPlayerCheckBox.Create(Self);
  PeakProtection.Parent := Leveling;
  PeakProtection.Caption := 'Prevent clipping from ReplayGain peaks';
  PeakProtection.SetBounds(MulDiv(18, Leveling.CurrentPPI, 96), MulDiv(206, Leveling.CurrentPPI, 96), MulDiv(490, Leveling.CurrentPPI, 96), MulDiv(24, Leveling.CurrentPPI, 96));
  for var List in TArray<TPlayerDropList>.Create(ReplayGain, ReplayPreamp, ReplayDefault) do List.OnChange := ShowLevels;
  PeakProtection.OnClick := ShowLevels;
  var Comfort := Group(LevelingPage, 'Listening comfort', 300, 118, ugAudio);
  NightMode := Switch(Comfort, 'Night mode: loud scenes become quieter', 18, 40);
  ClearVoices := Switch(Comfort, 'Clearer voices', 280, 40);
  HeadphoneSpace := Switch(Comfort, 'Surround sound for headphones', 18, 70);
  NoVocals := Switch(Comfort, 'Remove vocals (karaoke)', 280, 70);
  Font_ := AOwner.FindComponent('cboSubFont') as TPlayerDropList;
  Size_ := AOwner.FindComponent('cboSubSize') as TPlayerDropList;
  Bold_ := AOwner.FindComponent('chkSubBold') as TPlayerCheckBox;
  for var I := 0 to 1 do Lines[I] := TSubtitlePicture.Create(Self);
  Picture(SubtitlePage, 'Preview', Lines[0], 150, 240);
  Picture(AppearancePage, 'Preview', Lines[1], 170, 260);
  var Appearance := Group(AppearancePage, 'Text subtitles (next file; embedded ASS styling may override)', 12, 226, ugTextFont);
  TextColor := Choice(Appearance, 'Text color', 'White|Warm yellow|Green|Cyan', 18, 30);
  OutlineSize := Choice(Appearance, 'Black outline', 'None|Thin|Normal|Thick', 280, 30);
  Shadow := Choice(Appearance, 'Black shadow', 'Off|Subtle|Medium|Strong', 18, 118);
  Background := Choice(Appearance, 'Black background opacity', 'Transparent|25%|50%|75%|Opaque', 280, 118);
  for var List in TArray<TPlayerDropList>.Create(TextColor, OutlineSize, Shadow, Background, SubMargin, Font_, Size_) do List.OnChange := ShowLines;
  Bold_.OnClick := ShowLines;
  var Dual := Group(Appearance.Parent as TTabSheet, 'Dual subtitles (UTF-8 SRT)', 260, 120, ugLayers);
  var DualHint := TLabel.Create(Self);
  DualHint.Parent := Dual;
  DualHint.Caption := 'Load the primary SRT first. The secondary language appears at the top.';
  DualHint.SetBounds(MulDiv(18, Dual.CurrentPPI, 96), MulDiv(28, Dual.CurrentPPI, 96),
    MulDiv(516, Dual.CurrentPPI, 96), MulDiv(22, Dual.CurrentPPI, 96));
  LoadButton(Dual, 'Load secondary SRT...', False);
  TPlayerTextButton(Dual.Controls[Dual.ControlCount - 1]).Tag := 2;
  TPlayerTextButton(Dual.Controls[Dual.ControlCount - 1]).Top := MulDiv(66, Dual.CurrentPPI, 96);
end;

destructor TAdvancedSettings.Destroy;
begin
  DeviceIDs.Free;
  inherited;
end;

procedure TAdvancedSettings.LoadExternal(Sender: TObject);
begin
  if not Assigned(FrmMain) or (FrmMain.CurrentMedia = nil) then
  begin PlayerMessage('Open a video before loading an external track.'); Exit; end;
  var Dialog := TOpenDialog.Create(Self);
  try
    Dialog.Options := [ofFileMustExist, ofPathMustExist, ofEnableSizing];
    if TPlayerTextButton(Sender).Tag = 2 then Dialog.Filter := LocalizeFilter('UTF-8 SRT subtitles|*.srt')
    else if TPlayerTextButton(Sender).Tag = 1 then
      Dialog.Filter := LocalizeFilter('Audio files|*.aac;*.ac3;*.dts;*.eac3;*.flac;*.m4a;*.mp3;*.ogg;*.opus;*.wav;*.wma|All files|*.*')
    else Dialog.Filter := LocalizeFilter('Subtitles|*.srt;*.ass;*.ssa;*.vtt;*.sub;*.idx|All files|*.*');
    if not ExecutePlayerFileDialog(Dialog) then Exit;
    var Loaded: Boolean;
    if TPlayerTextButton(Sender).Tag = 2 then Loaded := FrmMain.LoadSecondarySubtitleFile(Dialog.FileName)
    else if TPlayerTextButton(Sender).Tag = 1 then Loaded := FrmMain.LoadAudioFile(Dialog.FileName)
    else Loaded := FrmMain.LoadSubtitleFile(Dialog.FileName);
    if not Loaded and (TPlayerTextButton(Sender).Tag = 2) then PlayerMessage('Load a primary UTF-8 SRT subtitle first, then choose a valid secondary SRT.')
    else if not Loaded then PlayerMessage('The external track could not be loaded.')
    else begin RefreshRemaining := 8; RefreshTimer.Enabled := True; end;
  finally Dialog.Free; end;
end;

procedure TAdvancedSettings.QueueRefresh;
begin RefreshRemaining:=1; RefreshTimer.Enabled:=True; end;

procedure TAdvancedSettings.RefreshAfterLoad(Sender: TObject);
begin
  Dec(RefreshRemaining);
  RefreshTimer.Enabled := RefreshRemaining > 0;
  RefreshTracks;
end;

procedure TAdvancedSettings.Reset;
begin
  FLoading := True;
  try
    Aspect.ItemIndex := 0;
    Crop.ItemIndex := 0;
    Zoom.ItemIndex := 0;
    SubMargin.ItemIndex := 0;
    AudioLanguage.Text := 'Automatic';
    SubLanguage.Text := 'Automatic';
    Device.ItemIndex := 0;
    Transform.ItemIndex := 0;
    Sharpen.ItemIndex := 0;
    Deband.ItemIndex := 0;
    Denoise.ItemIndex := 0;
    Grain.ItemIndex := 0;
    Upscale.ItemIndex := 0;
    ReplayGain.ItemIndex := 0;
    ReplayPreamp.ItemIndex := 4;
    ReplayDefault.ItemIndex := 4;
    PeakProtection.Checked := True;
    TextColor.ItemIndex := 0;
    OutlineSize.ItemIndex := 2;
    Shadow.ItemIndex := 2;
    Background.ItemIndex := 0;
    NightMode.Checked := False;
    ClearVoices.Checked := False;
    HeadphoneSpace.Checked := False;
    NoVocals.Checked := False;
  finally FLoading := False; end;
  ShowSample(nil);
  ShowLevels(nil);
  ShowLines(nil);
  ShowFrame(nil);
end;

procedure TAdvancedSettings.Load(Store: TAppSettings);
const Zooms: array[0..4] of Integer = (0, 50, 100, 150, 200);
begin
  FLoading := True;
  try
    Aspect.ItemIndex := Aspect.Items.IndexOf(Store.ReadString('Video', 'DefaultAspectRatio', 'Default'));
    Crop.ItemIndex := Crop.Items.IndexOf(Store.ReadString('Video', 'DefaultCrop', 'Default'));
    Zoom.ItemIndex := 0;
    for var I := 0 to High(Zooms) do
      if Zooms[I] = Store.ReadInteger('Video', 'DefaultZoomPercent', 0) then Zoom.ItemIndex := I;
    var AudioLanguageValue:=Store.ReadString('Audio','PreferredLanguages','');
    if AudioLanguageValue='' then AudioLanguageValue:='Automatic';
    var AudioLanguageIndex:=AudioLanguage.Items.IndexOf(AudioLanguageValue);
    if AudioLanguageIndex<0 then AudioLanguageIndex:=AudioLanguage.Items.Add(AudioLanguageValue);
    AudioLanguage.ItemIndex:=AudioLanguageIndex;
    var SubLanguageValue:=Store.ReadString('Subtitles','PreferredLanguages','');
    if SubLanguageValue='' then SubLanguageValue:='Automatic';
    var SubLanguageIndex:=SubLanguage.Items.IndexOf(SubLanguageValue);
    if SubLanguageIndex<0 then SubLanguageIndex:=SubLanguage.Items.Add(SubLanguageValue);
    SubLanguage.ItemIndex:=SubLanguageIndex;
    SubMargin.ItemIndex := Store.ReadInteger('Subtitles', 'Margin', 0) div 20;
    Transform.ItemIndex := Store.ReadInteger('Video', 'Transform', 0);
    Sharpen.ItemIndex := Store.ReadInteger('Video', 'Sharpen', 0);
    Deband.ItemIndex := Store.ReadInteger('Video', 'Deband', 0);
    Denoise.ItemIndex := Store.ReadInteger('Video', 'Denoise', 0);
    Grain.ItemIndex := Store.ReadInteger('Video', 'Grain', 0);
    Upscale.ItemIndex := Store.ReadInteger('Video', 'Upscale', 0);
    ReplayGain.ItemIndex := Store.ReadInteger('Audio', 'ReplayGain', 0);
    ReplayPreamp.ItemIndex := Store.ReadInteger('Audio', 'ReplayPreamp', 4);
    ReplayDefault.ItemIndex := Store.ReadInteger('Audio', 'ReplayDefault', 4);
    PeakProtection.Checked := Store.ReadBool('Audio', 'ReplayPeakProtection', True);
    TextColor.ItemIndex := Store.ReadInteger('Subtitles', 'TextColor', 0);
    OutlineSize.ItemIndex := Store.ReadInteger('Subtitles', 'Outline', 2);
    Shadow.ItemIndex := Store.ReadInteger('Subtitles', 'Shadow', 2);
    Background.ItemIndex := Store.ReadInteger('Subtitles', 'Background', 0);
    NightMode.Checked := Store.ReadBool('Audio', 'NightMode', False);
    ClearVoices.Checked := Store.ReadBool('Audio', 'VoiceClarifier', False);
    HeadphoneSpace.Checked := Store.ReadBool('Audio', 'HeadphoneSurround', False);
    NoVocals.Checked := Store.ReadBool('Audio', 'KaraokeMode', False);
  finally FLoading := False; end;
  ShowSample(nil);
  ShowLevels(nil);
  ShowLines(nil);
  ShowFrame(nil);
end;

procedure TAdvancedSettings.Save(Store: TAppSettings);
const Zooms: array[0..4] of Integer = (0, 50, 100, 150, 200);
begin
  if Aspect.ItemIndex >= 0 then
    Store.WriteString('Video', 'DefaultAspectRatio', Aspect.Text);
  if Crop.ItemIndex >= 0 then Store.WriteString('Video', 'DefaultCrop', Crop.Text);
  if Zoom.ItemIndex >= 0 then Store.WriteInteger('Video', 'DefaultZoomPercent', Zooms[Zoom.ItemIndex]);
  var Language := AudioLanguage.Text;
  if SameText(Language, 'Automatic') then Language := '';
  Store.WriteString('Audio', 'PreferredLanguages', Language);
  Language := SubLanguage.Text;
  if SameText(Language, 'Automatic') then Language := '';
  Store.WriteString('Subtitles', 'PreferredLanguages', Language);
  if SubMargin.ItemIndex >= 0 then Store.WriteInteger('Subtitles', 'Margin', SubMargin.ItemIndex * 20);
  if (Device.ItemIndex >= 0) and (Device.ItemIndex < DeviceIDs.Count) then
    Store.WriteString('Audio', 'DeviceID', DeviceIDs[Device.ItemIndex]);
  Store.WriteInteger('Video', 'Transform', Transform.ItemIndex);
  Store.WriteInteger('Video', 'Sharpen', Sharpen.ItemIndex);
  Store.WriteInteger('Video', 'Deband', Deband.ItemIndex);
  Store.WriteInteger('Video', 'Denoise', Denoise.ItemIndex);
  Store.WriteInteger('Video', 'Grain', Grain.ItemIndex);
  Store.WriteInteger('Video', 'Upscale', Upscale.ItemIndex);
  Store.WriteInteger('Audio', 'ReplayGain', ReplayGain.ItemIndex);
  Store.WriteInteger('Audio', 'ReplayPreamp', ReplayPreamp.ItemIndex);
  Store.WriteInteger('Audio', 'ReplayDefault', ReplayDefault.ItemIndex);
  Store.WriteBool('Audio', 'ReplayPeakProtection', PeakProtection.Checked);
  Store.WriteBool('Audio', 'NightMode', NightMode.Checked);
  Store.WriteBool('Audio', 'VoiceClarifier', ClearVoices.Checked);
  Store.WriteBool('Audio', 'HeadphoneSurround', HeadphoneSpace.Checked);
  Store.WriteBool('Audio', 'KaraokeMode', NoVocals.Checked);
  Store.WriteInteger('Subtitles', 'TextColor', TextColor.ItemIndex);
  Store.WriteInteger('Subtitles', 'Outline', OutlineSize.ItemIndex);
  Store.WriteInteger('Subtitles', 'Shadow', Shadow.ItemIndex);
  Store.WriteInteger('Subtitles', 'Background', Background.ItemIndex);
end;

procedure TAdvancedSettings.RefreshTracks;
  procedure FillTracks(Combo: TPlayerDropList; Head: Plibvlc_track_description_t; Selected: Integer);
  var Item: Plibvlc_track_description_t;
  begin
    Combo.Items.Clear;
    Item := Head;
    while Item <> nil do
    begin
      var Index := Combo.Items.AddObject(UTF8ToString(Item.psz_name), TObject(NativeInt(Item.i_id)));
      if Item.i_id = Selected then Combo.ItemIndex := Index;
      Item := Item.p_next;
    end;
    if Head <> nil then libvlc_track_description_list_release(Head);
    Combo.Enabled := Combo.Items.Count > 0;
    // An empty box says why it is empty.
    if not Combo.Enabled then Combo.ItemIndex := Combo.Items.Add(Translate('Open a file first'));
  end;
begin
  if not Assigned(FrmMain) or (FrmMain.MediaPlayer = nil) then Exit;
  FLoading := True;
  try
    FillTracks(AudioTrack, libvlc_audio_get_track_description(FrmMain.MediaPlayer), libvlc_audio_get_track(FrmMain.MediaPlayer));
    FillTracks(SubTrack, libvlc_video_get_spu_description(FrmMain.MediaPlayer), libvlc_video_get_spu(FrmMain.MediaPlayer));
    if (DeviceIDs.Count=0) or (FDevicePlayer<>Pointer(FrmMain.MediaPlayer)) then
    begin
    FDevicePlayer:=Pointer(FrmMain.MediaPlayer);
    Device.Items.Clear;
    DeviceIDs.Clear;
    Device.Items.Add('System default');
    DeviceIDs.Add('');
    var Head := libvlc_audio_output_device_enum(FrmMain.MediaPlayer);
    var Item := Head;
    while Item <> nil do
    begin
      Device.Items.Add(UTF8ToString(Item.psz_description));
      DeviceIDs.Add(UTF8ToString(Item.psz_device));
      Item := Item.p_next;
    end;
    if Head <> nil then libvlc_audio_output_device_list_release(Head);
    end;
    var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
    try Device.ItemIndex := DeviceIDs.IndexOf(Store.ReadString('Audio', 'DeviceID', ''));
    finally Store.Free; end;
    if Device.ItemIndex < 0 then Device.ItemIndex := 0;
  finally FLoading := False; end;
end;

procedure TAdvancedSettings.ShowSample(Sender: TObject);
begin
  if FLoading then Exit;
  Sample.Sharpen := EnsureRange(Sharpen.ItemIndex, 0, 3);
  Sample.Denoise := EnsureRange(Denoise.ItemIndex, 0, 3);
  Sample.Deband := EnsureRange(Deband.ItemIndex, 0, 3);
  Sample.Grain := EnsureRange(Grain.ItemIndex, 0, 3);
  Sample.Transform := EnsureRange(Transform.ItemIndex, 0, 7);
  Sample.Invalidate;
end;

procedure TAdvancedSettings.ShowFrame(Sender: TObject);
const Sizes: array[0..4] of Integer = (0, 50, 100, 150, 200);
begin
  if FLoading then Exit;
  Frame_.Aspect := Aspect.Text;
  Frame_.Crop := Crop.Text;
  Frame_.Zoom := Sizes[EnsureRange(Zoom.ItemIndex, 0, 4)];
  Frame_.Invalidate;
end;

procedure TAdvancedSettings.ShowLevels(Sender: TObject);
begin
  if FLoading then Exit;
  Levels_.Mode := Max(0, ReplayGain.ItemIndex);
  Levels_.Preamp := (EnsureRange(ReplayPreamp.ItemIndex, 0, 8) - 4) * 3;
  Levels_.Missing := (EnsureRange(ReplayDefault.ItemIndex, 0, 8) - 4) * 3;
  Levels_.Protect := PeakProtection.Checked;
  Levels_.Invalidate;
end;

procedure TAdvancedSettings.ShowLines(Sender: TObject);
const Sizes: array[0..3] of Integer = (16, 22, 28, 36);
begin
  if FLoading then Exit;
  for var Line in Lines do
  begin
    Line.Face := Font_.Text;
    Line.Size := Sizes[EnsureRange(Size_.ItemIndex, 0, 3)];
    Line.Bold := Bold_.Checked;
    Line.Ink := EnsureRange(TextColor.ItemIndex, 0, 3);
    Line.Outline := EnsureRange(OutlineSize.ItemIndex, 0, 3);
    Line.Shadow := EnsureRange(Shadow.ItemIndex, 0, 3);
    Line.Back := EnsureRange(Background.ItemIndex, 0, 4);
    Line.Margin := Max(0, SubMargin.ItemIndex) * 20;
    Line.Invalidate;
  end;
end;

procedure TAdvancedSettings.SelectRuntime(Sender: TObject);
begin
  if FLoading or not Assigned(FrmMain) or (FrmMain.MediaPlayer = nil) then Exit;
  if (Sender = AudioTrack) and (AudioTrack.ItemIndex >= 0) then
    libvlc_audio_set_track(FrmMain.MediaPlayer, Integer(NativeInt(AudioTrack.Items.Objects[AudioTrack.ItemIndex])))
  else if (Sender = SubTrack) and (SubTrack.ItemIndex >= 0) then
    libvlc_video_set_spu(FrmMain.MediaPlayer, Integer(NativeInt(SubTrack.Items.Objects[SubTrack.ItemIndex])))
  else if (Sender = Device) and (Device.ItemIndex >= 0) then
  begin
    var ID := UTF8Encode(DeviceIDs[Device.ItemIndex]);
    if ID = '' then libvlc_audio_output_device_set(FrmMain.MediaPlayer, nil, nil)
    else libvlc_audio_output_device_set(FrmMain.MediaPlayer, nil, PAnsiChar(ID));
  end;
end;

end.
