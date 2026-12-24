program VLCModern;

uses
  Winapi.Windows,
  CrashTrace,
  SafeStartup,
  Vcl.Forms,
  Vcl.Themes,
  Vcl.Styles,
  System.SysUtils,
  InstanceBroker,
  PortableUpdate,
  PlaybackWarmUp,
  IPTVTaskScheduler,
  IPTVSubsystem,
  IPTVBackgroundRecording,
  IPTVDVRService,
  CoreAudioWorkerLifetime,
  PlatformMediaDownload,
  LibVLC in 'src\core\LibVLC.pas',
  Lut3D in 'src\core\Lut3D.pas',
  D3D11ShaderRenderer in 'src\core\D3D11ShaderRenderer.pas',
  OpenSubtitlesDownloader in 'src\core\OpenSubtitlesDownloader.pas',
  PlaybackResumeStore in 'src\core\PlaybackResumeStore.pas',
  WebRemoteServer in 'src\core\WebRemoteServer.pas',
  YtDlpResolver in 'src\core\YtDlpResolver.pas',
  VideoInput in 'src\core\VideoInput.pas',
  CurvedControls in 'src\ui\CurvedControls.pas',
  PlayerDialogs in 'src\ui\PlayerDialogs.pas',
  PromptWindows in 'src\ui\PromptWindows.pas',
  PlayerListSkin in 'src\ui\PlayerListSkin.pas',
  PlayerMenu in 'src\ui\PlayerMenu.pas',
  WatermarkOSD in 'src\ui\WatermarkOSD.pas',
  TaskbarManager in 'src\ui\TaskbarManager.pas',
  MainForm in 'src\forms\MainForm.pas' {FrmMain},
  EffectsForm in 'src\forms\EffectsForm.pas' {FrmEffects},
  MediaInfoForm in 'src\forms\MediaInfoForm.pas' {FrmMediaInfo},
  JumpTimeForm in 'src\forms\JumpTimeForm.pas' {FrmJumpTime},
  PreferencesForm in 'src\forms\PreferencesForm.pas' {FrmPreferences},
  BookmarksForm in 'src\forms\BookmarksForm.pas' {FrmBookmarks},
  OpenMediaForm in 'src\forms\OpenMediaForm.pas' {FrmOpenMedia},
  ConvertForm in 'src\forms\ConvertForm.pas' {FrmConvert},
  IPTVForm in 'src\forms\IPTVForm.pas' {FrmIPTV},
  MessagesForm in 'src\forms\MessagesForm.pas' {FrmMessages},
  CustomizeForm in 'src\forms\CustomizeForm.pas' {FrmCustomize},
  PlayerLanguage in 'src\core\PlayerLanguage.pas',
  AboutForm in 'src\forms\AboutForm.pas' {FrmAbout};

{$R 'res\VLCModern.res'}

var BackgroundExitCode:Integer;
begin
  if RunPrecheckCommand then Halt(0);
  if TryRunIPTVDVRServiceCommand(BackgroundExitCode) then Halt(BackgroundExitCode);
  if TryRunIPTVBackgroundRecordingWorker(BackgroundExitCode) then Halt(BackgroundExitCode);
  // Compilers, scans and exports at normal priority otherwise delay opening,
  // seeking and picture timing when they keep every core busy.
  if GetPriorityClass(GetCurrentProcess) = NORMAL_PRIORITY_CLASS then
    SetPriorityClass(GetCurrentProcess, ABOVE_NORMAL_PRIORITY_CLASS);
  Application.Initialize;
  Application.Title := 'VLC Modern';
  try
    Application.Icon.Handle := LoadIcon(HInstance, 'MAINICON');
  except
  end;
  FinishPortableUpdateStartup;
  if ForwardToRunningPlayer then Exit;
  BeginPlayerSession;
  // IPTV recovery is lazy and isolated from local/online media playback.
  // MainForm requests it on a worker only when the user opens IPTV.
  InitializePlayerLanguage;
  InitializePlayerAppearance;
  Application.MainFormOnTaskbar := True;

  try
    Application.CreateForm(TFrmMain, FrmMain);
    Application.Run;
  finally
    // Join before ANY unit finalizer can free SQL/provider locks used by work.
    // Never terminate a worker while it owns a database or native HTTP request.
    GAppClosing:=True;
    try
      // VCL can defer caFree after Application.Run returns.
      if Application.MainForm<>nil then Application.MainForm.Free;
      FrmMain:=nil;
    finally
      ShutdownPlatformMediaDownloads(INFINITE);
      ShutdownCoreAudioWorkers(INFINITE);
      TOpenSubtitlesDownloader.Shutdown(INFINITE);
      TYtDlpResolver.Shutdown(INFINITE);
      ShutdownIPTVTasks(INFINITE);
      ReleaseIPTVSubsystem;
    end;
  end;
  EndPlayerSession(True);
end.
