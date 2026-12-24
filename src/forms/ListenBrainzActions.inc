{ ListenBrainz: send what is listened to (local audio files with artist+title tags).
  Off by default: Preferences > Network and TV > "Music on ListenBrainz" ([Audio] ListenBrainzEnabled)
  shows the Audio > ListenBrainz menu; nothing is sent while it is off.
  Included by MainForm.pas. Settings: [Audio] ListenBrainz (0/1),
  ListenBrainzToken (DPAPI-protected, bound to this Windows account). }

procedure TFrmMain.InstallListenBrainz;
begin
  if Assigned(mnuAudio) then
  begin
    var Sub := NewFeatureItem(Self, 'ListenBrainz', 0, nil);
    FLBMenu := Sub;
    Sub.Add(NewFeatureItem(Self, 'Connect ListenBrainz Account...', 0, FeatureLBConnectClick));
    FLBItem := NewFeatureItem(Self, 'Send What I Listen To', 0, FeatureLBToggleClick);
    Sub.Add(FLBItem);
    FLBDisconnectItem := NewFeatureItem(Self, 'Disconnect ListenBrainz', 0, FeatureLBDisconnectClick);
    Sub.Add(FLBDisconnectItem);
    mnuAudio.Add(Sub);
  end;
  var Store := FeatureStore;
  try
    FLBWanted := Store.ReadInteger('Audio', 'ListenBrainz', 0) = 1;
    FLBTokenStored := Store.ReadString('Audio', 'ListenBrainzToken', '');
  finally Store.Free; end;
  ApplyListenBrainz;
end;

function ListenBrainzFeatureEnabled: Boolean;
begin
  var Store := FeatureStore;
  try Result := Store.ReadBool('Audio', 'ListenBrainzEnabled', False);
  finally Store.Free; end;
end;

function TFrmMain.ListenBrainzToken: string;
begin
  Result := '';
  if FLBTokenStored = '' then Exit;
  try Result := UnprotectIPTVSecret(FLBTokenStored);
  except Result := ''; end; // another Windows account / copied portable folder
end;

procedure TFrmMain.ApplyListenBrainz;
begin
  var Enabled := ListenBrainzFeatureEnabled;
  if Assigned(FLBMenu) then FLBMenu.Visible := Enabled;
  var Token := '';
  if Enabled and FLBWanted then Token := ListenBrainzToken;
  if Token = '' then FreeAndNil(FLB)
  else
  begin
    if FLB = nil then FLB := TListenBrainz.Create(PlayerDataPath('listenbrainz_queue.jsonl'));
    FLB.SetToken(Token);
  end;
  FLBWarned := False;
  if Assigned(FLBItem) then
  begin
    FLBItem.Checked := FLB <> nil;
    FLBItem.Enabled := FLBTokenStored <> '';
  end;
  if Assigned(FLBDisconnectItem) then FLBDisconnectItem.Enabled := FLBTokenStored <> '';
end;

procedure TFrmMain.SaveListenBrainzSettings;
begin
  var Store := FeatureStore;
  try
    Store.WriteInteger('Audio', 'ListenBrainz', Ord(FLBWanted));
    if FLBTokenStored = '' then Store.DeleteKey('Audio', 'ListenBrainzToken')
    else Store.WriteString('Audio', 'ListenBrainzToken', FLBTokenStored);
    Store.UpdateFile;
  finally Store.Free; end;
end;

procedure TFrmMain.FeatureLBConnectClick(Sender: TObject);
begin
  var Token := '';
  if not PlayerInput(Translate('Connect ListenBrainz Account...'),
    Translate('Paste your user token from listenbrainz.org > Settings. It is stored encrypted for this Windows account.'),
    Token, True, True) then Exit;
  Token := Trim(Token);
  if Token = '' then Exit;
  ShowOSD('Checking the ListenBrainz token...');
  var Alive: TFunc<Boolean> := FPremiumAlive;
  TThread.CreateAnonymousThread(procedure
    begin
      var Name := ''; var Failed := False;
      try Name := ValidateListenBrainzToken(Token);
      except Failed := True; end;
      TThread.Queue(nil, procedure
        begin
          if not Alive() or FClosing then Exit;
          if Failed then ShowOSD('ListenBrainz could not be reached. Check the internet connection.')
          else if Name = '' then ShowOSD('ListenBrainz did not accept this token.')
          else
          begin
            FLBTokenStored := ProtectIPTVSecret(Token);
            FLBWanted := True;
            SaveListenBrainzSettings;
            ApplyListenBrainz;
            ShowOSD(Format(Translate('ListenBrainz connected: %s'), [Name]));
          end;
        end);
    end).Start;
end;

procedure TFrmMain.FeatureLBToggleClick(Sender: TObject);
begin
  if FLBTokenStored = '' then begin FeatureLBConnectClick(nil); Exit; end;
  FLBWanted := not FLBWanted;
  SaveListenBrainzSettings;
  ApplyListenBrainz;
end;

procedure TFrmMain.FeatureLBDisconnectClick(Sender: TObject);
begin
  FLBTokenStored := '';
  FLBWanted := False;
  SaveListenBrainzSettings;
  ApplyListenBrainz;
  ShowOSD('ListenBrainz disconnected.');
end;

procedure TFrmMain.ListenBrainzTick;
begin
  if FLB = nil then Exit;
  var NowTick := GetTickCount64;
  if FCurrentFile <> FLBFile then
  begin
    FLBFile := FCurrentFile;
    FLBPlayed := 0; FLBDone := False; FLBNowSent := False; FLBStart := 0;
    FLBLastTick := NowTick;
  end;
  var Delta := NowTick - FLBLastTick;
  FLBLastTick := NowTick;
  if (FMediaPlayer = nil) or (FCurrentMedia = nil) or not FIsAudioOnly or
    FCurrentFile.Contains('://') then Exit;
  if libvlc_media_player_get_state(FMediaPlayer) <> libvlc_Playing then Exit;
  if FLBStart = 0 then FLBStart := UnixNow;
  if Delta < 2000 then Inc(FLBPlayed, Delta);
  // Same file looping: a new listen starts when playback jumps back near the start.
  if FLBDone and (libvlc_media_player_get_time(FMediaPlayer) < 2000) and (FLBPlayed > 10000) then
  begin
    FLBPlayed := 0; FLBDone := False; FLBNowSent := False; FLBStart := UnixNow;
  end;
  if FLBDone and FLBNowSent then Exit;
  var Info: TListenInfo;
  Info.Artist := Trim(LibVLCMetadataText(FCurrentMedia, Ord(libvlc_meta_Artist)));
  if Info.Artist = '' then Exit; // ListenBrainz needs an artist; untagged files are skipped
  Info.Title := Trim(LibVLCMetadataText(FCurrentMedia, Ord(libvlc_meta_Title)));
  if Info.Title = '' then Info.Title := ChangeFileExt(ExtractFileName(FCurrentFile), '');
  Info.Release := Trim(LibVLCMetadataText(FCurrentMedia, Ord(libvlc_meta_Album)));
  Info.DurationMs := Max(Int64(0), libvlc_media_player_get_length(FMediaPlayer));
  Info.ListenedAt := FLBStart;
  if not FLBNowSent and (FLBPlayed >= 3000) then
  begin
    FLBNowSent := True;
    FLB.NowPlaying(Info);
  end;
  if not FLBDone and ListenQualifies(FLBPlayed, Info.DurationMs) then
  begin
    FLBDone := True;
    FLB.Submit(Info);
  end;
  if not FLBWarned and (FLB.Status = lbsBadToken) then
  begin
    FLBWarned := True;
    ShowOSD('ListenBrainz rejected the saved token. Connect the account again from Audio > ListenBrainz.');
  end;
end;
