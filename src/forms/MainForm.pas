unit MainForm;

interface

uses SessionMute, PlayerChrome, FloatingIconLayer,
  ScreenMotion, SettingsStore, PlayerLanguage, PlaylistSource, UiTween, IPTVPlaybackCore, IPTVMediaJobs, IPTVRecordingRuntime, IPTVTaskScheduler, MediaExportJobs, PlaybackSession, PlatformMediaCatalog, VideoPlaybackPolicy, LocalMediaLibrary, IPTVTimeShift, IPTVMultiviewForm, RendererEventLease, MediaWorkCoordinator, SafeStartup, AudioDeviceService, AudioPolicy, PlaybackPerformance, IPTVFailover, IPTVLibraryDB, SeriesPlaybackPolicy, ProgrammeGuide, LibraryWatchService, NetworkLibraryDiscovery, SeriesSegmentDetection, AudioContinuity, SystemMediaControls, VideoDecoderCapabilities, VideoReverseFrames, IsolatedPlayerForm, PlatformMediaDownload, MediaToolClip, SeekPreviewModel, SeekPreviewManifest, NetworkBrowse, DiscordPresence, TrayController, LrcLyrics, ListenBrainz, EmbeddedArt, PlatformStreamBridge,
  Winapi.Windows, Winapi.Messages, Winapi.UxTheme, System.SysUtils, System.Classes, System.Types, System.Math,
  System.UITypes, System.Generics.Collections, Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.ExtCtrls,
  Vcl.StdCtrls, Vcl.ComCtrls, Vcl.Menus, Vcl.Themes, Vcl.FileCtrl, Vcl.AppEvnts,
  Winapi.ShellAPI, Winapi.ActiveX, Winapi.GDIPAPI, Winapi.GDIPOBJ, LibVLC, Lut3D, D3D11ShaderRenderer, CurvedControls, IconSets, ShortcutBoard, TaskbarManager, SeekPreview, PlayerSettings, PlayerFlyout, AudioStage, DockThemes, AudioMeter, MediaImport, OpenSubtitlesDownloader, PlaybackResumeStore, WebRemoteServer, YtDlpResolver, VideoSaveProgress, SrtTools;

const
  WM_USER_VIDEO_RIGHTCLICK = WM_USER + 101;
  WM_USER_VIDEO_LEFTCLICK  = WM_USER + 102;
  WM_USER_VIDEO_DBLCLICK   = WM_USER + 103;
  WM_USER_VIDEO_WHEEL      = WM_USER + 104;
  WM_USER_VIDEO_MOUSEMOVE  = WM_USER + 105;
  DockSpeedRates: array[0..8] of Integer = (25, 50, 75, 100, 125, 150, 200, 300, 400);

type
  TIPTVPolicyReference = record
    Scope, Category: string;
  end;
  TStalkerPlaylistSource = record
    Portal, MAC, Command: string;
  end;

  TLoopMode = (lmOff, lmLoopAll, lmLoopOne);
  TPlaybackTimeLabel = class(TLabel)
  private
    FLiveText: string;
    FLiveActive: Boolean;
    FOnLiveChanged: TNotifyEvent;
  protected
    procedure Paint; override;
  public
    procedure SetLive(const Status: string; Active: Boolean);
    function IsLive: Boolean;
    property OnLiveChanged: TNotifyEvent read FOnLiveChanged write FOnLiveChanged;
    function RequiredWidth: Integer;
  end;

  TPlayerDockPanel = class(TPanel)
  protected
    procedure CreateParams(var Params: TCreateParams); override;
  end;
  TShaderFilter = (sfInvert, sfSharpen, sfEdgeDetect, sfFilmGrain, sfDenoise, sfSepia, sfPosterize, sfAnaglyph);

  // Everything on the control bar.
  TDockParts = record
    Card: TModernCardPanel;
    Seek: TModernSeekBar;
    Time: TPlaybackTimeLabel;
    Volume: TModernVolumeSlider;
    Percent: TLabel;
    Buttons: array[0..10] of TModernVectorButton;
  end;

  TFrmMain = class(TPlayerWindow)
    MainMenu1: TMainMenu;
    mnuMedia: TMenuItem;
    mnuOpenFile: TMenuItem;
    mnuOpenMultiple: TMenuItem;
    mnuOpenFolder: TMenuItem;
    mnuOpenDisc: TMenuItem;
    mnuOpenURL: TMenuItem;
    mnuOpenCapture: TMenuItem;
    mnuScreenCapture: TMenuItem;
    mnuOpenClipboard: TMenuItem;
    mnuRecentMedia: TMenuItem;
    mnuSep1: TMenuItem;
    mnuSavePlaylist: TMenuItem;
    mnuConvert: TMenuItem;
    mnuStream: TMenuItem;
    mnuSepMedia2: TMenuItem;
    mnuQuitAtEnd: TMenuItem;
    mnuQuit: TMenuItem;
    mnuPlayback: TMenuItem;
    mnuTitle: TMenuItem;
    mnuChapters: TMenuItem;
    mnuProgram: TMenuItem;
    mnuBookmarks: TMenuItem;
    mnuSleepTimer: TMenuItem;
    mnuSleepOff: TMenuItem;
    mnuSleep15: TMenuItem;
    mnuSleep30: TMenuItem;
    mnuSleep60: TMenuItem;
    mnuSleep90: TMenuItem;
    mnuRenderer: TMenuItem;
    mnuSpeed: TMenuItem;
    mnuSpeed025: TMenuItem;
    mnuSpeed05: TMenuItem;
    mnuSpeed075: TMenuItem;
    mnuSpeed10: TMenuItem;
    mnuSpeed125: TMenuItem;
    mnuSpeed15: TMenuItem;
    mnuSpeed20: TMenuItem;
    mnuSpeed30: TMenuItem;
    mnuSpeed40: TMenuItem;
    mnuSep2: TMenuItem;
    mnuJumpFwd: TMenuItem;
    mnuJumpBack: TMenuItem;
    mnuJumpTime: TMenuItem;
    mnuSkipOpening: TMenuItem;
    mnuSkipEnding: TMenuItem;
    mnuSepPlay2: TMenuItem;
    mnuPlayPause: TMenuItem;
    mnuStop: TMenuItem;
    mnuPrevious: TMenuItem;
    mnuNext: TMenuItem;
    mnuRecord: TMenuItem;
    mnuAudio: TMenuItem;
    mnuAudioTrack: TMenuItem;
    mnuAudioDevice: TMenuItem;
    mnuCycleAudioDevice: TMenuItem;
    mnuAudioChannel: TMenuItem;
    mnuEQPresets: TMenuItem;
    mnuChannelStereo: TMenuItem;
    mnuChannelRStereo: TMenuItem;
    mnuChannelLeft: TMenuItem;
    mnuChannelRight: TMenuItem;
    mnuChannelDolby: TMenuItem;
    mnuVolUp: TMenuItem;
    mnuVolDown: TMenuItem;
    mnuMute: TMenuItem;
    mnuAudioDelayPlus: TMenuItem;
    mnuAudioDelayMinus: TMenuItem;
    mnuSepAudioFilters: TMenuItem;
    mnuVoiceClarifier: TMenuItem;
    mnuNightMode: TMenuItem;
    mnuHeadphoneSurround: TMenuItem;
    mnuKaraokeMode: TMenuItem;
    mnuAudioPassthrough: TMenuItem;
    mnuAudioRecord: TMenuItem;
    mnuSep3: TMenuItem;
    mnuAudioEqualizer: TMenuItem;
    mnuVideo: TMenuItem;
    mnuFullscreen: TMenuItem;
    mnuAlwaysOnTop: TMenuItem;
    mnuSep4: TMenuItem;
    mnuAspect: TMenuItem;
    mnuAspectDef: TMenuItem;
    mnuAspect169: TMenuItem;
    mnuAspect43: TMenuItem;
    mnuAspect1610: TMenuItem;
    mnuAspect11: TMenuItem;
    mnuAspect235: TMenuItem;
    mnuCrop: TMenuItem;
    mnuCropDef: TMenuItem;
    mnuCrop169: TMenuItem;
    mnuCrop43: TMenuItem;
    mnuCrop1610: TMenuItem;
    mnuCrop11: TMenuItem;
    mnuDeinterlace: TMenuItem;
    mnuDeinterlaceAuto: TMenuItem;
    mnuDeinterlaceOn: TMenuItem;
    mnuDeinterlaceOff: TMenuItem;
    mnuSep5: TMenuItem;
    mnuSnapshot: TMenuItem;
    mnuCleanSnapshot: TMenuItem;
    mnuThumbnailSheet: TMenuItem;
    mnuAnimatedGif: TMenuItem;
    mnuRecordVideoMP4: TMenuItem;
    mnuVideoPresets: TMenuItem;
    mnuProfileDefault: TMenuItem;
    mnuProfileCinema: TMenuItem;
    mnuProfileAnime: TMenuItem;
    mnuProfileEyeComfort: TMenuItem;
    mnuProfileNoir: TMenuItem;
    mnuProfileSports: TMenuItem;
    mnuShaders: TMenuItem;
    mnuShaderInvert: TMenuItem;
    mnuShaderSharpen: TMenuItem;
    mnuShaderDenoise: TMenuItem;
    mnuShaderFilmGrain: TMenuItem;
    mnuShaderEdgeDetect: TMenuItem;
    mnuShaderSepia: TMenuItem;
    mnuShaderPosterize: TMenuItem;
    mnuShaderAnaglyph: TMenuItem;
    mnuSepShader: TMenuItem;
    mnuShaderReset: TMenuItem;
    mnuPanScan: TMenuItem;
    mnuPanReset: TMenuItem;
    mnuPanZoomIn: TMenuItem;
    mnuPanZoomOut: TMenuItem;
    mnuPanLeft: TMenuItem;
    mnuPanRight: TMenuItem;
    mnuPanUp: TMenuItem;
    mnuPanDown: TMenuItem;
    mnuPanScale169: TMenuItem;
    mnuPanScale43: TMenuItem;
    mnuLoad3DLUT: TMenuItem;
    mnuGPUShaders: TMenuItem;
    mnuGPUAnime4K: TMenuItem;
    mnuGPUCAS: TMenuItem;
    mnuGPUDeband: TMenuItem;
    mnuGPUACES: TMenuItem;
    mnuGPUCRT: TMenuItem;
    mnuGPULevels: TMenuItem;
    mnuGPUBT601: TMenuItem;
    mnuSepGPULoad: TMenuItem;
    mnuGPULoadHLSL: TMenuItem;
    mnuGPUDisable: TMenuItem;
    mnu3DMode: TMenuItem;
    mnu3DNormal: TMenuItem;
    mnu3DSBS: TMenuItem;
    mnu3DTAB: TMenuItem;
    mnuScaling: TMenuItem;
    mnuScaleSpline36: TMenuItem;
    mnuScaleLanczos: TMenuItem;
    mnuScaleBicubic: TMenuItem;
    mnuScaleBilinear: TMenuItem;
    mnuSubtitle: TMenuItem;
    mnuAddSub: TMenuItem;
    mnuAddSecondarySub: TMenuItem;
    mnuSubTrack: TMenuItem;
    mnuSubDelayPlus: TMenuItem;
    mnuSubDelayMinus: TMenuItem;
    mnuSubSizePlus: TMenuItem;
    mnuSubSizeMinus: TMenuItem;
    mnuSubMoveUp: TMenuItem;
    mnuSubMoveDown: TMenuItem;
    mnuDownloadOnlineSub: TMenuItem;
    mnuTranslateSub: TMenuItem;
    mnuTools: TMenuItem;
    mnuEffects: TMenuItem;
    mnuTrackSync: TMenuItem;
    mnuMediaInfo: TMenuItem;
    mnuCodecInfo: TMenuItem;
    mnuVLM: TMenuItem;
    mnuProgramGuide: TMenuItem;
    mnuMessages: TMenuItem;
    mnuPlugins: TMenuItem;
    mnuThemes: TMenuItem;
    mnuWebRemote: TMenuItem;
    mnuSepTools: TMenuItem;
    mnuCustomizeInterface: TMenuItem;
    mnuPreferences: TMenuItem;
    mnuView: TMenuItem;
    mnuViewPlaylist: TMenuItem;
    mnuDockedPlaylist: TMenuItem;
    mnuSepView1: TMenuItem;
    mnuViewAlwaysOnTop: TMenuItem;
    mnuMinimal: TMenuItem;
    mnuViewFullscreen: TMenuItem;
    mnuAdvancedControls: TMenuItem;
    mnuStatusBar: TMenuItem;
    mnuBorderless: TMenuItem;
    mnuStatsHUD: TMenuItem;
    mnuSepView2: TMenuItem;
    mnuAddInterface: TMenuItem;
    mnuVLSub: TMenuItem;
    mnuHelp: TMenuItem;
    mnuHotkeys: TMenuItem;
    mnuAbout: TMenuItem;

    PopupMenuVideo: TPopupMenu;
    popPlayPause: TMenuItem;
    popStop: TMenuItem;
    popNext: TMenuItem;
    popPrevious: TMenuItem;
    popJumpFwd: TMenuItem;
    popJumpBack: TMenuItem;
    popJumpTime: TMenuItem;
    popABRepeat: TMenuItem;
    popNextFrame: TMenuItem;
    popSep1: TMenuItem;
    popVideo: TMenuItem;
    popFullscreen: TMenuItem;
    popAlwaysOnTop: TMenuItem;
    popAspect: TMenuItem;
    popAspectDef: TMenuItem;
    popAspect169: TMenuItem;
    popAspect43: TMenuItem;
    popAspect1610: TMenuItem;
    popAspect11: TMenuItem;
    popAspect235: TMenuItem;
    popCrop: TMenuItem;
    popCropDef: TMenuItem;
    popCrop169: TMenuItem;
    popCrop43: TMenuItem;
    popCrop1610: TMenuItem;
    popCrop11: TMenuItem;
    popDeinterlace: TMenuItem;
    popDeinterlaceAuto: TMenuItem;
    popDeinterlaceOn: TMenuItem;
    popDeinterlaceOff: TMenuItem;
    popSnapshot: TMenuItem;
    popAudio: TMenuItem;
    popAudioTrack: TMenuItem;
    popAudioChannel: TMenuItem;
    popChanStereo: TMenuItem;
    popChanRStereo: TMenuItem;
    popChanLeft: TMenuItem;
    popChanRight: TMenuItem;
    popChanDolby: TMenuItem;
    popVolUp: TMenuItem;
    popVolDown: TMenuItem;
    popMute: TMenuItem;
    popAudioDelayPlus: TMenuItem;
    popAudioDelayMinus: TMenuItem;
    popSepAudioFilters: TMenuItem;
    popVoiceClarifier: TMenuItem;
    popNightMode: TMenuItem;
    popHeadphoneSurround: TMenuItem;
    popKaraokeMode: TMenuItem;
    popAudioPassthrough: TMenuItem;
    popEQPresets: TMenuItem;
    popEffects: TMenuItem;
    popSubtitle: TMenuItem;
    popAddSub: TMenuItem;
    popAddSecondarySub: TMenuItem;
    popSubTrack: TMenuItem;
    popSubDelayPlus: TMenuItem;
    popSubDelayMinus: TMenuItem;
    popSpeed: TMenuItem;
    popSpeed025: TMenuItem;
    popSpeed05: TMenuItem;
    popSpeed075: TMenuItem;
    popSpeed10: TMenuItem;
    popSpeed125: TMenuItem;
    popSpeed15: TMenuItem;
    popSpeed20: TMenuItem;
    popSpeed30: TMenuItem;
    popSpeed40: TMenuItem;
    popSep2: TMenuItem;
    popMediaInfo: TMenuItem;
    popPlaylist: TMenuItem;
    popOpenFile: TMenuItem;
    popOpenURL: TMenuItem;
    popSep3: TMenuItem;
    popThemes: TMenuItem;
    popBookmarks: TMenuItem;
    popStatsHUD: TMenuItem;
    popPreferences: TMenuItem;
    popExit: TMenuItem;

    pnlRoot: TPanel;
    pnlVideoContainer: TPanel;
    pnlVideo: TPanel;
    lblOSD: TLabel;
    lblStatsHUD: TLabel;

    pnlPlaylist: TPanel;
    pnlPlaylistHeader: TPanel;
    lblPlaylistTitle: TLabel;
    btnHidePlaylist: TPlayerTextButton;
    lstPlaylist: TListBox;
    pnlPlaylistBottom: TPanel;

    pnlBottom: TPlayerDockPanel;
    pnlProgressRow: TPanel;
    tbProgress: TPlayerSlider;
    lblTime: TLabel;

    pnlControlsRow: TPanel;
    pnlTransport: TPanel;
    pnlVolume: TPanel;
    tbVolume: TPlayerSlider;
    lblVolPct: TLabel;
    pnlRightControls: TPanel;
    cboAspect: TComboBox;
    cboSpeed: TComboBox;

    tmrUpdate: TTimer;
    tmrOSD: TTimer;
    OpenDialog1: TOpenDialog;
    OpenDialogSub: TOpenDialog;
    SaveDialogPlaylist: TSaveDialog;
    OpenDialogPlaylist: TOpenDialog;

    procedure FormCreate(Sender: TObject);
    procedure FormShow(Sender: TObject);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormDestroy(Sender: TObject);
    procedure FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);

    procedure mnuOpenFileClick(Sender: TObject);
    procedure mnuOpenMultipleClick(Sender: TObject);
    procedure mnuOpenFolderClick(Sender: TObject);
    procedure mnuOpenDiscClick(Sender: TObject);
    procedure mnuOpenURLClick(Sender: TObject);
    procedure mnuIPTVClick(Sender: TObject);
    procedure mnuOpenCaptureClick(Sender: TObject);
    procedure mnuOpenClipboardClick(Sender: TObject);
    procedure mnuConvertClick(Sender: TObject);
    procedure mnuStreamClick(Sender: TObject);
    procedure mnuBookmarksClick(Sender: TObject);
    procedure mnuPreferencesClick(Sender: TObject);
    procedure OnBookmarkJump(ATimeMs: Int64);
    procedure mnuSavePlaylistClick(Sender: TObject);
    procedure mnuLoadPlaylistClick(Sender: TObject);
    procedure mnuQuitAtEndClick(Sender: TObject);
    procedure mnuRecordClick(Sender: TObject);
    procedure mnuTrackSyncClick(Sender: TObject);
    procedure mnuCodecInfoClick(Sender: TObject);
    procedure mnuMessagesClick(Sender: TObject);
    procedure mnuCustomizeInterfaceClick(Sender: TObject);
    procedure mnuProgramGuideClick(Sender: TObject);
    procedure mnuPluginsClick(Sender: TObject);
    procedure mnuThemesClick(Sender: TObject);
    procedure mnuAdvancedControlsClick(Sender: TObject);
    procedure mnuStatusBarClick(Sender: TObject);
    procedure mnuAddInterfaceClick(Sender: TObject);
    procedure mnuVLSubClick(Sender: TObject);
    procedure mnuDockedPlaylistClick(Sender: TObject);
    procedure mnuExitClick(Sender: TObject);

    procedure mnuPlayPauseClick(Sender: TObject);
    procedure mnuStopClick(Sender: TObject);
    procedure mnuPreviousClick(Sender: TObject);
    procedure mnuNextClick(Sender: TObject);
    procedure mnuJumpFwdClick(Sender: TObject);
    procedure mnuJumpBackClick(Sender: TObject);
    procedure mnuJumpTimeClick(Sender: TObject);
    procedure mnuABRepeatClick(Sender: TObject);
    procedure mnuNextFrameClick(Sender: TObject);
    procedure mnuPrevFrameClick(Sender: TObject);
    procedure mnuSpeedItemClick(Sender: TObject);

    procedure mnuAudioClick(Sender: TObject);
    procedure mnuAudioChannelClick(Sender: TObject);
    procedure mnuSubtitleClick(Sender: TObject);
    procedure mnuAddSecondarySubClick(Sender: TObject);
    procedure mnuPlaybackClick(Sender: TObject);
    procedure mnuVolUpClick(Sender: TObject);
    procedure mnuVolDownClick(Sender: TObject);
    procedure mnuMuteClick(Sender: TObject);
    procedure mnuAudioDelayPlusClick(Sender: TObject);
    procedure mnuAudioDelayMinusClick(Sender: TObject);

    procedure mnuFullscreenClick(Sender: TObject);
    procedure mnuAlwaysOnTopClick(Sender: TObject);
    procedure RestoreAlwaysOnTop;
    procedure ShowComponentDownload(Percent: Integer);
    procedure mnuAspectItemClick(Sender: TObject);
    procedure mnuCropClick(Sender: TObject);
    procedure mnuDeinterlaceClick(Sender: TObject);
    procedure mnuSnapshotClick(Sender: TObject);
    procedure mnuCleanSnapshotClick(Sender: TObject);
    procedure mnuThumbnailSheetClick(Sender: TObject);
    procedure mnuSkipOpeningClick(Sender: TObject);
    procedure mnuSkipEndingClick(Sender: TObject);
    procedure OpenScreenCapture;
    procedure GenerateAnimatedGif;
    procedure RecordAudioStream;
    procedure mnuScreenCaptureClick(Sender: TObject);
    procedure mnuAudioRecordClick(Sender: TObject);
    procedure mnuAnimatedGifClick(Sender: TObject);
    procedure mnuRecordVideoMP4Click(Sender: TObject);
    procedure SaveOnlineVideoClick(Sender: TObject);
    procedure StartOnlineVideoSave(const URL, Agent, Destination: string);
    procedure OnlineVideoSaveClose(Sender: TObject; var Action: TCloseAction);
    procedure mnuWebRemoteClick(Sender: TObject);
    procedure ToggleVoiceClarifier;
    procedure ToggleNightMode;
    procedure ToggleHeadphoneSurround;
    procedure ToggleKaraokeMode;
    procedure ToggleAudioPassthrough;
    procedure ApplyVideoProfile(AProfile: Integer);
    procedure CycleVideoProfile;
    procedure ApplyBufferPreset(APreset: Integer);
    procedure CycleBufferPreset;
    procedure ApplyLayoutPreset(APreset: Integer);
    procedure ToggleShader(AShader: TShaderFilter);
    procedure ResetAllShaders;
    procedure mnuProfileItemClick(Sender: TObject);
    procedure mnuShaderItemClick(Sender: TObject);
    procedure mnuResetShadersClick(Sender: TObject);
    procedure mnuVoiceClarifierClick(Sender: TObject);
    procedure mnuNightModeClick(Sender: TObject);
    procedure mnuHeadphoneSurroundClick(Sender: TObject);
    procedure mnuKaraokeModeClick(Sender: TObject);
    procedure mnuAudioPassthroughClick(Sender: TObject);
    procedure mnuPanScanItemClick(Sender: TObject);
    procedure mnuWindowSizeItemClick(Sender: TObject);
    procedure mnuBorderlessClick(Sender: TObject);
    procedure mnuStatsHUDClick(Sender: TObject);
    procedure mnuBossKeyClick(Sender: TObject);
    procedure mnuAfterPlaybackItemClick(Sender: TObject);
    procedure OnChapterItemClick(Sender: TObject);
    procedure OnAudioDeviceSelect(Sender: TObject);

    procedure mnuAddSubClick(Sender: TObject);
    procedure mnuSubDelayPlusClick(Sender: TObject);
    procedure mnuSubDelayMinusClick(Sender: TObject);
    procedure mnuDownloadOnlineSubClick(Sender: TObject);
    procedure mnuTranslateSubClick(Sender: TObject);

    procedure mnuMediaInfoClick(Sender: TObject);
    procedure mnuEffectsClick(Sender: TObject);
    procedure mnuViewPlaylistClick(Sender: TObject);
    procedure mnuMinimalClick(Sender: TObject);
    procedure mnuAboutClick(Sender: TObject);
    procedure mnuHotkeysClick(Sender: TObject);
    procedure mnuLoad3DLUTClick(Sender: TObject);
    procedure mnuGPUShaderItemClick(Sender: TObject);
    procedure mnuGPULoadHLSLClick(Sender: TObject);
    procedure mnuGPUDisableClick(Sender: TObject);
    procedure mnu3DModeItemClick(Sender: TObject);
    procedure mnuSleepTimerItemClick(Sender: TObject);
    procedure mnuCycleAudioDeviceClick(Sender: TObject);
    procedure mnuSubSizePlusClick(Sender: TObject);
    procedure mnuSubSizeMinusClick(Sender: TObject);
    procedure mnuSubMoveUpClick(Sender: TObject);
    procedure mnuSubMoveDownClick(Sender: TObject);
    procedure mnuScalingItemClick(Sender: TObject);
    procedure mnuRendererClick(Sender: TObject);
    procedure OnRendererSelect(Sender: TObject);
    procedure OnScanRenderersClick(Sender: TObject);
    procedure UpdateRendererMenu(AMenu: TMenuItem);
    procedure StopAudioRecording;
    procedure ReleaseRenderers;
    procedure LoadCustomHotkeys;
    procedure PlayNextItem;
    function TryHandleCustomHotkey(Key: Word; Shift: TShiftState): Boolean;

    procedure pnlVideoDblClick(Sender: TObject);
    procedure pnlVideoClick(Sender: TObject);
    procedure pnlVideoMouseDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure pnlVideoMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure pnlVideoMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure FormMouseWheel(Sender: TObject; Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint; var Handled: Boolean);

    procedure tbProgressChange(Sender: TObject);
    procedure tbVolumeChange(Sender: TObject);

    procedure cboAspectChange(Sender: TObject);
    procedure cboSpeedChange(Sender: TObject);

    procedure lstPlaylistDblClick(Sender: TObject);
    procedure btnAddMediaClick(Sender: TObject);
    procedure btnRemoveMediaClick(Sender: TObject);
    procedure RemovePlaylistIndex(Idx: Integer);
    procedure DropOtherOnlineEntries(const Keep: TStrings);
    procedure SendPendingSeek;
    function SeekLanded(CurTime: Int64): Boolean;
    procedure MovePlaylistItem(Idx, Delta: Integer);
    procedure lstPlaylistMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure lstPlaylistKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure PlaylistMenuClick(Sender: TObject);
    procedure btnClearPlaylistClick(Sender: TObject);
    procedure btnLoopModeClick(Sender: TObject);
    procedure btnShuffleClick(Sender: TObject);

    procedure tmrUpdateTimer(Sender: TObject);
    procedure tmrOSDTimer(Sender: TObject);
    procedure PopupMenuVideoPopup(Sender: TObject);
    procedure UpdatePictureFrame;
    procedure DecoratePlaylist(Sender: TObject; Canvas: TCanvas);
    procedure lstPlaylistDrawItem(Control: TWinControl; Index: Integer; Rect: TRect; State: TOwnerDrawState);

  private
    FVlcInstance: Plibvlc_instance_t;
    FEngineOptionsKey: string;
    FMediaPlayer: Plibvlc_media_player_t;
    FCurrentMedia: Plibvlc_media_t;
    FMediaExportJob: IMediaExportJob;
    FExportDeferredNotice:Boolean;
    FIPTVInitTask, FIPTVStateTask: IIPTVCancelToken;
    FIPTVAfterInit: TProc;
    FIPTVStateReady, FIPTVStateWriteWarning, FIPTVTrackSavePending: Boolean;
    FIPTVTrackAudio, FIPTVTrackSubtitle: Integer;
    FIPTVSubtitlesDisabled: Boolean;
    FIPTVCachedRemaining: Int64;
    FSeekSerial: Cardinal;
    FCurrentFile: string;
    FPrimarySubtitlePath, FSecondarySubtitlePath: string;
    FPrimarySubOffset, FSecondarySubOffset: Int64;
    FGeneratedSubtitles: TStringList;
    FLoadingCombinedSubtitles: Boolean;
    FPlaylistPaths: TStringList;
    FPlatformCacheFiles: TStringList;
    FPlatformRequest: Cardinal;
    FPlaybackSession: TPlaybackSession;
    FPremiumAlive: TFunc<Boolean>;
    FPremiumClose: TProc;
    FPlatformMedia, FPreparedPlatformMedia: TPlatformResolvedMedia;
    FPreparedPlatformValid, FPlatformRenewing, FPlatformRenewUsed: Boolean;
    FPlatformLastMS: Int64; // last played position of the online video (renewal resume)
    FAudioDevices: IAudioDeviceMonitor;
    FAudioRoute: TAudioRouteState;
    FAudioRouteAt: UInt64;
    FActiveAudioProfile: TAudioDeviceProfile;
    FAudioGlobalSettings: TPlayerSettings;
    FAudioProfileActive, FAudioGlobalReady, FAudioPCMOverride: Boolean;
    FSeriesSkip: TSeriesSkipRule;
    FSeriesSkipKey: string;
    FAutomaticSegmentTask, FAutomaticSegmentLoad: IIPTVCancelToken;
    FPCMContinuity: IPCMContinuity;
    FPCMDeferredOpen, FClosureDeferredAction: TProc;
    FTimeShiftDeferredOpen:TProc;
    FTimeShiftDeferredRequest:Cardinal;
    FClosureDeferredRequest: Cardinal;
    FClosureDeferredAt: UInt64;
    FPCMSource, FPCMLastSource: string;
    FPCMQueuedIndex: Integer;
    FPCMTransitions: Cardinal;
    FPCMStateAt: UInt64;
    FSystemMedia: ISystemMediaControls;
    FSystemMediaAt: UInt64;
    FDecoderProbeTask: IIPTVCancelToken;
    FDecoderProbe: IDecoderCapabilityProbe;
    FReverseFrameJob: IReverseFrameJob;
    FReverseFrameRequest: Cardinal;
    FDecodedFrameUS: Int64;
    FDecodedFrameImage: TImage;
    FDecodedFramePanel: TPanel;
    FDecodedFrameHiddenVideo: TArray<HWND>;
    FIsolatedPlayer: TFrmIsolatedPlayer;
    FPlaybackRuntimeTask: IIPTVCancelToken;
    FPlaybackRuntimePending, FPlaybackStartupReady, FInitialPlaybackScheduled: Boolean;
    FPlaybackRuntimeGeneration: Cardinal;
    FPlaybackDeferredOpen: TProc;
    FClosureRuntimeTask: IIPTVCancelToken;
    FClosureRuntimeBusy: Boolean;
    FClosureRuntimeGeneration: Cardinal;
    FClosureDownload: IPlatformDownloadJob;
    FClosureDownloadLastStatus: string;
    FClosureDownloadLastTick: UInt64;
    FAudioRouteNotice, FAudioNativeEndpoints: Boolean;
    FAudioLastDefault: string;
    FAudioProfileDelay: Int64;
    FAudioProfilePending, FAudioDelayPending: Boolean;
    FPerformance: TPlaybackPerformanceState;
    FPerformanceSource: string;
    FPerformanceAt, FOptionalSuspendUntil: UInt64;
    // Frozen-picture watchdog: audio/time keep running while no new video
    // picture is displayed (seen on long network VOD after a stream glitch).
    FStallDisplayed: Int64; FStallMediaMS: Int64; FStallSeconds: Integer;
    FStallArmed: Boolean; FStallFixedAt: UInt64;
    FSeekWarmSource: string; FSeekWarmAt: UInt64;
    FPlatformPolicy: TPlatformPlaybackPolicy;
    FPlatformOverride: TPlatformPolicyOverride;
    FPlatformRecoveryBudget: TPlatformRecoveryBudget;
    FPlatformPlaylistURL: string;
    FPlatformPlaylistNext: Integer;
    FPlatformRestoreMS: Int64;
    FPlatformRestoreURL: string;
    FPlatformRestorePause: Boolean;
    FPremiumStateAt, FPremiumRemoteAt: UInt64;
    FLocalPlaybackKey: string;
    FDeferredPause, FCloseAfterPremiumJobs: Boolean;
    FLocalLibraryTask, FLocalScanTask, FLocalLookupTask, FLocalNextTask, FSubtitleMergeTask, FLutLoadTask: IIPTVCancelToken;
    FLocalBrowseGeneration: Cardinal;
    FLibraryWatch: ILibraryWatchService;
    FWatchRestoreTask, FNetworkDiscoveryTask: IIPTVCancelToken;
    FWatchPending: TStringList;
    FWatchGeneration, FLocalScanGeneration: Cardinal;
    FWatchPollAt: UInt64;
    FLocalScanBusy: Boolean;
    FWatchLastStatus: string;
    FLocalNextPending: Boolean;
    FLocalNextGeneration: Cardinal;
    FEffectsSDRConfirmed: Boolean;
    FDecoderFallback: TDecoderFallbackState;
    FDecoderOverride: string;
    FDecoderRetryOpening: Boolean;

    FNativeVideoGeometry: Boolean;
    FOnlineVideoURL, FOnlineVideoAgent, FOnlineVideoTitle: string;
    FOnlineVideoSaveProgress: TVideoSaveProgress;
    FCloseAfterOnlineSave: Boolean;
    FComponentNotice: Boolean;
    FPlaylistOptions: TObjectDictionary<string, TStringList>;
    FIPTVResumeKey, FStalkerResumeKey, FActiveIPTVPolicyKey: string;
    FIPTVResumeKeys: TDictionary<string, string>;
    FIPTVPlaybackURLs: TDictionary<string,string>;
    FIPTVPlaybackOptions: TDictionary<string,TArray<string>>;
    FIPTVPolicyCheckAt: UInt64;
    FIPTVRecovery: TPlaybackRecovery;
    FIPTVFailover: TIPTVFailoverSession;
    FIPTVTrackedEntry: TLibraryEntry;
    FIPTVTrackedPolicyKey, FIPTVExpectedAutoItem: string;
    FIPTVTrackingDispatch, FIPTVFailoverStopping, FIPTVFailoverPending: Boolean;
    FIPTVFailoverTask: IIPTVCancelToken;
    FIPTVFailoverSerial: Cardinal;
    FIPTVConnection: IIPTVConnectionLease;
    FTimeShiftSession, FTimeShiftDraining: IIPTVTimeShiftSession;
    FTimeShiftPlayback: ITimeShiftPlayback;
    FTimeShiftWaiting, FTimeShiftExpired: Boolean;
    FMultiviewWindow: TFrmIPTVMultiview;
    FAudioIPTVConnection,FVideoIPTVConnection:IIPTVConnectionLease;
    FIPTVRecoveryActive: Boolean;
    FIPTVRecoverySampleAt: UInt64;
    FIPTVLastDiagnostic: string;
    FIPTVUserProfile: string;
    FIPTVRecordingJobs:IIPTVRecordingJobs;
    FIPTVRecorder:TIPTVRecordingRuntime;
    FIPTVRecordingResolve:IIPTVCancelToken;
    FRecordingSeriesTask:IIPTVCancelToken;
    FRecordingSeriesAt:UInt64;
    FRecordingSeriesCursor:Integer;
    FRecordingSeriesPending:Boolean;
    FRecordingPulseID,FRecordingPulsePortal,FRecordingPulseMAC:string;
    FRecordingPulseCurrent:TFunc<Boolean>;
    FRecordingPulseClose:TProc;
    FIPTVTracksApplied,FIPTVNextPending:Boolean;
    FIPTVNextLookupGeneration:Integer;
    FIPTVAutoplayPortalPending:Boolean;
    FIPTVFiniteMedia: TDictionary<string,Boolean>;
    FActiveIPTVPolicy: TIPTVPolicyReference;
    FIPTVPolicyRefs: TDictionary<string,TIPTVPolicyReference>;
    FStalkerSources: TDictionary<string, TStalkerPlaylistSource>;
    FStalkerRequest: IPlaylistRequest;
    FStalkerTimer: TTimer;
    FStalkerLinkStartedAt: UInt64;
    FStalkerPlaylistKey: string;
    FStalkerRequestGeneration: Cardinal;
    FStalkerRetryUsed, FStalkerOtherAgent, FStalkerPreviewStart: Boolean;
    FStalkerPlaybackGeneration: Cardinal;
    FStalkerPulseCurrent:TFunc<Boolean>;
    FStalkerPulseClose:TProc;
    FCurrentPlaylistIndex: Integer;
    FLiveEntry: string;
    FUpdatingTrackBar: Boolean;
    FIsFullscreen: Boolean;
    FTrayIcon: TTrayIcon;
    FTrayMenu: TPopupMenu;
    FFloatingTitleVisible: Boolean;
    FFloatingHover: TTimer;
    FFloatingOverlay: TFloatingIconLayer;
    FFloatingTimeline: TModernCardPanel;
    FFloatingBar: TPlayerFlyout;
    FFloatingWindowColor: TColor;
    FFloatingSeek: TModernSeekBar;
    FFloatingTime: TLabel;
    FFloatingPlayback, FFloatingWasTopmost, FFloatingMenu, FFloatingDock,
      FFloatingPlaylist: Boolean;
    FFloatingBounds: TRect;
    FFloatingState: TWindowState;
    FFloatingMinWidth, FFloatingMinHeight: Integer;
    FAudioHidMenu: Boolean;
    FAudioStage: TAudioStage;
    FAudioScreen: Integer;
    FDockStyle: TDockStyle;
    FDockSample: TDockParts;
    FDockSampling: Boolean;
    FMenuSettle: TTimer;
    FMenuUnder: TModernVectorButton;
    FDockShown: string;
    FCoverFile: string;
    FFloatingMenuItem: TMenuItem;
    FLoopMode: TLoopMode;
    FOldWindowState: TWindowState;
    FOldBounds: TRect;
    FOldPlace: TWindowPlacement;
    FMinimalMode: Boolean;
    FATime: Int64;
    FBTime: Int64;
    FShownOnce: Boolean;
    FUIReady: Boolean;
    FClosing: Boolean;
    FQuitAtEnd: Boolean;
    FPendingResume: Int64;
    FMediaStartMS: Int64; // :start-time of FCurrentMedia
    FInitialSeekMS: Int64;
    FInitialSubtitlePath: string;
    FCmdPlaylistImports: TStringList;
    FLastOpenRequest: UInt64;
    FPendingVolume: Integer;
    FPendingSeek: Int64;
    FSeekHLSRetryUsed: Boolean;
    FSeekHLSLastTime: Int64;
    FSeekRequestedAt, FSeekSentAt, FSeekLastSendAt: UInt64;
    FSeekSentTarget: Int64;
    FSeekDeferred: Boolean;
    FPlaylistMenu: TPopupMenu;
    FPlaybackStarted, FPlaybackFailed: Boolean;
    FOpeningSkipped, FEndingSkipped: Boolean;
    FWasPlaylistVisible: Boolean;
    FWasBottomVisible: Boolean;
    FPlaylistTimer: TTimer;
    FPlaylistTarget: Boolean;
    FPlaylistShift: TShiftMotion;
    FShiftPicture: Vcl.Graphics.TBitmap; // the idle picture in its larger size, for that movement
    FPanScanZoom: Single;
    FPanScanX: Integer;
    FPanScanY: Integer;
    FAfterPlayback: Integer;
    FIsBossHidden: Boolean;
    FIsBorderless: Boolean;
    FPreBossMuted: Boolean;
    FPreBossPlaying: Boolean;
    FPreBossWindowState: TWindowState;
    FMuted: Boolean;
    FVideoDownPt: TPoint;
    FVideoDragging: Boolean;

    // DriverPack-Modern Vector Controls
    modernTitleBar: TModernTitleBar;
    btnTitleMin: TModernVectorButton;
    btnTitleMax: TModernVectorButton;
    btnTitleClose: TModernVectorButton;

    cardBottomDock: TModernCardPanel;
    FDockDragging: Boolean;
    FDockDragStart, FDockWindowStart: TPoint;
    modernSeekBar: TModernSeekBar;
    modernVolumeSlider: TModernVolumeSlider;
    lblTimeDisplay: TPlaybackTimeLabel;
    FTimeLabelW: Integer;
    FStoppedLengthMS: Int64;
    FStoppedFile: string;
    lblVolPctDisplay: TLabel;

    btnPlay: TModernVectorButton;
    FVolumeTouched: Cardinal;
    FPictureSize: TSize; // region now on the picture host; 0 = square
    btnPrev: TModernVectorButton;
    btnNext: TModernVectorButton;
    btnStop: TModernVectorButton;
    btnJumpBack: TModernVectorButton;
    btnJumpFwd: TModernVectorButton;
    btnMute: TModernVectorButton;
    btnSpeed: TModernVectorButton;
    btnEqualizer: TModernVectorButton;
    btnPlaylistToggle: TModernVectorButton;
    btnFullscreen: TModernVectorButton;

    FPreviewWindow, FDockWindow, FSpeedFlyout: TPlayerFlyout;
    FSpeedEvents: TApplicationEvents;
    FSpeedSlider: TPlayerSlider;
    cardSeekPreview: TModernCardPanel;
    imgSeekPreview: TImage;
    lblSeekPreviewTime: TLabel;
    FSeekDecoder: TSeekPreview;
    FSeekHoverActive, FSeekPictureCapable, FSeekPictureOpen, FSeekLocalVideo: Boolean;
    FSeekHoverTarget: Int64;
    FJumpFiles: TArray<string>; FJumpListDue: UInt64;
    FSeekWarmFile: string; FSeekWarmNext, FSeekHoverMoved, FOpenPollUntil, FOpenNoticeAt: UInt64;
    FNoVideoSince: UInt64;
    FSeekRevealDue: UInt64;
    FSeekRevealTimer: TTimer;
    FSeekHoverPoint: TPoint;
    FSeekHoverTicket: UInt64;
    FManualSeekTrack: TSeekPreviewTrack;
    FManualSeekTrackSource: string;
    FLastPlayPauseTick: UInt64;
    // Network VOD resume: a stream paused for long (or dropped by the server)
    // is reopened through its source and continued from the last position.
    FPausedAtTick: UInt64;
    FNetLastPosMS, FNetResumeMS, FNetReopenAtMS: Int64;
    FNetResumeKey: string;
    FResumeAheadKey: string; // the saved position, read while the link is asked for
    FResumeAheadMS: Int64;
    FFilmSavedAt: UInt64;
    FStartShown: Boolean; // the bar stands at the start position until the film speaks
    tmrFullscreenHide: TTimer;
    FFullscreenMouseTimer: TTimer;
    FShowRemainingTime: Boolean;
    FImports: TQueue<IMediaImport>;
    FManualSubtitles: TStringList;
    FSplashBitmap: TGPBitmap;

    // Real Audio Stream Recorder & DLNA/Chromecast Renderer Discovery
    FAudioRecorderPlayer: Plibvlc_media_player_t;
    FAudioRecordPath: string;
    FAudioRecording: Boolean;
    FRendererDiscoverer: Plibvlc_renderer_discoverer_t;
    FRendererAlive: TFunc<Boolean>;
    FRendererClose: TProc;
    FRendererBudget: IRendererEventBudget;
    FRendererIDs: TList<NativeInt>;
    FRendererNextID: NativeInt;
    FRendererAddedAttached, FRendererDeletedAttached: Boolean;
    FRendererItems: TList<Plibvlc_renderer_item_t>;
    FRendererNames: TStringList;
    FActiveRendererIndex: Integer;
    FCustomHotkeys: TDictionary<string, TShortCut>;
    FVideoRecorderPlayer: Plibvlc_media_player_t;
    FVideoRecorderInstance: Plibvlc_instance_t;
    FVideoExportTimer: TTimer;
    FVideoExporting: Boolean;
    FClipExportJob: IPreciseMediaClip;
    FClipExportProgress: Integer;
    FLocalRecordingFile: string;
    FLocalRecordingStart, FLocalRecordingEnd: Int64;
    FVideoRecordPath: string;
    FVideoRecording: Boolean;
    FWebRemote: TWebRemoteServer;
    FGPUShader: TD3D11ShaderRenderer;
    FGPUShaderActive: Boolean;
    FSleepExpireTick: UInt64;
    F3DStereoMode: Integer;

    // Taskbar Thumbnail Toolbar
    FTaskbarMgr: TTaskbarManager;
    FWMTaskbarCreated: UINT;

    // Audio Mode UI Controls
    cardAudioMode: TModernCardPanel;
    cardAlbumArt: TModernCardPanel;
    imgAlbumArt: TImage;
    lblAudioTitle: TLabel;
    lblAudioArtist: TLabel;
    lblAudioAlbum: TLabel;
    pbVisualizer: TPaintBox;
    FIsAudioOnly: Boolean;
    FAudioMeter: TProcessAudioMeter;
    FVisualTimer: TTimer;
    FVisualLevels: array[0..21] of Single;
    FSignalLevel: Single;
    FOldVideoWidth: Integer;
    FOldVideoHeight: Integer;

    // Modern Top Menu Bar Controls
    pnlMenuBar: TPanel;
    btnMenuMedia: TModernVectorButton;
    btnMenuPlayback: TModernVectorButton;
    btnMenuAudio: TModernVectorButton;
    btnMenuVideo: TModernVectorButton;
    btnMenuSubtitle: TModernVectorButton;
    btnMenuTools: TModernVectorButton;
    btnMenuView: TModernVectorButton;
    btnMenuHelp: TModernVectorButton;
    btnMenuIPTV: TModernVectorButton;

    // Modern Playlist Card Controls
    cardPlaylist: TModernCardPanel;
    lblPlaylistHeading: TLabel;
    btnClosePlaylist: TModernVectorButton;
    btnAddMedia: TModernVectorButton;
    btnRemoveMedia: TModernVectorButton;
    btnClearPlaylist: TModernVectorButton;
    btnRepeat: TModernVectorButton;
    btnShuffle: TModernVectorButton;

    FTopPopups: array[0..7] of TPopupMenu;
    FSettings: TPlayerSettings;
    FLastFullscreenMouse: TPoint;
    FHasFullscreenMouse: Boolean;
    FAudioPreferencesApplied: Boolean;
    FVideoPreferencesApplied: Boolean;
    FClickActionTick: UInt64;
    FClickActionApplied: Boolean;
    tmrClickPause: TTimer;
    FOldVideoWndProc: TWndMethod;
    FOldContainerWndProc: TWndMethod;
    FOldPlaylistWndProc: TWndMethod;
    FOldRootWndProc: TWndMethod;
    FSuppressTransientOSD: Boolean;
    FInteractiveSizing: Boolean;
    FResizeHit: Integer;
    FResizeStart: TPoint;
    FResizeBounds: TRect;
    FPreferencesOpenStarted: Int64;
    FPreferencesOpenProbe, FPreferencesWarmTimer: TTimer;
    FPreferencesDirty:Boolean;
    FPlayNextImport: Boolean;
    FPreferencesStamp:string;
    FSeekGestureActive: Boolean;
    FSeekGestureStart: Int64;
    FDragSeekTarget: Int64; // last local target sent while dragging, -1 = none
    FClickWasPlaying, FClickWasFullscreen: Boolean;
    procedure SeekRevealTick(Sender: TObject);
    function PlaylistMediaPath(const Key:string):string;
    function IPTVPolicyAllowed(const Key:string):Boolean;
    function PrepareIPTVPlayback(const PolicyKey,ItemKey:string;NetworkStream:Boolean):Boolean;
    function PollIPTVRecovery(State:libvlc_state_t):Boolean;
    function TryAutomaticIPTVFailover:Boolean;
    procedure BeginStalkerPulse;
    procedure EndStalkerPulse;
    procedure PulseStalkerSession(State:libvlc_state_t);
    function StartIPTVNextEpisode:Boolean;
    procedure RestoreIPTVTrackPreferences;
    procedure EnsureIPTVRecordingJobs;
    procedure PollIPTVRecordingJobs;
    procedure RefreshIPTVSeriesGuide;
    procedure CancelBackgroundRecording(const ID:string);
    procedure BeginRecordingStalkerPulse(const ID,Portal,MAC:string);
    procedure EndRecordingStalkerPulse;
    procedure PulseRecordingStalkerSession;
    procedure RestartCurrentMedia;
    procedure RegisterIPTVPolicy(const Key,Scope,Category:string);
    procedure ProcessMediaImports;
    procedure PlaylistTick(Sender: TObject);
    procedure SetPlaylistVisible(Visible, Animate: Boolean);
    procedure EndPlaylistShift;
    procedure OnClickPauseTimer(Sender: TObject);
    procedure ExecuteVideoDoubleAction(Sender: TObject);
    procedure VisualizerTick(Sender: TObject);
    procedure CopySnapshotToClipboard;

    procedure WMUserVideoRightClick(var Msg: TMessage); message WM_USER_VIDEO_RIGHTCLICK;
    procedure WMUserVideoLeftClick(var Msg: TMessage); message WM_USER_VIDEO_LEFTCLICK;
    procedure WMUserVideoDblClick(var Msg: TMessage); message WM_USER_VIDEO_DBLCLICK;
    procedure WMUserVideoWheel(var Msg: TMessage); message WM_USER_VIDEO_WHEEL;
    procedure WMUserVideoDrag(var Msg: TMessage); message WM_USER + 106;
    procedure WMUserVideoMouseMove(var Msg: TMessage); message WM_USER_VIDEO_MOUSEMOVE;

    procedure OnFullscreenHideTimer(Sender: TObject);
    procedure WatchFullscreenMouse(Sender: TObject);
    procedure TriggerFullscreenControls;
    procedure OnTimeDisplayClick(Sender: TObject);
    procedure UpdatePlaybackTimeDisplay(CurrentTime, Duration: Int64);
    function OnAir(CurrentTime, Duration: Int64): Boolean;
    procedure ShowAirState(State: libvlc_state_t; AtEdge: Boolean = True);
    procedure LoadSplashScreen;
    procedure PaintVideoSplashScreen(DC: HDC; const ClientRect: TRect);
    procedure VideoDropWndProc(var Msg: TMessage);
    procedure ContainerDropWndProc(var Msg: TMessage);
    procedure PlaylistDropWndProc(var Msg: TMessage);
    procedure RootDropWndProc(var Msg: TMessage);

    procedure OnTopMenuItemClick(Sender: TObject);
    procedure OnTopMenuItemMouseEnter(Sender: TObject);
    procedure SwitchTopMenu(Sender: TObject);
    procedure BuildContextMenu;
    procedure InitModernPlayerUI;
    procedure OnLiveTVMenu(Sender: TObject);
    procedure OnLiveTVSource(Sender: TObject);
    procedure RepositionModernControls;
    function StoppedLocalLength: Int64;
    procedure OnModernSeek(Sender: TObject; NewPosition: Single);
    procedure OnSeekBarHover(Sender: TObject; Pos: Single; ScreenPt: TPoint);
    procedure OnSeekBarLeave(Sender: TObject);
    procedure OnModernVolumeChange(Sender: TObject; NewVolume: Integer);
    procedure OnModernPlayClick(Sender: TObject);
    procedure mnuOpenVltSkinClick(Sender: TObject);
    procedure OnModernMuteClick(Sender: TObject);
    procedure OnModernSpeedClick(Sender: TObject);
    procedure SelectDockSpeed(Sender: TObject);
    procedure CommitDockSpeed(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure SpeedFlyoutMessage(var Msg: TMsg; var Handled: Boolean);
    procedure ApplyPlaybackRate(Rate: Single);
    function HideToTrayOnClose: Boolean;
    procedure RestoreFromTray(Sender: TObject);
    procedure TrayMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure UpdateFloatingControls(Sender: TObject);
    procedure ApplySeekPreviewTheme;
    procedure CloseFloatingPlayback(Sender: TObject);
    procedure ToggleFloatingPlayback(Sender: TObject);
    procedure OpenCommandPalette;
    procedure OpenCommandPaletteClick(Sender: TObject);
    procedure OnModernPlaylistToggle(Sender: TObject);
    procedure OnModernRepeatClick(Sender: TObject);
    procedure OnTitleMinClick(Sender: TObject);
    procedure OnTitleMaxClick(Sender: TObject);
    procedure OnTitleCloseClick(Sender: TObject);
    procedure AdjustVolume(Delta: Integer);

    procedure WMNCCalcSize(var Msg: TWMNCCalcSize); message WM_NCCALCSIZE;
    procedure WMNCHitTest(var Msg: TWMNCHitTest); message WM_NCHITTEST;
    procedure OnDockMouseDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure OnDockMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure OnDockMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure FormResize(Sender: TObject);
    procedure PlayerActivated(Sender: TObject);
    procedure WMDropFiles(var Msg: TWMDropFiles); message WM_DROPFILES;
    procedure UpdateAudioTracksMenu(AMenu: TMenuItem);
    procedure UpdateAudioDevicesMenu(AMenu: TMenuItem);
    procedure UpdateSubtitleTracksMenu(AMenu: TMenuItem);
    procedure UpdateChaptersMenu;
    procedure UpdateTitlesMenu;
    procedure OnTitleItemClick(Sender: TObject);
    procedure InitEQPresetsMenu;
    procedure OnEQPresetItemClick(Sender: TObject);
    procedure UpdatePanScan;
    procedure ToggleBossKey;
    procedure OnAudioTrackSelect(Sender: TObject);
    procedure ApplyAudioTrackChoice(TrackID:Integer;const Caption:string);
    procedure ApplyAudioChannelChoice(Channel:Integer;const Caption:string);
    procedure OnSubtitleTrackSelect(Sender: TObject);
    procedure OnThemeSelect(Sender: TObject);
    procedure PopulateThemesMenu(AMenu: TMenuItem);
    procedure ApplyAspectRatio(const ARatio: string);
    procedure PlayMediaAtIndex(AIndex: Integer; AOptions: TStrings = nil; const ResumeKey: string = ''; StalkerPreviewStart: Boolean = False);
    procedure PollStalkerPlayback(Sender: TObject);
    function RetryStalkerPlayback: Boolean;
    function CurrentNetworkVOD: Boolean;
    function ReopenNetworkAt(PositionMS: Int64): Boolean;
    procedure RunWithIPTV(const Action: TProc);
    procedure LoadIPTVPlaybackState;
    procedure ReadResumeAhead(const ItemKey: string);
    procedure KeepNetworkPosition;
    procedure SavePlaybackPosition;
    procedure SaveFilmPosition;
    function FormatTime(AMilliseconds: Int64): string;
    procedure AddRecentMedia(const APath: string);
    procedure UpdateRecentMediaMenu;
    procedure OnRecentMediaItemClick(Sender: TObject);
    procedure OnClearRecentMediaClick(Sender: TObject);
    procedure AdjustSpeed(Delta: Single);
    procedure SetABPointA;
    procedure SetABPointB;
    procedure ClearABLoop;

    procedure InitAudioModeUI;
    procedure SwitchToAudioMode(const AFilePath: string);
    procedure LayoutAudioCard;
    procedure ApplyAudioChrome;
    procedure UpdateAudioStage;
    procedure InstallDockThemes;
    function DockButtons: TArray<TModernVectorButton>;
    procedure DockLookMenuClick(Sender: TObject);
    procedure CustomizeDockClick(Sender: TObject);
    procedure CheckDockLookMenu;
    function PictureOnScreen(const Area: TRect): TRect;
    procedure SwitchFullscreen;
    procedure FeatureAccentClick(Sender: TObject);
    procedure ApplyDockStyle;
    procedure DockLiveChanged(Sender: TObject);
    procedure DockProgressMoved(Sender: TObject);
    function DockTitle: string;
    procedure DockFillSeek(X: Integer);
    procedure DockFillHover(X: Integer);
    procedure OnDockMouseLeave(Sender: TObject);
    function SavedLocalPosition(const Path: string): Int64;
    procedure SetMediaStartTime(PositionMS: Int64);
    function ResumeStartPosition(const Path: string; PositionMS: Int64): Int64;
    procedure LayoutDockTheme(DockW: Integer);
    procedure LayoutDockClassic(DockW: Integer);
    procedure SwapDockSample;
    procedure DecorateDockSample(Sender: TObject; Canvas: TCanvas);
    procedure DecorateDock(Sender: TObject; Canvas: TCanvas);
    procedure FeatureDockStyleClick(Sender: TObject);
    procedure FeatureAudioScreenClick(Sender: TObject);
    procedure SwitchToVideoMode;
    procedure RenderVectorMusicArt;
    procedure RoundAlbumArt(Src: TGraphic);
    procedure OnVisualizerPaint(Sender: TObject);
    procedure WMCommand(var Msg: TWMCommand); message WM_COMMAND;
    procedure WMCopyData(var Msg: TWMCopyData); message WM_COPYDATA;

  protected
    procedure CreateParams(var Params: TCreateParams); override;
    procedure CreateWnd; override;
    procedure WndProc(var Message: TMessage); override;

  public
    property Settings: TPlayerSettings read FSettings;
    procedure NextChapter;
    procedure PreviousChapter;
    procedure EnsureVideoAdjustEnabled;
    procedure CycleAudioTrack;
    procedure CycleAudioChannel;
    procedure CycleSubtitleTrack;
    procedure CycleAspectRatio;
    procedure CycleVideoRotation;
    procedure ToggleVideoFlipHorizontal;
    procedure ToggleDeinterlace;
    procedure ToggleSkipOpening;
    procedure ToggleSkipEnding;
    procedure GenerateThumbnailSheet;
    procedure TakeCleanSnapshot;
    procedure DownloadSubtitlesOnline;
    procedure TranslateCurrentSubtitle;
    procedure SavePlaybackResume;
    procedure ScanForRenderers;
    procedure Load3DLUTFile(const ALutPath: string);
    procedure SetScalingAlgorithm(AMode: Integer);
    procedure ShowHotkeysReference;
    procedure RecordVideoStream;
    function StartPreciseClip(const Source, Destination: string; ClipStart, ClipEnd: Int64): Boolean;
    procedure VideoExportTick(Sender: TObject);
    procedure StopVideoRecording;
    procedure ToggleWebRemoteServer(APort: Word = 8080);
    property WebRemote: TWebRemoteServer read FWebRemote;
    procedure FeatureDiscordClick(Sender: TObject);
    function DiscordWanted: Boolean;
    function EnsureGPUShaderPipeline: Boolean;
    procedure DisableGPUShaderPipeline(ForceResume: Boolean = False);
    procedure ToggleGPUShader(AFlag: TGPUShaderFlag);
    procedure LoadCustomHLSLShader(const APath: string);
    property GPUShader: TD3D11ShaderRenderer read FGPUShader;
    procedure Set3DStereoMode(AMode: Integer);
    procedure SetSleepTimerMinutes(AMinutes: Integer);
    procedure CycleAudioOutputDevice;
    procedure AdjustSubtitleSize(Delta: Integer);
    procedure AdjustSubtitleMargin(Delta: Integer);
    property SleepExpireTick: UInt64 read FSleepExpireTick;
    property Stereo3DMode: Integer read F3DStereoMode;
    procedure CycleCropGeometry;
    procedure UpdateStatsHUD;
    procedure PlayNextFileInFolder;
    procedure PlayPrevFileInFolder;
    procedure ReopenLastClosedFile;
    procedure DefaultHandler(var Message); override;
    procedure WMWindowPosChanging(var Msg:TWMWindowPosChanging); message WM_WINDOWPOSCHANGING;
    procedure WMSystemCommand(var Msg: TWMSysCommand); message WM_SYSCOMMAND;
    procedure ApplyResizeLayout;
    procedure CMShowingChanged(var Msg: TMessage); message CM_SHOWINGCHANGED;
    procedure WMGetMinMaxInfo(var Msg:TWMGetMinMaxInfo); message WM_GETMINMAXINFO;
    procedure MeasurePreferencesOpen(Sender: TObject);
    procedure WarmPreferences(Sender:TObject);
    procedure ShowIPTVWindow;
    procedure PickMultiviewChannel(Sender: TObject);
    procedure OnIPTVLibraryTools(Sender: TObject);
    procedure OnIPTVLibraryToolAction(Sender: TObject);
    function EnforceIPTVPolicy: Boolean;
    procedure ShowOSD(const AText: string);
    function SeekPreviewStatus:string;
    function CurrentSeekPreviewIdentity: string;
    function BuildSeekPreviewRequest(TargetMS, DurationMS: Int64): TSeekPreviewRequest;
    procedure ArrangeSeekPreview;
    procedure SeekPreviewChanged(Sender: TObject);
    procedure ConfigureSeekPreview;
    procedure QueueMediaFiles(const Sources: TStrings);
    procedure InitializePremiumCore;
    procedure ClosePremiumCore;
    procedure PremiumCommandClick(Sender: TObject);
    procedure ConfigurePremiumQuality;
    function TryLighterPlatformPlayback: Boolean;
    procedure ApplySafeSessionPreferences;
    procedure InitializeAudioRouting;
    function AudioDeviceChoices: TArray<TAudioDeviceInfo>;
    procedure SelectAudioDevice(const DeviceID, Caption: string);
    procedure PollAudioRouting(State: libvlc_state_t);
    procedure SaveCurrentAudioProfile;
    procedure PollPlaybackPerformance(State: libvlc_state_t);
    procedure CheckVideoStall(const Sample: TPlaybackPerformanceSample; Tick: UInt64);
    procedure ConfigureNativeHDR;
    procedure ConfigureSeriesSkip;
    procedure AnalyzeEpisodeMarkers;
    procedure LoadAutomaticEpisodeMarkers(const Path:string;Request:Cardinal);
    procedure WMAppCommand(var Msg:TMessage); message WM_APPCOMMAND;
    procedure RestoreRecoverySession;
    procedure ShowStorageMode;
    procedure SelectPlatformFormat;
    procedure BrowsePlatformPlaylist(NextPage: Boolean; const GivenURL: string = '');
    procedure SelectPlatformChapter;
    procedure SelectPlatformCaption;
    procedure PlayResolvedPlatform(const Media: TPlatformResolvedMedia);
    procedure PrefetchNextPlatformItem;
    procedure SaveFloatingBounds;
    function LoadFloatingBounds(out R: TRect): Boolean;
    function TryRenewPlatform: Boolean;
    procedure PremiumPlaybackTick(State: libvlc_state_t);
    procedure SavePremiumPlaybackState;
    function CurrentPlatformPolicy(const SourceURL: string = ''): TPlatformPlaybackPolicy;
    function CurrentVideoInfo: TVideoPlaybackInfo;
    function PermitVideoEffects: Boolean;
    function TryDecoderFallback: Boolean;
    procedure BrowseLocalLibrary(Filter: TLocalLibraryFilter = lfAll;
      const Query: string = ''; Offset: Integer = 0);
    procedure ScanLocalLibrary;
    procedure IndexLocalFolder(const Folder:string;Quiet:Boolean=False);
    procedure InitializeClosurePlayback;
    procedure CloseClosurePlayback;
    function DeferUntilPCMStops(const Action:TProc):Boolean;
    function LeavePCMForAction(const Action:TProc):Boolean;
    procedure ResumeOrdinaryFromPCM(PositionMS:Int64;Paused:Boolean);
    procedure ConfigurePCMContinuity;
    function NextPCMPlaylistIndex:Integer;
    procedure SavePCMPlaybackState;
    function PollPCMContinuity:Boolean;
    procedure ClearDecodedFrame(SeekNative:Boolean);
    procedure StepDecodedFrame(Forward:Boolean);
    procedure ProbeCurrentDecoder;
    procedure PollClosurePlayback;
    procedure PollSystemMediaControls;
    procedure ShowSystemMediaStatus;
    procedure OpenIsolatedPlayback;
    procedure BeginPlaybackRuntimeInitialization;
    procedure PreparePlaybackEngine;
    procedure QueueInitialPlayback;
    procedure InitClosureOnline;
    procedure CloseClosureOnline;
    procedure PollClosureOnline;
    procedure SaveCurrentPlatformCopy;
    procedure CancelPlatformCopy;
    procedure ManageOptionalRuntimes;
    procedure ImportOptionalRuntime(Kind:Integer);
    procedure SelectOptionalRuntime(Kind:Integer);
    procedure QueueOptionalRuntimeAction(Kind,Action:Integer;const Folder,Hash,Slot:string);
    procedure InitializeClosureCore;
    procedure CloseClosureCore;
    procedure PollClosureCore;
    procedure RestoreLibraryMonitoring;
    procedure ConfigureLibraryMonitoring;
    procedure ShowIPTVDVRService;
    procedure DiscoverNetworkLibrary;
    procedure RefreshLocalLibrary;
    procedure IndexNetworkFolder;
    procedure ManageSmartPlaylists;
    procedure EditSmartPlaylist(const Existing:TLocalSmartRule);
    procedure BrowseSmartPlaylist(const Rule:TLocalSmartRule;Offset:Integer=0);
    procedure LookupCurrentMedia;
    procedure ConfigureMediaServices;
    procedure ToggleLocalFavorite;
    procedure ChooseMatchingAudio;
    function QueueLocalNextEpisode: Boolean;
    procedure CreateLighterCopy;
    procedure ConfigureDualSubtitleOffsets;
    procedure ShowPremiumDiagnostics;
    procedure UpdatePremiumRemote;
    procedure ShowRemotePairing;
    procedure StartLocalTimeShift(ForceHLS:Boolean=False);
    procedure SeekLocalTimeShift(DelayMS:Int64;Relative:Boolean);
    procedure StopLocalTimeShift;
    function PollLocalTimeShift:Boolean;
    procedure ShowLocalTimeShiftStatus;
    function TimeShiftDelayMS:Int64;
    function PrepareIPTVArchiveProbe(const Scope,Category:string):IIPTVConnectionLease;
    procedure OpenIPTVMultiview(Index:Integer;const Scope,ItemKey,Category,URL,Title,Portal,MAC:string;
      const Options:TArray<string>);
    procedure ReloadPlayerPreferences;
    // The look of the control bar: LoadDockLook takes back what is saved.
    procedure LoadDockLook;
    procedure SetDockLook(Style: TDockStyle; const Look: TDockLook; Save: Boolean);
    // A second bar for the settings window, arranged by the code of the real one.
    procedure CreateDockSample(Parent: TWinControl);
    procedure LayoutDockSample(const Area: TRect);
    property DockStyle: TDockStyle read FDockStyle;
    procedure ApplyAudioEffects;
    function EnsurePlaybackEngine: Boolean;
    procedure JumpSeconds(Seconds: Integer);
    function LoadSubtitleFile(const Path: string): Boolean;
    function LoadAudioFile(const Path: string): Boolean;
    function LoadSecondarySubtitleFile(const Path: string): Boolean;
    procedure SeekTo(TimeMs: Int64);
    procedure OpenChosenFile(const Path: string; Options: TStrings);
    procedure PlayFile(const AFilePath: string; AOptions: TStrings = nil;
      const SourceURL: string = ''; NativeGeometry: Boolean = False;
      const MediaName: string = ''; const IPTVResumeKey: string = '';
      const IPTVPolicyKey: string = '');
    // The channel now playing was chosen in the library: Next and Previous go
    // through its list there.
    procedure NoteLiveChannel;
    function OnLiveChannel: Boolean;
    procedure TrackIndexedIPTVPlayback(const Entry:TLibraryEntry);
    procedure WatchPlaylistStream(const URL, MediaName: string; Options: TStrings; const ResumeKey: string = ''; const PolicyScope: string = ''; const PolicyCategory: string = ''; FiniteMedia: Boolean = False);
    procedure WatchStalkerChannel(const Portal, MAC, Command, MediaName: string; const ResumeKey: string = ''; PreviewStart: Boolean = False; const PolicyScope: string = ''; const PolicyCategory: string = '');
    procedure WatchStalkerSeason(const Portal, MAC, Command, Title, SeasonKey: string;
      const Episodes: TArray<string>; Selected: Integer; const PolicyScope: string = ''; const PolicyCategory: string = '');
    function IPTVRemainingTime(const ResumeKey: string): Int64;
    procedure ShowIPTVPlaybackDiagnostics;
    procedure AddIPTVBookmark;
    procedure ShowIPTVBookmarks;
    procedure SaveIPTVTrackPreferences;
    procedure AddIPTVRecording(const Plan:TRecordingPlan);
    procedure ConfigureIPTVRecording(const Plan:TRecordingPlan;const Entry:TLibraryEntry;
      const ChannelID,ProgrammeTitle:string;const Programmes:TArray<TProgramme>);
    procedure ShowEPGRecordingRules;
    procedure ShowIPTVRecordingJobs;
    procedure ShowRecurringRecordingRules;
    procedure ApplyInterfaceCustomization;
    procedure ResetInterfaceDefaults;
    function GetMenuBarVisible: Boolean;
    procedure SetMenuBarVisible(const Value: Boolean);
    function GetTitleBarVisible: Boolean;
    procedure SetTitleBarVisible(const Value: Boolean);
    procedure SetIsBorderless(const Value: Boolean);
    property IsBorderless: Boolean read FIsBorderless write SetIsBorderless;
    property MenuBarVisible: Boolean read GetMenuBarVisible write SetMenuBarVisible;
    property TitleBarVisible: Boolean read GetTitleBarVisible write SetTitleBarVisible;
    procedure ShowUpdatePreferences;
    procedure ShowPreferences(CheckUpdates: Boolean; ControlBar: Boolean = False);
    function PlaybackPositionMS:Int64;
    function PlaybackDurationMS:Int64;
  private
    // Feature pack (FeaturePackActions.inc)
    FAfterPlaybackMenu, FBurstMenu, FMouseButtonsMenu, FGlobalKeysItem, FGamepadItem, FCancelScheduleItem: TMenuItem;
    FScheduledAction: Integer;
    FScheduledAt: TDateTime;
    FShutdownPending: Boolean;
    FBurstSeconds: Integer;
    FBurstNextTick: UInt64;
    FMarkerFile: string;
    FGlobalKeysWanted: Boolean;
    FGlobalKeysHandle: HWND;
    FMouseButtonMode: Integer;
    FGamepadWanted: Boolean;
    FGamepadTimer: TTimer;
    FGamepadButtons: Word;
    FGamepadRepeatAt: UInt64;
    FPlaylistFind: string;
    procedure InstallFeaturePack;
    procedure UpdateFeatureChecks;
    procedure FeaturePackTick;
    procedure RunPowerAction(Action: Integer);
    procedure FeatureAfterPlaybackClick(Sender: TObject);
    procedure FeatureSchedulePowerClick(Sender: TObject);
    procedure FeatureCancelScheduleClick(Sender: TObject);
    procedure FeatureDiscNavigateClick(Sender: TObject);
    procedure FeatureBurstClick(Sender: TObject);
    procedure RefreshChapterMarkers;
    procedure RegisterGlobalMediaKeys;
    procedure UnregisterGlobalMediaKeys;
    procedure WMHotKey(var Msg: TWMHotKey); message WM_HOTKEY;
    procedure FeatureGlobalKeysClick(Sender: TObject);
    function HandleExtraMouseButton(Forward: Boolean): Boolean;
    procedure FeatureMouseButtonsClick(Sender: TObject);
    procedure StartGamepadPolling;
    procedure GamepadTimerTick(Sender: TObject);
    procedure FeatureGamepadClick(Sender: TObject);
    procedure ApplyPlaylistOrder(const Order: TArray<Integer>);
    procedure AddPlaylistOrganizeItems(Root: TMenuItem);
    procedure FeaturePlaylistSortClick(Sender: TObject);
    procedure FeaturePlaylistFindClick(Sender: TObject);
    procedure FeaturePlaylistDedupeClick(Sender: TObject);
  private
    FDiscord: TDiscordPresence;
    FDiscordWanted: Boolean;
    FDiscordItem: TMenuItem;
    FDiscordTick: Integer;
    FDiscordStart: Int64;
    FTrayCtl: TTrayController;
    FTrayCtlMenu: TPopupMenu;
    FTrayWanted, FTrayMinimize, FLyricsWanted: Boolean;
    FTrayItem, FTrayMinItem, FLyricsItem: TMenuItem;
    FMiniMode: Integer;
    FMiniModeItems: TArray<TMenuItem>;
    FTrayRepeatItem: TMenuItem;
    FBarsLightItem, FBarsRealItem: TMenuItem;
    FMiniBarsReal: Boolean;
    FTrayArtFor, FTrayFolderArt, FTrayEmbFor, FTrayEmbArt: string;
    FPlatformBridgeVideo, FPlatformBridgeAudio: IPlatformStreamBridge;
    FTrayTick, FLyricIndex: Integer;
    FLyrics: TLrcLyrics;
    FLyricsFor: string;
    FAudioMetaTicks: Integer;
    FAudioMetaSeen: string;
    FLB: TListenBrainz;
    FLBItem, FLBDisconnectItem, FLBMenu: TMenuItem;
    FLBWanted, FLBWarned, FLBDone, FLBNowSent: Boolean;
    FLBTokenStored, FLBFile: string;
    FLBPlayed, FLBStart: Int64;
    FLBLastTick: UInt64;
    procedure InstallListenBrainz;
    function ListenBrainzToken: string;
    procedure ApplyListenBrainz;
    procedure SaveListenBrainzSettings;
    procedure FeatureLBConnectClick(Sender: TObject);
    procedure FeatureLBToggleClick(Sender: TObject);
    procedure FeatureLBDisconnectClick(Sender: TObject);
    procedure ListenBrainzTick;
  private
    lblAudioLyric: TLabel;
    procedure InstallAudioExtras;
    procedure UpdateAudioExtrasChecks;
    procedure RestoreFromMiniController;
    procedure StartTrayController;
    procedure StopTrayController;
    procedure TrayOpenPlayerClick(Sender: TObject);
    procedure FeatureMiniModeClick(Sender: TObject);
    procedure FeatureBarsModeClick(Sender: TObject);
    procedure FeatureTrayMinClick(Sender: TObject);
    function TrayNowPlaying: TTrayNowPlaying;
    procedure LoadLyricsFrom(const FileName: string);
    procedure ApplyLyricsLayout;
    procedure FeatureLyricsToggleClick(Sender: TObject);
    procedure FeatureLyricsLoadClick(Sender: TObject);
    procedure AudioExtrasTick;
    procedure FeatureEditTagsClick(Sender: TObject);
    procedure TellComponents(const Text: string);
    procedure UpdateDiscordPresence;
    procedure FeatureBrowseNetworkClick(Sender: TObject);
    function LoadedSrtPath: string;
    function SubtitleDelayMs: Int64;
    procedure LoadEditedSubtitle(const Source: string; const Cues: TSrtCues);
    procedure FeatureSubtitleToolClick(Sender: TObject);
    function ChooseTranslationTarget(var Code: string): Boolean;
    procedure FeatureProfilesClick(Sender: TObject);
  public
    property MediaPlayer: Plibvlc_media_player_t read FMediaPlayer;
    property CurrentMedia: Plibvlc_media_t read FCurrentMedia;
    property CurrentFile: string read FCurrentFile;
    property FullscreenDock: TPlayerFlyout read FDockWindow;
    property SeekPreviewImage: TImage read imgSeekPreview;
    property AudioSignalLevel: Single read FSignalLevel;
    function AudioEffectsPermitted: Boolean;
    property PlaybackFailed: Boolean read FPlaybackFailed;
  end;

var
  FrmMain: TFrmMain;

implementation

uses
  PremiumIcons, EffectsForm, MediaInfoForm,
  JumpTimeForm, PromptWindows, PreferencesForm, BookmarksForm, OpenMediaForm, ConvertForm, IPTVForm, MessagesForm, CustomizeForm, AboutForm, System.IniFiles, System.StrUtils, PlayerDialogs, VideoInput, PlayerMenu, CommandPalette, Vcl.Clipbrd, Vcl.Imaging.pngimage, Vcl.Imaging.jpeg, Winapi.Dwmapi, WatermarkOSD, InstanceBroker, FileAssociations, MP4KeyFrames, MKVKeyFrames, PlaybackWarmUp, SeekPreviewFrames, DualSubtitles, System.IOUtils, ThumbnailSheet, GifMaker, ComponentsWindow, NetworkForm,
  RuntimeComponents, PlayerPaths, OnlineVideoSave, System.Net.URLClient, System.Hash, Winapi.CommCtrl, IPTVChannelPolicy, IPTVLibraryServices, IPTVLibraryRuntime, System.DateUtils, System.NetEncoding, IPTVUserStateQueue, IPTVCatalogSupport, IPTVSubsystem, MediaIdentity, MediaServiceSettings, IPTVMetadata, GeneratedMediaFile, System.JSON, IPTVEPGStore, IPTVBackgroundRecording, MediaToolRuntime, MediaToolProbe, PlatformRuntimeCatalog, PlaybackRuntimeCatalog, IPTVMuxProducer, IPTVDVRService, IPTVDVRServiceConfig, PowerActions, System.Generics.Defaults, JumpList, IPTVSecrets;

{$R *.dfm}
// ExtractFileName splits at the scheme colon ("//host/..."); for URLs show
// the last path segment without query/fragment, or the host.
function MediaDisplayName(const Path: string): string;
begin
  var P := Pos('://', Path);
  if P = 0 then Exit(ExtractFileName(Path));
  var U := Copy(Path, P + 3, MaxInt);
  P := LastDelimiter('?#', U); while P > 0 do begin U := Copy(U, 1, P - 1); P := LastDelimiter('?#', U); end;
  while (U <> '') and (U[Length(U)] = '/') do Delete(U, Length(U), 1);
  Result := Copy(U, LastDelimiter('/', U) + 1, MaxInt);
  if Result = '' then Result := Path;
end;
{$I IPTVPlayerState.inc}
{$I IPTVPlaybackActions.inc}
{$I IPTVRecordingActions.inc}
{$I CompletionRecordingActions.inc}
{$I PremiumPlaybackActions.inc}
{$I PremiumLibraryActions.inc}
{$I CompletionPlaybackActions.inc}
{$I CompletionAudioActions.inc}
{$I CompletionLibraryActions.inc}
{$I ClosureLibraryActions.inc}
{$I ClosureSegmentActions.inc}
{$I ClosureAudioVideoActions.inc}
{$I ClosureStartupActions.inc}
{$I ClosureOnlineActions.inc}
{$I SeekPreviewActions.inc}
{$I ClosureIPTVActions.inc}
{$I CompletionIPTVActions.inc}
{$I PremiumIPTVPlaybackActions.inc}

// libVLC 3 parses aspect/crop ratios with "%u:%u", so "2.35:1" is silently ignored.
// Convert decimal ratios such as 2.35:1 to the integer form 235:100.
function LibVLCRatio(const Ratio: string): UTF8String;
var ColonPos: Integer; N, D: Double;
begin
  Result := UTF8Encode(Ratio);
  ColonPos := Pos(':', Ratio);
  if (ColonPos > 1) and (Pos('.', Ratio) > 0) and
     TryStrToFloat(Copy(Ratio, 1, ColonPos - 1), N, TFormatSettings.Invariant) and
     TryStrToFloat(Copy(Ratio, ColonPos + 1, MaxInt), D, TFormatSettings.Invariant) and
     (N > 0) and (D > 0) then
    Result := UTF8Encode(Format('%d:%d', [Round(N * 100), Round(D * 100)]));
end;

type
  // The cover shrinks with its card; plain stretching drops whole pixels and
  // leaves ragged edges, so it is averaged instead.
  TGraphicAccess = class(TGraphicControl); // TImage.Canvas is the picture's own
  TAlbumArtImage = class(TImage)
  protected
    procedure Paint; override;
  end;

procedure TAlbumArtImage.Paint;
begin
  if not (Picture.Graphic is Vcl.Graphics.TBitmap) or Picture.Graphic.Empty then begin inherited; Exit; end;
  var Art := Vcl.Graphics.TBitmap(Picture.Graphic);
  var R := DestRect;
  var DC := TGraphicAccess(Self).Canvas.Handle;
  SetStretchBltMode(DC, HALFTONE);
  SetBrushOrgEx(DC, 0, 0, nil);
  StretchBlt(DC, R.Left, R.Top, R.Width, R.Height, Art.Canvas.Handle, 0, 0, Art.Width, Art.Height, SRCCOPY);
end;

const PlaylistPanelWidth = 328; // with the air between it and the picture

function RoundedShape(const R: TRect; Radius: Integer): TGPGraphicsPath;
begin
  var D := Min(Radius * 2, Min(R.Width, R.Height));
  Result := TGPGraphicsPath.Create;
  Result.AddArc(R.Left, R.Top, D, D, 180, 90);
  Result.AddArc(R.Right - D, R.Top, D, D, 270, 90);
  Result.AddArc(R.Right - D, R.Bottom - D, D, D, 0, 90);
  Result.AddArc(R.Left, R.Bottom - D, D, D, 90, 90);
  Result.CloseFigure;
end;

function TPlaybackTimeLabel.RequiredWidth: Integer;
begin
  // Physical pixels needed for the clock (digits normalised to '0' so the
  // width does not jitter every second) plus the LIVE status slot.
  var Template := Caption;
  for var I := 1 to Length(Template) do
    if CharInSet(Template[I], ['0'..'9']) then Template[I] := '0';
  var Measure := TBitmap.Create;
  try
    Measure.Canvas.Font.Assign(Font);
    Result := Measure.Canvas.TextWidth(Template);
    // Room for either word: pausing never moves what stands beside the label.
    if FLiveText <> '' then
      Inc(Result, Max(Measure.Canvas.TextWidth(FLiveText), Max(Measure.Canvas.TextWidth(Translate('LIVE')),
        Measure.Canvas.TextWidth(Translate('Paused')))) + MulDiv(27, CurrentPPI, 96));
  finally
    Measure.Free;
  end;
  Inc(Result, MulDiv(6, CurrentPPI, 96));
end;

procedure TPlaybackTimeLabel.SetLive(const Status: string; Active: Boolean);
begin
  var Was := FLiveText <> '';
  Active := Active and (Status <> '');
  if (FLiveText = Status) and (FLiveActive = Active) and not Active then Exit;
  FLiveText := Status;
  FLiveActive := Active;
  if Visible then Invalidate;
  if (Was <> (FLiveText <> '')) and Assigned(FOnLiveChanged) then FOnLiveChanged(Self);
end;

function TPlaybackTimeLabel.IsLive: Boolean;
begin
  Result := FLiveText <> '';
end;

procedure TPlaybackTimeLabel.Paint;
begin
  if FLiveText = '' then
  begin
    inherited;
    Exit;
  end;

  Canvas.Font.Assign(Font);
  var StatusWidth := Canvas.TextWidth(FLiveText);
  var ClockWidth := Canvas.TextWidth(Caption);
  var Gap := MulDiv(7, CurrentPPI, 96);
  var DotSlot := MulDiv(13, CurrentPPI, 96);
  var ClockX := Width - ClockWidth;
  var DotX := ClockX - Gap - DotSlot;
  var StatusX := DotX - Gap - StatusWidth;
  var StatusFlags := DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX;
  if PlayerIsArabic then
  begin
    ClockX := 0;
    DotX := ClockWidth + Gap;
    StatusX := DotX + DotSlot + Gap;
    StatusFlags := StatusFlags or DT_RTLREADING;
  end;

  var LiveColor := DP_COLOR_MUTED;
  if FLiveActive then
    if PlayerLightTheme then LiveColor := RGB(0, 119, 62)
    else LiveColor := RGB(75, 224, 133);

  Canvas.Brush.Style := bsClear;
  Canvas.Font.Color := LiveColor;
  var TextBounds := Rect(StatusX, 0, StatusX + StatusWidth, Height);
  DrawText(Canvas.Handle, PChar(FLiveText), Length(FLiveText), TextBounds, StatusFlags);
  Canvas.Font.Color := DP_COLOR_MUTED;
  TextBounds := Rect(ClockX, 0, ClockX + ClockWidth, Height);
  DrawText(Canvas.Handle, PChar(Caption), Length(Caption), TextBounds,
    DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX);

  var X: Single := DotX + DotSlot / 2;
  var Y: Single := Height / 2;
  var Radius: Single := 3 * CurrentPPI / 96;
  var Graphics := TGPGraphics.Create(Canvas.Handle);
  var Brush := TGPSolidBrush.Create(MakeGDIColor(LiveColor));
  try
    Graphics.SetSmoothingMode(SmoothingModeAntiAlias); Graphics.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    if FLiveActive then
    begin
      var Phase := (GetTickCount64 mod 1500) / 1500;
      var Halo := Radius * (1 + Phase);
      Brush.SetColor(MakeGDIColor(LiveColor, Round(88 * (1 - Phase))));
      Graphics.FillEllipse(Brush, X - Halo, Y - Halo, 2 * Halo, 2 * Halo);
      Brush.SetColor(MakeGDIColor(LiveColor));
    end;
    Graphics.FillEllipse(Brush, X - Radius, Y - Radius, 2 * Radius, 2 * Radius);
  finally
    Brush.Free;
    Graphics.Free;
  end;
end;

procedure TPlayerDockPanel.CreateParams(var Params: TCreateParams);
begin
  inherited;
  Params.Style := Params.Style or WS_CLIPCHILDREN or WS_CLIPSIBLINGS;
end;

procedure TFrmMain.WMCopyData(var Msg: TWMCopyData);
var Sources, Folders: TStringList; Text: string; First: Integer;
begin
  Msg.Result := 0;
  // Zero = not accepted: the new process then starts on its own.
  if FClosing or FCloseAfterPremiumJobs or not FUIReady or (Msg.CopyDataStruct = nil) then Exit;
  var AddOnly := Msg.CopyDataStruct.dwData = PLAYER_ADD_REQUEST;
  if (Msg.CopyDataStruct.dwData <> PLAYER_OPEN_REQUEST) and not AddOnly then Exit;
  if (Msg.CopyDataStruct.lpData = nil) or (Msg.CopyDataStruct.cbData < 2) or
     (Msg.CopyDataStruct.cbData > 1024 * 1024) or (Msg.CopyDataStruct.cbData mod 2 <> 0) then Exit;
  SetString(Text, PChar(Msg.CopyDataStruct.lpData), Msg.CopyDataStruct.cbData div SizeOf(Char) - 1);
  Sources := TStringList.Create;
  try
    Sources.Text := Text;
    First := FPlaylistPaths.Count;
    Folders := TStringList.Create;
    try
      for var Source in Sources do
        if (Source <> '') and not Source.Contains('://') and
          ((MediaPathNeedsBackgroundIO(Source) and (ExtractFileExt(Source) = '')) or
           (not MediaPathNeedsBackgroundIO(Source) and DirectoryExists(Source)) or MatchText(ExtractFileExt(Source), ['.m3u', '.m3u8', '.pls'])) then Folders.Add(Source);
      if Folders.Count > 0 then
      begin
        // What a folder or a list holds is found beside the window.
        for var Folder in Folders do Sources.Delete(Sources.IndexOf(Folder));
        if not AddOnly then FPlayNextImport := True;
        QueueMediaFiles(Folders);
      end;
    finally Folders.Free; end;
    for var Source in Sources do
      if (Source<>'') and (Source.Contains('://') or MediaPathNeedsBackgroundIO(Source) or FileExists(Source)) then
      begin
        FPlaylistPaths.Add(Source);
        lstPlaylist.Items.Add(ExtractFileName(Source));
      end;
    if AddOnly then
    begin
      // Explorer "Add to VLC Modern playlist": queue quietly; start only an idle player.
      if FPlaylistPaths.Count > First then
      begin
        ShowOSD(Format(Translate('Queued %d items'), [FPlaylistPaths.Count - First]));
        if (FCurrentPlaylistIndex < 0) or (FMediaPlayer = nil) then PlayMediaAtIndex(First);
      end;
      Msg.Result := 1;
      Exit;
    end;
    if FIsBossHidden then ToggleBossKey;
    Show;
    if IsIconic(Handle) then ShowWindow(Handle, SW_RESTORE);
    SetForegroundWindow(GetLastActivePopup(Handle));
    // Several files opened together arrive one by one: the first plays, the others wait.
    if FPlaylistPaths.Count > First then
    begin
      var Together := GetTickCount64 - FLastOpenRequest < 1500;
      FLastOpenRequest := GetTickCount64;
      if not Together then PlayMediaAtIndex(First);
    end;
    Msg.Result := 1;
  finally Sources.Free; end;
end;

procedure TFrmMain.OnClickPauseTimer(Sender: TObject);
begin
  if Assigned(tmrClickPause) then
    tmrClickPause.Enabled := False;
  case FSettings.SingleClick of
    0: mnuPlayPauseClick(nil);
    1: mnuFullscreenClick(nil);
  end;
end;

procedure TFrmMain.WMUserVideoLeftClick(var Msg: TMessage);
begin
  if not Enabled or not IsWindowEnabled(Handle) then Exit;
  if PlayerMenuWindow <> nil then
  begin
    ClosePlayerMenus;
    Exit;
  end;
  if (FCurrentMedia = nil) and (FPlaylistPaths.Count = 0) then
  begin
    mnuOpenFileClick(nil);
    Exit;
  end;
  FClickActionTick := GetTickCount64;
  FClickWasPlaying := (FMediaPlayer <> nil) and (libvlc_media_player_is_playing(FMediaPlayer) = 1);
  FClickWasFullscreen := FIsFullscreen;
  FClickActionApplied := FSettings.SingleClick <> 2;
  OnClickPauseTimer(nil);
end;

procedure TFrmMain.WMUserVideoDblClick(var Msg: TMessage);
begin
  if PlayerMenuWindow <> nil then
  begin
    ClosePlayerMenus;
    Exit;
  end;
  if Assigned(tmrClickPause) then
    tmrClickPause.Enabled := False;
  // First click responds immediately. Undo its toggle once when Windows
  // recognizes a double click, then execute the configured double action.
  if FClickActionApplied and (GetTickCount64 - FClickActionTick <= GetDoubleClickTime) then
  begin
    FClickActionApplied := False;
    if ((FSettings.SingleClick = 0) and (FSettings.DoubleClick = 1)) or
       ((FSettings.SingleClick = 1) and (FSettings.DoubleClick = 0)) then Exit;
    FSuppressTransientOSD := True;
    try
      if (FSettings.SingleClick = 0) and (FMediaPlayer <> nil) then
      begin
        if FClickWasPlaying and not EnforceIPTVPolicy then Exit;
        libvlc_media_player_set_pause(FMediaPlayer, Ord(not FClickWasPlaying));
        if Assigned(btnPlay) then
          if FClickWasPlaying then btnPlay.IconKind := ikPause else btnPlay.IconKind := ikPlay;
        if Assigned(FTaskbarMgr) then FTaskbarMgr.UpdatePlayState(Handle, FClickWasPlaying);
      end
      else if (FSettings.SingleClick = 1) and (FIsFullscreen <> FClickWasFullscreen) then
        mnuFullscreenClick(nil);
    finally FSuppressTransientOSD := False; end;
    HidePlaybackOSD;
  end;
  ExecuteVideoDoubleAction(pnlVideo);
end;

procedure TFrmMain.WMUserVideoRightClick(var Msg: TMessage);
begin
  if Assigned(PopupMenuVideo) then
  begin
    ClosePlayerMenus;
    PopupMenuVideoPopup(PopupMenuVideo);
    ShowPlayerMenu(Self, PopupMenuVideo.Items, Point(Msg.WParam, Msg.LParam));
  end;
end;

procedure TFrmMain.WMUserVideoWheel(var Msg: TMessage);
var
  Delta: SmallInt;
begin
  if (PlayerMenuWindow <> nil) or not FSettings.WheelVolume then Exit;
  Delta := SmallInt(Msg.WParam);
  if Delta > 0 then
    AdjustVolume(5)
  else
    AdjustVolume(-5);
end;

procedure TFrmMain.BuildContextMenu;
var
  Playback, Media, Tools: TMenuItem;
  procedure SafeAdd(Target, Item: TMenuItem);
  begin
    if (Target = nil) or (Item = nil) then Exit;
    try
      if Item.Parent <> nil then
        Item.Parent.Remove(Item);
      Target.Add(Item);
    except
      on E: Exception do ;
    end;
  end;
  function Group(const Title: string): TMenuItem;
  begin
    Result := TMenuItem.Create(Self);
    Result.Caption := Title;
  end;
begin
  if PopupMenuVideo = nil then Exit;
  while PopupMenuVideo.Items.Count > 0 do
    PopupMenuVideo.Items.Remove(PopupMenuVideo.Items[0]);

  Playback := Group('Playback');
  Media := Group('Open media');
  Tools := Group('Tools');

  SafeAdd(Playback, popPrevious); SafeAdd(Playback, popNext);
  SafeAdd(Playback, popJumpBack); SafeAdd(Playback, popJumpFwd);
  SafeAdd(Playback, popJumpTime); SafeAdd(Playback, popABRepeat);
  SafeAdd(Playback, popNextFrame); SafeAdd(Playback, popSpeed);

  SafeAdd(Media, popOpenFile); SafeAdd(Media, popOpenURL);

  var Search := Group('Quick search');
  Search.ShortCut := ShortCut(Ord('K'), [ssCtrl]);
  Search.OnClick := OpenCommandPaletteClick;
  SafeAdd(Tools, Search);
  SafeAdd(Tools, popMediaInfo); SafeAdd(Tools, popBookmarks);
  SafeAdd(Tools, popStatsHUD); SafeAdd(Tools, popPreferences); SafeAdd(Tools, popThemes);

  SafeAdd(PopupMenuVideo.Items, popPlayPause);
  SafeAdd(PopupMenuVideo.Items, popStop);
  SafeAdd(PopupMenuVideo.Items, popSep1);
  SafeAdd(PopupMenuVideo.Items, Media);
  SafeAdd(PopupMenuVideo.Items, Playback);
  SafeAdd(PopupMenuVideo.Items, popVideo);
  var Floating := Group('Floating player');
  Floating.OnClick := ToggleFloatingPlayback;
  SafeAdd(popVideo, Floating);
  SafeAdd(PopupMenuVideo.Items, popAudio);
  SafeAdd(PopupMenuVideo.Items, popSubtitle);
  SafeAdd(PopupMenuVideo.Items, popSep2);
  SafeAdd(PopupMenuVideo.Items, popPlaylist);
  SafeAdd(PopupMenuVideo.Items, Tools);
  SafeAdd(PopupMenuVideo.Items, popSep3);
  SafeAdd(PopupMenuVideo.Items, popExit);
end;

procedure TFrmMain.InitModernPlayerUI;
var
  I: Integer;
  TopItem, ChildItem: TMenuItem;
begin
  Color := DP_COLOR_BG;
  BorderStyle := bsSizeable;
  UseNativeMotion;
  Menu := nil;

  // 1. Custom Title Bar
  if modernTitleBar = nil then
  begin
    modernTitleBar := TModernTitleBar.Create(Self);
    modernTitleBar.Parent := Self;
    modernTitleBar.Align := alTop;
    modernTitleBar.Height := MulDiv(TitleBarHeight, CurrentPPI, 96);
    modernTitleBar.TitleText := 'VLC Modern';

    // Embedded App Icon (Vector-derived multi-res ICO + high-res PNG embedded in resources)
    modernTitleBar.LoadAppIconFromResource('APP_ICON_PNG');
    try
      if Icon.Empty then
        Icon.Handle := LoadIcon(HInstance, 'MAINICON');
      if (Application.Icon.Handle = 0) or Application.Icon.Empty then
        Application.Icon.Handle := LoadIcon(HInstance, 'MAINICON');
    except
    end;

    btnTitleClose := TModernVectorButton.Create(Self);
    btnTitleClose.Parent := modernTitleBar;
    btnTitleClose.IconKind := ikClose;
    btnTitleClose.CornerRadius := TitleButtonRadius;
    btnTitleClose.Width := 30;
    btnTitleClose.Height := 26;
    btnTitleClose.Hint := 'Close';
    btnTitleClose.ShowHint := True;
    btnTitleClose.OnClick := OnTitleCloseClick;

    btnTitleMax := TModernVectorButton.Create(Self);
    btnTitleMax.Parent := modernTitleBar;
    btnTitleMax.IconKind := ikMaximize;
    btnTitleMax.CornerRadius := TitleButtonRadius;
    btnTitleMax.Width := 30;
    btnTitleMax.Height := 26;
    btnTitleMax.Hint := 'Maximize / Restore';
    btnTitleMax.ShowHint := True;
    btnTitleMax.OnClick := OnTitleMaxClick;

    btnTitleMin := TModernVectorButton.Create(Self);
    btnTitleMin.Parent := modernTitleBar;
    btnTitleMin.IconKind := ikMinimize;
    btnTitleMin.CornerRadius := TitleButtonRadius;
    btnTitleMin.Width := 30;
    btnTitleMin.Height := 26;
    btnTitleMin.Hint := 'Minimize';
    btnTitleMin.ShowHint := True;
    btnTitleMin.OnClick := OnTitleMinClick;
  end;

  // 1.1 Sleek Modern Top Menu Bar (Media, Playback, Audio, Video, Subtitle, Tools, View, Help)
  if pnlMenuBar = nil then
  begin
    pnlMenuBar := TPanel.Create(Self);
    pnlMenuBar.Parent := Self;
    pnlMenuBar.Align := alTop;
    pnlMenuBar.Height := 26;
    pnlMenuBar.Color := DP_COLOR_BG;
    pnlMenuBar.BevelOuter := bvNone;
    pnlMenuBar.ParentBackground := False;

    btnMenuMedia := TModernVectorButton.Create(Self);
    btnMenuMedia.Parent := pnlMenuBar;
    btnMenuMedia.Caption := 'Media';
    btnMenuMedia.Tag := 0;
    btnMenuMedia.Width := 54;
    btnMenuMedia.Height := 22;
    btnMenuMedia.CornerRadius := 4;
    btnMenuMedia.OnClick := OnTopMenuItemClick;
    btnMenuMedia.OnMouseEnter := OnTopMenuItemMouseEnter;

    btnMenuPlayback := TModernVectorButton.Create(Self);
    btnMenuPlayback.Parent := pnlMenuBar;
    btnMenuPlayback.Caption := 'Playback';
    btnMenuPlayback.Tag := 1;
    btnMenuPlayback.Width := 66;
    btnMenuPlayback.Height := 22;
    btnMenuPlayback.CornerRadius := 4;
    btnMenuPlayback.OnClick := OnTopMenuItemClick;
    btnMenuPlayback.OnMouseEnter := OnTopMenuItemMouseEnter;

    btnMenuAudio := TModernVectorButton.Create(Self);
    btnMenuAudio.Parent := pnlMenuBar;
    btnMenuAudio.Caption := 'Audio';
    btnMenuAudio.Tag := 2;
    btnMenuAudio.Width := 50;
    btnMenuAudio.Height := 22;
    btnMenuAudio.CornerRadius := 4;
    btnMenuAudio.OnClick := OnTopMenuItemClick;
    btnMenuAudio.OnMouseEnter := OnTopMenuItemMouseEnter;

    btnMenuVideo := TModernVectorButton.Create(Self);
    btnMenuVideo.Parent := pnlMenuBar;
    btnMenuVideo.Caption := 'Video';
    btnMenuVideo.Tag := 3;
    btnMenuVideo.Width := 50;
    btnMenuVideo.Height := 22;
    btnMenuVideo.CornerRadius := 4;
    btnMenuVideo.OnClick := OnTopMenuItemClick;
    btnMenuVideo.OnMouseEnter := OnTopMenuItemMouseEnter;

    btnMenuSubtitle := TModernVectorButton.Create(Self);
    btnMenuSubtitle.Parent := pnlMenuBar;
    btnMenuSubtitle.Caption := 'Subtitle';
    btnMenuSubtitle.Tag := 4;
    btnMenuSubtitle.Width := 62;
    btnMenuSubtitle.Height := 22;
    btnMenuSubtitle.CornerRadius := 4;
    btnMenuSubtitle.OnClick := OnTopMenuItemClick;
    btnMenuSubtitle.OnMouseEnter := OnTopMenuItemMouseEnter;

    btnMenuTools := TModernVectorButton.Create(Self);
    btnMenuTools.Parent := pnlMenuBar;
    btnMenuTools.Caption := 'Tools';
    btnMenuTools.Tag := 5;
    btnMenuTools.Width := 50;
    btnMenuTools.Height := 22;
    btnMenuTools.CornerRadius := 4;
    btnMenuTools.OnClick := OnTopMenuItemClick;
    btnMenuTools.OnMouseEnter := OnTopMenuItemMouseEnter;

    btnMenuView := TModernVectorButton.Create(Self);
    btnMenuView.Parent := pnlMenuBar;
    btnMenuView.Caption := 'View';
    btnMenuView.Tag := 6;
    btnMenuView.Width := 48;
    btnMenuView.Height := 22;
    btnMenuView.CornerRadius := 4;
    btnMenuView.OnClick := OnTopMenuItemClick;
    btnMenuView.OnMouseEnter := OnTopMenuItemMouseEnter;

    btnMenuHelp := TModernVectorButton.Create(Self);
    btnMenuHelp.Parent := pnlMenuBar;
    btnMenuHelp.Caption := 'Help';
    btnMenuHelp.Tag := 7;
    btnMenuHelp.Width := 48;
    btnMenuHelp.Height := 22;
    btnMenuHelp.CornerRadius := 4;
    btnMenuHelp.OnClick := OnTopMenuItemClick;
    btnMenuHelp.OnMouseEnter := OnTopMenuItemMouseEnter;

    btnMenuIPTV := TModernVectorButton.Create(Self);
    btnMenuIPTV.Parent := pnlMenuBar;
    btnMenuIPTV.Caption := 'Live TV';
    btnMenuIPTV.Hint := 'F8';
    btnMenuIPTV.ShowHint := True;
    btnMenuIPTV.Width := 58;
    btnMenuIPTV.Height := 22;
    btnMenuIPTV.CornerRadius := 4;
    btnMenuIPTV.OnClick := OnLiveTVMenu;
    btnMenuIPTV.OnMouseEnter := OnTopMenuItemMouseEnter;
  end;

  // Title bar first, menu bar directly below it.
  LocalizeControls(pnlMenuBar);
  for I := 0 to pnlMenuBar.ControlCount - 1 do
    if pnlMenuBar.Controls[I] is TModernVectorButton then
      TModernVectorButton(pnlMenuBar.Controls[I]).QuickHover := True;
  modernTitleBar.Top := 0;
  pnlMenuBar.Top := modernTitleBar.Height;

  // Enable Windows 11 Native Fluent Dark Menus with rounded corners
  EnableWindows11DarkMenus(Handle);

  BuildContextMenu;
  OnActivate := PlayerActivated;

  // 2. Video area configuration
  pnlRoot.Color := DP_COLOR_BG;
  pnlVideoContainer.Color := clBlack;
  pnlVideo.Color := clBlack;
  // A live theme switch must not repaint the video host white or rebuild the
  // window LibVLC renders into (the picture vanished while audio continued).
  pnlVideoContainer.Tag := PlayerThemeSkipTag;
  pnlVideo.Tag := PlayerThemeSkipTag;

  PopupMenu := nil;
  pnlVideoContainer.PopupMenu := nil;
  pnlVideoContainer.OnClick := pnlVideoClick;
  pnlVideoContainer.OnDblClick := pnlVideoDblClick;
  pnlVideoContainer.OnMouseDown := pnlVideoMouseDown;
  pnlVideoContainer.OnMouseMove := pnlVideoMouseMove;
  pnlVideoContainer.OnMouseUp := pnlVideoMouseUp;
  pnlVideo.PopupMenu := nil;
  pnlVideo.OnClick := pnlVideoClick;
  pnlVideo.OnDblClick := pnlVideoDblClick;
  pnlVideo.OnMouseDown := pnlVideoMouseDown;
  pnlVideo.OnMouseMove := pnlVideoMouseMove;
  pnlVideo.OnMouseUp := pnlVideoMouseUp;

  // Initialize modern Audio Mode card in video container
  InitAudioModeUI;
  FVisualTimer := TTimer.Create(Self);
  FVisualTimer.Interval := 40;
  FVisualTimer.OnTimer := VisualizerTick;

  // Initialize Windows 10/11 Taskbar Thumbnail Toolbar Manager
  FTaskbarMgr := TTaskbarManager.Create;
  FWMTaskbarCreated := TaskbarButtonMsgId;

  // 3. Floating/Docked Bottom Deck Container
  pnlBottom.Align := alBottom;
  pnlBottom.Height := 94;
  pnlBottom.Color := DP_COLOR_BG;
  pnlBottom.ParentBackground := False;
  pnlRoot.Align := alClient;
  pnlProgressRow.Visible := False;
  pnlControlsRow.Visible := False;

  if cardBottomDock = nil then
  begin
    cardBottomDock := TModernCardPanel.Create(Self);
    cardBottomDock.Parent := pnlBottom;
    cardBottomDock.CornerRadius := 14;
    cardBottomDock.CardColor := DP_COLOR_SURFACE;
    cardBottomDock.BorderColor := DP_COLOR_BORDER;
    cardBottomDock.OnMouseDown := OnDockMouseDown;
    cardBottomDock.OnMouseMove := OnDockMouseMove;
    cardBottomDock.OnMouseLeave := OnDockMouseLeave;
    cardBottomDock.OnMouseUp := OnDockMouseUp;
    pnlBottom.OnMouseDown := OnDockMouseDown;
    pnlBottom.OnMouseMove := OnDockMouseMove;
    pnlBottom.OnMouseUp := OnDockMouseUp;
    pnlMenuBar.OnMouseDown := OnDockMouseDown;
    pnlMenuBar.OnMouseMove := OnDockMouseMove;
    pnlMenuBar.OnMouseUp := OnDockMouseUp;

    // Modern Glowing Seek Bar
    modernSeekBar := TModernSeekBar.Create(Self);
    modernSeekBar.Parent := cardBottomDock;
    modernSeekBar.Height := 24;
    modernSeekBar.Enabled := False; // nothing to seek in yet
    modernSeekBar.OnSeek := OnModernSeek;
    modernSeekBar.OnHover := OnSeekBarHover;
    modernSeekBar.OnLeave := OnSeekBarLeave;

    FLastPlayPauseTick := 0;
    FNetReopenAtMS := -1;

    tmrFullscreenHide := TTimer.Create(Self);
    tmrFullscreenHide.Interval := 3000;
    tmrFullscreenHide.Enabled := False;
    tmrFullscreenHide.OnTimer := OnFullscreenHideTimer;
    FFullscreenMouseTimer := TTimer.Create(Self);
    FFullscreenMouseTimer.Enabled := False;
    FFullscreenMouseTimer.Interval := 50;
    FFullscreenMouseTimer.OnTimer := WatchFullscreenMouse;

    FDockWindow := TPlayerFlyout.Create(Self);
    FPreviewWindow := TPlayerFlyout.Create(Self);
    FDockWindow.KeyPreview := True;
    FDockWindow.OnKeyDown := FormKeyDown;
    FPreviewWindow.KeyPreview := True;
    FPreviewWindow.OnKeyDown := FormKeyDown;

    // Floating YouTube-Style Thumbnail Preview Card
    cardSeekPreview := TModernCardPanel.Create(Self);
    cardSeekPreview.Parent := FPreviewWindow;
    cardSeekPreview.Align := alClient;
    cardSeekPreview.Visible := False;
    cardSeekPreview.Width := 192;
    cardSeekPreview.Height := 148;
    cardSeekPreview.CornerRadius := 0;

    imgSeekPreview := TRoundedPreviewImage.Create(cardSeekPreview);
    imgSeekPreview.Parent := cardSeekPreview;
    imgSeekPreview.Left := 8;
    imgSeekPreview.Top := 8;
    imgSeekPreview.Width := 176;
    imgSeekPreview.Height := 99;
    imgSeekPreview.Proportional := True;
    imgSeekPreview.Stretch := True;
    imgSeekPreview.Visible := False;

    lblSeekPreviewTime := TLabel.Create(cardSeekPreview);
    lblSeekPreviewTime.Parent := cardSeekPreview;
    lblSeekPreviewTime.Left := 0;
    lblSeekPreviewTime.Top := 114;
    lblSeekPreviewTime.Width := 192;
    lblSeekPreviewTime.Height := 22;
    lblSeekPreviewTime.Alignment := taCenter;
    lblSeekPreviewTime.Font.Name := 'Segoe UI';
    lblSeekPreviewTime.Font.Size := 11;
    lblSeekPreviewTime.Font.Style := [fsBold];
    lblSeekPreviewTime.Transparent := True;
    ApplySeekPreviewTheme;

    // Time Label (Click toggles Remaining / Total duration - VLC / MPC-HC style)
    lblTimeDisplay := TPlaybackTimeLabel.Create(Self);
    lblTimeDisplay.Parent := cardBottomDock;
    lblTimeDisplay.AutoSize := False;
    lblTimeDisplay.Alignment := taRightJustify;
    lblTimeDisplay.Layout := tlCenter;
    lblTimeDisplay.Font.Name := 'Segoe UI';
    lblTimeDisplay.Font.Size := 10;
    lblTimeDisplay.Font.Color := DP_COLOR_MUTED;
    lblTimeDisplay.Caption := '00:00 / 00:00';
    lblTimeDisplay.Transparent := True;
    lblTimeDisplay.Cursor := crHandPoint;
    lblTimeDisplay.Hint := 'Click to toggle Remaining / Total Time';
    lblTimeDisplay.ShowHint := True;
    lblTimeDisplay.OnClick := OnTimeDisplayClick;

    // Left: Volume
    btnMute := TModernVectorButton.Create(Self);
    btnMute.Parent := cardBottomDock;
    btnMute.IconKind := ikVolume;
    btnMute.Width := 36;
    btnMute.Height := 36;
    btnMute.CornerRadius := 10;
    btnMute.Hint := 'Mute / Unmute (M)';
    btnMute.ShowHint := True;
    btnMute.OnClick := OnModernMuteClick;

    modernVolumeSlider := TModernVolumeSlider.Create(Self);
    modernVolumeSlider.Parent := cardBottomDock;
    modernVolumeSlider.Width := 80;
    modernVolumeSlider.Height := 24;
    modernVolumeSlider.Volume := 100;
    modernVolumeSlider.OnVolumeChange := OnModernVolumeChange;

    lblVolPctDisplay := TLabel.Create(Self);
    lblVolPctDisplay.Parent := cardBottomDock;
    lblVolPctDisplay.OnMouseDown := OnDockMouseDown;
    lblVolPctDisplay.OnMouseMove := OnDockMouseMove;
    lblVolPctDisplay.OnMouseUp := OnDockMouseUp;
    lblVolPctDisplay.AutoSize := True;
    lblVolPctDisplay.Font.Name := 'Segoe UI';
    lblVolPctDisplay.Font.Size := 9;
    lblVolPctDisplay.Font.Color := DP_COLOR_MUTED;
    lblVolPctDisplay.Caption := '100%';
    lblVolPctDisplay.Transparent := True;

    // Center Transport
    btnPrev := TModernVectorButton.Create(Self);
    btnPrev.Parent := cardBottomDock;
    btnPrev.IconKind := ikPrev;
    btnPrev.Width := 36;
    btnPrev.Height := 36;
    btnPrev.CornerRadius := 10;
    btnPrev.Hint := 'Previous';
    btnPrev.ShowHint := True;
    btnPrev.OnClick := mnuPreviousClick;

    btnJumpBack := TModernVectorButton.Create(Self);
    btnJumpBack.Parent := cardBottomDock;
    btnJumpBack.IconKind := ikJumpBack;
    btnJumpBack.Width := 36;
    btnJumpBack.Height := 36;
    btnJumpBack.CornerRadius := 10;
    btnJumpBack.Hint := 'Rewind 10s (Left Arrow)';
    btnJumpBack.ShowHint := True;
    btnJumpBack.OnClick := mnuJumpBackClick;

    btnPlay := TModernVectorButton.Create(Self);
    btnPlay.Parent := cardBottomDock;
    btnPlay.IconKind := ikPlay;
    btnPlay.Width := 46;
    btnPlay.Height := 46;
    btnPlay.IsCircular := True;
    btnPlay.HaloRoom := MulDiv(5, CurrentPPI, 96);
    btnPlay.IsAccent := True;
    btnPlay.CornerRadius := 23;
    btnPlay.Hint := 'Play / Pause (Space)';
    btnPlay.ShowHint := True;
    btnPlay.OnClick := OnModernPlayClick;

    btnJumpFwd := TModernVectorButton.Create(Self);
    btnJumpFwd.Parent := cardBottomDock;
    btnJumpFwd.IconKind := ikJumpFwd;
    btnJumpFwd.Width := 36;
    btnJumpFwd.Height := 36;
    btnJumpFwd.CornerRadius := 10;
    btnJumpFwd.Hint := 'Forward 10s (Right Arrow)';
    btnJumpFwd.ShowHint := True;
    btnJumpFwd.OnClick := mnuJumpFwdClick;

    btnNext := TModernVectorButton.Create(Self);
    btnNext.Parent := cardBottomDock;
    btnNext.IconKind := ikNext;
    btnNext.Width := 36;
    btnNext.Height := 36;
    btnNext.CornerRadius := 10;
    btnNext.Hint := 'Next';
    btnNext.ShowHint := True;
    btnNext.OnClick := mnuNextClick;

    btnStop := TModernVectorButton.Create(Self);
    btnStop.Parent := cardBottomDock;
    btnStop.IconKind := ikStop;
    btnStop.Width := 36;
    btnStop.Height := 36;
    btnStop.CornerRadius := 10;
    btnStop.Hint := 'Stop (S)';
    btnStop.ShowHint := True;
    btnStop.OnClick := mnuStopClick;

    // Right Features
    btnSpeed := TModernVectorButton.Create(Self);
    btnSpeed.Name := 'DockSpeedButton';
    btnSpeed.Parent := cardBottomDock;
    btnSpeed.IconKind := ikNone;
    btnSpeed.BadgeText := '1.0x';
    btnSpeed.Width := 44;
    btnSpeed.Height := 32;
    btnSpeed.CornerRadius := 8;
    btnSpeed.Hint := 'Playback speed';
    btnSpeed.ShowHint := True;
    btnSpeed.OnClick := OnModernSpeedClick;

    btnEqualizer := TModernVectorButton.Create(Self);
    btnEqualizer.Parent := cardBottomDock;
    btnEqualizer.IconKind := ikEqualizer;
    btnEqualizer.Width := 36;
    btnEqualizer.Height := 36;
    btnEqualizer.CornerRadius := 10;
    btnEqualizer.Hint := 'Equalizer & Audio Effects';
    btnEqualizer.ShowHint := True;
    btnEqualizer.OnClick := mnuEffectsClick;


    btnPlaylistToggle := TModernVectorButton.Create(Self);
    btnPlaylistToggle.Parent := cardBottomDock;
    btnPlaylistToggle.IconKind := ikPlaylist;
    btnPlaylistToggle.Width := 36;
    btnPlaylistToggle.Height := 36;
    btnPlaylistToggle.CornerRadius := 10;
    btnPlaylistToggle.Hint := 'Toggle Playlist Panel';
    btnPlaylistToggle.ShowHint := True;
    btnPlaylistToggle.OnClick := OnModernPlaylistToggle;

    btnFullscreen := TModernVectorButton.Create(Self);
    btnFullscreen.Parent := cardBottomDock;
    btnFullscreen.IconKind := ikFullscreen;
    btnFullscreen.Width := 36;
    btnFullscreen.Height := 36;
    btnFullscreen.CornerRadius := 10;
    btnFullscreen.Hint := 'Toggle Fullscreen (F / DblClick)';
    btnFullscreen.ShowHint := True;
    btnFullscreen.OnClick := mnuFullscreenClick;
    for var Button in DockButtons do Button.DockButton := True;
  end;

  // 4. Modern Playlist Card
  pnlPlaylist.Width := PlaylistPanelWidth;
  pnlPlaylist.Color := pnlRoot.Color;
  pnlPlaylist.ParentBackground := False;
  pnlPlaylistHeader.Visible := False;
  pnlPlaylistBottom.Visible := False;

  if cardPlaylist = nil then
  begin
    cardPlaylist := TModernCardPanel.Create(Self);
    cardPlaylist.Parent := pnlPlaylist;
    cardPlaylist.CornerRadius := PictureRadius;
    cardPlaylist.OnDecorate := DecoratePlaylist;
    cardPlaylist.CardColor := DP_COLOR_SURFACE;
    cardPlaylist.BorderColor := DP_COLOR_BORDER;

    lblPlaylistHeading := TLabel.Create(Self);
    lblPlaylistHeading.Parent := cardPlaylist;
    lblPlaylistHeading.Caption := Translate('Playlist');
    lblPlaylistHeading.Transparent := True;
    lblPlaylistHeading.Font.Name := PlayerUIFont;
    if PlayerIsArabic then lblPlaylistHeading.Alignment := taRightJustify;
    lblPlaylistHeading.Font.Size := 13;
    lblPlaylistHeading.Font.Style := [fsBold];
    lblPlaylistHeading.Font.Color := DP_COLOR_TEXT;

    btnClosePlaylist := TModernVectorButton.Create(Self);
    btnClosePlaylist.Parent := cardPlaylist;
    btnClosePlaylist.IconKind := ikClose;
    btnClosePlaylist.CornerRadius := 6;
    btnClosePlaylist.Width := 26;
    btnClosePlaylist.Height := 26;
    btnClosePlaylist.Hint := 'Close Playlist';
    btnClosePlaylist.ShowHint := True;
    btnClosePlaylist.OnClick := OnModernPlaylistToggle;

    lstPlaylist.Parent := cardPlaylist;
    lstPlaylist.Align := alNone;
    lstPlaylist.Color := DP_COLOR_SURFACE;
    lstPlaylist.Style := lbOwnerDrawFixed;
    lstPlaylist.ItemHeight := MulDiv(56, CurrentPPI, 96);
    lstPlaylist.OnDrawItem := lstPlaylistDrawItem;
    lstPlaylist.OnMouseUp := lstPlaylistMouseUp;
    lstPlaylist.OnKeyDown := lstPlaylistKeyDown;
    TIPTVListBox(lstPlaylist).InstallScroll(True);

    btnAddMedia := TModernVectorButton.Create(Self);
    btnAddMedia.Parent := cardPlaylist;
    btnAddMedia.IconKind := ikAdd;
    btnAddMedia.CornerRadius := 8;
    btnAddMedia.Width := 46;
    btnAddMedia.Height := 30;
    btnAddMedia.Hint := 'Add Media File';
    btnAddMedia.ShowHint := True;
    btnAddMedia.OnClick := mnuOpenFileClick;

    btnRemoveMedia := TModernVectorButton.Create(Self);
    btnRemoveMedia.Parent := cardPlaylist;
    btnRemoveMedia.IconKind := ikRemove;
    btnRemoveMedia.CornerRadius := 8;
    btnRemoveMedia.Width := 46;
    btnRemoveMedia.Height := 30;
    btnRemoveMedia.Hint := 'Remove Selected Track';
    btnRemoveMedia.ShowHint := True;
    btnRemoveMedia.OnClick := btnRemoveMediaClick;

    btnClearPlaylist := TModernVectorButton.Create(Self);
    btnClearPlaylist.Parent := cardPlaylist;
    btnClearPlaylist.IconKind := ikClear;
    btnClearPlaylist.CornerRadius := 8;
    btnClearPlaylist.Width := 46;
    btnClearPlaylist.Height := 30;
    btnClearPlaylist.Hint := 'Clear Playlist';
    btnClearPlaylist.ShowHint := True;
    btnClearPlaylist.OnClick := btnClearPlaylistClick;

    btnRepeat := TModernVectorButton.Create(Self);
    btnRepeat.Parent := cardPlaylist;
    btnRepeat.IconKind := ikRepeat;
    btnRepeat.CornerRadius := 8;
    btnRepeat.Width := 46;
    btnRepeat.Height := 30;
    btnRepeat.Hint := 'Repeat Mode';
    btnRepeat.ShowHint := True;
    btnRepeat.OnClick := OnModernRepeatClick;

    btnShuffle := TModernVectorButton.Create(Self);
    btnShuffle.Parent := cardPlaylist;
    btnShuffle.IconKind := ikShuffle;
    btnShuffle.CornerRadius := 8;
    btnShuffle.Width := 46;
    btnShuffle.Height := 30;
    btnShuffle.Hint := 'Shuffle Playlist';
    btnShuffle.ShowHint := True;
    btnShuffle.OnClick := btnShuffleClick;
    for var Button in TArray<TModernVectorButton>.Create(btnClosePlaylist, btnAddMedia, btnRemoveMedia,
      btnClearPlaylist, btnRepeat, btnShuffle) do
    begin
      Button.Tile := True;
      Button.CornerRadius := 8;
    end;
    btnAddMedia.SoftAccent := True;
    btnAddMedia.IconStrokeScale := 0.85;
  end;

  RepositionModernControls;
end;

// A small audio window keeps the song strip: the menu and then the control dock
// step aside as it shrinks, and come back as it grows. Only what was hidden
// here is restored.
procedure TFrmMain.ApplyAudioChrome;
begin
  if (pnlMenuBar = nil) or (pnlBottom = nil) then Exit;
  var Small := FIsAudioOnly and not FIsFullscreen and not FFloatingPlayback;
  var W := MulDiv(ClientWidth, 96, CurrentPPI);
  var H := MulDiv(ClientHeight, 96, CurrentPPI);
  var NoMenu := Small and ((H < 340) or (W < 640));
  // The control bar never leaves: the middle shrinks, and the window stops
  // where the title bar, a one-strip audio card and the whole bar still fit.
  if FIsAudioOnly and not FFloatingPlayback then
  begin
    Constraints.MinWidth := MulDiv(660, CurrentPPI, 96);
    Constraints.MinHeight := MulDiv(TitleBarHeight + 72 + DockStyleHeights[FDockStyle] + 8, CurrentPPI, 96);
  end;
  if NoMenu and pnlMenuBar.Visible then
  begin pnlMenuBar.Visible := False; FAudioHidMenu := True; end
  else if not NoMenu and FAudioHidMenu then
  begin pnlMenuBar.Visible := True; FAudioHidMenu := False; end;
end;

procedure TFrmMain.RepositionModernControls;
var
  DockW, CurX: Integer;
  function Logical(Value: Integer): Integer;
  begin
    Result := MulDiv(Value, 96, CurrentPPI);
  end;
  type
    TDeferItem = record
      Ctrl: TControl;
      X, Y, W, H: Integer;
    end;
  var
    Deferred: array of TDeferItem;
    DeferCount: Integer;
    DeferHandle: HDWP;
  procedure Place(Control: TControl; X, Y, W, H: Integer);
  var
    PX, PY, PW, PH: Integer;
  begin
    PX := MulDiv(X, CurrentPPI, 96);
    PY := MulDiv(Y, CurrentPPI, 96);
    PW := MulDiv(W, CurrentPPI, 96);
    PH := MulDiv(H, CurrentPPI, 96);
    if (Control.Left = PX) and (Control.Top = PY) and
       (Control.Width = PW) and (Control.Height = PH) then
      Exit;
    if FInteractiveSizing and (Control is TWinControl) and TWinControl(Control).HandleAllocated then
    begin
      if DeferCount >= Length(Deferred) then
        SetLength(Deferred, Max(32, Length(Deferred) * 2));
      Deferred[DeferCount].Ctrl := Control;
      Deferred[DeferCount].X := PX;
      Deferred[DeferCount].Y := PY;
      Deferred[DeferCount].W := PW;
      Deferred[DeferCount].H := PH;
      Inc(DeferCount);
    end
    else
      Control.SetBounds(PX, PY, PW, PH);
  end;
  procedure PlaceMirrored(Control: TControl; X, Y, W, H: Integer);
  begin
    if not PlayerIsArabic then
      Place(Control, X, Y, W, H)
    else
      PlaceLocalized(Control, MulDiv(X, CurrentPPI, 96), MulDiv(Y, CurrentPPI, 96),
        MulDiv(W, CurrentPPI, 96), MulDiv(H, CurrentPPI, 96));
  end;
  procedure PlaceMenu(Control: TModernVectorButton; var X: Integer; Y, W, H: Integer);
  var
    LeftPos: Integer;
  begin
    if not PlayerIsEnglish and not PlayerIsArabic then
      W := Max(W, Logical(Canvas.TextWidth(Control.Caption)) + 18);
    LeftPos := X;
    if PlayerIsArabic then LeftPos := Logical(pnlMenuBar.ClientWidth) - X - W;
    Place(Control, LeftPos, Y, W, H);
    Inc(X, W + 4);
  end;
begin
  if not FUIReady or FClosing then Exit;
  UpdatePictureFrame;
  DeferCount := 0;
  try
  // Leave a real client edge owned by the form. Child video/playlist HWNDs
  // must not cover the resize hit-test area of the custom window frame.
  var EdgeMargin := MulDiv(6, CurrentPPI, 96);
  if pnlRoot.Margins.Left <> EdgeMargin then pnlRoot.Margins.Left := EdgeMargin;
  if pnlRoot.Margins.Right <> EdgeMargin then pnlRoot.Margins.Right := EdgeMargin;
  if pnlRoot.Margins.Top <> 0 then pnlRoot.Margins.Top := 0;
  if pnlRoot.Margins.Bottom <> 0 then pnlRoot.Margins.Bottom := 0;
  if pnlRoot.AlignWithMargins <> (not FIsFullscreen) then pnlRoot.AlignWithMargins := not FIsFullscreen;
  if pnlBottom.Margins.Left <> EdgeMargin then pnlBottom.Margins.Left := EdgeMargin;
  if pnlBottom.Margins.Right <> EdgeMargin then pnlBottom.Margins.Right := EdgeMargin;
  if pnlBottom.Margins.Top <> 0 then pnlBottom.Margins.Top := 0;
  if pnlBottom.Margins.Bottom <> EdgeMargin then pnlBottom.Margins.Bottom := EdgeMargin;
  if pnlBottom.AlignWithMargins <> (not FIsFullscreen) then pnlBottom.AlignWithMargins := not FIsFullscreen;
  var DockH := MulDiv(DockStyleHeights[FDockStyle], CurrentPPI, 96);
  if FIsFullscreen then
  begin
    if pnlBottom.Align <> alNone then pnlBottom.Align := alNone;
    pnlBottom.SetBounds(0, ClientHeight - DockH, ClientWidth, DockH);
    pnlVideoContainer.SetBounds(0, 0, ClientWidth, ClientHeight);
  end
  else
  begin
    if pnlBottom.Align <> alBottom then pnlBottom.Align := alBottom;
    if pnlBottom.Height <> DockH then pnlBottom.Height := DockH;
  end;
  // Resize the existing host HWND; the playlist reserves its own space.
  if pnlPlaylist.Align <> alNone then pnlPlaylist.Align := alNone;
  begin
    var PlaylistWidth := MulDiv(PlaylistPanelWidth, CurrentPPI, 96);
    var PlaylistLeft := pnlPlaylist.Parent.ClientWidth - PlaylistWidth;
    if PlayerIsArabic then PlaylistLeft := 0;
    pnlPlaylist.SetBounds(PlaylistLeft, 0, PlaylistWidth, pnlPlaylist.Parent.ClientHeight);
  end;
  if pnlPlaylist.Visible then pnlPlaylist.BringToFront;
  if not FIsFullscreen and not pnlPlaylist.Visible then
    pnlVideoContainer.Align := alClient
  else
    pnlVideoContainer.Align := alNone;
  begin
    if pnlPlaylist.Visible and PlayerIsArabic then
    begin
      var VideoLeft := Max(0, pnlPlaylist.Left + pnlPlaylist.Width);
      pnlVideoContainer.SetBounds(VideoLeft, 0, Max(1, pnlRoot.ClientWidth - VideoLeft), pnlRoot.ClientHeight);
    end
    else if pnlPlaylist.Visible then
      pnlVideoContainer.SetBounds(0, 0, Max(1, pnlPlaylist.Left), pnlRoot.ClientHeight)
    else if pnlVideoContainer.Align = alNone then
      pnlVideoContainer.SetBounds(0, 0, pnlRoot.ClientWidth, pnlRoot.ClientHeight);
  end;
  if modernTitleBar <> nil then
  begin
    modernTitleBar.Top := 0;
    modernTitleBar.Height := MulDiv(TitleBarHeight, CurrentPPI, 96);
    var Caption := MulDiv(TitleButtonWidth, CurrentPPI, 96);
    var Side := MulDiv(TitleButtonHeight, CurrentPPI, 96);
    var FromEdge := MulDiv(TitleButtonEdge, CurrentPPI, 96);
    for var Button in TArray<TModernVectorButton>.Create(btnTitleClose, btnTitleMax, btnTitleMin) do
    begin
      Inc(FromEdge, Caption);
      var X := modernTitleBar.Width - FromEdge;
      if PlayerIsArabic then X := FromEdge - Caption;
      Button.SetBounds(X, (modernTitleBar.Height - Side) div 2, Caption, Side);
      Inc(FromEdge, MulDiv(TitleButtonGap, CurrentPPI, 96));
    end;
  end;

  if pnlMenuBar <> nil then
  begin
    pnlMenuBar.Top := MulDiv(TitleBarHeight, CurrentPPI, 96);
    pnlMenuBar.Height := MulDiv(26, CurrentPPI, 96);
    CurX := 12;
    PlaceMenu(btnMenuMedia, CurX, 2, 54, 22);
    PlaceMenu(btnMenuPlayback, CurX, 2, 66, 22);
    PlaceMenu(btnMenuAudio, CurX, 2, 50, 22);
    PlaceMenu(btnMenuVideo, CurX, 2, 50, 22);
    PlaceMenu(btnMenuSubtitle, CurX, 2, 62, 22);
    PlaceMenu(btnMenuTools, CurX, 2, 50, 22);
    PlaceMenu(btnMenuView, CurX, 2, 48, 22);
    if btnMenuIPTV <> nil then
    begin
      var LiveTVWidth := 58;
      if not PlayerIsEnglish then LiveTVWidth := 86;
      PlaceMenu(btnMenuIPTV, CurX, 2, LiveTVWidth, 22);
    end;
    PlaceMenu(btnMenuHelp, CurX, 2, 48, 22);
  end;

  if cardBottomDock <> nil then
  begin
    if FIsFullscreen then
    begin
      pnlBottom.Parent := FDockWindow;
      pnlBottom.Align := alClient;
      var AvailableWidth := pnlVideoContainer.ClientWidth;
      DockW := Min(MulDiv(1160, CurrentPPI, 96), AvailableWidth - MulDiv(48, CurrentPPI, 96));
      var DockOrigin := pnlVideoContainer.ClientToScreen(Point((AvailableWidth - DockW) div 2,
        pnlVideoContainer.ClientHeight - MulDiv(DockStyleHeights[FDockStyle] + 4, CurrentPPI, 96)));
      FDockWindow.Arrange(Rect(DockOrigin.X, DockOrigin.Y, DockOrigin.X + DockW,
        DockOrigin.Y + MulDiv(DockStyleHeights[FDockStyle] - 12, CurrentPPI, 96)));
      cardBottomDock.Align := alClient;
      cardBottomDock.CornerRadius := 0;
      // Reparenting defers alignment; size the content before placing children.
      pnlBottom.SetBounds(0, 0, FDockWindow.ClientWidth, FDockWindow.ClientHeight);
      cardBottomDock.SetBounds(0, 0, pnlBottom.ClientWidth, pnlBottom.ClientHeight);
    end
    else
    begin
      pnlBottom.Parent := Self;
      cardBottomDock.Align := alNone;
      cardBottomDock.CornerRadius := 14;
      Place(cardBottomDock, 10, 9, Logical(pnlBottom.ClientWidth) - 20, Logical(pnlBottom.ClientHeight) - 12);
    end;
    if FIsFullscreen then
      DockW := Logical(cardBottomDock.Width)
    else
      DockW := Logical(pnlBottom.ClientWidth) - 20;

    if FDockStyle <> dsClassic then
      LayoutDockTheme(DockW)
    else
      LayoutDockClassic(DockW);
  end;

  if (cardPlaylist <> nil) and pnlPlaylist.Visible then
  begin
    // Eight pixels of air between the picture and the list.
    PlaceMirrored(cardPlaylist, 8, 0, Logical(pnlPlaylist.ClientWidth) - 8, Logical(pnlPlaylist.ClientHeight));
    var ListW := Logical(cardPlaylist.Width);
    var ListH := Logical(cardPlaylist.Height);
    PlaceMirrored(lblPlaylistHeading, 18, 12, 130, 30); // room for Arabic descenders
    PlaceMirrored(btnClosePlaylist, ListW - 43, 14, TitleButtonWidth, TitleButtonHeight);
    PlaceMirrored(lstPlaylist, 8, 54, ListW - 28, Max(1, ListH - 118));
    var Foot := ListH - 46;
    PlaceMirrored(btnAddMedia, 14, Foot, 32, 32);
    PlaceMirrored(btnShuffle, ListW - 46, Foot, 32, 32);
    PlaceMirrored(btnRepeat, ListW - 84, Foot, 32, 32);
    PlaceMirrored(btnClearPlaylist, ListW - 122, Foot, 32, 32);
    PlaceMirrored(btnRemoveMedia, ListW - 160, Foot, 32, 32);
  end;

  if Assigned(cardAudioMode) and cardAudioMode.Visible then
  begin
    LayoutAudioCard;
  end;
  finally
    if DeferCount > 0 then
    begin
      // DeferWindowPos requires all HWNDs in a single HDWP to share the same parent.
      for var PIdx := 0 to DeferCount - 1 do
      begin
        var CurParent := Deferred[PIdx].Ctrl.Parent;
        if CurParent = nil then Continue;
        var AlreadyDone := False;
        for var K := 0 to PIdx - 1 do
          if Deferred[K].Ctrl.Parent = CurParent then
          begin
            AlreadyDone := True;
            Break;
          end;
        if AlreadyDone then Continue;
        var GroupCount := 0;
        for var K := PIdx to DeferCount - 1 do
          if Deferred[K].Ctrl.Parent = CurParent then Inc(GroupCount);
        DeferHandle := BeginDeferWindowPos(GroupCount);
        if DeferHandle <> 0 then
        begin
          for var K := PIdx to DeferCount - 1 do
            if Deferred[K].Ctrl.Parent = CurParent then
              DeferHandle := DeferWindowPos(DeferHandle, TWinControl(Deferred[K].Ctrl).Handle, 0,
                Deferred[K].X, Deferred[K].Y, Deferred[K].W, Deferred[K].H,
                SWP_NOZORDER or SWP_NOACTIVATE);
          if DeferHandle <> 0 then
            EndDeferWindowPos(DeferHandle);
        end;
      end;
      for var I := 0 to DeferCount - 1 do
        Deferred[I].Ctrl.SetBounds(Deferred[I].X, Deferred[I].Y, Deferred[I].W, Deferred[I].H);
    end;
  end;
end;

procedure TFrmMain.OnTopMenuItemClick(Sender: TObject);
var
  Btn: TModernVectorButton;
  Pt: TPoint;
  MnuIdx: Integer;
begin
  if not (Sender is TModernVectorButton) then Exit;
  Btn := TModernVectorButton(Sender);
  MnuIdx := Btn.Tag;
  if (MnuIdx >= 0) and (MnuIdx < MainMenu1.Items.Count) then
  begin
    if PlayerMenuJustClosed(MainMenu1.Items[MnuIdx]) then Exit;
    if MnuIdx = 2 then
    begin
      UpdateAudioTracksMenu(mnuAudioTrack);
      UpdateAudioDevicesMenu(mnuAudioDevice);
    end;
    if MnuIdx = 4 then UpdateSubtitleTracksMenu(mnuSubTrack);
    Pt := Btn.ClientToScreen(Point(0, Btn.Height + 2));
    if PlayerIsArabic then Inc(Pt.X, Btn.Width);
    ShowPlayerMenu(Self, MainMenu1.Items[MnuIdx], Pt, 0, nil, PlayerIsArabic);
  end;
end;

// With a menu open, the title under the pointer opens its own menu, once the
// pointer rests on it: sweeping over the titles does not open every menu passed.
procedure TFrmMain.OnTopMenuItemMouseEnter(Sender: TObject);
begin
  if (PlayerMenuWindow = nil) or not (Sender is TModernVectorButton) then Exit;
  FMenuUnder := TModernVectorButton(Sender);
  if FMenuSettle = nil then
  begin
    FMenuSettle := TTimer.Create(Self);
    FMenuSettle.Interval := 70;
    FMenuSettle.OnTimer := SwitchTopMenu;
  end;
  FMenuSettle.Enabled := False;
  FMenuSettle.Enabled := True;
end;

procedure TFrmMain.SwitchTopMenu(Sender: TObject);
begin
  FMenuSettle.Enabled := False;
  var Button := FMenuUnder;
  FMenuUnder := nil;
  if (Button = nil) or (PlayerMenuWindow = nil) or not Button.IsHovered then Exit;
  if Button = btnMenuIPTV then
  begin
    var LiveMenu := TPopupMenu(FindComponent('LiveTVQuickMenu'));
    if (LiveMenu = nil) or not PlayerMenuShows(LiveMenu.Items) then OnLiveTVMenu(Button);
  end
  else if not PlayerMenuShows(MainMenu1.Items[Button.Tag]) then OnTopMenuItemClick(Button);
end;

const SeekCoalesceMS = 700;

procedure TFrmMain.SeekTo(TimeMs: Int64);
var
  Duration: Int64;
begin
  if FPCMContinuity<>nil then
  begin ResumeOrdinaryFromPCM(TimeMs,FPCMContinuity.Snapshot.Paused);Exit;end;
  ClearDecodedFrame(False);
  Inc(FSeekSerial);
  FLocalRecordingFile := '';
  if (FMediaPlayer = nil) or (FCurrentMedia = nil) then Exit;
  if FIsFullscreen then TriggerFullscreenControls;
  Duration := libvlc_media_player_get_length(FMediaPlayer);
  TimeMs := Max(Int64(0), TimeMs);
  if Duration > 0 then TimeMs := Min(TimeMs, Duration - 1);
  FSeekHLSRetryUsed := False;
  FSeekHLSLastTime := -1;
  // Rapid seeks (clicks, wheel, keys) are coalesced: while the previous
  // set_time is still landing, only the newest target is kept and sent once it
  // lands (or after SeekCoalesceMS). LibVLC otherwise runs every queued seek in
  // turn, each one flushing and re-reading, so the picture lags far behind.
  var Busy := (FPendingSeek >= 0) and (FSeekLastSendAt > 0) and
    (GetTickCount64 - FSeekLastSendAt < SeekCoalesceMS) and
    not SeekLanded(libvlc_media_player_get_time(FMediaPlayer));
  FPendingSeek := TimeMs;
  FSeekRequestedAt := GetTickCount64;
  FSeekSentAt := 0;
  FSeekDeferred := False;
  if Assigned(libvlc_media_player_is_seekable) and
    (libvlc_media_player_is_seekable(FMediaPlayer) <> 0) then
  begin
    if Busy then FSeekDeferred := True
    else SendPendingSeek;
  end;
end;

function TFrmMain.SeekLanded(CurTime: Int64): Boolean;
begin
  Result := (FSeekSentTarget >= 0) and (CurTime >= 0) and (Abs(CurTime - FSeekSentTarget) < 1200);
end;

procedure TFrmMain.SendPendingSeek;
begin
  if (FMediaPlayer = nil) or (FPendingSeek < 0) then Exit;
  libvlc_media_player_set_time(FMediaPlayer, FPendingSeek);
  FSeekSentAt := GetTickCount64; FSeekLastSendAt := FSeekSentAt;
  FSeekSentTarget := FPendingSeek; FSeekDeferred := False;
end;

function TFrmMain.StoppedLocalLength: Int64;
begin
  Result := 0;
  if (FStoppedLengthMS <= 0) or (FMediaPlayer = nil) or (FCurrentMedia = nil) or
     (FStoppedFile = '') or (FStoppedFile <> FCurrentFile) or (FPCMContinuity <> nil) or
     (FTimeShiftSession <> nil) then Exit;
  if libvlc_media_player_get_state(FMediaPlayer) in [libvlc_Stopped, libvlc_NothingSpecial] then
    Result := FStoppedLengthMS;
end;

procedure TFrmMain.OnModernSeek(Sender: TObject; NewPosition: Single);
var
  Duration, TargetTime, PreviousTime: Int64;
  Pct: Integer;
begin
  if IsNan(NewPosition) or IsInfinite(NewPosition) then Exit;
  NewPosition := EnsureRange(NewPosition, Single(0), Single(1));
  var StoppedMS := StoppedLocalLength;
  if StoppedMS > 0 then
  begin
    // Stopped: the bar is off; a click does not restart the file.
    OnSeekBarLeave(nil);
    if Sender is TModernSeekBar then TModernSeekBar(Sender).Enabled := False;
    Exit;
  end;
  if FPCMContinuity<>nil then
  begin
    if (Sender is TModernSeekBar) and TModernSeekBar(Sender).IsDragging then Exit;
    var PCM:=FPCMContinuity.Snapshot;
    if PCM.DurationMS>0 then ResumeOrdinaryFromPCM(Round(PCM.DurationMS*NewPosition),PCM.Paused);
    Exit;
  end;
  if (FMediaPlayer = nil) or (FCurrentMedia = nil) then Exit;
  if FTimeShiftSession <> nil then
  begin
    if (Sender is TModernSeekBar) and TModernSeekBar(Sender).IsDragging then Exit;
    var Window := FTimeShiftSession.Snapshot;
    if Window.CanSeek and (Window.WindowMilliseconds > 0) then
      SeekLocalTimeShift(Window.WindowMilliseconds - Round(Window.WindowMilliseconds * NewPosition), False);
    Exit;
  end;
  Duration := libvlc_media_player_get_length(FMediaPlayer);
  if Duration > 0 then
  begin
    TargetTime := Round(Duration * NewPosition);
    Pct := Round(NewPosition * 100);
    if FPendingSeek>=0 then PreviousTime:=FPendingSeek
    else PreviousTime:=Max(Int64(0),libvlc_media_player_get_time(FMediaPlayer));
    if not FSeekGestureActive then FSeekGestureStart:=PreviousTime;
    PreviousTime:=FSeekGestureStart;
    var WasDragging:=FSeekGestureActive;
    FSeekGestureActive:=(Sender is TModernSeekBar) and TModernSeekBar(Sender).IsDragging;
    if not WasDragging then FDragSeekTarget:=-1;
    if FSeekGestureActive then
    begin
      // Local files follow the thumb while dragging (SeekTo coalesces, so the
      // picture tracks the newest position); network sources seek on release.
      if not FCurrentFile.Contains('://') and (FTimeShiftSession = nil) then
      begin SeekTo(TargetTime);FDragSeekTarget:=TargetTime;end;
      Exit;
    end;
    // Releasing where the drag already seeked: no second seek to the same point.
    if not (WasDragging and (FDragSeekTarget=TargetTime)) then SeekTo(TargetTime);
    FDragSeekTarget:=-1;
    ShowOSD(Format('%s%d s   %s   (%d%%)', [IfThen(TargetTime>=PreviousTime,'+',''),
      (TargetTime-PreviousTime) div 1000,FormatTime(TargetTime),Pct]));
  end
  else
    libvlc_media_player_set_position(FMediaPlayer, NewPosition);
end;



type
  TAudioDragCard = class(TModernCardPanel)
  protected
    procedure WndProc(var Message: TMessage); override;
  end;

procedure TAudioDragCard.WndProc(var Message: TMessage);
var
  Player: TCustomForm;
  Cursor: TPoint;
begin
  if Message.Msg = WM_LBUTTONDOWN then
  begin
    Player := GetParentForm(Self);
    if (Player is TFrmMain) and not TFrmMain(Player).FIsFullscreen and
       (Player.WindowState = wsNormal) and GetCursorPos(Cursor) then
    begin
      ReleaseCapture;
      SendMessage(Player.Handle, WM_NCLBUTTONDOWN, HTCAPTION,
        MakeLParam(Word(Cursor.X), Word(Cursor.Y)));
      Message.Result := 0;
      Exit;
    end;
  end;
  inherited;
end;

procedure TFrmMain.InitAudioModeUI;
begin
  cardAudioMode := TAudioDragCard.Create(Self);
  cardAudioMode.Name:='AudioModeCard';
  cardAudioMode.Parent := pnlVideoContainer;
  cardAudioMode.Width := 520;
  cardAudioMode.Height := 420;
  cardAudioMode.CornerRadius := 20;
  cardAudioMode.CardColor := DP_COLOR_SURFACE;
  cardAudioMode.BorderColor := DP_COLOR_BORDER;
  cardAudioMode.Visible := False;

  // Center Album Artwork Frame
  cardAlbumArt := TAudioDragCard.Create(cardAudioMode);
  cardAlbumArt.Parent := cardAudioMode;
  cardAlbumArt.Left := (cardAudioMode.Width - 170) div 2;
  cardAlbumArt.Top := 22;
  cardAlbumArt.Width := 170;
  cardAlbumArt.Height := 170;
  cardAlbumArt.CornerRadius := 16;
  cardAlbumArt.CardColor := DP_COLOR_ELEVATED;
  cardAlbumArt.BorderColor := DP_COLOR_BORDER;

  imgAlbumArt := TAlbumArtImage.Create(cardAlbumArt);
  imgAlbumArt.Parent := cardAlbumArt;
  imgAlbumArt.Align := alClient;
  imgAlbumArt.Proportional := True;
  imgAlbumArt.Stretch := True;
  imgAlbumArt.Center := True;

  // Title Label - with WordWrap and multi-line support
  lblAudioTitle := TOverflowHintLabel.Create(cardAudioMode);
  lblAudioTitle.Parent := cardAudioMode;
  lblAudioTitle.Left := 20;
  lblAudioTitle.Top := 204;
  lblAudioTitle.Width := cardAudioMode.Width - 40;
  lblAudioTitle.Height := 46;
  lblAudioTitle.Alignment := taCenter;
  lblAudioTitle.AutoSize := False;
  lblAudioTitle.WordWrap := False; // one line: a wrapped 2nd line was clipped over the artist
  lblAudioTitle.EllipsisPosition := epEndEllipsis;
  lblAudioTitle.Layout := tlCenter;
  lblAudioTitle.ShowAccelChar := False;
  lblAudioTitle.Font.Name := PlayerUIFont;
  lblAudioTitle.Font.Size := 13;
  lblAudioTitle.Font.Style := [fsBold];
  lblAudioTitle.Font.Color := clWhite;
  lblAudioTitle.Caption := 'Music Track';
  lblAudioTitle.Transparent := True;

  // Artist Label
  lblAudioArtist := TLabel.Create(cardAudioMode);
  lblAudioArtist.Parent := cardAudioMode;
  lblAudioArtist.Left := 20;
  lblAudioArtist.Top := 252;
  lblAudioArtist.Width := cardAudioMode.Width - 40;
  lblAudioArtist.Height := 28; // Cairo (Arabic UI font) needs more line height than Segoe UI
  lblAudioArtist.Alignment := taCenter;
  lblAudioArtist.AutoSize := False;
  lblAudioArtist.ShowAccelChar := False;
  lblAudioArtist.Font.Name := PlayerUIFont;
  lblAudioArtist.Font.Size := 11;
  lblAudioArtist.Font.Style := [fsBold];
  lblAudioArtist.Font.Color := DP_COLOR_ACCENT;
  lblAudioArtist.Caption := Translate('Audio Track');
  lblAudioArtist.Transparent := True;

  // Album Label
  lblAudioAlbum := TLabel.Create(cardAudioMode);
  lblAudioAlbum.Parent := cardAudioMode;
  lblAudioAlbum.Left := 20;
  lblAudioAlbum.Top := 280;
  lblAudioAlbum.Width := cardAudioMode.Width - 40;
  lblAudioAlbum.Height := 29;
  lblAudioAlbum.Alignment := taCenter;
  lblAudioAlbum.AutoSize := False;
  lblAudioAlbum.ShowAccelChar := False;
  lblAudioAlbum.Font.Name := PlayerUIFont;
  lblAudioAlbum.Font.Size := 10;
  lblAudioAlbum.Font.Color := clMedGray;
  lblAudioAlbum.Caption := Translate('Music Collection');
  lblAudioAlbum.Transparent := True;

  // Modern Audio Spectrum Visualizer
  pbVisualizer := TPaintBox.Create(cardAudioMode);
  pbVisualizer.Parent := cardAudioMode;
  pbVisualizer.Left := 24;
  pbVisualizer.Top := 310;
  pbVisualizer.Width := cardAudioMode.Width - 48;
  pbVisualizer.Height := 74;
  pbVisualizer.OnPaint := OnVisualizerPaint;
end;

function AlbumArtRoundPath(X, Y, W, H, R: Single): TGPGraphicsPath;
begin
  Result := TGPGraphicsPath.Create;
  Result.AddArc(X, Y, R * 2, R * 2, 180, 90);
  Result.AddArc(X + W - R * 2, Y, R * 2, R * 2, 270, 90);
  Result.AddArc(X + W - R * 2, Y + H - R * 2, R * 2, R * 2, 0, 90);
  Result.AddArc(X, Y + H - R * 2, R * 2, R * 2, 90, 90);
  Result.CloseFigure;
end;

procedure TFrmMain.RoundAlbumArt(Src: TGraphic);
// Cover drawn with anti-aliased rounded corners (radius of the card) on the card colour.
var
  Bmp, Tmp: TBitmap;
  G: TGPGraphics;
begin
  var Size := MulDiv(170, CurrentPPI, 96); // master size; the image scales down with the card
  Tmp := TBitmap.Create;
  Bmp := TBitmap.Create;
  try
    Tmp.SetSize(Src.Width, Src.Height);
    Tmp.PixelFormat := pf24bit;
    Tmp.Canvas.Draw(0, 0, Src);
    Bmp.SetSize(Size, Size);
    Bmp.PixelFormat := pf32bit;
    Bmp.Canvas.Brush.Color := DP_COLOR_SURFACE;
    Bmp.Canvas.FillRect(Rect(0, 0, Size, Size));
    G := TGPGraphics.Create(Bmp.Canvas.Handle);
    var Img := TGPBitmap.Create(Tmp.Handle, Tmp.Palette);
    var Br := TGPTextureBrush.Create(Img, WrapModeClamp);
    var P := AlbumArtRoundPath(0, 0, Size, Size, 16);
    try
      G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
      G.SetPixelOffsetMode(PixelOffsetModeHighQuality);
      var Sc := Max(Size / Tmp.Width, Size / Tmp.Height);
      Br.TranslateTransform((Size - Tmp.Width * Sc) / 2, (Size - Tmp.Height * Sc) / 2);
      Br.ScaleTransform(Sc, Sc);
      G.FillPath(Br, P);
    finally P.Free; Br.Free; Img.Free; G.Free; end;
    imgAlbumArt.Picture.Assign(Bmp);
  finally
    Bmp.Free; Tmp.Free;
  end;
end;

procedure TFrmMain.RenderVectorMusicArt;
// No cover: a soft rounded card in the palette with a single music note.
var
  Bmp: TBitmap;
  G: TGPGraphics;
begin
  var Size := MulDiv(170, CurrentPPI, 96); // master size; the image scales down with the card
  Bmp := TBitmap.Create;
  try
    Bmp.SetSize(Size, Size);
    Bmp.PixelFormat := pf32bit;
    Bmp.Canvas.Brush.Color := DP_COLOR_SURFACE;
    Bmp.Canvas.FillRect(Rect(0, 0, Size, Size));
    G := TGPGraphics.Create(Bmp.Canvas.Handle);
    try
      G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
      G.SetPixelOffsetMode(PixelOffsetModeHighQuality);
      var C := DP_COLOR_TEXT; // see-through glass tile, like the round glass buttons
      var P := AlbumArtRoundPath(0, 0, Size, Size, 16);
      var Br := TGPSolidBrush.Create(MakeColor(20, GetRValue(C), GetGValue(C), GetBValue(C)));
      try G.FillPath(Br, P); finally Br.Free; P.Free; end;
      // music note, muted text colour
      var M := DP_COLOR_MUTED;
      var NC := MakeColor(200, GetRValue(M), GetGValue(M), GetBValue(M));
      PaintMusicNote(G, 0, 0, Size, NC);
    finally
      G.Free;
    end;
    imgAlbumArt.Picture.Assign(Bmp);
  finally
    Bmp.Free;
  end;
end;

procedure TFrmMain.VisualizerTick(Sender: TObject);
var Level: Single;
begin
  if not FIsAudioOnly or not Assigned(cardAudioMode) or not cardAudioMode.Visible then Exit;
  Level := 0;
  if (FMediaPlayer <> nil) and (libvlc_media_player_is_playing(FMediaPlayer) = 1) and
     (libvlc_audio_get_mute(FMediaPlayer) <> 1) then
  begin
    if FAudioMeter = nil then FAudioMeter := TProcessAudioMeter.Create;
    Level := FAudioMeter.Sample;
  end;
  FSignalLevel := Level;
  if (FMediaPlayer<>nil) and (libvlc_media_player_is_playing(FMediaPlayer)=1) then
  begin
    for var I := 0 to High(FVisualLevels) - 1 do FVisualLevels[I] := FVisualLevels[I + 1];
    FVisualLevels[High(FVisualLevels)] := Level;
  end
  else
    for var I:=0 to High(FVisualLevels) do
    begin
      FVisualLevels[I]:=FVisualLevels[I]*0.86;
      if FVisualLevels[I]<0.0001 then FVisualLevels[I]:=0;
    end;
  pbVisualizer.Invalidate;
end;

procedure TFrmMain.OnVisualizerPaint(Sender: TObject);
var
  G: TGPGraphics;
  Brush: TGPSolidBrush;
  I, BarCount, BarW, Gap, TotalW, StartX, BaseY: Integer;
  BarH, MaxH: Single;
  Alpha, RCol, GCol, BCol: Byte;
  D, TopY: Single;
  Path: TGPGraphicsPath;
begin
  if pbVisualizer = nil then Exit;
  G := TGPGraphics.Create(pbVisualizer.Canvas.Handle);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);

    BarCount := 22;
    var Step := Max(4, Min(15, pbVisualizer.Width div BarCount));
    BarW := Step * 2 div 3;
    Gap := Step - BarW;
    TotalW := BarCount * (BarW + Gap) - Gap;
    StartX := (pbVisualizer.Width - TotalW) div 2;
    BaseY := pbVisualizer.Height - 6;
    MaxH := pbVisualizer.Height - 12;

    for I := 0 to BarCount - 1 do
    begin
      BarH := 4.0 + Sqrt(FVisualLevels[I]) * (MaxH - 4.0);

      Alpha := Round(180 + 75 * (I / BarCount));
      RCol := Round(0 + 90 * (I / BarCount));
      GCol := Round(162 - 40 * (I / BarCount));
      BCol := 245;
      if DP_COLOR_ACCENT <> TColor($00FFCD60) then
      begin
        var Accent := ColorToRGB(DP_COLOR_ACCENT);
        RCol := GetRValue(Accent); GCol := GetGValue(Accent); BCol := GetBValue(Accent);
      end;

      Brush := TGPSolidBrush.Create(MakeColor(Alpha, RCol, GCol, BCol));
      try
        Path := TGPGraphicsPath.Create;
        try
          D := BarW;
          TopY := BaseY - BarH;
          Path.AddArc(StartX + I * (BarW + Gap), TopY, D, D, 180, 180);
          Path.AddLine(StartX + I * (BarW + Gap) + BarW, TopY + D / 2, StartX + I * (BarW + Gap) + BarW, BaseY);
          Path.AddLine(StartX + I * (BarW + Gap) + BarW, BaseY, StartX + I * (BarW + Gap), BaseY);
          Path.CloseFigure;
          G.FillPath(Brush, Path);
        finally
          Path.Free;
        end;
      finally
        Brush.Free;
      end;
    end;
  finally
    G.Free;
  end;
end;

// The audio card follows the space it is given: full column, smaller cover,
// no spectrum, and on a short window one strip with the cover beside the text.
procedure TFrmMain.LayoutAudioCard;
  function S(Value: Integer): Integer;
  begin Result := MulDiv(Value, CurrentPPI, 96); end;
begin
  if not Assigned(cardAudioMode) or not Assigned(pbVisualizer) then Exit;
  UpdateAudioStage;
  var AvailW := pnlVideoContainer.ClientWidth;
  var AvailH := pnlVideoContainer.ClientHeight;
  var W := Min(S(520), Max(S(260), AvailW - S(32)));
  var Room := AvailH - S(16);
  var Lyric := (lblAudioLyric <> nil) and FLyricsWanted and (Length(FLyrics) > 0);
  var Strip := Room < S(250);
  var H: Integer;
  if Strip then
  begin
    H := Max(S(56), Min(S(132), Room));
    W := Max(S(260), Min(S(640), AvailW - S(16)));
  end
  else H := Min(S(420), Room);
  cardAudioMode.SetBounds(Max(0, (AvailW - W) div 2), Max(S(4), (AvailH - H) div 2), W, H);
  // The large radii turn a short strip into a pill: tighten them with the card.
  if Strip then
  begin cardAudioMode.CornerRadius := 8; cardAlbumArt.CornerRadius := 6; end
  else
  begin cardAudioMode.CornerRadius := 20; cardAlbumArt.CornerRadius := 16; end;

  var Align := taCenter;
  if Strip then
    if PlayerIsArabic then Align := taRightJustify else Align := taLeftJustify;
  lblAudioTitle.Alignment := Align;
  lblAudioArtist.Alignment := Align;
  if lblAudioLyric <> nil then lblAudioLyric.Alignment := Align;

  if Strip then
  begin
    // cover | names | moving bars (mirrored for Arabic)
    var Pad := S(8);
    var Art := H - Pad * 2;
    var Bars := Max(S(72), Min(S(170), W div 4));
    var TextW := W - Art - Bars - Pad * 6;
    var ArtX := Pad;
    var TextX := Art + Pad * 3;
    var BarsX := W - Bars - Pad * 2;
    if PlayerIsArabic then
    begin ArtX := W - Art - Pad; BarsX := Pad * 2; TextX := Bars + Pad * 3; end;
    cardAlbumArt.SetBounds(ArtX, Pad, Art, Art);
    var TitleH := S(34);
    var ArtistH := S(28);
    if H < S(70) then
    begin TitleH := S(28); ArtistH := S(22); end;
    var Top := Max(0, (H - TitleH - ArtistH) div 2);
    lblAudioTitle.SetBounds(TextX, Top, TextW, TitleH);
    lblAudioArtist.SetBounds(TextX, Top + TitleH, TextW, ArtistH);
    lblAudioArtist.Visible := not Lyric;
    if lblAudioLyric <> nil then
    begin
      lblAudioLyric.SetBounds(TextX, Top + TitleH, TextW, ArtistH);
      lblAudioLyric.Visible := Lyric;
    end;
    lblAudioAlbum.Visible := False;
    pbVisualizer.SetBounds(BarsX, Pad, Bars, H - Pad * 2);
    pbVisualizer.Visible := True;
    Exit;
  end;

  var ShowAlbum := H >= S(290);
  var Roomy := H >= S(360);
  var Text := S(76);
  if ShowAlbum then Text := S(105);
  var Extra := S(56);
  if Roomy then Extra := S(97);
  var Art := Max(S(56), Min(S(170), H - S(34) - Text - Extra));
  cardAlbumArt.SetBounds((W - Art) div 2, S(22), Art, Art);
  var Y := S(22) + Art + S(12);
  lblAudioTitle.SetBounds(S(20), Y, W - S(40), S(46));
  lblAudioArtist.SetBounds(S(20), Y + S(48), W - S(40), S(28));
  lblAudioArtist.Visible := True;
  lblAudioAlbum.SetBounds(S(20), Y + S(76), W - S(40), S(29));
  lblAudioAlbum.Visible := ShowAlbum;
  Y := Y + Text + S(2);
  if lblAudioLyric <> nil then
  begin
    lblAudioLyric.SetBounds(S(20), Y, W - S(40), S(28));
    lblAudioLyric.Visible := Lyric;
  end;
  if Lyric then Inc(Y, S(34)) else if Roomy then Inc(Y, S(12));
  var Bottom := S(10);
  if Roomy and not Lyric then Bottom := S(36);
  pbVisualizer.SetBounds(S(20), Y, W - S(40), Max(0, H - Y - Bottom));
  pbVisualizer.Visible := pbVisualizer.Height >= S(14);
end;

procedure TFrmMain.SwitchToAudioMode(const AFilePath: string);
var
  Title, Artist, Album, ArtPath, Dir: string;
  P: PAnsiChar;
  ArtLoaded: Boolean;
begin
  var Entering := not FIsAudioOnly;
  FIsAudioOnly := True;
  if not Assigned(cardAudioMode) then Exit;

  Title := '';
  Artist := '';
  Album := '';
  ArtPath := '';

  if (FCurrentMedia <> nil) and Assigned(libvlc_media_get_meta) then
  begin
    Title := LibVLCNetworkSafeTitle(LibVLCMetadataText(FCurrentMedia, Ord(libvlc_meta_Title)), AFilePath);
    Artist := LibVLCMetadataText(FCurrentMedia, Ord(libvlc_meta_Artist));
    Album := LibVLCMetadataText(FCurrentMedia, Ord(libvlc_meta_Album));
    ArtPath := LibVLCMetadataText(FCurrentMedia, Ord(libvlc_meta_ArtworkURL));
  end;

  if FPlatformMedia.Title <> '' then Title := FPlatformMedia.Title;
  if Title = '' then Title := ChangeFileExt(ExtractFileName(AFilePath), '');
  var LowTitle := LowerCase(Title);
  if LowTitle.EndsWith('.mp3') or LowTitle.EndsWith('.flac') or LowTitle.EndsWith('.wav') or
     LowTitle.EndsWith('.m4a') or LowTitle.EndsWith('.aac') or LowTitle.EndsWith('.ogg') then
    Title := ChangeFileExt(Title, '');
  if Artist = '' then Artist := Translate('Audio Track');
  if Album = '' then Album := Translate('Music Collection');

  lblAudioTitle.Font.Color := DP_COLOR_TEXT; // was fixed white: invisible on the light theme card
  lblAudioTitle.Caption := Title;
  lblAudioTitle.Hint := Title;
  lblAudioTitle.ShowHint := True;
  lblAudioArtist.Caption := Artist;
  lblAudioAlbum.Caption := Album;

  ArtLoaded := False;
  if StartsText('file:///',ArtPath) then
  begin
    ArtPath := StringReplace(Copy(ArtPath, 9, MaxInt), '/', '\', [rfReplaceAll]);
    if StartsStr('\',ArtPath) then ArtPath:='\'+ArtPath;
  end
  else if StartsText('file://',ArtPath) then
    ArtPath := '\\'+StringReplace(Copy(ArtPath, 8, MaxInt), '/', '\', [rfReplaceAll]);
  // Native metadata can supply a remote artwork URL. Never probe/load that
  // path synchronously; the vector artwork remains available immediately.
  if ArtPath.Contains('://') or MediaPathNeedsBackgroundIO(ArtPath) then ArtPath:='';
  // LibVLC reports covers embedded in the file as attachment://: read them ourselves.
  if ((ArtPath = '') or not FileExists(ArtPath)) and not AFilePath.Contains('://') and
    not MediaPathNeedsBackgroundIO(AFilePath) then ArtPath := ExtractEmbeddedArt(AFilePath);

  if (ArtPath <> '') and FileExists(ArtPath) then
  begin
    try
      imgAlbumArt.Picture.LoadFromFile(ArtPath);
      RoundAlbumArt(imgAlbumArt.Picture.Graphic);
      ArtLoaded := True;
    except
    end;
  end;

  if not ArtLoaded and not AFilePath.Contains('://') and
    not MediaPathNeedsBackgroundIO(AFilePath) then
  begin
    Dir := ExtractFilePath(AFilePath);
    if FileExists(Dir + 'cover.jpg') then ArtPath := Dir + 'cover.jpg'
    else if FileExists(Dir + 'folder.jpg') then ArtPath := Dir + 'folder.jpg'
    else if FileExists(Dir + 'album.jpg') then ArtPath := Dir + 'album.jpg'
    else if FileExists(Dir + 'cover.png') then ArtPath := Dir + 'cover.png'
    else if FileExists(Dir + 'front.jpg') then ArtPath := Dir + 'front.jpg';

    if (ArtPath <> '') and FileExists(ArtPath) then
    begin
      try
        imgAlbumArt.Picture.LoadFromFile(ArtPath);
        RoundAlbumArt(imgAlbumArt.Picture.Graphic);
        ArtLoaded := True;
      except
      end;
    end;
  end;

  if ArtLoaded then FCoverFile := ArtPath else FCoverFile := '';
  if not ArtLoaded then
    RenderVectorMusicArt;

  pnlVideo.Visible := False;
  cardAudioMode.Visible := True;
  cardAudioMode.BringToFront;
  ApplyAudioChrome;

  // Only on entering: the next song must not blow a small window back up.
  if Entering and (WindowState = wsNormal) and not FIsFullscreen then
  begin
    if FOldVideoWidth = 0 then
    begin
      FOldVideoWidth := Width;
      FOldVideoHeight := Height;
    end;
    if Width < 740 then Width := 740;
    if Height < 580 then Height := 580;
  end;

  RepositionModernControls;
  UpdateAudioStage;
end;

procedure TFrmMain.SwitchToVideoMode;
begin
  if not FIsAudioOnly then Exit;
  FIsAudioOnly := False;
  if Assigned(cardAudioMode) then
    cardAudioMode.Visible := False;
  UpdateAudioStage;
  ApplyAudioChrome;
  if not FFloatingPlayback then
  begin
    Constraints.MinWidth := MulDiv(660, CurrentPPI, 96);
    Constraints.MinHeight := MulDiv(380, CurrentPPI, 96);
  end;

  pnlVideo.Visible := True;
  pnlVideo.BringToFront;

  if (WindowState = wsNormal) and not FIsFullscreen and (FOldVideoWidth > 0) then
    SetBounds(Left, Top, FOldVideoWidth, FOldVideoHeight);
  FOldVideoWidth := 0;
  FOldVideoHeight := 0;

  RepositionModernControls;
end;

procedure TFrmMain.WMCommand(var Msg: TWMCommand);
begin
  if Msg.NotifyCode = THBN_CLICKED then
  begin
    case Msg.ItemID of
      CMD_THUMB_PREV:       mnuPreviousClick(nil);
      CMD_THUMB_REWIND:     mnuJumpBackClick(nil);
      CMD_THUMB_STOP:       mnuStopClick(nil);
      CMD_THUMB_PLAYPAUSE:  mnuPlayPauseClick(nil);
      CMD_THUMB_FORWARD:    mnuJumpFwdClick(nil);
      CMD_THUMB_NEXT:       mnuNextClick(nil);
      CMD_THUMB_FULLSCREEN: mnuFullscreenClick(nil);
    end;
    Msg.Result := 0;
    Exit;
  end;
  inherited;
end;

procedure TFrmMain.DefaultHandler(var Message);
begin
  if (FWMTaskbarCreated <> 0) and (TMessage(Message).Msg = FWMTaskbarCreated) then
  begin
    if Assigned(FTaskbarMgr) then
      FTaskbarMgr.InitButtons(Handle);
    TMessage(Message).Result := 0;
    Exit;
  end;
  inherited DefaultHandler(Message);
end;

procedure TFrmMain.OnModernVolumeChange(Sender: TObject; NewVolume: Integer);
begin
  if FPCMContinuity<>nil then NewVolume:=EnsureRange(NewVolume,0,100);
  FVolumeTouched := GetTickCount;
  if Assigned(modernVolumeSlider) then modernVolumeSlider.Muted := False;
  if Assigned(lblVolPctDisplay) then
  begin
    lblVolPctDisplay.Caption := Format('%d%%', [NewVolume]);
    if NewVolume > 100 then
      lblVolPctDisplay.Font.Color := RGB($E7, $4C, $3C)
    else
      lblVolPctDisplay.Font.Color := DP_COLOR_MUTED;
  end;
  if Assigned(btnMute) then
  begin
    if NewVolume = 0 then
    begin
      btnMute.IconKind := ikMute;
      btnMute.IsActive := True;
    end
    else
    begin
      btnMute.IconKind := ikVolume;
      btnMute.IsActive := False;
    end;
  end;
  if FPCMContinuity<>nil then
  begin
    FPendingVolume:=NewVolume;FMuted:=False;FPCMContinuity.SetVolume(NewVolume);
    if modernVolumeSlider.Volume<>NewVolume then modernVolumeSlider.Volume:=NewVolume;
    ShowOSD(Format('Volume: %d%%',[NewVolume]));Exit;
  end;
  if FMediaPlayer = nil then Exit;
  try
    FPendingVolume := NewVolume;
    if (NewVolume > 0) and FMuted then begin FMuted := False; MuteOwnAudioNow(False); end;
    libvlc_audio_set_volume(FMediaPlayer, NewVolume);
    if NewVolume > 0 then libvlc_audio_set_mute(FMediaPlayer, 0);
    ShowOSD(Format('Volume: %d%%', [NewVolume]));
  except
  end;
end;

procedure TFrmMain.OnModernPlayClick(Sender: TObject);
begin
  mnuPlayPauseClick(Sender);
end;

procedure TFrmMain.OnModernMuteClick(Sender: TObject);
begin
  FMuted := not FMuted;
  FVolumeTouched := GetTickCount;
  if Assigned(modernVolumeSlider) then modernVolumeSlider.Muted := FMuted;
  if Assigned(btnMute) then
  begin
    btnMute.IsActive := FMuted;
    if FMuted then
      btnMute.IconKind := ikMute
    else
      btnMute.IconKind := ikVolume;
    btnMute.Invalidate;
  end;
  if Assigned(lblVolPctDisplay) then
  begin
    if FMuted then
      lblVolPctDisplay.Caption := 'MUTE'
    else
      lblVolPctDisplay.Caption := Format('%d%%', [modernVolumeSlider.Volume]);
  end;
  if FMuted then
    ShowOSD('Muted')
  else
    ShowOSD('Unmuted');

  if FPCMContinuity<>nil then
  begin
    if FMuted then FPCMContinuity.SetVolume(0) else FPCMContinuity.SetVolume(FPendingVolume);
    Exit;
  end;
  if FMediaPlayer <> nil then
  begin
    try
      MuteOwnAudioNow(FMuted);
      libvlc_audio_set_mute(FMediaPlayer, Ord(FMuted));
    except
    end;
  end;
end;

procedure TFrmMain.OpenCommandPaletteClick(Sender: TObject);
begin
  OpenCommandPalette;
end;

procedure TFrmMain.OpenCommandPalette;
var
  IPTV: TMenuItem;
  IsLiveStream: Boolean;
begin
  ClosePlayerMenus;
  IPTV := TMenuItem.Create(nil);
  try
    IPTV.Name := 'mnuPaletteIPTV';
    IPTV.Caption := 'Live TV && IPTV';
    IPTV.OnClick := mnuIPTVClick;
    IsLiveStream := (FMediaPlayer <> nil) and
      OnAir(libvlc_media_player_get_time(FMediaPlayer), libvlc_media_player_get_length(FMediaPlayer));
    if IsLiveStream then
      ShowCommandPalette(Self, [IPTV, mnuViewPlaylist, mnuNext, mnuPrevious, mnuRecord,
        mnuFullscreen, mnuAspect, mnuAudioDelayPlus, mnuAudioDelayMinus, mnuPreferences, mnuOpenFile],
        [mnuMedia, mnuPlayback, mnuAudio, mnuVideo, mnuSubtitle, mnuTools, mnuView, mnuHelp])
    else if FCurrentMedia <> nil then
      ShowCommandPalette(Self, [mnuJumpTime, mnuJumpFwd, mnuJumpBack, mnuAddSub,
        mnuSubDelayPlus, mnuSubDelayMinus, mnuAudioDelayPlus, mnuAudioDelayMinus,
        mnuSpeed, mnuAspect, mnuFullscreen, mnuSnapshot, mnuViewPlaylist, mnuPreferences, IPTV],
        [mnuMedia, mnuPlayback, mnuAudio, mnuVideo, mnuSubtitle, mnuTools, mnuView, mnuHelp])
    else
      ShowCommandPalette(Self, [mnuOpenFile, mnuOpenURL, mnuRecentMedia, IPTV,
        mnuPreferences, mnuEffects],
        [mnuMedia, mnuPlayback, mnuAudio, mnuVideo, mnuSubtitle, mnuTools, mnuView, mnuHelp]);
  finally
    IPTV.Free;
  end;
end;

procedure TFrmMain.OnModernSpeedClick(Sender: TObject);
begin
  if Assigned(FSpeedFlyout) and FSpeedFlyout.Visible then
  begin
    FSpeedFlyout.Dismiss;
    Exit;
  end;
  if FSpeedFlyout = nil then
  begin
    FSpeedFlyout := TPlayerFlyout.Create(Self);
    FSpeedEvents := TApplicationEvents.Create(Self);
    FSpeedEvents.OnMessage := SpeedFlyoutMessage;
    FSpeedSlider := TPlayerSlider.Create(FSpeedFlyout);
    FSpeedSlider.Parent := FSpeedFlyout;
    FSpeedSlider.Max := High(DockSpeedRates);
    FSpeedSlider.TabStop := False;
    FSpeedSlider.OnMouseUp := CommitDockSpeed;
    for var I := 0 to High(DockSpeedRates) do
    begin
      var Tick := TLabel.Create(FSpeedFlyout);
      Tick.Parent := FSpeedFlyout;
      Tick.AutoSize := False;
      Tick.Alignment := taCenter;
      Tick.Font.Size := 8;
      Tick.Caption := Format('%gx', [DockSpeedRates[I] / 100.0]);
      Tick.Tag := I;
    end;
  end;
  FSpeedFlyout.Color := DP_COLOR_SURFACE;
  var Anchor := btnSpeed.ClientToScreen(Point(0, 0));
  var TargetMonitor := Screen.MonitorFromPoint(Anchor);
  var Area := TargetMonitor.WorkareaRect;
  if FIsFullscreen then Area := TargetMonitor.BoundsRect;
  var Gap := MulDiv(4, CurrentPPI, 96);
  var Padding := MulDiv(8, CurrentPPI, 96);
  var ButtonWidth := Min(MulDiv(30, CurrentPPI, 96),
    (Area.Width - Padding * 2 + Gap) div Length(DockSpeedRates) - Gap);
  var ButtonHeight := MulDiv(22, CurrentPPI, 96);
  var Width := Padding * 2 + Length(DockSpeedRates) * ButtonWidth + High(DockSpeedRates) * Gap;
  var Height := ButtonHeight + Padding * 2 + MulDiv(19, CurrentPPI, 96);
  var X := EnsureRange(Anchor.X + btnSpeed.Width div 2 - Width div 2, Area.Left, Area.Right - Width);
  var Y := Anchor.Y + btnSpeed.Height + Gap;
  if Y + Height > Area.Bottom then Y := Anchor.Y - Height - Gap;
  var CurrentRate: Single := 1;
  if FMediaPlayer <> nil then CurrentRate := libvlc_media_player_get_rate(FMediaPlayer);
  var Nearest := 0;
  for var I := 1 to High(DockSpeedRates) do
    if Abs(DockSpeedRates[I] / 100.0 - CurrentRate) <
       Abs(DockSpeedRates[Nearest] / 100.0 - CurrentRate) then Nearest := I;
  FSpeedSlider.Enabled := FCurrentMedia <> nil;
  FSpeedSlider.OnChange := nil;
  FSpeedSlider.Position := Nearest;
  FSpeedSlider.OnChange := SelectDockSpeed;
  var Edge := Padding + ButtonWidth div 2;
  var TrackPadding := MulDiv(10, CurrentPPI, 96);
  FSpeedSlider.SetBounds(Edge - TrackPadding, Padding, Width - 2 * (Edge - TrackPadding), ButtonHeight);
  for var I := 0 to FSpeedFlyout.ControlCount - 1 do
  begin
    var Control := FSpeedFlyout.Controls[I];
    if not (Control is TLabel) then Continue;
    var Tick := TLabel(Control);
    Tick.SetBounds(Padding + Tick.Tag * (ButtonWidth + Gap), Padding + ButtonHeight,
      ButtonWidth, MulDiv(19, CurrentPPI, 96));
    Tick.Font.Color := DP_COLOR_TEXT;
  end;
  FSpeedFlyout.Present(Rect(X, Max(Y, Area.Top), X + Width, Max(Y, Area.Top) + Height));
end;

procedure TFrmMain.SpeedFlyoutMessage(var Msg: TMsg; var Handled: Boolean);
begin
  if not Assigned(FSpeedFlyout) or not FSpeedFlyout.Visible then Exit;
  if (Msg.message = WM_KEYDOWN) and (Msg.wParam = VK_ESCAPE) then
  begin
    FSpeedFlyout.Dismiss;
    Handled := True;
    Exit;
  end;
  if (Msg.message <> WM_LBUTTONDOWN) and (Msg.message <> WM_RBUTTONDOWN) and
     (Msg.message <> WM_MBUTTONDOWN) and
     (Msg.message <> WM_NCLBUTTONDOWN) then Exit;
  var P := btnSpeed.ScreenToClient(Msg.pt);
  if PtInRect(btnSpeed.ClientRect, P) or PtInRect(FSpeedFlyout.BoundsRect, Msg.pt) then Exit;
  FSpeedFlyout.Dismiss;
end;

procedure TFrmMain.SelectDockSpeed(Sender: TObject);
begin
  if GetCapture = FSpeedSlider.Handle then Exit;
  ApplyPlaybackRate(DockSpeedRates[FSpeedSlider.Position] / 100.0);
end;

procedure TFrmMain.CommitDockSpeed(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
    ApplyPlaybackRate(DockSpeedRates[FSpeedSlider.Position] / 100.0);
end;

procedure TFrmMain.ApplyPlaybackRate(Rate: Single);
begin
  if LeavePCMForAction(procedure begin ApplyPlaybackRate(Rate);end) then Exit;
  if (FMediaPlayer = nil) or (Abs(libvlc_media_player_get_rate(FMediaPlayer) - Rate) < 0.001) then Exit;
  if libvlc_media_player_set_rate(FMediaPlayer, Rate) <> 0 then Exit;
  // Rate is a Single: %g on its widened Double printed 1.30000007152557 (OSD and badge). Show 2 decimals.
  if Assigned(btnSpeed) then btnSpeed.BadgeText := Format('%gx', [Round(Rate * 100) / 100.0]);
  ShowOSD(Format('Speed: %gx', [Round(Rate * 100) / 100.0]));
end;

// The picture has the same curve as the control bar and the list beside it;
// full screen and the small floating player use the whole window.
procedure TFrmMain.UpdatePictureFrame;
begin
  if not Assigned(pnlVideoContainer) or not pnlVideoContainer.HandleAllocated then Exit;
  var Wanted: TSize;
  Wanted.cx := 0; Wanted.cy := 0;
  if not FIsFullscreen and not FFloatingPlayback then
  begin Wanted.cx := pnlVideoContainer.Width; Wanted.cy := pnlVideoContainer.Height; end;
  if (Wanted.cx = FPictureSize.cx) and (Wanted.cy = FPictureSize.cy) then Exit;
  FPictureSize := Wanted;
  var Shape: HRGN := 0;
  if Wanted.cx > 0 then
    Shape := PictureRegion(Wanted.cx, Wanted.cy, MulDiv(PictureRadius, CurrentPPI, 96));
  SetWindowRgn(pnlVideoContainer.Handle, Shape, True); // owned by Windows from here
  if Assigned(FAudioStage) then FAudioStage.Rounded := Shape <> 0;
end;

// The film makes room for the list. It takes its new size once, under a still
// picture; resizing the video output for every step made both stutter.
procedure TFrmMain.SetPlaylistVisible(Visible, Animate: Boolean);

  function Inside(const R: TRect; const Corner: TPoint): TRect;
  begin
    Result := R;
    if not R.IsEmpty then Result.Offset(-Corner.X, -Corner.Y);
  end;

  function PlaceOf(Control: TWinControl): TRect;
  begin
    Result := TRect.Create(Control.ClientToScreen(Point(0, 0)), Control.ClientToScreen(Point(Control.Width, Control.Height)));
  end;

begin
  FPlaylistTarget := Visible;
  mnuViewPlaylist.Checked := Visible;
  popPlaylist.Checked := Visible;
  btnPlaylistToggle.IsActive := Visible;
  // Pressed again on the way: the list turns where it is.
  if Animate and not FIsFullscreen and (FPlaylistShift <> nil) and FPlaylistShift.Turn(pnlPlaylist.Visible = Visible) then
  begin
    FPlaylistTimer.Interval := 15;
    Exit;
  end;
  if FPlaylistTimer <> nil then EndPlaylistShift;
  var Moving := Animate and not FIsFullscreen and (pnlPlaylist.Visible <> Visible) and Showing and
    not IsIconic(Handle) and ScreenMotionAllowed;
  var Area := PlaceOf(pnlRoot);
  var FilmFrom := TRect.Empty;
  var PaneFrom := pnlVideoContainer.BoundsRect;
  var Still := not FIsAudioOnly and (FSplashBitmap <> nil) and ((FMediaPlayer = nil) or
    not (libvlc_media_player_get_state(FMediaPlayer) in [libvlc_Opening, libvlc_Buffering, libvlc_Playing, libvlc_Paused]));
  if Moving then
  begin
    if FPlaylistShift = nil then FPlaylistShift := TShiftMotion.Create;
    FilmFrom := Inside(PictureOnScreen(PlaceOf(pnlVideo)), Area.TopLeft);
    // The film is only on the screen itself; everything else can be asked for.
    if FilmFrom.IsEmpty then Moving := FPlaylistShift.Cover(Area, pnlRoot.Handle)
    else Moving := FPlaylistShift.Cover(Area);
  end;
  pnlPlaylist.Visible := Visible;
  RepositionModernControls;
  if not Moving then Exit;

  UpdateWindow(Handle);
  FPlaylistShift.Take(pnlRoot.Handle, 0, 0, Area.Width, Area.Height);
  var FilmTo := Inside(PictureOnScreen(PlaceOf(pnlVideo)), Area.TopLeft);
  var PaneTo := pnlVideoContainer.BoundsRect;
  var List := pnlPlaylist.BoundsRect;
  var Back: TColor := pnlRoot.Color;
  var Curve := MulDiv(PictureRadius, CurrentPPI, 96);
  var Shift := FPlaylistShift;
  var Fine := True;
  // The picture of the idle player, once in its larger size.
  var SizeFrom: Single := 1; var SizeTo: Single := 1; var Largest: Single := 1;
  var Idle: HDC := 0;
  var IdleWidth := 0; var IdleHeight := 0;
  if Still then
  begin
    SizeFrom := Max(PaneFrom.Width / FSplashBitmap.GetWidth, PaneFrom.Height / FSplashBitmap.GetHeight);
    SizeTo := Max(PaneTo.Width / FSplashBitmap.GetWidth, PaneTo.Height / FSplashBitmap.GetHeight);
    Largest := Max(SizeFrom, SizeTo);
    IdleWidth := Ceil(FSplashBitmap.GetWidth * Largest);
    IdleHeight := Ceil(FSplashBitmap.GetHeight * Largest);
    if FShiftPicture = nil then FShiftPicture := Vcl.Graphics.TBitmap.Create;
    FShiftPicture.PixelFormat := pf32bit;
    FShiftPicture.SetSize(IdleWidth, IdleHeight);
    FShiftPicture.Canvas.Lock; // its DC is used by the drawing thread
    Idle := FShiftPicture.Canvas.Handle;
    var Painter := TGPGraphics.Create(Idle);
    try
      Painter.SetInterpolationMode(InterpolationModeHighQualityBicubic);
      Painter.DrawImage(FSplashBitmap, 0, 0, IdleWidth, IdleHeight);
    finally Painter.Free; end;
    GdiFlush;
  end;
  Shift.Play(280, 110,
    procedure(DC: HDC; P: Single)

      function Between(const A, B: TRect): TRect;
      begin
        Result.Left := Round(A.Left + (B.Left - A.Left) * P);
        Result.Top := Round(A.Top + (B.Top - A.Top) * P);
        Result.Right := Round(A.Right + (B.Right - A.Right) * P);
        Result.Bottom := Round(A.Bottom + (B.Bottom - A.Bottom) * P);
      end;

    begin
      var Whole := Rect(0, 0, Shift.Area.Width, Shift.Area.Height);
      var Brush := CreateSolidBrush(ColorToRGB(Back));
      FillRect(DC, Whole, Brush);
      DeleteObject(Brush);
      var Pane := Between(PaneFrom, PaneTo);
      var Shape := PictureRegion(Pane.Width, Pane.Height, Curve);
      OffsetRgn(Shape, Pane.Left, Pane.Top);
      SelectClipRgn(DC, Shape);
      if not FilmFrom.IsEmpty and not FilmTo.IsEmpty then
      begin
        FillRect(DC, Pane, GetStockObject(BLACK_BRUSH));
        var Film := Between(FilmFrom, FilmTo);
        var Started := MotionClock;
        if Fine then SetStretchBltMode(DC, HALFTONE) else SetStretchBltMode(DC, COLORONCOLOR);
        SetBrushOrgEx(DC, 0, 0, nil);
        StretchBlt(DC, Film.Left, Film.Top, Film.Width, Film.Height, Shift.Before, FilmFrom.Left, FilmFrom.Top,
          FilmFrom.Width, FilmFrom.Height, SRCCOPY);
        GdiFlush;
        // A slow computer keeps the speed and gives up the fine scaling.
        if MotionClock - Started > 9 then Fine := False;
      end
      else if Still then
      begin
        if Fine then SetStretchBltMode(DC, HALFTONE) else SetStretchBltMode(DC, COLORONCOLOR);
        SetBrushOrgEx(DC, 0, 0, nil);
        var Started := MotionClock;
        var Size := (SizeFrom + (SizeTo - SizeFrom) * P) / Largest;
        var W := Ceil(IdleWidth * Size); var H := Ceil(IdleHeight * Size);
        StretchBlt(DC, Pane.Left + (Pane.Width - W) div 2, Pane.Top + (Pane.Height - H) div 2, W, H,
          Idle, 0, 0, IdleWidth, IdleHeight, SRCCOPY);
        GdiFlush;
        if MotionClock - Started > 9 then Fine := False;
      end
      else
      begin
        // Both pictures stay centred in the space there is.
        BlendPart(DC, Pane.Left + (Pane.Width - PaneFrom.Width) div 2, Pane.Top, PaneFrom.Width, Pane.Height,
          Shift.Before, PaneFrom.Left, PaneFrom.Top, 1);
        BlendPart(DC, Pane.Left + (Pane.Width - PaneTo.Width) div 2, Pane.Top, PaneTo.Width, Pane.Height,
          Shift.After, PaneTo.Left, PaneTo.Top, P);
      end;
      SelectClipRgn(DC, 0);
      DeleteObject(Shape);
      // The list slides with the edge of the picture.
      var Hidden := Round(List.Width * (1 - P));
      var Source := Shift.After;
      if not Visible then begin Hidden := List.Width - Hidden; Source := Shift.Before; end;
      if List.Left = 0 then Hidden := -Hidden;
      BlendPart(DC, List.Left + Hidden, 0, List.Width, List.Height, Source, List.Left, 0, 1);
    end);
  if not Assigned(FPlaylistTimer) then
  begin
    FPlaylistTimer := TTimer.Create(Self);
    FPlaylistTimer.OnTimer := PlaylistTick;
  end;
  FPlaylistTimer.Interval := 450;
  FPlaylistTimer.Enabled := False;
  FPlaylistTimer.Enabled := True;
end;

// The movement is over: its pictures are not kept.
procedure TFrmMain.PlaylistTick(Sender: TObject);
begin
  if (FPlaylistShift <> nil) and FPlaylistShift.Returned then
  begin
    // Back where it began: the window follows under the last picture.
    pnlPlaylist.Visible := FPlaylistTarget;
    RepositionModernControls;
    UpdateWindow(Handle);
    FPlaylistShift.Settled;
    Exit;
  end;
  if (FPlaylistShift = nil) or not FPlaylistShift.Running then EndPlaylistShift;
end;

procedure TFrmMain.EndPlaylistShift;
begin
  FPlaylistTimer.Enabled := False;
  if FPlaylistShift <> nil then FPlaylistShift.Finish;
  if FShiftPicture <> nil then FShiftPicture.Canvas.Unlock;
  FreeAndNil(FShiftPicture);
end;

procedure TFrmMain.OnModernPlaylistToggle(Sender: TObject);
begin
  SetPlaylistVisible(not FPlaylistTarget, True);
end;

procedure TFrmMain.OnModernRepeatClick(Sender: TObject);
begin
  case FLoopMode of
    lmOff:
    begin
      FLoopMode := lmLoopAll;
      if Assigned(btnRepeat) then
      begin
        btnRepeat.IconKind := ikRepeat;
        btnRepeat.IsActive := True;
        btnRepeat.Hint := 'Repeat: All';
      end;
      ShowOSD('Repeat: All');
    end;
    lmLoopAll:
    begin
      FLoopMode := lmLoopOne;
      if Assigned(btnRepeat) then
      begin
        btnRepeat.IconKind := ikRepeatOne;
        btnRepeat.IsActive := True;
        btnRepeat.Hint := 'Repeat: Current Track';
      end;
      ShowOSD('Repeat: Current Track');
    end;
    lmLoopOne:
    begin
      FLoopMode := lmOff;
      if Assigned(btnRepeat) then
      begin
        btnRepeat.IconKind := ikRepeat;
        btnRepeat.IsActive := False;
        btnRepeat.Hint := 'Repeat: Off';
      end;
      ShowOSD('Repeat: Off');
    end;
  end;
end;

procedure TFrmMain.OnTitleMinClick(Sender: TObject);
begin
  Application.Minimize;
end;

procedure TFrmMain.OnTitleMaxClick(Sender: TObject);
begin
  if WindowState = wsMaximized then
  begin
    WindowState := wsNormal;
    if Assigned(btnTitleMax) then
      btnTitleMax.IconKind := ikMaximize;
  end
  else
  begin
    WindowState := wsMaximized;
    if Assigned(btnTitleMax) then
      btnTitleMax.IconKind := ikRestore;
  end;
  RepositionModernControls;
  RedrawWindow(Handle, nil, 0, RDW_INVALIDATE or RDW_NOERASE or RDW_ALLCHILDREN or RDW_UPDATENOW);
end;

procedure TFrmMain.OnTitleCloseClick(Sender: TObject);
begin
  if not HideToTrayOnClose then Close;
end;

function TFrmMain.HideToTrayOnClose: Boolean;
begin
  Result := False;
  if FClosing or GAppClosing or FCloseAfterOnlineSave then Exit;
  var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try
    if not Store.ReadBool('General', 'CloseToTray', False) then Exit;
  finally
    Store.Free;
  end;
  if FTrayCtl <> nil then
  begin
    // The mini controller already lives in the notification area: no second icon.
    ClosePlayerMenus;
    Hide;
    UpdateFloatingControls(nil);
    Exit(True);
  end;
  if FTrayIcon = nil then
  begin
    FTrayIcon := TTrayIcon.Create(Self);
    FTrayIcon.Icon.Assign(Application.Icon);
    FTrayIcon.Hint := 'VLC Modern';
    FTrayIcon.OnDblClick := RestoreFromTray;
    FTrayMenu := TPopupMenu.Create(Self);
    var TrayMenu := FTrayMenu;
    var RestoreItem := TMenuItem.Create(TrayMenu);
    RestoreItem.Caption := Translate('Restore player');
    RestoreItem.OnClick := RestoreFromTray;
    TrayMenu.Items.Add(RestoreItem);
    var PlayItem := TMenuItem.Create(TrayMenu);
    PlayItem.Caption := Translate('Play/Pause');
    PlayItem.OnClick := mnuPlayPauseClick;
    TrayMenu.Items.Add(PlayItem);
    var StopItem := TMenuItem.Create(TrayMenu);
    StopItem.Caption := Translate('Stop');
    StopItem.OnClick := mnuStopClick;
    TrayMenu.Items.Add(StopItem);
    var ExitItem := TMenuItem.Create(TrayMenu);
    ExitItem.Caption := Translate('Exit');
    ExitItem.OnClick := mnuExitClick;
    TrayMenu.Items.Add(ExitItem);
    FTrayIcon.OnMouseUp := TrayMouseUp;
  end;
  ClosePlayerMenus;
  if Assigned(FSpeedFlyout) then FSpeedFlyout.Dismiss;
  if Assigned(FDockWindow) then FDockWindow.Dismiss;
  if Assigned(FPreviewWindow) then FPreviewWindow.Dismiss;
  FTrayIcon.Visible := True;
  Hide;
  UpdateFloatingControls(nil);
  Result := True;
end;

procedure TFrmMain.TrayMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbRight then ShowPlayerMenu(Self, FTrayMenu.Items, Mouse.CursorPos);
end;

procedure TFrmMain.RestoreFromTray(Sender: TObject);
begin
  if WindowState = wsMinimized then WindowState := wsNormal;
  Show;
  BringToFront;
  SetForegroundWindow(Handle);
  if Assigned(FTrayIcon) then FTrayIcon.Visible := False;
end;

procedure TFrmMain.CloseFloatingPlayback(Sender: TObject);
begin
  ToggleFloatingPlayback(nil);
  mnuStopClick(nil);
end;

// The timeline preview card follows the theme. Its fill is the palette
// background, which TRoundedPreviewImage also paints behind its rounded
// corners (dark keeps its exact previous look: $181818 with a $3C3C3C edge).
procedure TFrmMain.ApplySeekPreviewTheme;
begin
  if not Assigned(cardSeekPreview) then Exit;
  cardSeekPreview.CardColor := DP_COLOR_BG;
  if PlayerLightTheme then cardSeekPreview.BorderColor := DP_COLOR_BORDER
  else cardSeekPreview.BorderColor := $003C3C3C;
  if Assigned(FPreviewWindow) then
  begin
    FPreviewWindow.Color := cardSeekPreview.CardColor;
    if FPreviewWindow.HandleAllocated then EnableDwmRoundedCorners(FPreviewWindow.Handle);
  end;
  if Assigned(lblSeekPreviewTime) then
    if PlayerLightTheme then lblSeekPreviewTime.Font.Color := DP_COLOR_TEXT
    else lblSeekPreviewTime.Font.Color := clWhite;
  if Assigned(imgSeekPreview) then imgSeekPreview.Invalidate;
  cardSeekPreview.Invalidate;
end;

// Release builds read the real cursor. The isolated QA build (-DQA_HOOK) can
// take it from VLCQA_CURSOR=x,y because a private desktop has no cursor.
function FloatingCursorPos(out P: TPoint): Boolean;
begin
{$IFDEF QA_HOOK}
  var Fake := GetEnvironmentVariable('VLCQA_CURSOR').Split([',']);
  if Length(Fake) = 2 then
  begin
    P := Point(StrToIntDef(Fake[0], 0), StrToIntDef(Fake[1], 0));
    Exit(True);
  end;
{$ENDIF}
  Result := GetCursorPos(P);
end;

procedure TFrmMain.UpdateFloatingControls(Sender: TObject);
const
  TimelineColor = $00202020;
  function Scale(Value: Integer): Integer;
  begin
    Result := MulDiv(Value, CurrentPPI, 96);
  end;
  procedure HideFloatingLayers;
  begin
    if Assigned(FFloatingOverlay) then FFloatingOverlay.Dismiss;
    if Assigned(FFloatingBar) and FFloatingBar.Visible then FFloatingBar.Dismiss;
  end;
begin
  var CursorPos: TPoint;
  // While the window is dragged or resized the layers stay hidden; they
  // return at the new bounds when the move ends, so nothing trails behind.
  if not FFloatingPlayback or not Visible or FInteractiveSizing or (FResizeHit <> 0) or
     not FloatingCursorPos(CursorPos) or not PtInRect(BoundsRect, CursorPos) then
  begin
    HideFloatingLayers;
    Exit;
  end;

  if FFloatingOverlay = nil then
  begin
    // Icons are drawn with per-pixel alpha over the video (smooth edges, no
    // hover disc); indexes: 0 restore, 1 fullscreen, 2 close, 3-5 transport.
    FFloatingOverlay := TFloatingIconLayer.Create(Self);
    FFloatingOverlay.AddIcon(ikReturnToPlayer, ToggleFloatingPlayback, 0.62);
    FFloatingOverlay.AddIcon(ikFullscreen, mnuFullscreenClick, 0.6);
    FFloatingOverlay.AddIcon(ikClose, CloseFloatingPlayback, 0.54);
    FFloatingOverlay.AddIcon(ikJumpBack, mnuJumpBackClick, 0.6);
    FFloatingOverlay.AddIcon(ikPlay, mnuPlayPauseClick, 0.72);
    FFloatingOverlay.AddIcon(ikJumpFwd, mnuJumpFwdClick, 0.6);

    // The timeline is its own opaque window: the compositor rounds and smooths
    // its corners (Windows 11), so no edge is blended against the colour key.
    FFloatingBar := TPlayerFlyout.Create(Self);
    FFloatingBar.Color := TimelineColor;
    FFloatingBar.HandleNeeded;
    var BarBorder: DWORD := TimelineColor;
    DwmSetWindowAttribute(FFloatingBar.Handle, 34, @BarBorder, SizeOf(BarBorder));
    FFloatingTimeline := TModernCardPanel.Create(FFloatingBar);
    FFloatingTimeline.Parent := FFloatingBar;
    FFloatingTimeline.Align := alClient;
    FFloatingTimeline.CardColor := TimelineColor;
    FFloatingTimeline.BorderColor := TimelineColor;
    FFloatingTimeline.CornerRadius := 0;

    FFloatingSeek := TModernSeekBar.Create(FFloatingTimeline);
    FFloatingSeek.Parent := FFloatingTimeline;
    FFloatingSeek.OnSeek := OnModernSeek;
    FFloatingTime := TLabel.Create(FFloatingTimeline);
    FFloatingTime.Parent := FFloatingTimeline;
    FFloatingTime.Font.Color := clWhite;
    FFloatingTime.Font.Name := 'Segoe UI';
    FFloatingTime.Font.Size := 9;
    FFloatingTime.Font.Quality := fqClearTypeNatural;
    FFloatingTime.BiDiMode := bdLeftToRight;
    FFloatingTime.Transparent := True;
  end;

  var Area := BoundsRect;
  var Inset := Scale(8);
  var Size := Scale(32);
  var TopRow := Inset;
  var RestoreLeft := Inset;
  var FullLeft := Area.Width - Inset - Size * 2 - Scale(2);
  var CloseLeft := Area.Width - Inset - Size;
  if PlayerIsArabic then
  begin
    RestoreLeft := Area.Width - Inset - Size;
    CloseLeft := Inset;
    FullLeft := Inset + Size + Scale(2);
  end;
  FFloatingOverlay.SetIconBounds(0, Bounds(RestoreLeft, TopRow, Size, Size));
  FFloatingOverlay.SetIconBounds(1, Bounds(FullLeft, TopRow, Size, Size));
  FFloatingOverlay.SetIconBounds(2, Bounds(CloseLeft, TopRow, Size, Size));
  Size := Scale(44);
  var Gap := Scale(10);
  var CenterLeft := (Area.Width - (3 * Size + 2 * Gap)) div 2;
  for var I := 3 to 5 do
    FFloatingOverlay.SetIconBounds(I, Bounds(CenterLeft + (I - 3) * (Size + Gap),
      (Area.Height - Size) div 2, Size, Size));

  if (FMediaPlayer <> nil) and (libvlc_media_player_is_playing(FMediaPlayer) <> 0) then
    FFloatingOverlay.SetIconKind(4, ikPause)
  else FFloatingOverlay.SetIconKind(4, ikPlay);
  var Duration: Int64 := 0;
  if FMediaPlayer <> nil then Duration := libvlc_media_player_get_length(FMediaPlayer);
  var CanSeek := (Duration > 0) and (libvlc_media_player_is_seekable(FMediaPlayer) <> 0);
  if CanSeek then
  begin
    var CurrentTime := Max(Int64(0), libvlc_media_player_get_time(FMediaPlayer));
    if not FFloatingSeek.IsDragging then
      FFloatingSeek.Position := EnsureRange(CurrentTime / Duration, 0.0, 1.0);
    var TimeText := FormatTime(CurrentTime) +
      ' / ' + FormatTime(Duration);
    if FFloatingTime.Caption <> TimeText then FFloatingTime.Caption := TimeText;
    var TrackWidth := Area.Width - 2 * Inset;
    var TrackHeight := Scale(30);
    var Padding := Scale(12);
    var SeekGap := Scale(10);
    var SeekLeft := Padding;
    FFloatingTime.Top := Max(0, (TrackHeight - FFloatingTime.Height) div 2);
    FFloatingTime.Left := TrackWidth - Padding - FFloatingTime.Width;
    if PlayerIsArabic then
    begin
      FFloatingTime.Left := Padding;
      SeekLeft := Padding + FFloatingTime.Width + SeekGap;
    end;
    // Same 24 px hit strip as the main bar (owner: a 13 px strip missed
    // clicks and drags that the main bar takes).
    var SeekHeight := Min(TrackHeight, Scale(24));
    FFloatingSeek.SetBounds(SeekLeft, (TrackHeight - SeekHeight) div 2,
      Max(1, TrackWidth - 2 * Padding - FFloatingTime.Width - SeekGap), SeekHeight);
    var BarRect := Rect(Area.Left + Inset, Area.Bottom - Inset - TrackHeight,
      Area.Right - Inset, Area.Bottom - Inset);
    if not FFloatingBar.Visible or (FFloatingBar.RestingBounds <> BarRect) then
    begin
      FFloatingBar.Present(BarRect);
      if not (TOSVersion.Check(10) and (TOSVersion.Build >= 22000)) then
      begin
        var Radius := Scale(10) * 2;
        SetWindowRgn(FFloatingBar.Handle,
          CreateRoundRectRgn(0, 0, BarRect.Width + 1, BarRect.Height + 1, Radius, Radius), True);
      end;
    end;
  end
  else if FFloatingBar.Visible then FFloatingBar.Dismiss;
  if not FFloatingOverlay.Shown or (FFloatingOverlay.RestingBounds <> Area) then
  begin
    FFloatingOverlay.Present(Area);
    // Keep the timeline above the transparent overlay so it receives the mouse.
    if FFloatingBar.Visible then
      SetWindowPos(FFloatingBar.Handle, HWND_TOP, 0, 0, 0, 0,
        SWP_NOMOVE or SWP_NOSIZE or SWP_NOACTIVATE);
  end;
end;

procedure TFrmMain.SaveFloatingBounds;
begin
  if WindowState <> wsNormal then Exit;
  try
    var Settings := TAppSettings.Create(PlayerDataPath('VLCModern.ini'));
    try
      var R := BoundsRect;
      Settings.WriteInteger('FloatingPlayer', 'Left', R.Left);
      Settings.WriteInteger('FloatingPlayer', 'Top', R.Top);
      Settings.WriteInteger('FloatingPlayer', 'Width', R.Width);
      Settings.WriteInteger('FloatingPlayer', 'Height', R.Height);
    finally Settings.Free; end;
  except end;
end;

function TFrmMain.LoadFloatingBounds(out R: TRect): Boolean;
var W, H, L, T: Integer;
begin
  Result := False; R := TRect.Empty;
  try
    var Settings := TAppSettings.Create(PlayerDataPath('VLCModern.ini'));
    try
      W := Settings.ReadInteger('FloatingPlayer', 'Width', 0);
      H := Settings.ReadInteger('FloatingPlayer', 'Height', 0);
      L := Settings.ReadInteger('FloatingPlayer', 'Left', 0);
      T := Settings.ReadInteger('FloatingPlayer', 'Top', 0);
    finally Settings.Free; end;
    if (W < Constraints.MinWidth) or (H < Constraints.MinHeight) then Exit;
    R := Rect(L, T, L + W, T + H);
    // at least a usable part must lie on a monitor that still exists
    var M := Screen.MonitorFromRect(R, mdNull);
    if M = nil then Exit;
    var Area := M.WorkareaRect;
    var Visible: TRect;
    if not IntersectRect(Visible, R, Area) then Exit;
    if (Visible.Width < MulDiv(120, CurrentPPI, 96)) or (Visible.Height < MulDiv(80, CurrentPPI, 96)) then Exit;
    if (W > Area.Width) or (H > Area.Height) then Exit;
    Result := True;
  except Result := False; end;
end;

procedure TFrmMain.ToggleFloatingPlayback(Sender: TObject);
const
  PositionFlags = SWP_NOMOVE or SWP_NOSIZE or SWP_NOACTIVATE;
begin
  if FFloatingPlayback then
  begin
    FFloatingPlayback := False;
    SaveFloatingBounds;
    Color := FFloatingWindowColor;
    EnableDwmRoundedCorners(Handle);
    FFloatingHover.Enabled := False;
    UpdateFloatingControls(nil);
    if Assigned(modernTitleBar) then modernTitleBar.Visible := FFloatingTitleVisible;
    Constraints.MinWidth := FFloatingMinWidth;
    Constraints.MinHeight := FFloatingMinHeight;
    BoundsRect := FFloatingBounds;
    WindowState := FFloatingState;
    pnlMenuBar.Visible := FFloatingMenu;
    pnlBottom.Visible := FFloatingDock;
    SetPlaylistVisible(FFloatingPlaylist, False);
    if FFloatingWasTopmost then SetWindowPos(Handle, HWND_TOPMOST, 0, 0, 0, 0, PositionFlags)
    else SetWindowPos(Handle, HWND_NOTOPMOST, 0, 0, 0, 0, PositionFlags);
  end
  else
  begin
    if FIsFullscreen then mnuFullscreenClick(nil);
    FFloatingState := WindowState;
    if WindowState <> wsNormal then WindowState := wsNormal;
    FFloatingBounds := BoundsRect;
    FFloatingWasTopmost := (GetWindowLong(Handle, GWL_EXSTYLE) and WS_EX_TOPMOST) <> 0;
    FFloatingMenu := pnlMenuBar.Visible;
    FFloatingDock := pnlBottom.Visible;
    FFloatingPlaylist := FPlaylistTarget;
    FFloatingMinWidth := Constraints.MinWidth;
    FFloatingMinHeight := Constraints.MinHeight;
    FFloatingPlayback := True;
    FFloatingWindowColor := Color;
    Color := clBlack;
    var FloatingBorder: DWORD := $00202020;
    DwmSetWindowAttribute(Handle, 34, @FloatingBorder, SizeOf(FloatingBorder));
    FFloatingTitleVisible := Assigned(modernTitleBar) and modernTitleBar.Visible;
    if Assigned(modernTitleBar) then modernTitleBar.Visible := False;
    if FFloatingHover = nil then
    begin
      FFloatingHover := TTimer.Create(Self);
      FFloatingHover.Enabled := False;
      FFloatingHover.Interval := 60;
      FFloatingHover.OnTimer := UpdateFloatingControls;
    end;

    var Area := Monitor.WorkareaRect;
    Constraints.MinWidth := Min(Area.Width, MulDiv(320, CurrentPPI, 96));
    Constraints.MinHeight := Min(Area.Height, MulDiv(200, CurrentPPI, 96));
    pnlMenuBar.Visible := False;
    pnlBottom.Visible := False;
    SetPlaylistVisible(False, False);
    var Gap := MulDiv(16, CurrentPPI, 96);
    var W := Min(Area.Width, MulDiv(420, CurrentPPI, 96));
    var H := Min(Area.Height, MulDiv(270, CurrentPPI, 96));
    // Reopen where the user last left the floating window (if still on a screen).
    var Saved: TRect;
    if LoadFloatingBounds(Saved) then SetBounds(Saved.Left, Saved.Top, Saved.Width, Saved.Height)
    else SetBounds(Max(Area.Left, Area.Right - W - Gap),
      Max(Area.Top, Area.Bottom - H - Gap), W, H);
    SetWindowPos(Handle, HWND_TOPMOST, 0, 0, 0, 0, PositionFlags);
  end;
  if FFloatingPlayback then
  begin
    UpdateFloatingControls(nil);
    FFloatingHover.Enabled := True;
  end;
  if Assigned(FFloatingMenuItem) then FFloatingMenuItem.Checked := FFloatingPlayback;
end;

procedure TFrmMain.AdjustVolume(Delta: Integer);
var
  NewVol: Integer;
begin
  if FPendingVolume >= 0 then NewVol := FPendingVolume
  else if FMediaPlayer <> nil then
    NewVol := libvlc_audio_get_volume(FMediaPlayer)
  else if modernVolumeSlider <> nil then
    NewVol := modernVolumeSlider.Volume
  else
    NewVol := 100;
  if NewVol < 0 then
    if Assigned(modernVolumeSlider) then NewVol := modernVolumeSlider.Volume else NewVol := 100;
  Inc(NewVol, Delta);

  if NewVol < 0 then NewVol := 0;
  if NewVol > 200 then NewVol := 200;

  if modernVolumeSlider <> nil then
    modernVolumeSlider.Volume := NewVol;

  OnModernVolumeChange(Self, NewVol);
end;

// Count beside the heading and the line above the footer buttons.
procedure TFrmMain.DecoratePlaylist(Sender: TObject; Canvas: TCanvas);
  function Px(Value: Integer): Integer;
  begin Result := MulDiv(Value, CurrentPPI, 96); end;
begin
  Canvas.Font.Assign(lblPlaylistHeading.Font);
  var Count := IntToStr(lstPlaylist.Items.Count);
  var X := Px(18) + Canvas.TextWidth(lblPlaylistHeading.Caption) + Px(10);
  Canvas.Font.Size := 9;
  var Wide := Max(Px(26), Canvas.TextWidth(Count) + Px(16));
  if PlayerIsArabic then X := cardPlaylist.Width - X - Wide;
  var Area := Rect(X, Px(17), X + Wide, Px(37));
  var G := TGPGraphics.Create(Canvas.Handle);
  var Brush := TGPSolidBrush.Create(MakeGDIColor(DP_COLOR_ACCENT, 72));
  var Shape := RoundedShape(Area, Px(10));
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    G.FillPath(Brush, Shape);
    Brush.SetColor(MakeGDIColor(DP_COLOR_TEXT, 36));
    G.FillRectangle(Brush, Px(12), cardPlaylist.Height - Px(57), cardPlaylist.Width - Px(24), Max(1, Px(1)));
  finally Shape.Free; Brush.Free; G.Free; end;
  Canvas.Brush.Style := bsClear;
  Canvas.Font.Color := DP_COLOR_TEXT;
  DrawText(Canvas.Handle, PChar(Count), -1, Area, DT_CENTER or DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX);
end;

procedure TFrmMain.lstPlaylistDrawItem(Control: TWinControl; Index: Integer; Rect: TRect; State: TOwnerDrawState);
const
  Heights: array[0..3] of Integer = (9, 16, 12, 6);
  function Px(Value: Integer): Integer;
  begin Result := MulDiv(Value, CurrentPPI, 96); end;
begin
  var Ink := (Control as TListBox).Canvas;
  Ink.Brush.Style := bsSolid;
  Ink.Brush.Color := DP_COLOR_SURFACE;
  Ink.FillRect(Rect);
  if (Index < 0) or (Index >= TListBox(Control).Items.Count) then Exit;
  var Current := Index = FCurrentPlaylistIndex;
  var Row := System.Types.Rect(Rect.Left, Rect.Top + Px(2), Rect.Right, Rect.Bottom - Px(2));
  var Title := TListBox(Control).Items[Index];
  var Path := '';
  if Index < FPlaylistPaths.Count then Path := PlaylistMediaPath(FPlaylistPaths[Index]);
  // Never the address itself: a stream link can carry the owner's account.
  var Kind := '';
  var Song := False;
  if Path.Contains('://') then Kind := Translate('Stream')
  else if Path <> '' then
  begin
    var Ext := ExtractFileExt(Path).ToLower;
    Song := MatchText(Ext, ['.mp3', '.flac', '.wav', '.m4a', '.aac', '.ogg', '.opus', '.wma', '.ape', '.alac']);
    Kind := Copy(Ext, 2).ToUpper;
    if (Ext <> '') and Title.ToLower.EndsWith(Ext) then Title := Copy(Title, 1, Length(Title) - Length(Ext));
  end;
  if Current then
    if Kind = '' then Kind := Translate('Now playing') else Kind := Translate('Now playing') + '  '#$00B7'  ' + Kind;

  // Mirrored for Arabic: the picture tile is at the reading side.
  var Tile := System.Types.Rect(Row.Left + Px(12), Row.Top + Px(8), Row.Left + Px(56), Row.Top + Px(44));
  var Mark := System.Types.Rect(Row.Left, Row.Top + Px(15), Row.Left + Px(3), Row.Top + Px(37));
  var Words := System.Types.Rect(Row.Left + Px(68), Row.Top + Px(6), Row.Right - Px(10), Row.Top + Px(28));
  if PlayerIsArabic then
  begin
    Tile.SetLocation(Row.Right - Px(56), Tile.Top);
    Mark.SetLocation(Row.Right - Px(3), Mark.Top);
    Words.Left := Row.Left + Px(10); Words.Right := Row.Right - Px(68);
  end;

  var G := TGPGraphics.Create(Ink.Handle);
  var Brush := TGPSolidBrush.Create(MakeGDIColor(DP_COLOR_TEXT, 23));
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
    G.SetPixelOffsetMode(PixelOffsetModeHalf);
    var Shape := RoundedShape(Row, Px(7));
    try
      if Current then Brush.SetColor(MakeGDIColor(DP_COLOR_ACCENT, 61));
      if Current or (odSelected in State) then G.FillPath(Brush, Shape);
    finally Shape.Free; end;
    Shape := RoundedShape(Tile, Px(5));
    try
      Brush.SetColor(MakeGDIColor(MixColor(DP_COLOR_SURFACE, DP_COLOR_TEXT, 0.08)));
      if Current then Brush.SetColor(MakeGDIColor(DP_COLOR_ACCENT, 70));
      G.FillPath(Brush, Shape);
    finally Shape.Free; end;
    if Current then
    begin
      Shape := RoundedShape(Mark, Px(2));
      try
        Brush.SetColor(MakeGDIColor(DP_COLOR_ACCENT));
        G.FillPath(Brush, Shape);
      finally Shape.Free; end;
      for var I := 0 to 3 do
        G.FillRectangle(Brush, Tile.Left + Px(11 + I * 6), Tile.Top + Px(27 - Heights[I]), Px(4), Px(Heights[I]));
    end
    else
    begin
      var Glyph := pgFilm;
      if Song then Glyph := pgAudioLines;
      DrawPremiumGlyph(G, Glyph, (Tile.Left + Tile.Right) / 2, (Tile.Top + Tile.Bottom) / 2, Px(18), MakeGDIColor(DP_COLOR_MUTED));
    end;
  finally Brush.Free; G.Free; end;

  Ink.Brush.Style := bsClear;
  Ink.Font.Name := PlayerUIFont;
  Ink.Font.Quality := fqClearType;
  Ink.Font.Size := 10;
  if Current then Ink.Font.Style := [fsBold] else Ink.Font.Style := [];
  Ink.Font.Color := DP_COLOR_TEXT;
  var Flags: Cardinal := DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS or DT_NOPREFIX;
  if PlayerIsArabic then Flags := Flags or DT_RIGHT or DT_RTLREADING;
  if Kind = '' then Words.Bottom := Row.Bottom - Px(6);
  DrawText(Ink.Handle, PChar(Title), Length(Title), Words, Flags);
  if Kind <> '' then
  begin
    Ink.Font.Size := 9;
    Ink.Font.Style := [];
    Ink.Font.Color := DP_COLOR_MUTED;
    Words.Top := Row.Top + Px(27); Words.Bottom := Row.Top + Px(46);
    DrawText(Ink.Handle, PChar(Kind), Length(Kind), Words, Flags);
  end;
  Ink.Brush.Style := bsSolid;
end;

procedure UsePlayerColors(Control: TControl);
begin
  Control.StyleElements := [];
  if Control is TWinControl then
    for var I := 0 to TWinControl(Control).ControlCount - 1 do
      UsePlayerColors(TWinControl(Control).Controls[I]);
end;

procedure TFrmMain.FormCreate(Sender: TObject);
begin
  GAppClosing:=False;
  ReloadPlayerPreferences;
  LocalizeDialogs(Self);
  InitializePremiumCore;
  InitializeAudioRouting;
  EnableDwmRoundedCorners(Handle);

  DragAcceptFiles(Handle, True);
  if Assigned(pnlVideo) then
  begin
    DragAcceptFiles(pnlVideo.Handle, True);
    FOldVideoWndProc := pnlVideo.WindowProc;
    pnlVideo.WindowProc := VideoDropWndProc;
  end;
  if Assigned(pnlVideoContainer) then
  begin
    DragAcceptFiles(pnlVideoContainer.Handle, True);
    FOldContainerWndProc := pnlVideoContainer.WindowProc;
    pnlVideoContainer.WindowProc := ContainerDropWndProc;
  end;
  if Assigned(lstPlaylist) then
  begin
    DragAcceptFiles(lstPlaylist.Handle, True);
    FOldPlaylistWndProc := lstPlaylist.WindowProc;
    lstPlaylist.WindowProc := PlaylistDropWndProc;
  end;
  if Assigned(pnlRoot) then
  begin
    DragAcceptFiles(pnlRoot.Handle, True);
    FOldRootWndProc := pnlRoot.WindowProc;
    pnlRoot.WindowProc := RootDropWndProc;
  end;
  FPlaylistPaths := TStringList.Create;
  FIPTVResumeKeys := TDictionary<string, string>.Create;
  FIPTVPlaybackURLs := TDictionary<string,string>.Create;
  FIPTVPlaybackOptions := TDictionary<string,TArray<string>>.Create;
  FIPTVPolicyRefs := TDictionary<string,TIPTVPolicyReference>.Create;
  FIPTVFiniteMedia := TDictionary<string,Boolean>.Create;
  FIPTVNextLookupGeneration:=-1;
  FStalkerSources := TDictionary<string, TStalkerPlaylistSource>.Create;
  FStalkerTimer := TTimer.Create(Self);
  FStalkerTimer.Enabled := False;
  FStalkerTimer.Interval := 15;
  FStalkerTimer.OnTimer := PollStalkerPlayback;
  FImports := TQueue<IMediaImport>.Create;
  FManualSubtitles := TStringList.Create;
  FGeneratedSubtitles := TStringList.Create;
  FPlaylistOptions := TObjectDictionary<string, TStringList>.Create([doOwnsValues]);
  FActiveRendererIndex := -1;
  FCurrentPlaylistIndex := -1;
  FPendingVolume := -1;
  FPendingSeek := -1;
  FUpdatingTrackBar := False;
  FIsFullscreen := False;
  FLoopMode := lmOff;
  FMinimalMode := False;
  FATime := -1;
  FBTime := -1;
  FShownOnce := False;
  FPanScanZoom := 1.0;
  FPanScanX := 0;
  FPanScanY := 0;
  FAfterPlayback := FSettings.AfterPlayback;
  FIsBossHidden := False;
  FIsBorderless := False;
  FPreBossMuted := False;

  lblOSD.Visible := False;

  var OnlineSave := TMenuItem.Create(Self);
  var Search := TMenuItem.Create(Self);
  Search.Caption := 'Quick search';
  Search.ShortCut := ShortCut(Ord('K'), [ssCtrl]);
  Search.OnClick := OpenCommandPaletteClick;
  mnuTools.Insert(0, Search);
  FFloatingMenuItem := TMenuItem.Create(Self);
  FFloatingMenuItem.Caption := 'Floating player';
  FFloatingMenuItem.ShortCut := ShortCut(Ord('M'), [ssCtrl, ssShift]);
  FFloatingMenuItem.OnClick := ToggleFloatingPlayback;
  mnuView.Add(FFloatingMenuItem);
  OnlineSave.Caption := 'Save YouTube Video...';
  OnlineSave.OnClick := SaveOnlineVideoClick;
  mnuTools.Add(OnlineSave);

  // The runtime check runs beside the interface setup; its result is queued
  // to this thread and handled after FormCreate.
  BeginPlaybackRuntimeInitialization;
  // Initialize Modern Interface
  InitModernPlayerUI;
  UsePlayerColors(Self);
  try
    Icon.Handle := LoadIcon(HInstance, 'MAINICON');
  except
  end;
  LoadSplashScreen;
  DoubleBuffered := True;
  pnlRoot.ParentBackground := False;
  pnlRoot.DoubleBuffered := True;
  if Assigned(pnlMenuBar) then pnlMenuBar.DoubleBuffered := True;
  pnlVideoContainer.ParentBackground := False;
  pnlVideoContainer.DoubleBuffered := True;
  pnlVideo.ParentBackground := False;
  pnlVideo.DoubleBuffered := True;
  if Assigned(pnlBottom) then pnlBottom.DoubleBuffered := True;
  if Assigned(pnlPlaylist) then pnlPlaylist.DoubleBuffered := True;
  pnlPlaylist.Visible := False;
  FPlaylistTarget := False;
  btnPlaylistToggle.IsActive := False;
  mnuViewPlaylist.Checked := False;
  popPlaylist.Checked := False;
  FUIReady := True;
  // The dock groups need 612 design px; below that they would overlap.
  Constraints.MinWidth := MulDiv(660, CurrentPPI, 96);
  Constraints.MinHeight := MulDiv(380, CurrentPPI, 96);
  OnResize := FormResize;
  RepositionModernControls;
  UpdateRecentMediaMenu;

  FPendingVolume := FSettings.StartupVolume;
  modernVolumeSlider.Volume := FSettings.StartupVolume;
  tbVolume.Position := FSettings.StartupVolume;

  // Tools > Theme / Style opens the interface window directly (no submenu arrow).
  PopulateThemesMenu(popThemes);

  if FSettings.RememberWindow then
  begin
    var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
    try
      var W := Store.ReadInteger('Window', 'Width', 0);
      var H := Store.ReadInteger('Window', 'Height', 0);
      var DPI := Max(96, Store.ReadInteger('Window', 'PPI', 96));
      W := MulDiv(W, CurrentPPI, DPI);
      H := MulDiv(H, CurrentPPI, DPI);
      if (W >= Constraints.MinWidth) and (H >= Constraints.MinHeight) and (W < 16000) and (H < 16000) then
      begin
        var X := Store.ReadInteger('Window', 'Left', Left);
        var Y := Store.ReadInteger('Window', 'Top', Top);
        var Work := Screen.MonitorFromRect(Rect(X, Y, X + W, Y + H)).WorkareaRect;
        Position := poDesigned;
        W:=Min(W,Work.Width); H:=Min(H,Work.Height);
        SetBounds(EnsureRange(X,Work.Left,Work.Right-W),EnsureRange(Y,Work.Top,Work.Bottom-H),W,H);
      end;
      if Store.ReadBool('Window', 'Maximized', False) then WindowState := wsMaximized;
    finally Store.Free; end;
  end;

  for var I := 1 to ParamCount do
  begin
    var P := ParamStr(I);
    if SameText(P, '/fullscreen') or SameText(P, '-fs') or SameText(P, '--fullscreen') then
      FSettings.StartFullscreen := True
    else if SameText(P, '/compact') or SameText(P, '/min') then
      ApplyLayoutPreset(1)
    else if SameText(P, '/pure') or SameText(P, '/minimal') then
      ApplyLayoutPreset(2)
    else if SameText(P, '/cap') or SameText(P, '/screen') then
      OpenScreenCapture
    else if StartsText('/volume=', P) then
    begin
      FPendingVolume := EnsureRange(StrToIntDef(Copy(P, 9, MaxInt), 100), 0, 200);
      tbVolume.Position := FPendingVolume;
      modernVolumeSlider.Volume := FPendingVolume;
    end
    else if StartsText('/seek=', P) then
      FInitialSeekMS := EnsureRange(StrToInt64Def(Copy(P, 7, MaxInt), 0),
        Int64(0), High(Int64) div 1000) * 1000
    else if StartsText('/sub=', P) then
    begin
      var SubPath := Trim(Copy(P, 6, MaxInt));
      if StartsStr('"', SubPath) and EndsStr('"', SubPath) then
        SubPath := Copy(SubPath, 2, Length(SubPath) - 2);
      if (SubPath<>'') and (MediaPathNeedsBackgroundIO(SubPath) or FileExists(SubPath)) then
        FInitialSubtitlePath := SubPath;
    end
    // Extension first: FileExists on a UNC/redirected path would block the UI thread until the SMB timeout.
    else if (P<>'') and MatchText(LowerCase(ExtractFileExt(P)), ['.m3u', '.m3u8', '.pls']) and
      (MediaPathNeedsBackgroundIO(P) or FileExists(P)) then
    begin
      // Playlist files are expanded by the importer (as with drag-and-drop), not queued as one media item.
      if FCmdPlaylistImports = nil then FCmdPlaylistImports := TStringList.Create;
      FCmdPlaylistImports.Add(P);
    end
    else if (P<>'') and not P.Contains('://') and ((ExtractFileExt(P) = '') or not MediaPathNeedsBackgroundIO(P)) and
      (MediaPathNeedsBackgroundIO(P) or DirectoryExists(P)) then
    begin
      // A folder from the right-click menu: the importer finds what can be played.
      if FCmdPlaylistImports = nil then FCmdPlaylistImports := TStringList.Create;
      FCmdPlaylistImports.Add(P);
    end
    else if (P<>'') and (P.Contains('://') or MediaPathNeedsBackgroundIO(P) or FileExists(P)) then
    begin
      FPlaylistPaths.Add(P);
      lstPlaylist.Items.Add(MediaDisplayName(P));
    end;
  end;

  UpdateRendererMenu(mnuRenderer); // gives Renderer its submenu before the first open
  InstallFeaturePack;
  tmrUpdate.Enabled := True;
end;

procedure TFrmMain.FormShow(Sender: TObject);
begin
  PublishPlayerWindow(Handle);
  DragAcceptFiles(Handle, True);
  if Assigned(pnlVideo) and pnlVideo.HandleAllocated then DragAcceptFiles(pnlVideo.Handle, True);
  if Assigned(pnlVideoContainer) and pnlVideoContainer.HandleAllocated then DragAcceptFiles(pnlVideoContainer.Handle, True);
  if Assigned(lstPlaylist) and lstPlaylist.HandleAllocated then DragAcceptFiles(lstPlaylist.Handle, True);
  if Assigned(pnlRoot) and pnlRoot.HandleAllocated then DragAcceptFiles(pnlRoot.Handle, True);
  if not FShownOnce then
  begin
    FShownOnce := True;
    RestoreAlwaysOnTop;
    if not PlayerSafeMode then StartScheduledUpdateChecks(Self);
    if ParamCount > 0 then FLastOpenRequest := GetTickCount64;
    SyncAssociationsLater;
    if PlayerSafeMode then
      TThread.ForceQueue(nil,TThreadProcedure(procedure
        begin
          if GAppClosing then Exit;
          PlayerMessage('Safe session: optional effects and automatic startup actions are disabled. Saved preferences were retained. '+
            'Use Tools > Media library and playback > Diagnostics and system > Recover last session to choose whether to reopen media.');
        end));
    if Assigned(FTaskbarMgr) and not FTaskbarMgr.ButtonsAdded then
      FTaskbarMgr.InitButtons(Handle);

    TThread.ForceQueue(nil,
      TThreadProcedure(procedure
      begin
        if not GAppClosing then InitEQPresetsMenu;
      end));

    if FCmdPlaylistImports <> nil then
    begin
      var Imports := FCmdPlaylistImports; FCmdPlaylistImports := nil;
      try FPlayNextImport := True; QueueMediaFiles(Imports); finally Imports.Free; end;
    end;

    // Attach HWND safely after window is fully rendered
    if (FMediaPlayer <> nil) and pnlVideo.HandleAllocated then
    begin
      try
        libvlc_media_player_set_hwnd(FMediaPlayer, Pointer(pnlVideo.Handle));
      except
      end;
    end;

    QueueInitialPlayback;

  end;
end;


procedure TFrmMain.CopySnapshotToClipboard;
var
  TempDir, TempFile: string;
  Utf8Temp: UTF8String;
  Bmp: TBitmap;
  Png: TPngImage;
begin
  if (FDecodedFrameImage<>nil) and FDecodedFrameImage.Visible then
  begin Vcl.Clipbrd.Clipboard.Assign(FDecodedFrameImage.Picture.Bitmap);ShowOSD('Decoded frame copied to clipboard.');Exit;end;
  if FMediaPlayer = nil then Exit;
  TempDir := IncludeTrailingPathDelimiter(TPath.GetTempPath);
  TempFile := TempDir + Format('vlc_snap_%d_%d.png', [GetCurrentProcessId, GetTickCount]);
  Utf8Temp := UTF8Encode(TempFile);

  if libvlc_video_take_snapshot(FMediaPlayer, 0, PAnsiChar(Utf8Temp), 0, 0) = 0 then
  begin
    if FileExists(TempFile) then
    begin
      try
        Png := TPngImage.Create;
        try
          Png.LoadFromFile(TempFile);
          Bmp := TBitmap.Create;
          try
            Bmp.Assign(Png);
            Vcl.Clipbrd.Clipboard.Assign(Bmp);
            ShowOSD('Frame Copied to Clipboard');
          finally
            Bmp.Free;
          end;
        finally
          Png.Free;
        end;
      finally
        System.SysUtils.DeleteFile(TempFile);
      end;
    end
    else
      ShowOSD('Snapshot copy failed');
  end
  else
    ShowOSD('Snapshot copy failed');
end;

procedure TFrmMain.FormCloseQuery(Sender: TObject; var CanClose: Boolean);
begin
  if not FClosing then
  begin
    OnSeekBarLeave(nil);
    if FSeekDecoder <> nil then FSeekDecoder.Close;
    FTimeShiftDeferredOpen:=nil;
    StopLocalTimeShift;
    if (FMultiviewWindow<>nil) and not FMultiviewWindow.Idle then FMultiviewWindow.BeginClose;
    if (FIsolatedPlayer<>nil) and not FIsolatedPlayer.IsIdle then FIsolatedPlayer.BeginClose;
    if (FClipExportJob<>nil) and not FClipExportJob.Snapshot.Finished then FClipExportJob.Cancel;
    // The preview decoder is not waited for: its worker owns the service and
    // pins LibVLC, and process shutdown joins it. Waiting kept the window up.
    if ((FTimeShiftDraining<>nil) and not FTimeShiftDraining.InputStopped) or
      ((FMultiviewWindow<>nil) and not FMultiviewWindow.Idle) or
      ((FIsolatedPlayer<>nil) and not FIsolatedPlayer.IsIdle) or
      ((FClipExportJob<>nil) and not FClipExportJob.Snapshot.Finished) then
    begin
      // The viewer closed the player: leave the screen and go silent now, and
      // finish these connections out of sight.
      CanClose:=False;FCloseAfterPremiumJobs:=True;
      if Assigned(FDockWindow) then FDockWindow.Dismiss;
      ClosePlayerMenus;CloseAllOSDWindows;
      ShowWindow(Handle,SW_HIDE);
      if FMediaPlayer<>nil then libvlc_media_player_set_pause(FMediaPlayer,1);
      Exit;
    end;
  end;
  if Assigned(FOnlineVideoSaveProgress) and (FOnlineVideoSaveProgress.Task <> nil) then
  begin
    CanClose := False;
    FCloseAfterOnlineSave := True;
    FOnlineVideoSaveProgress.RequestCancel;
    Exit;
  end;
  if FClosing then
  begin
    CanClose := True;
    Exit;
  end;
  if FFloatingPlayback then ToggleFloatingPlayback(nil);
  FClosing := True; SeekPreviewClosing := True;
  GAppClosing := True;
  FUIReady := False;

  // 1. Immediately disable all active timers
  EndStalkerPulse;
  EndRecordingStalkerPulse;
  if Assigned(tmrUpdate) then tmrUpdate.Enabled := False;
  if Assigned(tmrOSD) then tmrOSD.Enabled := False;
  if Assigned(FPlaylistTimer) then FPlaylistTimer.Enabled := False;
  if Assigned(FPlaylistTimer) then EndPlaylistShift;
  FreeAndNil(FPlaylistShift);
  if Assigned(FVisualTimer) then FVisualTimer.Enabled := False;
  if Assigned(tmrClickPause) then tmrClickPause.Enabled := False;
  if Assigned(FFullscreenMouseTimer) then FFullscreenMouseTimer.Enabled := False;
  if Assigned(tmrFullscreenHide) then tmrFullscreenHide.Enabled := False;
  OnResize := nil;

  // Hide the host and floating controls before teardown can repaint them.
  var DisableTransitions: BOOL := True;
  DwmSetWindowAttribute(Handle, DWMWA_TRANSITIONS_FORCEDISABLED, @DisableTransitions, SizeOf(DisableTransitions));
  if Assigned(FrmEffects) then FrmEffects.Hide;
  if Assigned(FDockWindow) then FDockWindow.Dismiss;
  OnSeekBarLeave(nil);
  ClosePlayerMenus;
  DismissPlayerHint;
  CloseAllOSDWindows;
  ShowWindow(Handle, SW_HIDE);
  // Commit the hidden window before releasing the video surface.
  DwmFlush;

  // 2. Detach video input and save playback / window state
  DetachVideoInput;
  SavePlaybackPosition;
  // Native stop comes later in teardown; the sound must end with the window.
  if FMediaPlayer<>nil then libvlc_media_player_set_pause(FMediaPlayer,1);

  if FSettings.RememberWindow then
  begin
    var WindowStore := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
    try
      var SavedBounds := BoundsRect;
      var Maximized := WindowState = wsMaximized;
      if Maximized then
      begin
        var Placement: TWindowPlacement;
        Placement.length := SizeOf(Placement);
        if GetWindowPlacement(Handle, @Placement) then SavedBounds := Placement.rcNormalPosition;
      end;
      if FIsFullscreen then
      begin
        SavedBounds := FOldBounds;
        Maximized := FOldWindowState = wsMaximized;
      end;
      if FIsAudioOnly and (FOldVideoWidth > 0) and (FOldVideoHeight > 0) then
      begin
        SavedBounds.Right := SavedBounds.Left + FOldVideoWidth;
        SavedBounds.Bottom := SavedBounds.Top + FOldVideoHeight;
      end;
      WindowStore.WriteInteger('Window', 'Left', SavedBounds.Left);
      WindowStore.WriteInteger('Window', 'Top', SavedBounds.Top);
      WindowStore.WriteInteger('Window', 'Width', SavedBounds.Width);
      WindowStore.WriteInteger('Window', 'Height', SavedBounds.Height);
      WindowStore.WriteInteger('Window', 'PPI', CurrentPPI);
      WindowStore.WriteBool('Window', 'Maximized', Maximized);
    finally WindowStore.Free; end;
  end;

  if FSettings.RememberVolume and Assigned(modernVolumeSlider) then
  begin
    var VolumeIni := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
    try VolumeIni.WriteInteger('Audio', 'LastVolume', modernVolumeSlider.Volume);
    finally VolumeIni.Free; end;
  end;

  FreeAndNil(FSeekDecoder);
  // 4. Detach drop file WindowProcs
  DragAcceptFiles(Handle, False);
  if Assigned(pnlVideo) then
  begin
    DragAcceptFiles(pnlVideo.Handle, False);
    if Assigned(FOldVideoWndProc) then
    begin
      pnlVideo.WindowProc := FOldVideoWndProc;
      FOldVideoWndProc := nil;
    end;
  end;
  if Assigned(pnlVideoContainer) then
  begin
    DragAcceptFiles(pnlVideoContainer.Handle, False);
    if Assigned(FOldContainerWndProc) then
    begin
      pnlVideoContainer.WindowProc := FOldContainerWndProc;
      FOldContainerWndProc := nil;
    end;
  end;
  if Assigned(lstPlaylist) then
  begin
    DragAcceptFiles(lstPlaylist.Handle, False);
    if Assigned(FOldPlaylistWndProc) then
    begin
      lstPlaylist.WindowProc := FOldPlaylistWndProc;
      FOldPlaylistWndProc := nil;
    end;
  end;
  if Assigned(pnlRoot) then
  begin
    DragAcceptFiles(pnlRoot.Handle, False);
    if Assigned(FOldRootWndProc) then
    begin
      pnlRoot.WindowProc := FOldRootWndProc;
      FOldRootWndProc := nil;
    end;
  end;


  // 6. Safely release secondary dialogs while main form handle is still alive
  // Destroy Effects in place. Detaching it would recreate a top-level window.
  FreeAndNil(FrmEffects);
  FreeAndNil(FrmConvert);
  FreeAndNil(FrmMediaInfo);
  FreeAndNil(FrmBookmarks);
  FreeAndNil(FrmJumpTime);
  FreeAndNil(FrmPreferences);
  FreeAndNil(FrmIPTV);
  FreeAndNil(FrmOpenMedia);

  // Everything a new start reads is saved. An open IPTV library keeps its
  // single writer until process end, so that start still waits for it.
  if not IPTVSubsystemReady then
  begin
    UnpublishPlayerWindow(Handle);
    EndPlayerSession(True);
    ReleasePlayerInstance;
  end;
  CanClose := True;
end;

procedure TFrmMain.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  Action := caFree;
  Application.Terminate;
end;

{$IFDEF QA_HOOK}
type
  TQASeekBarCrack = class(TModernSeekBar);
{$ENDIF}

procedure TFrmMain.WndProc(var Message: TMessage);
begin
{$IFDEF QA_HOOK}
  // QA-only: compiled into the isolated test build only (-DQA_HOOK); absent from release builds.
  // Lets the private-desktop harness trigger modifier-key commands without real input.
  if Message.Msg = WM_APP + $5A then
  begin
    case Message.WParam of
      1: AdjustSpeed(+0.1);
      2: AdjustSpeed(-0.1);
      3: TakeCleanSnapshot;
      4: mnuABRepeatClick(nil);
      5: GenerateAnimatedGif;
      6: GenerateThumbnailSheet;
      7: begin
           var L := TStringList.Create;
           try L.Add(GetEnvironmentVariable('VLCQA_IMPORT')); FPlayNextImport := True; QueueMediaFiles(L); finally L.Free; end;
         end;
      8: begin
           var D := 'imports=' + IntToStr(FImports.Count) + ' playlist=' + IntToStr(FPlaylistPaths.Count) + ' player=' + BoolToStr(FMediaPlayer <> nil, True) + ' tmr=' + BoolToStr(tmrUpdate.Enabled, True) + ' closing=' + BoolToStr(FClosing, True) + ' pcm=' + BoolToStr(FPCMContinuity <> nil, True) + ' trans=' + IntToStr(FPCMTransitions) + ' idx=' + IntToStr(FCurrentPlaylistIndex) + ' src=' + ExtractFileName(FCurrentFile);
           if FImports.Count > 0 then D := D + ' finished=' + BoolToStr(FImports.Peek.Finished, True) + ' err=' + FImports.Peek.ErrorText;
           TFile.WriteAllText(ExtractFilePath(ParamStr(0)) + 'qa_import.txt', D);
         end;
      9: begin
           var D := 'hud.visible=' + BoolToStr(lblStatsHUD.Visible, True) + ' parentshowing=' + BoolToStr(lblStatsHUD.Parent.Showing, True) +
             ' parent=' + lblStatsHUD.Parent.ClassName + '/' + lblStatsHUD.Parent.Name + ' rect=' + IntToStr(lblStatsHUD.Left) + ',' + IntToStr(lblStatsHUD.Top) + ',' +
             IntToStr(lblStatsHUD.Width) + 'x' + IntToStr(lblStatsHUD.Height) + ' caption=' + Copy(StringReplace(lblStatsHUD.Caption, #13#10, '|', [rfReplaceAll]), 1, 120) +
             ' player=' + BoolToStr(FMediaPlayer <> nil, True);
           TFile.WriteAllText(ExtractFilePath(ParamStr(0)) + 'qa_hud.txt', D);
         end;
      11: begin
           var D := 'screenPPI=' + IntToStr(Screen.PixelsPerInch) + ' desk=' + IntToStr(Screen.DesktopWidth) + 'x' + IntToStr(Screen.DesktopHeight) + sLineBreak;
           for var FI := 0 to Screen.FormCount - 1 do
             D := D + Screen.Forms[FI].ClassName + ' ppi=' + IntToStr(Screen.Forms[FI].CurrentPPI) + ' win=' + IntToStr(Screen.Forms[FI].Left) + ',' + IntToStr(Screen.Forms[FI].Top) + ',' +
               IntToStr(Screen.Forms[FI].Width) + 'x' + IntToStr(Screen.Forms[FI].Height) + ' client=' + IntToStr(Screen.Forms[FI].ClientWidth) + 'x' + IntToStr(Screen.Forms[FI].ClientHeight) +
               ' wa=' + IntToStr(Screen.Forms[FI].Monitor.WorkareaRect.Width) + sLineBreak;
           TFile.WriteAllText(ExtractFilePath(ParamStr(0)) + 'qa_forms.txt', D);
         end;
      20: begin
           // QA-only virtual pointer: enters the production TModernSeekBar.MouseMove
           // path (hover -> OnSeekBarHover -> seek preview) at LParam/1000 of the bar.
           var Bar := modernSeekBar;
           var HoverX := EnsureRange(MulDiv(Bar.Width, Integer(Message.LParam), 1000), 0, Bar.Width - 1);
           if FDockStyle = dsFill then OnDockMouseMove(cardBottomDock, [], MulDiv(cardBottomDock.Width, Integer(Message.LParam), 1000), 10)
           else TQASeekBarCrack(Bar).MouseMove([], HoverX, Bar.Height div 2);
         end;
      21: if FDockStyle = dsFill then OnDockMouseLeave(cardBottomDock) else modernSeekBar.Perform(CM_MOUSELEAVE, 0, 0);
      22: begin
           var D := 'hoverActive=' + BoolToStr(FSeekHoverActive, True) + ' ready=' + BoolToStr(FPlaybackStartupReady, True) +
             ' previewWnd=' + BoolToStr(Assigned(FPreviewWindow) and FPreviewWindow.Visible, True) +
             ' card=' + BoolToStr(Assigned(cardSeekPreview) and cardSeekPreview.Visible, True) +
             ' hasFrame=' + BoolToStr(Assigned(FSeekDecoder) and FSeekDecoder.HasFrame, True) +
             ' phase=' + IntToStr(Ord(FPlaybackSession.Phase)) + ' len=' + IntToStr(libvlc_media_player_get_length(FMediaPlayer)) +
             ' status=' + SeekPreviewStatus + ' file=' + FCurrentFile;
           TFile.WriteAllText(ExtractFilePath(ParamStr(0)) + 'qa_seek.txt', D, TEncoding.UTF8);
         end;
      24: begin
           // QA-only: what the vout renders (snapshot) and which child windows sit in pnlVideo.
           if FMediaPlayer <> nil then
             libvlc_video_take_snapshot(FMediaPlayer, 0, PAnsiChar(AnsiString(ExtractFilePath(ParamStr(0)) + 'qa_snap' + IntToStr(GetTickCount64 mod 100000) + '.png')), 0, 0);
           var CW := '';
           var Child := GetWindow(pnlVideo.Handle, GW_CHILD);
           while Child <> 0 do
           begin
             var Cls: array[0..127] of Char; var R: TRect;
             GetClassName(Child, Cls, 128); GetWindowRect(Child, R);
             CW := CW + Format('[%s vis=%s %dx%d@%d,%d]', [Cls, BoolToStr(IsWindowVisible(Child), True), R.Width, R.Height, R.Left, R.Top]);
             Child := GetWindow(Child, GW_HWNDNEXT);
           end;
           TFile.AppendAllText(ExtractFilePath(ParamStr(0)) + 'qa_ts.txt', 'children ' + CW + ' pnl=' + IntToStr(pnlVideo.Width) + 'x' + IntToStr(pnlVideo.Height) + sLineBreak);
         end;
      23: if FPlaybackStartupReady and (FMediaPlayer <> nil) then begin
           var TS := 'tick=' + IntToStr(GetTickCount64) + ' session=' + BoolToStr(FTimeShiftSession <> nil, True);
           if FTimeShiftSession <> nil then
           begin
             var Sn := FTimeShiftSession.Snapshot;
             TS := TS + ' buffered=' + IntToStr(Sn.BufferedBytes) + ' window=' + IntToStr(Sn.WindowMilliseconds) +
               ' finished=' + BoolToStr(Sn.Finished, True) + ' err=' + Sn.ErrorCode + ' canseek=' + BoolToStr(Sn.CanSeek, True);
           end;
           if FTimeShiftPlayback <> nil then TS := TS + ' delay=' + IntToStr(TimeShiftDelayMS);
           if (FCurrentMedia <> nil) and Assigned(libvlc_media_get_stats) then
           begin
             var St: TLibVLCMediaStats;
             if libvlc_media_get_stats(FCurrentMedia, @St) <> 0 then
               TS := TS + Format(' read=%d demux=%d decV=%d decA=%d disp=%d lost=%d corrupt=%d discont=%d', [St.ReadBytes, St.DemuxReadBytes, St.DecodedVideo, St.DecodedAudio, St.DisplayedPictures, St.LostPictures, St.DemuxCorrupted, St.DemuxDiscontinuity]);
           end;
           TS := TS + ' vlcTime=' + IntToStr(libvlc_media_player_get_time(FMediaPlayer)) + ' pos=' + FloatToStr(libvlc_media_player_get_position(FMediaPlayer));
           TS := TS + ' vlcState=' + IntToStr(Ord(libvlc_media_player_get_state(FMediaPlayer)));
           TFile.AppendAllText(ExtractFilePath(ParamStr(0)) + 'qa_ts.txt', TS + sLineBreak);
         end;
      25: if Assigned(FrmIPTV) then
            TFile.WriteAllText(ExtractFilePath(ParamStr(0)) + 'qa_iptv.txt', FrmIPTV.QAState, TEncoding.UTF8);
      34: begin var Choice := TMenuItem.Create(nil); try Choice.Tag := Message.LParam; FeatureDockStyleClick(Choice); finally Choice.Free; end; end;
      30: mnuPlayPauseClick(nil);
      31: mnuStopClick(nil);
      32: if (mnuRecentMedia <> nil) and (Message.LParam < mnuRecentMedia.Count) then mnuRecentMedia.Items[Message.LParam].Click;
      33: OnModernSeek(nil, Message.LParam / 1000);
      12: if Assigned(FrmIPTV) then FrmIPTV.btnWatchClick(nil);
      13: if FMediaPlayer <> nil then
          begin
            EnsureVideoAdjustEnabled;
            TFile.AppendAllText(ExtractFilePath(ParamStr(0)) + 'qa_adjust.txt', Format('before contrast=%.3f bright=%.3f gamma=%.3f sat=%.3f hue=%.3f'+sLineBreak, [libvlc_video_get_adjust_float(FMediaPlayer, libvlc_adjust_Contrast), libvlc_video_get_adjust_float(FMediaPlayer, libvlc_adjust_Brightness), libvlc_video_get_adjust_float(FMediaPlayer, libvlc_adjust_Gamma), libvlc_video_get_adjust_float(FMediaPlayer, libvlc_adjust_Saturation), libvlc_video_get_adjust_float(FMediaPlayer, libvlc_adjust_Hue)], TFormatSettings.Invariant));
            case Message.LParam of
              1: libvlc_video_set_adjust_float(FMediaPlayer, libvlc_adjust_Contrast, 1.15);
              2: libvlc_video_set_adjust_float(FMediaPlayer, libvlc_adjust_Gamma, 1.10);
              3: libvlc_video_set_adjust_float(FMediaPlayer, libvlc_adjust_Saturation, 1.10);
              4: libvlc_video_set_adjust_float(FMediaPlayer, libvlc_adjust_Saturation, 0.0);
              5: libvlc_video_set_adjust_float(FMediaPlayer, libvlc_adjust_Brightness, 0.95);
              6: libvlc_video_set_adjust_float(FMediaPlayer, libvlc_adjust_Hue, 0.0);
              7: libvlc_video_set_adjust_float(FMediaPlayer, libvlc_adjust_Contrast, 1.0);
              8: libvlc_video_set_adjust_float(FMediaPlayer, libvlc_adjust_Contrast, 1.05);
              9: libvlc_video_set_adjust_float(FMediaPlayer, libvlc_adjust_Contrast, 0.9);
            end;
          end;
      10: if FMediaPlayer <> nil then
           TFile.AppendAllText(ExtractFilePath(ParamStr(0)) + 'qa_time.txt',
             'time=' + IntToStr(libvlc_media_player_get_time(FMediaPlayer)) + ' state=' + IntToStr(Ord(libvlc_media_player_get_state(FMediaPlayer))) + sLineBreak);
    end;
    Message.Result := 1;
    Exit;
  end;
{$ENDIF}
  if (Message.Msg = WM_CLOSE) and HideToTrayOnClose then
  begin
    Message.Result := 0;
    Exit;
  end;
  if FClosing or GAppClosing then
  begin
    case Message.Msg of
      WM_PAINT: begin ValidateRect(Handle, nil); Message.Result := 0; Exit; end;
      WM_NCPAINT, WM_NCACTIVATE, WM_ERASEBKGND, WM_SETTEXT,
      WM_ACTIVATE, WM_ACTIVATEAPP, WM_WINDOWPOSCHANGED, WM_WINDOWPOSCHANGING,
      WM_DWMCOMPOSITIONCHANGED, WM_DWMNCRENDERINGCHANGED, WM_DWMCOLORIZATIONCOLORCHANGED,
      CM_VISIBLECHANGED, CM_INVALIDATE, CM_COLORCHANGED:
      begin
        Message.Result := 0;
        Exit;
      end;
      WM_CLOSE, WM_DESTROY: ;
      else
      begin
        if (Message.Msg >= $0300) and (Message.Msg <= $0350) then
        begin
          Message.Result := 0;
          Exit;
        end;
      end;
    end;
  end;
  case Message.Msg of
    WM_NCLBUTTONDOWN:
      if (WindowState = wsNormal) and not FIsFullscreen and
         (Message.WParam >= HTLEFT) and (Message.WParam <= HTBOTTOMRIGHT) then
      begin
        FResizeHit := Message.WParam;
        FResizeStart := Point(SmallInt(LoWord(Message.LParam)), SmallInt(HiWord(Message.LParam)));
        GetWindowRect(Handle, FResizeBounds);
        Winapi.Windows.SetCapture(Handle);
        Perform(WM_ENTERSIZEMOVE, 0, 0);
        Message.Result := 0;
        Exit;
      end;
    WM_MOUSEMOVE:
      if FResizeHit <> 0 then
      begin
        var Cursor := ClientToScreen(Point(SmallInt(LoWord(Message.LParam)),
          SmallInt(HiWord(Message.LParam))));
        var DX := Cursor.X-FResizeStart.X;
        var DY := Cursor.Y-FResizeStart.Y;
        var R := FResizeBounds;
        var MinW := Max(1, Constraints.MinWidth);
        var MinH := Max(1, Constraints.MinHeight);
        if FResizeHit in [HTLEFT, HTTOPLEFT, HTBOTTOMLEFT] then
          R.Left := Min(R.Right-MinW, R.Left+DX)
        else if FResizeHit in [HTRIGHT, HTTOPRIGHT, HTBOTTOMRIGHT] then
          R.Right := Max(R.Left+MinW, R.Right+DX);
        if FResizeHit in [HTTOP, HTTOPLEFT, HTTOPRIGHT] then
          R.Top := Min(R.Bottom-MinH, R.Top+DY)
        else if FResizeHit in [HTBOTTOM, HTBOTTOMLEFT, HTBOTTOMRIGHT] then
          R.Bottom := Max(R.Top+MinH, R.Bottom+DY);
        SetWindowPos(Handle, 0, R.Left, R.Top, R.Width, R.Height,
          SWP_NOZORDER or SWP_NOACTIVATE);
        Message.Result := 0;
        Exit;
      end;
    WM_LBUTTONUP, WM_CANCELMODE, WM_CAPTURECHANGED:
      if FResizeHit <> 0 then
      begin
        FResizeHit := 0;
        if GetCapture = Handle then ReleaseCapture;
        Perform(WM_EXITSIZEMOVE, 0, 0);
      end;
  end;
  if Message.Msg = WM_ENTERSIZEMOVE then
  begin
    // Compose the whole window hierarchy only while the user drags a frame
    // edge. This is the proven flicker fix used by PlayerChrome dialogs:
    // permanent compositing is intentionally avoided.
    FInteractiveSizing := True;
    if HandleAllocated then
      SetWindowLong(Handle, GWL_EXSTYLE,
        GetWindowLong(Handle, GWL_EXSTYLE) or WS_EX_COMPOSITED);
  end
  else if Message.Msg = WM_SIZING then FInteractiveSizing := True;
  inherited WndProc(Message);
  if Message.Msg = WM_EXITSIZEMOVE then
  begin
    FInteractiveSizing := False;
    if HandleAllocated then
    begin
      SetWindowLong(Handle, GWL_EXSTYLE,
        GetWindowLong(Handle, GWL_EXSTYLE) and not WS_EX_COMPOSITED);
      RedrawWindow(Handle, nil, 0, RDW_INVALIDATE or RDW_ALLCHILDREN or RDW_UPDATENOW);
    end;
  end;
end;

procedure TFrmMain.FormDestroy(Sender: TObject);
begin
  PlatformRuntimeNotice := nil;
  FClosing := True;
  GAppClosing := True;
  FUIReady := False;
  UnregisterGlobalMediaKeys;
  FreeAndNil(FDiscord); // clears the Discord status
  FreeAndNil(FTrayCtl);
  FreeAndNil(FLB);
  SetPlaybackPowerRequest(0);
  if FAudioDevices<>nil then FAudioDevices.Cancel;
  FAudioDevices:=nil;
  ClosePremiumCore;
  EndStalkerPulse;
  EndRecordingStalkerPulse;
  FIPTVAfterInit := nil;
  if FIPTVInitTask <> nil then FIPTVInitTask.Cancel;
  if FIPTVStateTask <> nil then FIPTVStateTask.Cancel;
  FPlatformRecoveryBudget.Complete(FPlatformMedia.StableID);
  TYtDlpResolver.CancelPending;
  TYtDlpResolver.Shutdown(1500);
  TOpenSubtitlesDownloader.Shutdown(1500);
  if FMediaExportJob <> nil then
  begin
    FMediaExportJob.Cancel;
    // Capture workers never Synchronize with VCL, so this cannot create a
    // main-thread callback deadlock. Never unload native code while it runs.
    FMediaExportJob.WaitFor(INFINITE);
    FMediaExportJob := nil;
  end;
  UnpublishPlayerWindow(Handle);

  if Assigned(FOldVideoWndProc) and Assigned(pnlVideo) then
  begin
    pnlVideo.WindowProc := FOldVideoWndProc;
    FOldVideoWndProc := nil;
  end;
  if Assigned(FOldContainerWndProc) and Assigned(pnlVideoContainer) then
  begin
    pnlVideoContainer.WindowProc := FOldContainerWndProc;
    FOldContainerWndProc := nil;
  end;
  if Assigned(FOldPlaylistWndProc) and Assigned(lstPlaylist) then
  begin
    lstPlaylist.WindowProc := FOldPlaylistWndProc;
    FOldPlaylistWndProc := nil;
  end;
  if Assigned(FOldRootWndProc) and Assigned(pnlRoot) then
  begin
    pnlRoot.WindowProc := FOldRootWndProc;
    FOldRootWndProc := nil;
  end;

  if Assigned(FVisualTimer) then FVisualTimer.Enabled := False;
  StopAudioRecording;
  StopVideoRecording;
  FreeAndNil(FWebRemote);
  FGPUShaderActive := False;
  ReleaseRenderers;
  FreeAndNil(FCustomHotkeys);
  FreeAndNil(FAudioMeter);
  FreeAndNil(FSeekDecoder);
  FreeAndNil(FTaskbarMgr);
  ClosePlayerMenus;
  CloseAllOSDWindows;

  FreeAndNil(FrmEffects);
  FreeAndNil(FrmConvert);
  FreeAndNil(FrmMediaInfo);
  FreeAndNil(FrmBookmarks);
  FreeAndNil(FrmJumpTime);
  FreeAndNil(FrmPreferences);
  FreeAndNil(FrmIPTV);
  FreeAndNil(FrmOpenMedia);
  if FIPTVRecordingResolve<>nil then FIPTVRecordingResolve.Cancel;
  FIPTVRecordingResolve:=nil;
  if FIPTVRecorder<>nil then FIPTVRecorder.Close;
  FreeAndNil(FIPTVRecorder);
  FIPTVRecordingJobs:=nil;

  if FMediaPlayer <> nil then
  begin
    try
      libvlc_media_player_stop(FMediaPlayer);
      libvlc_media_player_set_hwnd(FMediaPlayer, nil);
      libvlc_media_player_release(FMediaPlayer);
    except
    end;
    FMediaPlayer := nil;
  end;

  FreeAndNil(FGPUShader);

  if FCurrentMedia <> nil then
  begin
    try
      libvlc_media_release(FCurrentMedia);
    except
    end;
    FCurrentMedia := nil;
  end;

  if FVlcInstance <> nil then
  begin
    try
      libvlc_release(FVlcInstance);
    except
    end;
    FVlcInstance := nil;
  end;

  if Assigned(FImports) then
  begin
    for var Request in FImports do Request.Cancel;
    FImports.Free;
    FImports := nil;
  end;
  FreeAndNil(FManualSubtitles);
  if Assigned(FGeneratedSubtitles) then
  begin
    for var GeneratedPath in FGeneratedSubtitles do System.SysUtils.DeleteFile(GeneratedPath);
    FreeAndNil(FGeneratedSubtitles);
  end;
  FreeAndNil(FPlaylistPaths);
  FStalkerTimer.Enabled := False;
  FStalkerRequest := nil;
  FIPTVRecoveryActive := False;
  FIPTVConnection := nil;
  FreeAndNil(FIPTVRecovery);
  FreeAndNil(FIPTVFiniteMedia);
  if IPTVSubsystemReady and not CloseIPTVUserState(1500) then
  begin
    GlobalLog('IPTV viewing changes could not be committed or journaled.');
    MessageBox(0,'Some IPTV viewing changes could not be saved. Check free disk space and the library data directory.',
      'IPTV save error',MB_OK or MB_ICONERROR);
  end;
  ShutdownIPTVTasks(3000);
  FreeAndNil(FIPTVPolicyRefs);
  FreeAndNil(FIPTVPlaybackOptions);
  FreeAndNil(FIPTVPlaybackURLs);
  FreeAndNil(FIPTVResumeKeys);
  FreeAndNil(FStalkerSources);
  FreeAndNil(FPlaylistOptions);
  if Assigned(FPlatformCacheFiles) then
  begin
    for var CachedFile in FPlatformCacheFiles do System.SysUtils.DeleteFile(CachedFile);
    FreeAndNil(FPlatformCacheFiles);
  end;
  UnloadLibVLC;
  if Assigned(FSplashBitmap) then
  begin
    FSplashBitmap.Free;
    FSplashBitmap := nil;
  end;
  PostQuitMessage(0);
end;

procedure TFrmMain.LoadSplashScreen;
var
  ResStream: TResourceStream;
  MemHandle: HGLOBAL;
  MemPtr: Pointer;
  Stream: IStream;
  TempBmp: TGPBitmap;
  G: TGPGraphics;
begin
  if Assigned(FSplashBitmap) then
  begin
    FSplashBitmap.Free;
    FSplashBitmap := nil;
  end;

  if FindResource(HInstance, PChar('SPLASH_SCREEN'), RT_RCDATA) = 0 then Exit;
  try
    ResStream := TResourceStream.Create(HInstance, 'SPLASH_SCREEN', RT_RCDATA);
    try
      MemHandle := GlobalAlloc(GMEM_MOVEABLE, ResStream.Size);
      if MemHandle = 0 then Exit;
      MemPtr := GlobalLock(MemHandle);
      if MemPtr <> nil then
      begin
        Move(ResStream.Memory^, MemPtr^, ResStream.Size);
        GlobalUnlock(MemHandle);
      end
      else
      begin
        GlobalFree(MemHandle);
        Exit;
      end;

      if Succeeded(CreateStreamOnHGlobal(MemHandle, True, Stream)) then
      begin
        TempBmp := TGPBitmap.Create(Stream);
        try
          if TempBmp.GetLastStatus = Ok then
          begin
            FSplashBitmap := TGPBitmap.Create(TempBmp.GetWidth, TempBmp.GetHeight, PixelFormat32bppARGB);
            G := TGPGraphics.Create(FSplashBitmap);
            try
              G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
              G.SetInterpolationMode(InterpolationModeNearestNeighbor); // a 1:1 copy
              G.DrawImage(TempBmp, 0, 0, TempBmp.GetWidth, TempBmp.GetHeight);
            finally
              G.Free;
            end;
          end;
        finally
          TempBmp.Free;
          Stream := nil;
        end;
      end
      else GlobalFree(MemHandle);
    finally
      ResStream.Free;
    end;
  except
    on E: Exception do
      FSplashBitmap := nil;
  end;
end;

procedure TFrmMain.PaintVideoSplashScreen(DC: HDC; const ClientRect: TRect);
var
  W, H: Integer;
  MemDC: HDC;
  MemBmp, OldBmp: HBITMAP;
  G: TGPGraphics;
  SolidBrush: TGPSolidBrush;
  ImgW, ImgH, Scale, DrawW, DrawH, DrawX, DrawY: Single;
begin
  W := ClientRect.Right - ClientRect.Left;
  H := ClientRect.Bottom - ClientRect.Top;
  if (W <= 0) or (H <= 0) then Exit;

  MemDC := CreateCompatibleDC(DC);
  MemBmp := CreateCompatibleBitmap(DC, W, H);
  OldBmp := SelectObject(MemDC, MemBmp);
  try
    G := TGPGraphics.Create(MemDC);
    try
      SolidBrush := TGPSolidBrush.Create(MakeColor(255, 4, 18, 36));
      try
        G.FillRectangle(SolidBrush, 0, 0, W, H);
      finally
        SolidBrush.Free;
      end;

      if Assigned(FSplashBitmap) and (FSplashBitmap.GetLastStatus = Ok) then
      begin
        ImgW := FSplashBitmap.GetWidth;
        ImgH := FSplashBitmap.GetHeight;
        if (ImgW > 0) and (ImgH > 0) then
        begin
          Scale := Max(W / ImgW, H / ImgH);
          DrawW := ImgW * Scale;
          DrawH := ImgH * Scale;
          DrawX := (W - DrawW) / 2;
          DrawY := (H - DrawH) / 2;

          G.SetSmoothingMode(SmoothingModeAntiAlias); G.SetSmoothingMode(SmoothingModeAntiAlias8x8);
          if FInteractiveSizing then
            G.SetInterpolationMode(InterpolationModeBilinear)
          else
            G.SetInterpolationMode(InterpolationModeHighQualityBicubic);
          G.SetPixelOffsetMode(PixelOffsetModeHighQuality);
          G.DrawImage(FSplashBitmap, DrawX, DrawY, DrawW, DrawH);
        end;
      end;
    finally
      G.Free;
    end;
    if not FIsFullscreen and not FFloatingPlayback then
      PaintPictureCorners(MemDC, W, H, MulDiv(PictureRadius, CurrentPPI, 96));

    BitBlt(DC, 0, 0, W, H, MemDC, 0, 0, SRCCOPY);
  finally
    SelectObject(MemDC, OldBmp);
    DeleteObject(MemBmp);
    DeleteDC(MemDC);
  end;
end;

procedure TFrmMain.VideoDropWndProc(var Msg: TMessage);
var
  PS: TPaintStruct;
  PaintDC: HDC;
  IsPlaying: Boolean;
  State: libvlc_state_t;
begin
  if Msg.Msg = WM_VIDEO_EFFECT_FRAME then
  begin
    if not FClosing and FGPUShaderActive and Assigned(FGPUShader) then
      FGPUShader.RenderPendingFrame;
    Msg.Result := 0;
    Exit;
  end;
  if Msg.Msg = WM_DROPFILES then
  begin
    WMDropFiles(TWMDropFiles(Msg));
    Exit;
  end;

  IsPlaying := False;
  if (FMediaPlayer <> nil) and Assigned(libvlc_media_player_get_state) then
  begin
    State := libvlc_media_player_get_state(FMediaPlayer);
    IsPlaying := State in [libvlc_Opening, libvlc_Buffering, libvlc_Playing, libvlc_Paused];
  end;

  if (not IsPlaying) and (not FIsAudioOnly) and (FSplashBitmap <> nil) then
  begin
    if Msg.Msg = WM_ERASEBKGND then
    begin
      Msg.Result := 1;
      Exit;
    end
    else if (Msg.Msg = WM_PAINT) or (Msg.Msg = WM_PRINTCLIENT) then
    begin
      PaintDC := HDC(Msg.WParam);
      if (Msg.Msg = WM_PAINT) and (PaintDC = 0) then
        PaintDC := BeginPaint(pnlVideo.Handle, PS);
      try
        if PaintDC <> 0 then PaintVideoSplashScreen(PaintDC, pnlVideo.ClientRect);
      finally
        if (Msg.Msg = WM_PAINT) and (Msg.WParam = 0) then EndPaint(pnlVideo.Handle, PS);
      end;
      Msg.Result := 0;
      Exit;
    end;
  end;

  if Assigned(FOldVideoWndProc) then
    FOldVideoWndProc(Msg);
end;

procedure TFrmMain.RootDropWndProc(var Msg: TMessage);
begin
  if Msg.Msg = WM_DROPFILES then WMDropFiles(TWMDropFiles(Msg))
  else if Assigned(FOldRootWndProc) then FOldRootWndProc(Msg);
end;

procedure TFrmMain.ContainerDropWndProc(var Msg: TMessage);
begin
  if Msg.Msg = WM_DROPFILES then
    WMDropFiles(TWMDropFiles(Msg))
  else if Assigned(FOldContainerWndProc) then
    FOldContainerWndProc(Msg);
  if Msg.Msg = WM_SIZE then UpdatePictureFrame;
end;

procedure TFrmMain.PlaylistDropWndProc(var Msg: TMessage);
begin
  if Msg.Msg = WM_DROPFILES then
    WMDropFiles(TWMDropFiles(Msg))
  else if Assigned(FOldPlaylistWndProc) then
    FOldPlaylistWndProc(Msg);
  // The number beside the heading follows the list.
  case Msg.Msg of
    LB_ADDSTRING, LB_INSERTSTRING, LB_DELETESTRING, LB_RESETCONTENT:
      if not FClosing and Assigned(cardPlaylist) and cardPlaylist.HandleAllocated then
      begin
        var Head := Rect(0, 0, cardPlaylist.Width, MulDiv(50, CurrentPPI, 96));
        InvalidateRect(cardPlaylist.Handle, @Head, True);
      end;
  end;
end;

// Only a real broadcast is live. A film or an episode is not, even while its
// length is still unknown.
function TFrmMain.OnAir(CurrentTime, Duration: Int64): Boolean;
begin
  if FCurrentMedia = nil then Exit(False);
  if FTimeShiftSession <> nil then Exit(True);
  if (Duration > 0) or (FIPTVResumeKey <> '') then Exit(False);
  if FPlatformMedia.StableID <> '' then Exit(FPlatformMedia.IsLive);
  var Finite: Boolean;
  if (FActiveIPTVPolicyKey <> '') and FIPTVFiniteMedia.TryGetValue(FActiveIPTVPolicyKey, Finite) then Exit(not Finite);
  if (FStalkerPlaybackGeneration <> 0) and (FStalkerPlaybackGeneration = FPlatformRequest) then Exit(True);
  // A bare address says nothing about itself: one that plays on without a length is a broadcast.
  Result := IsHTTPReference(FCurrentFile) and (CurrentTime > FMediaStartMS + 3000);
end;

procedure TFrmMain.ShowAirState(State: libvlc_state_t; AtEdge: Boolean);
begin
  if State = libvlc_Paused then lblTimeDisplay.SetLive(Translate('Paused'), False)
  else lblTimeDisplay.SetLive(Translate('LIVE'), AtEdge and (State = libvlc_Playing));
end;

procedure TFrmMain.UpdatePlaybackTimeDisplay(CurrentTime, Duration: Int64);
begin
  if FTimeShiftSession <> nil then
  begin
    var Window := FTimeShiftSession.Snapshot;
    var Lag := Int64(0);
    if FTimeShiftPlayback <> nil then Lag := TimeShiftDelayMS;
    Lag := EnsureRange(Lag, Int64(0), Window.WindowMilliseconds);
    var Text := FormatTime(Window.WindowMilliseconds - Lag) + ' / ' + FormatTime(Window.WindowMilliseconds);
    lblTime.Caption := Text;
    if Assigned(modernSeekBar) then modernSeekBar.Enabled := Window.CanSeek;
    if Assigned(lblTimeDisplay) then
    begin
      lblTimeDisplay.Caption := Text;
      if FMediaPlayer = nil then ShowAirState(libvlc_Stopped)
      else ShowAirState(libvlc_media_player_get_state(FMediaPlayer), Lag < 1500);
    end;
    Exit;
  end;
  var HasMedia := FCurrentMedia <> nil;
  var NoLength := HasMedia and (Duration <= 0) and
    ((FStalkerPlaybackGeneration = FPlatformRequest) and (FStalkerPlaybackGeneration <> 0) or
     StartsText('http://', FCurrentFile) or StartsText('https://', FCurrentFile));
  var CanSeek := (HasMedia or (FPCMContinuity <> nil)) and (not NoLength or not Assigned(libvlc_media_player_is_seekable) or
    ((FMediaPlayer <> nil) and (libvlc_media_player_is_seekable(FMediaPlayer) <> 0))) and
    (StoppedLocalLength <= 0);
  if Assigned(modernSeekBar) and (modernSeekBar.Enabled <> CanSeek) then
    modernSeekBar.Enabled := CanSeek;
  // Open the preview decoder once per local video while it plays, so the
  // first hover (even a still pointer right after opening) is instant.
  // Warm counts only once the decoder really holds a picture of this file:
  // a refused first attempt (size not parsed yet) is retried, not forgotten.
  if (FSeekWarmFile = '?' + FCurrentFile) and (FSeekDecoder <> nil) and FSeekDecoder.HasFrame then
    FSeekWarmFile := FCurrentFile; // '?' + file: requested, picture not there yet
  if (FSeekWarmFile <> FCurrentFile) and (GetTickCount64 >= FSeekWarmNext) and HasMedia and not NoLength and (Duration > 0) and
     (FMediaPlayer <> nil) and (libvlc_media_player_get_state(FMediaPlayer) = libvlc_Playing) and
     // The film's own first picture comes first; a real hover does not wait.
     (CurrentTime > FMediaStartMS + 40) and
     not FSeekHoverActive and not PlayerSafeMode and not FIsAudioOnly and (FPCMContinuity = nil) and
     (FTimeShiftSession = nil) and (FCurrentFile <> '') and not FCurrentFile.Contains('://') and
     FileExists(FCurrentFile) then
  begin
    FSeekWarmFile := '?' + FCurrentFile;
    FSeekWarmNext := GetTickCount64 + 700;
    if FSeekDecoder = nil then
    begin
      FSeekDecoder := TSeekPreview.Create(imgSeekPreview);
      FSeekDecoder.OnChanged := SeekPreviewChanged;
    end;
    FSeekDecoder.RequestSource(BuildSeekPreviewRequest(Duration div 2, Duration));
  end;
  // A pointer already resting on the bar when the video becomes seekable gets
  // its preview now instead of waiting for the next mouse movement. A hover
  // whose first request was refused (file still opening/buffering, video size
  // not parsed yet) is re-sent here until a picture arrives; before, only a
  // mouse movement sent it again (owner: still pointer never got a picture).
  var SeekRetry := FSeekHoverActive and FSeekPictureCapable and
    ((FSeekDecoder = nil) or not FSeekDecoder.HasFrame or
     (Abs(FSeekDecoder.ImagePositionMS - FSeekHoverTarget) > 1500));
  if (FDockStyle = dsFill) and SeekRetry and CanSeek and HasMedia and not NoLength and (Duration > 0) then
    DockFillHover(cardBottomDock.ScreenToClient(FSeekHoverPoint).X)
  else if CanSeek and (not FSeekHoverActive or SeekRetry) and HasMedia and not NoLength and (Duration > 0) and
     Assigned(modernSeekBar) and modernSeekBar.Visible and IsWindowVisible(Handle) then
  begin
    var Cursor := Mouse.CursorPos;
    var BarRect := TRect.Create(modernSeekBar.ClientToScreen(Point(0, 0)),
      modernSeekBar.ClientToScreen(Point(modernSeekBar.Width, modernSeekBar.Height)));
    if PtInRect(BarRect, Cursor) and (modernSeekBar.Parent <> nil) and (WindowFromPoint(Cursor) = modernSeekBar.Parent.Handle) then
    begin
      var Edge := MulDiv(10, modernSeekBar.CurrentPPI, 96);
      var TrackW := modernSeekBar.Width - 2 * Edge;
      if TrackW > 0 then
        OnSeekBarHover(modernSeekBar,
          EnsureRange((Cursor.X - BarRect.Left - Edge) / TrackW, 0.0, 1.0), Cursor);
    end;
  end;

  var ClockText := FormatTime(Max(Int64(0), CurrentTime));
  var PlainTime := ClockText;
  var IsLive := OnAir(CurrentTime, Duration);
  var State := libvlc_Stopped;
  if FMediaPlayer <> nil then State := libvlc_media_player_get_state(FMediaPlayer);
  if not NoLength then PlainTime := ClockText + ' / ' + FormatTime(Max(Int64(0), Duration));
  if not IsLive then lblTime.Caption := PlainTime
  else if State = libvlc_Paused then lblTime.Caption := Translate('Paused') + '  '#$2022'  ' + ClockText
  else lblTime.Caption := Translate('LIVE') + '  '#$2022'  ' + ClockText;

  if not Assigned(lblTimeDisplay) then Exit;
  var DisplayTime := PlainTime;
  if not IsLive and FShowRemainingTime and (Duration > CurrentTime) then
    DisplayTime := ClockText + ' / -' + FormatTime(Duration - Max(Int64(0), CurrentTime));
  if lblTimeDisplay.Caption <> DisplayTime then lblTimeDisplay.Caption := DisplayTime;
  lblTimeDisplay.Font.Color := DP_COLOR_MUTED;
  if IsLive then ShowAirState(State) else lblTimeDisplay.SetLive('', False);
  if Max(120, MulDiv(lblTimeDisplay.RequiredWidth, 96, CurrentPPI)) <> FTimeLabelW then
    RepositionModernControls;
end;

procedure TFrmMain.OnTimeDisplayClick(Sender: TObject);
begin
  if (FMediaPlayer = nil) or (FCurrentMedia = nil) then Exit;
  var Duration := libvlc_media_player_get_length(FMediaPlayer);
  if Duration > 0 then FShowRemainingTime := not FShowRemainingTime;
  UpdatePlaybackTimeDisplay(libvlc_media_player_get_time(FMediaPlayer), Duration);
end;


procedure TFrmMain.NextChapter;
var
  Count, Cur: Integer;
begin
  if (FMediaPlayer = nil) or not Assigned(libvlc_media_player_get_chapter_count) then
  begin
    mnuNextClick(nil);
    Exit;
  end;
  Count := libvlc_media_player_get_chapter_count(FMediaPlayer);
  if Count > 0 then
  begin
    Cur := -1;
    if Assigned(libvlc_media_player_get_chapter) then
      Cur := libvlc_media_player_get_chapter(FMediaPlayer);
    if (Cur + 1 < Count) and Assigned(libvlc_media_player_next_chapter) then
    begin
      libvlc_media_player_next_chapter(FMediaPlayer);
      ShowOSD(Format('Next Chapter (%d / %d)', [Cur + 2, Count]));
    end
    else
      mnuNextClick(nil);
  end
  else
    mnuNextClick(nil);
end;

procedure TFrmMain.PreviousChapter;
var
  Count, Cur: Integer;
begin
  if (FMediaPlayer = nil) or not Assigned(libvlc_media_player_get_chapter_count) then
  begin
    mnuPreviousClick(nil);
    Exit;
  end;
  Count := libvlc_media_player_get_chapter_count(FMediaPlayer);
  if Count > 0 then
  begin
    Cur := -1;
    if Assigned(libvlc_media_player_get_chapter) then
      Cur := libvlc_media_player_get_chapter(FMediaPlayer);
    if (Cur > 0) and Assigned(libvlc_media_player_previous_chapter) then
    begin
      libvlc_media_player_previous_chapter(FMediaPlayer);
      ShowOSD(Format('Previous Chapter (%d / %d)', [Cur, Count]));
    end
    else
      mnuPreviousClick(nil);
  end
  else
    mnuPreviousClick(nil);
end;

procedure TFrmMain.EnsureVideoAdjustEnabled;
begin
  if (FMediaPlayer <> nil) and Assigned(libvlc_video_get_adjust_int) and Assigned(libvlc_video_set_adjust_int) then
  begin
    if libvlc_video_get_adjust_int(FMediaPlayer, libvlc_adjust_Enable) = 0 then
      libvlc_video_set_adjust_int(FMediaPlayer, libvlc_adjust_Enable, 1);
  end;
end;

procedure TFrmMain.PlayNextFileInFolder;
var
  Dir, CurName, Ext: string;
  Files: TStringList;
  SearchRec: TSearchRec;
  Idx: Integer;
begin
  if (FCurrentFile = '') or (Pos('://', FCurrentFile) > 0) then Exit;
  if MediaPathNeedsBackgroundIO(FCurrentFile) then
  begin ShowOSD('Choose network media through the playlist or library. Folder-neighbor scanning is disabled for this source.'); Exit; end;
  if not FileExists(FCurrentFile) then Exit;
  Dir := IncludeTrailingPathDelimiter(ExtractFilePath(FCurrentFile));
  CurName := ExtractFileName(FCurrentFile);
  Files := TStringList.Create;
  try
    Files.Sorted := True;
    Files.Duplicates := dupIgnore;
    if FindFirst(Dir + '*.*', faAnyFile and not faDirectory, SearchRec) = 0 then
    begin
      try
        repeat
          Ext := LowerCase(ExtractFileExt(SearchRec.Name));
          if MatchText(Ext, ['.mp4', '.mkv', '.avi', '.mov', '.wmv', '.flv', '.webm', '.ts', '.m2ts', '.vob',
                             '.3gp', '.mpg', '.mpeg', '.ogv', '.mp3', '.flac', '.wav', '.aac', '.m4a', '.ogg',
                             '.wma', '.opus', '.alac', '.aiff', '.ape']) then
            Files.Add(SearchRec.Name);
        until FindNext(SearchRec) <> 0;
      finally
        FindClose(SearchRec);
      end;
    end;

    Idx := Files.IndexOf(CurName);
    if (Idx >= 0) and (Idx < Files.Count - 1) then
    begin
      PlayFile(Dir + Files[Idx + 1]);
      ShowOSD('Next File: ' + Files[Idx + 1]);
    end
    else if Idx = Files.Count - 1 then
      ShowOSD('End of folder');
  finally
    Files.Free;
  end;
end;

procedure TFrmMain.PlayPrevFileInFolder;
var
  Dir, CurName, Ext: string;
  Files: TStringList;
  SearchRec: TSearchRec;
  Idx: Integer;
begin
  if (FCurrentFile = '') or (Pos('://', FCurrentFile) > 0) then Exit;
  if MediaPathNeedsBackgroundIO(FCurrentFile) then
  begin ShowOSD('Choose network media through the playlist or library. Folder-neighbor scanning is disabled for this source.'); Exit; end;
  if not FileExists(FCurrentFile) then Exit;
  Dir := IncludeTrailingPathDelimiter(ExtractFilePath(FCurrentFile));
  CurName := ExtractFileName(FCurrentFile);
  Files := TStringList.Create;
  try
    Files.Sorted := True;
    Files.Duplicates := dupIgnore;
    if FindFirst(Dir + '*.*', faAnyFile and not faDirectory, SearchRec) = 0 then
    begin
      try
        repeat
          Ext := LowerCase(ExtractFileExt(SearchRec.Name));
          if MatchText(Ext, ['.mp4', '.mkv', '.avi', '.mov', '.wmv', '.flv', '.webm', '.ts', '.m2ts', '.vob',
                             '.3gp', '.mpg', '.mpeg', '.ogv', '.mp3', '.flac', '.wav', '.aac', '.m4a', '.ogg',
                             '.wma', '.opus', '.alac', '.aiff', '.ape']) then
            Files.Add(SearchRec.Name);
        until FindNext(SearchRec) <> 0;
      finally
        FindClose(SearchRec);
      end;
    end;

    Idx := Files.IndexOf(CurName);
    if Idx > 0 then
    begin
      PlayFile(Dir + Files[Idx - 1]);
      ShowOSD('Previous File: ' + Files[Idx - 1]);
    end
    else if Idx = 0 then
      ShowOSD('Start of folder');
  finally
    Files.Free;
  end;
end;

procedure TFrmMain.ReopenLastClosedFile;
var
  Ini: TAppSettings;
  List: TStringList;
  Path: string;
begin
  Ini := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  List := TStringList.Create;
  try
    Ini.ReadSectionValues('RecentMedia', List);
    if List.Count > 0 then
    begin
      Path := List.ValueFromIndex[0];
      if (Path <> '') and (Path.Contains('://') or MediaPathNeedsBackgroundIO(Path) or FileExists(Path)) then
      begin
        PlayFile(Path);
        ShowOSD('Reopened: ' + ExtractFileName(Path));
      end;
    end
    else
      ShowOSD('No recent media to reopen');
  finally
    List.Free;
    Ini.Free;
  end;
end;

procedure TFrmMain.CycleAudioTrack;
var
  Tracks, Cur: Plibvlc_track_description_t;
  CurId, NextId, FirstId: Integer;
  FoundCurrent: Boolean;
  TrackName: string;
begin
  if LeavePCMForAction(procedure begin CycleAudioTrack;end) then Exit;
  if (FMediaPlayer = nil) or not Assigned(libvlc_audio_get_track_description) or not Assigned(libvlc_audio_set_track) then Exit;
  CurId := -1;
  if Assigned(libvlc_audio_get_track) then
    CurId := libvlc_audio_get_track(FMediaPlayer);
  Tracks := libvlc_audio_get_track_description(FMediaPlayer);
  if Tracks = nil then Exit;
  try
    Cur := Tracks;
    FirstId := -1;
    NextId := -1;
    FoundCurrent := False;
    TrackName := '';
    while Cur <> nil do
    begin
      if FirstId = -1 then FirstId := Cur^.i_id;
      if FoundCurrent then
      begin
        NextId := Cur^.i_id;
        if Cur^.psz_name <> nil then TrackName := UTF8ToString(Cur^.psz_name);
        Break;
      end;
      if Cur^.i_id = CurId then
        FoundCurrent := True;
      Cur := Cur^.p_next;
    end;
    if NextId = -1 then
    begin
      NextId := FirstId;
      if (Tracks <> nil) and (Tracks^.psz_name <> nil) then
        TrackName := UTF8ToString(Tracks^.psz_name);
    end;
    if NextId <> -1 then
    begin
      if TrackName = '' then TrackName := Format('Track %d', [NextId]);
      ApplyAudioTrackChoice(NextId,TrackName);
    end;
  finally
    if Assigned(libvlc_track_description_list_release) then
      libvlc_track_description_list_release(Tracks);
  end;
end;

procedure TFrmMain.CycleAudioChannel;
const
  ChannelNames: array[1..5] of string = ('Stereo', 'Reverse Stereo', 'Left Only', 'Right Only', 'Dolby Surround');
var
  Cur, NextCh: Integer;
begin
  if LeavePCMForAction(procedure begin CycleAudioChannel;end) then Exit;
  if FMediaPlayer = nil then Exit;
  Cur := FSettings.ChannelMode;
  if (Cur < 1) or (Cur > 5) then
  begin
    if Assigned(libvlc_audio_get_channel) then
      Cur := libvlc_audio_get_channel(FMediaPlayer)
    else
      Cur := 1;
  end;
  NextCh := Cur + 1;
  if (NextCh < 1) or (NextCh > 5) then NextCh := 1;

  ApplyAudioChannelChoice(NextCh,ChannelNames[NextCh]);
end;

procedure TFrmMain.CycleSubtitleTrack;
var
  Tracks, Cur: Plibvlc_track_description_t;
  CurId, NextId, FirstId: Integer;
  FoundCurrent: Boolean;
  SubName: string;
begin
  if (FMediaPlayer = nil) or not Assigned(libvlc_video_get_spu_description) or not Assigned(libvlc_video_set_spu) then Exit;
  CurId := -1;
  if Assigned(libvlc_video_get_spu) then
    CurId := libvlc_video_get_spu(FMediaPlayer);
  Tracks := libvlc_video_get_spu_description(FMediaPlayer);
  if Tracks = nil then Exit;
  try
    Cur := Tracks;
    FirstId := -1;
    NextId := -1;
    FoundCurrent := False;
    SubName := '';
    while Cur <> nil do
    begin
      if FirstId = -1 then FirstId := Cur^.i_id;
      if FoundCurrent then
      begin
        NextId := Cur^.i_id;
        if Cur^.psz_name <> nil then SubName := UTF8ToString(Cur^.psz_name);
        Break;
      end;
      if Cur^.i_id = CurId then
        FoundCurrent := True;
      Cur := Cur^.p_next;
    end;
    if NextId = -1 then
    begin
      NextId := FirstId;
      if (Tracks <> nil) and (Tracks^.psz_name <> nil) then
        SubName := UTF8ToString(Tracks^.psz_name);
    end;
    if NextId <> -1 then
    begin
      libvlc_video_set_spu(FMediaPlayer, NextId);
      if SubName = '' then SubName := Format('Subtitle %d', [NextId]);
      ShowOSD('Subtitle: ' + SubName);
    end;
  finally
    if Assigned(libvlc_track_description_list_release) then
      libvlc_track_description_list_release(Tracks);
  end;
end;

procedure TFrmMain.CycleAspectRatio;
const
  Ratios: array[0..7] of string = ('Default', '16:9', '4:3', '16:10', '21:9', '2.35:1', '2.39:1', '1:1');
var
  CurRatio: string;
  I, NextIdx: Integer;
begin
  CurRatio := FSettings.AspectRatio;
  if CurRatio = '' then CurRatio := 'Default';
  NextIdx := 0;
  for I := 0 to High(Ratios) do
  begin
    if SameText(Ratios[I], CurRatio) then
    begin
      NextIdx := (I + 1) mod Length(Ratios);
      Break;
    end;
  end;
  ApplyAspectRatio(Ratios[NextIdx]);
  if Assigned(cboAspect) then cboAspect.Text := Ratios[NextIdx];
end;

procedure TFrmMain.ToggleDeinterlace;
const
  Modes: array[0..4] of string = ('', 'yadif', 'yadif2x', 'bob', 'linear');
  ModeLabels: array[0..4] of string = ('OFF', 'yadif (1x)', 'yadif2x', 'bob', 'linear');
var
  CurMode, NextMode: Integer;
  Store: TAppSettings;
begin
  if FMediaPlayer = nil then Exit;
  CurMode := FSettings.Deinterlace;
  if (CurMode < 0) or (CurMode > 4) then CurMode := 0;
  NextMode := (CurMode + 1) mod 5;
  FSettings.Deinterlace := NextMode;

  if NextMode = 0 then
    libvlc_video_set_deinterlace(FMediaPlayer, nil)
  else
    libvlc_video_set_deinterlace(FMediaPlayer, PAnsiChar(AnsiString(Modes[NextMode])));

  ShowOSD('Deinterlace: ' + ModeLabels[NextMode]);

  Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try
    Store.WriteInteger('Video', 'Deinterlace', NextMode);
  finally
    Store.Free;
  end;
end;

procedure TFrmMain.CycleCropGeometry;
const
  Crops: array[0..5] of string = ('Default', '16:9', '4:3', '16:10', '2.21:1', '2.35:1');
var
  CurCrop: string;
  I, NextIdx: Integer;
begin
  if FMediaPlayer = nil then Exit;
  CurCrop := FSettings.Crop;
  if CurCrop = '' then CurCrop := 'Default';
  NextIdx := 0;
  for I := 0 to High(Crops) do
  begin
    if SameText(Crops[I], CurCrop) then
    begin
      NextIdx := (I + 1) mod Length(Crops);
      Break;
    end;
  end;
  FSettings.Crop := Crops[NextIdx];
  if Crops[NextIdx] = 'Default' then
    libvlc_video_set_crop_geometry(FMediaPlayer, nil)
  else
    libvlc_video_set_crop_geometry(FMediaPlayer, PAnsiChar(LibVLCRatio(Crops[NextIdx])));
  ShowOSD('Crop: ' + Crops[NextIdx]);
end;

procedure TFrmMain.QueueMediaFiles(const Sources: TStrings);
begin
  if not FClosing and Assigned(FImports) and (Sources.Count > 0) then FImports.Enqueue(ImportMedia(Sources));
end;

procedure TFrmMain.ProcessMediaImports;
var Paths, Subtitles: TStringList;
begin
  if not Assigned(FImports) then Exit;
  while (FImports.Count > 0) and FImports.Peek.Finished do
  begin
    var Request := FImports.Dequeue;
    Paths := Request.CopyPaths;
    Subtitles := TStringList.Create;
    try
      var First := FPlaylistPaths.Count;
      lstPlaylist.Items.BeginUpdate;
      try
        for var Path in Paths do
          if MatchText(LowerCase(ExtractFileExt(Path)), ['.srt', '.ass', '.ssa', '.vtt', '.sub', '.idx']) then
            Subtitles.Add(Path)
          else
          begin
            FPlaylistPaths.Add(Path);
            lstPlaylist.Items.Add(ExtractFileName(Path));
          end;
      finally lstPlaylist.Items.EndUpdate; end;
      if (FPlaylistPaths.Count > First) and (FPlayNextImport or (FCurrentPlaylistIndex < 0) or
          not (libvlc_media_player_get_state(FMediaPlayer) in [libvlc_Playing, libvlc_Paused])) then
      begin
        FPlayNextImport := False;
        PlayMediaAtIndex(First);
      end;
      FManualSubtitles.AddStrings(Subtitles);
      if Request.ErrorText <> '' then ShowOSD(Request.ErrorText)
      else if Paths.Count = 0 then ShowOSD('No playable media found in the dropped source.');
    finally Subtitles.Free; Paths.Free; end;
  end;
end;

procedure TFrmMain.WMDropFiles(var Msg: TWMDropFiles);
var Sources: TStringList; Path: string; Len: Integer;
begin
  Sources := TStringList.Create;
  try
    try
      for var I := 0 to Integer(DragQueryFile(Msg.Drop, $FFFFFFFF, nil, 0)) - 1 do
      begin
        Len := DragQueryFile(Msg.Drop, I, nil, 0);
        if Len = 0 then Continue;
        SetLength(Path, Len);
        DragQueryFile(Msg.Drop, I, PChar(Path), Len + 1);
        Sources.Add(Path);
      end;
    finally DragFinish(Msg.Drop); end;
    if Sources.Count = 1 then
      ShowOSD(Translate('Opening: ') + ExtractFileName(Sources[0]))
    else if Sources.Count > 1 then
      ShowOSD(Format(Translate('Queued %d items'), [Sources.Count]));
    FPlayNextImport := True;
    if (Sources.Count = 1) and (Sources[0]<>'') and
       (Sources[0].Contains('://') or MediaPathNeedsBackgroundIO(Sources[0]) or FileExists(Sources[0])) and
       (not MediaPathNeedsBackgroundIO(Sources[0]) or IsLocalMediaExtension(ExtractFileExt(Sources[0]))) and
       not MatchText(LowerCase(ExtractFileExt(Sources[0])),
         ['.srt', '.ass', '.ssa', '.vtt', '.sub', '.idx', '.m3u', '.m3u8', '.pls', '.xspf']) then
    begin
      FPlayNextImport := False;
      FPlaylistPaths.Add(Sources[0]);
      lstPlaylist.Items.Add(ExtractFileName(Sources[0]));
      PlayMediaAtIndex(FPlaylistPaths.Count - 1);
    end
    else
      QueueMediaFiles(Sources);
  finally Sources.Free; end;
end;

function TFrmMain.SeekPreviewStatus:string;
begin
  if FSeekDecoder=nil then Result:='preview: idle; hover a seekable video' else Result:=FSeekDecoder.DiagnosticState;
end;

procedure TFrmMain.ShowOSD(const AText: string);
begin
  {$IFDEF QA_HOOK}
  // QA builds only: mirror OSD text to a file so the private-desktop harness can read it.
  if (AText <> '') and (GetEnvironmentVariable('VLCQA_OSDLOG') <> '') then
    try TFile.AppendAllText(GetEnvironmentVariable('VLCQA_OSDLOG'), FormatDateTime('hh:nn:ss ', Now) + AText + sLineBreak, TEncoding.UTF8); except end;
  {$ENDIF}
  if (AText = '') or FClosing or FFloatingPlayback or not FSettings.ShowOSD or FSuppressTransientOSD then Exit;
  if not FSettings.ShowSpeedOSD and StartsText('Speed:', AText) then Exit;
  ShowVideoTextOSD(pnlVideo, LocalizeMessageText(AText));
  if Assigned(lblOSD) then lblOSD.Visible := False;
end;

function PreferencesStamp:string;
const Sections:array[0..7] of string=('General','Interface','Playback','Video','Audio','Subtitles','Network','Associations');
var Store:TAppSettings; Values:TStringList;
begin
  Result:=''; Store:=TAppSettings.Create(ExtractFilePath(ParamStr(0))+'VLCModern.ini');
  Values:=TStringList.Create;
  try
    for var Section in Sections do
    begin
      Values.Clear; Store.ReadSectionValues(Section,Values); Values.Sort;
      Result:=Result+Section+#10+Values.Text;
    end;
  finally Values.Free; Store.Free; end;
end;

procedure TFrmMain.ReloadPlayerPreferences;
begin
  FSettings := TPlayerSettings.Load(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  var GlobalAudio:=FSettings;
  if FAudioProfileActive and FAudioGlobalReady then
  begin
    if AudioSettingsEquivalent(GlobalAudio,FAudioGlobalSettings) then
      ApplyAudioDeviceProfile(FActiveAudioProfile,FSettings)
    else
    begin
      FAudioProfileActive:=False; FAudioProfilePending:=False; FAudioDelayPending:=False; FAudioProfileDelay:=0;
      FActiveAudioProfile:=Default(TAudioDeviceProfile); // explicit edits win
    end;
  end;
  if FAudioGlobalReady and (GlobalAudio.AudioPassthrough<>FAudioGlobalSettings.AudioPassthrough) then
    FAudioPCMOverride:=False; // an explicit changed preference wins
  FAudioGlobalSettings:=GlobalAudio; FAudioGlobalReady:=True;
  if FAudioRoute.FallbackActive or FAudioPCMOverride then FSettings.AudioPassthrough:=False;
  ApplySafeSessionPreferences;
  FPreferencesDirty:=FPreferencesStamp<>PreferencesStamp;
  ConfigureTextOSD(FSettings.OSDDuration, FSettings.OSDFontSize);
  FVideoPreferencesApplied := False;
  FAudioPreferencesApplied := False;
  FAfterPlayback := FSettings.AfterPlayback;
  var PrevLight := PlayerLightTheme;
  InitializePlayerAppearance;
  if PrevLight <> PlayerLightTheme then
  begin
    ApplyPlayerAppearance(Self);
    for var I := 0 to ComponentCount - 1 do
      if Components[I] is TModernCardPanel then
      begin
        TModernCardPanel(Components[I]).CardColor := DP_COLOR_SURFACE;
        TModernCardPanel(Components[I]).BorderColor := DP_COLOR_BORDER;
      end;
    ApplySeekPreviewTheme;
    if Assigned(FrmIPTV) then
    begin
      ApplyPlayerAppearance(FrmIPTV);
      for var I := 0 to FrmIPTV.ComponentCount - 1 do
        if FrmIPTV.Components[I] is TModernCardPanel then
        begin
          TModernCardPanel(FrmIPTV.Components[I]).CardColor := DP_COLOR_SURFACE;
          TModernCardPanel(FrmIPTV.Components[I]).BorderColor := DP_COLOR_BORDER;
        end;
      if FrmIPTV.HandleAllocated then
        RedrawWindow(FrmIPTV.Handle, nil, 0, RDW_INVALIDATE or RDW_ALLCHILDREN);
    end;
    if Assigned(FrmPreferences) then
    begin
      ApplyPlayerAppearance(FrmPreferences);
      if FrmPreferences.HandleAllocated then
        RedrawWindow(FrmPreferences.Handle, nil, 0, RDW_INVALIDATE or RDW_ALLCHILDREN);
    end;
    RedrawWindow(Handle, nil, 0, RDW_INVALIDATE or RDW_ALLCHILDREN);
  end;
end;

function TFrmMain.EnsurePlaybackEngine: Boolean;
var Args: TArray<PAnsiChar>; Key: string; NewInstance: Plibvlc_instance_t;
    NewPlayer: Plibvlc_media_player_t; Volume, Muted: Integer;
begin
  var Options := FSettings.EngineOptions;
  {$IFDEF QA_HOOK}
  // QA builds only: write the final mixed PCM (after every audio filter) to a
  // WAV file instead of a sound device, so effects can be measured offline.
  var QAAudioFile := GetEnvironmentVariable('VLCQA_AFILE');
  if QAAudioFile <> '' then
    Options := Options + [UTF8String('--aout=afile'), UTF8String('--audiofile-file=' + QAAudioFile),
      UTF8String('--audiofile-format=s16'), UTF8String('--audiofile-channels=2'),
      UTF8String('--file-logging'), UTF8String('--logfile=' + QAAudioFile + '.log'),
      UTF8String('--log-verbose=2'), UTF8String('--verbose=2')];
  if QAAudioFile <> '' then
  begin
    for var I := High(Options) downto 0 do
      if Options[I] = '--quiet' then Delete(Options, I, 1);
    var Dump := TStringList.Create;
    try
      for var Option in Options do Dump.Add(UTF8ToString(Option));
      Dump.SaveToFile(QAAudioFile + '.opts');
    finally Dump.Free; end;
  end;
  {$ENDIF}
  // Opt-in diagnostics: VLCM_PLATFORM_TRACE=<file> also writes the engine log beside it.
  var EngineTrace := GetEnvironmentVariable('VLCM_PLATFORM_TRACE');
  if EngineTrace <> '' then
  begin
    for var I := High(Options) downto 0 do
      if Options[I] = '--quiet' then Delete(Options, I, 1);
    Options := Options + [UTF8String('--file-logging'), UTF8String('--logfile=' + EngineTrace + '.vlc.log'),
      UTF8String('--log-verbose=2'), UTF8String('--verbose=2')];
  end;
  Key := '';
  SetLength(Args, Length(Options));
  for var I := 0 to High(Options) do
  begin
    Args[I] := PAnsiChar(Options[I]);
    Key := Key + UTF8ToString(Options[I]) + #10;
  end;
  if (FMediaPlayer <> nil) and (Key = FEngineOptionsKey) then Exit(True);
  // A recorder borrows this instance. Apply new engine options only after its
  // recording or URL resolution completes; changing settings must not interrupt it.
  if (FVlcInstance<>nil) and (FMediaPlayer<>nil) and
    (((FIPTVRecorder<>nil) and FIPTVRecorder.Busy) or
     ((FIPTVRecordingResolve<>nil) and not FIPTVRecordingResolve.Cancelled)) then Exit(True);
  Result := False;
  if not Assigned(libvlc_new) or not Assigned(libvlc_media_player_new) then Exit;
  if Length(Args) = 0 then NewInstance := libvlc_new(0, nil)
  else NewInstance := libvlc_new(Length(Args), @Args[0]);
  if NewInstance = nil then Exit;
  NewPlayer := libvlc_media_player_new(NewInstance);
  if NewPlayer = nil then
  begin libvlc_release(NewInstance); Exit; end;
  Volume := FSettings.StartupVolume;
  Muted := 0;
  if FMediaPlayer <> nil then
  begin
    Volume := libvlc_audio_get_volume(FMediaPlayer);
    if Volume < 0 then Volume := FSettings.StartupVolume;
    Muted := libvlc_audio_get_mute(FMediaPlayer);
  end;
  if FPendingVolume >= 0 then Volume := FPendingVolume;
  // The idle recorder must forget its borrowed pointer before this instance
  // is released. A later due job recreates it against the replacement lazily.
  EndRecordingStalkerPulse;
  if FIPTVRecordingResolve<>nil then FIPTVRecordingResolve.Cancel;
  FIPTVRecordingResolve:=nil;
  FreeAndNil(FIPTVRecorder);
  FreeAndNil(FSeekDecoder);
  if FMediaPlayer <> nil then libvlc_media_player_release(FMediaPlayer);
  if FVlcInstance <> nil then libvlc_release(FVlcInstance);
  FVlcInstance := NewInstance;
  FMediaPlayer := NewPlayer;
  if FGPUShaderActive and Assigned(FGPUShader) then FGPUShader.AttachToPlayer(FMediaPlayer);
  FEngineOptionsKey := Key;
  // The player's own empty "audio-filter" variable hides the engine option;
  // without this no audio effect (night mode, karaoke, surround...) is applied.
  for var AudioOption in FSettings.AudioOptions do
    if AudioOption.StartsWith('audio-filter=') then
      LibVLCSetPlayerAudioFilter(FMediaPlayer, Copy(AudioOption, Length('audio-filter=') + 1, MaxInt));
  libvlc_video_set_mouse_input(FMediaPlayer, 0);
  libvlc_video_set_key_input(FMediaPlayer, 0);
  libvlc_audio_set_mute(FMediaPlayer, Ord(Muted = 1));
  FPendingVolume := Volume;
  Result := True;
end;

procedure TFrmMain.ApplyAudioEffects;
begin
  if LeavePCMForAction(procedure begin ApplyAudioEffects;end) then Exit;
  ReloadPlayerPreferences;
  if (FMediaPlayer=nil) or (FCurrentMedia=nil) then Exit;
  if not AudioEffectsPermitted and Assigned(libvlc_media_player_set_equalizer) then
    libvlc_media_player_set_equalizer(FMediaPlayer,nil);
  if not (libvlc_media_player_get_state(FMediaPlayer) in [libvlc_Playing,libvlc_Paused]) then Exit;
  var Position:=Max(Int64(0),libvlc_media_player_get_time(FMediaPlayer));
  var Paused:=libvlc_media_player_get_state(FMediaPlayer)=libvlc_Paused;
  var IsPlatform:=FPlatformMedia.OriginalURL<>'';
  var CanSeek:=libvlc_media_player_is_seekable(FMediaPlayer)<>0;
  RestartCurrentMedia;
  if not IsPlatform then
  begin
    if CanSeek then FPendingResume:=Position;
    FDeferredPause:=Paused;
  end;
end;

procedure TFrmMain.JumpSeconds(Seconds: Integer);
var Current, Target, Duration: Int64;
begin
  if FMediaPlayer = nil then Exit;
  if FPendingSeek >= 0 then Current := FPendingSeek
  else Current := Max(Int64(0), PlaybackPositionMS);
  Target := Max(Int64(0), Current + Int64(Seconds) * 1000);
  Duration := PlaybackDurationMS;
  if Duration > 0 then Target := Min(Target, Duration);
  SeekTo(Target);
  ShowOSD(Format('%s%d s   %s', [IfThen(Target >= Current, '+', ''), (Target - Current) div 1000, FormatTime(Target)]));
end;

procedure TFrmMain.tmrOSDTimer(Sender: TObject);
begin
  tmrOSD.Enabled := False;
  lblOSD.Visible := False;
end;

function TFrmMain.FormatTime(AMilliseconds: Int64): string;
var
  TotalSec, H, M, S: Int64;
begin
  if AMilliseconds < 0 then AMilliseconds := 0;
  TotalSec := AMilliseconds div 1000;
  H := TotalSec div 3600;
  M := (TotalSec mod 3600) div 60;
  S := TotalSec mod 60;
  if H > 0 then
    Result := Format('%.2d:%.2d:%.2d', [H, M, S])
  else
    Result := Format('%.2d:%.2d', [M, S]);
end;

// Saved position of a local file, 0 when there is nothing worth resuming.
function TFrmMain.SavedLocalPosition(const Path: string): Int64;
var State: TFilePlaybackState;
begin
  if (Path = '') or Path.Contains('://') or (FSettings.ResumeMode = 2) then Exit(0);
  if ResumeStore.LoadState(Path, State) and (State.Position > 15000) then Exit(State.Position);
  var Ini := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try Result := Ini.ReadInteger('Positions', ExtractFileName(Path), 0);
  finally Ini.Free; end;
  if Result <= 15000 then Result := 0;
end;

// The last value given to a media wins, so a retained media can restart at
// another position, or at zero.
// Resume on the picture LibVLC can show at once (at most 15 s earlier).
function TFrmMain.ResumeStartPosition(const Path: string; PositionMS: Int64): Int64;
var StartMS: Int64;
begin
  Result := PositionMS;
  if (PositionMS <= 0) or Path.Contains('://') or MediaPathNeedsBackgroundIO(Path) then Exit;
  var Extension := ExtractFileExt(Path);
  if (MatchText(Extension, ['.mp4', '.m4v', '.mov']) and MP4QuickStart(Path, PositionMS, 15000, StartMS)) or
    (MatchText(Extension, ['.mkv', '.webm']) and MKVQuickStart(Path, PositionMS, 15000, StartMS)) then
    Result := StartMS;
end;

procedure TFrmMain.SetMediaStartTime(PositionMS: Int64);
begin
  if (PositionMS <= 0) and (FMediaStartMS <= 0) then Exit;
  FMediaStartMS := Max(Int64(0), PositionMS);
  FStartShown := FMediaStartMS > 0;
  var Option := UTF8Encode(':start-time=' + FormatFloat('0.000', FMediaStartMS / 1000, TFormatSettings.Invariant));
  libvlc_media_add_option(FCurrentMedia, PAnsiChar(Option));
end;

procedure TFrmMain.OpenChosenFile(const Path: string; Options: TStrings);
begin
  FPlaylistPaths.Add(Path);
  lstPlaylist.Items.Add(ExtractFileName(Path));
  PlayMediaAtIndex(FPlaylistPaths.Count - 1, Options);
end;

// Runs in a worker of the bridge, so it holds values only, never the form.
function StalkerNewLink(const Portal, MAC, Command: string): TBridgeNewLink;
begin
  Result := function(const Cancel: TFunc<Boolean>): string
    begin Result := ResolveStalkerURL(Portal, MAC, Command, Cancel); end;
end;

procedure TFrmMain.PlayFile(const AFilePath: string; AOptions: TStrings;
  const SourceURL: string; NativeGeometry: Boolean; const MediaName, IPTVResumeKey, IPTVPolicyKey: string);
var
  Finite: Boolean;
  Utf8Path: UTF8String;
  StoredOptions: TStringList;
begin
  FTimeShiftDeferredOpen:=nil;
  if FCloseAfterPremiumJobs then Exit;
  if FPlaybackRuntimePending then
  begin
    FInitialPlaybackScheduled:=True;
    var CopiedOptions:TArray<string>:=nil;
    if AOptions<>nil then CopiedOptions:=AOptions.ToStringArray;
    var Prepared:=FPreparedPlatformMedia;var HavePrepared:=FPreparedPlatformValid;
    FPlaybackDeferredOpen:=procedure
      begin
        var Options:TStringList:=nil;
        try
          if Length(CopiedOptions)>0 then begin Options:=TStringList.Create;Options.AddStrings(CopiedOptions);end;
          FPreparedPlatformMedia:=Prepared;FPreparedPlatformValid:=HavePrepared;
          try PlayFile(AFilePath,Options,SourceURL,NativeGeometry,MediaName,IPTVResumeKey,IPTVPolicyKey);
          finally FPreparedPlatformValid:=False;FPreparedPlatformMedia:=Default(TPlatformResolvedMedia);end;
        finally Options.Free;end;
      end;
    ShowOSD('Verifying the playback components in the background...');Exit;
  end;
  if not FPlaybackStartupReady then
  begin ShowOSD('Import a matching playback runtime in Optional component versions, then restart.');Exit;end;
  if FPCMContinuity<>nil then
  begin
    var CopiedOptions:TArray<string>:=nil;
    if AOptions<>nil then CopiedOptions:=AOptions.ToStringArray;
    var Prepared:=FPreparedPlatformMedia;var HavePrepared:=FPreparedPlatformValid;
    var Later:TProc:=procedure
      begin
        var Options:TStringList:=nil;
        try
          if Length(CopiedOptions)>0 then begin Options:=TStringList.Create;Options.AddStrings(CopiedOptions);end;
          FPreparedPlatformMedia:=Prepared;FPreparedPlatformValid:=HavePrepared;
          try PlayFile(AFilePath,Options,SourceURL,NativeGeometry,MediaName,IPTVResumeKey,IPTVPolicyKey);
          finally FPreparedPlatformValid:=False;FPreparedPlatformMedia:=Default(TPlatformResolvedMedia);end;
        finally Options.Free;end;
      end;
    if DeferUntilPCMStops(Later) then Exit;
  end;
  if (FIsolatedPlayer<>nil) and not FIsolatedPlayer.IsIdle then
  begin ShowOSD('Close the isolated player before opening another source in the main player.');Exit;end;
  FClosureDeferredAction:=nil;
  FPCMLastSource:='';ClearDecodedFrame(False);
  FIPTVAutoplayPortalPending:=False;
  FDeferredPause:=False;
  if (IPTVPolicyKey<>'') and not IPTVPolicyAllowed(IPTVPolicyKey) then Exit;
  if (FMultiviewWindow<>nil) and not FMultiviewWindow.Idle then
  begin ShowOSD('Close the multiview tiles before returning to the main player.'); Exit; end;
  if not SameText(AFilePath, FCurrentFile) then FLocalRecordingFile := '';
  if not PlaybackPluginsInstalled then
  begin
    ShowOSD('Install playback plugins in Settings > Playback Components.');
    Exit;
  end;
  if not EnsurePlaybackEngine then
  begin
    ShowOSD('Playback could not start. Check Settings > Playback Components.');
    Exit;
  end;

  var BackgroundIdentity:=MediaPathNeedsBackgroundIO(AFilePath);
  // UNC/mapped/unknown devices open through VLC without a VCL filesystem
  // probe. A disconnected share must not freeze this controller preflight.
  if (Pos('://', AFilePath) = 0) and not BackgroundIdentity and not FileExists(AFilePath) then
  begin
    ShowOSD('File not found: ' + ExtractFileName(AFilePath));
    Exit;
  end;
  SavePlaybackPosition;
  OnSeekBarLeave(nil);
  if (FTimeShiftSession<>nil) or (FTimeShiftPlayback<>nil) then StopLocalTimeShift;
  if (FTimeShiftDraining<>nil) and not FTimeShiftDraining.InputStopped and
    (IPTVPolicyKey<>'') then
  begin
    var CopiedOptions:TArray<string>:=nil;
    if AOptions<>nil then CopiedOptions:=AOptions.ToStringArray;
    FTimeShiftDeferredRequest:=FPlatformRequest;
    FTimeShiftDeferredOpen:=procedure
      begin
        var Options:TStringList:=nil;
        try
          if Length(CopiedOptions)>0 then
          begin
            Options:=TStringList.Create;
            Options.AddStrings(CopiedOptions);
          end;
          PlayFile(AFilePath,Options,SourceURL,NativeGeometry,MediaName,IPTVResumeKey,IPTVPolicyKey);
        finally Options.Free;end;
      end;
    ShowOSD('Waiting for the previous timeshift connection to close...');
    Exit;
  end;
  if FLocalNextTask<>nil then FLocalNextTask.Cancel;
  FLocalNextPending:=False;
  FSeriesSkipKey:=LocalSeriesKey(AFilePath);
  FSeriesSkip:=ReadSeriesSkipRule(FSeriesSkipKey);
  var Descriptor:=Default(TMediaDescriptor);
  Descriptor.Location:=AFilePath; Descriptor.OriginalLocation:=SourceURL;
  Descriptor.Title:=MediaName; Descriptor.SourceID:=FActiveIPTVPolicy.Scope;
  Descriptor.Kind:=msLocal;
  if AFilePath.Contains('://') then Descriptor.Kind:=msNetwork;
  if IPTVPolicyKey<>'' then begin Descriptor.Kind:=msIPTV; Descriptor.ContentID:=IPTVResumeKey; end;
  if FPreparedPlatformValid then
  begin
    Descriptor.Kind:=msPlatform; Descriptor.ContentID:=FPreparedPlatformMedia.StableID;
    Descriptor.Location:=FPreparedPlatformMedia.URL; Descriptor.AudioLocation:=FPreparedPlatformMedia.AudioURL;
    Descriptor.OriginalLocation:=FPreparedPlatformMedia.OriginalURL; Descriptor.Title:=FPreparedPlatformMedia.Title;
    Descriptor.IsLive:=FPreparedPlatformMedia.IsLive; Descriptor.Seekable:=FPreparedPlatformMedia.IsSeekable;
    Descriptor.Height:=FPreparedPlatformMedia.Height; Descriptor.FPS:=FPreparedPlatformMedia.FPS;
    Descriptor.UserAgent:=FPreparedPlatformMedia.UserAgent; Descriptor.Referrer:=FPreparedPlatformMedia.Referrer;
    Descriptor.AudioUserAgent:=FPreparedPlatformMedia.AudioUserAgent; Descriptor.AudioReferrer:=FPreparedPlatformMedia.AudioReferrer;

  end
  else
  begin
    if (SourceURL='') and TYtDlpResolver.IsSupportedSiteUrl(AFilePath) then Descriptor.Kind:=msPlatform;
    if (Descriptor.Kind<>msPlatform) or not FPlatformOverride.AppliesTo(AFilePath) then
      FPlatformOverride.Clear;
    if AFilePath<>FPlatformRestoreURL then
    begin FPlatformRestoreMS:=0; FPlatformRestorePause:=False; FPlatformRestoreURL:=''; end;

  end;
  if not FDecoderRetryOpening then begin FDecoderFallback.Reset; FDecoderOverride:=''; end;
  if not SameText(FCurrentFile,AFilePath) then FEffectsSDRConfirmed:=False;
  if (IPTVPolicyKey='') or (IPTVPolicyKey<>FIPTVTrackedPolicyKey) then
  begin
    if FIPTVFailoverTask<>nil then FIPTVFailoverTask.Cancel;
    Inc(FIPTVFailoverSerial);
    FIPTVFailoverPending:=False; FIPTVExpectedAutoItem:='';
    FIPTVTrackedEntry:=Default(TLibraryEntry); FIPTVTrackedPolicyKey:='';
    if FIPTVFailover<>nil then FIPTVFailover.Reset;
  end;
  Inc(FPlatformRequest);
  FPlatformRecoveryBudget.Complete(FPlatformMedia.StableID);
  TYtDlpResolver.CancelPending;
  TOpenSubtitlesDownloader.CancelPending;
  if FSubtitleMergeTask<>nil then FSubtitleMergeTask.Cancel;
  EndStalkerPulse;
  if FIPTVStateTask <> nil then FIPTVStateTask.Cancel;
  if (SourceURL = '') and IsPlatformPlaylistURL(AFilePath) then
  begin
    // a playlist page opens the chooser (play one or queue all) instead of failing as a video
    TThread.ForceQueue(nil, procedure begin if not FClosing then BrowsePlatformPlaylist(False, AFilePath); end);
    Exit;
  end;
  if (SourceURL = '') and TYtDlpResolver.IsSupportedSiteUrl(AFilePath) then
  begin
    // Save the old identity before replacing it. Do not let old native frames
    // or a second save write their position into the new platform identity.
    libvlc_media_player_stop(FMediaPlayer);
    FPlaybackStarted:=False; FPendingResume:=0; FPendingSeek:=-1;
    FIPTVConnection:=nil; FIPTVRecoveryActive:=False;
    FPlatformMedia:=Default(TPlatformResolvedMedia);
    FPlatformRenewUsed:=False; FPlatformRenewing:=False; FPlatformLastMS:=0;
    FPlaybackSession.BeginRequest(Descriptor,True);
    var Request := FPlatformRequest;
    var OrigUrl := AFilePath;
    var Alive: TFunc<Boolean> := FPremiumAlive;
    // The next queue item may already be resolved in the background.
    var Ready: TPlatformResolvedMedia;
    if TYtDlpResolver.TakePrefetched(OrigUrl, CurrentPlatformPolicy(OrigUrl), Ready) then
    begin
      if GetEnvironmentVariable('VLCM_PLATFORM_TRACE')<>'' then
        try TFile.AppendAllText(GetEnvironmentVariable('VLCM_PLATFORM_TRACE'),
          FormatDateTime('hh:nn:ss.zzz',Now)+' prefetch hit'+sLineBreak,TEncoding.UTF8); except end;
      TThread.ForceQueue(nil, procedure
        begin
          if Alive() and (Request=FPlatformRequest) then PlayResolvedPlatform(Ready);
        end);
      Exit;
    end;
    ShowOSD('Preparing video via yt-dlp...');
    PlatformRuntimeNotice := ShowComponentDownload;
    TYtDlpResolver.ResolvePlaybackAsync(OrigUrl, CurrentPlatformPolicy(OrigUrl),
      TPlatformPlaybackComplete(procedure(const Resolved: TPlatformResolvedMedia; const ErrorMsg: string; Success: Boolean)
      begin
        if not Alive() or (Request<>FPlatformRequest) then Exit;
        if FComponentNotice then begin FComponentNotice := False; HidePlaybackOSD; end;
        if Success then PlayResolvedPlatform(Resolved)
        else begin
          FPlaybackSession.Fail(FPlaybackSession.Ticket,'platform_resolve_failed');
          // A short OSD line was missed by users; keep the failure on screen.
          var Failure := Translate('Online video')+': '+Translate(ErrorMsg);
          TThread.ForceQueue(nil, procedure
            begin
              if Alive() and (Request=FPlatformRequest) then PlayerMessage(Failure);
            end);
        end;
      end));
    Exit;
  end;
  OnSeekBarLeave(nil);
  FManualSubtitles.Clear;
  if AOptions <> nil then
  begin
    StoredOptions := TStringList.Create;
    StoredOptions.Assign(AOptions);
    FPlaylistOptions.AddOrSetValue(AFilePath, StoredOptions);
  end;
  var PreviousIPTVLease:=FIPTVConnection;
  if not PrepareIPTVPlayback(IPTVPolicyKey,IPTVResumeKey,AFilePath.Contains('://')) then Exit;
  var ActivePolicy := Default(TIPTVPolicyReference);
  if not FIPTVPolicyRefs.TryGetValue(IPTVPolicyKey,ActivePolicy) and
    (IPTVPolicyKey=FActiveIPTVPolicyKey) then ActivePolicy := FActiveIPTVPolicy;
  FActiveIPTVPolicy := ActivePolicy;
  FActiveIPTVPolicyKey := IPTVPolicyKey;
  Descriptor.SourceID:=ActivePolicy.Scope;
  if FPreparedPlatformValid then
  begin
    FPlatformMedia:=FPreparedPlatformMedia;
    if not FPlaybackSession.Resolve(FPlaybackSession.Ticket,Descriptor) then FPlaybackSession.BeginRequest(Descriptor,False);
  end
  else
  begin
    FPlatformMedia:=Default(TPlatformResolvedMedia);
    FPlatformRenewUsed:=False; FPlatformRenewing:=False; FPlatformLastMS:=0;
    FPlaybackSession.BeginRequest(Descriptor,False);
  end;
  // A new source starts in VLC's native output; effect eligibility is media-specific.
  if FGPUShaderActive and not SameText(FCurrentFile,AFilePath) then
  begin
    libvlc_media_player_stop(FMediaPlayer);
    libvlc_video_set_callbacks(FMediaPlayer,nil,nil,nil,nil);
    libvlc_video_set_format_callbacks(FMediaPlayer,nil,nil);
    FGPUShaderActive:=False;
    if FGPUShader<>nil then begin FGPUShader.Flags:=[];FGPUShader.ReleaseDevice;end;
    if mnuGPUAnime4K<>nil then mnuGPUAnime4K.Checked:=False;
    if mnuGPUCAS<>nil then mnuGPUCAS.Checked:=False;
    if mnuGPUDeband<>nil then mnuGPUDeband.Checked:=False;
    if mnuGPUACES<>nil then mnuGPUACES.Checked:=False;
    if mnuGPUCRT<>nil then mnuGPUCRT.Checked:=False;
  end;
  AttachVideoInput(Handle, pnlVideo.Handle);

  var NewSource := not SameText(FCurrentFile, AFilePath);
  var ReopeningStopped := (FCurrentFile <> '') and
    (libvlc_media_player_get_state(FMediaPlayer) in [libvlc_Stopped, libvlc_Ended]);
  if FCurrentMedia <> nil then
  begin
    try
      try libvlc_media_player_stop(FMediaPlayer);
      finally libvlc_media_release(FCurrentMedia);end;
    except
    end;
    FCurrentMedia := nil;
  end
  else if PreviousIPTVLease<>nil then libvlc_media_player_stop(FMediaPlayer);
  PreviousIPTVLease:=nil;

  if Assigned(FPlatformCacheFiles) and not SameText(FCurrentFile, AFilePath) then
  begin
    var CacheIndex := FPlatformCacheFiles.IndexOf(FCurrentFile);
    if (CacheIndex >= 0) and System.SysUtils.DeleteFile(FCurrentFile) then
      FPlatformCacheFiles.Delete(CacheIndex);
  end;

  FPendingResume := 0;
  FPendingSeek := -1;
  if not EnsurePlaybackEngine then
  begin
    ShowOSD('The selected playback settings could not initialize.');
    Exit;
  end;
  FPlaybackStarted := False;
  FLocalPlaybackKey:='';
  CancelIPTVTasks('premium:local-identity');
  if not AFilePath.Contains('://') then
  begin
    if BackgroundIdentity then
    begin
      var IdentitySource:=AFilePath; var IdentityRequest:=FPlatformRequest;
      var IdentityAlive:TFunc<Boolean>:=FPremiumAlive;
      try
        ScheduleIPTVTask('premium:local-identity',tpBackground,
          procedure(const Cancel:IIPTVCancelToken)
          begin
            if Cancel.Cancelled or not IdentityAlive() then Exit;
            var FileKey:string; var FileSize,FileModified:Int64;
            // A Windows SMB attribute request is cancellable only between OS
            // calls. Never wait for it on the UI thread or start another pool.
            if not ReadMediaFileIdentity(IdentitySource,FileKey,FileSize,FileModified) or
              Cancel.Cancelled or not IdentityAlive() then Exit;
            TThread.Queue(nil,TThreadProcedure(procedure
              begin
                if not IdentityAlive() or Cancel.Cancelled then Exit;
                if (IdentityRequest<>FPlatformRequest) or
                  not SameText(IdentitySource,FCurrentFile) then Exit;
                FLocalPlaybackKey:=FileKey;
                LoadAutomaticEpisodeMarkers(IdentitySource,IdentityRequest);
              end));
          end);
      except
        // Optional history identity may remain absent; native playback still
        // reports the actual result of opening the selected file.
      end;
    end
    else
    begin
      var FileSize,FileModified:Int64;
      ReadMediaFileIdentity(AFilePath,FLocalPlaybackKey,FileSize,FileModified);
    end;
  end;
  FOpeningSkipped := False;
  FEndingSkipped := False;
  FAudioPreferencesApplied := False;
  FAudioDelayPending:=FAudioProfileActive;
  FPlaybackFailed := False;
  FVideoPreferencesApplied := False;
  FSeekGestureActive := False;
  if NewSource then begin FPrimarySubtitlePath := ''; FSecondarySubtitlePath := ''; end;
  // Reopening a stopped source starts a new video session, even for the same path.
  if NewSource or ReopeningStopped then
  begin
    FNativeVideoGeometry := NativeGeometry or (FCurrentFile <> '');
    if (FPanScanZoom <> 1.0) or (FPanScanX <> 0) or (FPanScanY <> 0) then
    begin
      FPanScanZoom := 1.0;
      FPanScanX := 0;
      FPanScanY := 0;
      pnlVideo.Align := alClient;
    end;
  end
  else if NativeGeometry then
    FNativeVideoGeometry := True;
  FCurrentFile := AFilePath;
  if not BackgroundIdentity then LoadAutomaticEpisodeMarkers(AFilePath,FPlatformRequest);
  FIPTVResumeKey := IPTVResumeKey;
  FIPTVTracksApplied:=False; FIPTVNextPending:=False;
  FIPTVUserProfile := IPTVActiveProfile;
  LoadIPTVPlaybackState;
  FOnlineVideoURL := '';
  FOnlineVideoAgent := '';
  FOnlineVideoTitle := '';
  var DisplayPath := AFilePath;
  if SourceURL <> '' then DisplayPath := SourceURL;
  var DisplayName := MediaDisplayName(AFilePath);
  if MediaName <> '' then DisplayName := MediaName;
  if MediaName = '' then AddRecentMedia(DisplayPath);
  if MediaName <> '' then DisplayPath := MediaName;
  GlobalLog('Playback started: ' + RedactIPTVDiagnostic(DisplayPath));
  FATime := -1;
  FBTime := -1;

  Utf8Path := UTF8Encode(AFilePath);
  // YouTube throttles VLC's open-ended range reads; carry finite googlevideo
  // files through a local chunked bridge. Any failure keeps the direct URL.
  FPlatformBridgeVideo := nil; FPlatformBridgeAudio := nil;
  if FPreparedPlatformValid and (GetEnvironmentVariable('VLCM_NO_STREAM_BRIDGE') = '') then
  begin
    if PlatformStreamNeedsBridge(AFilePath, FPreparedPlatformMedia.Protocol, FPreparedPlatformMedia.IsLive,
        FPreparedPlatformMedia.Cookie) and
      StartPlatformStreamBridge(AFilePath, FPreparedPlatformMedia.UserAgent, FPreparedPlatformMedia.Referrer,
        FPlatformBridgeVideo, FPreparedPlatformMedia.Cookie) then
      Utf8Path := UTF8Encode(FPlatformBridgeVideo.URL);
    if (FPreparedPlatformMedia.AudioURL <> '') and
      PlatformStreamNeedsBridge(FPreparedPlatformMedia.AudioURL, FPreparedPlatformMedia.AudioProtocol, FPreparedPlatformMedia.IsLive) then
      StartPlatformStreamBridge(FPreparedPlatformMedia.AudioURL, FPreparedPlatformMedia.UserAgent,
        FPreparedPlatformMedia.Referrer, FPlatformBridgeAudio);
  end
  // A film of a TV source: its links often lead to an address that works once,
  // so a seek or a resume needs the link itself again.
  else if (IPTVResumeKey <> '') and IsHTTPReference(AFilePath) and not IsHLSReference(AFilePath) and
    (GetEnvironmentVariable('VLCM_NO_STREAM_BRIDGE') = '') then
  begin
    var Agent := 'VLC/3.0.24 LibVLC/3.0.24'; var Referrer := '';
    if FSettings.UserAgent <> '' then Agent := FSettings.UserAgent;
    if FPlaylistOptions.TryGetValue(AFilePath, StoredOptions) then
      for var Option in StoredOptions do
        if Option.StartsWith(':http-user-agent=') then Agent := Copy(Option, Length(':http-user-agent=') + 1, MaxInt)
        else if Option.StartsWith(':http-referrer=') then Referrer := Copy(Option, Length(':http-referrer=') + 1, MaxInt);
    if StartFilmBridge(AFilePath, Agent, Referrer, FPlatformBridgeVideo) then
      Utf8Path := UTF8Encode(FPlatformBridgeVideo.URL);
  end
  // A channel: servers end the connection now and then, and the player would
  // stand still until it is opened again.
  else if (IPTVResumeKey = '') and FIPTVRecoveryActive and IsHTTPReference(AFilePath) and not IsHLSReference(AFilePath) and
    not (FIPTVFiniteMedia.TryGetValue(IPTVPolicyKey, Finite) and Finite) and
    (GetEnvironmentVariable('VLCM_NO_STREAM_BRIDGE') = '') then
  begin
    var Agent := 'VLC/3.0.24 LibVLC/3.0.24'; var Referrer := '';
    if FSettings.UserAgent <> '' then Agent := FSettings.UserAgent;
    if FPlaylistOptions.TryGetValue(AFilePath, StoredOptions) then
      for var Option in StoredOptions do
        if Option.StartsWith(':http-user-agent=') then Agent := Copy(Option, Length(':http-user-agent=') + 1, MaxInt)
        else if Option.StartsWith(':http-referrer=') then Referrer := Copy(Option, Length(':http-referrer=') + 1, MaxInt);
    var NewLink: TBridgeNewLink := nil;
    var Portal: TStalkerPlaylistSource;
    if FStalkerSources.TryGetValue(IPTVPolicyKey, Portal) then
      NewLink := StalkerNewLink(Portal.Portal, Portal.MAC, Portal.Command);
    if StartLiveBridge(AFilePath, Agent, Referrer, NewLink, FPlatformBridgeVideo) then
      Utf8Path := UTF8Encode(FPlatformBridgeVideo.URL);
  end;

  FMediaStartMS := 0; FStartShown := False;
  if Pos('://', AFilePath) > 0 then
    FCurrentMedia := libvlc_media_new_location(FVlcInstance, PAnsiChar(Utf8Path))
  else
    FCurrentMedia := libvlc_media_new_path(FVlcInstance, PAnsiChar(Utf8Path));

  if FCurrentMedia <> nil then
  begin
    try
      // Re-verify HWND is cleanly attached before playback
      if pnlVideo.HandleAllocated and not FGPUShaderActive then
        libvlc_media_player_set_hwnd(FMediaPlayer, Pointer(pnlVideo.Handle));

      if not Assigned(FrmEffects) and (FSettings.Equalizer or FSettings.VideoAdjust) then
        FrmEffects := TFrmEffects.Create(Self);
      var StreamAgent := '';
      if FPlaylistOptions.TryGetValue(AFilePath, StoredOptions) then
        for var Option in StoredOptions do
          if Option.StartsWith(':http-user-agent=') then
            StreamAgent := Copy(Option, Length(':http-user-agent=') + 1, MaxInt);
      FSettings.ApplyMedia(FCurrentMedia, AFilePath.Contains('://'), StreamAgent, AFilePath);
      var AudioBackendResult:=-1;
      FAudioNativeEndpoints:=False;
      {$IFDEF QA_HOOK}
      if GetEnvironmentVariable('VLCQA_AFILE')<>'' then
        AudioBackendResult:=libvlc_audio_output_set(FMediaPlayer,'afile')
      else
      {$ENDIF}
      case FSettings.AudioOutput of
        0,1: begin
          AudioBackendResult:=libvlc_audio_output_set(FMediaPlayer,'mmdevice');
          FAudioNativeEndpoints:=AudioBackendResult=0;
        end;
        2: AudioBackendResult:=libvlc_audio_output_set(FMediaPlayer,'directsound');
        3: AudioBackendResult:=libvlc_audio_output_set(FMediaPlayer,'waveout');
      end;
      if AudioBackendResult<>0 then ShowOSD('The requested audio backend is unavailable; the runtime will use its available output.');

      if FPlaylistOptions.TryGetValue(AFilePath, StoredOptions) then
        for var Option in StoredOptions do
        begin
          if Option.StartsWith(':http-user-agent=') then Continue;
          // The usual reserve of a channel gives way to the one chosen in Settings.
          if (Option = ':network-caching=1500') and (FSettings.BufferPreset <> 1) then Continue;
          var Utf8Option := UTF8Encode(Option);
          libvlc_media_add_option(FCurrentMedia, PAnsiChar(Utf8Option));
        end;
      if FIPTVRecoveryActive and (FIPTVRecovery.NetworkCachingMS>1000) then
      begin
        var AdaptiveOption := UTF8Encode(':network-caching='+UIntToStr(FIPTVRecovery.NetworkCachingMS));
        libvlc_media_add_option(FCurrentMedia,PAnsiChar(AdaptiveOption));
      end;
      if FDecoderOverride<>'' then
      begin
        var DecodeOption:=UTF8Encode(':avcodec-hw='+FDecoderOverride);
        libvlc_media_add_option(FCurrentMedia,PAnsiChar(DecodeOption));
      end;
      if FPreparedPlatformValid and (FPreparedPlatformMedia.AudioURL<>'') then
      begin
        if not Assigned(libvlc_media_slaves_add) then
        begin FPlaybackFailed:=True; ShowOSD('The installed VLC runtime cannot attach separate audio before playback.'); Exit; end;
        var AudioURI:=UTF8Encode(FPreparedPlatformMedia.AudioURL);
        if FPlatformBridgeAudio<>nil then AudioURI:=UTF8Encode(FPlatformBridgeAudio.URL);
        if libvlc_media_slaves_add(FCurrentMedia,1,4,PAnsiChar(AudioURI))<>0 then
        begin FPlaybackFailed:=True; ShowOSD('The selected audio stream could not be attached.'); Exit; end;
      end;
      // Open a resumed local file at its saved position. Opening at zero and
      // seeking a moment later showed the start of the film first.
      var OpenAtMS: Int64 := 0;
      if (FNetResumeMS = 0) and (IPTVResumeKey = '') and not AFilePath.Contains('://') and
        (FSettings.ResumeMode = 0) then 
        OpenAtMS := ResumeStartPosition(AFilePath, SavedLocalPosition(AFilePath));
      // A film of a TV source opens where it was left, too: after a drop at the
      // last picture, otherwise at the position saved in the library.
      if (IPTVResumeKey <> '') and not IsHLSReference(AFilePath) then
        if (FNetResumeMS > 0) and (FCurrentPlaylistIndex >= 0) and (FCurrentPlaylistIndex < FPlaylistPaths.Count) and
          (FPlaylistPaths[FCurrentPlaylistIndex] = FNetResumeKey) then OpenAtMS := FNetResumeMS
        else if (FNetResumeMS = 0) and (FResumeAheadKey = IPTVResumeKey) and FSettings.SaveHistory then
          OpenAtMS := FResumeAheadMS;
      FResumeAheadKey := '';
      SetMediaStartTime(OpenAtMS);
      libvlc_media_player_set_media(FMediaPlayer, FCurrentMedia);
      libvlc_video_set_aspect_ratio(FMediaPlayer, nil);
      libvlc_video_set_crop_geometry(FMediaPlayer, nil);
      libvlc_video_set_scale(FMediaPlayer, 0);
      if Assigned(libvlc_audio_output_device_set) then
      begin
        var DeviceID:=UTF8Encode(FSettings.AudioDeviceID);
        if FAudioRoute.FallbackActive then DeviceID:='';
        if DeviceID='' then libvlc_audio_output_device_set(FMediaPlayer,nil,nil)
        else libvlc_audio_output_device_set(FMediaPlayer,nil,PAnsiChar(DeviceID));
        if not FAudioRoute.FallbackActive then FAudioRoute.Request(FSettings.AudioDeviceID,GetTickCount64);
      end;
      if (FActiveRendererIndex>=0) and (FRendererItems<>nil) and
        (FActiveRendererIndex<FRendererItems.Count) and Assigned(libvlc_media_player_set_renderer) then
        if libvlc_media_player_set_renderer(FMediaPlayer,FRendererItems[FActiveRendererIndex])<>0 then
        begin
          FActiveRendererIndex:=-1;libvlc_media_player_set_renderer(FMediaPlayer,nil);
          ShowOSD('The cast renderer is unavailable. Using local output.');
        end;
      YieldPlaybackWarmUp;
      if libvlc_media_player_play(FMediaPlayer) <> 0 then
      begin
        FPlaybackFailed := True;
        ShowOSD('Unable to play this media. Check the file or stream address.');
        Exit;
      end;

      if not AudioEffectsPermitted then
      begin
        if Assigned(libvlc_media_player_set_equalizer) then libvlc_media_player_set_equalizer(FMediaPlayer,nil);
      end
      else if Assigned(FrmEffects) then FrmEffects.InitializeWithPlayer;

      var Ext := LowerCase(ExtractFileExt(AFilePath));
      var IsAudio := (Ext = '.mp3') or (Ext = '.flac') or (Ext = '.wav') or
                     (Ext = '.ogg') or (Ext = '.m4a') or (Ext = '.aac') or
                     (Ext = '.wma') or (Ext = '.opus') or (Ext = '.alac') or
                     (Ext = '.aiff') or (Ext = '.ape') or (Ext = '.mid');
      if FPreparedPlatformValid and FPreparedPlatformMedia.AudioOnly then IsAudio:=True;
      // The seek preview opens as soon as the file's length is known: look
      // for it often during the first moments instead of four times a second.
      if not IsAudio and not AFilePath.Contains('://') then
      begin
        FOpenPollUntil := GetTickCount64 + 3000;
        FOpenNoticeAt := GetTickCount64 + 600;
        tmrUpdate.Interval := 50;
      end;
      if IsAudio then
        SwitchToAudioMode(AFilePath)
      else
        SwitchToVideoMode;


      if Assigned(FTaskbarMgr) then
        FTaskbarMgr.UpdatePlayState(Handle, True);

      if Assigned(btnPlay) then
      begin
        btnPlay.IconKind := ikPause;
        btnPlay.Hint := 'Pause (Space)';
      end;
      if Assigned(modernTitleBar) then
        modernTitleBar.TitleText := 'VLC Modern - ' + DisplayName;
      Caption := 'VLC Modern - ' + DisplayName;
      if FSettings.ShowFilename then ShowOSD('Playing: ' + DisplayName);

      FNetLastPosMS := 0;
      if FNetResumeMS = 0 then FNetReopenAtMS := -1;
      if FNetResumeMS > 0 then
      begin
        if (FCurrentPlaylistIndex >= 0) and (FCurrentPlaylistIndex < FPlaylistPaths.Count) and
           (FPlaylistPaths[FCurrentPlaylistIndex] = FNetResumeKey) then
        begin
          if FMediaStartMS = 0 then FPendingResume := FNetResumeMS;
          FNetLastPosMS := FNetResumeMS;
        end;
        FNetResumeMS := 0;
      end
      else if (IPTVResumeKey <> '') and (OpenAtMS > 0) then
      begin
        FNetLastPosMS := OpenAtMS;
        ShowOSD(Translate('Resume Playback Position:') + ' ' + FormatTime(OpenAtMS));
      end
      // Local file history applies to files opened outside the IPTV library.
      else if (IPTVResumeKey = '') and not AFilePath.Contains('://') then
      begin
        // Mode 0 already opened at the saved position (:start-time above).
        if OpenAtMS > 0 then
          ShowOSD(Translate('Resume Playback Position:') + ' ' + FormatTime(OpenAtMS))
        else if FSettings.ResumeMode = 1 then
          FPendingResume := -SavedLocalPosition(AFilePath);
      end;
    except
      on E: Exception do
        ShowOSD('Playback error: ' + LocalizeExceptionText(E));
    end;
  end
  else
  begin
    FPlaybackFailed := True;
    ShowOSD('Error loading: ' + DisplayName);
  end;
end;

function TFrmMain.PlaylistMediaPath(const Key:string):string;
begin
  if not FIPTVPlaybackURLs.TryGetValue(Key,Result) then Result := Key;
end;

procedure TFrmMain.RegisterIPTVPolicy(const Key,Scope,Category:string);
begin
  if Scope='' then Exit;
  var P := Default(TIPTVPolicyReference); P.Scope := Scope; P.Category := Category;
  FIPTVPolicyRefs.AddOrSetValue(Key,P);
  if FIPTVTrackingDispatch and (FIPTVTrackedEntry.SourceKey=Scope) then
  begin FIPTVTrackedPolicyKey:=Key; FIPTVTrackingDispatch:=False; end;
end;

function TFrmMain.IPTVPolicyAllowed(const Key:string):Boolean;
begin
  var P:TIPTVPolicyReference;
  if not FIPTVPolicyRefs.TryGetValue(Key,P) then
  begin
    if (Key=FActiveIPTVPolicyKey) and (FActiveIPTVPolicy.Scope<>'') then P := FActiveIPTVPolicy
    else Exit(True);
  end;
  if Assigned(FrmIPTV) then Exit(FrmIPTV.PermitPolicyCategory(P.Scope,P.Category));
  var Policy := TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),P.Scope);
  try Result := Policy.MayAccess(P.Category); finally Policy.Free; end;
end;

procedure TFrmMain.WatchPlaylistStream(const URL, MediaName: string; Options: TStrings;
  const ResumeKey, PolicyScope, PolicyCategory: string; FiniteMedia:Boolean);
begin
  var Key := URL;
  if (ResumeKey<>'') or (PolicyScope<>'') then
  begin
    var Identity := ResumeKey;
    if Identity='' then Identity := THashSHA2.GetHashString(PolicyScope+#0+PolicyCategory+#0+URL);
    Key := 'iptv-playlist:'+Identity;
    FIPTVPlaybackURLs.AddOrSetValue(Key,URL);
    RegisterIPTVPolicy(Key,PolicyScope,PolicyCategory);
  end;
  FIPTVFiniteMedia.AddOrSetValue(Key,FiniteMedia or (ResumeKey<>''));
  if Assigned(Options) then FIPTVPlaybackOptions.AddOrSetValue(Key,Options.ToStringArray)
  else FIPTVPlaybackOptions.Remove(Key);
  var Index := FPlaylistPaths.IndexOf(Key);
  if Index < 0 then
  begin
    Index := FPlaylistPaths.Add(Key);
    lstPlaylist.Items.Add(MediaName);
  end
  else lstPlaylist.Items[Index] := MediaName;
  PlayMediaAtIndex(Index,Options,ResumeKey);
end;

procedure TFrmMain.PlayMediaAtIndex(AIndex: Integer; AOptions: TStrings; const ResumeKey: string; StalkerPreviewStart: Boolean);
begin
  if (AIndex >= 0) and (AIndex < FPlaylistPaths.Count) then
  begin
    if not IPTVPolicyAllowed(FPlaylistPaths[AIndex]) then Exit;
    FIPTVAutoplayPortalPending:=False;
    FCurrentPlaylistIndex := AIndex;
    lstPlaylist.ItemIndex := AIndex;
    var Path := FPlaylistPaths[AIndex];
    var PlaybackKey := ResumeKey;
    if ResumeKey <> '' then FIPTVResumeKeys.AddOrSetValue(Path, ResumeKey)
    else FIPTVResumeKeys.TryGetValue(Path, PlaybackKey);
    var MediaName := lstPlaylist.Items[AIndex];
    var Source: TStalkerPlaylistSource;
    if FStalkerSources.TryGetValue(Path, Source) then
    begin
      EndStalkerPulse;
      FStalkerRetryUsed := False; FStalkerOtherAgent := False;
      FStalkerPreviewStart := StalkerPreviewStart;
      Inc(FPlatformRequest);
      FStalkerRequestGeneration := FPlatformRequest;
      FStalkerResumeKey := PlaybackKey;
      FStalkerPlaylistKey := Path;
      ReadResumeAhead(PlaybackKey);
      FStalkerRequest := DownloadStalker(Source.Portal, Source.MAC, Source.Command);
      FStalkerTimer.Enabled := True;
      Exit;
    end;
    Path := PlaylistMediaPath(Path);
    if StartsText('iptv-playlist:',Path) then Exit;
    if MediaName = ExtractFileName(Path) then MediaName := '';
    var SavedOptions: TStringList := nil;
    var EffectiveOptions := AOptions;
    try
      var Values: TArray<string>;
      if (EffectiveOptions=nil) and FIPTVPlaybackOptions.TryGetValue(FPlaylistPaths[AIndex],Values) then
      begin
        SavedOptions := TStringList.Create;
        for var Value in Values do
          // Recording is a one-shot action, never an implicit playlist replay.
          if not StartsText(':sout',Value) then SavedOptions.Add(Value);
        EffectiveOptions := SavedOptions;
      end;
      PlayFile(Path, EffectiveOptions, '', False, MediaName, PlaybackKey,FPlaylistPaths[AIndex]);
    finally SavedOptions.Free; end;
  end;
end;

procedure TFrmMain.WatchStalkerChannel(const Portal, MAC, Command, MediaName, ResumeKey: string; PreviewStart: Boolean; const PolicyScope, PolicyCategory:string);
begin
  if (Portal = '') or (MAC = '') or (Command = '') then Exit;
  var FoundKey := '';
  for var Entry in FStalkerSources do
    if SameText(Entry.Value.Portal, Portal) and SameText(Entry.Value.MAC, MAC) and
       (Entry.Value.Command = Command) then
    begin
      var ExistingResume:string;
      FIPTVResumeKeys.TryGetValue(Entry.Key,ExistingResume);
      if ExistingResume<>ResumeKey then Continue;
      FoundKey := Entry.Key;
      Break;
    end;
  if (FoundKey <> '') and (FPlaylistPaths.IndexOf(FoundKey) >= 0) then
  begin
    RegisterIPTVPolicy(FoundKey,PolicyScope,PolicyCategory);
    var KeepOne := TStringList.Create;
    try KeepOne.Add(FoundKey); DropOtherOnlineEntries(KeepOne); finally KeepOne.Free; end;
    PlayMediaAtIndex(FPlaylistPaths.IndexOf(FoundKey), nil, ResumeKey, PreviewStart);
    Exit;
  end;
  DropOtherOnlineEntries(nil);
  var Source: TStalkerPlaylistSource;
  Source.Portal := Portal;
  Source.MAC := MAC;
  Source.Command := Command;
  var Key := 'stalker-playlist:' + TGUID.NewGuid.ToString;
  FStalkerSources.Add(Key, Source);
  RegisterIPTVPolicy(Key,PolicyScope,PolicyCategory);
  var Index := FPlaylistPaths.Add(Key);
  lstPlaylist.Items.Add(MediaName);
  PlayMediaAtIndex(Index, nil, ResumeKey, PreviewStart);
end;

procedure TFrmMain.WatchStalkerSeason(const Portal, MAC, Command, Title, SeasonKey: string;
  const Episodes: TArray<string>; Selected: Integer; const PolicyScope,PolicyCategory:string);
begin
  if (Portal = '') or (MAC = '') or (Command = '') or
     (Selected < 0) or (Selected >= Length(Episodes)) then Exit;

  var Source: TStalkerPlaylistSource;
  Source.Portal := Portal;
  Source.MAC := MAC;
  var StartIndex := -1;
  var SeasonKeys := TStringList.Create;
  try
    for var Episode in Episodes do
      SeasonKeys.Add('stalker-playlist:' + THashSHA2.GetHashString(Portal+#0+MAC+#0+SeasonKey+#0+Episode));
    DropOtherOnlineEntries(SeasonKeys);
  finally SeasonKeys.Free; end;
  lstPlaylist.Items.BeginUpdate;
  try
    for var I := 0 to High(Episodes) do
    begin
      var Episode := Episodes[I];
      var ResumeKey := THashSHA2.GetHashString(SeasonKey+'/'+Episode);
      var Key := 'stalker-playlist:' +
        THashSHA2.GetHashString(Portal+#0+MAC+#0+SeasonKey+#0+Episode);
      Source.Command := 'episode:'+Episode+':'+Command;
      FStalkerSources.AddOrSetValue(Key,Source);
      RegisterIPTVPolicy(Key,PolicyScope,PolicyCategory);
      FIPTVResumeKeys.AddOrSetValue(Key,ResumeKey);

      var Index := FPlaylistPaths.IndexOf(Key);
      if Index < 0 then
      begin
        Index := FPlaylistPaths.Add(Key);
        lstPlaylist.Items.Add(Title+' - '+Translate('Episode')+' '+Episode);
      end;
      if I = Selected then StartIndex := Index;
    end;
  finally
    lstPlaylist.Items.EndUpdate;
  end;
  PlayMediaAtIndex(StartIndex);
end;

procedure TFrmMain.PollStalkerPlayback(Sender: TObject);
begin
  if (FStalkerRequest = nil) or not FStalkerRequest.Finished then Exit;
  FStalkerTimer.Enabled := False;
  var Request := FStalkerRequest;
  var AutomaticNext:=FIPTVAutoplayPortalPending;
  FIPTVAutoplayPortalPending:=False;
  FStalkerRequest := nil;
  if FClosing or (FStalkerRequestGeneration <> FPlatformRequest) then Exit;
  var Index := FPlaylistPaths.IndexOf(FStalkerPlaylistKey);
  if (Index < 0) or (Index <> FCurrentPlaylistIndex) or not IPTVPolicyAllowed(FStalkerPlaylistKey) then
  begin
    if AutomaticNext and (FMediaPlayer<>nil) and
      (libvlc_media_player_get_state(FMediaPlayer)=libvlc_Ended) then mnuStopClick(nil);
    Exit;
  end;
  if Request.ErrorText <> '' then
  begin
    // Only an automatic episode transition owns the ended source. A failed
    // manual channel lookup must not stop the user's still-playing media.
    if AutomaticNext and (FMediaPlayer<>nil) and
      (libvlc_media_player_get_state(FMediaPlayer)=libvlc_Ended) then mnuStopClick(nil);
    ShowOSD(Request.ErrorText);
    Exit;
  end;
  var Options := TStringList.Create;
  try
    if FStalkerResumeKey <> '' then
      Options.Add(':network-caching=1000')
    else if FStalkerPreviewStart then
    begin
      Options.Add(':network-caching=200');
      Options.Add(':avcodec-threads=1');
    end
    else
      // Live channels: the same buffer as the other live sources, with LibVLC's
      // clock recovery left on. 200 ms with clock-jitter/clock-synchro off made
      // every late burst from the provider a dropped stretch (a freeze every few
      // seconds on servers that send in chunks).
      Options.Add(':network-caching=1500');
    var Agent := StalkerStreamUserAgent;
    var Source: TStalkerPlaylistSource;
    if FStalkerSources.TryGetValue(FStalkerPlaylistKey, Source) then
    begin
      var PortalURI := TURI.Create(Source.Portal);
      var MediaURI := TURI.Create(Request.Content);
      if not SameText(PortalURI.Host, MediaURI.Host) or
         (SameText(PortalURI.Scheme, 'https') and SameText(MediaURI.Scheme, 'http')) then
        Agent := 'KSPlayer';
    end;
    // Some stream servers turn the set-top box name away and some want it: the
    // second try uses the other one.
    if FStalkerOtherAgent then
      if Agent='KSPlayer' then Agent := StalkerStreamUserAgent else Agent := 'KSPlayer';
    Options.Add(':http-user-agent=' + Agent);
    var TargetResumeKey:=FStalkerResumeKey;
    PlayFile(Request.Content, Options, '', False, lstPlaylist.Items[Index], TargetResumeKey,FStalkerPlaylistKey);
    if AutomaticNext and ((FCurrentFile<>Request.Content) or
      (FIPTVResumeKey<>TargetResumeKey) or (FCurrentMedia=nil) or FPlaybackFailed) then
    begin
      if (FMediaPlayer<>nil) and
        ((libvlc_media_player_get_state(FMediaPlayer)=libvlc_Ended) or
         FPlaybackFailed or (FCurrentMedia=nil)) then mnuStopClick(nil);
      Exit;
    end;
    FStalkerPlaybackGeneration := FPlatformRequest;
    FStalkerLinkStartedAt := GetTickCount64;
    if (FCurrentFile=Request.Content) and (FCurrentMedia<>nil) and not FPlaybackFailed then
      BeginStalkerPulse;
  finally
    Options.Free;
  end;
end;

function TFrmMain.RetryStalkerPlayback: Boolean;
begin
  if FIPTVRecoveryActive then Exit(False);
  // A live transport may finish even though its channel is still on air.
  // Renew the link after established playback; bound retries for short failures.
  var EstablishedLive := FPlaybackStarted and (FStalkerResumeKey = '') and
    (GetTickCount64 - FStalkerLinkStartedAt >= 15000);
  Result := (EstablishedLive or (not FStalkerRetryUsed and not FPlaybackStarted)) and
    (FStalkerPlaybackGeneration <> 0) and (FStalkerPlaybackGeneration = FPlatformRequest) and
    (FCurrentPlaylistIndex >= 0) and (FCurrentPlaylistIndex < FPlaylistPaths.Count) and
    FStalkerSources.ContainsKey(FPlaylistPaths[FCurrentPlaylistIndex]);
  if not Result then Exit;
  KeepNetworkPosition;
  PlayMediaAtIndex(FCurrentPlaylistIndex);
  FStalkerRetryUsed := True; FStalkerOtherAgent := not EstablishedLive;
end;

function TFrmMain.CurrentNetworkVOD: Boolean;
begin
  Result := (FMediaPlayer <> nil) and (FTimeShiftSession = nil) and (FPCMContinuity = nil) and
    (FPlatformMedia.OriginalURL = '') and
    (FCurrentPlaylistIndex >= 0) and (FCurrentPlaylistIndex < FPlaylistPaths.Count) and
    (FStalkerSources.ContainsKey(FPlaylistPaths[FCurrentPlaylistIndex]) or IsHTTPReference(FCurrentFile)) and
    (libvlc_media_player_get_length(FMediaPlayer) > 0);
end;

// A film that has to be opened again goes on where it stood.
procedure TFrmMain.KeepNetworkPosition;
begin
  if (FIPTVResumeKey = '') or (FNetLastPosMS <= 0) or (FCurrentPlaylistIndex < 0) or
    (FCurrentPlaylistIndex >= FPlaylistPaths.Count) then Exit;
  FNetResumeMS := FNetLastPosMS;
  FNetResumeKey := FPlaylistPaths[FCurrentPlaylistIndex];
end;

function TFrmMain.ReopenNetworkAt(PositionMS: Int64): Boolean;
begin
  // One reopen per position: a source that keeps failing at the same point
  // falls through to the normal end/error handling instead of looping.
  Result := (PositionMS > 0) and ((FNetReopenAtMS < 0) or (Abs(PositionMS - FNetReopenAtMS) > 10000)) and
    (FCurrentPlaylistIndex >= 0) and (FCurrentPlaylistIndex < FPlaylistPaths.Count);
  if not Result then Exit;
  FNetReopenAtMS := PositionMS;
  FNetResumeMS := PositionMS;
  FNetResumeKey := FPlaylistPaths[FCurrentPlaylistIndex];
  FPausedAtTick := 0;
  ShowOSD(Translate('Resume Playback Position:') + ' ' + FormatTime(PositionMS));
  PlayMediaAtIndex(FCurrentPlaylistIndex);
end;

procedure TFrmMain.mnuOpenFileClick(Sender: TObject);
var
  Dialog: TFileOpenDialog;
begin
  Dialog := TFileOpenDialog.Create(Self);
  try
    Dialog.Title := Translate('Open media');
    Dialog.Options := [fdoFileMustExist, fdoPathMustExist, fdoAllowMultiSelect];
    with Dialog.FileTypes.Add do
    begin
      DisplayName := Translate('Media files');
      FileMask := '*.mp4;*.mkv;*.avi;*.mov;*.webm;*.mp3;*.flac;*.wav;*.ogg;*.m4a;*.ts;*.m4v';
    end;
    with Dialog.FileTypes.Add do
    begin
      DisplayName := Translate('All files');
      FileMask := '*.*';
    end;
    if Dialog.Execute(Handle) then
    begin
      var FirstIndex := FPlaylistPaths.Count;
      for var Path in Dialog.Files do
      begin
        FPlaylistPaths.Add(Path);
        lstPlaylist.Items.Add(ExtractFileName(Path));
      end;
      PlayMediaAtIndex(FirstIndex);
    end;
  finally
    Dialog.Free;
  end;
end;

procedure TFrmMain.mnuOpenMultipleClick(Sender: TObject);
begin
  mnuOpenFileClick(Sender);
end;

procedure TFrmMain.mnuOpenClipboardClick(Sender: TObject);
var
  ClipText: string;
begin
  ClipText := Trim(Vcl.Clipbrd.Clipboard.AsText);
  if IsPlatformPlaylistURL(ClipText) then begin BrowsePlatformPlaylist(False, ClipText); Exit; end;
  if ClipText <> '' then
  begin
    FPlaylistPaths.Add(ClipText);
    lstPlaylist.Items.Add(ExtractFileName(ClipText));
    PlayMediaAtIndex(FPlaylistPaths.Count - 1);
  end;
end;

procedure TFrmMain.mnuQuitAtEndClick(Sender: TObject);
begin
  FQuitAtEnd := not FQuitAtEnd;
  mnuQuitAtEnd.Checked := FQuitAtEnd;
  ShowOSD('Quit at end of playlist: ' + BoolToStr(FQuitAtEnd, True));
end;

procedure TFrmMain.mnuStreamClick(Sender: TObject);
begin
  mnuConvertClick(Sender);
end;

procedure TFrmMain.mnuRecordClick(Sender: TObject);
var
  CapDir, CapFile: string;
begin
  CapDir := PlayerDataPath('Captures\');
  System.SysUtils.ForceDirectories(CapDir);
  CapFile := Format('%sCapture_%s.png', [CapDir, FormatDateTime('yyyy-mm-dd_hh-nn-ss', Now)]);
  if (FMediaPlayer <> nil) and Assigned(libvlc_video_take_snapshot) then
  begin
    libvlc_video_take_snapshot(FMediaPlayer, 0, PAnsiChar(AnsiString(CapFile)), 0, 0);
    ShowOSD('Captured to ' + ExtractFileName(CapFile));
    GlobalLog('Stream Capture saved: ' + CapFile);
  end
  else
    ShowOSD('No active video to capture.');
end;

procedure TFrmMain.mnuTrackSyncClick(Sender: TObject);
begin
  if not Assigned(FrmEffects) then FrmEffects := TFrmEffects.Create(Application);
  FrmEffects.PageControl1.ActivePage := FrmEffects.tabSync;
  HidePlaybackOSD;
  FrmEffects.ShowModal;
end;

procedure TFrmMain.mnuCodecInfoClick(Sender: TObject);
begin
  mnuMediaInfoClick(Sender);
end;

procedure TFrmMain.mnuMessagesClick(Sender: TObject);
var
  Dlg: TFrmMessages;
begin
  Dlg := TFrmMessages.Create(Self);
  try
    Dlg.ShowModal;
  finally
    Dlg.Free;
    if Enabled and not FClosing then Winapi.Windows.SetFocus(Handle);
  end;
end;

procedure TFrmMain.mnuCustomizeInterfaceClick(Sender: TObject);
var
  Dlg: TFrmCustomize;
begin
  Dlg := TFrmCustomize.Create(Self);
  try
    Dlg.ShowModal;
  finally
    Dlg.Free;
    if Enabled and not FClosing then Winapi.Windows.SetFocus(Handle);
  end;
end;

procedure TFrmMain.mnuProgramGuideClick(Sender: TObject);
begin
  RunWithIPTV(procedure
    begin
      if FrmIPTV = nil then FrmIPTV := TFrmIPTV.Create(Self);
      FrmIPTV.OpenProgrammeGuide;
      ShowIPTVWindow;
    end);
end;

procedure TFrmMain.mnuPluginsClick(Sender: TObject);
begin
  ShowRuntimeComponents(Self);
end;

procedure TFrmMain.mnuThemesClick(Sender: TObject);
begin
  mnuCustomizeInterfaceClick(Sender);
end;

procedure TFrmMain.mnuAdvancedControlsClick(Sender: TObject);
begin
  mnuAdvancedControls.Checked := not mnuAdvancedControls.Checked;
  btnPrev.Visible := mnuAdvancedControls.Checked;
  btnNext.Visible := mnuAdvancedControls.Checked;
  RepositionModernControls;
  ShowOSD('Advanced Controls: ' + BoolToStr(mnuAdvancedControls.Checked, True));
end;

procedure TFrmMain.mnuStatusBarClick(Sender: TObject);
begin
  mnuStatusBar.Checked := not mnuStatusBar.Checked;
  ShowOSD('Status Bar: ' + BoolToStr(mnuStatusBar.Checked, True));
end;

procedure TFrmMain.mnuAddInterfaceClick(Sender: TObject);
begin
  PlayerMessage('A remote control server is not configured in this build.');
end;

procedure TFrmMain.mnuVLSubClick(Sender: TObject);
begin
  mnuAddSubClick(Sender);
end;

procedure TFrmMain.mnuDockedPlaylistClick(Sender: TObject);
begin
  mnuViewPlaylistClick(Sender);
end;

procedure TFrmMain.ApplyInterfaceCustomization;
var
  Ini: TAppSettings;
begin
  Ini := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try
    if pnlMenuBar <> nil then
      pnlMenuBar.Visible := Ini.ReadBool('Interface', 'ShowMenuBar', True);
    if btnMenuIPTV <> nil then
      btnMenuIPTV.Visible := Ini.ReadBool('Interface', 'ShowLiveTVBtn', True);
  finally
    Ini.Free;
  end;
  ApplyDockStyle; // the parts of the control bar
  RepositionModernControls;
  ShowOSD('Interface Customized');
end;

function TFrmMain.GetMenuBarVisible: Boolean;
begin
  Result := (pnlMenuBar <> nil) and pnlMenuBar.Visible;
end;

procedure TFrmMain.SetMenuBarVisible(const Value: Boolean);
begin
  if pnlMenuBar <> nil then
  begin
    pnlMenuBar.Visible := Value and (not FIsBorderless) and (not FIsFullscreen);
    RepositionModernControls;
  end;
end;

function TFrmMain.GetTitleBarVisible: Boolean;
begin
  Result := (modernTitleBar <> nil) and modernTitleBar.Visible;
end;

procedure TFrmMain.SetTitleBarVisible(const Value: Boolean);
begin
  if modernTitleBar <> nil then
  begin
    modernTitleBar.Visible := Value and (not FIsBorderless) and (not FIsFullscreen);
    RepositionModernControls;
  end;
end;

procedure TFrmMain.SetIsBorderless(const Value: Boolean);
begin
  if FIsBorderless <> Value then
    mnuBorderlessClick(nil);
end;

procedure TFrmMain.ResetInterfaceDefaults;
begin
  if FIsBorderless then
    mnuBorderlessClick(nil);
  if modernTitleBar <> nil then modernTitleBar.Visible := True;
  if pnlMenuBar <> nil then pnlMenuBar.Visible := True;
  RepositionModernControls;
end;

function TFrmMain.IPTVRemainingTime(const ResumeKey: string): Int64;
begin
  // Other catalog items supply RemainingMS in their SQL page DTO. This getter
  // is deliberately constant-time and never opens storage during painting.
  Result := 0;
  if not FSettings.SaveHistory or (ResumeKey = '') or (ResumeKey <> FIPTVResumeKey) then Exit;
  Result := FIPTVCachedRemaining;
  if (FMediaPlayer <> nil) and Assigned(libvlc_media_player_get_length) and
    Assigned(libvlc_media_player_get_time) then
  begin
    var Duration := libvlc_media_player_get_length(FMediaPlayer);
    var Position := libvlc_media_player_get_time(FMediaPlayer);
    if (Duration > 0) and (Position >= 0) then Result := Max(Int64(0), Duration - Position);
  end;
end;

// The place in a film of a TV source. Also kept every few seconds while it
// plays, so a crash or a power cut does not lose it.
procedure TFrmMain.SaveFilmPosition;
var CurTime, TotalLen: Int64;
begin
  if not FSettings.SaveHistory then Exit;
  FFilmSavedAt := GetTickCount64;
  if IPTVSubsystemReady and FIPTVStateReady and (FIPTVResumeKey <> '') and (FMediaPlayer <> nil) and FPlaybackStarted and
     (FPendingResume = 0) and Assigned(libvlc_media_player_is_seekable) and
     (libvlc_media_player_get_state(FMediaPlayer) in [libvlc_Playing, libvlc_Paused, libvlc_Ended]) and
     (libvlc_media_player_is_seekable(FMediaPlayer) <> 0) then
  begin
    CurTime := libvlc_media_player_get_time(FMediaPlayer);
    TotalLen := libvlc_media_player_get_length(FMediaPlayer);
    // Zero is what a film says before its first picture, not a place to keep.
    if (CurTime > 0) and (TotalLen > 0) and ((FPendingSeek < 0) or (Abs(CurTime - FPendingSeek) < 1200)) then
    begin
      var Profile:=FIPTVUserProfile; if Profile='' then Profile:='default';
      var ItemKey:=FIPTVResumeKey; var Position:=CurTime; var Duration:=TotalLen;
      var Completed:=(TotalLen-CurTime<=5000) or (libvlc_media_player_get_state(FMediaPlayer)=libvlc_Ended);
      if QueueIPTVProgress(Profile,ItemKey,Position,Duration,Completed) then
      begin
        FIPTVStateWriteWarning := False;
        FIPTVCachedRemaining := Max(Int64(0), Duration - Position);
      end
      else if not FIPTVStateWriteWarning then
      begin
        FIPTVStateWriteWarning := True;
        ShowOSD('Viewing progress could not be queued. Check the IPTV library save status.');
        GlobalLog('IPTV progress queue rejected an update; no UI-thread SQL fallback was attempted.');
      end;
      // The SQLite writer owns progress and its encrypted shutdown journal.
      // Rewriting legacy registry values here would block playback and can
      // resurrect state that the viewer deleted after migration.
    end;
  end;
end;

procedure TFrmMain.SavePlaybackPosition;
var
  Ini: TAppSettings;
  CurTime, TotalLen: Int64;
  State: TFilePlaybackState;
begin
  if FPCMContinuity<>nil then begin SavePCMPlaybackState;Exit;end;
  if not FSettings.SaveHistory then Exit;
  SavePremiumPlaybackState;
  SaveFilmPosition;
  if (FMediaPlayer <> nil) and (FCurrentFile <> '') and not FCurrentFile.Contains('://') then
  begin
    CurTime := libvlc_media_player_get_time(FMediaPlayer);
    TotalLen := libvlc_media_player_get_length(FMediaPlayer);
    if (TotalLen > 0) and (CurTime >= TotalLen - 10000) then
    begin
      ResumeStore.DeleteState(FCurrentFile);
      Ini := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
      try Ini.DeleteKey('Positions',ExtractFileName(FCurrentFile)); finally Ini.Free; end;
    end
    else if CurTime > 15000 then
    begin
      Ini := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
      try
        Ini.WriteInteger('Positions', ExtractFileName(FCurrentFile), CurTime);
      finally
        Ini.Free;
      end;

      State.Position := CurTime;
      State.AudioTrack := -1;
      if Assigned(libvlc_audio_get_track) then
        State.AudioTrack := libvlc_audio_get_track(FMediaPlayer);
      State.SubtitleTrack := -1;
      if Assigned(libvlc_video_get_spu) then
        State.SubtitleTrack := libvlc_video_get_spu(FMediaPlayer);
      State.Volume := -1;
      if Assigned(libvlc_audio_get_volume) then
        State.Volume := libvlc_audio_get_volume(FMediaPlayer);
      State.LastPlayed := Now;
      ResumeStore.SaveState(FCurrentFile, State);
    end;
  end;
end;

procedure TFrmMain.SavePlaybackResume;
begin
  SavePlaybackPosition;
end;

procedure TFrmMain.mnuOpenURLClick(Sender: TObject);
var
  Dlg: TFrmOpenMedia;
begin
  Dlg := TFrmOpenMedia.Create(Self);
  try
    Dlg.Start(osNetwork);
    var PrevLang := PlayerLanguageChoice;
    if Dlg.ShowModal = mrOk then
    begin
      var Ini := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
      var NewLang: string;
      try
        NewLang := Ini.ReadString('Interface', 'Language', PrevLang);
      finally
        Ini.Free;
      end;
      if not SameText(PrevLang, NewLang) then
      begin
        var ConfirmTitle := Translate('Confirm');
        var ConfirmBody := Translate('Restart VLC Modern now to apply the new language?');
        if PlayerIsArabic then
        begin
          ConfirmTitle := 'تأكيد إعادة التشغيل';
          ConfirmBody := 'هل تريد إعادة تشغيل VLC Modern الآن لتطبيق اللغة الجديدة؟';
        end;
        if PlayerConfirm(ConfirmTitle, ConfirmBody) then
        begin
          var ExePath := ParamStr(0);
          var CmdArgs := '/c timeout /t 1 /nobreak >nul && start "" "' + ExePath + '"';
          ShellExecute(0, 'open', 'cmd.exe', PChar(CmdArgs), PChar(ExtractFilePath(ExePath)), SW_HIDE);
          Close;
          Exit;
        end;
      end;
      if FileExists(Dlg.SelectedMRL) then begin OpenChosenFile(Dlg.SelectedMRL, Dlg.Options); Exit; end;
      if IsPlatformPlaylistURL(Dlg.SelectedMRL) then
      begin BrowsePlatformPlaylist(False, Dlg.SelectedMRL); Exit; end;
      FPlaylistPaths.Add(Dlg.SelectedMRL);
      lstPlaylist.Items.Add(Dlg.SelectedMRL);
      PlayMediaAtIndex(FPlaylistPaths.Count - 1, Dlg.Options);
    end;
  finally
    Dlg.Free;
    if Enabled and not FClosing then Winapi.Windows.SetFocus(Handle);
  end;
end;

procedure TFrmMain.ShowIPTVWindow;
begin
  if FrmIPTV.Visible or FrmIPTV.KeepOpenDuringPlayback then
  begin
    FrmIPTV.Show;
    FrmIPTV.BringToFront;
    Exit;
  end;
  try
    FrmIPTV.ShowModal;
  finally
    if Enabled and not FClosing then Winapi.Windows.SetFocus(Handle);
  end;
end;

function TFrmMain.EnforceIPTVPolicy: Boolean;
begin
  Result := True;
  if (FStalkerRequest<>nil) and not IPTVPolicyAllowed(FStalkerPlaylistKey) then
  begin
    Inc(FPlatformRequest); FStalkerTimer.Enabled := False; FStalkerRequest := nil;
  end;
  var Key := FActiveIPTVPolicyKey;
  if (Key='') or IPTVPolicyAllowed(Key) then Exit;
  Result := False;
  if (FMediaPlayer<>nil) and
    (libvlc_media_player_get_state(FMediaPlayer) in [libvlc_Opening,libvlc_Buffering,libvlc_Playing,libvlc_Paused]) then
  begin
    mnuStopClick(nil);
    ShowOSD(Translate('Playback stopped by the parental lock.'));
  end;
end;

procedure TFrmMain.OnIPTVLibraryTools(Sender: TObject);
begin
  RunWithIPTV(procedure
    begin
      if FrmIPTV=nil then FrmIPTV := TFrmIPTV.Create(Self);
      FrmIPTV.ShowLibraryActions(btnMenuIPTV);
    end);
end;

procedure TFrmMain.OnIPTVLibraryToolAction(Sender: TObject);
begin
  if not (Sender is TMenuItem) then Exit;
  var Code := TMenuItem(Sender).Tag;
  if Code <= 0 then Exit;
  // "Download selected movie" while a Stalker movie plays downloads that movie.
  var Source: TStalkerPlaylistSource; var Title := ''; var ItemKey := '';
  var Playing := (Code = 10) and (FCurrentPlaylistIndex >= 0) and (FCurrentPlaylistIndex < FPlaylistPaths.Count) and
    FStalkerSources.TryGetValue(FPlaylistPaths[FCurrentPlaylistIndex], Source) and StartsText('vod:', Source.Command);
  if Playing then
  begin
    if FCurrentPlaylistIndex < lstPlaylist.Items.Count then Title := lstPlaylist.Items[FCurrentPlaylistIndex];
    if not FIPTVResumeKeys.TryGetValue(FPlaylistPaths[FCurrentPlaylistIndex], ItemKey) or (ItemKey = '') then
      ItemKey := THashSHA2.GetHashString(Source.Portal + #0 + Source.Command);
  end;
  var Scope := FActiveIPTVPolicy.Scope; var Category := FActiveIPTVPolicy.Category;
  RunWithIPTV(procedure
    begin
      if FrmIPTV=nil then FrmIPTV := TFrmIPTV.Create(Self);
      if Playing and FrmIPTV.DownloadPlayingStalker(Source.Portal, Source.MAC, Source.Command,
        Title, ItemKey, Scope, Category) then Exit;
      FrmIPTV.RunLibraryAction(Code);
    end);
end;

procedure TFrmMain.mnuIPTVClick(Sender: TObject);
begin
  RunWithIPTV(procedure
    begin
      if FrmIPTV = nil then FrmIPTV := TFrmIPTV.Create(Self);
      FrmIPTV.OpenSourcePicker;
      ShowIPTVWindow;
    end);
end;

procedure TFrmMain.OnLiveTVSource(Sender: TObject);
begin
  var SourceKind := TMenuItem(Sender).Tag;
  RunWithIPTV(procedure
    begin
      if FrmIPTV = nil then FrmIPTV := TFrmIPTV.Create(Self);
      FrmIPTV.OpenConnectionSource(SourceKind);
      ShowIPTVWindow;
    end);
end;

procedure TFrmMain.OnLiveTVMenu(Sender: TObject);
const Names: array[0..4] of string = ('Xtream Codes...','Stalker / MAC...',
  'M3U playlist URL...','Local playlist...','Playback samples...');
var Menu: TPopupMenu; Item: TMenuItem;
begin
  Menu:=TPopupMenu(FindComponent('LiveTVQuickMenu'));
  if (Menu<>nil) and PlayerMenuJustClosed(Menu.Items) then Exit;
  if Menu=nil then
  begin
    Menu:=TPopupMenu.Create(Self);
    Menu.Name:='LiveTVQuickMenu';
    for var I:=1 to High(Names) do
    begin
      Item:=TMenuItem.Create(Menu);
      Item.Caption:=Names[I]; Item.Tag:=I; Item.OnClick:=OnLiveTVSource;
      Menu.Items.Add(Item);
    end;
    Item:=TMenuItem.Create(Menu); Item.Caption:='-'; Menu.Items.Add(Item);
    Item:=TMenuItem.Create(Menu); Item.Caption:='Open Live TV and IPTV...';
    Item.OnClick:=mnuIPTVClick; Menu.Items.Add(Item);
    Item:=TMenuItem.Create(Menu);
    // No shortcut hint: Ctrl+Shift+T opens these tools only inside the IPTV
    // window; in the player it reopens the last closed file.
    // A submenu (arrow) lists the library tools in place, instead of closing
    // this menu and opening a second popup.
    Item.Caption:=Translate('IPTV library tools');
    TFrmIPTV.AddLibraryActionItems(Item, OnIPTVLibraryToolAction, False);
    Menu.Items.Add(Item);
  end;
  var MenuAnchorX := 0;
  if PlayerIsArabic then MenuAnchorX := btnMenuIPTV.Width;
  ShowPlayerMenu(Self, Menu.Items, btnMenuIPTV.ClientToScreen(Point(MenuAnchorX,
    btnMenuIPTV.Height + 4)), 0, nil, PlayerIsArabic);
end;

procedure TFrmMain.mnuOpenDiscClick(Sender: TObject);
var
  Dlg: TFrmOpenMedia;
begin
  Dlg := TFrmOpenMedia.Create(Self);
  try
    Dlg.Start(osDisc);
    var PrevLang := PlayerLanguageChoice;
    if Dlg.ShowModal = mrOk then
    begin
      var Ini := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
      var NewLang: string;
      try
        NewLang := Ini.ReadString('Interface', 'Language', PrevLang);
      finally
        Ini.Free;
      end;
      if not SameText(PrevLang, NewLang) then
      begin
        var ConfirmTitle := Translate('Confirm');
        var ConfirmBody := Translate('Restart VLC Modern now to apply the new language?');
        if PlayerIsArabic then
        begin
          ConfirmTitle := 'تأكيد إعادة التشغيل';
          ConfirmBody := 'هل تريد إعادة تشغيل VLC Modern الآن لتطبيق اللغة الجديدة؟';
        end;
        if PlayerConfirm(ConfirmTitle, ConfirmBody) then
        begin
          var ExePath := ParamStr(0);
          var CmdArgs := '/c timeout /t 1 /nobreak >nul && start "" "' + ExePath + '"';
          ShellExecute(0, 'open', 'cmd.exe', PChar(CmdArgs), PChar(ExtractFilePath(ExePath)), SW_HIDE);
          Close;
          Exit;
        end;
      end;
      if FileExists(Dlg.SelectedMRL) then begin OpenChosenFile(Dlg.SelectedMRL, Dlg.Options); Exit; end;
      if IsPlatformPlaylistURL(Dlg.SelectedMRL) then
      begin BrowsePlatformPlaylist(False, Dlg.SelectedMRL); Exit; end;
      FPlaylistPaths.Add(Dlg.SelectedMRL);
      lstPlaylist.Items.Add(Dlg.SelectedMRL);
      PlayMediaAtIndex(FPlaylistPaths.Count - 1, Dlg.Options);
    end;
  finally
    Dlg.Free;
    if Enabled and not FClosing then Winapi.Windows.SetFocus(Handle);
  end;
end;

procedure TFrmMain.mnuOpenCaptureClick(Sender: TObject);
var
  Dlg: TFrmOpenMedia;
begin
  Dlg := TFrmOpenMedia.Create(Self);
  try
    Dlg.Start(osCamera);
    var PrevLang := PlayerLanguageChoice;
    if Dlg.ShowModal = mrOk then
    begin
      var Ini := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
      var NewLang: string;
      try
        NewLang := Ini.ReadString('Interface', 'Language', PrevLang);
      finally
        Ini.Free;
      end;
      if not SameText(PrevLang, NewLang) then
      begin
        var ConfirmTitle := Translate('Confirm');
        var ConfirmBody := Translate('Restart VLC Modern now to apply the new language?');
        if PlayerIsArabic then
        begin
          ConfirmTitle := 'تأكيد إعادة التشغيل';
          ConfirmBody := 'هل تريد إعادة تشغيل VLC Modern الآن لتطبيق اللغة الجديدة؟';
        end;
        if PlayerConfirm(ConfirmTitle, ConfirmBody) then
        begin
          var ExePath := ParamStr(0);
          var CmdArgs := '/c timeout /t 1 /nobreak >nul && start "" "' + ExePath + '"';
          ShellExecute(0, 'open', 'cmd.exe', PChar(CmdArgs), PChar(ExtractFilePath(ExePath)), SW_HIDE);
          Close;
          Exit;
        end;
      end;
      if FileExists(Dlg.SelectedMRL) then begin OpenChosenFile(Dlg.SelectedMRL, Dlg.Options); Exit; end;
      if IsPlatformPlaylistURL(Dlg.SelectedMRL) then
      begin BrowsePlatformPlaylist(False, Dlg.SelectedMRL); Exit; end;
      FPlaylistPaths.Add(Dlg.SelectedMRL);
      lstPlaylist.Items.Add(Dlg.SelectedMRL);
      PlayMediaAtIndex(FPlaylistPaths.Count - 1, Dlg.Options);
    end;
  finally
    Dlg.Free;
    if Enabled and not FClosing then Winapi.Windows.SetFocus(Handle);
  end;
end;

procedure TFrmMain.mnuConvertClick(Sender: TObject);
var
  Dlg: TFrmConvert;
begin
  Dlg := TFrmConvert.Create(Self);
  try
    Dlg.SetSourceFile(FCurrentFile);
    Dlg.ShowModal;
  finally
    Dlg.Free;
    if Enabled and not FClosing then Winapi.Windows.SetFocus(Handle);
  end;
end;

procedure TFrmMain.mnuBookmarksClick(Sender: TObject);
begin
  if FrmBookmarks = nil then
    FrmBookmarks := TFrmBookmarks.Create(Self);
  if FMediaPlayer <> nil then
    FrmBookmarks.CurrentTimeMs := PlaybackPositionMS;
  FrmBookmarks.OnJumpToTime := OnBookmarkJump;
  HidePlaybackOSD;
  FrmBookmarks.ShowModal;
end;

procedure TFrmMain.OnBookmarkJump(ATimeMs: Int64);
begin
  if FMediaPlayer <> nil then
  begin
    SeekTo(ATimeMs);
    ShowOSD('Jump to Bookmark: ' + FormatTime(ATimeMs));
  end;
end;

procedure TFrmMain.WarmPreferences(Sender:TObject);
begin
  if FClosing then
  begin
    if Assigned(FPreferencesWarmTimer) then FPreferencesWarmTimer.Enabled := False;
    Exit;
  end;
  if (Sender <> nil) and (FStalkerTimer.Enabled or (GetQueueStatus(QS_INPUT) <> 0)) then Exit;
  if Assigned(FPreferencesWarmTimer) then FPreferencesWarmTimer.Enabled := False;
  if Assigned(FrmPreferences) and FrmPreferences.Showing then Exit;
  if FrmPreferences=nil then FrmPreferences:=TFrmPreferences.Create(Self)
  else if FPreferencesDirty and not FrmPreferences.Showing then FrmPreferences.LoadPreferences;
  FPreferencesStamp:=PreferencesStamp; FPreferencesDirty:=False;
end;

procedure TFrmMain.MeasurePreferencesOpen(Sender: TObject);
var
  Finished, Frequency: Int64;
begin
  if (FrmPreferences = nil) or not FrmPreferences.Showing then Exit;
  FPreferencesOpenProbe.Enabled := False;
  RedrawWindow(FrmPreferences.Handle, nil, 0, RDW_UPDATENOW or RDW_ALLCHILDREN);
  DwmFlush;
  QueryPerformanceCounter(Finished);
  QueryPerformanceFrequency(Frequency);
  TFile.AppendAllText(GetEnvironmentVariable('VLC_PREFERENCES_TIMING_LOG'),
    Format('Preferences command to first composed frame: %.2f ms', [
      1000.0 * (Finished - FPreferencesOpenStarted) / Frequency]) + sLineBreak);
end;

procedure TFrmMain.mnuPreferencesClick(Sender: TObject);
begin
  ShowPreferences(False);
end;

procedure TFrmMain.ShowUpdatePreferences;
begin
  if FClosing or GAppClosing then Exit;
  if not Visible or (WindowState = wsMinimized) then RestoreFromTray(nil);
  SetForegroundWindow(Handle);
  if Assigned(FrmPreferences) and FrmPreferences.Showing then
  begin
    FrmPreferences.OpenUpdates;
    FrmPreferences.BringToFront;
    SetForegroundWindow(FrmPreferences.Handle);
  end
  else ShowPreferences(True);
end;

procedure TFrmMain.ShowPreferences(CheckUpdates, ControlBar: Boolean);
var
  Dlg: TFrmPreferences;

begin
  if LeavePCMForAction(procedure begin ShowPreferences(CheckUpdates,ControlBar);end) then Exit;
  QueryPerformanceCounter(FPreferencesOpenStarted);
  if FrmPreferences = nil then WarmPreferences(nil);
  Dlg := FrmPreferences;
  if FPreferencesDirty then begin
    Dlg.LoadPreferences; FPreferencesStamp:=PreferencesStamp; FPreferencesDirty:=False; end;
  try
    if GetEnvironmentVariable('VLC_PREFERENCES_TIMING_LOG') <> '' then
    begin
      FPreferencesOpenProbe := TTimer.Create(Self);
      FPreferencesOpenProbe.Interval := 1;
      FPreferencesOpenProbe.OnTimer := MeasurePreferencesOpen;
    end;
    Dlg.SyncControlBar;
    if CheckUpdates then Dlg.OpenUpdates;
    if ControlBar then Dlg.OpenControlBar;
    var PrevLang := PlayerLanguageChoice;
    if Dlg.ShowModal = mrOk then
    begin
      ApplyListenBrainz; // Preferences > Audio shows/hides the ListenBrainz menu
      var Ini := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
      var NewLang: string;
      try
        NewLang := Ini.ReadString('Interface', 'Language', PrevLang);
      finally
        Ini.Free;
      end;
      if not SameText(PrevLang, NewLang) then
      begin
        var ConfirmTitle := Translate('Confirm');
        var ConfirmBody := Translate('Restart VLC Modern now to apply the new language?');
        if PlayerIsArabic then
        begin
          ConfirmTitle := 'تأكيد إعادة التشغيل';
          ConfirmBody := 'هل تريد إعادة تشغيل VLC Modern الآن لتطبيق اللغة الجديدة؟';
        end;
        if PlayerConfirm(ConfirmTitle, ConfirmBody) then
        begin
          var ExePath := ParamStr(0);
          var CmdArgs := '/c timeout /t 1 /nobreak >nul && start "" "' + ExePath + '"';
          ShellExecute(0, 'open', 'cmd.exe', PChar(CmdArgs), PChar(ExtractFilePath(ExePath)), SW_HIDE);
          Close;
          Exit;
        end;
      end;
      ShowOSD('Preferences saved successfully.');
    end;
  finally
    FreeAndNil(FPreferencesOpenProbe);
    if not FClosing then LoadDockLook; // what was tried and not saved
    if Enabled and not FClosing then Winapi.Windows.SetFocus(Handle);
  end;
end;

procedure TFrmMain.mnuOpenFolderClick(Sender: TObject);
var
  Dir: string;
  FRec: TSearchRec;
  Ext: string;
begin
  if PlayerChooseFolder('Select Media Directory', Dir) then
  begin
    if MediaPathNeedsBackgroundIO(Dir) then
    begin
      var Sources:=TStringList.Create;
      try Sources.Add(Dir); QueueMediaFiles(Sources); finally Sources.Free; end;
      Exit;
    end;
    if FindFirst(IncludeTrailingPathDelimiter(Dir) + '*.*', faAnyFile, FRec) = 0 then
    begin
      try
        repeat
          Ext := LowerCase(ExtractFileExt(FRec.Name));
          if (Ext = '.mp4') or (Ext = '.mkv') or (Ext = '.avi') or (Ext = '.mov') or
             (Ext = '.flv') or (Ext = '.ts') or (Ext = '.mp3') or (Ext = '.wav') or
             (Ext = '.m4a') or (Ext = '.wmv') or (Ext = '.webm') then
          begin
            FPlaylistPaths.Add(IncludeTrailingPathDelimiter(Dir) + FRec.Name);
            lstPlaylist.Items.Add(FRec.Name);
          end;
        until FindNext(FRec) <> 0;
      finally
        FindClose(FRec);
      end;
    end;
    if (FCurrentPlaylistIndex < 0) and (FPlaylistPaths.Count > 0) then
      PlayMediaAtIndex(0);
  end;
end;

procedure TFrmMain.mnuSavePlaylistClick(Sender: TObject);
begin
  if ExecutePlayerFileDialog(SaveDialogPlaylist) then
  begin
    var ExportPaths := TStringList.Create;
    try
      for var Path in FPlaylistPaths do
        if not FStalkerSources.ContainsKey(Path) and not FIPTVPlaybackURLs.ContainsKey(Path) then ExportPaths.Add(Path);
      ExportPaths.SaveToFile(SaveDialogPlaylist.FileName, TEncoding.UTF8);
    finally
      ExportPaths.Free;
    end;
    ShowOSD('Playlist Saved: ' + ExtractFileName(SaveDialogPlaylist.FileName));
  end;
end;

procedure TFrmMain.mnuLoadPlaylistClick(Sender: TObject);
var
  Lines: TStringList;
  I: Integer;
  Line: string;
begin
  if ExecutePlayerFileDialog(OpenDialogPlaylist) then
  begin
    if MediaPathNeedsBackgroundIO(OpenDialogPlaylist.FileName) then
    begin
      var Sources:=TStringList.Create;
      try Sources.Add(OpenDialogPlaylist.FileName); QueueMediaFiles(Sources); finally Sources.Free; end;
      Exit;
    end;
    Lines := TStringList.Create;
    try
      Lines.LoadFromFile(OpenDialogPlaylist.FileName, TEncoding.UTF8);
      for I := 0 to Lines.Count - 1 do
      begin
        Line := Trim(Lines[I]);
        if (Line <> '') and not Line.StartsWith('#') and
          (Line.Contains('://') or MediaPathNeedsBackgroundIO(Line) or FileExists(Line)) then
        begin
          FPlaylistPaths.Add(Line);
          lstPlaylist.Items.Add(ExtractFileName(Line));
        end;
      end;
      if (FCurrentPlaylistIndex < 0) and (FPlaylistPaths.Count > 0) then
        PlayMediaAtIndex(0);
    finally
      Lines.Free;
    end;
  end;
end;

procedure TFrmMain.mnuExitClick(Sender: TObject);
begin
  Close;
end;

procedure TFrmMain.mnuPlayPauseClick(Sender: TObject);
var
  NowTick: UInt64;
begin
  if not Enabled or not IsWindowEnabled(Handle) then Exit;
  if FPCMContinuity<>nil then
  begin
    var PCM:=FPCMContinuity.Snapshot;
    if not PCM.Cancelled and not PCM.Finished then FPCMContinuity.SetPaused(not PCM.Paused);
    Exit;
  end;
  if FPCMLastSource<>'' then
  begin var Source:=FPCMLastSource;FPCMLastSource:='';PlayFile(Source);Exit;end;
  ClearDecodedFrame(True);
  if (FCurrentPlaylistIndex >= 0) and (FCurrentPlaylistIndex < FPlaylistPaths.Count) and
     FStalkerSources.ContainsKey(FPlaylistPaths[FCurrentPlaylistIndex]) then
  begin
    if FStalkerRequest <> nil then Exit;
    if (FMediaPlayer = nil) or
       (libvlc_media_player_get_state(FMediaPlayer) in [libvlc_NothingSpecial, libvlc_Stopped, libvlc_Ended, libvlc_Error]) then
    begin
      if (FMediaPlayer <> nil) and (libvlc_media_player_get_state(FMediaPlayer) in [libvlc_Ended, libvlc_Error]) and
         (FNetLastPosMS > 0) and ReopenNetworkAt(FNetLastPosMS) then Exit;
      PlayMediaAtIndex(FCurrentPlaylistIndex);
      Exit;
    end;
  end;
  if (FCurrentMedia = nil) and (FPlaylistPaths.Count = 0) then
  begin
    mnuOpenFileClick(nil);
    Exit;
  end;
  if FMediaPlayer = nil then Exit;

  NowTick := GetTickCount64;
  FLastPlayPauseTick := NowTick;

  if libvlc_media_player_is_playing(FMediaPlayer) = 1 then
  begin
    libvlc_media_player_pause(FMediaPlayer);
    FPausedAtTick := NowTick;
    if Assigned(btnPlay) then
    begin
      btnPlay.IconKind := ikPlay;
      btnPlay.Hint := 'Play (Space)';
    end;
    if FSettings.ShowOSD and not FSuppressTransientOSD and not FFloatingPlayback then ShowVideoPlayPauseWatermark(pnlVideo, False);
    if Assigned(FTaskbarMgr) then FTaskbarMgr.UpdatePlayState(Handle, False);
    ShowOSD('Paused');
  end
  else
  begin
    if (FCurrentMedia = nil) and (FPlaylistPaths.Count > 0) then
      PlayMediaAtIndex(0)
    else
    begin
    // Play after "Clear playlist" restarts the loaded file: list it again so
    // the panel shows what is playing. Provider items are not re-added: their
    // per-item playback options were cleared with the list.
    if (FPlaylistPaths.Count = 0) and (FCurrentFile <> '') and (FActiveIPTVPolicy.Scope = '') and
      (FPlatformMedia.StableID = '') then
    begin
      FPlaylistPaths.Add(FCurrentFile);
      lstPlaylist.Items.Add(MediaDisplayName(FCurrentFile));
      FCurrentPlaylistIndex := 0;
      lstPlaylist.ItemIndex := 0;
    end;
      if not EnforceIPTVPolicy then Exit;
      // Providers close an idle connection (and expire one-time links) while
      // the viewer is away: reopen through the source at the paused position.
      if (FPausedAtTick > 0) and (NowTick - FPausedAtTick >= 20000) and
         (libvlc_media_player_get_state(FMediaPlayer) = libvlc_Paused) and CurrentNetworkVOD then
      begin
        var PausedPos := libvlc_media_player_get_time(FMediaPlayer);
        if PausedPos <= 0 then PausedPos := FNetLastPosMS;
        FNetReopenAtMS := -1;
        if ReopenNetworkAt(PausedPos) then Exit;
      end;
      FPausedAtTick := 0;
      if (FActiveIPTVPolicy.Scope<>'') and (libvlc_media_player_get_state(FMediaPlayer) in [libvlc_Stopped,libvlc_Ended,libvlc_Error]) then
      begin
        if (FCurrentPlaylistIndex>=0) and (FCurrentPlaylistIndex<FPlaylistPaths.Count) then
          PlayMediaAtIndex(FCurrentPlaylistIndex)
        else RestartCurrentMedia;
        Exit;
      end;
      if libvlc_media_player_get_state(FMediaPlayer) in [libvlc_Stopped, libvlc_Ended] then
      begin
        FNativeVideoGeometry := True;
        FVideoPreferencesApplied := False;
        FAudioPreferencesApplied := False;
        FAudioDelayPending:=FAudioProfileActive;
        FPlaybackStarted := False;
        FOpeningSkipped := False;
        FEndingSkipped := False;
        FPlaybackFailed := False;
        libvlc_media_player_set_media(FMediaPlayer, nil);
        // Play after Stop continues where the viewer stopped. Starting at zero
        // also overwrote the saved position after 15 seconds.
        if (FActiveIPTVPolicy.Scope = '') and (FPlatformMedia.StableID = '') and
          not FCurrentFile.Contains('://') then
        begin
          var ResumeAt := SavedLocalPosition(FCurrentFile);
          if FSettings.ResumeMode = 1 then
          begin FPendingResume := -ResumeAt; ResumeAt := 0; end;
          SetMediaStartTime(ResumeStartPosition(FCurrentFile, ResumeAt));
          FStoppedLengthMS := 0; FStoppedFile := '';
        end;
        libvlc_media_player_set_media(FMediaPlayer, FCurrentMedia);
        libvlc_video_set_aspect_ratio(FMediaPlayer, nil);
        libvlc_video_set_crop_geometry(FMediaPlayer, nil);
        libvlc_video_set_scale(FMediaPlayer, 0);
        if not FGPUShaderActive then
          libvlc_media_player_set_hwnd(FMediaPlayer, Pointer(pnlVideo.Handle));
        AttachVideoInput(Handle, pnlVideo.Handle);
        // Stop ended the playback session; a restart of the retained media is
        // a new session. Without it the session stayed idle and every
        // session-gated feature (seek preview, resume) ignored this playback.
        var Restart := Default(TMediaDescriptor);
        Restart.Location := FCurrentFile; Restart.Title := MediaDisplayName(FCurrentFile);
        Restart.SourceID := FActiveIPTVPolicy.Scope; Restart.Kind := msLocal;
        if FCurrentFile.Contains('://') then Restart.Kind := msNetwork;
        FPlaybackSession.BeginRequest(Restart, False);
      end;
      // A paused local timeshift resumes from its disk ring; reopening the
      // origin here would discard the session and the viewer's position.
      if (FTimeShiftSession = nil) and
         (FCurrentPlaylistIndex >= 0) and (FCurrentPlaylistIndex < FPlaylistPaths.Count) and
         (StartsText('http://', PlaylistMediaPath(FPlaylistPaths[FCurrentPlaylistIndex])) or
          StartsText('https://', PlaylistMediaPath(FPlaylistPaths[FCurrentPlaylistIndex]))) and
         (libvlc_media_player_get_length(FMediaPlayer) <= 0) then
      begin
        PlayMediaAtIndex(FCurrentPlaylistIndex);
        Exit;
      end;
      libvlc_media_player_play(FMediaPlayer);
      if Assigned(btnPlay) then
      begin
        btnPlay.IconKind := ikPause;
        btnPlay.Hint := 'Pause (Space)';
      end;
      if FSettings.ShowOSD and not FSuppressTransientOSD and not FFloatingPlayback then ShowVideoPlayPauseWatermark(pnlVideo, True);
      if Assigned(FTaskbarMgr) then FTaskbarMgr.UpdatePlayState(Handle, True);
      ShowOSD('Playing');
    end;
  end;
end;

procedure TFrmMain.mnuStopClick(Sender: TObject);
begin
  FInitialPlaybackScheduled:=True;FPlaybackDeferredOpen:=nil;
  OnSeekBarLeave(nil);
  SavePCMPlaybackState;
  FClosureDeferredAction:=nil;
  FPCMDeferredOpen:=nil;
  if FPCMContinuity<>nil then FPCMContinuity.Cancel;
  ClearDecodedFrame(False);
  FDeferredPause:=False;
  if not FIPTVFailoverStopping then
  begin
    if FIPTVFailoverTask<>nil then FIPTVFailoverTask.Cancel;
    FIPTVFailoverTask:=nil; FIPTVFailoverPending:=False; Inc(FIPTVFailoverSerial);
    FIPTVExpectedAutoItem:=''; FIPTVTrackedPolicyKey:='';
    FIPTVTrackedEntry:=Default(TLibraryEntry); FIPTVTrackingDispatch:=False;
    if FIPTVFailover<>nil then FIPTVFailover.Reset;
  end;
  SetMediaForeground(False,False,False);
  SavePremiumPlaybackState;
  FTimeShiftDeferredOpen:=nil;
  StopLocalTimeShift;
  if FPlaybackSession<>nil then FPlaybackSession.Stop;
  FPlatformRenewing:=False;
  if FLocalNextTask<>nil then FLocalNextTask.Cancel;
  FLocalNextPending:=False;
  EndStalkerPulse;
  FIPTVAutoplayPortalPending:=False;
  Inc(FPlatformRequest);
  FPlatformRecoveryBudget.Complete(FPlatformMedia.StableID);
  TYtDlpResolver.CancelPending;
  TOpenSubtitlesDownloader.CancelPending;
  if FIPTVStateTask <> nil then FIPTVStateTask.Cancel;
  FStalkerTimer.Enabled := False;
  FStalkerRequest := nil;
  HidePlaybackOSD;
  FIPTVRecoveryActive := False;
  FIPTVNextPending:=False;
  if FIPTVRecovery<>nil then FIPTVRecovery.StopSession;
  if FMediaPlayer = nil then begin FIPTVConnection:=nil; Exit; end;
  OnSeekBarLeave(nil);
  SavePlaybackPosition;
  // A stopped local file keeps its length so the seek bar can still preview
  // it and a click there restarts playback at that point.
  FStoppedLengthMS := 0; FStoppedFile := '';
  if (FCurrentMedia <> nil) and (FCurrentFile <> '') and not FCurrentFile.Contains('://') and
     (FActiveIPTVPolicy.Scope = '') and (FPlatformMedia.StableID = '') and (FTimeShiftSession = nil) then
  begin
    FStoppedLengthMS := Max(Int64(0), libvlc_media_player_get_length(FMediaPlayer));
    if FStoppedLengthMS > 0 then FStoppedFile := FCurrentFile;
  end;
  // Stop retains the media; retain its policy too until PlayFile replaces it.
  DetachVideoInput;
  FPendingSeek := -1;
  FPendingResume := 0;
  try
    libvlc_media_player_stop(FMediaPlayer);
  except
  end;
  FIPTVConnection:=nil;
  if Assigned(btnPlay) then
  begin
    btnPlay.IconKind := ikPlay;
    btnPlay.Hint := 'Play (Space)';
  end;
  if Assigned(modernSeekBar) then modernSeekBar.Position := 0.0;
  if Assigned(lblTimeDisplay) then
  begin
    lblTimeDisplay.Caption := '00:00 / 00:00';
    lblTimeDisplay.SetLive('', False);
    lblTimeDisplay.Font.Color := DP_COLOR_MUTED;
  end;
  // Owner: after Stop the seek bar is off (no preview, no restart on click).
  if Assigned(modernSeekBar) then modernSeekBar.Enabled := False;
  lblTime.Caption := '00:00 / 00:00';
  FATime := -1;
  FBTime := -1;
  if Assigned(FTaskbarMgr) then
  begin
    FTaskbarMgr.UpdatePlayState(Handle, False);
    FTaskbarMgr.UpdateProgress(Handle, 0, 0);
  end;
  if Assigned(pnlVideo) then
    pnlVideo.Invalidate;
  ShowOSD('Stopped');
end;

procedure TFrmMain.NoteLiveChannel;
begin
  FLiveEntry := '';
  if (FCurrentPlaylistIndex>=0) and (FCurrentPlaylistIndex<FPlaylistPaths.Count) then
    FLiveEntry := FPlaylistPaths[FCurrentPlaylistIndex];
end;

function TFrmMain.OnLiveChannel: Boolean;
begin
  Result := (FLiveEntry<>'') and Assigned(FrmIPTV) and (FCurrentPlaylistIndex>=0) and
    (FCurrentPlaylistIndex<FPlaylistPaths.Count) and (FPlaylistPaths[FCurrentPlaylistIndex]=FLiveEntry);
end;

procedure TFrmMain.mnuPreviousClick(Sender: TObject);
begin
  if OnLiveChannel and FrmIPTV.StepChannel(-1) then Exit;
  if FPlaylistPaths.Count = 0 then Exit;
  if FCurrentPlaylistIndex > 0 then
    PlayMediaAtIndex(FCurrentPlaylistIndex - 1)
  else
    PlayMediaAtIndex(FPlaylistPaths.Count - 1);
end;

procedure TFrmMain.PrefetchNextPlatformItem;
// Resolve the next online queue item while this one plays, so it starts at once.
begin
  if (FPlaylistPaths = nil) or (FPlaylistPaths.Count < 2) or (FCurrentPlaylistIndex < 0) then Exit;
  var Next := FCurrentPlaylistIndex + 1;
  if Next >= FPlaylistPaths.Count then
    if FLoopMode = lmLoopAll then Next := 0 else Exit;
  var URL := FPlaylistPaths[Next];
  if (URL = '') or not TYtDlpResolver.IsSupportedSiteUrl(URL) then Exit;
  try TYtDlpResolver.PrefetchPlayback(URL, CurrentPlatformPolicy(URL)); except end;
end;

procedure TFrmMain.mnuNextClick(Sender: TObject);
begin
  if not (OnLiveChannel and FrmIPTV.StepChannel(1)) then PlayNextItem;
end;

// What follows by itself at the end of a file.
procedure TFrmMain.PlayNextItem;
begin
  if FPlaylistPaths.Count = 0 then Exit;
  if FCurrentPlaylistIndex < FPlaylistPaths.Count - 1 then
    PlayMediaAtIndex(FCurrentPlaylistIndex + 1)
  else
    PlayMediaAtIndex(0);
end;

procedure TFrmMain.mnuJumpFwdClick(Sender: TObject);
var
  CurTime, NewTime, TotalDur: Int64;
  Pct: Integer;
begin
  if FMediaPlayer = nil then Exit;
  if FPendingSeek >= 0 then CurTime := FPendingSeek
  else CurTime := Max(Int64(0), PlaybackPositionMS);
  NewTime := CurTime + 10000;
  TotalDur := PlaybackDurationMS;
  if TotalDur > 0 then
  begin
    NewTime := Min(NewTime, TotalDur);
    Pct := Round((NewTime / TotalDur) * 100);
    SeekTo(NewTime);
    ShowOSD(Format('%s%d s   %s   (%d%%)', [IfThen(NewTime >= CurTime, '+', ''), (NewTime - CurTime) div 1000, FormatTime(NewTime), Pct]));
  end
  else
  begin
    SeekTo(NewTime);
    ShowOSD('+10s');
  end;
end;

procedure TFrmMain.mnuJumpBackClick(Sender: TObject);
var
  CurTime, NewTime, TotalDur: Int64;
  Pct: Integer;
begin
  if FMediaPlayer = nil then Exit;
  if FPendingSeek >= 0 then CurTime := FPendingSeek
  else CurTime := Max(Int64(0), PlaybackPositionMS);
  NewTime := Max(Int64(0), CurTime - 10000);
  TotalDur := PlaybackDurationMS;
  if TotalDur > 0 then
  begin
    Pct := Round((NewTime / TotalDur) * 100);
    SeekTo(NewTime);
    ShowOSD(Format('%s%d s   %s   (%d%%)', [IfThen(NewTime >= CurTime, '+', ''), (NewTime - CurTime) div 1000, FormatTime(NewTime), Pct]));
  end
  else
  begin
    SeekTo(NewTime);
    ShowOSD('-10s');
  end;
end;

procedure TFrmMain.mnuJumpTimeClick(Sender: TObject);
begin
  if not Assigned(FrmJumpTime) then
    FrmJumpTime := TFrmJumpTime.Create(Self);
  FrmJumpTime.ShowModal;
end;

procedure TFrmMain.mnuABRepeatClick(Sender: TObject);
var
  CurTime: Int64;
begin
  if FMediaPlayer = nil then Exit;
  CurTime := PlaybackPositionMS;

  if FATime < 0 then
  begin
    FATime := CurTime;
    FBTime := -1;
    ShowOSD('A-B: Point A Set (' + FormatTime(FATime) + ')');
  end
  else if (FATime >= 0) and (FBTime < 0) then
  begin
    if CurTime > FATime then
    begin
      FBTime := CurTime;
      ShowOSD('A-B: Looping ' + FormatTime(FATime) + ' -> ' + FormatTime(FBTime));
    end
    else
      ShowOSD('Point B must be after Point A!');
  end
  else
  begin
    FATime := -1;
    FBTime := -1;
    ShowOSD('A-B: Repeat Cleared');
  end;
end;

procedure TFrmMain.mnuNextFrameClick(Sender: TObject);
begin
  if FDecodedFrameUS>=0 then begin StepDecodedFrame(True);Exit;end;
  if (FMediaPlayer = nil) or not EnforceIPTVPolicy then Exit;
  libvlc_media_player_next_frame(FMediaPlayer);
  ShowOSD('Next Frame');
end;

procedure TFrmMain.mnuPrevFrameClick(Sender: TObject);
begin
  if not EnforceIPTVPolicy then Exit;
  StepDecodedFrame(False);
end;

procedure TFrmMain.RestartCurrentMedia;
begin
  if (FPlatformMedia.OriginalURL<>'') and (FMediaPlayer<>nil) then
  begin
    FPlatformRestoreURL:=FPlatformMedia.OriginalURL;
    FPlatformRestoreMS:=Max(Int64(0),libvlc_media_player_get_time(FMediaPlayer));
    FPlatformRestorePause:=libvlc_media_player_get_state(FMediaPlayer)=libvlc_Paused;
    PlayFile(FPlatformMedia.OriginalURL);
    Exit;
  end;
  if (FCurrentFile='') or not EnforceIPTVPolicy then Exit;
  var Path := FCurrentFile; var ResumeKey := FIPTVResumeKey;
  var PolicyKey := FActiveIPTVPolicyKey; var OriginalURL := FOnlineVideoURL;
  var Title := ''; var Stalker := False;
  var Index := FPlaylistPaths.IndexOf(PolicyKey);
  if (PolicyKey<>'') and (Index>=0) then
  begin
    Title := lstPlaylist.Items[Index];
    Stalker := FStalkerSources.ContainsKey(PolicyKey);
  end;
  var Options := TStringList.Create;
  try
    var Stored: TStringList;
    if FPlaylistOptions.TryGetValue(Path,Stored) then
      for var Option in Stored do if not StartsText(':sout',Option) then Options.Add(Option);
    PlayFile(Path,Options,OriginalURL,False,Title,ResumeKey,PolicyKey);
    if Stalker then
    begin
      FStalkerPlaybackGeneration := FPlatformRequest;
      FStalkerLinkStartedAt := GetTickCount64;
      if (FCurrentFile=Path) and (FCurrentMedia<>nil) and not FPlaybackFailed then
        BeginStalkerPulse;
    end;
  finally Options.Free; end;
end;

procedure TFrmMain.CycleVideoRotation;
var
  CurPos: Int64;
  NextTransform: Integer;
begin
  if (FMediaPlayer = nil) or (FCurrentFile = '') then Exit;
  // Transforms: 0: none, 1: 90, 2: 180, 3: 270
  case FSettings.Transform of
    0: NextTransform := 1;
    1: NextTransform := 2;
    2: NextTransform := 3;
    else NextTransform := 0;
  end;
  FSettings.Transform := NextTransform;
  var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try Store.WriteInteger('Video', 'Transform', NextTransform); finally Store.Free; end;

  CurPos := libvlc_media_player_get_time(FMediaPlayer);
  RestartCurrentMedia;
  if CurPos > 0 then SeekTo(CurPos);

  case NextTransform of
    0: ShowOSD('Rotation: 0° (Original)');
    1: ShowOSD('Rotation: 90° Clockwise');
    2: ShowOSD('Rotation: 180°');
    3: ShowOSD('Rotation: 270°');
  end;
end;

procedure TFrmMain.ToggleVideoFlipHorizontal;
var
  CurPos: Int64;
  NextTransform: Integer;
begin
  if (FMediaPlayer = nil) or (FCurrentFile = '') then Exit;
  // 4: hflip
  if FSettings.Transform = 4 then
    NextTransform := 0
  else
    NextTransform := 4;
  FSettings.Transform := NextTransform;
  var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try Store.WriteInteger('Video', 'Transform', NextTransform); finally Store.Free; end;

  CurPos := libvlc_media_player_get_time(FMediaPlayer);
  RestartCurrentMedia;
  if CurPos > 0 then SeekTo(CurPos);

  if NextTransform = 4 then
    ShowOSD('Mirror: Horizontal Flip ON')
  else
    ShowOSD('Mirror: Normal');
end;

procedure TFrmMain.ToggleSkipOpening;
begin
  FSettings.SkipOpening := not FSettings.SkipOpening;
  var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try
    Store.WriteBool('Playback', 'SkipOpening', FSettings.SkipOpening);
  finally
    Store.Free;
  end;

  if Assigned(mnuSkipOpening) then
    mnuSkipOpening.Checked := FSettings.SkipOpening;

  if FSettings.SkipOpening then
    ShowOSD(Format('Skip Opening: ON (%ds)', [FSettings.SkipOpeningSeconds]))
  else
    ShowOSD('Skip Opening: OFF');
end;

procedure TFrmMain.ToggleSkipEnding;
begin
  FSettings.SkipEnding := not FSettings.SkipEnding;
  var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try
    Store.WriteBool('Playback', 'SkipEnding', FSettings.SkipEnding);
  finally
    Store.Free;
  end;

  if Assigned(mnuSkipEnding) then
    mnuSkipEnding.Checked := FSettings.SkipEnding;

  if FSettings.SkipEnding then
    ShowOSD(Format('Skip Ending: ON (%ds)', [FSettings.SkipEndingSeconds]))
  else
    ShowOSD('Skip Ending: OFF');
end;

procedure TFrmMain.GenerateThumbnailSheet;
begin
  if (FMediaExportJob <> nil) and not FMediaExportJob.Finished then
  begin ShowOSD('A media capture is already running.'); Exit; end;
  if FMediaExportJob <> nil then FMediaExportJob.Cancel;
  FMediaExportJob := nil;
  if (FMediaPlayer = nil) or (FCurrentFile = '') or FCurrentFile.Contains('://') or
    (not MediaPathNeedsBackgroundIO(FCurrentFile) and not FileExists(FCurrentFile)) then
  begin
    ShowOSD('No media file loaded for thumbnail sheet');
    Exit;
  end;

  var TotalLen := libvlc_media_player_get_length(FMediaPlayer);
  if TotalLen <= 1000 then
  begin
    ShowOSD('Video duration too short for thumbnail sheet');
    Exit;
  end;

  ShowOSD('Generating thumbnail sheet (12 frames)...');
  try
    FMediaExportJob := TThumbnailSheetGenerator.GenerateAsync(
    FVlcInstance,
    FCurrentFile,
    PlayerDataPath('snapshots'),
    4, 3,
    TotalLen,
    nil,
    procedure(const OutFile: string; Success: Boolean; const Err: string)
    begin
      if GAppClosing then Exit;
      if FClosing then Exit;
      if Success then
        ShowOSD('Thumbnail sheet saved: ' + ExtractFileName(OutFile))
      else
        ShowOSD('Failed to generate thumbnail sheet: ' + Err);
    end
  );
  except ShowOSD('The media capture could not be started.'); end;
end;

procedure TFrmMain.mnuSkipOpeningClick(Sender: TObject);
begin
  ToggleSkipOpening;
end;

procedure TFrmMain.mnuSkipEndingClick(Sender: TObject);
begin
  ToggleSkipEnding;
end;

procedure TFrmMain.mnuThumbnailSheetClick(Sender: TObject);
begin
  GenerateThumbnailSheet;
end;

procedure TFrmMain.OpenScreenCapture;
var
  Options: TStringList;
begin
  Options := TStringList.Create;
  try
    Options.Add(':screen-fps=30');
    FPlaylistPaths.Add('screen://');
    lstPlaylist.Items.Add('Desktop Screen');
    PlayMediaAtIndex(FPlaylistPaths.Count - 1, Options);
    ShowOSD('Screen Capture: Desktop (30 FPS)');
  finally
    Options.Free;
  end;
end;

procedure TFrmMain.GenerateAnimatedGif;
var
  CurPos: Int64;
begin
  if (FMediaExportJob <> nil) and not FMediaExportJob.Finished then
  begin ShowOSD('A media capture is already running.'); Exit; end;
  if FMediaExportJob <> nil then FMediaExportJob.Cancel;
  FMediaExportJob := nil;
  if (FMediaPlayer = nil) or (FCurrentFile = '') or FCurrentFile.Contains('://') or
    (not MediaPathNeedsBackgroundIO(FCurrentFile) and not FileExists(FCurrentFile)) then
  begin
    ShowOSD('No media file loaded for GIF creation');
    Exit;
  end;

  CurPos := libvlc_media_player_get_time(FMediaPlayer);
  if CurPos < 0 then CurPos := 0;

  ShowOSD('Creating Animated GIF (3s at 10 FPS)...');
  try
    FMediaExportJob := TGifMaker.GenerateGifAsync(
    FVlcInstance,
    FCurrentFile,
    PlayerDataPath('snapshots'),
    CurPos,
    3000,
    10,
    480,
    nil,
    procedure(const OutFile: string; Success: Boolean; const Err: string)
    begin
      if GAppClosing then Exit;
      if FClosing then Exit;
      if Success then
        ShowOSD('Animated GIF saved: ' + ExtractFileName(OutFile))
      else
        ShowOSD('Failed to create GIF: ' + Err);
    end
  );
  except ShowOSD('The media capture could not be started.'); end;
end;

procedure TFrmMain.StopAudioRecording;
begin
  var WasRecording:=FAudioRecording;FAudioRecording:=False;
  var Recorder:=FAudioRecorderPlayer;FAudioRecorderPlayer:=nil;
  if Recorder<>nil then
  begin
    try
      try
        if Assigned(libvlc_media_player_stop) then libvlc_media_player_stop(Recorder);
      finally
        if Assigned(libvlc_media_player_release) then libvlc_media_player_release(Recorder);
      end;
    except end;
  end;
  FAudioIPTVConnection:=nil;
  if FIPTVPolicyRefs<>nil then FIPTVPolicyRefs.Remove('record:legacy-audio');
  if WasRecording then
  begin
    var SavedSize:Int64:=0;
    try if (FAudioRecordPath<>'') and TFile.Exists(FAudioRecordPath) then
      SavedSize:=TFile.GetSize(FAudioRecordPath);except end;
    if SavedSize>44 then
      ShowOSD(Format('Audio Recording Saved: %s (%d KB)',
        [ExtractFileName(FAudioRecordPath),SavedSize div 1024]))
    else ShowOSD('Audio Recording Stopped');
  end;
end;

procedure TFrmMain.RecordAudioStream;
var
  DestDir, DestFile, BaseName, SoutOpt, StartOpt: string;
  RecMedia: Plibvlc_media_t;
  Utf8Path, Utf8Opt: UTF8String;
  CurSec: Double;
begin
  if FAudioRecording then
  begin
    StopAudioRecording;
    Exit;
  end;

  if (FMediaPlayer = nil) or (FVlcInstance = nil) or (FCurrentFile = '') then
  begin
    ShowOSD('No active media to record audio');
    Exit;
  end;

  var SourceLease:IIPTVConnectionLease:=nil;
  var SourcePolicy:=FActiveIPTVPolicy;
  if (FActiveIPTVPolicy.Scope<>'') and FCurrentFile.Contains('://') then
  begin
    if not EnforceIPTVPolicy then Exit;
    SourceLease:=TryAcquireIPTVConnection(FActiveIPTVPolicy.Scope,'legacy-audio');
    if SourceLease=nil then
    begin ShowOSD('The source connection limit is in use. Stop another source stream first.'); Exit; end;
  end;

  try
    try
  DestDir := PlayerDataPath('snapshots');
  if not TDirectory.Exists(DestDir) then TDirectory.CreateDirectory(DestDir);

  if Pos('://', FCurrentFile) = 0 then
    BaseName := TPath.GetFileNameWithoutExtension(FCurrentFile)
  else
    BaseName := 'LiveStream';

  DestFile := TPath.Combine(DestDir, Format('Audio_%s_%s.wav', [
    BaseName,
    FormatDateTime('yyyymmdd_hhnnss', Now)
  ]));

  Utf8Path := UTF8Encode(FCurrentFile);
  if Pos('://', FCurrentFile) > 0 then
    RecMedia := libvlc_media_new_location(FVlcInstance, PAnsiChar(Utf8Path))
  else
    RecMedia := libvlc_media_new_path(FVlcInstance, PAnsiChar(Utf8Path));

  if RecMedia = nil then
  begin
    ShowOSD('Audio Record: Could not open source stream');
    Exit;
  end;

  try
    if FCurrentFile.Contains('://') then
    begin
      var Stored:TStringList;var Agent:='';var Referrer:='';
      if (FPlaylistOptions<>nil) and FPlaylistOptions.TryGetValue(FCurrentFile,Stored) then
        for var Option in Stored do
          if StartsStr(':http-user-agent=',Option) then Agent:=Copy(Option,18,MaxInt)
          else if StartsStr(':http-referrer=',Option) then Referrer:=Copy(Option,16,MaxInt);
      for var Option in PlaylistPlaybackOptions(Agent,Referrer) do
      begin Utf8Opt:=UTF8Encode(Option);libvlc_media_add_option(RecMedia,PAnsiChar(Utf8Opt));end;
    end;
    SoutOpt := Format(':sout=#transcode{acodec=s16l,channels=2,samplerate=44100}:std{access=file,mux=wav,dst="%s"}', [DestFile]);
    Utf8Opt := UTF8Encode(SoutOpt);
    libvlc_media_add_option(RecMedia, PAnsiChar(Utf8Opt));
    libvlc_media_add_option(RecMedia, ':no-video');

    if (Pos('://', FCurrentFile) = 0) and Assigned(libvlc_media_player_get_time) then
    begin
      CurSec := Max(0.0, libvlc_media_player_get_time(FMediaPlayer) / 1000.0);
      if CurSec > 0.5 then
      begin
        StartOpt := Format(':start-time=%.2f', [CurSec], TFormatSettings.Invariant);
        Utf8Opt := UTF8Encode(StartOpt);
        libvlc_media_add_option(RecMedia, PAnsiChar(Utf8Opt));
      end;
    end;

    FAudioRecorderPlayer := libvlc_media_player_new_from_media(RecMedia);
  finally
    libvlc_media_release(RecMedia);
  end;

  if (FAudioRecorderPlayer <> nil) and (libvlc_media_player_play(FAudioRecorderPlayer) = 0) then
  begin
    FAudioRecordPath := DestFile;
    FAudioIPTVConnection:=SourceLease;
    if SourceLease<>nil then
      RegisterIPTVPolicy('record:legacy-audio',SourcePolicy.Scope,SourcePolicy.Category);
    FAudioRecording := True;
    ShowOSD('Recording Audio -> ' + ExtractFileName(DestFile) + ' (Press Ctrl+Shift+R to stop)');
  end
  else
  begin
    StopAudioRecording;
    ShowOSD('Audio Record: Failed to start WAV capture');
  end;
    except
      FAudioRecordPath:='';
      StopAudioRecording;
      ShowOSD('Audio recording could not start. Check the source and recording folder.');
    end;
  finally
    if not FAudioRecording then StopAudioRecording;
  end;
end;

procedure TFrmMain.mnuScreenCaptureClick(Sender: TObject);
begin
  OpenScreenCapture;
end;

procedure TFrmMain.mnuAudioRecordClick(Sender: TObject);
begin
  RecordAudioStream;
end;

procedure TFrmMain.mnuAnimatedGifClick(Sender: TObject);
begin
  GenerateAnimatedGif;
end;

procedure TFrmMain.SaveOnlineVideoClick(Sender: TObject);
begin
  if FPlatformMedia.URL <> '' then
  begin
    SaveCurrentPlatformCopy;
    Exit;
  end;
  if Assigned(FOnlineVideoSaveProgress) then
  begin
    FOnlineVideoSaveProgress.Show;
    FOnlineVideoSaveProgress.BringToFront;
    Exit;
  end;
  if FOnlineVideoURL = '' then
  begin
    ShowOSD('Open a YouTube video to save it.');
    Exit;
  end;
  var URL := FOnlineVideoURL;
  var Agent := FOnlineVideoAgent;
  var Dialog := TSaveDialog.Create(Self);
  try
    Dialog.Title := Translate('Save YouTube Video');
    Dialog.Filter := LocalizeFilter('MP4 video (*.mp4)|*.mp4');
    Dialog.DefaultExt := 'mp4';
    Dialog.Options := [ofPathMustExist, ofNoChangeDir];
    var Title := Trim(FOnlineVideoTitle);
    if Title = '' then Title := 'YouTube video';
    for var I := 1 to Length(Title) do
      if (Title[I] < ' ') or CharInSet(Title[I], ['<', '>', ':', '"', '/', '\', '|', '?', '*']) then
        Title[I] := '_';
    Dialog.FileName := Copy(Title, 1, 120) + '.mp4';
    if not ExecuteNativeFileDialog(Dialog) then Exit;
    var Destination := Dialog.FileName;
    if FileExists(Destination) then
    begin
      ShowOSD('Choose a filename that does not already exist.');
      Exit;
    end;
    FOnlineVideoSaveProgress := TVideoSaveProgress.Create(Self);
    try
      FOnlineVideoSaveProgress.OnClose := OnlineVideoSaveClose;
      FOnlineVideoSaveProgress.Show;
      StartOnlineVideoSave(URL, Agent, Destination);
    except
      FreeAndNil(FOnlineVideoSaveProgress);
      raise;
    end;
  finally
    Dialog.Free;
  end;
end;

procedure TFrmMain.OnlineVideoSaveClose(Sender: TObject; var Action: TCloseAction);
begin
  FOnlineVideoSaveProgress := nil;
  Action := caFree;
end;

procedure TFrmMain.StartOnlineVideoSave(const URL, Agent, Destination: string);
begin
  FOnlineVideoSaveProgress.BeginAttempt;
  FOnlineVideoSaveProgress.Task := SaveOnlineMP4Async(URL, Agent, Destination,
    procedure(Percent, RemainingSeconds: Integer)
    begin
      if not GAppClosing and Assigned(FOnlineVideoSaveProgress) then
        FOnlineVideoSaveProgress.UpdateProgress(Percent, RemainingSeconds);
    end,
    procedure(const ErrorMessage: string; Cancelled, Interrupted: Boolean)
    begin
      if GAppClosing or not Assigned(FOnlineVideoSaveProgress) then Exit;
      FOnlineVideoSaveProgress.Task := nil;
      if Interrupted and not FCloseAfterOnlineSave then
      begin
        FOnlineVideoSaveProgress.ShowInterrupted(
          procedure begin StartOnlineVideoSave(URL, Agent, Destination); end);
        Exit;
      end;
      FreeAndNil(FOnlineVideoSaveProgress);
      if FCloseAfterOnlineSave then Close
      else if Cancelled then ShowOSD('Video save cancelled.')
      else if ErrorMessage = '' then ShowOSD('Saved: ' + ExtractFileName(Destination))
      else PlayerMessage('Could not save the YouTube video.' + sLineBreak + ErrorMessage);
    end);
end;

procedure TFrmMain.mnuRecordVideoMP4Click(Sender: TObject);
begin
  RecordVideoStream;
end;

function TFrmMain.StartPreciseClip(const Source, Destination: string;
  ClipStart, ClipEnd: Int64): Boolean;
begin
  Result := False;
  if FClipExportJob <> nil then
  begin ShowOSD('A precise clip is still finishing.'); Exit; end;
  var ErrorText := '';
  FClipExportJob := StartPreciseMediaClip(Source, Destination, ClipStart, ClipEnd, ErrorText);
  Result := FClipExportJob <> nil;
  if Result then FClipExportProgress := -1
  else ShowOSD('Could not start the precise clip: ' + ErrorText);
end;

procedure TFrmMain.VideoExportTick(Sender: TObject);
begin
  if FClipExportJob <> nil then
  begin
    var Snapshot := FClipExportJob.Snapshot;
    if not Snapshot.Finished then
    begin
      if not FClosing and (Snapshot.Progress <> FClipExportProgress) and
        ((Snapshot.Progress mod 10) = 0) then
      begin
        FClipExportProgress := Snapshot.Progress;
        ShowOSD(Format('Saving MP4 clip: %d%%', [Snapshot.Progress]));
      end;
      Exit;
    end;
    FClipExportJob := nil;
    // The worker has joined its process, validated the actual output and
    // committed it atomically before reporting Saved. No UI file promotion.
    FVideoRecording := False;
    StopVideoRecording;
    if not FClosing then
      if Snapshot.Saved then
        ShowOSD('MP4 clip saved: ' + ExtractFileName(Snapshot.Destination))
      else if Snapshot.Cancelled then ShowOSD('MP4 clip cancelled.')
      else ShowOSD('Could not save MP4 clip: ' + Snapshot.ErrorCode);
    Exit;
  end;
  if FVideoRecorderPlayer = nil then Exit;
  case libvlc_media_player_get_state(FVideoRecorderPlayer) of
    libvlc_Ended: StopVideoRecording;
    libvlc_Error:
      begin
        var FailedPath := FVideoRecordPath;
        FVideoRecordPath := '';
        StopVideoRecording;
        if FailedPath <> '' then System.SysUtils.DeleteFile(FailedPath);
        ShowOSD('Could not save MP4 clip');
      end;
  end;
end;

procedure TFrmMain.StopVideoRecording;
begin
  var WasRecording:=FVideoRecording;FVideoRecording:=False;
  if FClipExportJob <> nil then
  begin
    FClipExportJob.Cancel;
    FLocalRecordingFile := '';
    if not FClipExportJob.Snapshot.Finished then
    begin
      // Keep the owned job/timer until its child process and output cleanup
      // really finish. Closing the form only cancels; global worker shutdown
      // owns the final join, without a callback to this form.
      FVideoExporting := True;
      if not FClosing then ShowOSD('Cancelling the MP4 clip...');
      Exit;
    end;
    FClipExportJob := nil;
  end;
  FLocalRecordingFile := '';
  if Assigned(FVideoExportTimer) then FVideoExportTimer.Enabled := False;
  FVideoExporting := False;
  var Recorder:=FVideoRecorderPlayer;FVideoRecorderPlayer:=nil;
  if Recorder<>nil then
  begin
    try
      try
        if Assigned(libvlc_media_player_stop) then libvlc_media_player_stop(Recorder);
      finally
        if Assigned(libvlc_media_player_release) then libvlc_media_player_release(Recorder);
      end;
    except end;
  end;
  if FVideoRecorderInstance <> nil then
  begin
    var RecorderInstance:=FVideoRecorderInstance;FVideoRecorderInstance:=nil;
    try if Assigned(libvlc_release) then libvlc_release(RecorderInstance);except end;
  end;
  FVideoIPTVConnection:=nil;
  if FIPTVPolicyRefs<>nil then FIPTVPolicyRefs.Remove('record:legacy-video');
  if WasRecording then
  begin
    var SavedSize:Int64:=0;
    try if (FVideoRecordPath<>'') and TFile.Exists(FVideoRecordPath) then
      SavedSize:=TFile.GetSize(FVideoRecordPath);except end;
    if SavedSize>32 then
      ShowOSD(Format('MP4 Recording Saved: %s (%d KB)',
        [ExtractFileName(FVideoRecordPath),SavedSize div 1024]))
    else
      ShowOSD('MP4 Recording Stopped');
  end;
end;

procedure TFrmMain.RecordVideoStream;
const
  RecorderOptions: array[0..3] of PAnsiChar =
    ('--quiet', '--ignore-config', '--avcodec-hw=none', '--sout-mux-caching=3000');
var
  DestDir, DestFile, BaseName, SoutOpt, StartOpt: string;
  RecMedia: Plibvlc_media_t;
  Utf8Path, Utf8Opt: UTF8String;
  Tracks, Track: PPlibvlc_media_track_t;
  TrackCount: Cardinal;
  HasH264, Compatible, HasAudio, ExportClip, PreserveClipMarks: Boolean;
  ClipStart, ClipEnd: Int64;
begin
  PreserveClipMarks:=False;
  if FVideoExporting then
  begin
    if FClipExportJob <> nil then StopVideoRecording
    else ShowOSD('Finishing the previous MP4 clip');
    Exit;
  end;
  if FVideoRecording then
  begin
    StopVideoRecording;
    Exit;
  end;

  if FIsAudioOnly then
  begin ShowOSD('Video clipping requires a video source.'); Exit; end;
  if (FMediaPlayer = nil) or (FVlcInstance = nil) or (FCurrentFile = '') then
  begin
    ShowOSD('No active media to record MP4 video');
    Exit;
  end;

  var SourceLease:IIPTVConnectionLease:=nil;
  var SourcePolicy:=FActiveIPTVPolicy;
  if (FActiveIPTVPolicy.Scope<>'') and FCurrentFile.Contains('://') then
  begin
    if not EnforceIPTVPolicy then Exit;
    SourceLease:=TryAcquireIPTVConnection(FActiveIPTVPolicy.Scope,'legacy-video');
    if SourceLease=nil then
    begin ShowOSD('The source connection limit is in use. Stop another source stream first.'); Exit; end;
  end;

  ExportClip := not FCurrentFile.Contains('://');
  ClipStart := 0;
  ClipEnd := 0;
  if ExportClip then
  begin
    ClipEnd := PlaybackPositionMS;
    if ClipEnd < 0 then
    begin
      FLocalRecordingFile := '';
      ShowOSD('Start playback before recording');
      Exit;
    end;
    if not SameText(FLocalRecordingFile, FCurrentFile) then
    begin
      FLocalRecordingFile := FCurrentFile;
      FLocalRecordingStart := ClipEnd;
      FLocalRecordingEnd := -1;
      ShowOSD('Recording clip. Press Alt+C to finish');
      Exit;
    end;
    ClipStart := FLocalRecordingStart;
    if FLocalRecordingEnd>ClipStart then ClipEnd:=FLocalRecordingEnd;
    if ClipEnd - ClipStart < 250 then
    begin
      ShowOSD('Record at least a quarter second of playback');
      Exit;
    end;
    FLocalRecordingEnd:=ClipEnd;
  end;

  try
    try
  DestDir := PlayerDataPath('recordings');
  if not TDirectory.Exists(DestDir) then TDirectory.CreateDirectory(DestDir);

  if Pos('://', FCurrentFile) = 0 then
    BaseName := TPath.GetFileNameWithoutExtension(FCurrentFile)
  else
    BaseName := 'LiveVideo';

  DestFile := TPath.Combine(DestDir, Format('Video_%s_%s.mp4', [
    BaseName,
    FormatDateTime('yyyymmdd_hhnnss', Now)
  ]));

  if ExportClip then
  begin
    // Precise local clipping uses the verified bounded media-tool worker.
    // An unavailable toolkit or rejected source never falls through to the
    // approximate live recorder and reports a misleading precise success.
    if not StartPreciseClip(FCurrentFile, DestFile, ClipStart, ClipEnd) then
    begin PreserveClipMarks:=True;Exit;end;
    FLocalRecordingFile:='';FLocalRecordingEnd:=-1;
    FVideoRecordPath := DestFile;
    FVideoIPTVConnection:=SourceLease;
    if SourceLease<>nil then
      RegisterIPTVPolicy('record:legacy-video',SourcePolicy.Scope,SourcePolicy.Category);
    FVideoRecording := True;
    FVideoExporting := True;
    if FVideoExportTimer = nil then
    begin
      FVideoExportTimer := TTimer.Create(Self);
      FVideoExportTimer.Interval := 150;
      FVideoExportTimer.OnTimer := VideoExportTick;
    end;
    FVideoExportTimer.Enabled := True;
    ShowOSD('Saving MP4 clip...');
    Exit;
  end;

  // The recorder must decode both streams independently of the display
  // engine, whose hardware surfaces can delay the first encoded frame.
  FVideoRecorderInstance := libvlc_new(Length(RecorderOptions), @RecorderOptions[0]);
  if FVideoRecorderInstance = nil then
  begin
    ShowOSD('MP4 Record: Could not initialize the recorder');
    Exit;
  end;

  Utf8Path := UTF8Encode(FCurrentFile);
  if Pos('://', FCurrentFile) > 0 then
    RecMedia := libvlc_media_new_location(FVideoRecorderInstance, PAnsiChar(Utf8Path))
  else
    RecMedia := libvlc_media_new_path(FVideoRecorderInstance, PAnsiChar(Utf8Path));

  if RecMedia = nil then
  begin
    StopVideoRecording;
    ShowOSD('MP4 Record: Could not open source media');
    Exit;
  end;

  try
    if FCurrentFile.Contains('://') then
    begin
      var Stored:TStringList;var Agent:='';var Referrer:='';
      if (FPlaylistOptions<>nil) and FPlaylistOptions.TryGetValue(FCurrentFile,Stored) then
        for var Option in Stored do
          if StartsStr(':http-user-agent=',Option) then Agent:=Copy(Option,18,MaxInt)
          else if StartsStr(':http-referrer=',Option) then Referrer:=Copy(Option,16,MaxInt);
      for var Option in PlaylistPlaybackOptions(Agent,Referrer) do
      begin Utf8Opt:=UTF8Encode(Option);libvlc_media_add_option(RecMedia,PAnsiChar(Utf8Opt));end;
    end;
    HasH264 := False;
    HasAudio := False;
    Compatible := False;
    Tracks := nil;
    if (FCurrentMedia <> nil) and Assigned(libvlc_media_tracks_get) and
      Assigned(libvlc_media_tracks_release) then
    begin
      TrackCount := libvlc_media_tracks_get(FCurrentMedia, @Tracks);
      if (Tracks <> nil) and (TrackCount > 0) then
      try
        Compatible := True;
        Track := Tracks;
        for var I := 1 to TrackCount do
        begin
          if Track^ <> nil then
            case Track^^.i_type of
              libvlc_track_video:
                if Track^^.i_codec = $34363268 { h264 } then HasH264 := True
                else Compatible := False;
              libvlc_track_audio:
                if Track^^.i_codec = $6134706D { mp4a } then HasAudio := True
                else Compatible := False;
            end;
          Inc(Track);
        end;
      finally
        libvlc_media_tracks_release(Tracks, TrackCount);
      end;
    end;
    if Compatible and HasH264 and HasAudio then
      SoutOpt := Format(':sout=#std{access=file,mux=mp4,dst="%s"}', [DestFile])
    else
      // Avformat normalizes timestamps from the transcoded streams.
      SoutOpt := Format(':sout=#transcode{vcodec=h264,venc=x264{preset=ultrafast,tune=zerolatency},vb=2500,acodec=mp4a,ab=128}:std{access=file,mux=avformat{mux=mp4},dst="%s"}', [DestFile]);
    Utf8Opt := UTF8Encode(SoutOpt);
    libvlc_media_add_option(RecMedia, PAnsiChar(Utf8Opt));

    if ExportClip then
    begin
      StartOpt := Format(':start-time=%.3f', [ClipStart / 1000], TFormatSettings.Invariant);
      Utf8Opt := UTF8Encode(StartOpt);
      libvlc_media_add_option(RecMedia, PAnsiChar(Utf8Opt));
      Utf8Opt := UTF8Encode(Format(':stop-time=%.3f', [ClipEnd / 1000], TFormatSettings.Invariant));
      libvlc_media_add_option(RecMedia, PAnsiChar(Utf8Opt));
    end;

    FVideoRecorderPlayer := libvlc_media_player_new_from_media(RecMedia);
  finally
    libvlc_media_release(RecMedia);
  end;

  if (FVideoRecorderPlayer <> nil) and (libvlc_media_player_play(FVideoRecorderPlayer) = 0) then
  begin
    FVideoRecordPath := DestFile;
    FVideoIPTVConnection:=SourceLease;
    if SourceLease<>nil then
      RegisterIPTVPolicy('record:legacy-video',SourcePolicy.Scope,SourcePolicy.Category);
    FVideoRecording := True;
    FVideoExporting := ExportClip;
    if ExportClip then
    begin
      if FVideoExportTimer = nil then
      begin
        FVideoExportTimer := TTimer.Create(Self);
        FVideoExportTimer.Interval := 150;
        FVideoExportTimer.OnTimer := VideoExportTick;
      end;
      FVideoExportTimer.Enabled := True;
      ShowOSD('Saving MP4 clip...');
    end
    else
      ShowOSD('Recording MP4 -> ' + ExtractFileName(DestFile) + ' (Press Alt+C to stop)');
  end
  else
  begin
    StopVideoRecording;
    ShowOSD('MP4 Record: Failed to start video capture');
  end;
    except
      FVideoRecordPath:='';
      StopVideoRecording;
      ShowOSD('Video recording could not start. Check the source and recording folder.');
    end;
  finally
    if not FVideoRecording and not PreserveClipMarks then StopVideoRecording;
  end;
end;

procedure TFrmMain.mnuWebRemoteClick(Sender: TObject);
begin
  ToggleWebRemoteServer(8080);
end;

procedure TFrmMain.ToggleWebRemoteServer(APort: Word);
begin
  if FWebRemote=nil then FWebRemote:=TWebRemoteServer.Create(APort);
  if FWebRemote.Running then
  begin
    FWebRemote.Stop;
    if Assigned(mnuWebRemote) then mnuWebRemote.Checked:=False;
    ShowOSD('Web remote stopped. Its pairing link is now invalid.');Exit;
  end;
  var Mode:=PlayerChooseSubtitle(['This computer only (HTTP)','Trusted private LAN (HTTP)','Private LAN with TLS 1.2 (HTTPS)'], 'Web remote access');
  if (Mode<0) or FClosing then Exit;
  var Address:='';var Certificate:='';
  if Mode in [1,2] then
  begin
    if not PlayerInput('Private LAN remote',
      'Enter this computer''s private IPv4 address. No router or firewall rule is created.',Address,True) then Exit;
    if FClosing then Exit;
  end;
  if Mode=2 then
  begin
    var TLSSettings:=TAppSettings.Create(PlayerDataPath('VLCModern.ini'));
    try Certificate:=TLSSettings.ReadString('Remote','CertificateThumbprint','');finally TLSSettings.Free;end;
    if not PlayerInput('HTTPS certificate','Current-user certificate thumbprint (tools/remote/New-RemoteCertificate.ps1 creates one):',Certificate,True) then Exit;
    if FClosing then Exit;
    APort:=8443;
  end;
  FWebRemote.Port:=APort;
  var Alive: TFunc<Boolean> := FPremiumAlive;
  var Command:TWebRemoteCommandProc:=procedure(const Cmd:string)
    begin
      if not Alive() then Exit;
      if Cmd='playpause' then mnuPlayPauseClick(nil)
      else if Cmd='stop' then mnuStopClick(nil)
      else if Cmd='prev' then mnuPreviousClick(nil)
      else if Cmd='next' then mnuNextClick(nil)
      else if Cmd='volup' then AdjustVolume(5)
      else if Cmd='voldown' then AdjustVolume(-5)
      else if Cmd='mute' then mnuMuteClick(nil)
      else if Cmd='fullscreen' then mnuFullscreenClick(nil)
      else if Cmd='back10' then JumpSeconds(-10)
      else if Cmd='fwd10' then JumpSeconds(10);
    end;
  var Started:Boolean;
  if Mode=0 then Started:=FWebRemote.Start(Command)
  else if Mode=1 then Started:=FWebRemote.StartLAN(Command,Trim(Address))
  else Started:=FWebRemote.StartTLS(Command,Trim(Address),Trim(Certificate));
  if not Started then begin ShowOSD('Web remote: '+FWebRemote.LastError);Exit;end;
  if Mode=2 then
  begin
    var TLSSettings:=TAppSettings.Create(PlayerDataPath('VLCModern.ini'));
    try TLSSettings.WriteString('Remote','CertificateThumbprint',Trim(Certificate));finally TLSSettings.Free;end;
  end;
  if Assigned(mnuWebRemote) then mnuWebRemote.Checked:=True;
  UpdatePremiumRemote;
  ShowRemotePairing;
end;

procedure TFrmMain.mnuSpeedItemClick(Sender: TObject);
var
  Rate: Single;
begin
  if not (Sender is TMenuItem) or (FMediaPlayer = nil) then Exit;
  Rate := TMenuItem(Sender).Tag / 100.0;
  ApplyPlaybackRate(Rate);
end;

procedure TFrmMain.cboSpeedChange(Sender: TObject);
var
  Rate: Single;
  S: string;
begin
  if FMediaPlayer = nil then Exit;
  S := StringReplace(cboSpeed.Text, 'x', '', [rfReplaceAll]);
  Rate := StrToFloatDef(S, 1.0);
  ApplyPlaybackRate(Rate);
end;

procedure TFrmMain.mnuAudioClick(Sender: TObject);
begin
  UpdateAudioTracksMenu(mnuAudioTrack);
  if Assigned(mnuVoiceClarifier) then mnuVoiceClarifier.Checked := FSettings.VoiceClarifier;
  if Assigned(mnuNightMode) then mnuNightMode.Checked := FSettings.NightMode;
  if Assigned(mnuHeadphoneSurround) then mnuHeadphoneSurround.Checked := FSettings.HeadphoneSurround;
  if Assigned(mnuKaraokeMode) then mnuKaraokeMode.Checked := FSettings.KaraokeMode;
  if Assigned(mnuAudioPassthrough) then mnuAudioPassthrough.Checked := FSettings.AudioPassthrough;

  if Assigned(popVoiceClarifier) then popVoiceClarifier.Checked := FSettings.VoiceClarifier;
  if Assigned(popNightMode) then popNightMode.Checked := FSettings.NightMode;
  if Assigned(popHeadphoneSurround) then popHeadphoneSurround.Checked := FSettings.HeadphoneSurround;
  if Assigned(popKaraokeMode) then popKaraokeMode.Checked := FSettings.KaraokeMode;
  if Assigned(popAudioPassthrough) then popAudioPassthrough.Checked := FSettings.AudioPassthrough;
end;

procedure TFrmMain.ToggleVoiceClarifier;
begin
  FSettings.VoiceClarifier := not FSettings.VoiceClarifier;
  var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try Store.WriteBool('Audio', 'VoiceClarifier', FSettings.VoiceClarifier); finally Store.Free; end;

  if Assigned(mnuVoiceClarifier) then mnuVoiceClarifier.Checked := FSettings.VoiceClarifier;
  if Assigned(popVoiceClarifier) then popVoiceClarifier.Checked := FSettings.VoiceClarifier;
  ApplyAudioEffects;

  if FSettings.VoiceClarifier then
    ShowOSD('Voice Clarifier: ON (+6dB Dialogue Boost)')
  else
    ShowOSD('Voice Clarifier: OFF');
end;

procedure TFrmMain.ToggleNightMode;
begin
  FSettings.NightMode := not FSettings.NightMode;
  var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try Store.WriteBool('Audio', 'NightMode', FSettings.NightMode); finally Store.Free; end;

  if Assigned(mnuNightMode) then mnuNightMode.Checked := FSettings.NightMode;
  if Assigned(popNightMode) then popNightMode.Checked := FSettings.NightMode;
  ApplyAudioEffects;

  if FSettings.NightMode then
    ShowOSD('Night Mode: ON (Dynamic Range Compressed)')
  else
    ShowOSD('Night Mode: OFF');
end;

procedure TFrmMain.ToggleHeadphoneSurround;
begin
  FSettings.HeadphoneSurround := not FSettings.HeadphoneSurround;
  var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try Store.WriteBool('Audio', 'HeadphoneSurround', FSettings.HeadphoneSurround); finally Store.Free; end;

  if Assigned(mnuHeadphoneSurround) then mnuHeadphoneSurround.Checked := FSettings.HeadphoneSurround;
  if Assigned(popHeadphoneSurround) then popHeadphoneSurround.Checked := FSettings.HeadphoneSurround;
  ApplyAudioEffects;

  if FSettings.HeadphoneSurround then
    ShowOSD('3D Headphone Surround: ON (Binaural HRTF)')
  else
    ShowOSD('3D Headphone Surround: OFF');
end;

procedure TFrmMain.ToggleKaraokeMode;
begin
  FSettings.KaraokeMode := not FSettings.KaraokeMode;
  var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try Store.WriteBool('Audio', 'KaraokeMode', FSettings.KaraokeMode); finally Store.Free; end;

  if Assigned(mnuKaraokeMode) then mnuKaraokeMode.Checked := FSettings.KaraokeMode;
  if Assigned(popKaraokeMode) then popKaraokeMode.Checked := FSettings.KaraokeMode;
  ApplyAudioEffects;

  if FSettings.KaraokeMode then
    ShowOSD('Karaoke Mode (Voice Removal): ON')
  else
    ShowOSD('Karaoke Mode: OFF');
end;

procedure TFrmMain.ToggleAudioPassthrough;
begin
  FAudioPCMOverride:=False;
  FAudioProfileActive:=False; FAudioProfilePending:=False; FAudioDelayPending:=False; FAudioProfileDelay:=0;
  FActiveAudioProfile:=Default(TAudioDeviceProfile);
  FSettings.AudioPassthrough := not FSettings.AudioPassthrough;
  var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try Store.WriteBool('Audio', 'AudioPassthrough', FSettings.AudioPassthrough); finally Store.Free; end;

  if Assigned(mnuAudioPassthrough) then mnuAudioPassthrough.Checked := FSettings.AudioPassthrough;
  if Assigned(popAudioPassthrough) then popAudioPassthrough.Checked := FSettings.AudioPassthrough;
  ApplyAudioEffects;

  if FSettings.AudioPassthrough then
    ShowOSD('Audio Passthrough (Bitstreaming): ON')
  else
    ShowOSD('Audio Passthrough: OFF');
end;

procedure TFrmMain.mnuVoiceClarifierClick(Sender: TObject);
begin
  ToggleVoiceClarifier;
end;

procedure TFrmMain.mnuNightModeClick(Sender: TObject);
begin
  ToggleNightMode;
end;

procedure TFrmMain.mnuHeadphoneSurroundClick(Sender: TObject);
begin
  ToggleHeadphoneSurround;
end;

procedure TFrmMain.mnuKaraokeModeClick(Sender: TObject);
begin
  ToggleKaraokeMode;
end;

procedure TFrmMain.mnuAudioPassthroughClick(Sender: TObject);
begin
  ToggleAudioPassthrough;
end;

procedure TFrmMain.ApplyVideoProfile(AProfile: Integer);
var
  C, B, G, S, H: Single;
  ProfileName: string;
begin
  case AProfile of
    1: // Cinema
    begin
      C := 1.15; B := 0.95; G := 1.10; S := 1.10; H := 0.0;
      ProfileName := 'Cinema';
    end;
    2: // Anime / Vivid
    begin
      C := 1.20; B := 1.05; G := 1.05; S := 1.35; H := 0.0;
      ProfileName := 'Anime / Vivid';
    end;
    3: // Eye Comfort / Night
    begin
      C := 0.95; B := 0.90; G := 0.95; S := 0.85; H := -5.0;
      ProfileName := 'Eye Comfort';
    end;
    4: // Noir / B&W
    begin
      C := 1.30; B := 1.00; G := 1.15; S := 0.0; H := 0.0;
      ProfileName := 'Noir (B&W)';
    end;
    5: // Sports / Vibrant
    begin
      C := 1.25; B := 1.10; G := 1.10; S := 1.30; H := 0.0;
      ProfileName := 'Sports / Vibrant';
    end;
    else
    begin
      AProfile := 0;
      C := 1.0; B := 1.0; G := 1.0; S := 1.0; H := 0.0;
      ProfileName := 'Default';
    end;
  end;

  FSettings.VideoProfile := AProfile;
  var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try Store.WriteInteger('Video', 'VideoProfile', AProfile); finally Store.Free; end;

  if (FMediaPlayer <> nil) and Assigned(libvlc_video_set_adjust_int) and Assigned(libvlc_video_set_adjust_float) then
  begin
    if libvlc_video_get_adjust_int(FMediaPlayer, libvlc_adjust_Enable) = 0 then
      libvlc_video_set_adjust_int(FMediaPlayer, libvlc_adjust_Enable, 1);
    libvlc_video_set_adjust_float(FMediaPlayer, libvlc_adjust_Contrast, C);
    libvlc_video_set_adjust_float(FMediaPlayer, libvlc_adjust_Brightness, B);
    libvlc_video_set_adjust_float(FMediaPlayer, libvlc_adjust_Gamma, G);
    libvlc_video_set_adjust_float(FMediaPlayer, libvlc_adjust_Saturation, S);
    libvlc_video_set_adjust_float(FMediaPlayer, libvlc_adjust_Hue, H);
  end;

  ShowOSD('Video Profile: ' + ProfileName);
end;

procedure TFrmMain.CycleVideoProfile;
begin
  ApplyVideoProfile((FSettings.VideoProfile + 1) mod 6);
end;

procedure TFrmMain.ApplyBufferPreset(APreset: Integer);
const
  PresetNames: array[0..3] of string = (
    'Low Latency (300 ms - Sports/Live)',
    'Balanced (1,200 ms - Standard)',
    'Buffer Shield (3,500 ms - Unstable Net)',
    'Ultra 4K Preload (10,000 ms - 4K UHD)'
  );
begin
  APreset := EnsureRange(APreset, 0, 3);
  FSettings.BufferPreset := APreset;
  var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try Store.WriteInteger('Network', 'BufferPreset', APreset); finally Store.Free; end;

  ShowOSD('Buffer Mode: ' + PresetNames[APreset]);
end;

procedure TFrmMain.CycleBufferPreset;
begin
  ApplyBufferPreset((FSettings.BufferPreset + 1) mod 4);
end;

procedure TFrmMain.ApplyLayoutPreset(APreset: Integer);
begin
  case APreset of
    0: // Normal
    begin
      pnlMenuBar.Visible := True;
      pnlBottom.Visible := True;
      if FIsBorderless then mnuBorderlessClick(nil);
      ShowOSD('Layout: Normal View');
    end;
    1: // Compact
    begin
      pnlMenuBar.Visible := False;
      pnlBottom.Visible := True;
      if FIsBorderless then mnuBorderlessClick(nil);
      ShowOSD('Layout: Compact View');
    end;
    2: // Minimalist Pure Video
    begin
      pnlMenuBar.Visible := False;
      pnlBottom.Visible := False;
      if not FIsBorderless then mnuBorderlessClick(nil);
      ShowOSD('Layout: Minimalist (Pure Video)');
    end;
  end;
end;

procedure TFrmMain.ToggleShader(AShader: TShaderFilter);
var
  CurPos: Int64;
  ShaderName: string;
  IsEnabled: Boolean;
begin
  case AShader of
    sfInvert:
    begin
      FSettings.ShaderInvert := not FSettings.ShaderInvert;
      IsEnabled := FSettings.ShaderInvert;
      ShaderName := 'Invert Colors';
      var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
      try Store.WriteBool('VideoShaders', 'Invert', IsEnabled); finally Store.Free; end;
    end;
    sfSharpen:
    begin
      FSettings.ShaderSharpen := not FSettings.ShaderSharpen;
      IsEnabled := FSettings.ShaderSharpen;
      ShaderName := 'Sharpen Details';
      var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
      try Store.WriteBool('VideoShaders', 'Sharpen', IsEnabled); finally Store.Free; end;
    end;
    sfEdgeDetect:
    begin
      FSettings.ShaderEdgeDetect := not FSettings.ShaderEdgeDetect;
      IsEnabled := FSettings.ShaderEdgeDetect;
      ShaderName := 'Edge Detect (Cartoon)';
      var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
      try Store.WriteBool('VideoShaders', 'EdgeDetect', IsEnabled); finally Store.Free; end;
    end;
    sfFilmGrain:
    begin
      FSettings.ShaderFilmGrain := not FSettings.ShaderFilmGrain;
      IsEnabled := FSettings.ShaderFilmGrain;
      ShaderName := 'Film Grain';
      var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
      try Store.WriteBool('VideoShaders', 'FilmGrain', IsEnabled); finally Store.Free; end;
    end;
    sfDenoise:
    begin
      FSettings.ShaderDenoise := not FSettings.ShaderDenoise;
      IsEnabled := FSettings.ShaderDenoise;
      ShaderName := '3D Denoise (Clean Noise)';
      var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
      try Store.WriteBool('VideoShaders', 'Denoise', IsEnabled); finally Store.Free; end;
    end;
    sfSepia:
    begin
      FSettings.ShaderSepia := not FSettings.ShaderSepia;
      IsEnabled := FSettings.ShaderSepia;
      ShaderName := 'Sepia (Vintage)';
      var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
      try Store.WriteBool('VideoShaders', 'Sepia', IsEnabled); finally Store.Free; end;
    end;
    sfPosterize:
    begin
      FSettings.ShaderPosterize := not FSettings.ShaderPosterize;
      IsEnabled := FSettings.ShaderPosterize;
      ShaderName := 'Posterize (Pop Art)';
      var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
      try Store.WriteBool('VideoShaders', 'Posterize', IsEnabled); finally Store.Free; end;
    end;
    sfAnaglyph:
    begin
      FSettings.ShaderAnaglyph := not FSettings.ShaderAnaglyph;
      IsEnabled := FSettings.ShaderAnaglyph;
      ShaderName := '3D Anaglyph (Red/Cyan)';
      var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
      try Store.WriteBool('VideoShaders', 'Anaglyph', IsEnabled); finally Store.Free; end;
    end;
  else
    Exit;
  end;

  if (FMediaPlayer <> nil) and (FCurrentFile <> '') then
  begin
    CurPos := libvlc_media_player_get_time(FMediaPlayer);
    RestartCurrentMedia;
    if CurPos > 0 then SeekTo(CurPos);
  end;

  if IsEnabled then
    ShowOSD('Shader: ' + ShaderName + ' ON')
  else
    ShowOSD('Shader: ' + ShaderName + ' OFF');
end;

procedure TFrmMain.ResetAllShaders;
var CurPos: Int64;
begin
  FSettings.ShaderInvert := False;
  FSettings.ShaderSharpen := False;
  FSettings.ShaderEdgeDetect := False;
  FSettings.ShaderFilmGrain := False;
  FSettings.ShaderDenoise := False;
  FSettings.ShaderSepia := False;
  FSettings.ShaderPosterize := False;
  FSettings.ShaderAnaglyph := False;

  var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try
    Store.WriteBool('VideoShaders', 'Invert', False);
    Store.WriteBool('VideoShaders', 'Sharpen', False);
    Store.WriteBool('VideoShaders', 'EdgeDetect', False);
    Store.WriteBool('VideoShaders', 'FilmGrain', False);
    Store.WriteBool('VideoShaders', 'Denoise', False);
    Store.WriteBool('VideoShaders', 'Sepia', False);
    Store.WriteBool('VideoShaders', 'Posterize', False);
    Store.WriteBool('VideoShaders', 'Anaglyph', False);
  finally Store.Free; end;

  if (FMediaPlayer <> nil) and (FCurrentFile <> '') then
  begin
    CurPos := libvlc_media_player_get_time(FMediaPlayer);
    RestartCurrentMedia;
    if CurPos > 0 then SeekTo(CurPos);
  end;

  ShowOSD('Shaders: All Effects Disabled');
end;

procedure TFrmMain.mnuProfileItemClick(Sender: TObject);
begin
  if Sender is TMenuItem then
    ApplyVideoProfile(TMenuItem(Sender).Tag);
end;

procedure TFrmMain.mnuShaderItemClick(Sender: TObject);
begin
  if Sender is TMenuItem then
    ToggleShader(TShaderFilter(TMenuItem(Sender).Tag));
end;

procedure TFrmMain.mnuResetShadersClick(Sender: TObject);
begin
  ResetAllShaders;
end;

procedure TFrmMain.ApplyAudioChannelChoice(Channel:Integer;const Caption:string);
begin
  if (Channel<1) or (Channel>5) then Exit;
  if LeavePCMForAction(procedure begin ApplyAudioChannelChoice(Channel,Caption);end) then Exit;
  if (FMediaPlayer=nil) or not Assigned(libvlc_audio_set_channel) then Exit;
  FSettings.ChannelMode:=Channel;FAudioPreferencesApplied:=False;
  var Store:=TAppSettings.Create(PlayerDataPath('VLCModern.ini'));
  try Store.WriteInteger('Audio','ChannelMode',Channel);finally Store.Free;end;
  if libvlc_audio_set_channel(FMediaPlayer,Channel)=0 then
  begin FAudioPreferencesApplied:=True;ShowOSD('Audio Channel: '+Caption);end
  else ShowOSD('Audio channel preference saved; the current output did not accept the change.');
end;

procedure TFrmMain.mnuAudioChannelClick(Sender: TObject);
begin
  if not (Sender is TMenuItem) then Exit;
  var Channel:=TMenuItem(Sender).Tag;var Caption:=TMenuItem(Sender).Caption;
  ApplyAudioChannelChoice(Channel,Caption);
end;

procedure TFrmMain.mnuSubtitleClick(Sender: TObject);
begin
  UpdateSubtitleTracksMenu(mnuSubTrack);
end;

procedure TFrmMain.mnuVolUpClick(Sender: TObject);
begin
  AdjustVolume(5);
end;

procedure TFrmMain.mnuVolDownClick(Sender: TObject);
begin
  AdjustVolume(-5);
end;

procedure TFrmMain.mnuMuteClick(Sender: TObject);
begin
  OnModernMuteClick(Sender);
end;

procedure TFrmMain.tbVolumeChange(Sender: TObject);
begin
  if FPCMContinuity<>nil then begin OnModernVolumeChange(Sender,tbVolume.Position);Exit;end;
  if FMediaPlayer = nil then Exit;
  libvlc_audio_set_volume(FMediaPlayer, tbVolume.Position);
  lblVolPct.Caption := Format('%d%%', [tbVolume.Position]);
  ShowOSD(Format('Volume: %d%%', [tbVolume.Position]));
end;

procedure TFrmMain.mnuAudioDelayPlusClick(Sender: TObject);
var
  D: Int64;
begin
  if LeavePCMForAction(procedure begin mnuAudioDelayPlusClick(nil);end) then Exit;
  if FMediaPlayer = nil then Exit;
  D := libvlc_audio_get_delay(FMediaPlayer) + 50000;
  libvlc_audio_set_delay(FMediaPlayer, D);
  ShowOSD(Format('Audio Delay: %d ms', [D div 1000]));
end;

procedure TFrmMain.mnuAudioDelayMinusClick(Sender: TObject);
var
  D: Int64;
begin
  if LeavePCMForAction(procedure begin mnuAudioDelayMinusClick(nil);end) then Exit;
  if FMediaPlayer = nil then Exit;
  D := libvlc_audio_get_delay(FMediaPlayer) - 50000;
  libvlc_audio_set_delay(FMediaPlayer, D);
  ShowOSD(Format('Audio Delay: %d ms', [D div 1000]));
end;

procedure TFrmMain.TriggerFullscreenControls;
begin
  if not FIsFullscreen or not IsWindowEnabled(Handle) then Exit;
  pnlBottom.Visible := True;
  if FDockWindow.Dismissing then FDockWindow.Present(FDockWindow.RestingBounds, True)
  else if not FDockWindow.Visible then FDockWindow.Present(FDockWindow.BoundsRect, True);
  pnlVideo.Cursor := crDefault;
  pnlVideoContainer.Cursor := crDefault;
  if Assigned(tmrFullscreenHide) then
  begin
    tmrFullscreenHide.Enabled := False;
    tmrFullscreenHide.Interval := 3000;
    tmrFullscreenHide.Enabled := True;
  end;
end;

procedure TFrmMain.WatchFullscreenMouse(Sender: TObject);
var Pt: TPoint; VideoBounds: TRect;
begin
  if FClosing or not FIsFullscreen or not Enabled or not IsWindowEnabled(Handle) then Exit;
  if GetAncestor(GetForegroundWindow, GA_ROOTOWNER) <> Handle then Exit;
  GetCursorPos(Pt);
  if FHasFullscreenMouse and (Pt = FLastFullscreenMouse) then Exit;
  FLastFullscreenMouse := Pt;
  FHasFullscreenMouse := True;
  VideoBounds := BoundsRect;
  if PtInRect(VideoBounds, Pt) then TriggerFullscreenControls;
end;

procedure TFrmMain.OnFullscreenHideTimer(Sender: TObject);
var
  Pt: TPoint;
begin
  if not FIsFullscreen then
  begin
    if Assigned(tmrFullscreenHide) then tmrFullscreenHide.Enabled := False;
    Exit;
  end;

  GetCursorPos(Pt);
  if PtInRect(FDockWindow.BoundsRect, Pt) or
     (Assigned(cardSeekPreview) and cardSeekPreview.Showing) or
     (PlayerMenuWindow <> nil) then
    Exit;

  FDockWindow.Dismiss(True);
  if Assigned(cardSeekPreview) then cardSeekPreview.Visible := False;
  pnlVideo.Cursor := crNone;
  pnlVideoContainer.Cursor := crNone;
  if Assigned(tmrFullscreenHide) then tmrFullscreenHide.Enabled := False;
end;

procedure TFrmMain.WMUserVideoDrag(var Msg: TMessage);
begin
  if Assigned(tmrClickPause) then tmrClickPause.Enabled := False;
  if FIsFullscreen then Exit;
  FVideoDragging := True;
  ReleaseCapture;
  Perform(WM_SYSCOMMAND, $F012, 0);
end;

procedure TFrmMain.WMUserVideoMouseMove(var Msg: TMessage);
begin
  if FIsFullscreen then
    TriggerFullscreenControls;
end;

// Where the film itself is on the screen, without its black bars. Empty when
// there is no picture.
function TFrmMain.PictureOnScreen(const Area: TRect): TRect;
var W, H: Cardinal;
begin
  Result := TRect.Empty;
  if (FMediaPlayer = nil) or FIsAudioOnly or not Assigned(libvlc_video_get_size) or Area.IsEmpty then Exit;
  if not (libvlc_media_player_get_state(FMediaPlayer) in [libvlc_Playing, libvlc_Paused]) then Exit;
  W := 0; H := 0;
  if (libvlc_video_get_size(FMediaPlayer, 0, @W, @H) <> 0) or (W = 0) or (H = 0) then Exit;
  var Shape: Double := W / H;
  var Chosen := FSettings.Crop;
  if Chosen = 'Default' then Chosen := FSettings.AspectRatio;
  var Colon := Pos(':', Chosen);
  if Colon > 0 then
  begin
    var Wide := StrToFloatDef(Copy(Chosen, 1, Colon - 1), 0, TFormatSettings.Invariant);
    var High := StrToFloatDef(Copy(Chosen, Colon + 1, MaxInt), 0, TFormatSettings.Invariant);
    if (Wide > 0) and (High > 0) then Shape := Wide / High;
  end
  else if FSettings.Transform in [1, 3, 6, 7] then Shape := H / W;
  var PW := Area.Width;
  var PH := Round(PW / Shape);
  if PH > Area.Height then begin PH := Area.Height; PW := Round(PH * Shape); end;
  if FSettings.ZoomPercent > 0 then begin PW := Area.Width; PH := Area.Height; end;
  Result := Bounds(Area.Left + (Area.Width - PW) div 2, Area.Top + (Area.Height - PH) div 2, PW, PH);
end;

procedure TFrmMain.mnuFullscreenClick(Sender: TObject);
begin
  SwitchFullscreen;
end;

procedure TFrmMain.SwitchFullscreen;
var
  Mon: TMonitor;
begin
  if FFloatingPlayback then ToggleFloatingPlayback(nil);
  if Assigned(FPlaylistShift) then FPlaylistShift.Finish;
  OnSeekBarLeave(nil);
  HidePlaybackOSD;
  FIsFullscreen := not FIsFullscreen;
  // One step from the old size to the new one, as Windows itself does it. No
  // size in between is ever set, so none is seen.
  var Place := Default(TWindowPlacement);
  Place.length := SizeOf(Place);
  if FIsFullscreen then
  begin
    FHasFullscreenMouse := False;
    FOldWindowState := WindowState;
    FWasPlaylistVisible := FPlaylistTarget;
    FWasBottomVisible := pnlBottom.Visible;

    if Assigned(modernTitleBar) then modernTitleBar.Visible := False;
    if Assigned(pnlMenuBar) then pnlMenuBar.Visible := False;
    pnlPlaylist.Visible := False;
    FPlaylistTarget := False;
    btnPlaylistToggle.IsActive := False;
    mnuViewPlaylist.Checked := False;
    popPlaylist.Checked := False;

    GetWindowPlacement(Handle, @Place);
    FOldPlace := Place;
    FOldBounds := BoundsRect;
    if FOldWindowState = wsMaximized then
    begin
      // Its size when it is not maximised; the place is counted from the work area.
      FOldBounds := Place.rcNormalPosition;
      var Work := Screen.MonitorFromWindow(Handle);
      FOldBounds.Offset(Work.WorkareaRect.Left - Work.Left, Work.WorkareaRect.Top - Work.Top);
      SetWindowLong(Handle, GWL_STYLE, GetWindowLong(Handle, GWL_STYLE) and not WS_MAXIMIZE);
    end;
    var DoNotRound: DWORD := 1; // DWMWCP_DONOTROUND
    DwmSetWindowAttribute(Handle, 33, @DoNotRound, SizeOf(DoNotRound));

    Mon := Screen.MonitorFromWindow(Handle);
    if Mon <> nil then
      SetWindowPos(Handle, HWND_TOP, Mon.Left, Mon.Top, Mon.Width, Mon.Height,
        SWP_NOOWNERZORDER or SWP_FRAMECHANGED);

    // Floating control bar in fullscreen: does not resize pnlVideoContainer or recreate D3D swapchain
    pnlBottom.Align := alNone;
    pnlBottom.SetBounds(0, ClientHeight - MulDiv(94, CurrentPPI, 96), ClientWidth, MulDiv(94, CurrentPPI, 96));
    pnlBottom.Visible := True;
    pnlBottom.BringToFront;
    RepositionModernControls;
    FFullscreenMouseTimer.Enabled := True;
    TriggerFullscreenControls;
  end
  else
  begin
    if Assigned(tmrFullscreenHide) then tmrFullscreenHide.Enabled := False;
    FFullscreenMouseTimer.Enabled := False;
    FDockWindow.Dismiss(False);
    pnlBottom.Parent := Self;
    cardBottomDock.Align := alNone;
    cardBottomDock.CornerRadius := 14;
    pnlVideo.Cursor := crDefault;
  pnlVideoContainer.Cursor := crDefault;
    if FOldWindowState = wsMaximized then
    begin
      FOldPlace.length := SizeOf(FOldPlace);
      FOldPlace.showCmd := SW_SHOWMAXIMIZED;
      SetWindowPlacement(Handle, @FOldPlace);
    end
    else BoundsRect := FOldBounds;
    EnableDwmRoundedCorners(Handle);
    if Assigned(modernTitleBar) then modernTitleBar.Visible := not FIsBorderless;
    if Assigned(pnlMenuBar) then pnlMenuBar.Visible := not FIsBorderless;

    pnlBottom.Align := alBottom;
    pnlBottom.Visible := FWasBottomVisible;
    SetPlaylistVisible(FWasPlaylistVisible, False);
    SetWindowPos(Handle, 0, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE or SWP_NOZORDER or SWP_FRAMECHANGED);
  end;
  RedrawWindow(Handle,nil,0,RDW_INVALIDATE or RDW_ALLCHILDREN or RDW_UPDATENOW);
end;

procedure TFrmMain.pnlVideoDblClick(Sender: TObject);
var Msg: TMessage;
begin
  Msg := Default(TMessage);
  WMUserVideoDblClick(Msg);
end;

procedure TFrmMain.ExecuteVideoDoubleAction(Sender: TObject);
begin
  case FSettings.DoubleClick of
    0: mnuFullscreenClick(Sender);
    1: mnuPlayPauseClick(Sender);
    2:
      begin
        cboAspect.ItemIndex := (cboAspect.ItemIndex + 1) mod cboAspect.Items.Count;
        ApplyAspectRatio(cboAspect.Text);
      end;
  end;
end;

procedure TFrmMain.pnlVideoMouseDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
  begin
    FVideoDownPt := Point(X, Y);
    FVideoDragging := False;
  end;
end;

procedure TFrmMain.pnlVideoMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
var Pt: TPoint;
begin
  if FIsFullscreen then
  begin
    GetCursorPos(Pt);
    if not FHasFullscreenMouse or (Pt <> FLastFullscreenMouse) then
    begin
      FLastFullscreenMouse := Pt;
      FHasFullscreenMouse := True;
      TriggerFullscreenControls;
    end;
  end;

  if (ssLeft in Shift) and not FVideoDragging and not FIsFullscreen and
     ((Abs(X - FVideoDownPt.X) > 4) or (Abs(Y - FVideoDownPt.Y) > 4)) then
  begin
    FVideoDragging := True;
    FClickActionApplied := False;
    if Assigned(tmrClickPause) then
      tmrClickPause.Enabled := False;
    ReleaseCapture;
    Perform(WM_SYSCOMMAND, $F012, 0);
  end;
end;

procedure TFrmMain.pnlVideoClick(Sender: TObject);
var
  Msg: TMessage;
begin
  if not FVideoDragging then
  begin
    FillChar(Msg, SizeOf(Msg), 0);
    WMUserVideoLeftClick(Msg);
  end;
end;

procedure TFrmMain.pnlVideoMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  Pt: TPoint;
begin
  if Button = mbRight then
  begin
    UpdateAudioTracksMenu(popAudioTrack);
    UpdateSubtitleTracksMenu(popSubTrack);
    Pt := pnlVideo.ClientToScreen(Point(X, Y));
    PopupMenuVideoPopup(PopupMenuVideo);
    ShowPlayerMenu(Self, PopupMenuVideo.Items, Pt);
  end;
end;

procedure TFrmMain.FormMouseWheel(Sender: TObject; Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint; var Handled: Boolean);
var
  PlaylistRect: TRect;
  Origin: TPoint;
  Step: Int64;
begin
  PlaylistRect := pnlPlaylist.ClientRect;
  Origin := pnlPlaylist.ClientToScreen(Point(0, 0));
  OffsetRect(PlaylistRect, Origin.X, Origin.Y);
  if pnlPlaylist.Visible and PtInRect(PlaylistRect, MousePos) then Exit;

  if (ssShift in Shift) or (ssCtrl in Shift) then
  begin
    Step := FSettings.JumpShort;
    if ssCtrl in Shift then Step := FSettings.JumpMedium;
    if WheelDelta > 0 then JumpSeconds(Step) else JumpSeconds(-Step);
    Handled := True;
    Exit;
  end;

  if not FSettings.WheelVolume then Exit;
  if WheelDelta > 0 then AdjustVolume(5) else AdjustVolume(-5);
  Handled := True;
end;

procedure TFrmMain.PopupMenuVideoPopup(Sender: TObject);
begin
  UpdateAudioTracksMenu(popAudioTrack);
  UpdateSubtitleTracksMenu(popSubTrack);
  UpdateChaptersMenu;
  UpdateTitlesMenu;
end;

procedure TFrmMain.mnuAlwaysOnTopClick(Sender: TObject);
begin
  mnuAlwaysOnTop.Checked := not mnuAlwaysOnTop.Checked;
  if Assigned(popAlwaysOnTop) then popAlwaysOnTop.Checked := mnuAlwaysOnTop.Checked;
  if Assigned(mnuViewAlwaysOnTop) then mnuViewAlwaysOnTop.Checked := mnuAlwaysOnTop.Checked;
  if mnuAlwaysOnTop.Checked then
  begin
    SetWindowPos(Handle, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE or SWP_NOACTIVATE);
    ShowOSD('Always on Top: ON');
  end
  else
  begin
    SetWindowPos(Handle, HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE or SWP_NOACTIVATE);
    ShowOSD('Always on Top: OFF');
  end;
  var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try Store.WriteBool('Window', 'AlwaysOnTop', mnuAlwaysOnTop.Checked);
  finally Store.Free; end;
end;

procedure TFrmMain.ShowComponentDownload(Percent: Integer);
begin
  if FClosing or GAppClosing then Exit;
  FComponentNotice := True;
  var Text := Translate('Downloading YouTube components (first time only):') + ' ' + IntToStr(Percent) + '%';
  // Stays up until the download result replaces it (downloads are capped at 120 s).
  ConfigureTextOSD(130000, FSettings.OSDFontSize);
  ShowOSD(Text);
  ConfigureTextOSD(FSettings.OSDDuration, FSettings.OSDFontSize);
end;

procedure TFrmMain.RestoreAlwaysOnTop;
begin
  var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try
    if not Store.ReadBool('Window', 'AlwaysOnTop', False) then Exit;
  finally Store.Free; end;
  mnuAlwaysOnTop.Checked := True;
  if Assigned(popAlwaysOnTop) then popAlwaysOnTop.Checked := True;
  if Assigned(mnuViewAlwaysOnTop) then mnuViewAlwaysOnTop.Checked := True;
  SetWindowPos(Handle, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE or SWP_NOACTIVATE);
end;

procedure TFrmMain.ApplyAspectRatio(const ARatio: string);
var
  AnsiR: AnsiString;
begin
  if FMediaPlayer = nil then Exit;
  FSettings.AspectRatio := ARatio;
  if ARatio = 'Default' then
    libvlc_video_set_aspect_ratio(FMediaPlayer, nil)
  else
  begin
    AnsiR := AnsiString(LibVLCRatio(ARatio));
    libvlc_video_set_aspect_ratio(FMediaPlayer, PAnsiChar(AnsiR));
  end;
  ShowOSD('Aspect: ' + ARatio);
end;

procedure TFrmMain.mnuAspectItemClick(Sender: TObject);
begin
  if Sender is TMenuItem then
  begin
    ApplyAspectRatio(TMenuItem(Sender).Caption);
    cboAspect.Text := TMenuItem(Sender).Caption;
  end;
end;

procedure TFrmMain.cboAspectChange(Sender: TObject);
begin
  ApplyAspectRatio(cboAspect.Text);
end;

procedure TFrmMain.mnuCropClick(Sender: TObject);
var
  CropStr: AnsiString;
begin
  if not (Sender is TMenuItem) or (FMediaPlayer = nil) then Exit;
  CropStr := AnsiString(TMenuItem(Sender).Caption);
  FSettings.Crop := string(CropStr);
  if CropStr = 'Default' then
    libvlc_video_set_crop_geometry(FMediaPlayer, nil)
  else
    libvlc_video_set_crop_geometry(FMediaPlayer, PAnsiChar(LibVLCRatio(string(CropStr))));
  ShowOSD('Crop: ' + string(CropStr));
end;

procedure TFrmMain.mnuDeinterlaceClick(Sender: TObject);
var
  Mode: AnsiString;
begin
  if not (Sender is TMenuItem) or (FMediaPlayer = nil) then Exit;
  Mode := AnsiString(TMenuItem(Sender).Caption);
  if Mode = 'off' then FSettings.Deinterlace := 0
  else if Mode = 'auto' then FSettings.Deinterlace := 1
  else if FSettings.Deinterlace < 2 then FSettings.Deinterlace := 2;
  var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try Store.WriteInteger('Video', 'Deinterlace', FSettings.Deinterlace); finally Store.Free; end;
  case FSettings.Deinterlace of
    0: libvlc_video_set_deinterlace(FMediaPlayer, nil);
    1: ApplyAudioEffects;
    2: libvlc_video_set_deinterlace(FMediaPlayer, 'yadif2x');
    3: libvlc_video_set_deinterlace(FMediaPlayer, 'bob');
    4: libvlc_video_set_deinterlace(FMediaPlayer, 'linear');
  end;
  ShowOSD('Deinterlace: ' + string(Mode));
end;

procedure TFrmMain.mnuSnapshotClick(Sender: TObject);
var
  SnapDir, SnapPath, BaseName, TimeStr: string;
  Utf8Snap: UTF8String;
  CurTime: Int64;
begin
  if FMediaPlayer = nil then Exit;
  SnapDir := IncludeTrailingPathDelimiter(TPath.Combine(TPath.GetPicturesPath, 'VLC Modern\Snapshots'));
  if GetEnvironmentVariable('VLC_SETTINGS_TEST_ID')<>'' then
    SnapDir := IncludeTrailingPathDelimiter(TPath.GetFullPath('build\tests\output\snapshots'));
  System.SysUtils.ForceDirectories(SnapDir);

  if (FCurrentFile <> '') and (Pos('://', FCurrentFile)=0) then
    BaseName := TPath.GetFileNameWithoutExtension(FCurrentFile)
  else
    BaseName := 'snapshot';

  CurTime := 0;
  if Assigned(libvlc_media_player_get_time) then
    CurTime := PlaybackPositionMS;

  TimeStr := FormatTime(CurTime).Replace(':', '-');
  SnapPath := SnapDir + Format('%s_%s_%s.png', [BaseName, TimeStr, FormatDateTime('hhnnss', Now)]);
  Utf8Snap := UTF8Encode(SnapPath);
  if (FDecodedFrameImage<>nil) and FDecodedFrameImage.Visible then
  begin
    var DecodedPNG:=TPngImage.Create;
    try
      DecodedPNG.Assign(FDecodedFrameImage.Picture.Bitmap);
      SnapPath:=ChangeFileExt(SnapPath,'')+'_'+Copy(TGUID.NewGuid.ToString,2,8)+'.png';
      DecodedPNG.SaveToFile(SnapPath);
    finally DecodedPNG.Free;end;
    ShowOSD('Displayed decoded frame saved: '+ExtractFileName(SnapPath));Exit;
  end;

  if libvlc_video_take_snapshot(FMediaPlayer, 0, PAnsiChar(Utf8Snap), 0, 0) = 0 then
    ShowOSD('Snapshot Saved: ' + ExtractFileName(SnapPath))
  else
    ShowOSD('Failed to take snapshot');
end;

procedure TFrmMain.mnuCleanSnapshotClick(Sender: TObject);
begin
  TakeCleanSnapshot;
end;

procedure TFrmMain.TakeCleanSnapshot;
var
  SnapDir, SnapPath, BaseName, TimeStr: string;
  Utf8Snap: UTF8String;
  CurTime: Int64;
  SavedSpu: Integer;
begin
  if FMediaPlayer = nil then Exit;
  SnapDir := IncludeTrailingPathDelimiter(TPath.Combine(TPath.GetPicturesPath, 'VLC Modern\Snapshots'));
  if GetEnvironmentVariable('VLC_SETTINGS_TEST_ID') <> '' then
    SnapDir := IncludeTrailingPathDelimiter(TPath.GetFullPath('build\tests\output\snapshots'));
  System.SysUtils.ForceDirectories(SnapDir);

  if (FCurrentFile <> '') and (Pos('://', FCurrentFile) = 0) then
    BaseName := TPath.GetFileNameWithoutExtension(FCurrentFile)
  else
    BaseName := 'snapshot';

  CurTime := 0;
  if Assigned(libvlc_media_player_get_time) then
    CurTime := PlaybackPositionMS;

  TimeStr := FormatTime(CurTime).Replace(':', '-');
  SnapPath := SnapDir + Format('%s_Clean_%s_%s.png', [BaseName, TimeStr, FormatDateTime('hhnnss', Now)]);
  Utf8Snap := UTF8Encode(SnapPath);
  if (FDecodedFrameImage<>nil) and FDecodedFrameImage.Visible then
  begin
    var DecodedPNG:=TPngImage.Create;
    try
      DecodedPNG.Assign(FDecodedFrameImage.Picture.Bitmap);
      SnapPath:=ChangeFileExt(SnapPath,'')+'_'+Copy(TGUID.NewGuid.ToString,2,8)+'.png';
      DecodedPNG.SaveToFile(SnapPath);
    finally DecodedPNG.Free;end;
    ShowOSD('Displayed decoded frame saved: '+ExtractFileName(SnapPath));Exit;
  end;

  SavedSpu := -1;
  if Assigned(libvlc_video_get_spu) then
    SavedSpu := libvlc_video_get_spu(FMediaPlayer);

  if (SavedSpu > 0) and Assigned(libvlc_video_set_spu) then
    libvlc_video_set_spu(FMediaPlayer, -1);

  try
    if (Assigned(libvlc_video_take_snapshot)) and (libvlc_video_take_snapshot(FMediaPlayer, 0, PAnsiChar(Utf8Snap), 0, 0) = 0) then
      ShowOSD('Clean Snapshot Saved: ' + ExtractFileName(SnapPath))
    else
      ShowOSD('Failed to take clean snapshot');
  finally
    if (SavedSpu > 0) and Assigned(libvlc_video_set_spu) then
      libvlc_video_set_spu(FMediaPlayer, SavedSpu);
  end;
end;

procedure TFrmMain.mnuDownloadOnlineSubClick(Sender: TObject);
begin
  DownloadSubtitlesOnline;
end;

procedure TFrmMain.DownloadSubtitlesOnline;
begin
  if (FCurrentFile = '') or (Pos('://', FCurrentFile) > 0) or
    (not MediaPathNeedsBackgroundIO(FCurrentFile) and not TFile.Exists(FCurrentFile)) then
  begin
    ShowOSD('Online Subtitles: Please open a local video file first');
    Exit;
  end;

  if ReadMediaServiceSecret('OpenSubtitlesKey') = '' then
  begin
    var Key := '';
    if not PlayerInput(Translate('OpenSubtitles API key'), Translate('Downloading subtitles needs a free API key from opensubtitles.com (Profile > API consumers). Paste your key here:'),
      Key, True, True) or (Trim(Key) = '') then Exit;
    WriteMediaServiceSecret('OpenSubtitlesKey', Trim(Key));
  end;

  TOpenSubtitlesDownloader.CancelPending;
  var RequestedGeneration := FPlatformRequest;
  ShowOSD('Searching OpenSubtitles...');
  var RequestedFile := FCurrentFile;
  var Languages:=FSettings.SubtitleLanguage;
  if Languages='' then Languages:='ar,en';
  TOpenSubtitlesDownloader.SearchAsync(RequestedFile,Languages,
    TSubtitleSearchComplete(procedure(const Matches: TArray<TSubtitleCandidate>; const ErrorMsg: string)
    begin
      if GAppClosing then Exit;
      if (FrmMain = nil) or FrmMain.FClosing or (RequestedGeneration<>FrmMain.FPlatformRequest) or
        not SameText(FrmMain.FCurrentFile, RequestedFile) then Exit;
      if ErrorMsg <> '' then
      begin
        FrmMain.ShowOSD('OpenSubtitles: ' + ErrorMsg);
        Exit;
      end;
      var Labels: TArray<string>;
      SetLength(Labels, Length(Matches));
      for var I := 0 to High(Matches) do
        Labels[I] := UpperCase(Matches[I].Language) + '  |  ' + Matches[I].ReleaseName;
      var Selected := PlayerChooseSubtitle(Labels);
      if (Selected < 0) or (Selected>=Length(Matches)) or GAppClosing then Exit;
      if RequestedGeneration<>FrmMain.FPlatformRequest then Exit;
      TOpenSubtitlesDownloader.DownloadCandidateAsync(Matches[Selected].FileID,
        procedure(const SubPath: string; Success: Boolean; const ErrorMsg: string)
        begin
          if GAppClosing or (FrmMain = nil) or FrmMain.FClosing or (RequestedGeneration<>FrmMain.FPlatformRequest) or
            not SameText(FrmMain.FCurrentFile, RequestedFile) then
          begin
            if SubPath <> '' then System.SysUtils.DeleteFile(SubPath);
            Exit;
          end;
          if Success and (SubPath <> '') then
          begin
            if FrmMain.LoadSubtitleFile(SubPath) then
            begin
              FrmMain.FGeneratedSubtitles.Add(SubPath);
              FrmMain.ShowOSD('Subtitles downloaded');
            end
            else
            begin
              System.SysUtils.DeleteFile(SubPath);
              FrmMain.ShowOSD('OpenSubtitles: could not load downloaded subtitle');
            end;
          end
          else
            FrmMain.ShowOSD('OpenSubtitles: ' + ErrorMsg);
        end
      );
    end));
end;

procedure TFrmMain.mnuTranslateSubClick(Sender: TObject);
begin
  TranslateCurrentSubtitle;
end;

procedure TFrmMain.TranslateCurrentSubtitle;
var
  TargetSRT: string;
begin
  var RequestedGeneration:=FPlatformRequest;
  TargetSRT := LoadedSrtPath; // the subtitle on screen first
  if (TargetSRT = '') and (FCurrentFile <> '') and (Pos('://', FCurrentFile) = 0) and
    not MediaPathNeedsBackgroundIO(FCurrentFile) then
  begin
    var Base := TPath.Combine(TPath.GetDirectoryName(FCurrentFile), TPath.GetFileNameWithoutExtension(FCurrentFile));
    if TFile.Exists(Base + '.srt') then
      TargetSRT := Base + '.srt'
    else if TFile.Exists(Base + '.en.srt') then
      TargetSRT := Base + '.en.srt';
  end;

  if (TargetSRT = '') or (not MediaPathNeedsBackgroundIO(TargetSRT) and not TFile.Exists(TargetSRT)) then
  begin
    if ExecutePlayerFileDialog(OpenDialogSub) then
      TargetSRT := OpenDialogSub.FileName;
  end;

  if (TargetSRT = '') or (not MediaPathNeedsBackgroundIO(TargetSRT) and not TFile.Exists(TargetSRT)) then
  begin
    ShowOSD('Translate Subtitles: No SRT subtitle found to translate');
    Exit;
  end;

  var Target:='';
  if not ChooseTranslationTarget(Target) then Exit;
  if not PlayerConfirm('Translate subtitles',
    'Send the subtitle text to Google Cloud Translation using your configured key? This service may charge your account. The original subtitle file is retained.') then Exit;
  if FClosing or (RequestedGeneration<>FPlatformRequest) then Exit;
  var TranslationOptions:=Default(TSubtitleTranslationOptions);
  TranslationOptions.Provider:=stpGoogleCloud; TranslationOptions.Consent:=True;
  TOpenSubtitlesDownloader.CancelPending;
  ShowOSD('Translating subtitles...');
  TOpenSubtitlesDownloader.TranslateSRTWithOptionsAsync(
    TargetSRT,
    Target,
    TranslationOptions,
    procedure(const SubPath: string; Success: Boolean; const ErrorMsg: string)
    begin
      if GAppClosing or (FrmMain=nil) or FrmMain.FClosing or
        (RequestedGeneration<>FrmMain.FPlatformRequest) then
      begin
        if SubPath<>'' then System.SysUtils.DeleteFile(SubPath);
        Exit;
      end;
      if Success and (SubPath <> '') then
      begin
        if LoadSubtitleFile(SubPath) then
        begin
          FGeneratedSubtitles.Add(SubPath);
          ShowOSD('Translated subtitles loaded: ' + ExtractFileName(SubPath));
        end
        else
        begin
          System.SysUtils.DeleteFile(SubPath);
          ShowOSD('The translated subtitle could not be loaded.');
        end;
      end
      else
        ShowOSD('Translation failed: ' + ErrorMsg);
    end
  );
end;

procedure TFrmMain.mnuLoad3DLUTClick(Sender: TObject);
var
  OpenDlg: TOpenDialog;
begin
  OpenDlg := TOpenDialog.Create(Self);
  try
    OpenDlg.Title := Translate('Select 3D LUT Color Profile');
    OpenDlg.Filter := LocalizeFilter('3D LUT Files (*.cube;*.3dl;*.lut)|*.cube;*.3dl;*.lut|All Files (*.*)|*.*');
    if ExecutePlayerFileDialog(OpenDlg) then
      Load3DLUTFile(OpenDlg.FileName);
  finally
    OpenDlg.Free;
  end;
end;

function TFrmMain.EnsureGPUShaderPipeline: Boolean;
var
  Err: string;
begin
  Result := False;
  if not PermitVideoEffects then Exit;
  if not Assigned(pnlVideo) or not pnlVideo.HandleAllocated then Exit;
  if FGPUShader = nil then
    FGPUShader := TD3D11ShaderRenderer.Create;
  if FGPUShaderActive and not FGPUShader.Initialized then
  begin
    DisableGPUShaderPipeline(True);
    Exit; // Native callbacks must finish before renderer buffers can be rebuilt.
  end;
  if not FGPUShader.Initialized then
  begin
    if not FGPUShader.Initialize(pnlVideo.Handle, Max(64, pnlVideo.Width), Max(64, pnlVideo.Height), Err) then
    begin
      ShowOSD('D3D11 Shader Init Error: ' + Err);
      Exit;
    end;
  end;
  if not FGPUShaderActive then
  begin
    FGPUShaderActive := True;
    if FMediaPlayer <> nil then
    begin
      var State := libvlc_media_player_get_state(FMediaPlayer);
      var Position := libvlc_media_player_get_time(FMediaPlayer);
      libvlc_media_player_stop(FMediaPlayer);
      libvlc_media_player_set_hwnd(FMediaPlayer, nil);
      if FCurrentMedia<>nil then
        libvlc_media_add_option_flag(FCurrentMedia,':avcodec-hw=none',2);
      FGPUShader.AttachToPlayer(FMediaPlayer);
      if (State in [libvlc_Playing, libvlc_Paused]) and EnforceIPTVPolicy then
      begin
        if (FCurrentPlaylistIndex >= 0) and (FCurrentPlaylistIndex < FPlaylistPaths.Count) and
         (StartsText('http://', PlaylistMediaPath(FPlaylistPaths[FCurrentPlaylistIndex])) or
          StartsText('https://', PlaylistMediaPath(FPlaylistPaths[FCurrentPlaylistIndex]))) and
         (libvlc_media_player_get_length(FMediaPlayer) <= 0) then
      begin
        PlayMediaAtIndex(FCurrentPlaylistIndex);
        Exit;
      end;
      libvlc_media_player_play(FMediaPlayer);
        if (Position > 0) and not FCurrentFile.Contains('://') then SeekTo(Position);
        if State = libvlc_Paused then libvlc_media_player_set_pause(FMediaPlayer, 1);
      end;
    end;
  end;
  Result := True;
end;

procedure TFrmMain.DisableGPUShaderPipeline(ForceResume: Boolean);
var
  Position: Int64;
  State: libvlc_state_t;
  Source: string;
begin
  if not FGPUShaderActive then Exit;
  FGPUShaderActive := False;
  State := libvlc_Stopped;
  Position := 0;
  Source := FCurrentFile;
  if FMediaPlayer <> nil then
  begin
    State := libvlc_media_player_get_state(FMediaPlayer);
    Position := libvlc_media_player_get_time(FMediaPlayer);
    // The stop joins VLC's video output before the callback state is released.
    libvlc_media_player_stop(FMediaPlayer);
    if Assigned(libvlc_video_set_callbacks) then
      libvlc_video_set_callbacks(FMediaPlayer, nil, nil, nil, nil);
    if Assigned(libvlc_video_set_format_callbacks) then
      libvlc_video_set_format_callbacks(FMediaPlayer, nil, nil);
    if Assigned(pnlVideo) and pnlVideo.HandleAllocated then
      libvlc_media_player_set_hwnd(FMediaPlayer, Pointer(pnlVideo.Handle));
  end;
  if FCurrentMedia<>nil then
  begin
    var Decoder:=PreferredDecoderOption(FSettings.Hardware,ReadPlaybackDeviceProfile);
    if FDecoderOverride<>'' then Decoder:=FDecoderOverride;
    if IsHLSReference(Source) and not FSettings.HLSHardware then Decoder:='none';
    var DecoderOption:=UTF8Encode(':avcodec-hw='+Decoder);
    libvlc_media_add_option_flag(FCurrentMedia,PAnsiChar(DecoderOption),2);
  end;
  if FGPUShader <> nil then
  begin
    FGPUShader.Flags := [];
    FGPUShader.ReleaseDevice;
  end;
  if not FClosing and (FMediaPlayer<>nil) and (Source <> '') and
    ((State in [libvlc_Playing,libvlc_Paused]) or
      (ForceResume and (State in [libvlc_Error,libvlc_Ended,libvlc_Buffering,libvlc_Opening]))) and EnforceIPTVPolicy then
  begin
    libvlc_media_player_play(FMediaPlayer);
    if (Position > 0) and not Source.Contains('://') then SeekTo(Position);
    if State = libvlc_Paused then libvlc_media_player_set_pause(FMediaPlayer, 1);
  end;
  if Assigned(mnuGPUAnime4K) then mnuGPUAnime4K.Checked := False;
  if Assigned(mnuGPUCAS) then mnuGPUCAS.Checked := False;
  if Assigned(mnuGPUDeband) then mnuGPUDeband.Checked := False;
  if Assigned(mnuGPUACES) then mnuGPUACES.Checked := False;
  if Assigned(mnuGPUCRT) then mnuGPUCRT.Checked := False;
  ShowOSD('Video effects disabled; native VLC output restored.');
end;

procedure TFrmMain.ToggleGPUShader(AFlag: TGPUShaderFlag);
const
  FlagNames: array[TGPUShaderFlag] of string = (
    'Edge and Line Enhance',
    'Adaptive Sharpen',
    'Noise Dither',
    'SDR Filmic Curve',
    'CRT Retro Scanlines',
    'TV->PC Levels (16-235 -> 0-255)',
    'BT.601 -> BT.709 Color Matrix',
    '3D LUT'
  );
begin
  if not EnsureGPUShaderPipeline then Exit;
  if AFlag in FGPUShader.Flags then
  begin
    FGPUShader.Flags := FGPUShader.Flags - [AFlag];
    ShowOSD('GPU Shader OFF: ' + FlagNames[AFlag]);
  end
  else
  begin
    FGPUShader.Flags := FGPUShader.Flags + [AFlag];
    ShowOSD('GPU Shader ON: ' + FlagNames[AFlag]);
  end;
  if Assigned(mnuGPUAnime4K) then mnuGPUAnime4K.Checked := gsAnime4K in FGPUShader.Flags;
  if Assigned(mnuGPUCAS) then mnuGPUCAS.Checked := gsCAS in FGPUShader.Flags;
  if Assigned(mnuGPUDeband) then mnuGPUDeband.Checked := gsDeband in FGPUShader.Flags;
  if Assigned(mnuGPUACES) then mnuGPUACES.Checked := gsACES in FGPUShader.Flags;
  if Assigned(mnuGPUCRT) then mnuGPUCRT.Checked := gsCRT in FGPUShader.Flags;
  if Assigned(mnuGPULevels) then mnuGPULevels.Checked := gsLevels16_235 in FGPUShader.Flags;
  if Assigned(mnuGPUBT601) then mnuGPUBT601.Checked := gsBT601to709 in FGPUShader.Flags;
end;

procedure TFrmMain.LoadCustomHLSLShader(const APath: string);
var
  Err: string;
begin
  if not EnsureGPUShaderPipeline then Exit;
  if FGPUShader.LoadCustomHLSL(APath, Err) then
    ShowOSD('Custom HLSL Shader Compiled: ' + ExtractFileName(APath))
  else
    ShowOSD('HLSL Compile Error: ' + Err);
end;

procedure TFrmMain.mnuGPUShaderItemClick(Sender: TObject);
begin
  if not (Sender is TMenuItem) then Exit;
  case TMenuItem(Sender).Tag of
    0: ToggleGPUShader(gsAnime4K);
    1: ToggleGPUShader(gsCAS);
    2: ToggleGPUShader(gsDeband);
    3: ToggleGPUShader(gsACES);
    4: ToggleGPUShader(gsCRT);
    5: ToggleGPUShader(gsLevels16_235);
    6: ToggleGPUShader(gsBT601to709);
  end;
end;

procedure TFrmMain.mnuGPULoadHLSLClick(Sender: TObject);
var
  OpenDlg: TOpenDialog;
begin
  OpenDlg := TOpenDialog.Create(Self);
  try
    OpenDlg.Title := Translate('Load Custom HLSL / PotPlayer PxShader (.hlsl, .txt)');
    OpenDlg.Filter := LocalizeFilter('HLSL / PotPlayer Shaders (*.hlsl;*.fx;*.txt)|*.hlsl;*.fx;*.txt|All Files (*.*)|*.*');
    if ExecutePlayerFileDialog(OpenDlg) then
      LoadCustomHLSLShader(OpenDlg.FileName);
  finally
    OpenDlg.Free;
  end;
end;

procedure TFrmMain.mnuGPUDisableClick(Sender: TObject);
begin
  DisableGPUShaderPipeline;
end;

procedure TFrmMain.mnu3DModeItemClick(Sender: TObject);
begin
  if Sender is TMenuItem then
    Set3DStereoMode(TMenuItem(Sender).Tag);
end;

procedure TFrmMain.Set3DStereoMode(AMode: Integer);
var
  W, H: Cardinal;
  CropStr: AnsiString;
begin
  F3DStereoMode := EnsureRange(AMode, 0, 2);
  if Assigned(mnu3DNormal) then mnu3DNormal.Checked := (F3DStereoMode = 0);
  if Assigned(mnu3DSBS) then mnu3DSBS.Checked := (F3DStereoMode = 1);
  if Assigned(mnu3DTAB) then mnu3DTAB.Checked := (F3DStereoMode = 2);

  if (FMediaPlayer <> nil) and Assigned(libvlc_video_set_crop_geometry) then
  begin
    W := 0; H := 0;
    if Assigned(libvlc_video_get_size) then
      libvlc_video_get_size(FMediaPlayer, 0, @W, @H);
    case F3DStereoMode of
      0:
      begin
        libvlc_video_set_crop_geometry(FMediaPlayer, nil);
        ShowOSD('3D Stereo: Normal 2D');
      end;
      1:
      begin
        if (W > 0) and (H > 0) then
          CropStr := AnsiString(Format('%dx%d+0+0', [W div 2, H]))
        else
          CropStr := '16:18';
        libvlc_video_set_crop_geometry(FMediaPlayer, PAnsiChar(CropStr));
        ShowOSD('3D Stereo: Side-by-Side (SBS) -> 2D');
      end;
      2:
      begin
        if (W > 0) and (H > 0) then
          CropStr := AnsiString(Format('%dx%d+0+0', [W, H div 2]))
        else
          CropStr := '32:9';
        libvlc_video_set_crop_geometry(FMediaPlayer, PAnsiChar(CropStr));
        ShowOSD('3D Stereo: Top-and-Bottom (TAB) -> 2D');
      end;
    end;
  end;
end;

procedure TFrmMain.mnuSleepTimerItemClick(Sender: TObject);
begin
  if Sender is TMenuItem then
    SetSleepTimerMinutes(TMenuItem(Sender).Tag);
end;

procedure TFrmMain.SetSleepTimerMinutes(AMinutes: Integer);
begin
  if AMinutes <= 0 then
  begin
    FSleepExpireTick := 0;
    ShowOSD('Sleep Timer: Off');
  end
  else
  begin
    FSleepExpireTick := GetTickCount64 + UInt64(AMinutes) * 60000;
    ShowOSD(Format('Sleep Timer: Player will close in %d minutes', [AMinutes]));
  end;
  if Assigned(mnuSleepOff) then mnuSleepOff.Checked := (AMinutes <= 0);
  if Assigned(mnuSleep15) then mnuSleep15.Checked := (AMinutes = 15);
  if Assigned(mnuSleep30) then mnuSleep30.Checked := (AMinutes = 30);
  if Assigned(mnuSleep60) then mnuSleep60.Checked := (AMinutes = 60);
  if Assigned(mnuSleep90) then mnuSleep90.Checked := (AMinutes = 90);
end;

procedure TFrmMain.mnuCycleAudioDeviceClick(Sender: TObject);
begin
  CycleAudioOutputDevice;
end;

procedure TFrmMain.CycleAudioOutputDevice;
begin
  var Devices:=AudioDeviceChoices;
  if Length(Devices)=0 then begin ShowOSD('Audio devices are still being discovered. Try again shortly.'); Exit; end;
  var Actual:string;
  if not TryGetLibVLCAudioDevice(FMediaPlayer,Actual) then Actual:=FSettings.AudioDeviceID;
  var Next:=0;
  for var I:=0 to High(Devices) do
    if SameText(Devices[I].ID,Actual) then begin Next:=(I+1) mod Length(Devices); Break; end;
  SelectAudioDevice(Devices[Next].ID,Devices[Next].Name);
end;

procedure TFrmMain.mnuSubSizePlusClick(Sender: TObject);
begin
  AdjustSubtitleSize(1);
end;

procedure TFrmMain.mnuSubSizeMinusClick(Sender: TObject);
begin
  AdjustSubtitleSize(-1);
end;

procedure TFrmMain.mnuSubMoveUpClick(Sender: TObject);
begin
  AdjustSubtitleMargin(10);
end;

procedure TFrmMain.mnuSubMoveDownClick(Sender: TObject);
begin
  AdjustSubtitleMargin(-10);
end;

procedure TFrmMain.AdjustSubtitleSize(Delta: Integer);
const
  SizeLabels: array[0..3] of string = ('Small (16)', 'Normal (22)', 'Large (28)', 'Extra Large (36)');
var
  Ini: TAppSettings;
  Idx: Integer;
begin
  Ini := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try
    Idx := EnsureRange(Ini.ReadInteger('Subtitles', 'Size', 1) + Delta, 0, 3);
    Ini.WriteInteger('Subtitles', 'Size', Idx);
  finally
    Ini.Free;
  end;
  ReloadPlayerPreferences;
  if (FMediaPlayer <> nil) and (FCurrentMedia <> nil) and
     (libvlc_media_player_get_state(FMediaPlayer) in [libvlc_Playing, libvlc_Paused]) then
    ApplyAudioEffects;
  ShowOSD('Subtitle Size: ' + SizeLabels[Idx]);
end;

procedure TFrmMain.AdjustSubtitleMargin(Delta: Integer);
var
  Ini: TAppSettings;
  NewMargin: Integer;
begin
  NewMargin := EnsureRange(FSettings.SubtitleMargin + Delta, 0, 200);
  Ini := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try
    Ini.WriteInteger('Subtitles', 'Margin', NewMargin);
  finally
    Ini.Free;
  end;
  FSettings.SubtitleMargin := NewMargin;
  if (FMediaPlayer <> nil) and (FCurrentMedia <> nil) and
     (libvlc_media_player_get_state(FMediaPlayer) in [libvlc_Playing, libvlc_Paused]) then
    ApplyAudioEffects;
  ShowOSD(Format('Subtitle Vertical Margin: %d px', [NewMargin]));
end;

procedure TFrmMain.Load3DLUTFile(const ALutPath: string);
begin
  if FLutLoadTask<>nil then FLutLoadTask.Cancel;
  var Alive: TFunc<Boolean> := FPremiumAlive; var Request:=FPlatformRequest; var Path:=ALutPath;
  FLutLoadTask:=ScheduleIPTVTask('premium:lut',tpBackground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Profile:TLut3DProfile; var ErrorText:string;
      var Success:=TLut3DProfile.LoadFromCube(Path,Profile,ErrorText);
      if Cancel.Cancelled or not Alive() then Exit;
      TThread.ForceQueue(nil,TThreadProcedure(procedure
        begin
          if Cancel.Cancelled or not Alive() or (Request<>FPlatformRequest) then Exit;
          if not Success then begin ShowOSD('3D LUT: '+ErrorText); Exit; end;
          if not EnsureGPUShaderPipeline then Exit;
          if (Request<>FPlatformRequest) or Cancel.Cancelled then Exit;
          if not FGPUShader.UploadLut3D(Profile,ErrorText) then
          begin ShowOSD('3D LUT: '+ErrorText); Exit; end;
          var Ini:=TAppSettings.Create(ExtractFilePath(ParamStr(0))+'VLCModern.ini');
          try Ini.WriteString('Video','Lut3DPath',Path); finally Ini.Free; end;
          FSettings.Lut3DPath:=Path;
          ShowOSD(Format('3D LUT active: %s (%dx%dx%d)',[Profile.Title,Profile.Size,Profile.Size,Profile.Size]));
        end));
    end);
  if FLutLoadTask=nil then ShowOSD('The LUT loader is busy. Try again shortly.')
  else ShowOSD('Preparing 3D LUT...');
end;

procedure TFrmMain.mnuScalingItemClick(Sender: TObject);
var
  TagVal: Integer;
begin
  if not (Sender is TMenuItem) then Exit;
  TagVal := TMenuItem(Sender).Tag;
  SetScalingAlgorithm(TagVal);
end;

procedure TFrmMain.SetScalingAlgorithm(AMode: Integer);
const
  ModeNames: array[0..3] of string = (
    'Spline36 (Sharp High-Quality)',
    'Lanczos (Anti-Aliased)',
    'Bicubic (Balanced)',
    'Bilinear (Fast)'
  );
var
  Ini: TAppSettings;
  SafeMode: Integer;
begin
  SafeMode := EnsureRange(AMode, 0, 3);
  Ini := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try
    Ini.WriteInteger('Video', 'ScalingMode', SafeMode);
  finally
    Ini.Free;
  end;
  FSettings.ScalingMode := SafeMode;

  if Assigned(mnuScaleSpline36) then mnuScaleSpline36.Checked := (SafeMode = 0);
  if Assigned(mnuScaleLanczos) then mnuScaleLanczos.Checked := (SafeMode = 1);
  if Assigned(mnuScaleBicubic) then mnuScaleBicubic.Checked := (SafeMode = 2);
  if Assigned(mnuScaleBilinear) then mnuScaleBilinear.Checked := (SafeMode = 3);

  if (FMediaPlayer <> nil) and (FCurrentMedia <> nil) and
     (libvlc_media_player_get_state(FMediaPlayer) in [libvlc_Playing, libvlc_Paused]) then
    ApplyAudioEffects;

  ShowOSD('Video Scaler: ' + ModeNames[SafeMode]);
end;

procedure RendererDiscovererCallback(p_event: Plibvlc_event_t; p_user_data: Pointer); cdecl;
begin
  // Native detach completes before the form fields are destroyed. Each queued
  // event thereafter consults an independent lifetime before dereferencing UI.
  try
    if (p_event=nil) or (p_user_data=nil) then Exit;
    var Form:=TFrmMain(p_user_data);
    var Alive:=Form.FRendererAlive;
    if not Assigned(Alive) or not Alive() then Exit;
    var Added:=p_event^.i_type=libvlc_RendererDiscovererItemAdded;
    if not Added and (p_event^.i_type<>libvlc_RendererDiscovererItemDeleted) then Exit;
    var Held:=HoldRendererEvent(Plibvlc_renderer_item_t(p_event^.u_ptr),Form.FRendererBudget);
    var Name:='Smart Display';
    if Added then
    begin
      var NamePtr:=libvlc_renderer_item_name(Held.Item);
      if NamePtr<>nil then Name:=Copy(UTF8ToString(NamePtr),1,128);
    end;
    TThread.ForceQueue(nil,TThreadProcedure(procedure
      begin
        if not Alive() then Exit;
        if Form.FClosing or (Form.FRendererItems=nil) or (Form.FRendererNames=nil) or (Form.FRendererIDs=nil) then Exit;
        var Item:=Held.Item;var Index:=Form.FRendererItems.IndexOf(Item);
        if Added then
        begin
          if (Index>=0) or (Form.FRendererItems.Count>=64) or (Form.FRendererNextID=High(NativeInt)) then Exit;
          libvlc_renderer_item_hold(Item); // The form list has its own native reference.
          Form.FRendererItems.Add(Item);Form.FRendererNames.Add(Name);
          Inc(Form.FRendererNextID);Form.FRendererIDs.Add(Form.FRendererNextID);
          Form.ShowOSD('Cast device found: '+Name);
        end
        else if Index>=0 then
        begin
          if Form.FActiveRendererIndex=Index then
          begin
            Form.mnuStopClick(nil);
            if Form.FMediaPlayer<>nil then libvlc_media_player_set_renderer(Form.FMediaPlayer,nil);
            Form.ShowOSD('The cast device disconnected. Playback stopped.');
            Form.FActiveRendererIndex:=-1;
          end
          else if Form.FActiveRendererIndex>Index then Dec(Form.FActiveRendererIndex);
          Form.FRendererItems.Delete(Index);Form.FRendererNames.Delete(Index);Form.FRendererIDs.Delete(Index);
          libvlc_renderer_item_release(Item);
        end;
      end));
  except { Never propagate a Delphi exception through a native event callback. } end;
end;

procedure TFrmMain.ReleaseRenderers;
var
  I: Integer;
  EM: Plibvlc_event_manager_t;
begin
  if Assigned(FRendererClose) then FRendererClose();
  if FRendererDiscoverer <> nil then
  begin
    try
      if Assigned(libvlc_renderer_discoverer_event_manager) and Assigned(libvlc_event_detach) then
      begin
        EM := libvlc_renderer_discoverer_event_manager(FRendererDiscoverer);
        if EM <> nil then
        begin
          if FRendererAddedAttached then libvlc_event_detach(EM,libvlc_RendererDiscovererItemAdded,@RendererDiscovererCallback,Self);
          if FRendererDeletedAttached then libvlc_event_detach(EM,libvlc_RendererDiscovererItemDeleted,@RendererDiscovererCallback,Self);
        end;
      end;
      if Assigned(libvlc_renderer_discoverer_stop) then
        libvlc_renderer_discoverer_stop(FRendererDiscoverer);
      if Assigned(libvlc_renderer_discoverer_release) then
        libvlc_renderer_discoverer_release(FRendererDiscoverer);
    except
    end;
    FRendererDiscoverer := nil;
  end;
  FRendererAddedAttached:=False;FRendererDeletedAttached:=False;
  FRendererAlive:=nil;FRendererClose:=nil;FRendererBudget:=nil;
  if (FMediaPlayer<>nil) and (FActiveRendererIndex>=0) and Assigned(libvlc_media_player_set_renderer) then
  begin
    if not FClosing then mnuStopClick(nil) else libvlc_media_player_stop(FMediaPlayer);
    libvlc_media_player_set_renderer(FMediaPlayer,nil);
  end;
  FActiveRendererIndex:=-1;
  if FRendererItems <> nil then
  begin
    if Assigned(libvlc_renderer_item_release) then
      for I := 0 to FRendererItems.Count - 1 do
        if FRendererItems[I] <> nil then
          libvlc_renderer_item_release(FRendererItems[I]);
    FreeAndNil(FRendererItems);
  end;
  FreeAndNil(FRendererNames);FreeAndNil(FRendererIDs);
end;

procedure TFrmMain.mnuRendererClick(Sender: TObject);
begin
  UpdateRendererMenu(mnuRenderer);
end;

procedure TFrmMain.UpdateRendererMenu(AMenu: TMenuItem);
var
  Item: TMenuItem;
  I: Integer;
begin
  if AMenu = nil then Exit;
  AMenu.Clear;

  Item := TMenuItem.Create(AMenu);
  Item.Caption := 'Local Display && Audio';
  Item.Tag := -1;
  Item.Checked := (FActiveRendererIndex < 0);
  Item.OnClick := OnRendererSelect;
  AMenu.Add(Item);

  if (FRendererNames <> nil) and (FRendererNames.Count > 0) then
  begin
    Item := TMenuItem.Create(AMenu);
    Item.Caption := '-';
    AMenu.Add(Item);

    for I := 0 to FRendererNames.Count - 1 do
    begin
      Item := TMenuItem.Create(AMenu);
      Item.Caption := 'Cast: ' + StringReplace(FRendererNames[I],'&','&&',[rfReplaceAll]);
      Item.Tag := FRendererIDs[I];
      Item.Checked := (FActiveRendererIndex = I);
      Item.OnClick := OnRendererSelect;
      AMenu.Add(Item);
    end;
  end;

  Item := TMenuItem.Create(AMenu);
  Item.Caption := '-';
  AMenu.Add(Item);

  Item := TMenuItem.Create(AMenu);
  Item.Caption := 'Scan for Chromecast-compatible screens...';
  Item.OnClick := OnScanRenderersClick;
  AMenu.Add(Item);
end;

procedure TFrmMain.OnRendererSelect(Sender: TObject);
begin
  if (FMediaPlayer=nil) or not (Sender is TMenuItem) or
    not Assigned(libvlc_media_player_set_renderer) then Exit;
  if FTimeShiftSession<>nil then
  begin ShowOSD('Stop local timeshift before changing the renderer.');Exit;end;
  var DeviceID:=TMenuItem(Sender).Tag;var Index:=-1;var Item:Plibvlc_renderer_item_t:=nil;
  if DeviceID>=0 then
  begin
    if FRendererIDs=nil then Exit;
    Index:=FRendererIDs.IndexOf(DeviceID);
    if (Index<0) or (FRendererItems=nil) or (Index>=FRendererItems.Count) then
    begin ShowOSD('This cast device is no longer available. Rescan the device list.');Exit;end;
    Item:=FRendererItems[Index];
  end;
  if not EnforceIPTVPolicy then Exit;
  var State:=libvlc_media_player_get_state(FMediaPlayer);
  var Position:=Max(Int64(0),libvlc_media_player_get_time(FMediaPlayer));
  var Seekable:=libvlc_media_player_is_seekable(FMediaPlayer)<>0;
  var Original:=FPlatformMedia.OriginalURL;
  SavePlaybackPosition;
  if FGPUShaderActive then DisableGPUShaderPipeline;
  libvlc_media_player_stop(FMediaPlayer);
  if libvlc_media_player_set_renderer(FMediaPlayer,Item)<>0 then
  begin
    ShowOSD('The selected renderer could not be assigned.');
    if State in [libvlc_Playing,libvlc_Paused] then libvlc_media_player_play(FMediaPlayer);
    Exit;
  end;
  FActiveRendererIndex:=Index;
  if (FCurrentMedia<>nil) and (State in [libvlc_Playing,libvlc_Paused,libvlc_Buffering]) then
  begin
    if Original<>'' then
    begin
      FPlatformRestoreMS:=Position;FPlatformRestoreURL:=Original;
      FPlatformRestorePause:=State=libvlc_Paused;PlayFile(Original);
    end
    else
    begin
      RestartCurrentMedia;
      if Seekable and (Position>0) then FPendingResume:=Position;
      FDeferredPause:=State=libvlc_Paused;
    end;
  end;
  if Index<0 then ShowOSD('Local display and audio selected.')
  else ShowOSD('Renderer selected: '+FRendererNames[Index]);
end;

procedure TFrmMain.OnScanRenderersClick(Sender: TObject);
begin
  ScanForRenderers;
end;

procedure TFrmMain.ScanForRenderers;
var
  Utf8Name: UTF8String;
  EM: Plibvlc_event_manager_t;
begin
  if FVlcInstance = nil then
  begin
    ShowOSD('Cast: LibVLC instance not ready');
    Exit;
  end;

  if not Assigned(libvlc_renderer_discoverer_new) then
  begin
    ShowOSD('Cast: Renderer discovery API not available in current LibVLC');
    Exit;
  end;

  ReleaseRenderers;
  FRendererItems := TList<Plibvlc_renderer_item_t>.Create;
  FRendererNames := TStringList.Create;
  FRendererIDs:=TList<NativeInt>.Create;
  FActiveRendererIndex := -1;
  NewMediaLifetime(FRendererAlive,FRendererClose);
  FRendererBudget:=NewRendererEventBudget;

  Utf8Name := UTF8Encode('microdns_renderer');
  FRendererDiscoverer := libvlc_renderer_discoverer_new(FVlcInstance, PAnsiChar(Utf8Name));
  if FRendererDiscoverer = nil then
  begin
    Utf8Name := UTF8Encode('chromecast');
    FRendererDiscoverer := libvlc_renderer_discoverer_new(FVlcInstance, PAnsiChar(Utf8Name));
  end;

  if FRendererDiscoverer <> nil then
  begin
    if Assigned(libvlc_renderer_discoverer_event_manager) and Assigned(libvlc_event_attach) then
    begin
      EM := libvlc_renderer_discoverer_event_manager(FRendererDiscoverer);
      if EM<>nil then
      begin
        FRendererAddedAttached:=libvlc_event_attach(EM,libvlc_RendererDiscovererItemAdded,@RendererDiscovererCallback,Self)=0;
        if FRendererAddedAttached then
          FRendererDeletedAttached:=libvlc_event_attach(EM,libvlc_RendererDiscovererItemDeleted,@RendererDiscovererCallback,Self)=0;
      end;
      if not FRendererAddedAttached or not FRendererDeletedAttached then
      begin ReleaseRenderers;ShowOSD('Cast: device event registration failed');Exit;end;
    end;
    if Assigned(libvlc_renderer_discoverer_start) and (libvlc_renderer_discoverer_start(FRendererDiscoverer) = 0) then
      ShowOSD('Cast: Scanning for compatible renderer devices...')
    else
      ShowOSD('Cast: Could not start renderer scan');
  end
  else
    ShowOSD('Cast: No renderer discoverer module available');
end;

procedure TFrmMain.mnuHotkeysClick(Sender: TObject);
begin
  ShowHotkeysReference;
end;

procedure TFrmMain.LoadCustomHotkeys;
begin
  if FCustomHotkeys = nil then
    FCustomHotkeys := TDictionary<string, TShortCut>.Create;
  FCustomHotkeys.Clear;
  var Ini := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try
    for var Action in ShortcutActions do
      FCustomHotkeys.Add(Action.Key, TShortCut(Ini.ReadInteger('Hotkeys', Action.Key, Action.Default)));
  finally Ini.Free; end;
end;

function TFrmMain.TryHandleCustomHotkey(Key: Word; Shift: TShiftState): Boolean;
var
  PressedSC, BoundSC: TShortCut;
  Pair: TPair<string, TShortCut>;
begin
  Result := False;
  if Key = 0 then Exit;
  if FCustomHotkeys = nil then LoadCustomHotkeys;
  PressedSC := Vcl.Menus.ShortCut(Key, Shift);
  if PressedSC = 0 then Exit;

  for Pair in FCustomHotkeys do
  begin
    BoundSC := Pair.Value;
    if (BoundSC <> 0) and (BoundSC = PressedSC) then
    begin
      if Pair.Key = 'PlayPause' then mnuPlayPauseClick(nil)
      else if Pair.Key = 'Fullscreen' then mnuFullscreenClick(nil)
      else if Pair.Key = 'Snapshot' then mnuSnapshotClick(nil)
      else if Pair.Key = 'CleanSnapshot' then TakeCleanSnapshot
      else if Pair.Key = 'BossKey' then begin if FSettings.BossKeyHide then ToggleBossKey; end
      else if Pair.Key = 'Borderless' then mnuBorderlessClick(nil)
      else if Pair.Key = 'NextFrame' then mnuNextFrameClick(nil)
      else if Pair.Key = 'PrevFrame' then mnuPrevFrameClick(nil)
      else if Pair.Key = 'CycleAudio' then CycleAudioTrack
      else if Pair.Key = 'CycleSub' then CycleSubtitleTrack
      else if Pair.Key = 'DownloadSub' then DownloadSubtitlesOnline
      else Continue;
      Result := True;
      Exit;
    end;
  end;
end;

type
  THotkeyWindow = class(TPlayerWindow)
  public
    Info: TLabel;
    Board: TShortcutBoard;
    Main: TFrmMain;
    procedure ResetClick(Sender: TObject);
    procedure CMDialogKey(var Msg: TCMDialogKey); message CM_DIALOGKEY;
  end;

procedure THotkeyWindow.CMDialogKey(var Msg: TCMDialogKey);
begin
  if Msg.CharCode <> VK_ESCAPE then begin inherited; Exit; end;
  Msg.Result := 1;
  ModalResult := mrCancel;
end;

procedure THotkeyWindow.ResetClick(Sender: TObject);
begin
  var Ini := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try
    for var Action in ShortcutActions do Ini.DeleteKey('Hotkeys', Action.Key);
  finally Ini.Free; end;
  Main.LoadCustomHotkeys;
  Board.Invalidate;
  Info.Font.Color := DP_COLOR_MUTED;
  Info.Caption := Translate('Defaults restored');
end;

procedure TFrmMain.ShowHotkeysReference;
begin
  if FCustomHotkeys = nil then LoadCustomHotkeys;
  var Dlg := THotkeyWindow.CreateNew(Self);
  try
    Dlg.Main := Self;
    Dlg.Caption := 'Keyboard Shortcuts';
    Dlg.Position := poMainFormCenter;
    Dlg.BorderStyle := bsSingle;
    Dlg.BorderIcons := [biSystemMenu];
    Dlg.Font.Name := PlayerUIFont;
    Dlg.Font.Size := 10;
    var PPI := CurrentPPI;
    var Margin := MulDiv(12, PPI, 96); // the window itself adds 6
    Dlg.ClientWidth := MulDiv(560, PPI, 96);
    Dlg.ClientHeight := Min(Screen.WorkAreaHeight - 6 * Margin, MulDiv(560, PPI, 96));

    // What to do now and the way back, above the list.
    var Head := TPanel.Create(Dlg);
    Head.Parent := Dlg;
    Head.BevelOuter := bvNone;
    Head.Height := MulDiv(54, PPI, 96);
    Head.Align := alTop;
    var Reset := TPlayerTextButton.Create(Dlg);
    Reset.Parent := Head;
    Reset.Caption := 'Reset settings';
    Reset.UseGlyph(ugReset);
    Reset.OnClick := Dlg.ResetClick;
    Reset.CornerRadius := 10;
    Dlg.Info := TLabel.Create(Dlg);
    Dlg.Info.Parent := Head;
    Dlg.Info.AutoSize := False;
    Dlg.Info.Layout := tlCenter;
    if PlayerIsArabic then
    begin
      Dlg.Info.Alignment := taRightJustify;
      Dlg.Info.BiDiMode := bdRightToLeftReadingOnly;
    end;

    Dlg.Board := TShortcutBoard.Create(Dlg);
    Dlg.Board.Parent := Dlg;
    Dlg.Board.Align := alClient;
    Dlg.Board.AlignWithMargins := True;
    // The scroll bar takes the far margin.
    if PlayerIsArabic then Dlg.Board.Margins.SetBounds(0, 0, Margin, Margin)
    else Dlg.Board.Margins.SetBounds(Margin, 0, 0, Margin);
    ApplyPlayerAppearance(Dlg);
    Reset.Font.Size := 10;
    var Wide := Reset.NeededWidth + MulDiv(14, PPI, 96);
    var Room := Dlg.ClientWidth - MulDiv(28, PPI, 96); // the scroll bar has the far margin
    PlaceLocalized(Reset, Room - Wide, MulDiv(10, PPI, 96), Wide, MulDiv(34, PPI, 96));
    PlaceLocalized(Dlg.Info, Margin + MulDiv(6, PPI, 96), MulDiv(10, PPI, 96), Room - Wide - Margin - MulDiv(16, PPI, 96), MulDiv(34, PPI, 96));
    Dlg.Board.Connect(
      function(Index: Integer): TShortCut
      begin
        Result := 0;
        FCustomHotkeys.TryGetValue(ShortcutActions[Index].Key, Result);
      end,
      procedure(Index: Integer; Value: TShortCut)
      begin
        FCustomHotkeys.AddOrSetValue(ShortcutActions[Index].Key, Value);
        var Ini := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
        try
          Ini.WriteInteger('Hotkeys', ShortcutActions[Index].Key, Integer(Value));
        finally Ini.Free; end;
      end,
      procedure(const Text: string; Warning: Boolean)
      begin
        if Text = '' then Dlg.Info.Caption := Translate('Click an action, then press the keys you want.')
        else Dlg.Info.Caption := Text;
        if Warning then Dlg.Info.Font.Color := RGB($E7, $4C, $3C) else Dlg.Info.Font.Color := DP_COLOR_MUTED;
      end);

    Dlg.ActiveControl := Dlg.Board;
    Dlg.ShowModal;
  finally
    Dlg.Free;
  end;
end;

procedure TFrmMain.mnuAddSubClick(Sender: TObject);
begin
  if (FMediaPlayer <> nil) and ExecutePlayerFileDialog(OpenDialogSub) then
    LoadSubtitleFile(OpenDialogSub.FileName);
end;

procedure TFrmMain.mnuAddSecondarySubClick(Sender: TObject);
begin
  if FCurrentFile = '' then
  begin
    ShowOSD('Please open a video first');
    Exit;
  end;
  OpenDialogSub.Title := Translate('Select Secondary Subtitle (Displays at Top)');
  if ExecutePlayerFileDialog(OpenDialogSub) then
  begin
    if LoadSecondarySubtitleFile(OpenDialogSub.FileName) then
      ShowOSD('Preparing dual subtitles...')
    else
      ShowOSD('Secondary Subtitle: SRT format required for dual merge');
  end;
end;

function TFrmMain.LoadSubtitleFile(const Path: string): Boolean;
var
  Utf8Sub: UTF8String;
begin
  Result := False;
  if (FMediaPlayer = nil) or (Path='') or
    (not MediaPathNeedsBackgroundIO(Path) and not FileExists(Path)) then Exit;
  Utf8Sub := UTF8Encode(Path);
  Result := libvlc_video_set_subtitle_file(FMediaPlayer, PAnsiChar(Utf8Sub)) = 1;
  if Result and not FLoadingCombinedSubtitles then FPrimarySubtitlePath := Path;
  if Result then
  begin
    var Options: TStringList;
    if not FPlaylistOptions.TryGetValue(FCurrentFile, Options) then
    begin Options := TStringList.Create; FPlaylistOptions.Add(FCurrentFile, Options); end;
    for var I := Options.Count - 1 downto 0 do
      if StartsText(':sub-file=', Options[I]) then Options.Delete(I);
    Options.Add(':sub-file=' + Path);
  end;
  if Result then
    ShowOSD('Subtitle Loaded: ' + ExtractFileName(Path))
  else
    ShowOSD('Failed to load subtitle');
end;

function TFrmMain.LoadSecondarySubtitleFile(const Path: string): Boolean;
begin
  Result:=False;
  if (FPrimarySubtitlePath='') or not SameText(ExtractFileExt(FPrimarySubtitlePath),'.srt') or
    not SameText(ExtractFileExt(Path),'.srt') then Exit;
  if FSubtitleMergeTask<>nil then FSubtitleMergeTask.Cancel;
  var Primary:=FPrimarySubtitlePath; var Secondary:=Path; var Font:=FSettings.SubtitleFont;
  var PrimaryOffset:=FPrimarySubOffset; var SecondaryOffset:=FSecondarySubOffset;
  var Request:=FPlatformRequest; var Alive: TFunc<Boolean> := FPremiumAlive;
  FSubtitleMergeTask:=ScheduleIPTVTask('premium:dual-subtitles',tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var OwnedFile:=NewGeneratedSubtitleFile;
      var Destination:=OwnedFile.Path;
      var Success:=False;
      try
        if not Cancel.Cancelled then Success:=BuildDualSRT(Primary,Secondary,Destination,Font,PrimaryOffset,SecondaryOffset);
      except Success:=False; end;
      if Cancel.Cancelled then begin System.SysUtils.DeleteFile(Destination); Exit; end;
      TThread.Queue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled or (Request<>FPlatformRequest) or
            (Primary<>FPrimarySubtitlePath) then begin System.SysUtils.DeleteFile(Destination); Exit; end;
          if not Success then begin System.SysUtils.DeleteFile(Destination); ShowOSD('The two SRT files could not be combined.'); Exit; end;
          FLoadingCombinedSubtitles:=True;
          var Loaded:=False;
          try Loaded:=LoadSubtitleFile(Destination); finally FLoadingCombinedSubtitles:=False; end;
          if Loaded then begin FGeneratedSubtitles.Add(Destination); OwnedFile.Keep; FSecondarySubtitlePath:=Secondary; ShowOSD('Dual subtitles active.'); end
          else System.SysUtils.DeleteFile(Destination);
        end));
    end);
  Result:=FSubtitleMergeTask<>nil;
end;

function TFrmMain.LoadAudioFile(const Path: string): Boolean;
var Media: Plibvlc_media_t; URI: PAnsiChar; Name: UTF8String; SlaveOption: string; Options: TStringList;
begin
  Result := False;
  if (FMediaPlayer = nil) or (FCurrentMedia = nil) or (Path='') or
     (not MediaPathNeedsBackgroundIO(Path) and not FileExists(Path)) or
     not Assigned(libvlc_media_player_add_slave) then Exit;
  Name := UTF8Encode(Path);
  Media := libvlc_media_new_path(FVlcInstance, PAnsiChar(Name));
  if Media = nil then Exit;
  try
    URI := libvlc_media_get_mrl(Media);
    if URI = nil then Exit;
    try
      Result := libvlc_media_player_add_slave(FMediaPlayer, 1, URI, True) = 0;
      SlaveOption := ':input-slave=' + UTF8ToString(URI);
    finally libvlc_free(URI); end;
  finally libvlc_media_release(Media); end;
  if Result then
  begin
    if not FPlaylistOptions.TryGetValue(FCurrentFile, Options) then
    begin Options := TStringList.Create; FPlaylistOptions.Add(FCurrentFile, Options); end;
    for var I := Options.Count - 1 downto 0 do
      if StartsText(':input-slave=', Options[I]) then Options.Delete(I);
    Options.Add(SlaveOption);
    ShowOSD('External audio loaded: ' + ExtractFileName(Path));
  end;
end;

procedure TFrmMain.mnuSubDelayPlusClick(Sender: TObject);
var
  D: Int64;
begin
  if FMediaPlayer = nil then Exit;
  D := libvlc_video_get_spu_delay(FMediaPlayer) + 50000;
  libvlc_video_set_spu_delay(FMediaPlayer, D);
  ShowOSD(Format('Sub Delay: %d ms', [D div 1000]));
end;

procedure TFrmMain.mnuSubDelayMinusClick(Sender: TObject);
var
  D: Int64;
begin
  if FMediaPlayer = nil then Exit;
  D := libvlc_video_get_spu_delay(FMediaPlayer) - 50000;
  libvlc_video_set_spu_delay(FMediaPlayer, D);
  ShowOSD(Format('Sub Delay: %d ms', [D div 1000]));
end;

procedure TFrmMain.UpdatePanScan;
var
  NewW, NewH: Integer;
begin
  if FPanScanZoom = 1.0 then
  begin
    pnlVideo.Align := alClient;
    FPanScanX := 0;
    FPanScanY := 0;
  end
  else
  begin
    pnlVideo.Align := alNone;
    NewW := Round(pnlVideoContainer.ClientWidth * FPanScanZoom);
    NewH := Round(pnlVideoContainer.ClientHeight * FPanScanZoom);
    pnlVideo.SetBounds(
      (pnlVideoContainer.ClientWidth - NewW) div 2 + FPanScanX,
      (pnlVideoContainer.ClientHeight - NewH) div 2 + FPanScanY,
      NewW, NewH
    );
  end;
  ShowOSD(Format('Zoom & Position: %.1fx', [FPanScanZoom]));
end;

procedure TFrmMain.mnuPanScanItemClick(Sender: TObject);
var
  TagVal: Integer;
begin
  if not (Sender is TMenuItem) then Exit;
  TagVal := (Sender as TMenuItem).Tag;
  case TagVal of
    5: // Reset
    begin
      FPanScanZoom := 1.0;
      FPanScanX := 0;
      FPanScanY := 0;
      UpdatePanScan;
    end;
    9: // Zoom In
    begin
      FPanScanZoom := FPanScanZoom + 0.1;
      UpdatePanScan;
    end;
    1: // Zoom Out
    begin
      if FPanScanZoom > 0.4 then FPanScanZoom := FPanScanZoom - 0.1;
      UpdatePanScan;
    end;
    4: // Left
    begin
      FPanScanX := FPanScanX - 25;
      UpdatePanScan;
    end;
    6: // Right
    begin
      FPanScanX := FPanScanX + 25;
      UpdatePanScan;
    end;
    8: // Up
    begin
      FPanScanY := FPanScanY - 25;
      UpdatePanScan;
    end;
    2: // Down
    begin
      FPanScanY := FPanScanY + 25;
      UpdatePanScan;
    end;
    169: // 16:9 TV
    begin
      ApplyAspectRatio('16:9');
      FPanScanZoom := 1.15;
      UpdatePanScan;
    end;
    43: // 4:3 TV
    begin
      ApplyAspectRatio('4:3');
      FPanScanZoom := 1.0;
      UpdatePanScan;
    end;
  end;
end;

procedure TFrmMain.mnuWindowSizeItemClick(Sender: TObject);
var
  TagVal, VW, VH: Cardinal;
  ExtraW: Integer;
begin
  if not (Sender is TMenuItem) then Exit;
  TagVal := (Sender as TMenuItem).Tag;
  VW := 0;
  VH := 0;
  if FMediaPlayer <> nil then
    libvlc_video_get_size(FMediaPlayer, 0, @VW, @VH);

  if (VW = 0) or (VH = 0) then
  begin
    VW := 1280;
    VH := 720;
  end;

  if pnlPlaylist.Visible then ExtraW := pnlPlaylist.Width else ExtraW := 0;

  case TagVal of
    50:
    begin
      WindowState := wsNormal;
      ClientWidth := (Integer(VW) div 2) + ExtraW;
      ClientHeight := (Integer(VH) div 2) + pnlBottom.Height;
    end;
    100:
    begin
      WindowState := wsNormal;
      ClientWidth := Integer(VW) + ExtraW;
      ClientHeight := Integer(VH) + pnlBottom.Height;
    end;
    200:
    begin
      WindowState := wsNormal;
      ClientWidth := (Integer(VW) * 2) + ExtraW;
      ClientHeight := (Integer(VH) * 2) + pnlBottom.Height;
    end;
    999:
    begin
      WindowState := wsNormal;
      SetBounds(Screen.WorkAreaLeft, Screen.WorkAreaTop, Screen.WorkAreaWidth, Screen.WorkAreaHeight);
    end;
  end;
  Position := poScreenCenter;
  ShowOSD(Format('Window Size: %d%%', [TagVal]));
end;

procedure TFrmMain.mnuBorderlessClick(Sender: TObject);
begin
  if FIsFullscreen then Exit;
  FIsBorderless := not FIsBorderless;
  mnuBorderless.Checked := FIsBorderless;
  modernTitleBar.Visible := not FIsBorderless;
  pnlMenuBar.Visible := not FIsBorderless;
  RepositionModernControls;
  ShowOSD('Cinema mode: ' + BoolToStr(FIsBorderless, True));
end;

procedure TFrmMain.ToggleBossKey;
begin
  ClosePlayerMenus;
  if not FIsBossHidden then
  begin
    FIsBossHidden := True;
    FPreBossWindowState := WindowState;
    FPreBossPlaying := False;
    if FMediaPlayer <> nil then
    begin
      FPreBossMuted := (libvlc_audio_get_mute(FMediaPlayer) = 1);
      libvlc_audio_set_mute(FMediaPlayer, 1);
      FPreBossPlaying := libvlc_media_player_get_state(FMediaPlayer) = libvlc_Playing;
      if FPreBossPlaying then libvlc_media_player_pause(FMediaPlayer);
    end;
    Application.Minimize;
  end
  else
  begin
    FIsBossHidden := False;
    Show;
    WindowState := FPreBossWindowState;
    BringToFront;
    if FMediaPlayer <> nil then
    begin
      libvlc_audio_set_mute(FMediaPlayer, Ord(FPreBossMuted));
      if FPreBossPlaying and EnforceIPTVPolicy then libvlc_media_player_play(FMediaPlayer);
    end;
  end;
end;

procedure TFrmMain.PlayerActivated(Sender: TObject);
begin
  if FUIReady and not FClosing and FIsBossHidden and not IsIconic(Handle) then
    ToggleBossKey;
end;

procedure TFrmMain.mnuBossKeyClick(Sender: TObject);
begin
  ToggleBossKey;
end;

procedure TFrmMain.mnuStatsHUDClick(Sender: TObject);
begin
  lblStatsHUD.Visible := not lblStatsHUD.Visible;
  mnuStatsHUD.Checked := lblStatsHUD.Visible;
  if Assigned(popStatsHUD) then
    popStatsHUD.Checked := lblStatsHUD.Visible;
  if lblStatsHUD.Visible then
    UpdateStatsHUD
  else
    HidePlaybackOSD;
end;

procedure TFrmMain.UpdateStatsHUD;
var
  W, H: Cardinal;
  Fps, Rate: Single;
  CurTime, TotalTime: Int64;
  InfoStr: string;
  Stats: TLibVLCMediaStats;
  Media: Plibvlc_media_t;
  HasStats: Boolean;
begin
  if not lblStatsHUD.Visible or (FMediaPlayer = nil) then Exit;

  W := 0;
  H := 0;
  libvlc_video_get_size(FMediaPlayer, 0, @W, @H);
  Fps := libvlc_media_player_get_fps(FMediaPlayer);
  Rate := libvlc_media_player_get_rate(FMediaPlayer);
  CurTime := libvlc_media_player_get_time(FMediaPlayer);
  TotalTime := libvlc_media_player_get_length(FMediaPlayer);

  HasStats := False;
  FillChar(Stats, SizeOf(Stats), 0);
  if Assigned(libvlc_media_get_stats) then
  begin
    // The form already owns this media on the same thread. Avoid acquiring a
    // new retained media reference on every diagnostics refresh.
    Media := FCurrentMedia;
    if Media <> nil then
      HasStats := (libvlc_media_get_stats(Media, @Stats) <> 0);
  end;

  if HasStats and (Stats.InputBitrate > 0) then
  begin
    InfoStr :=
      Format('--- Realtime Diagnostics HUD ---'#13#10 +
             'File: %s'#13#10 +
             'Resolution: %dx%d'#13#10 +
             'FPS: %.2f fps'#13#10 +
             'Speed: %.2fx'#13#10 +
             'Time: %s / %s'#13#10 +
             'Input Bitrate: %.1f kb/s (Demux: %.1f kb/s)'#13#10 +
             'Video Frames: %d displayed, %d dropped'#13#10 +
             'Audio Buffers: %d played, %d lost'#13#10 +
             'Volume: %d%%'#13#10 +
             'Zoom & Position: %.1fx'#13#10 +
             'Audio Delay: %d ms | Sub Delay: %d ms',
             [ExtractFileName(FCurrentFile), W, H, Fps, Rate,
              FormatTime(CurTime), FormatTime(TotalTime),
              Stats.InputBitrate * 8000.0, Stats.DemuxBitrate * 8000.0,
              Stats.DisplayedPictures, Stats.LostPictures,
              Stats.PlayedAudioBuffers, Stats.LostAudioBuffers,
              tbVolume.Position, FPanScanZoom,
              libvlc_audio_get_delay(FMediaPlayer) div 1000,
              libvlc_video_get_spu_delay(FMediaPlayer) div 1000]);
  end
  else
  begin
    InfoStr :=
      Format('--- Diagnostics HUD ---'#13#10 +
             'File: %s'#13#10 +
             'Resolution: %dx%d'#13#10 +
             'FPS: %.2f fps'#13#10 +
             'Speed: %.2fx'#13#10 +
             'Time: %s / %s'#13#10 +
             'Volume: %d%% (Booster to 200%%)'#13#10 +
             'Video Zoom: %.1fx'#13#10 +
             'Audio Delay: %d ms'#13#10 +
             'Subtitle Delay: %d ms',
             [ExtractFileName(FCurrentFile), W, H, Fps, Rate,
              FormatTime(CurTime), FormatTime(TotalTime),
              tbVolume.Position, FPanScanZoom,
              libvlc_audio_get_delay(FMediaPlayer) div 1000,
              libvlc_video_get_spu_delay(FMediaPlayer) div 1000]);
  end;

  lblStatsHUD.Caption := InfoStr;
  lblStatsHUD.BringToFront;
  // The native video window covers windowless VCL controls, so also draw the HUD
  // through the layered text overlay that sits above the video surface.
  // The overlay fits about five short lines, so show a compact summary.
  var Overlay := ExtractFileName(FCurrentFile) + #13#10 +
    Format('%ux%u  %.2f fps  %.2fx', [W, H, Fps, Rate]) + #13#10 +
    Format('%s / %s   Vol %d%%', [FormatTime(CurTime), FormatTime(TotalTime), tbVolume.Position]);
  if HasStats and (Stats.InputBitrate > 0) then
    Overlay := Overlay + #13#10 +
      Format('%.0f kb/s   Frames %d (lost %d)', [Stats.InputBitrate * 8000.0, Stats.DisplayedPictures, Stats.LostPictures]) + #13#10 +
      Format('Audio %d (lost %d)   A %d ms  S %d ms',
        [Stats.PlayedAudioBuffers, Stats.LostAudioBuffers,
         libvlc_audio_get_delay(FMediaPlayer) div 1000, libvlc_video_get_spu_delay(FMediaPlayer) div 1000])
  else
    Overlay := Overlay + #13#10 +
      Format('Zoom %.1fx   A %d ms  S %d ms',
        [FPanScanZoom, libvlc_audio_get_delay(FMediaPlayer) div 1000, libvlc_video_get_spu_delay(FMediaPlayer) div 1000]);
  ShowVideoTextOSD(pnlVideo, Overlay);
end;

procedure TFrmMain.mnuAfterPlaybackItemClick(Sender: TObject);
begin
  if Sender is TMenuItem then
  begin
    FAfterPlayback := (Sender as TMenuItem).Tag;
    (Sender as TMenuItem).Checked := True;
    ShowOSD('After Playback: ' + (Sender as TMenuItem).Caption);
  end;
end;

procedure TFrmMain.UpdateChaptersMenu;
var
  Count, Cur, I: Integer;
  Mi: TMenuItem;
begin
  if mnuChapters = nil then Exit;
  mnuChapters.Clear;
  if (FMediaPlayer = nil) or not Assigned(libvlc_media_player_get_chapter_count) then Exit;
  try
    Count := libvlc_media_player_get_chapter_count(FMediaPlayer);
    Cur := -1;
    if Assigned(libvlc_media_player_get_chapter) then
      Cur := libvlc_media_player_get_chapter(FMediaPlayer);
    if Count <= 0 then
    begin
      Mi := TMenuItem.Create(mnuChapters);
      Mi.Caption := 'No Chapters';
      Mi.Enabled := False;
      mnuChapters.Add(Mi);
    end
    else
    begin
      for I := 0 to Count - 1 do
      begin
        Mi := TMenuItem.Create(mnuChapters);
        Mi.Caption := Format('Chapter %d', [I + 1]);
        Mi.Tag := I;
        Mi.Checked := (I = Cur);
        Mi.RadioItem := True;
        Mi.OnClick := OnChapterItemClick;
        mnuChapters.Add(Mi);
      end;
    end;
  except
  end;
end;

procedure TFrmMain.OnChapterItemClick(Sender: TObject);
begin
  if (Sender is TMenuItem) and (FMediaPlayer <> nil) then
  begin
    libvlc_media_player_set_chapter(FMediaPlayer, (Sender as TMenuItem).Tag);
    ShowOSD(Format('Switched to Chapter %d', [(Sender as TMenuItem).Tag + 1]));
  end;
end;

procedure TFrmMain.mnuPlaybackClick(Sender: TObject);
begin
  UpdateChaptersMenu;
  UpdateTitlesMenu;
  if Assigned(mnuSkipOpening) then
    mnuSkipOpening.Checked := FSettings.SkipOpening;
  if Assigned(mnuSkipEnding) then
    mnuSkipEnding.Checked := FSettings.SkipEnding;
end;

procedure TFrmMain.UpdateTitlesMenu;
var
  Count, CurTitle, I: Integer;
  Mi: TMenuItem;
begin
  if mnuTitle = nil then Exit;
  mnuTitle.Clear;
  if (FMediaPlayer = nil) or not Assigned(libvlc_media_player_get_title_count) then
  begin
    Mi := TMenuItem.Create(mnuTitle);
    Mi.Caption := 'No Titles Available';
    Mi.Enabled := False;
    mnuTitle.Add(Mi);
    Exit;
  end;

  try
    Count := libvlc_media_player_get_title_count(FMediaPlayer);
    if Count <= 0 then
    begin
      Mi := TMenuItem.Create(mnuTitle);
      Mi.Caption := 'No Titles Available';
      Mi.Enabled := False;
      mnuTitle.Add(Mi);
      Exit;
    end;

    CurTitle := -1;
    if Assigned(libvlc_media_player_get_title) then
      CurTitle := libvlc_media_player_get_title(FMediaPlayer);

    for I := 0 to Count - 1 do
    begin
      Mi := TMenuItem.Create(mnuTitle);
      Mi.Caption := Format('Title %d', [I + 1]);
      Mi.Tag := I;
      Mi.RadioItem := True;
      Mi.Checked := (I = CurTitle);
      Mi.OnClick := OnTitleItemClick;
      mnuTitle.Add(Mi);
    end;
  except
  end;
end;

procedure TFrmMain.OnTitleItemClick(Sender: TObject);
begin
  if (Sender is TMenuItem) and (FMediaPlayer <> nil) and Assigned(libvlc_media_player_set_title) then
  begin
    libvlc_media_player_set_title(FMediaPlayer, (Sender as TMenuItem).Tag);
    ShowOSD(Format('Switched to Title %d', [(Sender as TMenuItem).Tag + 1]));
  end;
end;

procedure TFrmMain.InitEQPresetsMenu;
var
  Count, I: Cardinal;
  PName: PAnsiChar;
  Mi, PopMi: TMenuItem;
begin
  if not IsLibVLCLoaded or not Assigned(libvlc_audio_equalizer_get_preset_count) then Exit;
  if Assigned(mnuEQPresets) then mnuEQPresets.Clear;
  if Assigned(popEQPresets) then popEQPresets.Clear;

  if Assigned(mnuEQPresets) then
  begin
    Mi := TMenuItem.Create(mnuEQPresets);
    Mi.Caption := 'Flat (Default / Off)';
    Mi.Tag := 0;
    Mi.OnClick := OnEQPresetItemClick;
    mnuEQPresets.Add(Mi);
  end;

  if Assigned(popEQPresets) then
  begin
    PopMi := TMenuItem.Create(popEQPresets);
    PopMi.Caption := 'Flat (Default / Off)';
    PopMi.Tag := 0;
    PopMi.OnClick := OnEQPresetItemClick;
    popEQPresets.Add(PopMi);
  end;

  try
    Count := libvlc_audio_equalizer_get_preset_count();
    for I := 0 to Count - 1 do
    begin
      PName := libvlc_audio_equalizer_get_preset_name(I);
      if PName <> nil then
      begin
        if Assigned(mnuEQPresets) then
        begin
          Mi := TMenuItem.Create(mnuEQPresets);
          Mi.Caption := string(AnsiString(PName));
          Mi.Tag := I + 1;
          Mi.OnClick := OnEQPresetItemClick;
          mnuEQPresets.Add(Mi);
        end;
        if Assigned(popEQPresets) then
        begin
          PopMi := TMenuItem.Create(popEQPresets);
          PopMi.Caption := string(AnsiString(PName));
          PopMi.Tag := I + 1;
          PopMi.OnClick := OnEQPresetItemClick;
          popEQPresets.Add(PopMi);
        end;
      end;
    end;
  except
  end;
end;

procedure TFrmMain.OnEQPresetItemClick(Sender: TObject);
begin
  if not (Sender is TMenuItem) then Exit;
  if FrmEffects = nil then
    FrmEffects := TFrmEffects.Create(Self);
  FrmEffects.ApplyPresetIndex((Sender as TMenuItem).Tag);
  ShowOSD('Equalizer: ' + (Sender as TMenuItem).Caption);
end;

procedure TFrmMain.UpdateAudioDevicesMenu(AMenu:TMenuItem);
begin
  if AMenu=nil then Exit;
  AMenu.Clear;
  var DefaultItem:=TMenuItem.Create(AMenu);
  DefaultItem.Caption:='Follow Windows default'; DefaultItem.Hint:='';
  DefaultItem.Checked:=FSettings.AudioDeviceID='';
  DefaultItem.OnClick:=OnAudioDeviceSelect; AMenu.Add(DefaultItem);
  var Devices:=AudioDeviceChoices;
  for var Device in Devices do
  begin
    if Device.ID='' then Continue;
    var Item:=TMenuItem.Create(AMenu); Item.Caption:=Device.Name;
    Item.Hint:=Device.ID; Item.Checked:=SameText(FSettings.AudioDeviceID,Device.ID);
    Item.OnClick:=OnAudioDeviceSelect; AMenu.Add(Item);
  end;
  if FAudioDevices<>nil then FAudioDevices.RequestRefresh;
end;

procedure TFrmMain.OnAudioDeviceSelect(Sender:TObject);
begin
  if Sender is TMenuItem then SelectAudioDevice(TMenuItem(Sender).Hint,TMenuItem(Sender).Caption);
end;

procedure TFrmMain.UpdateAudioTracksMenu(AMenu: TMenuItem);
var
  Tracks, Cur: Plibvlc_track_description_t;
  MI: TMenuItem;
  ActiveTrack: Integer;
begin
  if (FMediaPlayer = nil) or (AMenu = nil) or not Assigned(libvlc_audio_get_track_description) then Exit;
  AMenu.Clear;
  try
    ActiveTrack := -1;
    if Assigned(libvlc_audio_get_track) then
      ActiveTrack := libvlc_audio_get_track(FMediaPlayer);
    Tracks := libvlc_audio_get_track_description(FMediaPlayer);
    Cur := Tracks;
    while Cur <> nil do
    begin
      MI := TMenuItem.Create(AMenu);
      if Cur^.psz_name <> nil then
        MI.Caption := UTF8ToString(Cur^.psz_name)
      else
        MI.Caption := Format('Track %d', [Cur^.i_id]);
      MI.Tag := Cur^.i_id;
      MI.RadioItem := True;
      MI.Checked := (Cur^.i_id = ActiveTrack);
      MI.OnClick := OnAudioTrackSelect;
      AMenu.Add(MI);
      Cur := Cur^.p_next;
    end;
    if (Tracks <> nil) and Assigned(libvlc_track_description_list_release) then
      libvlc_track_description_list_release(Tracks);
  except
  end;
end;

procedure TFrmMain.ApplyAudioTrackChoice(TrackID:Integer;const Caption:string);
begin
  if LeavePCMForAction(procedure begin ApplyAudioTrackChoice(TrackID,Caption);end) then Exit;
  if (FMediaPlayer=nil) or not Assigned(libvlc_audio_set_track) then Exit;
  if libvlc_audio_set_track(FMediaPlayer,TrackID)<>0 then
  begin ShowOSD('The selected audio track could not be applied.');Exit;end;
  ShowOSD('Audio Track: '+Caption);
end;

procedure TFrmMain.OnAudioTrackSelect(Sender: TObject);
begin
  if not (Sender is TMenuItem) then Exit;
  // The deferred action owns values, never a menu item that may be rebuilt.
  var TrackID:=TMenuItem(Sender).Tag;var Caption:=TMenuItem(Sender).Caption;
  ApplyAudioTrackChoice(TrackID,Caption);
  if (FPCMContinuity=nil) and (FMediaPlayer<>nil) and Assigned(libvlc_audio_get_track) then
    TMenuItem(Sender).Checked:=libvlc_audio_get_track(FMediaPlayer)=TrackID;
end;

procedure TFrmMain.UpdateSubtitleTracksMenu(AMenu: TMenuItem);
var
  Tracks, Cur: Plibvlc_track_description_t;
  MI: TMenuItem;
  ActiveTrack: Integer;
begin
  if (FMediaPlayer = nil) or (AMenu = nil) or not Assigned(libvlc_video_get_spu_description) then Exit;
  AMenu.Clear;
  try
    ActiveTrack := -1;
    if Assigned(libvlc_video_get_spu) then
      ActiveTrack := libvlc_video_get_spu(FMediaPlayer);
    Tracks := libvlc_video_get_spu_description(FMediaPlayer);
    Cur := Tracks;
    while Cur <> nil do
    begin
      MI := TMenuItem.Create(AMenu);
      if Cur^.psz_name <> nil then
        MI.Caption := UTF8ToString(Cur^.psz_name)
      else
        MI.Caption := Format('Subtitle %d', [Cur^.i_id]);
      MI.Tag := Cur^.i_id;
      MI.RadioItem := True;
      MI.Checked := (Cur^.i_id = ActiveTrack);
      MI.OnClick := OnSubtitleTrackSelect;
      AMenu.Add(MI);
      Cur := Cur^.p_next;
    end;
    if (Tracks <> nil) and Assigned(libvlc_track_description_list_release) then
      libvlc_track_description_list_release(Tracks);
  except
  end;
end;

procedure TFrmMain.OnSubtitleTrackSelect(Sender: TObject);
begin
  if (Sender is TMenuItem) and (FMediaPlayer <> nil) then
  begin
    libvlc_video_set_spu(FMediaPlayer, TMenuItem(Sender).Tag);
    TMenuItem(Sender).Checked := True;
    ShowOSD('Subtitle: ' + TMenuItem(Sender).Caption);
  end;
end;

procedure TFrmMain.mnuOpenVltSkinClick(Sender: TObject);
begin
  ShowOSD('Dark appearance active');
end;

procedure TFrmMain.PopulateThemesMenu(AMenu: TMenuItem);
var
  MI: TMenuItem;
begin
  if AMenu = nil then Exit;
  AMenu.Clear;

  MI := TMenuItem.Create(AMenu);
  MI.Caption := 'Windows dark';
  MI.Checked := True;
  MI.RadioItem := True;
  MI.OnClick := OnThemeSelect;
  AMenu.Add(MI);

  MI := TMenuItem.Create(AMenu);
  MI.Caption := 'Default Dark Theme';
  MI.OnClick := mnuOpenVltSkinClick;
  AMenu.Add(MI);
end;

procedure TFrmMain.OnThemeSelect(Sender: TObject);
begin
  if Sender is TMenuItem then
    TMenuItem(Sender).Checked := True;
  ShowOSD('VLC Modern Dark active');
end;

procedure TFrmMain.FormResize(Sender: TObject);
begin
  if WindowState = wsMinimized then Exit;
  // Before alignment is suspended: a panel shown again must get its width now.
  if FUIReady and not FClosing then ApplyAudioChrome;
  DisableAlign;
  if Assigned(pnlRoot) then pnlRoot.DisableAlign;
  if Assigned(pnlBottom) then pnlBottom.DisableAlign;
  try
    ApplyResizeLayout;
  finally
    if Assigned(pnlBottom) then pnlBottom.EnableAlign;
    if Assigned(pnlRoot) then pnlRoot.EnableAlign;
    EnableAlign;
  end;
  // Panels hidden or shown for the small audio window realign only now.
  if FUIReady and FIsAudioOnly and Assigned(cardAudioMode) and cardAudioMode.Visible then
    LayoutAudioCard;
end;

procedure TFrmMain.ApplyResizeLayout;
begin
  if FClosing or (WindowState = wsMinimized) then Exit;
  if Assigned(btnTitleMax) then
    if WindowState = wsMaximized then btnTitleMax.IconKind := ikRestore
    else btnTitleMax.IconKind := ikMaximize;
  RepositionModernControls;
  if FGPUShaderActive and (FGPUShader <> nil) and Assigned(pnlVideo) then
    FGPUShader.Resize(Max(1, pnlVideo.Width), Max(1, pnlVideo.Height));
  if Assigned(pnlVideo) and (not FPlaybackStarted or (FMediaPlayer = nil)) then
    pnlVideo.Invalidate;
end;

procedure TFrmMain.CreateParams(var Params: TCreateParams);
begin
  inherited CreateParams(Params);
  Params.Style := Params.Style or WS_MINIMIZEBOX or WS_MAXIMIZEBOX or WS_CLIPCHILDREN;
end;

procedure TFrmMain.CreateWnd;
begin
  inherited;
  var DisableTransitions: BOOL := True;
  DwmSetWindowAttribute(Handle, DWMWA_TRANSITIONS_FORCEDISABLED,
    @DisableTransitions, SizeOf(DisableTransitions));
  if not FShownOnce then
  begin
    var Cloaked: BOOL := True;
    DwmSetWindowAttribute(Handle, DWMWA_CLOAK, @Cloaked, SizeOf(Cloaked));
  end;
  if FIsFullscreen then Exit;
  EnableDwmRoundedCorners(Handle);
end;

procedure TFrmMain.CMShowingChanged(var Msg: TMessage);
begin
  var FirstShow := not FShownOnce;
  inherited;
  if FirstShow and FShownOnce and HandleAllocated and IsWindowVisible(Handle) then
  begin
    // Paint the shell and all children before the compositor exposes the first frame.
    RedrawWindow(Handle, nil, 0, RDW_INVALIDATE or RDW_ERASE or RDW_FRAME or
      RDW_ALLCHILDREN or RDW_UPDATENOW);
    var Cloaked: BOOL := False;
    DwmSetWindowAttribute(Handle, DWMWA_CLOAK, @Cloaked, SizeOf(Cloaked));
    SetWindowsAnimation(Handle, True);
  end;
end;

procedure TFrmMain.WMNCCalcSize(var Msg: TWMNCCalcSize);
var
  Mon: TMonitor;
begin
  Msg.Result := 0;
  if Msg.CalcValidRects then
  begin
    Msg.Result := 0;
    if FIsFullscreen then
    begin
      Mon := Screen.MonitorFromWindow(Handle);
      if Mon <> nil then
        Msg.CalcSize_Params.rgrc[0] := Mon.BoundsRect;
    end
    else if WindowState = wsMaximized then
    begin
      Mon := Screen.MonitorFromWindow(Handle);
      if Mon <> nil then
        Msg.CalcSize_Params.rgrc[0] := Mon.WorkareaRect;
    end;
  end;
end;

procedure TFrmMain.OnDockMouseDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  if (Button = mbLeft) and (FDockStyle = dsFill) then
  begin
    DockFillSeek(X);
    Exit;
  end;
  if (Button <> mbLeft) or FIsFullscreen or (WindowState <> wsNormal) then Exit;
  FDockDragging := GetCursorPos(FDockDragStart);
  FDockWindowStart := Point(Left, Top);
end;

procedure TFrmMain.OnDockMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
var Cursor: TPoint;
begin
  if (FDockStyle = dsFill) and (ssLeft in Shift) then
  begin
    DockFillSeek(X);
    Exit;
  end;
  if (FDockStyle = dsFill) and (Sender = cardBottomDock) then DockFillHover(X);
  if not FDockDragging then Exit;
  if not (ssLeft in Shift) then
  begin
    FDockDragging := False;
    Exit;
  end;
  if GetCursorPos(Cursor) then
    SetWindowPos(Handle, 0, FDockWindowStart.X + Cursor.X - FDockDragStart.X,
      FDockWindowStart.Y + Cursor.Y - FDockDragStart.Y, 0, 0,
      SWP_NOSIZE or SWP_NOZORDER or SWP_NOACTIVATE);
end;

procedure TFrmMain.OnDockMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  if Button <> mbLeft then Exit;
  FDockDragging := False;
end;

procedure TFrmMain.WMSystemCommand(var Msg: TWMSysCommand);
begin
  var Restoring := (Msg.CmdType and $FFF0 = SC_RESTORE) and HandleAllocated and IsIconic(Handle) and not FClosing;
  inherited;
  // Windows moves the window; what it shows is laid out and painted at once.
  if Restoring and HandleAllocated and not IsIconic(Handle) then
  begin
    ApplyResizeLayout;
    RedrawWindow(Handle, nil, 0, RDW_INVALIDATE or RDW_NOERASE or RDW_ALLCHILDREN or RDW_UPDATENOW);
  end;
end;

procedure TFrmMain.WMWindowPosChanging(var Msg:TWMWindowPosChanging);
begin
  inherited;
  if (Msg.WindowPos = nil) or FClosing then Exit;
  if Assigned(FPreviewWindow) and FPreviewWindow.Visible and
     (((Msg.WindowPos.flags and (SWP_NOMOVE or SWP_NOSIZE)) <> (SWP_NOMOVE or SWP_NOSIZE)) or
      ((Msg.WindowPos.flags and SWP_HIDEWINDOW) <> 0)) then
    OnSeekBarLeave(nil);
  if FIsFullscreen or (WindowState <> wsNormal) then
  begin
    HidePlaybackOSD;
    Exit;
  end;
  var Pos:=Msg.WindowPos;
  var X:=Pos.x; var Y:=Pos.y; var W:=Pos.cx; var H:=Pos.cy;
  if Pos.flags and SWP_NOMOVE<>0 then begin X:=Left; Y:=Top; end;
  if Pos.flags and SWP_NOSIZE<>0 then begin W:=Width; H:=Height; end;
  var Work:=Screen.MonitorFromRect(Rect(X,Y,X+W,Y+H)).WorkareaRect;
  W:=Min(Max(1,W),Work.Width); H:=Min(Max(1,H),Work.Height);
  X:=EnsureRange(X,Work.Left,Work.Right-W); Y:=EnsureRange(Y,Work.Top,Work.Bottom-H);
  if (X<>Left) or (Y<>Top) then Pos.flags:=Pos.flags and not SWP_NOMOVE;
  if (W<>Width) or (H<>Height) then Pos.flags:=Pos.flags and not SWP_NOSIZE;
  // Do not set SWP_NOCOPYBITS during interactive sizing; it discards the composited frame every pixel.
  if (W <> Width) or (H <> Height) then HidePlaybackOSD
  else if (Pos.flags and SWP_NOMOVE = 0) and HandleAllocated and IsWindowVisible(Handle) then
    MovePlaybackOSD(Handle, X - Left, Y - Top);
  Pos.x:=X; Pos.y:=Y; Pos.cx:=W; Pos.cy:=H;
end;

procedure TFrmMain.WMGetMinMaxInfo(var Msg:TWMGetMinMaxInfo);
begin
  inherited;
  if FIsFullscreen then Exit;
  var Monitor:=Screen.MonitorFromWindow(Handle);
  var Work:=Monitor.WorkareaRect;
  Msg.MinMaxInfo.ptMaxPosition:=Point(Work.Left-Monitor.Left,Work.Top-Monitor.Top);
  Msg.MinMaxInfo.ptMaxSize:=Point(Work.Width,Work.Height);
  Msg.MinMaxInfo.ptMaxTrackSize:=Msg.MinMaxInfo.ptMaxSize;
  Msg.MinMaxInfo.ptMinTrackSize:=Point(Min(Constraints.MinWidth,Work.Width),Min(Constraints.MinHeight,Work.Height));
end;

procedure TFrmMain.WMNCHitTest(var Msg: TWMNCHitTest);
var
  Pt, ScreenPt: TPoint;
  BorderWidth: Integer;
  Ctrl: TControl;
begin
  if FIsFullscreen then begin Msg.Result := HTCLIENT; Exit; end;
  inherited;
  Pt := ScreenToClient(SmallPointToPoint(Msg.Pos));
  BorderWidth := MulDiv(6, CurrentPPI, 96);

  // 1. Resizing borders when not maximized
  if WindowState <> wsMaximized then
  begin
    if Pt.Y < BorderWidth then
    begin
      if Pt.X < BorderWidth then begin Msg.Result := HTTOPLEFT; Exit; end;
      if Pt.X > ClientWidth - BorderWidth then begin Msg.Result := HTTOPRIGHT; Exit; end;
      Msg.Result := HTTOP; Exit;
    end;
    if Pt.Y > ClientHeight - BorderWidth then
    begin
      if Pt.X < BorderWidth then begin Msg.Result := HTBOTTOMLEFT; Exit; end;
      if Pt.X > ClientWidth - BorderWidth then begin Msg.Result := HTBOTTOMRIGHT; Exit; end;
      Msg.Result := HTBOTTOM; Exit;
    end;
    if Pt.X < BorderWidth then begin Msg.Result := HTLEFT; Exit; end;
    if Pt.X > ClientWidth - BorderWidth then begin Msg.Result := HTRIGHT; Exit; end;
  end;

  if (modernTitleBar = nil) or (pnlMenuBar = nil) then Exit;
  if (Pt.Y >= 0) and (Pt.Y <= modernTitleBar.Height + pnlMenuBar.Height) then
  begin
    ScreenPt := SmallPointToPoint(Msg.Pos);
    if ((btnTitleMin <> nil) and (btnTitleMin.Visible) and
        PtInRect(btnTitleMin.ClientRect, btnTitleMin.ScreenToClient(ScreenPt))) or
       ((btnTitleMax <> nil) and (btnTitleMax.Visible) and
        PtInRect(btnTitleMax.ClientRect, btnTitleMax.ScreenToClient(ScreenPt))) or
       ((btnTitleClose <> nil) and (btnTitleClose.Visible) and
        PtInRect(btnTitleClose.ClientRect, btnTitleClose.ScreenToClient(ScreenPt))) then
    begin
      Msg.Result := HTCLIENT;
      Exit;
    end;

    if (pnlMenuBar <> nil) and (Pt.Y > modernTitleBar.Height) then
    begin
      Ctrl := pnlMenuBar.ControlAtPos(pnlMenuBar.ScreenToClient(ScreenPt), True);
      if (Ctrl <> nil) and (Ctrl is TModernVectorButton) then Exit;
    end;

    Msg.Result := HTCAPTION;
    Exit;
  end;
end;

procedure TFrmMain.mnuMediaInfoClick(Sender: TObject);
begin
  if not Assigned(FrmMediaInfo) then
  begin
    FrmMediaInfo := TFrmMediaInfo.Create(Self);
    EnableDwmRoundedCorners(FrmMediaInfo.Handle);
  end;
  FrmMediaInfo.UpdateMediaInfo(FCurrentFile, FCurrentMedia, FMediaPlayer);
  HidePlaybackOSD;
  FrmMediaInfo.ShowModal;
end;

procedure TFrmMain.mnuEffectsClick(Sender: TObject);
begin
  if LeavePCMForAction(procedure begin mnuEffectsClick(nil);end) then Exit;
  if Assigned(FrmPreferences) then FrmPreferences.DetachEffects(nil);
  if not Assigned(FrmEffects) then
  begin
    FrmEffects := TFrmEffects.Create(Self);
    EnableDwmRoundedCorners(FrmEffects.Handle);
  end;
  FrmEffects.PopupMode := pmExplicit;
  FrmEffects.PopupParent := Self;
  FrmEffects.InitializeWithPlayer;
  HidePlaybackOSD;
  if FDockWindow.Visible then FDockWindow.Dismiss;
  FrmEffects.Show;
  SetWindowPos(FrmEffects.Handle, HWND_TOP, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE);
  FrmEffects.BringToFront;
end;

procedure TFrmMain.mnuViewPlaylistClick(Sender: TObject);
begin
  OnModernPlaylistToggle(Sender);
end;

procedure TFrmMain.mnuMinimalClick(Sender: TObject);
begin
  FMinimalMode := not FMinimalMode;
  mnuMinimal.Checked := FMinimalMode;
  pnlBottom.Visible := not FMinimalMode;
end;

procedure TFrmMain.mnuAboutClick(Sender: TObject);
var
  AboutDlg: TFrmAbout;
begin
  AboutDlg := TFrmAbout.Create(Self);
  try
    AboutDlg.ShowModal;
  finally
    AboutDlg.Free;
  end;
end;

procedure TFrmMain.tbProgressChange(Sender: TObject);
begin
  if FUpdatingTrackBar or (FMediaPlayer = nil) then Exit;

  if (GetAsyncKeyState(VK_LBUTTON) < 0) or tbProgress.Focused then
  begin
    try
      libvlc_media_player_set_position(FMediaPlayer, tbProgress.Position / 1000.0);
    except
    end;
  end;
end;

procedure TFrmMain.btnAddMediaClick(Sender: TObject);
begin
  mnuOpenFileClick(Sender);
end;

procedure TFrmMain.RemovePlaylistIndex(Idx: Integer);
begin
  if (Idx < 0) or (Idx >= FPlaylistPaths.Count) then Exit;
  if Idx = FCurrentPlaylistIndex then
  begin
    mnuStopClick(nil);
    FCurrentPlaylistIndex := -1;
  end
  else if Idx < FCurrentPlaylistIndex then Dec(FCurrentPlaylistIndex);
  var Path := FPlaylistPaths[Idx];
  FPlaylistPaths.Delete(Idx);
  lstPlaylist.Items.Delete(Idx);
  // The side tables are keyed by path; the same path can be queued twice.
  if FPlaylistPaths.IndexOf(Path) < 0 then
  begin
    FStalkerSources.Remove(Path);
    FIPTVResumeKeys.Remove(Path);
    FIPTVPlaybackOptions.Remove(Path);
    FIPTVPlaybackURLs.Remove(Path);
    FIPTVPolicyRefs.Remove(Path);
  end;
  if lstPlaylist.Items.Count > 0 then lstPlaylist.ItemIndex := Min(Idx, lstPlaylist.Items.Count - 1);
end;

procedure TFrmMain.DropOtherOnlineEntries(const Keep: TStrings);
begin
  // Starting a title from the IPTV library replaces the previous provider
  // entries (their links are per-session anyway); local files and URLs the
  // viewer added by hand stay in the playlist.
  for var I := FPlaylistPaths.Count - 1 downto 0 do
  begin
    var Path := FPlaylistPaths[I];
    if (FStalkerSources.ContainsKey(Path) or FIPTVPolicyRefs.ContainsKey(Path)) and
       ((Keep = nil) or (Keep.IndexOf(Path) < 0)) then
      RemovePlaylistIndex(I);
  end;
end;

procedure TFrmMain.btnRemoveMediaClick(Sender: TObject);
begin
  if lstPlaylist.ItemIndex < 0 then
  begin ShowOSD(IfThen(PlayerIsArabic, #$062D#$062F#$062F' '#$0639#$0646#$0635#$0631#$064B#$0627' '#$0641#$064A' '#$0627#$0644#$0642#$0627#$0626#$0645#$0629' '#$0644#$0625#$0632#$0627#$0644#$062A#$0647'.', 'Select an item in the playlist to remove it.')); Exit; end;
  RemovePlaylistIndex(lstPlaylist.ItemIndex);
end;

procedure TFrmMain.MovePlaylistItem(Idx, Delta: Integer);
begin
  var Target := Idx + Delta;
  if (Idx < 0) or (Idx >= FPlaylistPaths.Count) or (Target < 0) or (Target >= FPlaylistPaths.Count) then Exit;
  FPlaylistPaths.Exchange(Idx, Target);
  lstPlaylist.Items.Exchange(Idx, Target);
  if FCurrentPlaylistIndex = Idx then FCurrentPlaylistIndex := Target
  else if FCurrentPlaylistIndex = Target then FCurrentPlaylistIndex := Idx;
  lstPlaylist.ItemIndex := Target;
end;

procedure TFrmMain.lstPlaylistKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  case Key of
    VK_DELETE: begin RemovePlaylistIndex(lstPlaylist.ItemIndex); Key := 0; end;
    VK_RETURN: begin if lstPlaylist.ItemIndex >= 0 then PlayMediaAtIndex(lstPlaylist.ItemIndex); Key := 0; end;
    VK_UP, VK_DOWN:
      if ssCtrl in Shift then
      begin
        if Key = VK_UP then MovePlaylistItem(lstPlaylist.ItemIndex, -1)
        else MovePlaylistItem(lstPlaylist.ItemIndex, 1);
        Key := 0;
      end;
  end;
end;

function IsLocalPlaylistPath(const Path: string): Boolean;
begin
  Result := (Length(Path) > 2) and (((Path[2] = ':') and CharInSet(Path[3], ['\', '/'])) or StartsText('\\', Path));
end;

procedure TFrmMain.lstPlaylistMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
const
  // Tags: 1 play, 2 remove, 3 up, 4 down, 5 show in folder, 6 copy path, 7 add, 8 clear
  Captions: array[1..8] of string = ('Play', 'Remove from playlist', 'Move up', 'Move down',
    'Show in folder', 'Copy file path', 'Add media files...', 'Clear entire playlist...');
  ArabicCaptions: array[1..8] of string = (#$062A#$0634#$063A#$064A#$0644, #$0625#$0632#$0627#$0644#$0629' '#$0645#$0646' '#$0627#$0644#$0642#$0627#$0626#$0645#$0629, #$0646#$0642#$0644' '#$0644#$0623#$0639#$0644#$0649, #$0646#$0642#$0644' '#$0644#$0623#$0633#$0641#$0644,
    #$0625#$0638#$0647#$0627#$0631' '#$0641#$064A' '#$0627#$0644#$0645#$062C#$0644#$062F, #$0646#$0633#$062E' '#$0645#$0633#$0627#$0631' '#$0627#$0644#$0645#$0644#$0641, #$0625#$0636#$0627#$0641#$0629' '#$0645#$0644#$0641#$0627#$062A'...', #$0625#$0641#$0631#$0627#$063A' '#$0627#$0644#$0642#$0627#$0626#$0645#$0629' '#$0628#$0627#$0644#$0643#$0627#$0645#$0644'...');
begin
  if Button <> mbRight then Exit;
  var Idx := lstPlaylist.ItemAtPos(Point(X, Y), True);
  if Idx >= 0 then lstPlaylist.ItemIndex := Idx;
  // Local = a real file-system path (drive or UNC); stream keys such as
  // stalker-playlist:/iptv-playlist: and URLs are never shown or copied.
  var Local := (Idx >= 0) and (Idx < FPlaylistPaths.Count) and IsLocalPlaylistPath(FPlaylistPaths[Idx]);
  if FPlaylistMenu = nil then FPlaylistMenu := TPopupMenu.Create(Self);
  FPlaylistMenu.Items.Clear;
  for var Tag := 1 to 8 do
  begin
    if (Tag in [5, 6]) and not Local then Continue; // never expose provider URLs/tokens
    if (Tag in [1..6]) and (Idx < 0) then Continue;
    if (Tag = 8) and (FPlaylistPaths.Count = 0) then Continue;
    if (Tag = 7) and (FPlaylistMenu.Items.Count > 0) then
    begin var Sep := TMenuItem.Create(FPlaylistMenu); Sep.Caption := '-'; FPlaylistMenu.Items.Add(Sep); end;
    var Item := TMenuItem.Create(FPlaylistMenu);
    if PlayerIsArabic then Item.Caption := ArabicCaptions[Tag] else Item.Caption := Captions[Tag];
    Item.Tag := Tag;
    Item.Enabled := not (((Tag = 3) and (Idx <= 0)) or ((Tag = 4) and (Idx >= FPlaylistPaths.Count - 1)));
    Item.OnClick := PlaylistMenuClick;
    FPlaylistMenu.Items.Add(Item);
  end;
  AddPlaylistOrganizeItems(FPlaylistMenu.Items);
  ClosePlayerMenus;
  ShowPlayerMenu(Self, FPlaylistMenu.Items, lstPlaylist.ClientToScreen(Point(X, Y)));
end;

procedure TFrmMain.PlaylistMenuClick(Sender: TObject);
begin
  var Idx := lstPlaylist.ItemIndex;
  case TComponent(Sender).Tag of
    1: if Idx >= 0 then PlayMediaAtIndex(Idx);
    2: RemovePlaylistIndex(Idx);
    3: MovePlaylistItem(Idx, -1);
    4: MovePlaylistItem(Idx, 1);
    5: if (Idx >= 0) and FileExists(FPlaylistPaths[Idx]) then
         ShellExecute(0, 'open', 'explorer.exe', PChar('/select,"' + FPlaylistPaths[Idx] + '"'), nil, SW_SHOWNORMAL);
    6: if (Idx >= 0) and IsLocalPlaylistPath(FPlaylistPaths[Idx]) then Clipboard.AsText := FPlaylistPaths[Idx];
    7: mnuOpenFileClick(nil);
    8: btnClearPlaylistClick(nil);
  end;
end;

procedure TFrmMain.btnClearPlaylistClick(Sender: TObject);
begin
  if FPlaylistPaths.Count = 0 then Exit;
  if (FPlaylistPaths.Count > 1) and not PlayerConfirm(IfThen(PlayerIsArabic, #$0625#$0641#$0631#$0627#$063A' '#$0642#$0627#$0626#$0645#$0629' '#$0627#$0644#$062A#$0634#$063A#$064A#$0644, 'Clear playlist'),
    Format(IfThen(PlayerIsArabic, #$0625#$0632#$0627#$0644#$0629' '#$0643#$0644' '#$0627#$0644#$0639#$0646#$0627#$0635#$0631' (%d) '#$0645#$0646' '#$0642#$0627#$0626#$0645#$0629' '#$0627#$0644#$062A#$0634#$063A#$064A#$0644#$061F, 'Remove all %d items from the playlist?'),
    [FPlaylistPaths.Count])) then Exit;
  mnuStopClick(nil);
  FPlaylistPaths.Clear;
  FIPTVResumeKeys.Clear;
  FIPTVPlaybackOptions.Clear;
  FIPTVPlaybackURLs.Clear;
  FIPTVPolicyRefs.Clear;
  FStalkerSources.Clear;
  lstPlaylist.Items.Clear;
  FCurrentPlaylistIndex := -1;
end;

procedure TFrmMain.btnLoopModeClick(Sender: TObject);
begin
  OnModernRepeatClick(Sender);
end;

procedure TFrmMain.btnShuffleClick(Sender: TObject);
var
  I, J, Tmp: Integer;
  Order: TArray<Integer>;
begin
  if FPlaylistPaths.Count < 2 then Exit;
  Randomize;
  SetLength(Order, FPlaylistPaths.Count);
  for I := 0 to High(Order) do Order[I] := I;
  for I := High(Order) downto 1 do
  begin
    J := Random(I + 1);
    Tmp := Order[I]; Order[I] := Order[J]; Order[J] := Tmp;
  end;
  // Through the order helper so the playing item keeps its index/highlight.
  ApplyPlaylistOrder(Order);
  ShowOSD('Playlist Shuffled');
end;

procedure TFrmMain.lstPlaylistDblClick(Sender: TObject);
begin
  if lstPlaylist.ItemIndex >= 0 then
    PlayMediaAtIndex(lstPlaylist.ItemIndex);
end;

procedure TFrmMain.tmrUpdateTimer(Sender: TObject);
var
  State: libvlc_state_t;
  Pos: Single;
  CurTime, TotalLen: Int64;
  CurrentVolume: Integer;
  Muted: Boolean;
begin
  if FClosing then Exit;
  if (FJumpListDue <> 0) and (GetTickCount64 >= FJumpListDue) then
  begin
    FJumpListDue := 0;
    var Files := FJumpFiles; var Title := Translate('Recent');
    CancelIPTVTasks('ui:jump-list');
    ScheduleIPTVTask('ui:jump-list', tpBackground,
      procedure(const Cancel: IIPTVCancelToken)
      begin if not Cancel.Cancelled then UpdatePlayerJumpList(Files, Title); end);
  end;
  // Only a slow opening gets a notice; normally the picture is there first.
  if (FOpenNoticeAt <> 0) and (GetTickCount64 >= FOpenNoticeAt) then
  begin
    FOpenNoticeAt := 0;
    if (FMediaPlayer <> nil) and (FCurrentMedia <> nil) and
      (libvlc_media_player_get_state(FMediaPlayer) in [libvlc_Opening, libvlc_Buffering, libvlc_Playing]) and
      Assigned(libvlc_media_player_has_vout) and (libvlc_media_player_has_vout(FMediaPlayer) = 0) then
      ShowOSD(Translate('Opening: ') + ExtractFileName(FCurrentFile));
  end;
  if (FOpenPollUntil <> 0) and ((GetTickCount64 >= FOpenPollUntil) or
    ((FSeekDecoder <> nil) and FSeekDecoder.HasFrame)) then
  begin FOpenPollUntil := 0; tmrUpdate.Interval := 250; end;
  if FCloseAfterPremiumJobs then
  begin
    if ((FTimeShiftDraining=nil) or FTimeShiftDraining.InputStopped) and
      ((FMultiviewWindow=nil) or FMultiviewWindow.Idle) and
      ((FIsolatedPlayer=nil) or FIsolatedPlayer.IsIdle) and
      ((FClipExportJob=nil) or FClipExportJob.Snapshot.Finished) then
    begin FCloseAfterPremiumJobs:=False;Close;end;
    Exit;
  end;
  if not FPlaybackStartupReady then
  begin
    // Component imports and library notifications remain responsive while
    // engine verification runs, but no recorder borrows unloaded bindings.
    PollClosureCore;PollClosureOnline;Exit;
  end;
  FeaturePackTick;
  PollClosureCore;
  PollClosureOnline;
  PollClosurePlayback;
  PollIPTVRecordingJobs;
  var PolicyDue:=GetTickCount64>=FIPTVPolicyCheckAt;
  if PolicyDue then
  begin
    FIPTVPolicyCheckAt:=GetTickCount64+1000;
    if (FAudioIPTVConnection<>nil) and not IPTVPolicyAllowed('record:legacy-audio') then StopAudioRecording;
    if (FVideoIPTVConnection<>nil) and not IPTVPolicyAllowed('record:legacy-video') then StopVideoRecording;
  end;
  if Assigned(libvlc_media_player_get_state) then
  begin
    if FAudioRecording and (FAudioRecorderPlayer<>nil) then
    begin
      var RecorderState:=libvlc_media_player_get_state(FAudioRecorderPlayer);
      if RecorderState in [libvlc_Error,libvlc_Ended,libvlc_Stopped] then
      begin
        if RecorderState=libvlc_Error then FAudioRecordPath:='';
        StopAudioRecording;
        if RecorderState=libvlc_Error then ShowOSD('Audio recording stopped because the source failed.');
      end;
    end;
    if FVideoRecording and not FVideoExporting and (FVideoRecorderPlayer<>nil) then
    begin
      var RecorderState:=libvlc_media_player_get_state(FVideoRecorderPlayer);
      if RecorderState in [libvlc_Error,libvlc_Ended,libvlc_Stopped] then
      begin
        if RecorderState=libvlc_Error then FVideoRecordPath:='';
        StopVideoRecording;
        if RecorderState=libvlc_Error then ShowOSD('Video recording stopped because the source failed.');
      end;
    end;
  end;
  // Queued imports (drop of playlists/folders/several files) must be processed even before the first playback creates the engine.
  ProcessMediaImports;
  if FMediaPlayer=nil then Exit;

  try
    if (FSleepExpireTick > 0) and (GetTickCount64 >= FSleepExpireTick) then
    begin
      FSleepExpireTick := 0;
      ShowOSD('Sleep Timer Expired - Closing Player');
      Close;
      Exit;
    end;
    if PolicyDue and not EnforceIPTVPolicy then Exit;
    if PollPCMContinuity then Exit;
    if PollLocalTimeShift then Exit;
    // The old media may report Ended while the portal resolves its replacement.
    if (FStalkerRequest <> nil) and (FStalkerRequestGeneration = FPlatformRequest) then
    begin
      if Assigned(lblTimeDisplay) then lblTimeDisplay.SetLive(lblTimeDisplay.FLiveText, False);
      Exit;
    end;
    State := libvlc_media_player_get_state(FMediaPlayer);
    PremiumPlaybackTick(State);
    if FPlatformRenewing or ((FPlaybackSession<>nil) and
      (FPlaybackSession.Phase in [ppResolving,ppRecovering])) then Exit;
    PulseStalkerSession(State);
    if PollIPTVRecovery(State) then Exit;
    // An HLS demux failure can report Ended with an outstanding seek.
    // Reopen once before normal end-of-media and auto-next handling.
    if (State in [libvlc_Ended,libvlc_Error]) and (FPendingSeek>=0) and
      (FTimeShiftSession=nil) and IsHTTPReference(FCurrentFile) and
      IsHLSReference(FCurrentFile) then
    begin
      var Duration:=libvlc_media_player_get_length(FMediaPlayer);
      var Position:=libvlc_media_player_get_time(FMediaPlayer);
      if (Duration>0) and (FPendingSeek<Duration) and
        (Position<Duration-250) then
      begin
        if not EnforceIPTVPolicy then Exit;
        if not FSeekHLSRetryUsed and (GetTickCount64-FSeekRequestedAt<6000) then
        begin
          var Target:=FPendingSeek;
          RestartCurrentMedia;
          if (FCurrentMedia<>nil) and not FPlaybackFailed then
          begin
            FPendingResume:=0;
            SeekTo(Target);
            FSeekHLSRetryUsed:=True;
            Exit;
          end;
        end;
        mnuStopClick(nil);
        ShowOSD(Translate('This source could not seek to the requested position.'));
        Exit;
      end;
    end;
    if (State <> libvlc_Playing) and Assigned(lblTimeDisplay) then
      if lblTimeDisplay.IsLive then ShowAirState(State);

    // The link of the film ran out: a new one, at the same place, at once.
    if (FPlatformBridgeVideo <> nil) and (FIPTVResumeKey <> '') and FPlatformBridgeVideo.LinkFailed and
      ReopenNetworkAt(Max(FNetLastPosMS, FPendingSeek)) then Exit;
    // A network VOD that drops before its end (idle timeout, expired link)
    // continues from the last played position instead of ending the title.
    if (State in [libvlc_Ended, libvlc_Error]) and FPlaybackStarted and (FNetLastPosMS > 0) and
       CurrentNetworkVOD and (FNetLastPosMS < libvlc_media_player_get_length(FMediaPlayer) - 15000) and
       ReopenNetworkAt(FNetLastPosMS) then Exit;
    if State = libvlc_Error then
    begin
      if TryRenewPlatform or TryDecoderFallback then Exit;
      if RetryStalkerPlayback then Exit;
      if not FPlaybackFailed then ShowOSD('Unable to open this file or stream. Check the source and connection.');
      FPlaybackFailed := True;
      Exit;
    end;
    if State = libvlc_Ended then
    begin
      // A signed online-video URL that expires mid-session ends the stream early
      // (LibVLC reports end-of-stream, not an error): renew it once and resume.
      if FPlaybackStarted and (FPlatformMedia.OriginalURL<>'') and not FPlatformMedia.IsLive and
        (FPlatformMedia.DurationMS>0) and (FPlatformLastMS>0) and
        (FPlatformLastMS<FPlatformMedia.DurationMS-5000) and TryRenewPlatform then Exit;
      if RetryStalkerPlayback then Exit;
      if not FPlaybackStarted then
      begin
        // A replaced, shorter file can end before its saved position.
        if (FMediaStartMS > 0) and not FCurrentFile.Contains('://') then
        begin
          ResumeStore.DeleteState(FCurrentFile);
          var Store := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
          try Store.DeleteKey('Positions', ExtractFileName(FCurrentFile)); finally Store.Free; end;
          RestartCurrentMedia;
          Exit;
        end;
        FPlaybackFailed := True;
        mnuStopClick(nil);
        ShowOSD('No playable media was received from this source.');
        Exit;
      end;
      if StartIPTVNextEpisode then Exit;
      if FLocalNextPending then Exit;
      if FSettings.AutoPlayNext and QueueLocalNextEpisode then Exit;
      if FAfterPlayback > 0 then
      begin
        case FAfterPlayback of
          1: PlayNextItem; // Play Next File
          2: PlayMediaAtIndex(FCurrentPlaylistIndex); // Loop
          3: Close; // Close Player
          4..6: RunPowerAction(FAfterPlayback);
        end;
        Exit;
      end;

      case FLoopMode of
        lmLoopOne:
        begin
          if FCurrentPlaylistIndex >= 0 then
            PlayMediaAtIndex(FCurrentPlaylistIndex);
        end;
        lmLoopAll:
        begin
          PlayNextItem;
        end;
        lmOff:
        begin
          if FSettings.AutoPlayNext and (FCurrentPlaylistIndex < FPlaylistPaths.Count - 1) then
            PlayNextItem
          else
            mnuStopClick(nil);
        end;
      end;
      Exit;
    end;

    if (State = libvlc_Playing) or (State = libvlc_Paused) then
    begin
      if (State = libvlc_Playing) and (FPendingResume = 0) then
      begin
        var NetPos := libvlc_media_player_get_time(FMediaPlayer);
        if NetPos > 0 then FNetLastPosMS := NetPos;
        if (FIPTVResumeKey <> '') and (GetTickCount64 - FFilmSavedAt >= 10000) then SaveFilmPosition;
      end;
      RestoreIPTVTrackPreferences;
      if not FVideoPreferencesApplied then
      begin
        var VideoW, VideoH: Cardinal;
        if (libvlc_video_get_size(FMediaPlayer, 0, @VideoW, @VideoH) = 0) and (VideoW > 0) then
        begin
          var Ratio := FSettings.AspectRatio;
          var CropMode := FSettings.Crop;
          var Zoom := FSettings.ZoomPercent;
          if FNativeVideoGeometry then
          begin
            Ratio := 'Default';
            CropMode := 'Default';
            Zoom := 0;
          end;
          var Aspect := LibVLCRatio(Ratio);
          if (Ratio = 'Default') and (FSettings.Transform in [1, 3, 6, 7]) and (VideoH > 0) then
          begin
            Aspect := UTF8Encode(Format('%d:%d', [VideoH, VideoW]));
            libvlc_video_set_aspect_ratio(FMediaPlayer, PAnsiChar(Aspect));
          end
          else if Ratio = 'Default' then libvlc_video_set_aspect_ratio(FMediaPlayer, nil)
          else libvlc_video_set_aspect_ratio(FMediaPlayer, PAnsiChar(Aspect));
          var Crop := LibVLCRatio(CropMode);
          if CropMode = 'Default' then libvlc_video_set_crop_geometry(FMediaPlayer, nil)
          else libvlc_video_set_crop_geometry(FMediaPlayer, PAnsiChar(Crop));
          libvlc_video_set_scale(FMediaPlayer, Zoom / 100.0);
          FVideoPreferencesApplied := True;
        end;
      end;
      if not FAudioPreferencesApplied then
      begin
        if FSettings.ChannelMode = 0 then FAudioPreferencesApplied := True
        // Already opened in this mode (engine option): setting it again would
        // restart the audio output.
        else if libvlc_audio_get_channel(FMediaPlayer) = FSettings.ChannelMode then
          FAudioPreferencesApplied := True
        else if libvlc_media_player_get_time(FMediaPlayer) >= 500 then
          FAudioPreferencesApplied := (libvlc_audio_set_channel(FMediaPlayer, FSettings.ChannelMode) = 0) and
            (libvlc_audio_get_channel(FMediaPlayer) = FSettings.ChannelMode);
      end;
      if FManualSubtitles.Count > 0 then
      begin
        for var SubtitlePath in FManualSubtitles do LoadSubtitleFile(SubtitlePath);
        FManualSubtitles.Clear;
      end;
      if not FPlaybackStarted and (GetEnvironmentVariable('VLCM_PLATFORM_TRACE')<>'') then
        try TFile.AppendAllText(GetEnvironmentVariable('VLCM_PLATFORM_TRACE'),
          FormatDateTime('hh:nn:ss.zzz',Now)+' playing'+sLineBreak,TEncoding.UTF8); except end;
      if not FPlaybackStarted then PrefetchNextPlatformItem;
      FPlaybackStarted := True;
      if Assigned(FClosureDeferredAction) and (FClosureDeferredRequest=FPlatformRequest) then
      begin
        var Action:=FClosureDeferredAction;FClosureDeferredAction:=nil;
        var Request:=FPlatformRequest;Action();
        if FClosing or (Request<>FPlatformRequest) then Exit;
      end;
      if Assigned(btnPlay) then
      begin
        if State = libvlc_Playing then
        begin
          if btnPlay.IconKind <> ikPause then
          begin
            btnPlay.IconKind := ikPause;
            btnPlay.Hint := 'Pause (Space)';
          end;
        end
        else
        begin
          if btnPlay.IconKind <> ikPlay then
          begin
            btnPlay.IconKind := ikPlay;
            btnPlay.Hint := 'Play (Space)';
          end;
        end;
      end;

      if Assigned(btnMute) then
      begin
        var EngineMute := libvlc_audio_get_mute(FMediaPlayer);
        Muted := EngineMute = 1;
        // The player answers a little late: a fresh press is not undone here.
        if GetTickCount - FVolumeTouched < 600 then Muted := btnMute.IsActive
        else
        begin
          // A mute from the Windows mixer must not cost an extra press here.
          if EngineMute >= 0 then FMuted := Muted;
          if Assigned(modernVolumeSlider) then modernVolumeSlider.Muted := Muted;
        end;
        if btnMute.IsActive <> Muted then
        begin
          btnMute.IsActive := Muted;
          if Muted then btnMute.IconKind := ikMute else btnMute.IconKind := ikVolume;
        end;
      end;

      TotalLen := libvlc_media_player_get_length(FMediaPlayer);
      CurTime := libvlc_media_player_get_time(FMediaPlayer);
      Pos := libvlc_media_player_get_position(FMediaPlayer);
      if FDecodedFrameUS>=0 then
      begin CurTime:=FDecodedFrameUS div 1000;if TotalLen>0 then Pos:=CurTime/TotalLen;end;
      if (FPlatformMedia.OriginalURL<>'') and (CurTime>0) then FPlatformLastMS:=CurTime;
      if FStartShown then
        if (CurTime > 0) or (FPendingSeek >= 0) or (TotalLen <= FMediaStartMS) then FStartShown := (TotalLen <= 0) and (CurTime <= 0)
        else CurTime := FMediaStartMS;
      RefreshVideoInput;

      var IntroMS:=Int64(0); var OutroMS:=Int64(0);
      var IntroStartMS:=Int64(0);var OutroTailMS:=Int64(0);
      if FSettings.SkipOpening then IntroMS:=Int64(FSettings.SkipOpeningSeconds)*1000;
      if FSettings.SkipEnding then OutroMS:=Int64(FSettings.SkipEndingSeconds)*1000;
      if ValidSeriesSkipRule(FSeriesSkip,TotalLen) then
      begin
        if FSeriesSkip.IntroEndMS>0 then
        begin IntroMS:=FSeriesSkip.IntroEndMS;IntroStartMS:=FSeriesSkip.IntroStartMS;end;
        if FSeriesSkip.OutroDurationMS>0 then
        begin OutroMS:=FSeriesSkip.OutroDurationMS;OutroTailMS:=FSeriesSkip.OutroTailMS;end;
      end;
      if PlayerSafeMode or (libvlc_media_player_is_seekable(FMediaPlayer)=0) then
      begin IntroMS:=0; OutroMS:=0; end;
      if (State=libvlc_Playing) and (IntroMS>0) and not FOpeningSkipped then
      begin
        var SkipMs: Int64 := IntroMS;
        if (TotalLen > (SkipMs-IntroStartMS) * 2) and (CurTime >= IntroStartMS) and (CurTime < SkipMs) then
        begin
          FOpeningSkipped := True;
          SeekTo(SkipMs);
          ShowOSD(Format('Skipped Opening (+%ds)', [(IntroMS-IntroStartMS) div 1000]));
        end
        else if (TotalLen > 0) and (CurTime >= SkipMs) then
          FOpeningSkipped := True;
      end;

      if (State=libvlc_Playing) and (OutroMS>0) and not FEndingSkipped then
      begin
        if (TotalLen > 120000) and (CurTime > 60000) then
        begin
          var RemainMs := TotalLen - CurTime;
          if (RemainMs <= OutroMS) and (RemainMs > Max(Int64(1000),OutroTailMS)) then
          begin
            FEndingSkipped := True;
            ShowOSD('Skipped Ending Credits');
            if OutroTailMS>0 then SeekTo(TotalLen-OutroTailMS)
            else begin PlayNextItem;Exit;end;
          end;
        end;
      end;
      if FPendingSeek >= 0 then
      begin
        var NearTarget := (FSeekSentAt>0) and (CurTime>=0) and
          (Abs(CurTime-FPendingSeek)<1200);
        var NeedsClockProgress := (FTimeShiftSession=nil) and
          IsHTTPReference(FCurrentFile) and IsHLSReference(FCurrentFile);
        // HLS can publish the requested time before the segment has arrived.
        var Confirmed := NearTarget and (not NeedsClockProgress or
          ((FSeekHLSLastTime>=0) and (CurTime>FSeekHLSLastTime)));
        if NeedsClockProgress then
        begin
          if NearTarget then FSeekHLSLastTime:=CurTime else FSeekHLSLastTime:=-1;
        end;
        if Confirmed then
          FPendingSeek := -1
        else if GetTickCount64 - FSeekRequestedAt > 6000 then
        begin
          FPendingSeek := -1;
          ShowOSD('This source could not seek to the requested position.');
        end
        else if Assigned(libvlc_media_player_is_seekable) and
          (libvlc_media_player_is_seekable(FMediaPlayer) <> 0) then
        begin
          if FSeekDeferred then
          begin
            if SeekLanded(CurTime) or (GetTickCount64 - FSeekLastSendAt >= SeekCoalesceMS) then SendPendingSeek;
          end
          // A slow network seek is still loading: resending it restarts the
          // read. Retry only a seek that made no visible progress for 3 s.
          else if (FSeekSentAt = 0) or ((GetTickCount64 - FSeekSentAt >= 3000) and
            (libvlc_media_player_get_state(FMediaPlayer) <> libvlc_Buffering)) then SendPendingSeek;
        end;
      end;
      if (FPendingResume < 0) and (TotalLen > -FPendingResume + 5000) then
      begin
        var ResumeTime := -FPendingResume;
        var ResumeGeneration := FPlatformRequest;
        FPendingResume := 0;
        libvlc_media_player_set_pause(FMediaPlayer,1);
        var Remember: Boolean;
        var ContinuePlayback := PlayerResume(FormatTime(ResumeTime),Remember,TrayNowPlaying.Title,ResumeTime/TotalLen);
        if Remember then
        begin
          var Store:=TAppSettings.Create(ExtractFilePath(ParamStr(0))+'VLCModern.ini');
          try
            if ContinuePlayback then FSettings.ResumeMode:=0 else FSettings.ResumeMode:=2;
            Store.WriteInteger('Playback','Resume',FSettings.ResumeMode);
          finally Store.Free; end;
        end;
        if (ResumeGeneration<>FPlatformRequest) or not EnforceIPTVPolicy then Exit;
        if ContinuePlayback then FPendingResume:=ResumeTime;
        libvlc_media_player_set_pause(FMediaPlayer,0);
      end;
      if (FPendingResume > 0) and (TotalLen > FPendingResume + 5000) then
      begin
        SeekTo(FPendingResume);
        ShowOSD(Translate('Resume Playback Position:') + ' ' + FormatTime(FPendingResume));
        FPendingResume := 0;
      end;

      // Handle A-B Repeat loop
      if (FATime >= 0) and (FBTime > FATime) then
      begin
        if CurTime >= FBTime then
          libvlc_media_player_set_time(FMediaPlayer, FATime);
      end;

      // Sync taskbar progress and state with Windows 10/11
      if Assigned(FTaskbarMgr) then
      begin
        FTaskbarMgr.UpdatePlayState(Handle, State = libvlc_Playing);
        FTaskbarMgr.UpdateProgress(Handle, CurTime, TotalLen, Pos);
      end;

      // Dynamic Audio / Video mode detection
      if (State = libvlc_Playing) and Assigned(libvlc_video_get_size) then
      begin
        var VidW: Cardinal := 0;
        var VidH: Cardinal := 0;
        var HasVideo := (libvlc_video_get_size(FMediaPlayer, 0, @VidW, @VidH) = 0) and (VidW > 0);
        // The video size is reported a moment after Playing starts. Treat the
        // file as audio only after 1.5 s without a picture; the first-tick
        // switch flashed the audio card and turned the seek preview into a
        // time-only bubble right after a video opened.
        if HasVideo then FNoVideoSince := 0
        else if FNoVideoSince = 0 then FNoVideoSince := GetTickCount64;
        if not HasVideo and not FIsAudioOnly and (FCurrentFile <> '') and
           (GetTickCount64 - FNoVideoSince >= 1500) then
          SwitchToAudioMode(FCurrentFile)
        else if HasVideo and FIsAudioOnly then
          SwitchToVideoMode;
      end
      else if State <> libvlc_Playing then FNoVideoSince := 0;

      // Animate Audio Visualizer
      if FIsAudioOnly and Assigned(cardAudioMode) and cardAudioMode.Visible then
      begin
        if State = libvlc_Playing then
          pbVisualizer.Invalidate;
        if Assigned(pbVisualizer) then
          pbVisualizer.Invalidate;
      end;

      if GetAsyncKeyState(VK_LBUTTON) >= 0 then
      begin
        FUpdatingTrackBar := True;
        try
          Pos := libvlc_media_player_get_position(FMediaPlayer);
          var DisplayDuration := TotalLen;
          if TotalLen > 0 then
          begin
            if FPendingSeek >= 0 then Pos := EnsureRange(FPendingSeek / TotalLen, 0.0, 1.0)
            else if CurTime >= 0 then Pos := EnsureRange(CurTime / TotalLen, 0.0, 1.0);
          end;
          if FTimeShiftSession <> nil then
          begin
            var Window := FTimeShiftSession.Snapshot;
            DisplayDuration := Window.WindowMilliseconds;
            var Lag := Int64(0);
            if FTimeShiftPlayback <> nil then Lag := TimeShiftDelayMS;
            if DisplayDuration > 0 then Pos := EnsureRange(1 - Lag / DisplayDuration, 0.0, 1.0)
            else Pos := 0;
          end;
          tbProgress.Position := Round(Pos * 1000.0);
          if Assigned(modernSeekBar) and not modernSeekBar.IsDragging then
          begin
            modernSeekBar.TotalTimeMs := DisplayDuration;
            modernSeekBar.Position := Pos;
          end;
          CurrentVolume := libvlc_audio_get_volume(FMediaPlayer);
          if (CurrentVolume >= 0) and (FPendingVolume >= 0) then
          begin
            if CurrentVolume = FPendingVolume then FPendingVolume := -1
            else
            begin
              libvlc_audio_set_volume(FMediaPlayer, FPendingVolume);
              CurrentVolume := FPendingVolume;
              if CurrentVolume > 0 then libvlc_audio_set_mute(FMediaPlayer, 0);
            end;
          end;
          if (CurrentVolume >= 0) and Assigned(modernVolumeSlider) and not modernVolumeSlider.IsDragging then
            modernVolumeSlider.Volume := CurrentVolume;
          if Assigned(lblVolPctDisplay) and Assigned(modernVolumeSlider) and not modernVolumeSlider.Muted then
            lblVolPctDisplay.Caption := Format('%d%%', [modernVolumeSlider.Volume]);
        finally
          FUpdatingTrackBar := False;
        end;
      end;

      UpdatePlaybackTimeDisplay(CurTime, TotalLen);

      if lblStatsHUD.Visible then
        UpdateStatsHUD;
    end
    else
    begin
      if Assigned(btnPlay) and (btnPlay.IconKind <> ikPlay) then
      begin
        btnPlay.IconKind := ikPlay;
        btnPlay.Hint := 'Play (Space)';
      end;
    end;
  except
  end;
end;

procedure TFrmMain.AddRecentMedia(const APath: string);
var
  Ini: TAppSettings;
  List: TStringList;
  I: Integer;
begin
  if not FSettings.SaveHistory or (APath = '') or StartsText('dshow://', APath) then Exit;
  Ini := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  List := TStringList.Create;
  try
    Ini.ReadSectionValues('RecentMedia', List);
    for I := List.Count - 1 downto 0 do
      if SameText(List.ValueFromIndex[I], APath) then
        List.Delete(I);

    List.Insert(0, Format('File%d=%s', [GetTickCount, APath]));

    while List.Count > 15 do
      List.Delete(List.Count - 1);

    Ini.EraseSection('RecentMedia');
    for I := 0 to List.Count - 1 do
      Ini.WriteString('RecentMedia', Format('Item%d', [I + 1]), List.ValueFromIndex[I]);
  finally
    List.Free;
    Ini.Free;
  end;
  UpdateRecentMediaMenu;
end;

procedure TFrmMain.UpdateRecentMediaMenu;
var
  Ini: TAppSettings;
  List: TStringList;
  I: Integer;
  Mi: TMenuItem;
  FilePath: string;
begin
  if mnuRecentMedia = nil then Exit;
  mnuRecentMedia.Clear;

  Ini := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  List := TStringList.Create;
  try
    Ini.ReadSectionValues('RecentMedia', List);
    if List.Count = 0 then
    begin
      Mi := TMenuItem.Create(mnuRecentMedia);
      Mi.Caption := 'No Recent Media';
      Mi.Enabled := False;
      mnuRecentMedia.Add(Mi);
    end
    else
    begin
      for I := 0 to List.Count - 1 do
      begin
        FilePath := List.ValueFromIndex[I];
        if FilePath <> '' then
        begin
          Mi := TMenuItem.Create(mnuRecentMedia);
          Mi.Caption := Format('%d. %s', [I + 1, ExtractFileName(FilePath)]);
          Mi.Hint := FilePath;
          Mi.OnClick := OnRecentMediaItemClick;
          mnuRecentMedia.Add(Mi);
        end;
      end;
      Mi := TMenuItem.Create(mnuRecentMedia);
      Mi.Caption := '-';
      mnuRecentMedia.Add(Mi);

      Mi := TMenuItem.Create(mnuRecentMedia);
      Mi.Caption := 'Clear Recent Media';
      Mi.OnClick := OnClearRecentMediaClick;
      mnuRecentMedia.Add(Mi);
    end;
    // Taskbar jump list mirrors the local files of this list (never URLs).
    var JumpFiles: TArray<string>;
    if FSettings.SaveHistory then
      for I := 0 to List.Count - 1 do JumpFiles := JumpFiles + [List.ValueFromIndex[I]];
    // Building it takes the shell 0.1-0.4 s: never while a film is opening.
    FJumpFiles := JumpFiles;
    FJumpListDue := GetTickCount64 + 4000;
    if Length(JumpFiles) = 0 then FJumpListDue := 1; // cleared history goes at once
  finally
    List.Free;
    Ini.Free;
  end;
end;

procedure TFrmMain.OnRecentMediaItemClick(Sender: TObject);
var
  Path: string;
begin
  if Sender is TMenuItem then
  begin
    Path := TMenuItem(Sender).Hint;
    if Path = '' then Exit;
    // A local file joins the playlist like Open file does. Playing it beside
    // the list left the list, Next and Play pointing at the previous item.
    if not Path.Contains('://') and (MediaPathNeedsBackgroundIO(Path) or FileExists(Path)) then
    begin
      var Index := FPlaylistPaths.IndexOf(Path);
      if Index < 0 then
      begin
        Index := FPlaylistPaths.Add(Path);
        lstPlaylist.Items.Add(ExtractFileName(Path));
      end;
      PlayMediaAtIndex(Index);
    end
    else
      PlayFile(Path, nil, '', True);
  end;
end;

procedure TFrmMain.OnClearRecentMediaClick(Sender: TObject);
var
  Ini: TAppSettings;
begin
  Ini := TAppSettings.Create(ExtractFilePath(ParamStr(0)) + 'VLCModern.ini');
  try
    Ini.EraseSection('RecentMedia');
  finally
    Ini.Free;
  end;
  UpdateRecentMediaMenu;
  ShowOSD('Recent media cleared.');
end;

procedure TFrmMain.AdjustSpeed(Delta: Single);
var
  CurRate, NewRate: Single;
begin
  if LeavePCMForAction(procedure begin AdjustSpeed(Delta);end) then Exit;
  if (FMediaPlayer=nil) or IsNan(Delta) or IsInfinite(Delta) then Exit;
  CurRate := 1.0;
  if Assigned(libvlc_media_player_get_rate) then
    CurRate := libvlc_media_player_get_rate(FMediaPlayer);
  if Delta = 0 then
    NewRate := 1.0
  else
    NewRate := EnsureRange(CurRate + Delta, 0.2, 4.0);

  ApplyPlaybackRate(NewRate);
end;

procedure TFrmMain.SetABPointA;
begin
  if LeavePCMForAction(procedure begin SetABPointA;end) then Exit;
  if FMediaPlayer = nil then Exit;
  FATime := libvlc_media_player_get_time(FMediaPlayer);
  FBTime := -1;
  ShowOSD('A-B: Point A (' + FormatTime(FATime) + ')');
  GlobalLog('A-B Repeat Point A: ' + FormatTime(FATime));
end;

procedure TFrmMain.SetABPointB;
var
  Cur: Int64;
begin
  if LeavePCMForAction(procedure begin SetABPointB;end) then Exit;
  if FMediaPlayer = nil then Exit;
  Cur := libvlc_media_player_get_time(FMediaPlayer);
  if (FATime >= 0) and (Cur > FATime) then
  begin
    FBTime := Cur;
    ShowOSD('A-B: Looping ' + FormatTime(FATime) + ' -> ' + FormatTime(FBTime));
    GlobalLog(Format('A-B Repeat Looping %s -> %s', [FormatTime(FATime), FormatTime(FBTime)]));
  end
  else
    ShowOSD('Point B must be after Point A!');
end;

procedure TFrmMain.ClearABLoop;
begin
  FATime := -1;
  FBTime := -1;
  ShowOSD('A-B: Cleared');
  GlobalLog('A-B Repeat Cleared');
end;

procedure TFrmMain.FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
  function MatchShortcut(Item: TMenuItem; Shortcut: TShortCut): Boolean;
  begin
    Result := False;
    if not Item.Enabled or not Item.Visible then Exit;
    if (Shortcut <> 0) and (Item.ShortCut = Shortcut) then
    begin
      Item.Click;
      Exit(True);
    end;
    for var I := 0 to Item.Count - 1 do
      if MatchShortcut(Item.Items[I], Shortcut) then Exit(True);
  end;
begin
  if not Enabled or not IsWindowEnabled(Handle) then Exit;
  if (Key = Ord('K')) and (Shift = [ssCtrl]) then
  begin
    Key := 0;
    OpenCommandPalette;
    Exit;
  end;
  if TryHandleCustomHotkey(Key, Shift) then
  begin
    Key := 0;
    Exit;
  end;
  if ((Key = VK_LEFT) or (Key = VK_RIGHT)) and
     ((Shift = []) or (Shift = [ssCtrl]) or (Shift = [ssShift]) or (Shift = [ssAlt])) then
  begin
    var Step := FSettings.JumpShort;
    if Shift = [ssCtrl] then Step := FSettings.JumpMedium;
    if Shift = [ssShift] then Step := FSettings.JumpLong;
    if Shift = [ssAlt] then Step := 60;
    if Key = VK_LEFT then Step := -Step;
    JumpSeconds(Step);
    Key := 0;
    Exit;
  end;
  if MatchShortcut(MainMenu1.Items, ShortCut(Key, Shift)) then
  begin
    Key := 0;
    Exit;
  end;
  for var Popup in FTopPopups do
      if Assigned(Popup) and MatchShortcut(Popup.Items, ShortCut(Key, Shift)) then
      begin
        Key := 0;
        Exit;
      end;
  case Key of
    VK_ESCAPE:
    begin
      if FFloatingPlayback then
      begin
        ToggleFloatingPlayback(nil);
        Key := 0;
      end
      else if FIsFullscreen then
      begin
        mnuFullscreenClick(nil);
        Key := 0;
      end
      else if FIsBorderless then
      begin
        mnuBorderlessClick(nil);
        Key := 0;
      end;
    end;
    VK_RETURN:
      begin
        if not FSettings.EnterFullscreen then Exit;
        mnuFullscreenClick(nil);
        Key := 0;
      end;
    VK_F5:
    begin
      mnuPreferencesClick(nil);
      Key := 0;
    end;
    VK_F7:
    begin
      mnuEffectsClick(nil);
      Key := 0;
    end;
    VK_F8:
    begin
      mnuIPTVClick(nil);
      Key := 0;
    end;
    VK_PRIOR:
    begin
      if ssCtrl in Shift then
        PlayPrevFileInFolder
      else
        PreviousChapter;
      Key := 0;
    end;
    VK_NEXT:
    begin
      if ssCtrl in Shift then
        PlayNextFileInFolder
      else
        NextChapter;
      Key := 0;
    end;
    VK_OEM_PERIOD:
    begin
      mnuNextFrameClick(nil);
      Key := 0;
    end;
    VK_OEM_COMMA:
    begin
      mnuPrevFrameClick(nil);
      Key := 0;
    end;
    Ord('Z'):
    begin
      if Shift = [] then
      begin
        AdjustSpeed(0);
        Key := 0;
      end
      else if Shift = [ssShift] then
      begin
        FSettings.PreservePitch := not FSettings.PreservePitch;
        var PitchStore:=TAppSettings.Create(ExtractFilePath(ParamStr(0))+'VLCModern.ini');
        try PitchStore.WriteBool('Playback','Scaletempo',FSettings.PreservePitch); finally PitchStore.Free; end;
        if FSettings.PreservePitch then
          ShowOSD('Pitch correction: ON (next media)')
        else
          ShowOSD('Pitch correction: OFF (next media)');
        Key := 0;
      end;
    end;
    Ord('X'):
    begin
      if ssAlt in Shift then
      begin
        mnuExitClick(nil);
        Key := 0;
      end
      else if Shift = [] then
      begin
        AdjustSpeed(-0.1);
        Key := 0;
      end;
    end;
    Ord('C'):
    begin
      if Shift = [ssCtrl] then
      begin
        CopySnapshotToClipboard;
        Key := 0;
      end
      else if ssShift in Shift then
      begin
        CycleCropGeometry;
        Key := 0;
      end
      else if Shift = [] then
      begin
        AdjustSpeed(+0.1);
        Key := 0;
      end;
    end;
    219:
    begin
      if Shift = [] then
      begin
        SetABPointA;
        Key := 0;
      end
      else if ssShift in Shift then
      begin
        ToggleSkipOpening;
        Key := 0;
      end;
    end;
    221:
    begin
      if Shift = [] then
      begin
        SetABPointB;
        Key := 0;
      end
      else if ssShift in Shift then
      begin
        ToggleSkipEnding;
        Key := 0;
      end;
    end;
    220:
    begin
      if Shift = [] then
      begin
        ClearABLoop;
        Key := 0;
      end;
    end;
    Ord('R'):
    begin
      if (ssCtrl in Shift) and (ssShift in Shift) then
      begin
        RecordAudioStream;
        Key := 0;
      end
      else if ssAlt in Shift then
      begin
        CycleVideoRotation;
        Key := 0;
      end
      else if Shift=[ssCtrl] then begin mnuConvertClick(nil); Key:=0; end
      else if Shift=[ssShift] then
      begin
        btnShuffleClick(nil);
        ShowOSD('Playlist Shuffled');
        Key := 0;
      end
      else if (Shift = []) and (FPendingResume < 0) then
      begin
        FPendingResume := -FPendingResume;
        Key := 0;
      end;
    end;
    VK_SPACE:
    begin
      mnuPlayPauseClick(nil);
      Key := 0;
    end;
    Ord('S'):
    begin
      if (ssCtrl in Shift) and (ssAlt in Shift) and (ssShift in Shift) then
      begin
        TakeCleanSnapshot;
        Key := 0;
      end
      else if (ssCtrl in Shift) and (ssAlt in Shift) then
      begin
        GenerateThumbnailSheet;
        Key := 0;
      end
      else if (ssCtrl in Shift) and (ssShift in Shift) then
      begin
        ToggleShader(sfSharpen);
        Key := 0;
      end
      else if (ssShift in Shift) or (ssCtrl in Shift) then
      begin
        mnuSnapshotClick(nil);
        Key := 0;
      end
      else if Shift = [] then
      begin
        mnuStopClick(nil);
        Key := 0;
      end;
    end;
    Ord('U'):
    begin
      if (ssCtrl in Shift) and (ssShift in Shift) then
      begin
        DownloadSubtitlesOnline;
        Key := 0;
      end;
    end;
    Ord('M'):
    begin
      if ssCtrl in Shift then
      begin
        pnlMenuBar.Visible := not pnlMenuBar.Visible;
        Key := 0;
      end
      else
      begin
        mnuMuteClick(nil);
        Key := 0;
      end;
    end;
    VK_F10:
    begin
      mnuBorderlessClick(nil);
      Key := 0;
    end;
    VK_F11:
    begin
      if FSettings.BossKeyHide then ToggleBossKey;
      Key := 0;
    end;
    VK_F12:
    begin
      if ssCtrl in Shift then
      begin
        OpenScreenCapture;
        Key := 0;
      end;
    end;
    Ord('F'):
    begin
      if ssCtrl in Shift then
      begin
        mnuOpenFolderClick(nil);
        Key := 0;
      end
      else if Shift = [] then
      begin
        mnuFullscreenClick(nil);
        Key := 0;
      end;
    end;
    Ord('I'):
    begin
      if (ssCtrl in Shift) and (ssAlt in Shift) then
      begin
        ToggleShader(sfInvert);
        Key := 0;
      end
      else if Shift = [ssCtrl] then
      begin
        mnuMediaInfoClick(nil);
        Key := 0;
      end
      else if (ssCtrl in Shift) and (ssShift in Shift) then
      begin
        mnuIPTVClick(nil);
        Key := 0;
      end
      else if Shift = [] then
      begin
        mnuStatsHUDClick(nil);
        Key := 0;
      end;
    end;
    VK_NUMPAD5:
    begin
      mnuPanScanItemClick(mnuPanReset);
      Key := 0;
    end;
    VK_NUMPAD9:
    begin
      mnuPanScanItemClick(mnuPanZoomIn);
      Key := 0;
    end;
    VK_NUMPAD1:
    begin
      mnuPanScanItemClick(mnuPanZoomOut);
      Key := 0;
    end;
    VK_NUMPAD4:
    begin
      mnuPanScanItemClick(mnuPanLeft);
      Key := 0;
    end;
    VK_NUMPAD6:
    begin
      mnuPanScanItemClick(mnuPanRight);
      Key := 0;
    end;
    VK_NUMPAD8:
    begin
      mnuPanScanItemClick(mnuPanUp);
      Key := 0;
    end;
    VK_NUMPAD2:
    begin
      mnuPanScanItemClick(mnuPanDown);
      Key := 0;
    end;
    Ord('1'):
    begin
      if Shift = [ssCtrl] then
      begin
        ApplyLayoutPreset(0);
        Key := 0;
      end
      else if ssAlt in Shift then
      begin
        var Mi50 := TMenuItem.Create(Self);
        try
          Mi50.Tag := 50;
          mnuWindowSizeItemClick(Mi50);
        finally
          Mi50.Free;
        end;
        Key := 0;
      end
      else if (Shift = []) and (FMediaPlayer <> nil) then
      begin
        EnsureVideoAdjustEnabled;
        var C := libvlc_video_get_adjust_float(FMediaPlayer, libvlc_adjust_Contrast) - 0.05;
        if C < 0 then C := 0;
        libvlc_video_set_adjust_float(FMediaPlayer, libvlc_adjust_Contrast, C);
        ShowOSD(Format('Contrast: %.2f', [C]));
        Key := 0;
      end;
    end;
    Ord('2'):
    begin
      if Shift = [ssCtrl] then
      begin
        ApplyLayoutPreset(1);
        Key := 0;
      end
      else if ssAlt in Shift then
      begin
        var Mi100 := TMenuItem.Create(Self);
        try
          Mi100.Tag := 100;
          mnuWindowSizeItemClick(Mi100);
        finally
          Mi100.Free;
        end;
        Key := 0;
      end
      else if (Shift = []) and (FMediaPlayer <> nil) then
      begin
        EnsureVideoAdjustEnabled;
        var C := libvlc_video_get_adjust_float(FMediaPlayer, libvlc_adjust_Contrast) + 0.05;
        if C > 2.0 then C := 2.0;
        libvlc_video_set_adjust_float(FMediaPlayer, libvlc_adjust_Contrast, C);
        ShowOSD(Format('Contrast: %.2f', [C]));
        Key := 0;
      end;
    end;
    Ord('3'):
    begin
      if Shift = [ssCtrl] then
      begin
        ApplyLayoutPreset(2);
        Key := 0;
      end
      else if ssAlt in Shift then
      begin
        var Mi200 := TMenuItem.Create(Self);
        try
          Mi200.Tag := 200;
          mnuWindowSizeItemClick(Mi200);
        finally
          Mi200.Free;
        end;
        Key := 0;
      end
      else if (Shift = []) and (FMediaPlayer <> nil) then
      begin
        EnsureVideoAdjustEnabled;
        var B := libvlc_video_get_adjust_float(FMediaPlayer, libvlc_adjust_Brightness) - 0.05;
        if B < 0 then B := 0;
        libvlc_video_set_adjust_float(FMediaPlayer, libvlc_adjust_Brightness, B);
        ShowOSD(Format('Brightness: %.2f', [B]));
        Key := 0;
      end;
    end;
    Ord('4'):
    begin
      if Shift = [ssAlt] then
      begin
        var R := Screen.MonitorFromWindow(Handle).WorkareaRect;
        SetBounds(R.Left, R.Top, R.Right - R.Left, R.Bottom - R.Top);
        ShowOSD('Window: Fit to Screen');
        Key := 0;
      end
      else if FMediaPlayer <> nil then
      begin
        EnsureVideoAdjustEnabled;
        var B := libvlc_video_get_adjust_float(FMediaPlayer, libvlc_adjust_Brightness) + 0.05;
        if B > 2.0 then B := 2.0;
        libvlc_video_set_adjust_float(FMediaPlayer, libvlc_adjust_Brightness, B);
        ShowOSD(Format('Brightness: %.2f', [B]));
        Key := 0;
      end;
    end;
    Ord('5'):
    begin
      if FMediaPlayer <> nil then
      begin
        EnsureVideoAdjustEnabled;
        var G := libvlc_video_get_adjust_float(FMediaPlayer, libvlc_adjust_Gamma) - 0.05;
        if G < 0.1 then G := 0.1;
        libvlc_video_set_adjust_float(FMediaPlayer, libvlc_adjust_Gamma, G);
        ShowOSD(Format('Gamma: %.2f', [G]));
      end;
      Key := 0;
    end;
    Ord('6'):
    begin
      if FMediaPlayer <> nil then
      begin
        EnsureVideoAdjustEnabled;
        var G := libvlc_video_get_adjust_float(FMediaPlayer, libvlc_adjust_Gamma) + 0.05;
        if G > 5.0 then G := 5.0;
        libvlc_video_set_adjust_float(FMediaPlayer, libvlc_adjust_Gamma, G);
        ShowOSD(Format('Gamma: %.2f', [G]));
      end;
      Key := 0;
    end;
    Ord('7'):
    begin
      if FMediaPlayer <> nil then
      begin
        EnsureVideoAdjustEnabled;
        var S := libvlc_video_get_adjust_float(FMediaPlayer, libvlc_adjust_Saturation) - 0.05;
        if S < 0 then S := 0;
        libvlc_video_set_adjust_float(FMediaPlayer, libvlc_adjust_Saturation, S);
        ShowOSD(Format('Saturation: %.2f', [S]));
      end;
      Key := 0;
    end;
    Ord('8'):
    begin
      if FMediaPlayer <> nil then
      begin
        EnsureVideoAdjustEnabled;
        var S := libvlc_video_get_adjust_float(FMediaPlayer, libvlc_adjust_Saturation) + 0.05;
        if S > 3.0 then S := 3.0;
        libvlc_video_set_adjust_float(FMediaPlayer, libvlc_adjust_Saturation, S);
        ShowOSD(Format('Saturation: %.2f', [S]));
      end;
      Key := 0;
    end;
    VK_BACK:
    begin
      if ssCtrl in Shift then
      begin
        ResetAllShaders;
        Key := 0;
      end
      else
      begin
        AdjustSpeed(0);
        if FMediaPlayer <> nil then
        begin
          EnsureVideoAdjustEnabled;
          libvlc_video_set_adjust_float(FMediaPlayer, libvlc_adjust_Contrast, 1.0);
          libvlc_video_set_adjust_float(FMediaPlayer, libvlc_adjust_Brightness, 1.0);
          libvlc_video_set_adjust_float(FMediaPlayer, libvlc_adjust_Gamma, 1.0);
          libvlc_video_set_adjust_float(FMediaPlayer, libvlc_adjust_Saturation, 1.0);
          ShowOSD('Picture Controls & Speed Reset');
        end;
        Key := 0;
      end;
    end;
    VK_LEFT:
    begin
      mnuJumpBackClick(nil);
      Key := 0;
    end;
    VK_RIGHT:
    begin
      mnuJumpFwdClick(nil);
      Key := 0;
    end;
    VK_UP:
    begin
      if ssCtrl in Shift then
        AdjustSpeed(+0.1)
      else
        mnuVolUpClick(nil);
      Key := 0;
    end;
    VK_DOWN:
    begin
      if ssCtrl in Shift then
        AdjustSpeed(-0.1)
      else
        mnuVolDownClick(nil);
      Key := 0;
    end;
    Ord('E'):
    begin
      if (ssCtrl in Shift) and (ssShift in Shift) then
      begin
        ToggleShader(sfEdgeDetect);
        Key := 0;
      end
      else if ssCtrl in Shift then
        mnuEffectsClick(nil)
      else
        mnuNextFrameClick(nil);
      Key := 0;
    end;
    Ord('T'):
    begin
      if (ssCtrl in Shift) and (ssShift in Shift) then
      begin
        ReopenLastClosedFile;
        Key := 0;
      end
      else if ssCtrl in Shift then
      begin
        mnuJumpTimeClick(nil);
        Key := 0;
      end
      else if Shift = [] then
      begin
        mnuAlwaysOnTopClick(nil);
        Key := 0;
      end;
    end;
    Ord('A'):
    begin
      if ssCtrl in Shift then
      begin
        mnuAlwaysOnTopClick(nil);
        Key := 0;
      end
      else if ssShift in Shift then
      begin
        CycleAspectRatio;
        Key := 0;
      end
      else if Shift = [] then
      begin
        CycleAudioTrack;
        Key := 0;
      end;
    end;
    Ord('B'):
    begin
      if (ssCtrl in Shift) and (ssAlt in Shift) then
      begin
        CycleBufferPreset;
        Key := 0;
      end
      else if Shift = [ssCtrl] then
      begin
        mnuBookmarksClick(nil);
        Key := 0;
      end
      else if Shift = [ssShift] then
      begin
        CycleAudioChannel;
        Key := 0;
      end
      else if Shift = [] then
      begin
        CycleAudioTrack;
        Key := 0;
      end;
    end;
    Ord('D'):
    begin
      if (ssCtrl in Shift) and (ssShift in Shift) then
      begin
        ToggleShader(sfDenoise);
        Key := 0;
      end
      else if ssCtrl in Shift then
      begin
        mnuOpenDiscClick(nil);
        Key := 0;
      end
      else if Shift = [] then
      begin
        ToggleDeinterlace;
        Key := 0;
      end;
    end;
    Ord('L'):
    begin
      if ssCtrl in Shift then
      begin
        OnModernPlaylistToggle(nil);
        Key := 0;
      end
      else if Shift = [] then
      begin
        OnModernRepeatClick(nil);
        Key := 0;
      end;
    end;
    Ord('W'):
    begin
      if ssCtrl in Shift then
      begin
        mnuStopClick(nil);
        Key := 0;
      end;
    end;
    Ord('V'):
    begin
      if (ssCtrl in Shift) and (ssShift in Shift) then
      begin
        ToggleVoiceClarifier;
        Key := 0;
      end
      else if Shift = [ssCtrl] then
      begin
        mnuOpenClipboardClick(nil);
        Key := 0;
      end
      else if Shift = [ssAlt] then
      begin
        mnuAddSecondarySubClick(nil);
        Key := 0;
      end
      else if Shift = [] then
      begin
        CycleSubtitleTrack;
        Key := 0;
      end;
    end;
    Ord('N'):
    begin
      if (ssCtrl in Shift) and (ssShift in Shift) then
      begin
        ToggleNightMode;
        Key := 0;
      end
      else if Shift = [ssCtrl] then
      begin
        mnuOpenURLClick(nil);
        Key := 0;
      end
      else if (ssCtrl in Shift) and (ssAlt in Shift) then
      begin
        FSettings.Normalize := not FSettings.Normalize;
        if FSettings.Normalize then
          ShowOSD('Audio Normalization: ON')
        else
          ShowOSD('Audio Normalization: OFF');
        Key := 0;
      end
      else if ssShift in Shift then
      begin
        NextChapter;
        Key := 0;
      end
      else if Shift = [] then
      begin
        mnuNextClick(nil);
        Key := 0;
      end;
    end;
    Ord('P'):
    begin
      if (ssCtrl in Shift) and (ssAlt in Shift) then
      begin
        CycleVideoProfile;
        Key := 0;
      end
      else if (ssCtrl in Shift) and (ssShift in Shift) then
      begin
        ToggleAudioPassthrough;
        Key := 0;
      end
      else if ssShift in Shift then
      begin
        PreviousChapter;
        Key := 0;
      end
      else if Shift = [] then
      begin
        mnuPreviousClick(nil);
        Key := 0;
      end;
    end;
    Ord('O'):
    begin
      if (ssCtrl in Shift) and (ssShift in Shift) then
      begin
        mnuOpenFolderClick(nil);
        Key := 0;
      end
      else if Shift = [ssCtrl] then
      begin
        mnuOpenFileClick(nil);
        Key := 0;
      end;
    end;
    Ord('J'):
    begin
      if ssCtrl in Shift then
      begin
        mnuStatsHUDClick(nil);
        Key := 0;
      end
      else if ssShift in Shift then
      begin
        if (FMediaPlayer <> nil) and Assigned(libvlc_audio_set_delay) then
        begin
          libvlc_audio_set_delay(FMediaPlayer, 0);
          ShowOSD('Audio Delay: 0 ms');
        end;
        Key := 0;
      end
      else if Shift = [] then
      begin
        mnuAudioDelayMinusClick(nil);
        Key := 0;
      end;
    end;
    Ord('K'):
    begin
      if (ssCtrl in Shift) and (ssAlt in Shift) then
      begin
        ToggleKaraokeMode;
        Key := 0;
      end
      else if Shift = [] then
      begin
        mnuAudioDelayPlusClick(nil);
        Key := 0;
      end;
    end;
    Ord('G'):
    begin
      if (ssCtrl in Shift) and (ssAlt in Shift) then
      begin
        GenerateAnimatedGif;
        Key := 0;
      end
      else if (ssCtrl in Shift) and (ssShift in Shift) then
      begin
        ToggleShader(sfFilmGrain);
        Key := 0;
      end
      else if ssShift in Shift then
      begin
        if (FMediaPlayer <> nil) and Assigned(libvlc_video_set_spu_delay) then
        begin
          libvlc_video_set_spu_delay(FMediaPlayer, 0);
          ShowOSD('Sub Delay: 0 ms');
        end;
        Key := 0;
      end
      else if Shift = [] then
      begin
        mnuSubDelayMinusClick(nil);
        Key := 0;
      end;
    end;
    Ord('H'):
    begin
      if (ssCtrl in Shift) and (ssShift in Shift) then
      begin
        ToggleHeadphoneSurround;
        Key := 0;
      end
      else if (ssCtrl in Shift) and (ssAlt in Shift) then
      begin
        ToggleVideoFlipHorizontal;
        Key := 0;
      end
      else if ssCtrl in Shift then
      begin
        mnuMinimalClick(nil);
        Key := 0;
      end
      else if Shift = [] then
      begin
        mnuSubDelayPlusClick(nil);
        Key := 0;
      end;
    end;
    Ord('9'):
    begin
      if Shift = [] then
      begin
        mnuVolDownClick(nil);
        Key := 0;
      end;
    end;
    Ord('0'):
    begin
      if Shift = [] then
      begin
        mnuVolUpClick(nil);
        Key := 0;
      end;
    end;
    VK_F1:
    begin
      mnuAboutClick(nil);
      Key := 0;
    end;
    VK_F4:
    begin
      if Shift = [] then
      begin
        mnuViewPlaylistClick(nil);
        Key := 0;
      end;
    end;
    VK_HOME:
    begin
      if Shift = [] then
      begin
        JumpSeconds(-MaxInt);
        Key := 0;
      end;
    end;
    VK_END:
    begin
      if Shift = [] then
      begin
        mnuNextClick(nil);
        Key := 0;
      end;
    end;
    VK_MEDIA_PLAY_PAUSE:
    begin
      mnuPlayPauseClick(nil);
      Key := 0;
    end;
    VK_MEDIA_STOP:
    begin
      mnuStopClick(nil);
      Key := 0;
    end;
    VK_MEDIA_NEXT_TRACK:
    begin
      mnuNextClick(nil);
      Key := 0;
    end;
    VK_MEDIA_PREV_TRACK:
    begin
      mnuPreviousClick(nil);
      Key := 0;
    end;
    VK_VOLUME_MUTE:
    begin
      mnuMuteClick(nil);
      Key := 0;
    end;
    VK_VOLUME_UP:
    begin
      mnuVolUpClick(nil);
      Key := 0;
    end;
    VK_VOLUME_DOWN:
    begin
      mnuVolDownClick(nil);
      Key := 0;
    end;
  end;
end;

{$I FeaturePackActions.inc}
{$I AudioExtrasActions.inc}
{$I DockThemeActions.inc}
{$I ListenBrainzActions.inc}

initialization
  RegisterClass(TPlayerDockPanel);

end.
