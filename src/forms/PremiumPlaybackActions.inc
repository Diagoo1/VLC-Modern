{ MainForm controller adapters. Services own no VCL controls. }

procedure TFrmMain.InitializePremiumCore;
  procedure Add(Parent:TMenuItem; const Caption:string; Command:Integer);
  begin
    var Item:=TMenuItem.Create(Self); Item.Caption:=Translate(Caption); Item.Tag:=Command;
    Item.OnClick:=PremiumCommandClick; Parent.Add(Item);
  end;
  function Group(Parent:TMenuItem; const Caption:string):TMenuItem;
  begin
    Result:=TMenuItem.Create(Self); Result.Caption:=Translate(Caption); Parent.Add(Result);
  end;
  procedure Separator(Parent:TMenuItem);
  begin
    var Item:=TMenuItem.Create(Self); Item.Caption:='-'; Parent.Add(Item);
  end;
begin
  NewMediaLifetime(FPremiumAlive,FPremiumClose);
  FPlaybackSession:=TPlaybackSession.Create;
  FPlatformPolicy:=DefaultPlatformPlaybackPolicy;
  FPlatformPolicy.MaxHeight:=0;
  try
    var Settings:=TAppSettings.Create(PlayerDataPath('VLCModern.ini'));
    try
      FPlatformPolicy.MaxHeight:=EnsureRange(Settings.ReadInteger('OnlineVideo','MaximumHeight',0),0,2160);
      FPlatformPolicy.MaxFPS:=EnsureRange(Settings.ReadInteger('OnlineVideo','MaximumFPS',30),24,60);
      FPlatformPolicy.AudioOnly:=Settings.ReadBool('OnlineVideo','AudioOnly',False);
    finally Settings.Free; end;
  except
    FPlatformPolicy:=DefaultPlatformPlaybackPolicy;
    FPlatformPolicy.MaxHeight:=0;
  end;
  FLocalNextGeneration:=High(Cardinal);
  FDecoderFallback.Reset;
  // One short top-level entry with themed submenus (owner report: a single
  // 50-item list was too crowded). Command tags are unchanged.
  var Menu:=TMenuItem.Create(Self); Menu.Caption:=Translate('Media library and playback'); mnuTools.Add(Menu);
  var Sub:=Group(Menu,'Online video');
  Add(Sub,'Online video quality...',1000);
  Add(Sub,'Available video formats...',1001);
  Add(Sub,'Online audio only',1002);
  Add(Sub,'Try a lighter online rendition',1041);
  Separator(Sub);
  Add(Sub,'Online video chapters...',1005);
  Add(Sub,'Online video captions...',1006);
  Add(Sub,'Open online playlist...',1003);
  Add(Sub,'Next online playlist page...',1004);
  Separator(Sub);
  Add(Sub,'Save selected online video and audio...',1200);
  Add(Sub,'Cancel platform save',1201);
  Sub:=Group(Menu,'Local library');
  Add(Sub,'Local library...',1010);
  Add(Sub,'Smart playlists...',1048);
  Add(Sub,'Toggle local favorite',1013);
  Add(Sub,'Find next local episode',1014);
  Add(Sub,'Look up this movie or series...',1012);
  Separator(Sub);
  Add(Sub,'Index a local or mapped network folder...',1011);
  Add(Sub,'Index an authorized network folder...',1047);
  Add(Sub,'Refresh an indexed folder...',1046);
  Add(Sub,'Discover network libraries...',1061);
  Add(Sub,'Automatic library updates...',1060);
  Separator(Sub);
  Add(Sub,'Intro / outro for this series...',1049);
  Add(Sub,'Detect episode intros and endings...',1062);
  Sub:=Group(Menu,'Timeshift and recording');
  Add(Sub,'Start local IPTV timeshift',1030);
  Add(Sub,'Start HLS timeshift...',1055);
  Add(Sub,'Timeshift: rewind 30 seconds',1031);
  Add(Sub,'Timeshift: forward 30 seconds',1032);
  Add(Sub,'Timeshift: return to live',1033);
  Add(Sub,'Timeshift status...',1034);
  Separator(Sub);
  Add(Sub,'Recurring IPTV recordings...',1025);
  Add(Sub,'EPG recording rules...',1056);
  Add(Sub,'Background DVR service...',1150);
  Sub:=Group(Menu,'Audio and subtitles');
  Add(Sub,'Matching external audio...',1015);
  Add(Sub,'Dual subtitle timing...',1022);
  Add(Sub,'Continuous audio: gapless / crossfade...',1100);
  Add(Sub,'Save current device audio profile...',1044);
  Sub:=Group(Menu,'Video and decoding');
  Add(Sub,'Previous decoded video frame',1101);
  Add(Sub,'Native HDR / SDR output...',1045);
  Add(Sub,'Retry local file with a compatible decoder',1023);
  Add(Sub,'Test this source hardware decoder...',1102);
  Add(Sub,'Open current file in isolated player...',1103);
  Separator(Sub);
  Add(Sub,'Create a lighter copy...',1020);
  Add(Sub,'Cancel image export',1051);
  Sub:=Group(Menu,'Diagnostics and system');
  Add(Sub,'Playback diagnostics...',1024);
  Add(Sub,'Windows media integration status...',1104);
  Add(Sub,'Recover last session...',1042);
  Separator(Sub);
  Add(Sub,'Storage / portable mode...',1043);
  Add(Sub,'Media service credentials...',1021);
  Add(Sub,'Remote pairing link...',1040);
  Add(Sub,'Optional component versions...',1202);
  Add(mnuVideo,'Seek preview images...',1300);
  InitializeClosureCore;
  InitializeClosurePlayback;
  InitClosureOnline;
end;

procedure TFrmMain.ClosePremiumCore;
begin
  CloseClosureOnline;
  CloseClosurePlayback;
  CloseClosureCore;
  SetMediaForeground(False,False,False);
  if FIPTVFailoverTask<>nil then FIPTVFailoverTask.Cancel;
  FIPTVFailoverTask:=nil; FreeAndNil(FIPTVFailover);
  StopLocalTimeShift;
  FreeAndNil(FMultiviewWindow);
  if Assigned(FPremiumClose) then FPremiumClose();
  if FRecordingSeriesTask<>nil then FRecordingSeriesTask.Cancel;
  FRecordingSeriesTask:=nil;
  if FLocalLibraryTask<>nil then FLocalLibraryTask.Cancel;
  if FLocalScanTask<>nil then FLocalScanTask.Cancel;
  if FSubtitleMergeTask<>nil then FSubtitleMergeTask.Cancel;
  if FLutLoadTask<>nil then FLutLoadTask.Cancel;
  FLutLoadTask:=nil;
  if FLocalLookupTask<>nil then FLocalLookupTask.Cancel;
  if FLocalNextTask<>nil then FLocalNextTask.Cancel;
  FLocalLibraryTask:=nil; FLocalScanTask:=nil; FLocalLookupTask:=nil; FLocalNextTask:=nil; FSubtitleMergeTask:=nil;
  FreeAndNil(FPlaybackSession);
end;

procedure TFrmMain.PremiumCommandClick(Sender:TObject);
begin
  if FClosing or not (Sender is TMenuItem) then Exit;
  try
    case TMenuItem(Sender).Tag of
      1300: ConfigureSeekPreview;
      1000: ConfigurePremiumQuality;
      1001: SelectPlatformFormat;
      1002: begin
        FPlatformPolicy.AudioOnly:=not FPlatformPolicy.AudioOnly;
        TMenuItem(Sender).Checked:=FPlatformPolicy.AudioOnly;
        var Settings:=TAppSettings.Create(PlayerDataPath('VLCModern.ini'));
        try Settings.WriteBool('OnlineVideo','AudioOnly',FPlatformPolicy.AudioOnly); finally Settings.Free; end;
        ShowOSD('Audio-only preference applies to the next online video open.');
      end;
      1003: BrowsePlatformPlaylist(False);
      1004: BrowsePlatformPlaylist(True);
      1005: SelectPlatformChapter;
      1006: SelectPlatformCaption;
      1010: BrowseLocalLibrary;
      1011: ScanLocalLibrary;
      1012: LookupCurrentMedia;
      1013: ToggleLocalFavorite;
      1014: if not QueueLocalNextEpisode then ShowOSD('Open a local episode with a season and episode number first.');
      1015: ChooseMatchingAudio;
      1020: CreateLighterCopy;
      1021: ConfigureMediaServices;
      1022: ConfigureDualSubtitleOffsets;
      1023: if not TryDecoderFallback then ShowOSD('No further compatible decoder attempt is available for this local file.');
      1024: ShowPremiumDiagnostics;
      1025: ShowRecurringRecordingRules;
      1030: StartLocalTimeShift;
      1031: SeekLocalTimeShift(30000,True);
      1032: SeekLocalTimeShift(-30000,True);
      1033: SeekLocalTimeShift(0,False);
      1034: ShowLocalTimeShiftStatus;
      1040: ShowRemotePairing;
      1041: if not TryLighterPlatformPlayback then ShowOSD('No lower compatible rendition is available, or recovery is cooling down.');
      1042: RestoreRecoverySession;
      1043: ShowStorageMode;
      1044: SaveCurrentAudioProfile;
      1045: ConfigureNativeHDR;
      1046: RefreshLocalLibrary;
      1047: IndexNetworkFolder;
      1048: ManageSmartPlaylists;
      1049: ConfigureSeriesSkip;
      1051: if (FMediaExportJob<>nil) and not FMediaExportJob.Finished then
        begin FMediaExportJob.Cancel; ShowOSD('Image export cancellation requested.'); end;
      1055: StartLocalTimeShift(True);
      1056: ShowEPGRecordingRules;
      1060: ConfigureLibraryMonitoring;
      1061: DiscoverNetworkLibrary;
      1062: AnalyzeEpisodeMarkers;
      1100: ConfigurePCMContinuity;
      1101: StepDecodedFrame(False);
      1102: ProbeCurrentDecoder;
      1103: OpenIsolatedPlayback;
      1104: ShowSystemMediaStatus;
      1150: ShowIPTVDVRService;
      1200: SaveCurrentPlatformCopy;
      1201: CancelPlatformCopy;
      1202: ManageOptionalRuntimes;
    end;
  except on E:Exception do ShowOSD('Media action: '+RedactIPTVDiagnostic(E.Message)); end;
end;

function TFrmMain.CurrentPlatformPolicy(const SourceURL:string):TPlatformPlaybackPolicy;
begin
  var URL:=SourceURL; if URL='' then URL:=FPlatformMedia.OriginalURL;
  Result:=FPlatformOverride.ForMedia(URL,FPlatformPolicy);
  if Result.MaxHeight=0 then
    // Conservative source cap. This does not claim a detected hardware codec.
    Result.MaxHeight:=Min(Cardinal(1080),SuggestedOnlineHeight(ReadPlaybackDeviceProfile));
  Result.AllowSeparate:=Assigned(libvlc_media_slaves_add);
  if FSettings.SubtitleLanguage<>'' then Result.CaptionLanguages:=FSettings.SubtitleLanguage;
  if Result.CaptionLanguages='' then Result.CaptionLanguages:='ar,en';
end;

procedure TFrmMain.ConfigurePremiumQuality;
const Heights:array[0..5] of Integer=(0,480,720,1080,1440,2160);
begin
  var Choice:=PlayerChooseSubtitle(['Auto (resource-aware, up to 1080p)','480p','720p','1080p','1440p','2160p / 4K'],
    'Maximum online source resolution');
  if Choice<0 then Exit;
  FPlatformPolicy.MaxHeight:=Heights[Choice]; FPlatformPolicy.FormatID:=''; FPlatformOverride.Clear;
  var FPSChoice:=PlayerChooseSubtitle(['Up to 30 FPS (lighter)','Up to 60 FPS'], 'Online frame rate');
  if FPSChoice=1 then FPlatformPolicy.MaxFPS:=60 else FPlatformPolicy.MaxFPS:=30;
  var Settings:=TAppSettings.Create(PlayerDataPath('VLCModern.ini'));
  try
    Settings.WriteInteger('OnlineVideo','MaximumHeight',FPlatformPolicy.MaxHeight);
    Settings.WriteInteger('OnlineVideo','MaximumFPS',FPlatformPolicy.MaxFPS);
  finally Settings.Free; end;
  ShowOSD('Source quality saved. Reopen the online video to apply it. Local files keep their encoded resolution.');
end;

{$IFDEF QA_HOOK}
var QAPlatformProxied: Boolean = False;
{$ENDIF}

procedure TFrmMain.PlayResolvedPlatform(const Media:TPlatformResolvedMedia);
begin
  if FClosing or (Media.URL='') then Exit;
  {$IFDEF QA_HOOK}
  // QA builds only: route the FIRST resolved stream through a local proxy that
  // later refuses it, to exercise expired-link renewal during a live session.
  var QAProxy:=GetEnvironmentVariable('VLCQA_PLATFORM_PROXY');
  if (QAProxy<>'') and not QAPlatformProxied then
  begin
    QAPlatformProxied:=True;
    var Proxied:=Media;
    Proxied.URL:=QAProxy+TNetEncoding.URL.Encode(Media.URL);
    if Media.AudioURL<>'' then Proxied.AudioURL:=QAProxy+TNetEncoding.URL.Encode(Media.AudioURL);
    PlayResolvedPlatform(Proxied);
    Exit;
  end;
  {$ENDIF}
  // Opt-in diagnostics (VLCM_PLATFORM_TRACE=<file>): rendition choice only, never URLs.
  var TraceFile:=GetEnvironmentVariable('VLCM_PLATFORM_TRACE');
  if TraceFile<>'' then
    try
      TFile.AppendAllText(TraceFile,Format('%s play format=%s proto=%s ext=%s h=%d fps=%d audio_proto=%s audio_ext=%s live=%s'+sLineBreak,
        [FormatDateTime('hh:nn:ss.zzz',Now),Media.FormatID,Media.Protocol,Media.Extension,Media.Height,Media.FPS,
         Media.AudioProtocol,Media.AudioExtension,BoolToStr(Media.IsLive,True)]),TEncoding.UTF8);
    except end;
  var Options:=TStringList.Create;
  try
    if Media.UserAgent<>'' then Options.Add(':http-user-agent='+Media.UserAgent);
    if Media.Referrer<>'' then Options.Add(':http-referrer='+Media.Referrer);
    FPreparedPlatformMedia:=Media; FPreparedPlatformValid:=True;
    try PlayFile(Media.URL,Options,Media.OriginalURL,False,Media.Title);
    finally FPreparedPlatformValid:=False; FPreparedPlatformMedia:=Default(TPlatformResolvedMedia); end;
    if FCurrentFile<>Media.URL then Exit;
    if Media.CanSaveDirectMP4 then
    begin FOnlineVideoURL:=Media.URL; FOnlineVideoAgent:=Media.UserAgent; FOnlineVideoTitle:=Media.Title; end;
    if Media.IsSeekable and not Media.IsLive then
    begin
      if (FPlatformRestoreMS>0) and (FPlatformRestoreURL=Media.OriginalURL) then FPendingResume:=FPlatformRestoreMS
      else if FSettings.SaveHistory and (FSettings.ResumeMode<>2) then
      begin
        var Saved:TFilePlaybackState;
        if ResumeStore.LoadState('platform:'+Media.StableID,Saved) and (Saved.Position>15000) then
          if FSettings.ResumeMode=0 then FPendingResume:=Saved.Position else FPendingResume:=-Saved.Position;
      end;
    end;
    FPlatformRestoreMS:=0; FPlatformRestoreURL:='';
    FPlatformRenewing:=False;
  finally Options.Free; end;
end;

procedure TFrmMain.SelectPlatformFormat;
begin
  if (FPlatformMedia.OriginalURL='') or (Length(FPlatformMedia.Formats)=0) then
  begin ShowOSD('Open an online video first to inspect its actual formats.'); Exit; end;
  var Ticket:=FPlatformRequest;
  var Media:=FPlatformMedia;
  var Labels:TArray<string>; var Indices:TArray<Integer>;
  // One clean entry per resolution/frame-rate/dynamic-range, best bitrate
  // wins, tallest first, with the active rendition marked.
  var Best:=TDictionary<string,Integer>.Create;
  try
    for var I:=0 to High(Media.Formats) do
    begin
      var F:=Media.Formats[I];
      if F.HasDRM or not F.HasVideo or (F.Height<=0) or (F.Height>2160) then Continue;
      var Key:=Format('%d|%d|%s',[F.Height,F.FPS,F.DynamicRange]);
      var Old:Integer;
      if not Best.TryGetValue(Key,Old) then Best.Add(Key,I)
      else
      begin
        // Same height/fps: a direct (DASH) rendition beats high-fps HLS (G069),
        // otherwise the higher bitrate wins; the playing rendition always shows.
        var OldHLS:=PlatformHLSHighFPS(Media.Formats[Old]); var NewHLS:=PlatformHLSHighFPS(F);
        if (Media.Formats[Old].FormatID<>Media.FormatID) and ((F.FormatID=Media.FormatID) or
          (OldHLS and not NewHLS) or ((OldHLS=NewHLS) and (Media.Formats[Old].BitrateKbps<F.BitrateKbps))) then
          Best.AddOrSetValue(Key,I);
      end;
    end;
    var Order:=TList<Integer>.Create;
    try
      for var Pair in Best do Order.Add(Pair.Value);
      Order.Sort(System.Generics.Defaults.TComparer<Integer>.Construct(function(const L,R:Integer):Integer
        begin
          Result:=Media.Formats[R].Height-Media.Formats[L].Height;
          if Result=0 then Result:=Media.Formats[R].FPS-Media.Formats[L].FPS;
        end));
      for var I in Order do
      begin
        var F:=Media.Formats[I];
        var Line:=Format('%dp',[F.Height]);
        if F.FPS>30 then Line:=Line+Format(' %d',[F.FPS]);
        if (F.DynamicRange<>'') and not SameText(F.DynamicRange,'SDR') then Line:=Line+'  '+UpperCase(F.DynamicRange);
        if F.Height>=2160 then Line:=Line+'  4K' else if F.Height>=1440 then Line:=Line+'  2K'
        else if F.Height>=1080 then Line:=Line+'  HD';
        if F.VideoCodec<>'' then Line:=Line+'   |   '+UpperCase(Copy(F.VideoCodec,1,Pos('.',F.VideoCodec+'.')-1));
        if F.FormatID=Media.FormatID then Line:='>  '+Line+'   (playing)';
        Labels:=Labels+[Line]; Indices:=Indices+[I];
      end;
    finally Order.Free; end;
  finally Best.Free; end;
  var Pick:=PlayerChooseSubtitle(Labels,'Video quality');
  if (Pick<0) or (Ticket<>FPlatformRequest) or (FMediaPlayer=nil) then Exit;
  var Selected:=Media.Formats[Indices[Pick]];
  if not FPlatformOverride.SelectFormat(Media.OriginalURL,Selected) then
  begin ShowOSD('This rendition is not selectable.'); Exit; end;
  FPlatformRestoreMS:=Max(Int64(0),libvlc_media_player_get_time(FMediaPlayer));
  FPlatformRestoreURL:=Media.OriginalURL;
  FPlatformRestorePause:=libvlc_media_player_get_state(FMediaPlayer)=libvlc_Paused;
  PlayFile(Media.OriginalURL);
end;

function TFrmMain.TryRenewPlatform:Boolean;
begin
  Result:=False;
  if FClosing or FPlatformRenewing or FPlatformRenewUsed or
    (FPlatformMedia.OriginalURL='') or (FPlatformMedia.StableID='') then Exit;
  if not FPlaybackSession.TryRenew(FPlaybackSession.Ticket) then Exit;
  FPlatformRenewUsed:=True; FPlatformRenewing:=True;
  var Request:=FPlatformRequest; var Previous:=FPlatformMedia; var Alive: TFunc<Boolean> := FPremiumAlive;
  FPlatformRestoreMS:=Max(Int64(0),libvlc_media_player_get_time(FMediaPlayer));
  // After an early end-of-stream LibVLC no longer reports the position.
  if FPlatformRestoreMS<=0 then FPlatformRestoreMS:=FPlatformLastMS;
  FPlatformRestoreURL:=Previous.OriginalURL;
  ShowOSD('Refreshing this online video link...');
  TYtDlpResolver.RefreshPlaybackAsync(Previous,CurrentPlatformPolicy,
    procedure(const Media:TPlatformResolvedMedia; const ErrorText:string; Success:Boolean)
    begin
      if not Alive() or (Request<>FPlatformRequest) then Exit;
      FPlatformRenewing:=False;
      if Success then PlayResolvedPlatform(Media)
      else begin FPlaybackSession.Fail(FPlaybackSession.Ticket,'platform_refresh_failed'); ShowOSD(ErrorText); end;
    end);
  Result:=True;
end;

function IsPlatformPlaylistURL(const URL:string):Boolean;
// A pure playlist page (youtube.com/playlist?list=...). A watch link that only
// carries list= is a single video and keeps playing as one.
begin
  Result:=False;
  try
    var U:=TURI.Create(URL); var Host:=LowerCase(U.Host);
    if not ((Host='youtube.com') or Host.EndsWith('.youtube.com')) then Exit;
    Result:=SameText(U.Path,'/playlist') and (U.ParameterByName['list']<>'');
  except Result:=False; end;
end;

procedure TFrmMain.BrowsePlatformPlaylist(NextPage:Boolean; const GivenURL:string);
begin
  if FPlatformRenewing or (FPlaybackSession.Phase in [ppResolving,ppRecovering]) then
  begin ShowOSD('Wait for the current online video to finish opening.'); Exit; end;
  var URL:=FPlatformPlaylistURL;
  if not NextPage then
  begin
    URL:=GivenURL;
    if (URL='') and not PlayerInput('Online playlist','Playlist URL:',URL,True) then Exit;
    FPlatformPlaylistNext:=1;
  end;
  if (URL='') or (NextPage and (FPlatformPlaylistNext<=0)) then
  begin ShowOSD('There is no next playlist page.'); Exit; end;
  if FPlatformRenewing or (FPlaybackSession.Phase in [ppResolving,ppRecovering]) then Exit;
  FPlatformPlaylistURL:=URL;
  var Request:=FPlatformRequest; var Alive: TFunc<Boolean> := FPremiumAlive;
  TYtDlpResolver.PlaylistPageAsync(URL,FPlatformPlaylistNext,50,
    procedure(const Page:TPlatformPlaylistPage; const ErrorText:string; Success:Boolean)
    begin
      if not Alive() or (Request<>FPlatformRequest) then Exit;
      if not Success then begin ShowOSD(ErrorText); Exit; end;
      FPlatformPlaylistNext:=Page.NextIndex;
      if not Page.HasMore then FPlatformPlaylistNext:=0;
      if Length(Page.Entries)=0 then begin ShowOSD('This playlist has no playable entries.'); Exit; end;
      var Labels:TArray<string>:=[Format(Translate('Play all (%d videos)'),[Length(Page.Entries)])];
      for var Item in Page.Entries do
        if Trim(Item.Title)<>'' then Labels:=Labels+[IntToStr(Item.Index)+'  '+Item.Title]
        else Labels:=Labels+[IntToStr(Item.Index)+'  '+Translate('(title unavailable)')];
      var Selected:=PlayerChooseSubtitle(Labels,'Online playlist (up to 50 entries per page)');
      if (Selected<0) or (Request<>FPlatformRequest) then Exit;
      if Selected>0 then begin PlayFile(Page.Entries[Selected-1].URL); Exit; end;
      // Play all: queue the whole page; the next item is resolved in the background.
      var First:=FPlaylistPaths.Count;
      for var Item in Page.Entries do
      begin
        FPlaylistPaths.Add(Item.URL);
        if Trim(Item.Title)<>'' then lstPlaylist.Items.Add(Item.Title) else lstPlaylist.Items.Add(Item.URL);
      end;
      if Page.HasMore then ShowOSD(Translate('Playlist page added. Use Online > Next playlist page for more.'));
      PlayMediaAtIndex(First);
    end);
end;

procedure TFrmMain.SelectPlatformChapter;
begin
  if (FPlatformMedia.OriginalURL='') or FPlatformMedia.IsLive then Exit;
  var Request:=FPlatformRequest; var Chapters:=FPlatformMedia.Chapters;
  var Labels:TArray<string>;
  for var C in Chapters do Labels:=Labels+[FormatTime(C.StartMS)+'  '+C.Title];
  if Length(Labels)=0 then begin ShowOSD('This source did not publish chapters.'); Exit; end;
  var Selected:=PlayerChooseSubtitle(Labels,'Video chapters');
  if (Selected>=0) and (Request=FPlatformRequest) then SeekTo(Chapters[Selected].StartMS);
end;

procedure TFrmMain.SelectPlatformCaption;
begin
  if FPlatformRenewing or (FPlaybackSession.Phase in [ppResolving,ppRecovering]) then Exit;
  var Media:=FPlatformMedia;
  if Length(Media.Captions)=0 then begin ShowOSD('No supported captions were published for the configured languages.'); Exit; end;
  var Request:=FPlatformRequest; var Labels:TArray<string>; var Alive: TFunc<Boolean> := FPremiumAlive;
  for var C in Media.Captions do Labels:=Labels+[C.Language+'  '+C.Name];
  var Selected:=PlayerChooseSubtitle(Labels,'Online captions');
  if (Selected<0) or (Request<>FPlatformRequest) then Exit;
  TYtDlpResolver.DownloadCaptionAsync(Media,Selected,
    procedure(const Path,ErrorText:string; Success:Boolean)
    begin
      if not Alive() or (Request<>FPlatformRequest) then
      begin if Path<>'' then System.SysUtils.DeleteFile(Path); Exit; end;
      if not Success then begin ShowOSD(ErrorText); Exit; end;
      FGeneratedSubtitles.Add(Path);
      LoadSubtitleFile(Path);
    end);
end;

function TFrmMain.CurrentVideoInfo:TVideoPlaybackInfo;
begin
  Result:=Default(TVideoPlaybackInfo);
  if FMediaPlayer=nil then Exit;
  libvlc_video_get_size(FMediaPlayer,0,@Result.Width,@Result.Height);
  if Assigned(libvlc_media_player_get_fps) then
  begin
    var FPS:=libvlc_media_player_get_fps(FMediaPlayer);
    if not IsNan(FPS) and not IsInfinite(FPS) and (FPS>0) and (FPS<1000) then
    begin Result.FPSNumerator:=Round(FPS*1000); Result.FPSDenominator:=1000; end;
  end;
  Result.Signal:=vsUnknown;
  if FEffectsSDRConfirmed then begin Result.Signal:=vsSDR; Result.BitDepth:=8; end;
end;

function TFrmMain.PermitVideoEffects:Boolean;
begin
  if PlayerSafeMode or (FSettings.NativeHDRMode=1) then Exit(False);
  Result:=False;
  var Request:=FPlatformRequest;
  var Info:=CurrentVideoInfo;
  if (Info.Width=0) or (Info.Height=0) then begin ShowOSD('Start video playback before enabling effects.'); Exit; end;
  if not FEffectsSDRConfirmed then
  begin
    // LibVLC3 does not expose complete input color metadata through our ABI.
    // An explicit per-media SDR choice is preferable to silently losing HDR.
    if not PlayerConfirm('SDR image effects',
      'These optional effects use 8-bit SDR frames. Confirm this video is SDR. HDR and high-resolution video keep native output.') then Exit;
    if Request<>FPlatformRequest then Exit;
    FEffectsSDRConfirmed:=True;
    Info.Signal:=vsSDR; Info.BitDepth:=8;
  end;
  var Reason:string;
  Result:=EffectsEligibility(Info,ReadPlaybackDeviceProfile,Reason);
  if not Result then ShowOSD(Reason);
end;

function TFrmMain.TryDecoderFallback:Boolean;
begin
  Result:=False;
  if FClosing or (FMediaPlayer=nil) or (FCurrentFile='') or
    FCurrentFile.Contains('://') or (FActiveIPTVPolicy.Scope<>'') or not FileExists(FCurrentFile) then Exit;
  var Preferred:=PreferredDecoderOption(FSettings.Hardware,ReadPlaybackDeviceProfile);
  var Next:string;
  if FDecoderFallback.Attempts=0 then FDecoderFallback.Next(Preferred,Next);
  if not FDecoderFallback.Next(Preferred,Next) then Exit;
  FDecoderOverride:=Next;
  var Source:=FCurrentFile; var Time:=Max(Int64(0),libvlc_media_player_get_time(FMediaPlayer));
  FDecoderRetryOpening:=True;
  try PlayFile(Source); finally FDecoderRetryOpening:=False; end;
  if (Time>0) and (FCurrentFile=Source) then FPendingResume:=Time;
  ShowOSD('Trying decoder compatibility mode: '+Next);
  Result:=True;
end;

procedure TFrmMain.PremiumPlaybackTick(State:libvlc_state_t);
begin
  if (FPlaybackSession=nil) or FClosing then Exit;
  var PollTicket:=FPlatformRequest;
  PollAudioRouting(State);
  if PollTicket<>FPlatformRequest then Exit;
  PollPlaybackPerformance(State);
  if PollTicket<>FPlatformRequest then Exit;
  if GetTickCount64>=FPremiumRemoteAt then
  begin FPremiumRemoteAt:=GetTickCount64+1000; UpdatePremiumRemote; end;
  if Assigned(FGPUShader) and FGPUShaderActive then
  begin
    var Reason:string;
    if FGPUShader.ConsumeNativeFallback(Reason) then
    begin DisableGPUShaderPipeline(True); ShowOSD('Native output restored: '+Reason); end;
  end;
  if FDeferredPause and (State=libvlc_Playing) and (FPendingResume=0) then
  begin FDeferredPause:=False;libvlc_media_player_set_pause(FMediaPlayer,1);end;
  var Phase:=ppIdle;
  case State of
    libvlc_Opening: Phase:=ppOpening;
    libvlc_Buffering: Phase:=ppBuffering;
    libvlc_Playing: Phase:=ppPlaying;
    libvlc_Paused: Phase:=ppPaused;
    libvlc_Ended: Phase:=ppEnded;
    libvlc_Error: Phase:=ppFailed;
  end;
  if Phase<>ppIdle then FPlaybackSession.Observe(FPlaybackSession.Ticket,Phase);
  if (FPlatformMedia.OriginalURL<>'') and (State in [libvlc_Playing,libvlc_Paused]) then
  begin
    if FPlaybackSession.ClaimConfirmedHistory(FPlaybackSession.Ticket) then AddRecentMedia(FPlatformMedia.OriginalURL);
    if FPlatformRestorePause and (FPendingResume=0) then
    begin FPlatformRestorePause:=False; libvlc_media_player_set_pause(FMediaPlayer,1); end;
  end;
  if (State in [libvlc_Playing,libvlc_Paused]) and (GetTickCount64>=FPremiumStateAt) then
  begin FPremiumStateAt:=GetTickCount64+15000; SavePremiumPlaybackState; end;
end;

procedure TFrmMain.SavePremiumPlaybackState;
begin
  if (FPCMContinuity<>nil) or not FSettings.SaveHistory or (FMediaPlayer=nil) or not FPlaybackStarted or
    (FPendingResume<>0) or (FPendingSeek>=0) then Exit;
  var Position:=libvlc_media_player_get_time(FMediaPlayer);
  var Duration:=libvlc_media_player_get_length(FMediaPlayer);
  if (Position<0) or (Duration<=0) then Exit;
  // Persist only a user-reopenable local/platform source, never a temporary
  // provider stream URL. The envelope is encrypted and written off VCL.
  if (FActiveIPTVPolicy.Scope='') then
  begin
    var Recovery:=Default(TRecoverySession);
    Recovery.Source:=FCurrentFile;
    if FPlatformMedia.OriginalURL<>'' then Recovery.Source:=FPlatformMedia.OriginalURL
    else if Recovery.Source.Contains('://') then Recovery.Source:='';
    Recovery.PositionMS:=Position;
    Recovery.Paused:=libvlc_media_player_get_state(FMediaPlayer)=libvlc_Paused;
    if Recovery.Source<>'' then ScheduleIPTVTask('premium:session-save',tpBackground,
      procedure(const Cancel:IIPTVCancelToken)
      begin if not Cancel.Cancelled then WriteRecoverySession(Recovery); end);
  end;
  if (FPlatformMedia.StableID<>'') and not FPlatformMedia.IsLive then
  begin
    var State:=Default(TFilePlaybackState);
    State.Position:=Position; State.AudioTrack:=libvlc_audio_get_track(FMediaPlayer);
    State.SubtitleTrack:=libvlc_video_get_spu(FMediaPlayer);
    State.Volume:=libvlc_audio_get_volume(FMediaPlayer); State.LastPlayed:=Now;
    if Position>=Duration-5000 then ResumeStore.DeleteState('platform:'+FPlatformMedia.StableID)
    else ResumeStore.SaveState('platform:'+FPlatformMedia.StableID,State);
  end
  else if (FCurrentFile<>'') and not FCurrentFile.Contains('://') then
  begin
    var Path:=FCurrentFile; var ExpectedKey:=FLocalPlaybackKey;
    if ExpectedKey='' then Exit; // remote identity preflight has not completed
    // A local file need not be indexed. Saving playback never creates a scan.
    if not FileExists(PlayerDataPath('library'+PathDelim+'local-media.sqlite')) then Exit;
    ScheduleIPTVTask('',tpBackground,
      procedure(const Cancel:IIPTVCancelToken)
      begin
        if Cancel.Cancelled then Exit;
        var LocalCatalog:=TLocalMediaLibrary.Create(function:Boolean begin Result:=Cancel.Cancelled; end);
        try LocalCatalog.RecordPlayback(Path,Position,Duration,ExpectedKey); finally LocalCatalog.Free; end;
      end);
  end;
end;

procedure TFrmMain.ShowPremiumDiagnostics;
begin
  var Device:=ReadPlaybackDeviceProfile; var Video:=CurrentVideoInfo;
  var Text:=Format('Windows %d.%d | CPU threads: %d | RAM: %d MiB'#13#10+
    'VLC: %s'#13#10'Video: %dx%d, %.3f FPS'#13#10+
    'Decoder preference: %s (actual decoder is not confirmed by this label)'#13#10,
    [Device.OSMajor,Device.OSMinor,Device.LogicalProcessors,Device.PhysicalMemoryMB,
     LibVLCLoadedVersion,Video.Width,Video.Height,Video.FrameRate,
     PreferredDecoderOption(FSettings.Hardware,Device)]);
  if FPlatformMedia.OriginalURL<>'' then
    Text:=Text+Format('Online rendition: %dp %d FPS; separate audio: %s'#13#10,
      [FPlatformMedia.Height,FPlatformMedia.FPS,BoolToStr(FPlatformMedia.AudioURL<>'',True)]);
  if FCurrentMedia<>nil then
  begin
    var Stats:=Default(TLibVLCMediaStats);
    if libvlc_media_get_stats(FCurrentMedia,@Stats)<>0 then
      Text:=Text+Format('Displayed: %d | Lost: %d | Input: %.2f Mbps',
        [Stats.DisplayedPictures,Stats.LostPictures,Stats.InputBitrate*8.0]);
  end;
  PlayerMessage(Text);
end;


procedure TFrmMain.UpdatePremiumRemote;
begin
  if (FWebRemote=nil) or not FWebRemote.Running then Exit;
  var Title:='VLC Modern (Idle)';var State:='Stopped';
  var Position,Duration:Int64;Position:=0;Duration:=0;
  var Volume:=100;var Muted:=False;
  if FCurrentFile<>'' then
  begin
    if FCurrentFile.Contains('://') then
    begin
      Title:='Network media';
      if (FPlaybackSession<>nil) and (FPlaybackSession.Media.Title<>'') and
        not FPlaybackSession.Media.Title.Contains('://') then Title:=FPlaybackSession.Media.Title;
    end
    else Title:=ExtractFileName(FCurrentFile);
  end;
  if FMediaPlayer<>nil then
  begin
    case libvlc_media_player_get_state(FMediaPlayer) of
      libvlc_Playing:State:='Playing';libvlc_Paused:State:='Paused';
      libvlc_Opening,libvlc_Buffering:State:='Buffering';
      libvlc_Error:State:='Error';
    end;
    Position:=Max(Int64(0),libvlc_media_player_get_time(FMediaPlayer));
    Duration:=Max(Int64(0),libvlc_media_player_get_length(FMediaPlayer));
    Volume:=EnsureRange(libvlc_audio_get_volume(FMediaPlayer),0,200);
    Muted:=libvlc_audio_get_mute(FMediaPlayer)=1;
  end;
  FWebRemote.UpdateStatus(Title,State,Position,Duration,Volume,Muted);
end;

procedure TFrmMain.ShowRemotePairing;
begin
  if (FWebRemote=nil) or not FWebRemote.Running then
  begin ShowOSD('Enable Web remote from Tools first.');Exit;end;
  var Link:=FWebRemote.PairingURL;
  PlayerInput('Web remote pairing',
    'Open or copy this private pairing link. Anyone holding it can control this session. Stopping the remote invalidates it.',Link);
end;
