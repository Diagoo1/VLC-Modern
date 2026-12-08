{ Recording controller adapters. Task Scheduler / catalog / EPG I/O stays on workers. }

procedure TFrmMain.ConfigureIPTVRecording(const Plan:TRecordingPlan;
  const Entry:TLibraryEntry;const ChannelID,ProgrammeTitle:string;
  const Programmes:TArray<TProgramme>);
begin
  if GAppClosing or not IPTVSubsystemReady or not Assigned(FrmIPTV) or
    not FrmIPTV.PermitPolicyCategory(Entry.SourceKey,Entry.CategoryKey) then Exit;
  var Profile:=IPTVActiveProfile; var Alive: TFunc<Boolean> := FPremiumAlive;
  var Choices:=TArray<string>.Create('Once or fixed UTC repeat (player stays open)',
    'Once, also allow Windows to record while the player is closed');
  if (ChannelID<>'') and (ProgrammeTitle<>'') then
    Choices:=Choices+['Follow this exact programme title in EPG',
      'Follow EPG and skip known repeated episode identifiers'];
  var Choice:=PlayerChooseSubtitle(Choices,'Recording mode');
  if not Alive() or (Choice<0) or (Profile<>IPTVActiveProfile) or
    not FrmIPTV.PermitPolicyCategory(Entry.SourceKey,Entry.CategoryKey) then Exit;
  if Choice=0 then begin AddIPTVRecording(Plan); Exit; end;
  EnsureIPTVRecordingJobs;
  if FIPTVRecordingJobs=nil then Exit;
  var Jobs:=FIPTVRecordingJobs;
  if Choice>=2 then
  begin
    var BeforeText: string := '0'; var AfterText: string := '0';
    if not PlayerInput('EPG recording padding','Minutes before the programme (0-60)',BeforeText,True) then Exit;
    if not PlayerInput('EPG recording padding','Minutes after the programme (0-60)',AfterText,True) then Exit;
    var BeforeMinutes:=StrToIntDef(BeforeText,-1);var AfterMinutes:=StrToIntDef(AfterText,-1);
    if not Alive() or (Profile<>IPTVActiveProfile) or (BeforeMinutes<0) or (BeforeMinutes>60) or
      (AfterMinutes<0) or (AfterMinutes>60) or
      not FrmIPTV.PermitPolicyCategory(Entry.SourceKey,Entry.CategoryKey) then Exit;
    var ID:=Jobs.AddSeriesRule(Plan,ChannelID,ProgrammeTitle,Choice=3,
      BeforeMinutes*60,AfterMinutes*60);
    if ID='' then begin ShowOSD('The EPG rule could not be saved. Check its time, title, folder and rule limit.'); Exit; end;
    Jobs.ApplySeriesGuide(Plan.SourceKey,ChannelID,Programmes,
      DateTimeToUnix(TTimeZone.Local.ToUniversalTime(Now),True));
    FRecordingSeriesAt:=0;
    if Jobs.PersistenceError<>'' then ShowOSD(Jobs.PersistenceError)
    else ShowOSD('EPG recording rule saved. Keep the player open. Missing episode IDs permit airing deduplication only.');
    Exit;
  end;
  var Wake:=PlayerChooseSubtitle(['Allow recording while closed; do not wake a sleeping computer',
    'Allow recording while closed and ask Windows to wake the computer'],
    'Optional Windows task: this Windows user must remain signed in');
  if not Alive() or (Wake<0) or (Profile<>IPTVActiveProfile) or
    not FrmIPTV.PermitPolicyCategory(Entry.SourceKey,Entry.CategoryKey) then Exit;
  var ID:=Jobs.Add(Plan);
  if (ID='') or (Jobs.PersistenceError<>'') then
  begin ShowOSD('The recording plan could not be persisted; no Windows task was requested.'); Exit; end;
  var Saved:=Plan; Saved.ID:=ID;
  for var Row in Jobs.Snapshot do if Row.Plan.ID=ID then begin Saved:=Row.Plan; Break; end;
  var Work:=ScheduleIPTVTask('recording-background-register:'+ID,tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      if Cancel.Cancelled or not Alive() then Exit;
      var Reason:string;
      var Success:=RegisterIPTVBackgroundRecording(Saved,Entry,Profile,True,Wake=1,Reason);
      if Cancel.Cancelled or not Alive() then Exit;
      TThread.ForceQueue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled or (Profile<>IPTVActiveProfile) then Exit;
          if Success then ShowOSD('Windows recording task verified. Keep this Windows user signed in; moving the EXE requires scheduling again.')
          else ShowOSD('Windows recording was not enabled ('+Reason+'). The in-player job remains; keep the player open.');
        end));
    end);
  if Work=nil then ShowOSD('Windows task was not enabled. The in-player job remains; keep the player open.');
end;

procedure TFrmMain.RefreshIPTVSeriesGuide;
begin
  if GAppClosing or (FIPTVRecordingJobs=nil) or FRecordingSeriesPending or
    (GetTickCount64<FRecordingSeriesAt) then Exit;
  FRecordingSeriesAt:=GetTickCount64+15000;
  var Rules:=FIPTVRecordingJobs.SeriesRulesSnapshot;
  if Length(Rules)=0 then Exit;
  var Found:=False; var Rule:=Default(TRecordingSeriesRule);
  // One channel per turn, up to 1,000 guide rows. Never load all channels or
  // their artwork to refresh recording rules. All rules for that channel share
  // the resulting projection and existing exact-airing/episode deduplication.
  for var Attempt:=1 to Length(Rules) do
  begin
    if FRecordingSeriesCursor>=Length(Rules) then FRecordingSeriesCursor:=0;
    Rule:=Rules[FRecordingSeriesCursor];Inc(FRecordingSeriesCursor);
    if Rule.Enabled then begin Found:=True;Break;end;
  end;
  if not Found then Exit;
  var Profile:=IPTVActiveProfile;var Alive: TFunc<Boolean> := FPremiumAlive;var Jobs:=FIPTVRecordingJobs;
  var NowUTC:=DateTimeToUnix(TTimeZone.Local.ToUniversalTime(Now),True);
  FRecordingSeriesPending:=True;
  FRecordingSeriesTask:=ScheduleIPTVTask('recording-series-guide:'+TGUID.NewGuid.ToString,tpBackground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Items:TArray<TProgramme>;var Category:='';var Success:=False;var Checked:=False;
      var Stopped:TFunc<Boolean>:=function:Boolean begin Result:=Cancel.Cancelled or not Alive();end;
      try
        var Database:=TLibraryDatabase.Create(Stopped);
        try
          var Entry:TLibraryEntry;
          if Database.FindItem(Rule.SourceKey,Rule.ItemKey,Profile,Entry) and
            not Entry.Missing and (Entry.Kind='Live TV') then Category:=Entry.CategoryKey;
          Checked:=True;
        finally Database.Free;end;
        if Category<>'' then
        begin
          var Policy:=TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),Rule.SourceKey);
          try
            if Policy.MayAccess(Category) then
            begin
              var Guide:=TEPGStore.Create(Stopped);
              try Items:=Guide.Query(Rule.SourceKey,Rule.ChannelID,NowUTC,NowUTC+14*86400,1000);
              finally Guide.Free;end;
              Success:=True;
            end;
          finally Policy.Free;end;
        end;
      except Success:=False;end;
      TThread.ForceQueue(nil,TThreadProcedure(procedure
        begin
          if not Alive() then Exit;
          FRecordingSeriesPending:=False;FRecordingSeriesTask:=nil;
          if Cancel.Cancelled or not Checked or (Profile<>IPTVActiveProfile) then Exit;
          if Category='' then begin Jobs.BindSeriesRuleAuthorization(Rule.ID,False);Exit;end;
          var Policy:=TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),Rule.SourceKey);
          try
            var Permitted:=Policy.MayAccess(Category);
            Jobs.BindSeriesRuleAuthorization(Rule.ID,Permitted);
            if Permitted and Success then Jobs.ApplySeriesGuide(Rule.SourceKey,Rule.ChannelID,Items,NowUTC);
          finally Policy.Free;end;
        end));
    end);
  if FRecordingSeriesTask=nil then FRecordingSeriesPending:=False;
end;

procedure TFrmMain.ShowEPGRecordingRules;
begin
  EnsureIPTVRecordingJobs;
  if FIPTVRecordingJobs=nil then Exit;
  var Jobs:=FIPTVRecordingJobs;var Rules:=Jobs.SeriesRulesSnapshot;
  var Alive: TFunc<Boolean> := FPremiumAlive;var Profile:=IPTVActiveProfile;
  if Length(Rules)=0 then begin ShowOSD('Select a programme in IPTV to create an EPG recording rule.');Exit;end;
  var Work:=ScheduleIPTVTask('recording-series-manager:'+TGUID.NewGuid.ToString,tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Allowed:TArray<TRecordingSeriesRule>;var Categories:TArray<string>;
      try
        var Database:=TLibraryDatabase.Create(function:Boolean begin Result:=Cancel.Cancelled or not Alive();end);
        try
          for var Rule in Rules do
          begin
            if Cancel.Cancelled or not Alive() then Exit;
            if not Rule.Enabled then Continue;
            var Entry:TLibraryEntry;
            if not Database.FindItem(Rule.SourceKey,Rule.ItemKey,Profile,Entry) or
              Entry.Missing or (Entry.Kind<>'Live TV') then Continue;
            var Policy:=TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),Rule.SourceKey);
            try
              if Policy.MayAccess(Entry.CategoryKey) then
              begin Allowed:=Allowed+[Rule];Categories:=Categories+[Entry.CategoryKey];end;
            finally Policy.Free;end;
          end;
        finally Database.Free;end;
      except Allowed:=nil;Categories:=nil;end;
      TThread.ForceQueue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled or (Profile<>IPTVActiveProfile) then Exit;
          var Labels:TArray<string>;var Visible:TArray<Integer>;
          for var I:=0 to High(Allowed) do
          begin
            var Policy:=TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),Allowed[I].SourceKey);
            try
              if not Policy.MayAccess(Categories[I]) then Continue;
              Labels:=Labels+[Copy(Allowed[I].MatchTitle,1,120)+' | completed identities: '+
                IntToStr(Length(Allowed[I].CompletedEpisodes))];Visible:=Visible+[I];
            finally Policy.Free;end;
          end;
          if Length(Labels)=0 then begin ShowOSD('There are no accessible active EPG recording rules.');Exit;end;
          var Pick:=PlayerChooseSubtitle(Labels,'EPG recording rules (player stays open)');
          if not Alive() or (Pick<0) or (Pick>=Length(Visible)) or (Profile<>IPTVActiveProfile) then Exit;
          var Rule:=Allowed[Visible[Pick]];
          var Action:=PlayerChooseSubtitle(['Cancel future occurrences; keep active recording',
            'Cancel future and active occurrences'],'Cancel EPG recording rule');
          if not Alive() or (Action<0) or (Profile<>IPTVActiveProfile) then Exit;
          var Policy:=TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),Rule.SourceKey);
          try
            if Policy.MayAccess(Categories[Visible[Pick]]) and Jobs.CancelSeriesRule(Rule.ID,Action=1) then
              ShowOSD('EPG recording rule cancelled.');
          finally Policy.Free;end;
        end));
    end);
  if Work=nil then ShowOSD('The recording manager is busy. Try again shortly.');
end;

procedure TFrmMain.CancelBackgroundRecording(const ID:string);
begin
  var Alive: TFunc<Boolean> := FPremiumAlive;
  var Work:=ScheduleIPTVTask('recording-background-cancel:'+ID,tpForeground,
    procedure(const Cancel:IIPTVCancelToken)
    begin
      var Reason:string;var Success:=CancelIPTVBackgroundRecording(ID,Reason);
      TThread.ForceQueue(nil,TThreadProcedure(procedure
        begin
          if not Alive() or Cancel.Cancelled then Exit;
          if not Success then ShowOSD('Background recording cancellation: '+Reason);
        end));
    end);
  if Work=nil then ShowOSD('Background cancellation could not be queued; reopen recording jobs and cancel again.');
end;
