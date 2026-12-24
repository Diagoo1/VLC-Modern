unit ConvertForm;

interface

uses SheetWindow, PremiumParts, ComboMenus, CurvedControls, Winapi.Windows, Winapi.Messages, System.SysUtils, System.Classes,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls, Vcl.ComCtrls, Vcl.ExtCtrls,
  LibVLC, MediaWorkCoordinator, VideoHDRExport;

type
  TFrmConvert = class(TSheetWindow)
    edtSource: TEdit;
    btnBrowseSource: TPlayerTextButton;
    cboProfile: TPlayerDropList;
    edtDestination: TEdit;
    btnBrowseDest: TPlayerTextButton;
    pbConvert: TPlayerProgress;
    btnStart: TPlayerTextButton;
    btnClose: TPlayerTextButton;
    OpenDialogSource: TOpenDialog;
    SaveDialogDest: TSaveDialog;
    tmrMonitor: TTimer;
    procedure btnBrowseSourceClick(Sender: TObject);
    procedure btnBrowseDestClick(Sender: TObject);
    procedure btnStartClick(Sender: TObject);
    procedure btnCloseClick(Sender: TObject);
    procedure tmrMonitorTimer(Sender: TObject);
  private
    FSourceCard, FProfileCard, FTargetCard, FStateCard: TPageCard;
    procedure Say(const Words: string; const Details: string = '');
  private
    FConvertInstance: Plibvlc_instance_t;
    FConvertPlayer: Plibvlc_media_player_t;
    FConvertMedia: Plibvlc_media_t;
    FIsConverting: Boolean;
    FLastError: string;
    FSucceeded: Boolean;
    FVerifyPlayer: Plibvlc_media_player_t;
    FVerifyMedia: Plibvlc_media_t;
    FVerifyDeadline: UInt64;
    FExpectVideo, FExpectAudio: Boolean;
    FDestinationPath, FStagingPath, FStagingDirectory: string;
    FStartedTick, FLastActivityTick, FLastGuardTick: UInt64;
    FLastOutputBytes, FLastInputTime, FExpectedDuration, FVerifyLastTime: Int64;
    FClipStartMS, FClipStopMS: Int64;
    FActiveProfile: Integer;
    FEngineModule: HMODULE;
    FWorkLease: IMediaWorkLease;
    FHDRJob: IHDRExportJob;
    FHDRPeakNits: Integer;
    procedure ProfileChanged(Sender: TObject);
    procedure SetBusy(Value: Boolean; const Status: string);
    function EnsureEngine: Boolean;
    procedure ReleasePlayers;
    procedure CleanupStaging;
    function PublishOutput: Boolean;
    function HasDiskReserve(MinimumBytes: UInt64): Boolean;
    function ValidateOutputVideo: Boolean;
    function VerifyOutput: Boolean;
    function DoStart(Options: TStrings): Boolean;
    procedure StopConverting(const AMessage: string);
  protected
    function Arrange: Integer; override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure SetSourceFile(const AFilePath: string);
    procedure SelectLighterCopy(MaximumHeight: Cardinal = 1080);
    procedure SetHDRSourcePeak(Nits: Integer);
    function ValidateConversion(out Error: string): Boolean;
    // Noninteractive entry point for trusted callers/native fixtures. Callers
    // must supply a known SDR source for the lighter-copy profiles; this API
    // neither detects HDR nor provides HDR-to-SDR tone mapping.
    function StartConversion(const Source, Destination: string; Profile: Integer;
      Options: TStrings = nil): Boolean;
    property IsConverting: Boolean read FIsConverting;
    property Succeeded: Boolean read FSucceeded;
    property LastError: string read FLastError;
  end;

var
  FrmConvert: TFrmConvert;

implementation

uses IconSets, PlayerDialogs, PlayerLanguage, System.Math, System.IOUtils, System.StrUtils,
  MediaConversionPolicy, MediaIdentity;

function IsSupportedConversionStream(const Source: string): Boolean;
begin
  Result := StartsText('https://', Source) or StartsText('http://', Source) or
    StartsText('rtsp://', Source) or StartsText('rtmp://', Source);
end;

const LocalConversionScope = 'Conversion uses local disk files and output folders. ' +
  'Copy files from a network share or mapped network drive to a local disk first; HTTP/HTTPS stream sources remain available.';

constructor TFrmConvert.Create(AOwner: TComponent);
var Profile: TConversionProfile;
begin
  CreateSheet(AOwner, 'Convert or save', 640);
  FSourceCard := NewCard(ugFilm, Translate('Source'), Translate('A file on this computer, or a link.'));
  FProfileCard := NewCard(ugOptions, Translate('Convert to'), Translate('What the new file will be.'));
  FTargetCard := NewCard(ugFolder, Translate('Save as'), Translate('The original file is not touched.'));
  FStateCard := NewCard(ugInfo, Translate('Ready'), '');
  edtSource := NewEdit('', True);
  btnBrowseSource := NewButton('Browse...', btnBrowseSourceClick);
  cboProfile := NewDrop([]);
  for var I := 0 to ConversionProfileCount - 1 do
    if ConversionProfile(I, Profile) then cboProfile.Items.Add(Translate(Profile.Name));
  cboProfile.ItemIndex := ConvertMP4;
  cboProfile.OnChange := ProfileChanged;
  edtDestination := NewEdit('', True);
  btnBrowseDest := NewButton('Browse...', btnBrowseDestClick);
  pbConvert := TPlayerProgress.Create(Self);
  pbConvert.Parent := FSheet;
  btnStart := NewButton('Convert', btnStartClick);
  btnStart.IsAccent := True;
  btnStart.Default := True;
  btnClose := NewButton('Close', btnCloseClick);
  btnClose.Cancel := True;
  OpenDialogSource := TOpenDialog.Create(Self);
  OpenDialogSource.Filter := LocalizeFilter('All Media Files|*.mp4;*.mkv;*.avi;*.mov;*.flv;*.mp3;*.wav;*.flac;*.ts;*.wmv;*.webm|All Files (*.*)|*.*');
  SaveDialogDest := TSaveDialog.Create(Self);
  tmrMonitor := TTimer.Create(Self);
  tmrMonitor.Enabled := False;
  tmrMonitor.Interval := 500;
  tmrMonitor.OnTimer := tmrMonitorTimer;
  // Opening the window does not allocate another decoder or VLC instance.
  ProfileChanged(nil);
  Dress([edtSource, btnBrowseSource, cboProfile, edtDestination, btnBrowseDest, pbConvert]);
end;

function TFrmConvert.Arrange: Integer;
begin
  var Wide := FWide - 2 * SheetEdge;
  Place(FSourceCard, SheetEdge, 10, Wide, 106);
  Place(edtSource, SheetEdge + 14, 65, Wide - 158, 36);
  Place(btnBrowseSource, SheetEdge + Wide - 134, 65, 120, 36);
  Place(FProfileCard, SheetEdge, 126, Wide, 62);
  Place(cboProfile, SheetEdge + Wide - 374, 140, 360, 34);
  Place(FTargetCard, SheetEdge, 198, Wide, 106);
  Place(edtDestination, SheetEdge + 14, 253, Wide - 158, 36);
  Place(btnBrowseDest, SheetEdge + Wide - 134, 253, 120, 36);
  Place(FStateCard, SheetEdge, 314, Wide, 88);
  Place(pbConvert, SheetEdge + 16, 380, Wide - 32, 8);
  Foot(416, [btnStart, btnClose], []);
  Result := 464;
end;

// What is going on; the longer words are the hint of the card.
procedure TFrmConvert.Say(const Words, Details: string);
begin
  var Head := Translate('Ready');
  var Glyph := ugInfo;
  if FIsConverting then begin Head := Translate('Working'); Glyph := ugSync; end
  else if FSucceeded then begin Head := Translate('Done'); Glyph := ugDone; end;
  FStateCard.Tell(Glyph, Head, LocalizeMessageText(Words));
  FStateCard.Hint := Translate(Details);
  if Details = '' then FStateCard.Hint := FStateCard.Note;
  FStateCard.ShowHint := True;
end;

function TFrmConvert.EnsureEngine: Boolean;
var Args: array[0..6] of PAnsiChar;
begin
  Result := False;
  if FConvertPlayer <> nil then Exit(True);
  if not IsLibVLCLoaded then Exit;
  FEngineModule := PinLibVLCModule;
  if FEngineModule = 0 then Exit;
  Args[0] := '--quiet'; Args[1] := '--no-video-title-show';
  Args[2] := '--avcodec-hw=none'; Args[3] := '--vout=dummy';
  Args[4] := '--aout=adummy'; Args[5] := '--ignore-config';
  // Allow both tracks to register before the muxer writes its header.
  Args[6] := '--sout-mux-caching=5000';
  FConvertInstance := libvlc_new(Length(Args), @Args[0]);
  if FConvertInstance <> nil then FConvertPlayer := libvlc_media_player_new(FConvertInstance);
  Result := FConvertPlayer <> nil;
  if not Result then
  begin
    if FConvertInstance <> nil then libvlc_release(FConvertInstance);
    FConvertInstance := nil;
    FreeLibrary(FEngineModule); FEngineModule := 0;
  end;
end;

destructor TFrmConvert.Destroy;
begin
  tmrMonitor.Enabled := False;
  StopConverting('Cancelled');
  FHDRJob := nil; // worker owns process/stage, never this form
  if FConvertPlayer <> nil then libvlc_media_player_release(FConvertPlayer);
  FConvertPlayer := nil;
  if FConvertInstance <> nil then libvlc_release(FConvertInstance);
  FConvertInstance := nil;
  if FEngineModule <> 0 then FreeLibrary(FEngineModule);
  FEngineModule := 0;
  inherited;
end;

procedure TFrmConvert.ProfileChanged(Sender: TObject);
var Profile: TConversionProfile;
begin
  if FIsConverting or not ConversionProfile(cboProfile.ItemIndex, Profile) then Exit;
  if edtDestination.Text <> '' then
    edtDestination.Text := ChangeFileExt(edtDestination.Text, Profile.Extension);
  FSucceeded := False;
  if Profile.HDRToneMap then
    Say('HDR to SDR: tagged HDR10/HLG, verified linear-light tone mapping.',
      'Local files; source color metadata and peak luminance are required. Dolby Vision is rejected. Optional FFmpeg toolkit must provide zscale, tonemap and H.264/AAC encoders.')
  else if Profile.MaxHeight > 0 then
    Say('SDR source required; HDR tone mapping is unavailable.', 'Use a source you know is SDR. For HDR or an unknown signal, cancel. ' +
      'These profiles do not preserve HDR or provide HDR-to-SDR tone mapping. Conversion still has to decode the source.')
  else if Profile.Remux then
    Say('Copies supported tracks without re-encoding; unsupported containers fail safely.')
  else Say('Press Convert to start.', 'Ready to convert. HDR tone mapping is not provided by these profiles.');
end;

procedure TFrmConvert.SetHDRSourcePeak(Nits: Integer);
begin
  if FIsConverting then Exit;
  if (Nits <> 0) and ((Nits < 100) or (Nits > 10000)) then
    raise EArgumentException.Create('HDR source peak must be automatic (0) or 100..10000 nits');
  FHDRPeakNits := Nits;
end;

procedure TFrmConvert.SelectLighterCopy(MaximumHeight: Cardinal);
begin
  if FIsConverting then Exit;
  if (MaximumHeight <> 480) and (MaximumHeight <> 720) then MaximumHeight := 1080;
  case MaximumHeight of
    480: cboProfile.ItemIndex := ConvertLight480;
    720: cboProfile.ItemIndex := ConvertLight720;
  else cboProfile.ItemIndex := ConvertLight1080;
  end;
  if (edtSource.Text <> '') and (Pos('://', edtSource.Text) = 0) and
    not MediaPathNeedsBackgroundIO(edtSource.Text) then
    if FileExists(edtSource.Text) then
      edtDestination.Text := ChangeFileExt(edtSource.Text, '_' + IntToStr(MaximumHeight) + 'p.mp4');
  ProfileChanged(nil);
end;

procedure TFrmConvert.SetSourceFile(const AFilePath: string);
begin
  if FIsConverting then Exit;
  edtSource.Text := AFilePath; edtDestination.Text := '';
  // Name-only classification comes before every optional UI file probe.
  if (AFilePath <> '') and not AFilePath.Contains('://') and
    not MediaPathNeedsBackgroundIO(AFilePath) then
    if FileExists(AFilePath) then edtDestination.Text := ChangeFileExt(AFilePath, '_converted.mp4');
  ProfileChanged(nil);
  if (AFilePath <> '') and not AFilePath.Contains('://') and
    MediaPathNeedsBackgroundIO(AFilePath) then Say(LocalConversionScope);
end;

procedure TFrmConvert.btnBrowseSourceClick(Sender: TObject);
begin
  if ExecutePlayerFileDialog(OpenDialogSource) then
  begin
    edtSource.Text := OpenDialogSource.FileName;
    if edtDestination.Text = '' then
      edtDestination.Text := ChangeFileExt(OpenDialogSource.FileName, '_converted.mp4');
    ProfileChanged(nil);
  end;
end;

procedure TFrmConvert.btnBrowseDestClick(Sender: TObject);
var Profile: TConversionProfile;
begin
  if not ConversionProfile(cboProfile.ItemIndex, Profile) then Exit;
  SaveDialogDest.Filter := LocalizeFilter('Output file (*' + Profile.Extension + ')|*' + Profile.Extension);
  SaveDialogDest.DefaultExt := Copy(Profile.Extension, 2, MaxInt);
  SaveDialogDest.FileName := edtDestination.Text;
  if ExecutePlayerFileDialog(SaveDialogDest) then edtDestination.Text := SaveDialogDest.FileName;
end;

function TFrmConvert.ValidateConversion(out Error: string): Boolean;
var Source, Destination: string; Profile: TConversionProfile; StreamSource: Boolean;
begin
  Error := ''; Result := False;
  try
    Source := Trim(edtSource.Text);
    Destination := Trim(edtDestination.Text);
    StreamSource := IsSupportedConversionStream(Source);
    ConversionProfile(cboProfile.ItemIndex, Profile);
    if not IsLibVLCLoaded and not Profile.HDRToneMap then Error := 'The conversion engine is unavailable.'
    else if (Source = '') or (Length(Source) > 16384) then Error := 'Choose a source file or a stream URL.'
    else if Source.Contains(#0) or Source.Contains(#13) or Source.Contains(#10) then Error := 'Invalid source reference.'
    else if Source.Contains('://') and not StreamSource then Error := 'Choose an existing file or a supported network stream.'
    else if not StreamSource and MediaPathNeedsBackgroundIO(Source) then Error := LocalConversionScope
    else if not StreamSource and not FileExists(Source) then Error := 'Choose an existing file or a supported network stream.'
    else if not ConversionProfile(cboProfile.ItemIndex, Profile) then Error := 'Choose a conversion profile.'
    else if Destination = '' then Error := 'Choose a destination file.'
    else if Destination.Contains('://') or MediaPathNeedsBackgroundIO(Destination) then Error := LocalConversionScope
    else
    begin
      Destination := ExpandFileName(Destination);
      if not IsSafeConversionPath(Destination) then Error := 'The destination contains unsupported path characters.'
      else if not StreamSource and SameText(ExpandFileName(Source), Destination) then Error := 'The destination must differ from the source.'
      else if FileExists(Destination) or DirectoryExists(Destination) then Error := 'The destination exists. Choose a new file name.'
      else if not DirectoryExists(ExtractFileDir(Destination)) then Error := 'The destination folder does not exist.'
      else if not SameText(ExtractFileExt(Destination), Profile.Extension) then Error := 'The filename extension must match the selected profile.';
    end;
  except Error := 'The source or destination path is invalid.'; end;
  Result := Error = '';
end;

function TFrmConvert.StartConversion(const Source, Destination: string; Profile: Integer;
  Options: TStrings): Boolean;
begin
  Result := False;
  if FIsConverting then
  begin
    FLastError := 'A conversion is already running.';
    Exit;
  end;
  edtSource.Text := Source;
  edtDestination.Text := Destination;
  cboProfile.ItemIndex := Profile;
  FSucceeded := False;
  if not ValidateConversion(FLastError) then Exit;
  try
    Result := DoStart(Options);
  except
    FLastError := 'The conversion could not initialize its source or staging output.';
    StopConverting(FLastError);
    Result := False;
  end;
end;

procedure TFrmConvert.btnStartClick(Sender: TObject);
var Profile: TConversionProfile; ConfirmTitle, ConfirmBody, PeakText: string; Peak: Integer;
begin
  if FIsConverting then
  begin
    StopConverting('Conversion cancelled.');
    Exit;
  end;
  FSucceeded := False;
  if not ValidateConversion(FLastError) then
  begin
    PlayerMessage(FLastError);
    Exit;
  end;
  if ConversionProfile(cboProfile.ItemIndex, Profile) and Profile.HDRToneMap then
  begin
    PeakText := IntToStr(FHDRPeakNits);
    if not PlayerInput('HDR source peak', '0 = read mastering/CLL metadata. Otherwise enter the known source peak (100..10000 nits). Unknown color metadata is rejected.', PeakText, True) then Exit;
    if not TryStrToInt(PeakText, Peak) or ((Peak <> 0) and ((Peak < 100) or (Peak > 10000))) then
    begin PlayerMessage('Enter 0 or a source peak between 100 and 10000 nits.'); Exit; end;
    FHDRPeakNits := Peak;
  end;
  if ConversionProfile(cboProfile.ItemIndex, Profile) and (Profile.MaxHeight > 0) and not Profile.HDRToneMap then
  begin
    // LibVLC 3's used public track ABI does not establish the HDR transfer
    // function. Never infer SDR from resolution, codec or file extension.
    // Ask for this particular job, so changing the source cannot reuse consent.
    if PlayerIsArabic then
    begin
      ConfirmTitle := 'تأكيد مصدر SDR للنسخة الأخف';
      ConfirmBody := 'هذه الملفات مخصصة لمصدر SDR فقط. لا تحافظ على HDR ولا توفر تحويل ألوان HDR إلى SDR؛ ' +
        'وقد تظهر ألوان HDR10 أو HLG أو Dolby Vision بشكل غير صحيح.' + sLineBreak + sLineBreak +
        'إذا كان المصدر HDR أو كنت غير متأكد، اختر إلغاء. اختر موافق فقط لتأكيد أنك تعرف أن هذا المصدر SDR. ' +
        'إنشاء النسخة الأخف ما زال يحتاج إلى فك ترميز المصدر وقد يستغرق وقتاً.';
    end
    else
    begin
      ConfirmTitle := 'Confirm SDR source for lighter copy';
      ConfirmBody := 'These profiles require an SDR source. They do not preserve HDR or provide HDR-to-SDR tone mapping; ' +
        'HDR10, HLG or Dolby Vision may have incorrect colors.' + sLineBreak + sLineBreak +
        'If the source is HDR or you are unsure, choose Cancel. Choose OK only to confirm that you know this source is SDR. ' +
        'Creating the smaller copy still has to decode the source and may take time.';
    end;
    if not PlayerConfirm(ConfirmTitle, ConfirmBody) then
    begin
      FLastError := 'Conversion not started: an SDR source was not confirmed.';
      ProfileChanged(nil);
      Exit;
    end;
  end;
  if not StartConversion(edtSource.Text, edtDestination.Text, cboProfile.ItemIndex) then
    PlayerMessage(FLastError);
end;

procedure TFrmConvert.SetBusy(Value: Boolean; const Status: string);
begin
  FIsConverting := Value;
  // Same translated captions as the layout: 'Start conversion' overflowed the
  // 104 px button and was never localized.
  if Value then btnStart.Caption := Translate('Cancel') else btnStart.Caption := Translate('Convert');
  edtSource.Enabled := not Value; edtDestination.Enabled := not Value;
  cboProfile.Enabled := not Value;
  btnBrowseSource.Enabled := not Value; btnBrowseDest.Enabled := not Value;
  Say(Status);
  tmrMonitor.Enabled := Value;
end;

function TFrmConvert.HasDiskReserve(MinimumBytes: UInt64): Boolean;
var Available, Total, Free: Int64; Directory: string;
begin
  Directory := ExtractFileDir(FDestinationPath);
  if (Directory = '') or Directory.Contains('://') or
    MediaPathNeedsBackgroundIO(Directory) then Exit(False);
  Result := GetDiskFreeSpaceEx(PChar(Directory), Available, Total, @Free) and
    (Available >= 0) and (UInt64(Available) >= MinimumBytes);
end;

function TFrmConvert.DoStart(Options: TStrings): Boolean;
var Source, Pipeline: string; Utf8Source, Utf8Option: UTF8String;
    Profile: TConversionProfile; Nonce: TGUID; Seconds: Double;
begin
  Result := False;
  Source := Trim(edtSource.Text);
  FDestinationPath := ExpandFileName(Trim(edtDestination.Text));
  // Recheck after any confirmation dialog and before disk/staging calls.
  if (not IsSupportedConversionStream(Source) and MediaPathNeedsBackgroundIO(Source)) or
    FDestinationPath.Contains('://') or MediaPathNeedsBackgroundIO(FDestinationPath) then
  begin FLastError := LocalConversionScope; Exit; end;
  FActiveProfile := cboProfile.ItemIndex;
  ConversionProfile(FActiveProfile, Profile);
  if Profile.HDRToneMap then
  begin
    if (Options <> nil) and (Options.Count > 0) then
    begin FLastError := 'HDR export currently accepts complete local files; clip/network options are not supported.'; Exit; end;
    if not StartHDRSDRExport(Source, FDestinationPath, Profile.MaxHeight, FHDRPeakNits, FHDRJob, FLastError) then Exit;
    FSucceeded := False; pbConvert.Position := 0;
    SetBusy(True, 'Probing HDR metadata and preparing tone mapping...');
    Exit(True);
  end;
  FClipStartMS := 0; FClipStopMS := 0;
  if Options <> nil then
    for var Option in Options do
    begin
      if not IsSafeConversionOption(Option) then
      begin FLastError := 'Unsupported conversion media option.'; Exit; end;
      if StartsText(':start-time=', Option) or StartsText(':stop-time=', Option) then
      begin
        if not TryStrToFloat(Copy(Option, Pos('=', Option) + 1, MaxInt), Seconds, TFormatSettings.Invariant) then
        begin FLastError := 'Invalid clip time.'; Exit; end;
        if StartsText(':start-time=', Option) then FClipStartMS := Round(Seconds * 1000)
        else FClipStopMS := Round(Seconds * 1000);
      end;
    end;
  if (FClipStopMS > 0) and (FClipStopMS <= FClipStartMS) then
  begin FLastError := 'Clip end must be later than clip start.'; Exit; end;
  if not HasDiskReserve(256 * 1024 * 1024) then
  begin FLastError := 'At least 256 MiB of available destination space is required.'; Exit; end;
  if not TryAcquireMediaWork(mwConversion, FWorkLease) then
  begin
    FLastError := 'Conversion deferred while another media job or demanding playback is active. Try again when it finishes.';
    Exit;
  end;
  try
  if not EnsureEngine then
  begin FLastError := 'Unable to create the conversion engine.'; Exit; end;
  CleanupStaging;
  if CreateGUID(Nonce) <> 0 then
  begin FLastError := 'Unable to create a conversion job identifier.'; Exit; end;
  FStagingDirectory := TPath.Combine(ExtractFileDir(FDestinationPath),
    'vlc-convert-' + GUIDToString(Nonce).Replace('{', '').Replace('}', ''));
  if not CreateDir(FStagingDirectory) then
  begin FStagingDirectory := ''; FLastError := 'Unable to create the conversion staging directory.'; Exit; end;
  FStagingPath := TPath.Combine(FStagingDirectory, 'output' + Profile.Extension);
  try
    if not BuildConversionPipeline(FActiveProfile, FStagingPath, Pipeline, FLastError) then Exit;
    Utf8Source := UTF8Encode(Source);
    if Pos('://', Source) > 0 then
      FConvertMedia := libvlc_media_new_location(FConvertInstance, PAnsiChar(Utf8Source))
    else FConvertMedia := libvlc_media_new_path(FConvertInstance, PAnsiChar(Utf8Source));
    if FConvertMedia = nil then
    begin FLastError := 'Unable to open the conversion source.'; Exit; end;
    Utf8Option := UTF8Encode(Pipeline);
    libvlc_media_add_option(FConvertMedia, PAnsiChar(Utf8Option));
    libvlc_media_add_option(FConvertMedia, ':avcodec-hw=none');
    libvlc_media_add_option(FConvertMedia, ':no-sout-keep');
    if Profile.Remux then libvlc_media_add_option(FConvertMedia, ':sout-all');
    if Options <> nil then
      for var Option in Options do
      begin
        Utf8Option := UTF8Encode(Option);
        libvlc_media_add_option(FConvertMedia, PAnsiChar(Utf8Option));
      end;
    libvlc_media_player_set_media(FConvertPlayer, FConvertMedia);
    if libvlc_media_player_play(FConvertPlayer) <> 0 then
    begin FLastError := 'The conversion could not start.'; Exit; end;
    FStartedTick := GetTickCount64;
    FLastActivityTick := FStartedTick; FLastGuardTick := FStartedTick;
    FLastOutputBytes := 0; FLastInputTime := -1; FExpectedDuration := 0;
    FSucceeded := False;
    SetBusy(True, 'Converting a separate file...');
    pbConvert.Position := 0;
    Result := True;
  finally
    if not Result then
    begin ReleasePlayers; CleanupStaging; end;
  end;
  finally
    if not Result then FWorkLease := nil;
  end;
end;

procedure TFrmConvert.ReleasePlayers;
begin
  if FVerifyPlayer <> nil then
  begin
    libvlc_media_player_stop(FVerifyPlayer);
    libvlc_media_player_set_media(FVerifyPlayer, nil);
    libvlc_media_player_release(FVerifyPlayer); FVerifyPlayer := nil;
  end;
  if FVerifyMedia <> nil then
  begin libvlc_media_release(FVerifyMedia); FVerifyMedia := nil; end;
  if FConvertPlayer <> nil then
  begin
    libvlc_media_player_stop(FConvertPlayer);
    libvlc_media_player_set_media(FConvertPlayer, nil);
  end;
  if FConvertMedia <> nil then
  begin libvlc_media_release(FConvertMedia); FConvertMedia := nil; end;
end;

procedure TFrmConvert.CleanupStaging;
begin
  // Only paths created for this job are removed. Never touch the user's source
  // or final destination, including when final publication loses a filename race.
  if FStagingPath <> '' then System.SysUtils.DeleteFile(FStagingPath);
  if FStagingDirectory <> '' then RemoveDir(FStagingDirectory);
  FStagingPath := ''; FStagingDirectory := '';
end;

procedure TFrmConvert.StopConverting(const AMessage: string);
begin
  if FHDRJob <> nil then
  begin
    FHDRJob.Cancel;
    if not FHDRJob.Snapshot.Finished then
    begin SetBusy(True, 'Cancelling HDR export and joining its process...'); Exit; end;
    FHDRJob := nil;
  end;
  tmrMonitor.Enabled := False;
  ReleasePlayers;
  CleanupStaging;
  FWorkLease := nil;
  SetBusy(False, AMessage);
end;

function TFrmConvert.VerifyOutput: Boolean;
var Path: UTF8String; Info: TSearchRec;
begin
  Result := False;
  if (FStagingPath = '') or (FindFirst(FStagingPath, faAnyFile, Info) <> 0) then Exit;
  try if Info.Size < 128 then Exit; finally FindClose(Info); end;
  Path := UTF8Encode(FStagingPath);
  FVerifyMedia := libvlc_media_new_path(FConvertInstance, PAnsiChar(Path));
  if FVerifyMedia = nil then Exit;
  libvlc_media_add_option(FVerifyMedia, ':avcodec-hw=none');
  libvlc_media_add_option(FVerifyMedia, ':vout=dummy');
  libvlc_media_add_option(FVerifyMedia, ':aout=adummy');
  FVerifyPlayer := libvlc_media_player_new(FConvertInstance);
  if FVerifyPlayer = nil then Exit;
  libvlc_media_player_set_media(FVerifyPlayer, FVerifyMedia);
  if libvlc_media_player_play(FVerifyPlayer) <> 0 then Exit;
  FVerifyLastTime := 0;
  FVerifyDeadline := GetTickCount64 + 30000;
  SetBusy(True, 'Verifying the staged output...');
  Result := True;
end;

function TFrmConvert.ValidateOutputVideo: Boolean;
var Profile: TConversionProfile; W, H: Cardinal; Duration: Int64;
begin
  Result := False;
  if not ConversionProfile(FActiveProfile, Profile) then Exit;
  if FExpectVideo then
  begin
    W := 0; H := 0;
    if (libvlc_video_get_size(FVerifyPlayer, 0, @W, @H) <> 0) or (W = 0) or (H = 0) then Exit;
    if (Profile.MaxHeight > 0) and ((W > Profile.MaxWidth) or (H > Profile.MaxHeight)) then Exit;
  end;
  Duration := libvlc_media_player_get_length(FVerifyPlayer);
  if Duration <= 0 then Duration := libvlc_media_get_duration(FVerifyMedia);
  // Raw FLAC has no duration when the encoder leaves STREAMINFO's sample count unset.
  if (Duration <= 0) and (FActiveProfile = ConvertFLAC) and
     (libvlc_media_player_get_state(FVerifyPlayer) = libvlc_Ended) then
    Duration := FVerifyLastTime;
  if (FExpectedDuration > 0) and (Duration <= 0) then Exit;
  if (FExpectedDuration > 0) and (Duration > 0) and
     (Duration + Max(Int64(2000), FExpectedDuration div 100) < FExpectedDuration) then Exit;
  if (FClipStopMS > 0) and (FExpectedDuration > 0) and
     (Duration > FExpectedDuration + Max(Int64(2000), FExpectedDuration div 100)) then Exit;
  Result := True;
end;

function TFrmConvert.PublishOutput: Boolean;
begin
  Result := False;
  // Release decoder handles before the same-volume atomic move. No replace flag.
  ReleasePlayers;
  if not MoveFileEx(PChar(FStagingPath), PChar(FDestinationPath), MOVEFILE_WRITE_THROUGH) then
  begin FLastError := 'Unable to publish output; the destination may already exist.'; Exit; end;
  FStagingPath := '';
  if FStagingDirectory <> '' then RemoveDir(FStagingDirectory);
  FStagingDirectory := '';
  FWorkLease := nil; // players are stopped/released before returning the work budget
  Result := True;
end;

procedure TFrmConvert.tmrMonitorTimer(Sender: TObject);
const MaximumOutputBytes: Int64 = Int64(64) * 1024 * 1024 * 1024;
var State: libvlc_state_t; Stats: TLibVLCMediaStats; Ready: Boolean; Position: Single;
    NowTick: UInt64; Bytes, InputTime: Int64; Info: TSearchRec; Profile: TConversionProfile;
begin
  if not FIsConverting then Exit;
  if FHDRJob <> nil then
  begin
    var HDR := FHDRJob.Snapshot;
    if HDR.DurationMS > 0 then pbConvert.Position := EnsureRange(Round(HDR.PositionMS * 100.0 / HDR.DurationMS), 0, 99);
    if HDR.Finished then
    begin
      FSucceeded := HDR.Succeeded; FLastError := HDR.ErrorCode; FHDRJob := nil;
      if FSucceeded then begin pbConvert.Position := 100; SetBusy(False, 'Saved verified SDR: ' + ExtractFileName(HDR.Destination)); end
      else if HDR.Cancelled then SetBusy(False, 'HDR export cancelled.')
      else SetBusy(False, 'HDR export: ' + FLastError);
    end;
    Exit;
  end;
  NowTick := GetTickCount64;
  if FVerifyPlayer <> nil then
  begin
    Stats := Default(TLibVLCMediaStats);
    State := libvlc_media_player_get_state(FVerifyPlayer);
    FVerifyLastTime := Max(FVerifyLastTime, libvlc_media_player_get_time(FVerifyPlayer));
    Ready := False;
    if libvlc_media_get_stats(FVerifyMedia, @Stats) <> 0 then
      Ready := (not FExpectVideo or (Stats.DecodedVideo > 0)) and
        (not FExpectAudio or (Stats.DecodedAudio > 0));
    if Ready and ValidateOutputVideo then
    begin
      if PublishOutput then
      begin
        FLastError := '';
        FSucceeded := True;
        SetBusy(False, 'Saved: ' + ExtractFileName(FDestinationPath));
        pbConvert.Position := 100;
      end
      else StopConverting(FLastError);
    end
    else if (State = libvlc_Error) or (State = libvlc_Ended) or (NowTick >= FVerifyDeadline) then
    begin
      FLastError := 'The output failed decode, duration or resolution verification.';
      StopConverting(FLastError);
    end;
    Exit;
  end;
  if FConvertPlayer = nil then Exit;
  State := libvlc_media_player_get_state(FConvertPlayer);
  Position := libvlc_media_player_get_position(FConvertPlayer);
  if not IsNan(Position) and not IsInfinite(Position) and (Position >= 0) then
    pbConvert.Position := EnsureRange(Round(Position * 100), 0, 99);
  if NowTick - FLastGuardTick >= 1000 then
  begin
    FLastGuardTick := NowTick; Bytes := 0;
    if FindFirst(FStagingPath, faAnyFile, Info) = 0 then
      try Bytes := Info.Size; finally FindClose(Info); end;
    InputTime := libvlc_media_player_get_time(FConvertPlayer);
    if (Bytes > FLastOutputBytes) or (InputTime > FLastInputTime) then FLastActivityTick := NowTick;
    FLastOutputBytes := Bytes; FLastInputTime := InputTime;
    if not HasDiskReserve(64 * 1024 * 1024) then FLastError := 'Conversion stopped before exhausting destination space.'
    else if Bytes > MaximumOutputBytes then FLastError := 'Conversion exceeded the 64 GiB output limit.'
    else if NowTick - FStartedTick > UInt64(48) * 60 * 60 * 1000 then FLastError := 'Conversion exceeded its 48 hour work limit.'
    else if NowTick - FLastActivityTick > 120000 then FLastError := 'Conversion made no input or output progress for two minutes.'
    else FLastError := '';
    if FLastError <> '' then begin StopConverting(FLastError); Exit; end;
  end;
  if State = libvlc_Ended then
  begin
    ConversionProfile(FActiveProfile, Profile);
    FExpectVideo := False; FExpectAudio := False;
    // Stream-output does not necessarily create an audio output; inspect source
    // elementary streams rather than relying on active output track counts.
    var Tracks: PPlibvlc_media_track_t := nil;
    var Count := libvlc_media_tracks_get(FConvertMedia, @Tracks);
    try
      if Tracks <> nil then
        for var I := 0 to Integer(Min(Count, Cardinal(256))) - 1 do
        begin
          var Track := PPlibvlc_media_track_t(NativeUInt(Tracks) + NativeUInt(I) * SizeOf(Pointer))^;
          if Track <> nil then
          begin
            if Track^.i_type = libvlc_track_video then FExpectVideo := not Profile.AudioOnly;
            if Track^.i_type = libvlc_track_audio then FExpectAudio := True;
          end;
        end;
    finally if Tracks <> nil then libvlc_media_tracks_release(Tracks, Count); end;
    // A video profile must not report success with an audio-only fallback output.
    if not Profile.AudioOnly and not Profile.Remux then FExpectVideo := True;
    if Profile.AudioOnly then FExpectAudio := True;
    // Player time is an absolute source timestamp when start-time is used.
    // Prefer declared source duration, then bound it by the requested clip end.
    FExpectedDuration := libvlc_media_player_get_length(FConvertPlayer);
    if FExpectedDuration <= 0 then FExpectedDuration := libvlc_media_get_duration(FConvertMedia);
    if FExpectedDuration <= 0 then
      FExpectedDuration := Max(FLastInputTime, libvlc_media_player_get_time(FConvertPlayer));
    if FClipStopMS > 0 then
      if FExpectedDuration > 0 then FExpectedDuration := Min(FExpectedDuration, FClipStopMS)
      else FExpectedDuration := FClipStopMS;
    FExpectedDuration := Max(Int64(0), FExpectedDuration - FClipStartMS);
    ReleasePlayers; // flush the muxer before opening the staged file
    if not (FExpectVideo or FExpectAudio) or not VerifyOutput then
    begin FLastError := 'Unable to verify the staged conversion output.'; StopConverting(FLastError); end;
  end
  else if State = libvlc_Error then
  begin
    FLastError := 'Conversion failed. Check codec support and destination permissions.';
    StopConverting(FLastError);
  end;
end;

procedure TFrmConvert.btnCloseClick(Sender: TObject);
begin
  if FIsConverting then
    StopConverting('Cancelled');
  Close;
end;

end.
