// Optional runtime work uses the bounded shared task pool. Long downloads own a
// separate joined worker and publish state snapshots, never form callbacks.
procedure TFrmMain.InitClosureOnline;
begin
  FClosureRuntimeTask:=nil;FClosureRuntimeBusy:=False;FClosureRuntimeGeneration:=0;
  FClosureDownload:=nil;FClosureDownloadLastStatus:='';FClosureDownloadLastTick:=0;
  var Alive: TFunc<Boolean> := FPremiumAlive;
  SetRuntimeComponentsManager(procedure
    begin if Alive() and not FClosing then ManageOptionalRuntimes;end);
end;

procedure TFrmMain.CloseClosureOnline;
begin
  SetRuntimeComponentsManager(nil);
  Inc(FPlaybackRuntimeGeneration);
  if FPlaybackRuntimeTask<>nil then FPlaybackRuntimeTask.Cancel;
  FPlaybackRuntimeTask:=nil;FPlaybackRuntimePending:=False;
  FPlaybackDeferredOpen:=nil;FPlaybackStartupReady:=False;
  Inc(FClosureRuntimeGeneration);
  if FClosureRuntimeTask<>nil then FClosureRuntimeTask.Cancel;
  FClosureRuntimeTask:=nil;FClosureRuntimeBusy:=False;
  if FClosureDownload<>nil then FClosureDownload.Cancel;
  // The download manager retains ownership until its worker and child Job end.
  FClosureDownload:=nil;
end;

procedure TFrmMain.PollClosureOnline;
begin
  if FClosureDownload=nil then Exit;
  var Status:=FClosureDownload.Snapshot;
  if Status.Finished and FClosureDownload.WaitFor(0) then
  begin
    FClosureDownload:=nil;FClosureDownloadLastStatus:='';
    if Status.Success then ShowOSD('The selected video and its audio were saved successfully.')
    else ShowOSD(Status.ErrorText);
    Exit;
  end;
  if GetTickCount64-FClosureDownloadLastTick<1500 then Exit;
  FClosureDownloadLastTick:=GetTickCount64;
  var Text:=Status.Phase;
  if Status.Percent>=0 then Text:=Text+' '+IntToStr(Status.Percent)+'%';
  if Text<>FClosureDownloadLastStatus then
  begin FClosureDownloadLastStatus:=Text;ShowOSD(Text);end;
end;

procedure TFrmMain.SaveCurrentPlatformCopy;
begin
  if (FClosureDownload<>nil) and not FClosureDownload.WaitFor(0) then
  begin ShowOSD('A platform download is already running. Use Cancel platform save to stop it.');Exit;end;
  var Media:=FPlatformMedia;var Why:string;var Alive: TFunc<Boolean> := FPremiumAlive;
  if not PlatformMediaDownloadSupported(Media,Why) then begin ShowOSD(Why);Exit;end;
  var Dialog:=TSaveDialog.Create(nil);
  try
    Dialog.Title:='Save selected platform video and audio';Dialog.DefaultExt:='mkv';
    Dialog.Filter:=LocalizeFilter('Matroska (*.mkv)|*.mkv|MP4 (*.mp4)|*.mp4');
    Dialog.Options:=[ofPathMustExist,ofEnableSizing,ofNoChangeDir];
    var Name:='Video - '+Copy(Media.Title,1,100);
    for var I:=1 to Length(Name) do if CharInSet(Name[I],['<','>',':','"','/','\','|','?','*',#0..#31]) then Name[I]:='_';
    Name:=Name.Trim([' ','.']);if Name='' then Name:='Platform video';Dialog.FileName:=Name+'.mkv';
    if not ExecuteNativeFileDialog(Dialog) then Exit;
    if not Alive() then Exit;
    FClosureDownload:=StartPlatformMediaDownload(Media,Dialog.FileName,Why);
    if FClosureDownload=nil then ShowOSD(Why)
    else begin FClosureDownloadLastStatus:='';FClosureDownloadLastTick:=0;ShowOSD('Platform save started.');end;
  finally Dialog.Free;end;
end;

procedure TFrmMain.CancelPlatformCopy;
begin
  if FClosureDownload=nil then begin ShowOSD('No platform save is running.');Exit;end;
  FClosureDownload.Cancel;ShowOSD('Cancelling the platform save and closing its media process.');
end;

procedure TFrmMain.ManageOptionalRuntimes;
begin
  if FClosureRuntimeBusy then begin ShowOSD('An optional component operation is still running.');Exit;end;
  var Alive: TFunc<Boolean> := FPremiumAlive;
  var Kind:=PlayerChooseSubtitle(['FFmpeg and ffprobe: mux, video tools and analysis',
    'YouTube: approved resolver and JavaScript versions','LibVLC 3: complete matching DLLs and plugins'],
    'Optional components (kept outside the base EXE)');
  if not Alive() or (Kind<0) then Exit;
  // Lite: the full plugin pack for the bundled LibVLC is downloaded from GitHub (verified).
  if (Kind=2) and not FullPlaybackPluginsInstalled then
  begin
    var Pick:=PlayerChooseSubtitle([Translate('Download full plugin pack (65 MB)'),
      Translate('Version management...')],'LibVLC 3');
    if not Alive() or (Pick<0) then Exit;
    if Pick=0 then begin DownloadFullPluginsInBackground;Exit;end;
  end;
  var Choice:=PlayerChooseSubtitle(['Import an offline package...','Select an approved installed version...',
    'Roll back to the previous approved version','Use bundled / pinned default (YouTube or LibVLC only)'],
    'Version management');
  if not Alive() or (Choice<0) then Exit;
  case Choice of
    0: ImportOptionalRuntime(Kind);
    1: SelectOptionalRuntime(Kind);
    2: QueueOptionalRuntimeAction(Kind,2,'','','');
    3: if Kind=0 then ShowOSD('FFmpeg and ffprobe have no executable bundled in the base player.')
       else QueueOptionalRuntimeAction(Kind,3,'','','');
  end;
end;

procedure TFrmMain.ImportOptionalRuntime(Kind:Integer);
begin
  if FClosureRuntimeBusy or (Kind<0) or (Kind>2) then Exit;
  var Folder:='';var Alive: TFunc<Boolean> := FPremiumAlive;
  if not PlayerChooseFolder('Choose an extracted, pinned offline component package',Folder) or not Alive() then Exit;
  Inc(FClosureRuntimeGeneration);var Generation:=FClosureRuntimeGeneration;FClosureRuntimeBusy:=True;
  FClosureRuntimeTask:=ScheduleIPTVTask('closure:runtime-inspect',tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Hash:='';var Description:='';var ErrorText:='';var Success:=False;
      try
        case Kind of
          0:
            begin
              var Candidate:TMediaToolRuntime;Success:=InspectMediaToolFolder(Folder,Candidate,ErrorText);
              if Success then begin Hash:=Candidate.ManifestSHA256;
                Description:=Candidate.ID+' '+Candidate.Version+#13#10+'Source: '+Candidate.Source+#13#10+
                  'License: '+Candidate.License+#13#10+Format('Minimum Windows: %d.%d build %d; PE machine: %.4x',
                  [Candidate.MinimumMajor,Candidate.MinimumMinor,Candidate.MinimumBuild,Candidate.Machine]);
                if Candidate.RequiresSSE2 then Description:=Description+#13#10+'CPU requirement: SSE2.';end;
            end;
          1:
            begin
              var Candidate:TApprovedPlatformRuntime;Success:=InspectPlatformRuntimeFolder(Folder,Candidate,ErrorText);
              if Success then begin Hash:=Candidate.ManifestSHA256;
                Description:=Candidate.ID+' '+Candidate.Version+#13#10+'Source: '+Candidate.Source+#13#10+
                  'License: '+Candidate.License+#13#10+Format('Minimum Windows: %d.%d build %d; PE machine: %.4x',
                  [Candidate.MinimumMajor,Candidate.MinimumMinor,Candidate.MinimumBuild,Candidate.Machine]);end;
            end;
          2:
            begin
              var Candidate:TPlaybackRuntimeCandidate;Success:=InspectPlaybackRuntimeFolder(Folder,Candidate,ErrorText);
              if Success then begin Hash:=Candidate.ManifestSHA256;
                Description:=Candidate.ID+' '+Candidate.Version+#13#10+'Source: '+Candidate.Source+#13#10+
                  'License: '+Candidate.License+#13#10+'The complete LibVLC pair and plugins will be selected after restart.';end;
            end;
        end;
      except ErrorText:='The component package could not be inspected.';Success:=False;end;
      TThread.Queue(nil,
        TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled or (Generation<>FClosureRuntimeGeneration) then Exit;
          FClosureRuntimeBusy:=False;FClosureRuntimeTask:=nil;
          if not Success then begin ShowOSD(ErrorText);Exit;end;
          var Accepted:=PlayerConfirm('Approve this exact optional runtime?',Description+#13#10+
            'Manifest SHA-256: '+Hash+#13#10+'Files will be verified again. The previous version stays available for rollback.');
          if Accepted and Alive() and (Generation=FClosureRuntimeGeneration) then QueueOptionalRuntimeAction(Kind,0,Folder,Hash,'');
        end));
    end);
  if FClosureRuntimeTask=nil then begin FClosureRuntimeBusy:=False;ShowOSD('Runtime inspection could not be queued.');end;
end;

procedure TFrmMain.SelectOptionalRuntime(Kind:Integer);
begin
  if FClosureRuntimeBusy or (Kind<0) or (Kind>2) then Exit;
  Inc(FClosureRuntimeGeneration);var Generation:=FClosureRuntimeGeneration;var Alive: TFunc<Boolean> := FPremiumAlive;FClosureRuntimeBusy:=True;
  FClosureRuntimeTask:=ScheduleIPTVTask('closure:runtime-list',tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Labels,Slots:TArray<string>;var ErrorText:='';
      try
        case Kind of
          0: for var Item in ListMediaToolRuntimes do
             begin var Name:=Item.ID+' '+Item.Version;if Item.Active then Name:=Name+' [selected]';
               Labels:=Labels+[Name];Slots:=Slots+[Item.Slot];end;
          1: for var Item in ListApprovedPlatformRuntimes do
             begin var Name:=Item.ID+' '+Item.Version;if Item.Active then Name:=Name+' [selected]';
               Labels:=Labels+[Name];Slots:=Slots+[Item.Slot];end;
          2: for var Item in ListPlaybackRuntimes do
             begin var Name:=Item.ID+' '+Item.Version;if Item.Active then Name:=Name+' [next startup]';
               Labels:=Labels+[Name];Slots:=Slots+[Item.Slot];end;
        end;
      except ErrorText:='Installed versions could not be read.';end;
      TThread.Queue(nil,
        TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled or (Generation<>FClosureRuntimeGeneration) then Exit;
          FClosureRuntimeBusy:=False;FClosureRuntimeTask:=nil;
          if ErrorText<>'' then begin ShowOSD(ErrorText);Exit;end;
          if Length(Slots)=0 then begin ShowOSD('Import an approved compatible runtime package first.');Exit;end;
          var Choice:=PlayerChooseSubtitle(Labels,'Select a previously approved runtime version');
          if Alive() and (Generation=FClosureRuntimeGeneration) and (Choice>=0) and (Choice<Length(Slots)) then
            QueueOptionalRuntimeAction(Kind,1,'','',Slots[Choice]);
        end));
    end);
  if FClosureRuntimeTask=nil then begin FClosureRuntimeBusy:=False;ShowOSD('Runtime listing could not be queued.');end;
end;

procedure TFrmMain.QueueOptionalRuntimeAction(Kind,Action:Integer;const Folder,Hash,Slot:string);
begin
  if FClosureRuntimeBusy or (Kind<0) or (Kind>2) or (Action<0) or (Action>3) then Exit;
  Inc(FClosureRuntimeGeneration);var Generation:=FClosureRuntimeGeneration;var Alive: TFunc<Boolean> := FPremiumAlive;FClosureRuntimeBusy:=True;
  FClosureRuntimeTask:=ScheduleIPTVTask('closure:runtime-action',tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Success:=False;var ErrorText:='The component operation could not finish.';
      var IsCancelled:TFunc<Boolean>:=function:Boolean begin Result:=Cancel.Cancelled;end;
      try
        case Kind of
          0: case Action of
            0: Success:=ApproveMediaToolFolder(Folder,Hash,IsCancelled,nil,ErrorText);
            1: Success:=ActivateMediaToolRuntime(Slot,IsCancelled,ErrorText);
            2: Success:=RollbackMediaToolRuntime(IsCancelled,ErrorText);
          end;
          1: case Action of
            0: Success:=ApprovePlatformRuntimeFolder(Folder,Hash,IsCancelled,nil,ErrorText);
            1: Success:=ActivateApprovedPlatformRuntime(Slot,IsCancelled,ErrorText);
            2: Success:=RollbackApprovedPlatformRuntime(IsCancelled,ErrorText);
            3: Success:=UseBuiltinPlatformRuntime(IsCancelled,ErrorText);
          end;
          2: case Action of
            0: Success:=ApprovePlaybackRuntimeFolder(Folder,Hash,IsCancelled,nil,ErrorText);
            1: Success:=ActivatePlaybackRuntime(Slot,IsCancelled,ErrorText);
            2: Success:=RollbackPlaybackRuntime(IsCancelled,ErrorText);
            3: Success:=UseBuiltinPlaybackRuntime(IsCancelled,ErrorText);
          end;
        end;
      except ErrorText:='The component operation failed; the previous version was retained.';end;
      TThread.Queue(nil,
        TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled or (Generation<>FClosureRuntimeGeneration) then Exit;
          FClosureRuntimeBusy:=False;FClosureRuntimeTask:=nil;
          if not Success then ShowOSD(ErrorText)
          else if Kind=2 then ShowOSD('The verified playback runtime is selected for the next restart.')
          else ShowOSD('The approved runtime selection is ready.');
        end));
    end);
  if FClosureRuntimeTask=nil then begin FClosureRuntimeBusy:=False;ShowOSD('The component operation could not be queued.');end
  else ShowOSD('Verifying the optional runtime in the background.');
end;

procedure TFrmMain.DownloadFullPluginsInBackground;
begin
  if FClosureRuntimeBusy then begin ShowOSD('An optional component operation is still running.');Exit;end;
  FClosureRuntimeBusy:=True;
  var Alive: TFunc<Boolean> := FPremiumAlive;
  ShowOSD('Downloading the full plugin pack...');
  TThread.CreateAnonymousThread(procedure
    begin
      var ResultText:='';var ErrorText:='';var LastShown:=-10;
      try
        ResultText:=DownloadFullPlaybackPlugins(procedure(Msg:string;Percent:Integer)
          begin
            if (Percent<LastShown+10) and (Percent<100) then Exit;
            LastShown:=Percent;
            TThread.Queue(nil,procedure
              begin if Alive() and not FClosing then ShowOSD(Format('%s %d%%',[Translate(Msg),Percent]));end);
          end);
      except on E:Exception do ErrorText:=E.Message;end;
      TThread.Queue(nil,procedure
        begin
          if not Alive() then Exit;
          FClosureRuntimeBusy:=False;
          if FClosing then Exit;
          if ErrorText<>'' then begin ShowOSD(ErrorText);Exit;end;
          if SameText(ResultText,Translate('Up to date')) then ShowOSD(ResultText)
          else PlayerMessage(Translate('The full plugin pack is ready. Restart VLC Modern to use it.'));
        end);
    end).Start;
end;
