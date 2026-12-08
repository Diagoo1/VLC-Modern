unit IPTVDVRPlanner;

interface

uses System.SysUtils, IPTVDVRServiceConfig;

// One bounded, restricted-user service cycle: materialize consented rules,
// refresh bounded EPG data, then run at most one due native recorder. A fresh
// process runs the next cycle, so no process-lifetime task pool is restarted.
function RunIPTVDVRPlannerCycle(const Config:TIPTVDVRConfig;
  const Cancel:TFunc<Boolean>):Integer;

implementation

uses Winapi.Windows, System.Classes, System.IOUtils, System.DateUtils, System.Math, System.Hash,
  System.Generics.Collections, System.StrUtils, IPTVMediaJobs, IPTVLibraryDB,
  IPTVLibraryRuntime, IPTVLibraryServices, IPTVLibraryBackup, IPTVChannelPolicy,
  IPTVProviderSettings, IPTVPlaybackCore, IPTVProviders, IPTVBackgroundRecording,
  IPTVEPGStore, IPTVGuideSources, ProgrammeGuide, PlaylistSource,
  IPTVTaskScheduler;

function NowUTC:Int64;
begin Result:=DateTimeToUnix(TTimeZone.Local.ToUniversalTime(Now),True);end;

function ReserveNativeGuideRefresh(const Scope,ChannelID:string):Boolean;
begin
  // Service cycles use fresh processes. Persist the attempt time, including
  // failed/short provider schedules, so a 15-second planner cadence cannot
  // repeatedly fetch a provider which publishes only the next few hours.
  Result:=False;var DB:=TLibraryDatabase.Create;
  try
    var Key:='dvr-guide-attempt:'+THashSHA2.GetHashString(Scope+#0+ChannelID);
    var Current:=NowUTC;var Previous:=StrToInt64Def(DB.GetMeta(Key),0);
    if (Previous>0) and (Previous<=Current+86400) and (Current-Previous<900) then Exit;
    DB.SetMeta(Key,IntToStr(Current));Result:=True;
  finally DB.Free;end;
end;

function FindGrant(const Config:TIPTVDVRConfig;const ID:string;out Grant:TIPTVDVRGrant):Boolean;
begin
  Result:=False;Grant:=Default(TIPTVDVRGrant);
  for var G in Config.Grants do if G.ID=ID then begin Grant:=G;Exit(True);end;
end;

function GrantChannel(const Config:TIPTVDVRConfig;const G:TIPTVDVRGrant;
  out Entry:TLibraryEntry):Boolean;
begin
  Result:=False;Entry:=Default(TLibraryEntry);
  var DB:=TLibraryDatabase.Create;
  try
    if (DB.ActiveProfile<>Config.ProfileID) or
      not DB.FindItem(G.SourceKey,G.ItemKey,Config.ProfileID,Entry) or
      Entry.Missing or (Entry.Kind<>'Live TV') or (Entry.CategoryKey<>G.CategoryKey) or
      (Entry.ProviderID<>G.ProviderID) then Exit;
  finally DB.Free;end;
  var Policy:=TChannelPolicy.Create(IPTVCacheDirectory('channel-policy'),G.SourceKey);
  try Result:=Policy.MayAccess(Entry.CategoryKey);finally Policy.Free;end;
end;

function SameRule(const G:TIPTVDVRGrant;const Rule:TRecordingRule):Boolean;overload;
begin
  Result:=(G.Kind=dgRecurring) and Rule.Enabled and (G.ID=Rule.ID) and
    (G.Signature=IPTVDVRRuleSignature(Rule)) and (G.SourceKey=Rule.Template.SourceKey) and
    (G.ItemKey=Rule.Template.ItemKey) and SameText(G.Directory,ExpandFileName(Rule.Template.Directory));
end;
function SameRule(const G:TIPTVDVRGrant;const Rule:TRecordingSeriesRule):Boolean;overload;
begin
  Result:=(G.Kind=dgSeries) and Rule.Enabled and (G.ID=Rule.ID) and
    (G.Signature=IPTVDVRRuleSignature(Rule)) and (G.SourceKey=Rule.SourceKey) and
    (G.ItemKey=Rule.ItemKey) and SameText(G.Directory,ExpandFileName(Rule.Directory));
end;

function RunIPTVDVRPlannerCycle(const Config:TIPTVDVRConfig;const Cancel:TFunc<Boolean>):Integer;
begin
  Result:=3;var Jobs:IIPTVRecordingJobs;var LibraryLease:=False;var Error:string;
  var Executable:TFileStream:=nil;
  var Stop:TFunc<Boolean>:=function:Boolean
    begin Result:=(Assigned(Cancel) and Cancel()) or TFile.Exists(IPTVDVRStopPath(Config.ID));end;
  try
    try
      if not Config.Enabled or Stop() then Exit(0);
      Executable:=AcquireIPTVDVRExecutable(Config);
      LibraryLease:=AcquireIPTVLibraryReadSession(Error);
      if not LibraryLease then begin WriteIPTVDVRServiceStatus(Config.ID,'dvr-library-recovery-required');Exit(3);end;
      Jobs:=NewIPTVRecordingJobs;
      if Jobs.PersistenceError<>'' then begin WriteIPTVDVRServiceStatus(Config.ID,'dvr-gui-or-worker-owns-queue');Exit(5);end;
      var Authorized:=TDictionary<string,TIPTVDVRGrant>.Create;
      var Refreshed:=TDictionary<string,Boolean>.Create;
      try
        for var Rule in Jobs.RulesSnapshot do
        begin
          if Stop() then Exit(0);
          var Grant:TIPTVDVRGrant;var Entry:TLibraryEntry;
          var Allowed:=FindGrant(Config,Rule.ID,Grant) and SameRule(Grant,Rule) and GrantChannel(Config,Grant,Entry);
          Jobs.BindRecurringRuleAuthorization(Rule.ID,Allowed);
          if Allowed then Authorized.AddOrSetValue(Rule.ID,Grant);
        end;
        Jobs.MaterializeAuthorizedRecurring(NowUTC);
        for var Rule in Jobs.SeriesRulesSnapshot do
        begin
          if Stop() then Exit(0);
          var Grant:TIPTVDVRGrant;var Entry:TLibraryEntry;
          var Allowed:=FindGrant(Config,Rule.ID,Grant) and SameRule(Grant,Rule) and GrantChannel(Config,Grant,Entry);
          Jobs.BindSeriesRuleAuthorization(Rule.ID,Allowed);if not Allowed then Continue;
          Authorized.AddOrSetValue(Rule.ID,Grant);
          if Config.RefreshGuides and not Refreshed.ContainsKey(Grant.SourceKey) then
          begin
            Refreshed.Add(Grant.SourceKey,True);
            RefreshSavedIPTVGuides(Grant.SourceKey,Stop,Error);
          end;
          var Items:TArray<TProgramme>:=nil;
          var Store:=TEPGStore.Create(Stop);
          try Items:=Store.Query(Grant.SourceKey,Rule.ChannelID,NowUTC-3600,NowUTC+14*86400,1000);
          finally Store.Free;end;
          var LastEnd:Int64:=0;
          for var Item in Items do LastEnd:=Max(LastEnd,DateTimeToUnix(Item.EndUTC,True));
          if Config.RefreshGuides and (LastEnd<NowUTC+2*86400) and
            ReserveNativeGuideRefresh(Grant.SourceKey,Rule.ChannelID) then
          begin
            var Source,MAC:string;
            if ReadSavedIPTVSource(Grant.SourceKey,Source,MAC) then
            begin
              if MAC<>'' then ApplyStalkerDeviceProfile(Source,MAC);
              var Fresh:TArray<TProgramme>;
              if ReadProviderGuide(Source,IfThen(MAC<>'',Source,''),MAC,Entry.ProviderID,True,Stop,Fresh) then
              begin
                Store:=TEPGStore.Create(Stop);
                try
                  Store.StoreChannel(Grant.SourceKey,'native-provider',Rule.ChannelID,Fresh,0);
                  Items:=Store.Query(Grant.SourceKey,Rule.ChannelID,NowUTC-3600,NowUTC+14*86400,1000);
                finally Store.Free;end;
              end;
            end;
          end;
          // Narrow rule ID prevents one series grant authorizing or
          // materializing unrelated rules on the same source/channel.
          Jobs.ApplySeriesGuide(Grant.SourceKey,Rule.ChannelID,Items,NowUTC,Rule.ID);
        end;
        if Stop() then Exit(0);
        var Due:=Default(TRecordingPlan);var DueEntry:=Default(TLibraryEntry);
        for var Row in Jobs.Snapshot do
        begin
          var Grant:TIPTVDVRGrant;var Entry:TLibraryEntry;
          if not (Row.State in [rsScheduled,rsNeedsAuthorization]) or
            (Row.Plan.EndUTC<=NowUTC+2) or (Row.Plan.StartUTC>NowUTC+15) or
            not Authorized.TryGetValue(Row.Plan.RuleID,Grant) or
            (Row.Plan.SourceKey<>Grant.SourceKey) or (Row.Plan.ItemKey<>Grant.ItemKey) or
            not SameText(ExpandFileName(Row.Plan.Directory),Grant.Directory) or
            not GrantChannel(Config,Grant,Entry) then Continue;
          if (Due.ID='') or (Row.Plan.StartUTC<Due.StartUTC) then begin Due:=Row.Plan;DueEntry:=Entry;end;
        end;
        if Due.ID='' then begin WriteIPTVDVRServiceStatus(Config.ID,'dvr-waiting-for-next-programme');Exit(0);end;
        Due.Authorized:=True;
        if not PrepareIPTVBackgroundRecordingTicket(Due,DueEntry,Config.ProfileID,True,Error) then
        begin WriteIPTVDVRServiceStatus(Config.ID,'dvr-ticket-not-prepared');Exit(3);end;
        // The child must acquire its own exclusive queue writer. It reloads
        // and validates the exact plan/ticket after the handoff; a racing GUI
        // or Task Scheduler worker can win, but cannot duplicate a recording.
        Jobs:=nil;
        var NextCheck:UInt64:=0;var ConsentValid:=True;
        var ProcessStop:TFunc<Boolean>:=function:Boolean
          begin
            var Tick:=GetTickCount64;
            if Tick>=NextCheck then
            begin
              NextCheck:=Tick+2000;
              var Current:TIPTVDVRConfig;var Why:string;var G:TIPTVDVRGrant;var Original:TIPTVDVRGrant;
              ConsentValid:=ReadIPTVDVRConfiguration(Config.ID,Current,Why) and Current.Enabled and
                (Current.ProfileID=Config.ProfileID) and FindGrant(Current,Due.RuleID,G) and
                FindGrant(Config,Due.RuleID,Original) and (G.Signature=Original.Signature);
            end;
            Result:=Stop() or not ConsentValid;
          end;
        WriteIPTVDVRServiceStatus(Config.ID,'dvr-recording');
        // This is the only native recorder in the already restricted planner
        // process. Reusing its exact-ticket worker avoids nested Job objects on
        // Windows 7; that worker closes inputs/leases before this cycle exits.
        Result:=RunPreparedIPTVBackgroundRecording(Due.ID,ProcessStop,Error);
        if Result=0 then WriteIPTVDVRServiceStatus(Config.ID,'dvr-cycle-finished')
        else if Result=5 then WriteIPTVDVRServiceStatus(Config.ID,'dvr-gui-or-worker-owns-queue')
        else WriteIPTVDVRServiceStatus(Config.ID,'dvr-recording-failed',Result);
      finally Refreshed.Free;Authorized.Free;end;
    except
      on E:EAbort do Result:=0;
      on E:Exception do begin WriteIPTVDVRServiceStatus(Config.ID,'dvr-planner-failed');Result:=4;end;
    end;
  finally
    Jobs:=nil;Executable.Free;
    ShutdownIPTVTasks(INFINITE);
    if LibraryLease then ReleaseIPTVLibrarySession;
  end;
end;

end.
