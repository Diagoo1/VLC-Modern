{ Included in MainForm implementation. No initialization, worker, or timer here. }

procedure TFrmMain.EndRecordingStalkerPulse;
begin
  if Assigned(FRecordingPulseClose) then FRecordingPulseClose();
  FRecordingPulseClose:=nil; FRecordingPulseCurrent:=nil;
  FRecordingPulseID:=''; FRecordingPulsePortal:=''; FRecordingPulseMAC:='';
end;

procedure TFrmMain.BeginRecordingStalkerPulse(const ID,Portal,MAC:string);
begin
  EndRecordingStalkerPulse;
  if (ID='') or (Portal='') or (MAC='') then Exit;
  FRecordingPulseID:=ID; FRecordingPulsePortal:=Portal; FRecordingPulseMAC:=MAC;
  // Recording has its own lifetime. Stopping the main player cannot cancel a
  // recording watchdog, and worker guards never dereference this form.
  var Active:Integer:=1;
  FRecordingPulseCurrent:=function:Boolean
    begin Result:=InterlockedCompareExchange(Active,0,0)<>0; end;
  FRecordingPulseClose:=procedure
    begin InterlockedExchange(Active,0); end;
end;

procedure TFrmMain.PulseRecordingStalkerSession;
begin
  if not Assigned(FRecordingPulseCurrent) then Exit;
  if GAppClosing or not IPTVSubsystemReady or (FIPTVRecorder=nil) or
     not FIPTVRecorder.Busy or (FIPTVRecorder.ActiveID<>FRecordingPulseID) then
  begin EndRecordingStalkerPulse; Exit; end;
  // This runs inside the existing recording poll, before the main player nil
  // check. PlaylistSource reserves/coalesces the provider's bounded cadence.
  PulseStalkerPlayback(FRecordingPulsePortal,FRecordingPulseMAC,FRecordingPulseCurrent);
end;

function IPTVRecordingFailureMessage(const Code:string):string;
begin
  if Code='connection-budget-busy' then Result:='Waiting for a free connection on this source.'
  else if Code='recorder-busy' then Result:='Waiting for the current recording to finish.'
  else if (Code='recording-policy-denied') or (Code='authorization-revoked') then Result:='Recording is blocked by parental controls.'
  else if Code='recording-file-exists' then Result:='The recording file already exists and was kept.'
  else if Code='recording-storage-low' then Result:='There is not enough free space for recording.'
  else if (Code='recording-locator-missing') or (Code='recording-item-changed') then Result:='Reconnect and refresh this source before recording.'
  else if Code='missed-recording-window' then Result:='The scheduled recording window has passed.'
  else if Code='application-closed' then Result:='Recording stopped when the player closed.'
  else if (Code='recording-source-ended') or (Code='recording-output-stalled') then Result:='The source stopped sending recordable media.'
  else if Code='reconnect-source' then Result:='Reconnect this source to authorize the saved schedule.'
  else Result:='The recording could not finish. Check the source connection and recording folder.';
end;

procedure TFrmMain.EnsureIPTVRecordingJobs;
begin
  if GAppClosing or not IPTVSubsystemReady then Exit;
  try
    if FIPTVRecordingJobs=nil then FIPTVRecordingJobs:=NewIPTVRecordingJobs;
    if (FIPTVRecorder=nil) and (FVlcInstance<>nil) then
      FIPTVRecorder:=TIPTVRecordingRuntime.Create(FVlcInstance,FIPTVRecordingJobs);
  except ShowOSD('Recording jobs are unavailable. Check the data directory.');end;
end;

procedure TFrmMain.AddIPTVRecording(const Plan:TRecordingPlan);
begin
  if GAppClosing or not IPTVSubsystemReady then Exit;
  EnsureIPTVRecordingJobs;
  if FIPTVRecordingJobs=nil then Exit;
  var Choice:=PlayerChooseSubtitle(['Once','Every day at this UTC time',
    'Monday-Friday at this UTC time','Weekly on this UTC weekday'],
    'Recording repeat (fixed UTC; player must remain open)');
  if Choice<0 then Exit;
  var ID:string;
  case Choice of
    0: ID:=FIPTVRecordingJobs.Add(Plan);
    1: ID:=FIPTVRecordingJobs.AddRecurring(Plan,127);
    2: ID:=FIPTVRecordingJobs.AddRecurring(Plan,31);
    3: ID:=FIPTVRecordingJobs.AddRecurring(Plan,
      Byte(1 shl (DayOfTheWeek(UnixToDateTime(Plan.StartUTC,True))-1)));
  else Exit; end;
  if ID='' then ShowOSD('Recording could not be scheduled. Check the time, folder, and job limit.')
  else if FIPTVRecordingJobs.PersistenceError<>'' then
    ShowOSD(FIPTVRecordingJobs.PersistenceError)
  else ShowOSD('Recording scheduled. Keep the player open for its recording window.');
end;

procedure TFrmMain.PollIPTVRecordingJobs;
begin
  if GAppClosing or (FIPTVRecordingJobs=nil) then
  begin EndRecordingStalkerPulse; Exit; end;
  // The active recording uses the same source/category policy as playback.
  // Unknown, stale, or newly restricted categories were also checked in the
  // worker immediately before the recorder was allowed to start.
  if (FIPTVRecorder<>nil) and FIPTVRecorder.Busy and not IPTVPolicyAllowed('record:'+FIPTVRecorder.ActiveID) then
    for var Row in FIPTVRecordingJobs.Snapshot do
      if Row.Plan.ID=FIPTVRecorder.ActiveID then
      begin FIPTVRecordingJobs.BindAuthorization(Row.Plan.SourceKey,False);Break;end;
  RefreshIPTVSeriesGuide;
  FIPTVRecordingJobs.Tick(DateTimeToUnix(TTimeZone.Local.ToUniversalTime(Now),True),
    function(Plan:TRecordingPlan):Boolean
    begin
      Result:=False;
      // Tick only invokes this for an authorized job whose window is due and
      // whose account lease is available. Opening the manager/future planning
      // alone must never load LibVLC.
      if FIPTVRecorder=nil then
      begin
        if not EnsurePlaybackEngine then Exit;
        EnsureIPTVRecordingJobs;
        if FIPTVRecorder=nil then Exit;
      end;
      if FIPTVRecorder.Busy or
        ((FIPTVRecordingResolve<>nil) and not FIPTVRecordingResolve.Cancelled) then Exit;
      var Jobs:=FIPTVRecordingJobs;
      var PendingPlan:=Plan;
      FIPTVRecordingResolve:=ScheduleIPTVTask('recording-resolve:'+Plan.ID,tpForeground,
        procedure(const Cancel:IIPTVCancelToken)
        begin
          var Locator:=Default(TLibraryLocator);
          var Category:='';var Address:='';var ErrorCode:='';
          var Options:TArray<string>:=nil;
          var Stopped:TFunc<Boolean>:=function:Boolean begin Result:=Cancel.Cancelled;end;
          try
            var Entry,Current:TLibraryEntry;
            var Database:=TLibraryDatabase.Create(Stopped);
            try
              if not Database.FindItem(PendingPlan.SourceKey,PendingPlan.ItemKey,Database.ActiveProfile,Entry) or
                Entry.Missing or (Entry.Kind<>'Live TV') then ErrorCode:='recording-item-changed';
            finally Database.Free;end;
            if ErrorCode='' then
            begin
              if not ReadVerifiedLibraryLocator(Entry,Current,Locator,Stopped) then
                ErrorCode:='recording-locator-missing'
              else Category:=Current.CategoryKey;
            end;
            if ErrorCode='' then
            begin
              var Policy:=TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),PendingPlan.SourceKey);
              try if not Policy.MayAccess(Category) then ErrorCode:='recording-policy-denied';
              finally Policy.Free;end;
            end;
            if (ErrorCode='') and not Cancel.Cancelled then
            begin
              Address:=Locator.URL;Options:=Copy(Locator.Options);
              if (Current.Kind='Live TV') and StartsText('xtream/live/',Current.ProviderID) then
                Address:=ResolveStoredXtreamLiveURL(Locator.URL,Current.ProviderID,Stopped);
              if Locator.Portal<>'' then
              begin
                var Command:=Locator.URL;
                if StartsText('stalker-cmd://',Command) then
                  Command:=TNetEncoding.URL.Decode(Copy(Command,Length('stalker-cmd://')+1,MaxInt));
                Address:=ResolveStalkerURL(Locator.Portal,Locator.MAC,Command,Stopped);
                // Portal playback uses the provider's required User-Agent.
                Options:=Options+[':http-user-agent='+StalkerStreamUserAgent];
              end;
              if Address='' then ErrorCode:='recording-resolution-failed';
            end;
          except
            on E:EAbort do ErrorCode:='recording-cancelled';
            on E:Exception do ErrorCode:='recording-resolution-failed';
          end;
          if Cancel.Cancelled then Exit;
          TThread.ForceQueue(nil,
            TThreadProcedure(procedure
            begin
              if GAppClosing then Exit;
              if Cancel.Cancelled then Exit;
              FIPTVRecordingResolve:=nil;
              if (FIPTVRecorder=nil) or (FIPTVRecordingJobs=nil) then Exit;
              if ErrorCode<>'' then
              begin Jobs.Finish(PendingPlan.ID,False,ErrorCode);ShowOSD(IPTVRecordingFailureMessage(ErrorCode));Exit;end;
              RegisterIPTVPolicy('record:'+PendingPlan.ID,PendingPlan.SourceKey,Category);
              if not IPTVPolicyAllowed('record:'+PendingPlan.ID) then
              begin Jobs.Finish(PendingPlan.ID,False,'recording-policy-denied');Exit;end;
              if not FIPTVRecorder.Start(PendingPlan,Address,Options) then
              begin
                Jobs.Finish(PendingPlan.ID,False,FIPTVRecorder.LastError);
                FIPTVPolicyRefs.Remove('record:'+PendingPlan.ID);
                ShowOSD(IPTVRecordingFailureMessage(FIPTVRecorder.LastError));
              end
              else BeginRecordingStalkerPulse(PendingPlan.ID,Locator.Portal,Locator.MAC);
            end));
        end);
      Result:=FIPTVRecordingResolve<>nil;
    end,
    procedure(const ID,Reason:string)
    begin
      if ID=FRecordingPulseID then EndRecordingStalkerPulse;
      if FIPTVRecordingResolve<>nil then
      begin FIPTVRecordingResolve.Cancel;FIPTVRecordingResolve:=nil;end;
      if FIPTVRecorder<>nil then FIPTVRecorder.Stop(ID,Reason)
      else FIPTVRecordingJobs.Finish(ID,False,Reason);
      FIPTVPolicyRefs.Remove('record:'+ID);
    end);
  if FIPTVRecorder<>nil then
  begin
    var PreviousID:=FIPTVRecorder.ActiveID;
    FIPTVRecorder.Tick;
    if (PreviousID<>'') and (FIPTVRecorder.ActiveID<>PreviousID) then
    begin
      if PreviousID=FRecordingPulseID then EndRecordingStalkerPulse;
      FIPTVPolicyRefs.Remove('record:'+PreviousID);
    end;
  end;
  PulseRecordingStalkerSession;
end;

function RecordingStateLabel(State:TRecordingState):string;
begin
  case Ord(State) of
    0:Result:='Scheduled'; 1:Result:='Starting';
    2:Result:='Recording'; 3:Result:='Stopping';
    4:Result:='Complete'; 5:Result:='Failed';
    6:Result:='Cancelled'; 7:Result:='Reconnect source';
  else Result:='Unknown'; end;
end;

procedure TFrmMain.ShowIPTVRecordingJobs;
begin
  EnsureIPTVRecordingJobs;
  if FIPTVRecordingJobs=nil then Exit;
  var Jobs:=FIPTVRecordingJobs;
  var Snapshot:=Jobs.Snapshot;
  var Alive: TFunc<Boolean> := FPremiumAlive;var Profile:=IPTVActiveProfile;
  if Length(Snapshot)=0 then
  begin PlayerMessage('No recording jobs are scheduled.');Exit;end;
  var Work:=ScheduleIPTVTask('recording-manager:'+TGUID.NewGuid.ToString,tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Allowed:TArray<TRecordingStatus>:=nil;
      var Categories:TArray<string>:=nil;
      var Background:TArray<TBackgroundRecordingStatus>:=nil;
      try
        // Read exact identities off the message thread. Missing/blocked items
        // must not disclose saved titles through the recording manager.
        var Database:=TLibraryDatabase.Create(function:Boolean begin Result:=Cancel.Cancelled;end);
        try
          for var Row in Snapshot do
          begin
            if Cancel.Cancelled then Exit;
            var Entry:TLibraryEntry;
            if not Database.FindItem(Row.Plan.SourceKey,Row.Plan.ItemKey,Database.ActiveProfile,Entry) or
              Entry.Missing or (Entry.Kind<>'Live TV') then Continue;
            var Policy:=TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),Row.Plan.SourceKey);
            var Permitted:=False;
            try Permitted:=Policy.MayAccess(Entry.CategoryKey);finally Policy.Free;end;
            if not Permitted then Continue;
            Allowed:=Allowed+[Row];Categories:=Categories+[Entry.CategoryKey];
            Background:=Background+[ReadIPTVBackgroundRecordingStatus(Row.Plan.ID)];
          end;
        finally Database.Free;end;
      except Allowed:=nil;Categories:=nil;Background:=nil;end;
      if Cancel.Cancelled then Exit;
      TThread.ForceQueue(nil,
        TThreadProcedure(procedure
        begin
          if not Alive() or GAppClosing or Cancel.Cancelled or (Profile<>IPTVActiveProfile) then Exit;
          if Length(Allowed)=0 then
          begin PlayerMessage('No accessible recording jobs are available. Reconnect or unlock the source first.');Exit;end;
          var Page:=0;
          while not GAppClosing do
          begin
            var Text:='';
            for var I:=Page*8 to Min(High(Allowed),Page*8+7) do
            begin
              var P:=Allowed[I].Plan;
              // Recheck policy on every visible page, including expiry while a
              // previous page was open. No unknown-category title fallback.
              var Policy:=TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),P.SourceKey);
              var Permitted:=False;
              try Permitted:=Policy.MayAccess(Categories[I]);finally Policy.Free;end;
              if not Permitted then Continue;
              var WhenText:=DateTimeToStr(TTimeZone.Local.ToLocalTime(UnixToDateTime(P.StartUTC,True)));
              Text:=Text+IntToStr(I+1)+'. '+Copy(P.Title,1,64)+' - '+RecordingStateLabel(Allowed[I].State)+sLineBreak+
                '   '+WhenText+sLineBreak;
              if Background[I].Known then
                Text:=Text+'   Windows recording: '+Background[I].Code.Replace('background-recording-','').Replace('-',' ')+sLineBreak;
              if Allowed[I].ReasonCode<>'' then
                Text:=Text+'   '+IPTVRecordingFailureMessage(Allowed[I].ReasonCode)+sLineBreak;
            end;
            Text:=Text+sLineBreak+'C<number>: cancel; R<number>: authorize reconnected source;'+sLineBreak+
              'D<number>: remove finished job; O<number>: open folder; N/P: pages.';
            if Jobs.PersistenceError<>'' then Text:=Text+sLineBreak+Jobs.PersistenceError;
            var Command:='';
            if not PlayerInput('Recording jobs',Text,Command) then Exit;
            if not Alive() or (Profile<>IPTVActiveProfile) then Exit;
            Command:=UpperCase(Trim(Command));
            if Command='' then Exit;
            if Command='N' then begin if (Page+1)*8<Length(Allowed) then Inc(Page);Continue;end;
            if Command='P' then begin if Page>0 then Dec(Page);Continue;end;
            var Index:=StrToIntDef(Copy(Command,2,16),0)-1;
            if (Index<0) or (Index>=Length(Allowed)) then Continue;
            var Row:=Allowed[Index];
            if Command[1]='C' then
            begin
              CancelBackgroundRecording(Row.Plan.ID);
              if Jobs.Cancel(Row.Plan.ID) and (Row.Plan.ID=FRecordingPulseID) then
                EndRecordingStalkerPulse;
            end
            else if Command[1]='D' then Jobs.RemoveFinished(Row.Plan.ID)
            else if Command[1]='O' then
            begin
              if TDirectory.Exists(Row.Plan.Directory) then
                ShellExecute(Handle,'open',PChar(Row.Plan.Directory),nil,nil,SW_SHOWNORMAL);
              Continue;
            end
            else if Command[1]='R' then
            begin
              if (FrmIPTV=nil) or (FrmIPTV.LibrarySourceKey<>Row.Plan.SourceKey) then
              begin PlayerMessage('Reconnect this source in IPTV first, then authorize its scheduled jobs here.');Continue;end;
              Jobs.BindAuthorization(Row.Plan.SourceKey,True);
            end
            else Continue;
            ShowIPTVRecordingJobs;Exit; // Reload current state and policy after an action.
          end;
        end));
    end);
  if Work=nil then ShowOSD('Recording manager is waiting for background work. Try again shortly.');
end;

procedure TFrmMain.ShowRecurringRecordingRules;
begin
  EnsureIPTVRecordingJobs;
  if FIPTVRecordingJobs=nil then Exit;
  var Jobs:=FIPTVRecordingJobs; var Rules:=Jobs.RulesSnapshot; var Alive: TFunc<Boolean> := FPremiumAlive;
  var Profile:=IPTVActiveProfile;
  if Length(Rules)=0 then begin ShowOSD('There are no recurring recording rules.'); Exit; end;
  var Work:=ScheduleIPTVTask('recording-rules:'+TGUID.NewGuid.ToString,tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Allowed:TArray<TRecordingRule>; var Categories:TArray<string>;
      try
        var Database:=TLibraryDatabase.Create(function:Boolean begin Result:=Cancel.Cancelled or not Alive(); end);
        try
          for var Rule in Rules do
          begin
            if Cancel.Cancelled or not Alive() then Exit;
            var Entry:TLibraryEntry;
            if not Database.FindItem(Rule.Template.SourceKey,Rule.Template.ItemKey,Profile,Entry) or
              Entry.Missing or (Entry.Kind<>'Live TV') then Continue;
            var Policy:=TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),Rule.Template.SourceKey);
            try
              if Policy.MayAccess(Entry.CategoryKey) then
              begin Allowed:=Allowed+[Rule]; Categories:=Categories+[Entry.CategoryKey]; end;
            finally Policy.Free; end;
          end;
        finally Database.Free; end;
      except Allowed:=nil; end;
      if Cancel.Cancelled or not Alive() then Exit;
      TThread.ForceQueue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled or (Profile<>IPTVActiveProfile) then Exit;
          var Labels:TArray<string>; var Visible:TArray<Integer>;
          for var I:=0 to High(Allowed) do
          begin
            var Policy:=TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),Allowed[I].Template.SourceKey);
            try
              if not Policy.MayAccess(Categories[I]) then Continue;
              var Rule:=Allowed[I]; var RepeatText:='Weekly';
              if Rule.Weekdays=127 then RepeatText:='Daily' else if Rule.Weekdays=31 then RepeatText:='Mon-Fri';
              Labels:=Labels+[RepeatText+' '+FormatDateTime('hh:nn',UnixToDateTime(Rule.Template.StartUTC,True))+
                ' UTC | '+Copy(Rule.Template.Title,1,120)]; Visible:=Visible+[I];
            finally Policy.Free; end;
          end;
          if Length(Labels)=0 then begin ShowOSD('Reconnect or unlock the source to manage its rules.'); Exit; end;
          var Pick:=PlayerChooseSubtitle(Labels,'Recurring recordings (fixed UTC clock)');
          if not Alive() or (Pick<0) or (Profile<>IPTVActiveProfile) then Exit;
          var Rule:=Allowed[Visible[Pick]];
          var Action:=PlayerChooseSubtitle(['Cancel future occurrences; keep active recording',
            'Cancel future and active occurrences'],'Cancel this recording rule');
          if not Alive() or (Action<0) or (Profile<>IPTVActiveProfile) then Exit;
          var Policy:=TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),Rule.Template.SourceKey);
          try
            if not Policy.MayAccess(Categories[Visible[Pick]]) then Exit;
            if Jobs.CancelRule(Rule.ID,Action=1) then ShowOSD('Recurring recording rule cancelled.');
          finally Policy.Free; end;
        end));
    end);
  if Work=nil then ShowOSD('Recording manager is busy. Try again shortly.');
end;
