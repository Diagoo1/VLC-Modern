unit IPTVMediaJobs;

interface

uses System.SysUtils, ProgrammeGuide;

type
  TRecordingState = (rsScheduled, rsStarting, rsRecording, rsStopping,
    rsComplete, rsFailed, rsCancelled, rsNeedsAuthorization);
  TRecordingPlan = record
    ID, SourceKey, ItemKey, Title, Directory, OutputPath, SeriesKey, BroadcastKey: string;
    StartUTC, EndUTC: Int64;
    RuleID: string;
    Authorized: Boolean; // Live policy authority; deliberately never persisted.
  end;
  TRecordingRule = record
    ID: string;
    Template: TRecordingPlan;
    Weekdays: Byte; // bit 0 Monday ... bit 6 Sunday; UTC calendar, explicit in UI.
    NextStartUTC: Int64;
    Enabled: Boolean;
  end;
  TRecordingSeriesRule = record
    ID,SourceKey,ItemKey,ChannelID,MatchTitle,Directory:string;
    PaddingBeforeSeconds,PaddingAfterSeconds:Integer;
    Enabled,NewEpisodesOnly,Authorized:Boolean;
    // Completed identities survive pruning the display's job history. This
    // bounded ledger never evicts an identity silently and records success
    // only after the recorder has closed and the output has been validated.
    CompletedEpisodes:TArray<string>;
  end;
  TRecordingStatus = record
    Plan: TRecordingPlan;
    State: TRecordingState;
    ReasonCode: string;
    StartAttempts: Integer;
  end;
  TRecordingStop = reference to procedure(const ID, Reason: string);
  // Controller-thread API. Callbacks start/stop an externally owned recorder;
  // they must not block on network I/O. Asynchronous completions return to the
  // controller thread before calling MarkStarted/Finish.
  IIPTVRecordingJobs = interface
    ['{A215C13A-02E8-4586-92BC-B0621B946510}']
    function Add(const Plan: TRecordingPlan): string;
    function AddRecurring(const Template:TRecordingPlan; Weekdays:Byte):string;
    function RulesSnapshot:TArray<TRecordingRule>;
    function CancelRule(const ID:string; StopActive:Boolean=False):Boolean;
    function AddSeriesRule(const Template:TRecordingPlan;const ChannelID,MatchTitle:string;
      NewEpisodesOnly:Boolean=True;PaddingBeforeSeconds:Integer=0;
      PaddingAfterSeconds:Integer=0):string;
    function SeriesRulesSnapshot:TArray<TRecordingSeriesRule>;
    function CancelSeriesRule(const ID:string;StopActive:Boolean=False):Boolean;
    procedure BindRecurringRuleAuthorization(const ID:string;Allowed:Boolean);
    procedure MaterializeAuthorizedRecurring(NowUTC:Int64);
    procedure BindSeriesRuleAuthorization(const ID:string;Allowed:Boolean);
    function ApplySeriesGuide(const SourceKey,ChannelID:string;
      const Items:TArray<TProgramme>;NowUTC:Int64;const OnlyRuleID:string=''):Integer;
    procedure BindAuthorization(const SourceKey: string; Allowed: Boolean);
    procedure BindJobAuthorization(const ID:string;Allowed:Boolean);
    function Snapshot: TArray<TRecordingStatus>;
    procedure Tick(NowUTC: Int64; const OnStart: TFunc<TRecordingPlan, Boolean>;
      const OnStop: TRecordingStop;const OnlyID:string='');
    function MarkStarted(const ID: string): Boolean;
    function Finish(const ID: string; Success: Boolean; const ReasonCode: string = ''): Boolean;
    function Cancel(const ID: string): Boolean;
    function RemoveFinished(const ID: string): Boolean;
    function HasPending: Boolean;
    function PersistenceError: string;
  end;

// Creates no worker or timer. Loading takes place only when explicitly invoked.
function NewIPTVRecordingJobs(const StatePath: string = ''): IIPTVRecordingJobs;
function NextRecordingOccurrence(FirstUTC,NotBeforeUTC:Int64; Weekdays:Byte):Int64;

implementation

uses Winapi.Windows, System.Classes, System.IOUtils, System.Hash, System.JSON,
  System.Generics.Collections, System.RegularExpressions, System.DateUtils,
  System.Character, System.Math, System.StrUtils, PlaylistSource, IPTVSecrets, IPTVPlaybackCore;

const MaxRecordingJobs = 128; MaxRecordingRules=32; MaxSeriesRules=32;
  MaxSeriesHistory=4096; MaxStateBytes = 1024*1024;

type
  TRecordingEntry = class
    Status: TRecordingStatus;
    Lease: IIPTVConnectionLease;
    NextTryUTC, StartDeadlineUTC: Int64;
    StopReason: string;
    StopSent: Boolean;
  end;
  TRecordingJobs = class(TInterfacedObject, IIPTVRecordingJobs)
  private
    FItems: TObjectList<TRecordingEntry>;
    FRules:TList<TRecordingRule>;
    FSeriesRules:TList<TRecordingSeriesRule>;
    FStatePath, FPersistenceError: string;
    FStateLease: THandle;
    FSaveDepth:Integer;
    FSavePending:Boolean;
    FStateValid:Boolean;
    FReacquireAt:UInt64;
    procedure MaterializeRules(NowUTC:Int64;AuthorizedOnly:Boolean=False);
    function Find(const ID: string): TRecordingEntry;
    procedure Save;
    procedure Load;
    procedure RequestStop(E: TRecordingEntry; const Reason: string);
    procedure RememberSeriesCompletion(const Plan:TRecordingPlan);
    function SeriesHistoryCount:Integer;
    function TryBecomeWriter:Boolean;
  public
    constructor Create(const StatePath: string);
    destructor Destroy; override;
    function Add(const Plan: TRecordingPlan): string;
    function AddRecurring(const Template:TRecordingPlan; Weekdays:Byte):string;
    function RulesSnapshot:TArray<TRecordingRule>;
    function CancelRule(const ID:string; StopActive:Boolean=False):Boolean;
    function AddSeriesRule(const Template:TRecordingPlan;const ChannelID,MatchTitle:string;
      NewEpisodesOnly:Boolean=True;PaddingBeforeSeconds:Integer=0;
      PaddingAfterSeconds:Integer=0):string;
    function SeriesRulesSnapshot:TArray<TRecordingSeriesRule>;
    function CancelSeriesRule(const ID:string;StopActive:Boolean=False):Boolean;
    procedure BindRecurringRuleAuthorization(const ID:string;Allowed:Boolean);
    procedure MaterializeAuthorizedRecurring(NowUTC:Int64);
    procedure BindSeriesRuleAuthorization(const ID:string;Allowed:Boolean);
    function ApplySeriesGuide(const SourceKey,ChannelID:string;
      const Items:TArray<TProgramme>;NowUTC:Int64;const OnlyRuleID:string=''):Integer;
    procedure BindAuthorization(const SourceKey: string; Allowed: Boolean);
    procedure BindJobAuthorization(const ID:string;Allowed:Boolean);
    function Snapshot: TArray<TRecordingStatus>;
    procedure Tick(NowUTC: Int64; const OnStart: TFunc<TRecordingPlan, Boolean>;
      const OnStop: TRecordingStop;const OnlyID:string='');
    function MarkStarted(const ID: string): Boolean;
    function Finish(const ID: string; Success: Boolean; const ReasonCode: string = ''): Boolean;
    function Cancel(const ID: string): Boolean;
    function RemoveFinished(const ID: string): Boolean;
    function HasPending: Boolean;
    function PersistenceError: string;
  end;

function ValidPlan(const P: TRecordingPlan): Boolean;
begin
  Result := (P.SourceKey<>'') and (Length(P.SourceKey)<=256) and
    (P.ItemKey<>'') and (Length(P.ItemKey)<=2048) and (Length(P.Title)<=512) and
    (Length(P.SeriesKey)<=256) and (Length(P.BroadcastKey)<=256) and
    (Length(P.Directory)<=32700) and TPath.IsPathRooted(P.Directory) and
    ((P.RuleID='') or TRegEx.IsMatch(P.RuleID,'\A[0-9a-f]{64}\z')) and
    (P.StartUTC>=0) and (P.EndUTC<=253402300799) and (P.EndUTC>P.StartUTC) and
    (P.EndUTC-P.StartUTC<=7*24*60*60);
end;

function SeriesTitle(const Text:string):string;
begin
  // This is the exact title selected by the user, with whitespace/case only
  // normalized. No punctuation removal, substring, transliteration or fuzzy
  // title matching can silently subscribe to another programme.
  var Builder:=TStringBuilder.Create;
  try
    var Space:=False;
    for var C in Trim(Text) do
      if TCharacter.IsWhiteSpace(C) then Space:=Builder.Length>0
      else
      begin
        if Space then Builder.Append(' ');
        Builder.Append(C);Space:=False;
      end;
    Result:=LowerCase(Builder.ToString);
  finally Builder.Free;end;
end;

function SeriesRuleID(const R:TRecordingSeriesRule):string;
begin
  Result:=THashSHA2.GetHashString('epg-rule'+#0+R.SourceKey+#0+R.ItemKey+#0+
    R.ChannelID+#0+SeriesTitle(R.MatchTitle));
end;

function ValidSeriesRule(const R:TRecordingSeriesRule):Boolean;
begin
  var P:=Default(TRecordingPlan);P.SourceKey:=R.SourceKey;P.ItemKey:=R.ItemKey;
  P.Title:=R.MatchTitle;P.Directory:=R.Directory;P.StartUTC:=0;P.EndUTC:=1;
  Result:=ValidPlan(P) and (R.ChannelID<>'') and (Length(R.ChannelID)<=512) and
    (SeriesTitle(R.MatchTitle)<>'') and not TRegEx.IsMatch(R.ChannelID,'[\x00-\x1f\x7f]') and
    not TRegEx.IsMatch(R.MatchTitle,'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]') and
    (R.PaddingBeforeSeconds>=0) and (R.PaddingBeforeSeconds<=3600) and
    (R.PaddingAfterSeconds>=0) and (R.PaddingAfterSeconds<=3600) and
    (Length(R.CompletedEpisodes)<=MaxSeriesHistory);
end;

function PlanID(const P: TRecordingPlan): string;
begin
  // A provider's exact broadcast identity permits series-rule deduplication
  // across repeated EPG refreshes. Titles are never used as an identity.
  if (P.RuleID<>'') and (P.SeriesKey='epg-series:'+P.RuleID) and (P.BroadcastKey<>'') then
    Exit(THashSHA2.GetHashString('epg-series'+#0+P.RuleID+#0+P.BroadcastKey));
  if P.RuleID<>'' then
    Exit(THashSHA2.GetHashString('repeat'+#0+P.RuleID+#0+IntToStr(P.StartUTC)));
  if P.BroadcastKey<>'' then
    Result := THashSHA2.GetHashString(P.SourceKey+#0+P.SeriesKey+#0+P.BroadcastKey)
  else Result := THashSHA2.GetHashString(P.SourceKey+#0+P.ItemKey+#0+IntToStr(P.StartUTC));
end;

function SafeReason(const Value, Fallback: string): string;
begin
  if TRegEx.IsMatch(Value,'\A[a-z0-9-]{1,64}\z') then Result:=Value else Result:=Fallback;
end;

function ValidRecordingFile(const Path: string): Boolean;
begin
  Result:=False;
  if not TFile.Exists(Path) then Exit;
  try
    var Input:=TFileStream.Create(Path,fmOpenRead or fmShareDenyWrite);
    try
      var Header:array[0..939] of Byte;
      if (Input.Size<SizeOf(Header)) or (Input.Size mod 188<>0) or
        (Input.Read(Header,SizeOf(Header))<>SizeOf(Header)) then Exit;
      for var I:=0 to 4 do if Header[I*188]<>$47 then Exit;
      Result:=True;
    finally Input.Free;end;
  except Result:=False;end;
end;

function NewIPTVRecordingJobs(const StatePath:string):IIPTVRecordingJobs;
begin Result:=TRecordingJobs.Create(StatePath);end;

constructor TRecordingJobs.Create(const StatePath:string);
begin
  inherited Create;
  FStateLease:=INVALID_HANDLE_VALUE;
  FStateValid:=True;
  FItems:=TObjectList<TRecordingEntry>.Create(True);
  FRules:=TList<TRecordingRule>.Create;
  FSeriesRules:=TList<TRecordingSeriesRule>.Create;
  if StatePath='' then FStatePath:=TPath.Combine(IPTVCacheDirectory('recording-jobs-v1'),'jobs.state')
  else
  begin
    if not TPath.IsPathRooted(StatePath) then raise EArgumentException.Create('Absolute recording state path required');
    FStatePath:=ExpandFileName(StatePath);
  end;
  try
    TDirectory.CreateDirectory(ExtractFileDir(FStatePath));
    FStateLease:=CreateFile(PChar(FStatePath+'.lock'),GENERIC_READ or GENERIC_WRITE,
      FILE_SHARE_READ,nil,OPEN_ALWAYS,FILE_ATTRIBUTE_NORMAL,0);
    if FStateLease=INVALID_HANDLE_VALUE then FPersistenceError:='Recording state is in use or not writable';
    FReacquireAt:=GetTickCount64+1000;
    Load;
  except FPersistenceError:='Recording state could not be opened';end;
end;

destructor TRecordingJobs.Destroy;
begin
  // The controller must stop its recorder before releasing this interface.
  // This unit never owns a player pointer or calls back during destruction.
  FSeriesRules.Free;FRules.Free;FItems.Free;
  if FStateLease<>INVALID_HANDLE_VALUE then CloseHandle(FStateLease);
  inherited;
end;

function TRecordingJobs.Find(const ID:string):TRecordingEntry;
begin
  Result:=nil;
  for var E in FItems do if E.Status.Plan.ID=ID then Exit(E);
end;

function TRecordingJobs.TryBecomeWriter:Boolean;
begin
  if FStateLease<>INVALID_HANDLE_VALUE then Exit(FStateValid);
  Result:=False;
  if GetTickCount64<FReacquireAt then Exit;
  FReacquireAt:=GetTickCount64+1000;
  try
    FStateLease:=CreateFile(PChar(FStatePath+'.lock'),GENERIC_READ or GENERIC_WRITE,
      FILE_SHARE_READ,nil,OPEN_ALWAYS,FILE_ATTRIBUTE_NORMAL,0);
    if FStateLease=INVALID_HANDLE_VALUE then Exit;
    // A headless writer may have completed/cancelled jobs while the GUI held
    // a read-only snapshot. Reload atomically on this controller thread. No
    // policy grant from that stale snapshot survives the ownership change.
    FItems.Clear;FRules.Clear;FSeriesRules.Clear;
    FPersistenceError:='';FSavePending:=False;FStateValid:=True;
    Load;Result:=FStateValid;
  except
    if FStateLease<>INVALID_HANDLE_VALUE then CloseHandle(FStateLease);
    FStateLease:=INVALID_HANDLE_VALUE;FPersistenceError:='Recording state could not be reopened';
  end;
end;

procedure TRecordingJobs.Load;
begin
  FStateValid:=True;
  if not TFile.Exists(FStatePath) then Exit;
  try
    if TFile.GetSize(FStatePath)>MaxStateBytes then raise EConvertError.Create('Recording state limit');
    var Data:=ProtectIPTVData(TFile.ReadAllBytes(FStatePath),False,MaxStateBytes);
    if Length(Data)=0 then
    begin
      if SetAsideLockedFile(FStatePath) then Exit;
      raise EConvertError.Create('Unreadable recording state');
    end;
    var Root:=TJSONObject.ParseJSONValue(TEncoding.UTF8.GetString(Data));
    try
      if not (Root is TJSONObject) or not ((Root.GetValue<string>('format','')='vlc-recording-jobs-1') or
        (Root.GetValue<string>('format','')='vlc-recording-jobs-2') or
        (Root.GetValue<string>('format','')='vlc-recording-jobs-3')) then
        raise EConvertError.Create('Invalid recording format');
      var Rows:=Root.FindValue('jobs');
      if not (Rows is TJSONArray) or (TJSONArray(Rows).Count>MaxRecordingJobs) then
        raise EConvertError.Create('Invalid recording rows');
      for var Row in TJSONArray(Rows) do
      begin
        if not (Row is TJSONObject) then raise EConvertError.Create('Invalid recording row');
        var P:=Default(TRecordingPlan);
        P.SourceKey:=Row.GetValue<string>('source','');P.ItemKey:=Row.GetValue<string>('item','');
        P.Title:=Row.GetValue<string>('title','');P.Directory:=Row.GetValue<string>('directory','');
        P.SeriesKey:=Row.GetValue<string>('series','');P.BroadcastKey:=Row.GetValue<string>('broadcast','');
        P.RuleID:=Row.GetValue<string>('rule','');
        P.StartUTC:=StrToInt64Def(Row.GetValue<string>('start',''),-1);
        P.EndUTC:=StrToInt64Def(Row.GetValue<string>('end',''),-1);
        if not ValidPlan(P) then raise EConvertError.Create('Invalid recording plan');
        P.ID:=PlanID(P);
        if Find(P.ID)<>nil then raise EConvertError.Create('Duplicate recording plan');
        P.OutputPath:=TPath.Combine(P.Directory,'iptv-'+P.ID+'.ts');
        var SavedState:=Row.GetValue<Integer>('state',-1);
        if (SavedState<Ord(Low(TRecordingState))) or (SavedState>Ord(High(TRecordingState))) then
          raise EConvertError.Create('Invalid recording state');
        var E:=TRecordingEntry.Create;
        E.Status.Plan:=P;
        E.Status.State:=rsNeedsAuthorization;
        E.Status.ReasonCode:='reconnect-source';
        if TRecordingState(SavedState) in [rsComplete,rsFailed,rsCancelled] then
        begin
          E.Status.State:=TRecordingState(SavedState);
          // A finished recording has no failure reason; a fallback code would
          // be shown as "could not finish" next to its Complete state.
          if E.Status.State=rsComplete then
            E.Status.ReasonCode:=SafeReason(Row.GetValue<string>('reason',''),'')
          else
            E.Status.ReasonCode:=SafeReason(Row.GetValue<string>('reason',''),'restored');
        end;
        FItems.Add(E);
      end;
      var Rules:=Root.FindValue('rules');
      if Rules<>nil then
      begin
        if not (Rules is TJSONArray) or (TJSONArray(Rules).Count>MaxRecordingRules) then
          raise EConvertError.Create('Invalid recording rules');
        for var Row in TJSONArray(Rules) do
        begin
          if not (Row is TJSONObject) then raise EConvertError.Create('Invalid recording rule');
          var R:=Default(TRecordingRule);
          R.ID:=Row.GetValue<string>('id','');R.Template.SourceKey:=Row.GetValue<string>('source','');
          R.Template.ItemKey:=Row.GetValue<string>('item','');R.Template.Title:=Row.GetValue<string>('title','');
          R.Template.Directory:=Row.GetValue<string>('directory','');
          R.Template.StartUTC:=StrToInt64Def(Row.GetValue<string>('start',''),-1);
          R.Template.EndUTC:=StrToInt64Def(Row.GetValue<string>('end',''),-1);
          R.NextStartUTC:=StrToInt64Def(Row.GetValue<string>('next',''),-1);
          var Mask:=Row.GetValue<Integer>('weekdays',0);
          if (Mask<1) or (Mask>127) or not TRegEx.IsMatch(R.ID,'\A[0-9a-f]{64}\z') or
            not ValidPlan(R.Template) or (R.Template.EndUTC-R.Template.StartUTC>86400) or
            (R.NextStartUTC<R.Template.StartUTC) or (R.NextStartUTC>253402300799) then
            raise EConvertError.Create('Invalid recording rule');
          for var Existing in FRules do if Existing.ID=R.ID then raise EConvertError.Create('Duplicate recording rule');
          R.Weekdays:=Mask;R.Template.RuleID:=R.ID;R.Enabled:=Row.GetValue<Boolean>('enabled',True);
          R.Template.Authorized:=False;FRules.Add(R);
        end;
      end;
      var Series:=Root.FindValue('series_rules');
      if Series<>nil then
      begin
        if not (Series is TJSONArray) or (TJSONArray(Series).Count>MaxSeriesRules) then
          raise EConvertError.Create('Invalid series rules');
        var HistoryCount:=0;
        for var Row in TJSONArray(Series) do
        begin
          if not (Row is TJSONObject) then raise EConvertError.Create('Invalid series rule');
          var R:=Default(TRecordingSeriesRule);
          R.ID:=Row.GetValue<string>('id','');R.SourceKey:=Row.GetValue<string>('source','');
          R.ItemKey:=Row.GetValue<string>('item','');R.ChannelID:=Row.GetValue<string>('channel','');
          R.MatchTitle:=Row.GetValue<string>('title','');R.Directory:=Row.GetValue<string>('directory','');
          R.Enabled:=Row.GetValue<Boolean>('enabled',False);
          R.NewEpisodesOnly:=Row.GetValue<Boolean>('new_episodes_only',True);
          R.PaddingBeforeSeconds:=Row.GetValue<Integer>('padding_before',0);
          R.PaddingAfterSeconds:=Row.GetValue<Integer>('padding_after',0);
          R.Authorized:=False;
          if not ValidSeriesRule(R) or (R.ID<>SeriesRuleID(R)) then
            raise EConvertError.Create('Invalid series rule');
          for var Existing in FSeriesRules do
            if Existing.ID=R.ID then raise EConvertError.Create('Duplicate series rule');
          var Completed:=Row.FindValue('completed');
          if not (Completed is TJSONArray) then raise EConvertError.Create('Invalid series history');
          if TJSONArray(Completed).Count>MaxSeriesHistory-HistoryCount then
            raise EConvertError.Create('Series history limit');
          var Seen:=TDictionary<string,Boolean>.Create;
          try
            for var Key in TJSONArray(Completed) do
            begin
              if not (Key is TJSONString) or not TRegEx.IsMatch(Key.Value,'\A[0-9a-f]{64}\z') or
                Seen.ContainsKey(Key.Value) then raise EConvertError.Create('Invalid series history');
              Seen.Add(Key.Value,True);R.CompletedEpisodes:=R.CompletedEpisodes+[Key.Value];
              Inc(HistoryCount);
            end;
          finally Seen.Free;end;
          FSeriesRules.Add(R);
        end;
      end;
    finally Root.Free;end;
  except
    FStateValid:=False;
    FSeriesRules.Clear;FRules.Clear;FItems.Clear;
    FPersistenceError:='Saved recording plans could not be read';
  end;
end;

procedure TRecordingJobs.Save;
begin
  FSavePending:=True;
  if FSaveDepth>0 then Exit;
  if (FStateLease=INVALID_HANDLE_VALUE) or not FStateValid then Exit;
  try
    var Root:=TJSONObject.Create;
    try
      Root.AddPair('format','vlc-recording-jobs-3');
      var Rows:=TJSONArray.Create;Root.AddPair('jobs',Rows);
      for var E in FItems do
      begin
        var P:=E.Status.Plan;
        var Row:=TJSONObject.Create;Rows.AddElement(Row);
        Row.AddPair('source',P.SourceKey);Row.AddPair('item',P.ItemKey);
        Row.AddPair('title',P.Title);Row.AddPair('directory',P.Directory);
        Row.AddPair('series',P.SeriesKey);Row.AddPair('broadcast',P.BroadcastKey);
        Row.AddPair('rule',P.RuleID);
        Row.AddPair('start',IntToStr(P.StartUTC));Row.AddPair('end',IntToStr(P.EndUTC));
        Row.AddPair('state',TJSONNumber.Create(Ord(E.Status.State)));
        Row.AddPair('reason',E.Status.ReasonCode);
      end;
      var Rules:=TJSONArray.Create;Root.AddPair('rules',Rules);
      for var R in FRules do
      begin
        var Row:=TJSONObject.Create;Rules.AddElement(Row);
        Row.AddPair('id',R.ID);Row.AddPair('source',R.Template.SourceKey);Row.AddPair('item',R.Template.ItemKey);
        Row.AddPair('title',R.Template.Title);Row.AddPair('directory',R.Template.Directory);
        Row.AddPair('start',IntToStr(R.Template.StartUTC));Row.AddPair('end',IntToStr(R.Template.EndUTC));
        Row.AddPair('next',IntToStr(R.NextStartUTC));Row.AddPair('weekdays',TJSONNumber.Create(R.Weekdays));
        Row.AddPair('enabled',TJSONBool.Create(R.Enabled));
      end;
      var Series:=TJSONArray.Create;Root.AddPair('series_rules',Series);
      for var R in FSeriesRules do
      begin
        var Row:=TJSONObject.Create;Series.AddElement(Row);
        Row.AddPair('id',R.ID);Row.AddPair('source',R.SourceKey);Row.AddPair('item',R.ItemKey);
        Row.AddPair('channel',R.ChannelID);Row.AddPair('title',R.MatchTitle);Row.AddPair('directory',R.Directory);
        Row.AddPair('enabled',TJSONBool.Create(R.Enabled));
        Row.AddPair('new_episodes_only',TJSONBool.Create(R.NewEpisodesOnly));
        Row.AddPair('padding_before',TJSONNumber.Create(R.PaddingBeforeSeconds));
        Row.AddPair('padding_after',TJSONNumber.Create(R.PaddingAfterSeconds));
        var Completed:=TJSONArray.Create;Row.AddPair('completed',Completed);
        for var Key in R.CompletedEpisodes do Completed.Add(Key);
      end;
      var Data:=ProtectIPTVData(TEncoding.UTF8.GetBytes(Root.ToJSON),True,MaxStateBytes);
      if Length(Data)=0 then raise EConvertError.Create('Recording encryption failed');
      var Temp:=FStatePath+TGUID.NewGuid.ToString+'.tmp';
      try
        var Output:=TFileStream.Create(Temp,fmCreate);
        try
          Output.WriteBuffer(Data[0],Length(Data));
          if not FlushFileBuffers(Output.Handle) then RaiseLastOSError;
        finally Output.Free;end;
        if not MoveFileEx(PChar(Temp),PChar(FStatePath),MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then RaiseLastOSError;
        FPersistenceError:='';FSavePending:=False;
      finally if TFile.Exists(Temp) then TFile.Delete(Temp);end;
    finally Root.Free;end;
  except FPersistenceError:='Recording changes are in memory; state could not be saved';end;
end;

function NextRecordingOccurrence(FirstUTC,NotBeforeUTC:Int64; Weekdays:Byte):Int64;
var Candidate,Day:Int64; Weekday:Integer;
begin
  Result:=-1;
  if (FirstUTC<0) or (NotBeforeUTC<0) or (Weekdays=0) or (Weekdays>127) or
    (FirstUTC>253402300799) or (NotBeforeUTC>253402300799) then Exit;
  Candidate:=FirstUTC;
  if Candidate<NotBeforeUTC then
    Candidate:=Candidate+((NotBeforeUTC-Candidate+86399) div 86400)*86400;
  for var I:=0 to 6 do
  begin
    if Candidate>253402300799 then Exit;
    Day:=Candidate div 86400;Weekday:=(Day+3) mod 7; // 1970-01-01 is Thursday.
    if (Weekdays and (1 shl Weekday))<>0 then Exit(Candidate);
    Inc(Candidate,86400);
  end;
end;

function TRecordingJobs.AddRecurring(const Template:TRecordingPlan; Weekdays:Byte):string;
begin
  Result:='';
  if not TryBecomeWriter or not ValidPlan(Template) or
    (Template.EndUTC-Template.StartUTC>86400) or (Weekdays=0) or (Weekdays>127) then Exit;
  var R:=Default(TRecordingRule);R.Template:=Template;
  R.Template.Directory:=ExpandFileName(Template.Directory);R.Template.RuleID:='';
  R.Template.ID:='';R.Template.BroadcastKey:='';R.Template.OutputPath:='';
  R.ID:=THashSHA2.GetHashString(Template.SourceKey+#0+Template.ItemKey+#0+
    IntToStr(Template.StartUTC mod 86400)+#0+IntToStr(Template.EndUTC-Template.StartUTC)+#0+IntToStr(Weekdays));
  for var I:=0 to FRules.Count-1 do
    if FRules[I].ID=R.ID then
    begin
      var Existing:=FRules[I];Existing.Enabled:=True;Existing.Template.Authorized:=Template.Authorized;
      Existing.Template.Directory:=R.Template.Directory;Existing.Template.Title:=Template.Title;
      FRules[I]:=Existing;Save;Exit(Existing.ID);
    end;
  if FRules.Count>=MaxRecordingRules then Exit;
  R.Weekdays:=Weekdays;R.Enabled:=True;R.Template.RuleID:=R.ID;
  R.NextStartUTC:=NextRecordingOccurrence(Template.StartUTC,Template.StartUTC,Weekdays);
  if R.NextStartUTC<0 then Exit;
  FRules.Add(R);Save;Result:=R.ID;
end;

function TRecordingJobs.RulesSnapshot:TArray<TRecordingRule>;
begin Result:=FRules.ToArray;end;

function TRecordingJobs.CancelRule(const ID:string; StopActive:Boolean):Boolean;
begin
  Result:=False;
  if not TryBecomeWriter then Exit;
  for var I:=0 to FRules.Count-1 do
  begin
    var R:=FRules[I];if R.ID<>ID then Continue;
    R.Enabled:=False;FRules[I]:=R;Result:=True;
    for var E in FItems do
      if (E.Status.Plan.RuleID=ID) and
        (StopActive or (E.Status.State in [rsScheduled,rsNeedsAuthorization])) then Cancel(E.Status.Plan.ID);
    Save;Break;
  end;
end;

function TRecordingJobs.AddSeriesRule(const Template:TRecordingPlan;
  const ChannelID,MatchTitle:string;NewEpisodesOnly:Boolean;
  PaddingBeforeSeconds,PaddingAfterSeconds:Integer):string;
begin
  Result:='';
  if not TryBecomeWriter or not ValidPlan(Template) then Exit;
  var R:=Default(TRecordingSeriesRule);
  R.SourceKey:=Template.SourceKey;R.ItemKey:=Template.ItemKey;R.Directory:=Template.Directory;
  R.ChannelID:=ChannelID;R.MatchTitle:=Trim(MatchTitle);R.NewEpisodesOnly:=NewEpisodesOnly;
  R.PaddingBeforeSeconds:=PaddingBeforeSeconds;R.PaddingAfterSeconds:=PaddingAfterSeconds;
  R.Enabled:=True;R.Authorized:=Template.Authorized;
  if not ValidSeriesRule(R) then Exit;
  R.Directory:=ExpandFileName(R.Directory);R.ID:=SeriesRuleID(R);
  for var I:=0 to FSeriesRules.Count-1 do
    if FSeriesRules[I].ID=R.ID then
    begin
      R.CompletedEpisodes:=FSeriesRules[I].CompletedEpisodes;
      FSeriesRules[I]:=R;Save;Exit(R.ID);
    end;
  if FSeriesRules.Count>=MaxSeriesRules then Exit;
  FSeriesRules.Add(R);Save;Result:=R.ID;
end;

function TRecordingJobs.SeriesRulesSnapshot:TArray<TRecordingSeriesRule>;
begin
  Result:=FSeriesRules.ToArray;
  for var I:=0 to High(Result) do Result[I].CompletedEpisodes:=Copy(Result[I].CompletedEpisodes);
end;

function TRecordingJobs.CancelSeriesRule(const ID:string;StopActive:Boolean):Boolean;
begin
  Result:=False;
  if not TryBecomeWriter then Exit;
  for var I:=0 to FSeriesRules.Count-1 do
  begin
    var R:=FSeriesRules[I];if R.ID<>ID then Continue;
    R.Enabled:=False;FSeriesRules[I]:=R;Result:=True;
    for var E in FItems do
      if (E.Status.Plan.RuleID=ID) and
        (StopActive or (E.Status.State in [rsScheduled,rsNeedsAuthorization])) then Cancel(E.Status.Plan.ID);
    Save;Break;
  end;
end;

function TRecordingJobs.SeriesHistoryCount:Integer;
begin
  Result:=0;
  for var R in FSeriesRules do Inc(Result,Length(R.CompletedEpisodes));
end;

procedure TRecordingJobs.BindRecurringRuleAuthorization(const ID:string;Allowed:Boolean);
begin
  if not TryBecomeWriter then Exit;
  for var I:=0 to FRules.Count-1 do
  begin
    var R:=FRules[I];if R.ID<>ID then Continue;
    R.Template.Authorized:=Allowed;FRules[I]:=R;
    for var E in FItems do
      if (E.Status.Plan.RuleID=ID) and (E.Status.Plan.SeriesKey<>'epg-series:'+ID) then
        BindJobAuthorization(E.Status.Plan.ID,Allowed);
    Break;
  end;
end;

procedure TRecordingJobs.MaterializeAuthorizedRecurring(NowUTC:Int64);
begin
  if TryBecomeWriter and (NowUTC>=0) and (NowUTC<=253402300799-86400) then
    MaterializeRules(NowUTC,True);
end;

procedure TRecordingJobs.BindSeriesRuleAuthorization(const ID:string;Allowed:Boolean);
begin
  if not TryBecomeWriter then Exit;
  var Found:=False;
  for var I:=0 to FSeriesRules.Count-1 do
  begin
    var R:=FSeriesRules[I];if R.ID<>ID then Continue;
    R.Authorized:=Allowed;FSeriesRules[I]:=R;Found:=True;Break;
  end;
  if not Found then Exit;
  var Changed:=False;
  for var E in FItems do
    if (E.Status.Plan.RuleID=ID) and (E.Status.Plan.SeriesKey='epg-series:'+ID) and
      not (E.Status.State in [rsComplete,rsFailed,rsCancelled]) then
    begin
      E.Status.Plan.Authorized:=Allowed;
      if Allowed and (E.Status.State=rsNeedsAuthorization) then
      begin E.Status.State:=rsScheduled;E.Status.ReasonCode:='';Changed:=True;end
      else if not Allowed then
      begin
        if E.Status.State in [rsStarting,rsRecording] then RequestStop(E,'authorization-revoked')
        else if E.Status.State=rsScheduled then
        begin E.Status.State:=rsNeedsAuthorization;E.Status.ReasonCode:='reconnect-source';Changed:=True;end;
      end;
    end;
  if Changed then Save;
end;

procedure TRecordingJobs.RememberSeriesCompletion(const Plan:TRecordingPlan);
begin
  if (Plan.SeriesKey<>'epg-series:'+Plan.RuleID) or
    not TRegEx.IsMatch(Plan.BroadcastKey,'\A[0-9a-f]{64}\z') then Exit;
  for var I:=0 to FSeriesRules.Count-1 do
  begin
    var R:=FSeriesRules[I];if R.ID<>Plan.RuleID then Continue;
    for var Key in R.CompletedEpisodes do if Key=Plan.BroadcastKey then Exit;
    if SeriesHistoryCount>=MaxSeriesHistory then Exit;
    R.CompletedEpisodes:=R.CompletedEpisodes+[Plan.BroadcastKey];FSeriesRules[I]:=R;Exit;
  end;
end;

function TRecordingJobs.ApplySeriesGuide(const SourceKey,ChannelID:string;
  const Items:TArray<TProgramme>;NowUTC:Int64;const OnlyRuleID:string):Integer;
begin
  Result:=0;
  if not TryBecomeWriter or (Length(Items)>4096) or
    (NowUTC<0) or (NowUTC>253402300799-15*86400) then Exit;
  var HistoryFull:=False;
  Inc(FSaveDepth);
  try
  var HistoryCount:=SeriesHistoryCount;
  var Reserved:=0;
  for var E in FItems do
    if (E.Status.Plan.RuleID<>'') and (E.Status.Plan.SeriesKey='epg-series:'+E.Status.Plan.RuleID) and
      (E.Status.State in [rsScheduled,rsNeedsAuthorization,rsStarting,rsRecording,rsStopping]) then Inc(Reserved);
  for var R in FSeriesRules do
  begin
    if not R.Enabled or (R.SourceKey<>SourceKey) or (R.ChannelID<>ChannelID) or
      ((OnlyRuleID<>'') and (R.ID<>OnlyRuleID)) then Continue;
    var MatchTitle:=SeriesTitle(R.MatchTitle);
    var Completed:=TDictionary<string,Boolean>.Create;
    var Observed:=TDictionary<string,Int64>.Create;
    try
      for var Key in R.CompletedEpisodes do Completed.AddOrSetValue(Key,True);
      for var Programme in Items do
      begin
        if (Length(Programme.Title)>512) or (Length(Programme.EpisodeID)>1024) or
          (Length(Programme.EpisodeSystem)>128) or
          (SeriesTitle(Programme.Title)<>MatchTitle) then Continue;
        var Starts,Ends:Int64;
        try
          Starts:=DateTimeToUnix(Programme.StartUTC,True);Ends:=DateTimeToUnix(Programme.EndUTC,True);
        except Continue;end;
        if (Starts<0) or (Ends<=Starts) or (Ends-Starts>86400) or
          (Ends<=NowUTC) or (Starts>NowUTC+14*86400) then Continue;
        var Broadcast:string;
        if R.NewEpisodesOnly and (Programme.EpisodeID<>'') and (Programme.EpisodeSystem<>'') then
          Broadcast:=THashSHA2.GetHashString('episode'+#0+Programme.EpisodeSystem+#0+Programme.EpisodeID)
        else
          // Missing episode identity permits exact-airing deduplication only.
          // The title is a user rule predicate, never a fabricated episode ID.
          Broadcast:=THashSHA2.GetHashString('airing'+#0+ChannelID+#0+IntToStr(Starts));
        if Completed.ContainsKey(Broadcast) then Continue;
        var Earlier:Int64;
        if Observed.TryGetValue(Broadcast,Earlier) and (Earlier<=Starts) then Continue;
        Observed.AddOrSetValue(Broadcast,Starts);
        var P:=Default(TRecordingPlan);
        P.SourceKey:=R.SourceKey;P.ItemKey:=R.ItemKey;P.Title:=Programme.Title;P.Directory:=R.Directory;
        P.StartUTC:=Max(NowUTC,Max(Int64(0),Starts-R.PaddingBeforeSeconds));
        P.EndUTC:=Ends+R.PaddingAfterSeconds;P.Authorized:=R.Authorized;
        P.RuleID:=R.ID;P.SeriesKey:='epg-series:'+R.ID;P.BroadcastKey:=Broadcast;
        if not ValidPlan(P) then Continue;
        var Existing:=Find(PlanID(P));
        if Existing<>nil then
        begin
          // A refreshed exact episode may move in the guide. Correct a future
          // schedule in place; never mutate an active native recorder's plan.
          if (Existing.Status.State in [rsScheduled,rsNeedsAuthorization]) and
            (Existing.Status.Plan.StartUTC>NowUTC) and (Starts>NowUTC) then
          begin
            if (Existing.Status.Plan.StartUTC<>P.StartUTC) or (Existing.Status.Plan.EndUTC<>P.EndUTC) then
            begin
              Existing.Status.Plan.StartUTC:=P.StartUTC;Existing.Status.Plan.EndUTC:=P.EndUTC;
              Existing.Status.Plan.Title:=P.Title;Save;
            end;
          end;
          Continue;
        end;
        // Preserve deduplication rather than silently discard old completed
        // identities. The cap is explicit; no unbounded in-memory programme DB.
        if HistoryCount+Reserved>=MaxSeriesHistory then
        begin HistoryFull:=True;Exit;end;
        if FItems.Count>=MaxRecordingJobs then
          for var J:=0 to FItems.Count-1 do
            if (FItems[J].Status.Plan.RuleID<>'') and
              (FItems[J].Status.State in [rsComplete,rsFailed,rsCancelled]) then
            begin FItems.Delete(J);Break;end;
        if Add(P)<>'' then begin Inc(Result);Inc(Reserved);end;
      end;
    finally Observed.Free;Completed.Free;end;
  end;
  finally
    Dec(FSaveDepth);
    if (FSaveDepth=0) and FSavePending then Save;
    if HistoryFull then FPersistenceError:='Series episode history reached its bounded capacity';
  end;
end;

procedure TRecordingJobs.MaterializeRules(NowUTC:Int64;AuthorizedOnly:Boolean);
begin
  for var I:=0 to FRules.Count-1 do
  begin
    var R:=FRules[I];if not R.Enabled or (AuthorizedOnly and not R.Template.Authorized) then Continue;
    var ExistingFuture:=False;
    for var E in FItems do
      if (E.Status.Plan.RuleID=R.ID) and not (E.Status.State in [rsComplete,rsFailed,rsCancelled]) then
      begin ExistingFuture:=True;Break;end;
    if ExistingFuture then Continue;
    var Duration:=R.Template.EndUTC-R.Template.StartUTC;
    // Retain an in-progress occurrence while its end is in the future; skip
    // missed windows rather than recording a historical time on the live feed.
    var LowerBound:=NowUTC-Duration+1;if LowerBound<0 then LowerBound:=0;
    if LowerBound<R.NextStartUTC then LowerBound:=R.NextStartUTC;
    var Starts:=NextRecordingOccurrence(R.Template.StartUTC,LowerBound,R.Weekdays);
    if (Starts<0) or (Starts+Duration>253402300799) then
    begin R.Enabled:=False;FRules[I]:=R;Save;Continue;end;
    // Bound metadata indefinitely without deleting recordings on disk. Only
    // terminal occurrences of recurring rules are pruned; manual plans remain.
    if FItems.Count>=MaxRecordingJobs then
      for var J:=0 to FItems.Count-1 do
        if (FItems[J].Status.Plan.RuleID<>'') and
          (FItems[J].Status.State in [rsComplete,rsFailed,rsCancelled]) then
        begin FItems.Delete(J);Break;end;
    var P:=R.Template;P.StartUTC:=Starts;P.EndUTC:=Starts+Duration;
    if Add(P)<>'' then
    begin R.NextStartUTC:=Starts+86400;FRules[I]:=R;Save;end;
  end;
end;

function TRecordingJobs.Add(const Plan:TRecordingPlan):string;
begin
  Result:='';
  if not TryBecomeWriter or not ValidPlan(Plan) then Exit;
  var P:=Plan;P.ID:=PlanID(P);
  if Find(P.ID)<>nil then Exit(P.ID);
  if FItems.Count>=MaxRecordingJobs then Exit;
  P.Directory:=ExpandFileName(P.Directory);
  P.OutputPath:=TPath.Combine(P.Directory,'iptv-'+P.ID+'.ts');
  var E:=TRecordingEntry.Create;
  E.Status.Plan:=P;
  if P.Authorized then E.Status.State:=rsScheduled else E.Status.State:=rsNeedsAuthorization;
  FItems.Add(E);Result:=P.ID;Save;
end;

procedure TRecordingJobs.RequestStop(E:TRecordingEntry;const Reason:string);
begin
  if E.Status.State=rsStopping then Exit;
  E.Status.State:=rsStopping;E.StopReason:=Reason;E.StopSent:=False;
  E.NextTryUTC:=0;Save;
end;

procedure TRecordingJobs.BindAuthorization(const SourceKey:string;Allowed:Boolean);
begin
  if not TryBecomeWriter then Exit;
  var Changed:=False;
  for var I:=0 to FSeriesRules.Count-1 do
  begin
    var R:=FSeriesRules[I];
    if R.SourceKey=SourceKey then begin R.Authorized:=Allowed;FSeriesRules[I]:=R;end;
  end;
  for var I:=0 to FRules.Count-1 do
  begin
    var R:=FRules[I];
    if R.Template.SourceKey=SourceKey then begin R.Template.Authorized:=Allowed;FRules[I]:=R;end;
  end;
  for var E in FItems do
    if (E.Status.Plan.SourceKey=SourceKey) and
      not (E.Status.State in [rsComplete,rsFailed,rsCancelled]) then
    begin
      E.Status.Plan.Authorized:=Allowed;
      if Allowed and (E.Status.State=rsNeedsAuthorization) then
      begin E.Status.State:=rsScheduled;E.Status.ReasonCode:='';Changed:=True;end
      else if not Allowed then
      begin
        if E.Status.State in [rsStarting,rsRecording] then RequestStop(E,'authorization-revoked')
        else if E.Status.State=rsScheduled then
        begin E.Status.State:=rsNeedsAuthorization;E.Status.ReasonCode:='reconnect-source';Changed:=True;end;
      end;
    end;
  if Changed then Save;
end;

function TRecordingJobs.Snapshot:TArray<TRecordingStatus>;
begin
  SetLength(Result,FItems.Count);
  for var I:=0 to FItems.Count-1 do Result[I]:=FItems[I].Status;
end;

procedure TRecordingJobs.BindJobAuthorization(const ID:string;Allowed:Boolean);
begin
  if not TryBecomeWriter then Exit;
  var E:=Find(ID);
  if (E=nil) or (E.Status.State in [rsComplete,rsFailed,rsCancelled]) then Exit;
  E.Status.Plan.Authorized:=Allowed;
  if Allowed and (E.Status.State=rsNeedsAuthorization) then
  begin E.Status.State:=rsScheduled;E.Status.ReasonCode:='';Save;end
  else if not Allowed then
  begin
    if E.Status.State in [rsStarting,rsRecording] then RequestStop(E,'authorization-revoked')
    else if E.Status.State=rsScheduled then
    begin E.Status.State:=rsNeedsAuthorization;E.Status.ReasonCode:='reconnect-source';Save;end;
  end;
end;

procedure TRecordingJobs.Tick(NowUTC:Int64;const OnStart:TFunc<TRecordingPlan,Boolean>;
  const OnStop:TRecordingStop;const OnlyID:string);
begin
  if (NowUTC<0) or not Assigned(OnStart) or not Assigned(OnStop) then Exit;
  if (OnlyID<>'') and not TRegEx.IsMatch(OnlyID,'\A[0-9a-f]{64}\z') then Exit;
  if not TryBecomeWriter then Exit; // never run a second writer's schedule.
  if OnlyID='' then MaterializeRules(NowUTC);
  for var E in FItems do
  begin
    // A scheduled background process is authorized for exactly one ticket.
    // Other jobs are neither expired, started, stopped nor granted a lease.
    if (OnlyID<>'') and (E.Status.Plan.ID<>OnlyID) then Continue;
    if (E.Status.State in [rsScheduled,rsNeedsAuthorization]) and (NowUTC>=E.Status.Plan.EndUTC) then
    begin E.Status.State:=rsFailed;E.Status.ReasonCode:='missed-recording-window';Save;Continue;end;
    if (E.Status.State in [rsStarting,rsRecording]) and (NowUTC>=E.Status.Plan.EndUTC) then
      RequestStop(E,'scheduled-end')
    else if (E.Status.State=rsStarting) and (NowUTC>=E.StartDeadlineUTC) then
      RequestStop(E,'start-timeout');
    if (E.Status.State=rsStopping) and not E.StopSent and (NowUTC>=E.NextTryUTC) then
    begin
      E.StopSent:=True;
      try OnStop(E.Status.Plan.ID,E.StopReason);
      except E.StopSent:=False;E.NextTryUTC:=NowUTC+5;end;
      Continue;
    end;
    if (E.Status.State<>rsScheduled) or not E.Status.Plan.Authorized or
      (NowUTC<E.Status.Plan.StartUTC) or (NowUTC<E.NextTryUTC) then Continue;
    // No hidden stream: a recording must reserve the same account budget as
    // playback/download. Busy accounts keep their plan until its window ends.
    E.Lease:=TryAcquireIPTVConnection(E.Status.Plan.SourceKey,'record:'+E.Status.Plan.ID);
    if E.Lease=nil then
    begin E.NextTryUTC:=NowUTC+5;E.Status.ReasonCode:='connection-budget-busy';Continue;end;
    E.Status.State:=rsStarting;E.StartDeadlineUTC:=NowUTC+30;
    E.Status.ReasonCode:='';Inc(E.Status.StartAttempts);
    var Started:=False;
    try Started:=OnStart(E.Status.Plan);
    except RequestStop(E,'start-callback-failed');Continue;end;
    if not Started and (E.Status.State=rsStarting) then
    begin
      E.Status.State:=rsScheduled;E.Lease:=nil;E.NextTryUTC:=NowUTC+5;
      E.Status.ReasonCode:='recorder-busy';
    end
    else if Started and (E.Status.State=rsStarting) then Save;
  end;
end;

function TRecordingJobs.MarkStarted(const ID:string):Boolean;
begin
  var E:=Find(ID);
  Result:=(E<>nil) and (E.Status.State=rsStarting) and E.Status.Plan.Authorized and (E.Lease<>nil);
  if not Result then Exit; // Caller must discard/stop its stale asynchronous start.
  E.Status.State:=rsRecording;E.Status.ReasonCode:='';Save;
end;

function TRecordingJobs.Finish(const ID:string;Success:Boolean;const ReasonCode:string):Boolean;
begin
  var E:=Find(ID);
  Result:=(E<>nil) and (E.Status.State in [rsStarting,rsRecording,rsStopping]);
  if not Result then Exit;
  if E.StopReason='cancelled' then
  begin E.Status.State:=rsCancelled;E.Status.ReasonCode:='cancelled';end
  else if Success and ValidRecordingFile(E.Status.Plan.OutputPath) then
  begin
    E.Status.State:=rsComplete;E.Status.ReasonCode:='';
    RememberSeriesCompletion(E.Status.Plan);
  end
  else
  begin E.Status.State:=rsFailed;E.Status.ReasonCode:=SafeReason(ReasonCode,'recording-incomplete');end;
  E.Lease:=nil;Save;
end;

function TRecordingJobs.Cancel(const ID:string):Boolean;
begin
  Result:=False;if not TryBecomeWriter then Exit;
  var E:=Find(ID);
  Result:=(E<>nil) and not (E.Status.State in [rsComplete,rsFailed,rsCancelled]);
  if not Result then Exit;
  if E.Status.State in [rsStarting,rsRecording,rsStopping] then
  begin
    E.StopReason:='cancelled';
    if E.Status.State<>rsStopping then RequestStop(E,'cancelled');
  end
  else begin E.Status.State:=rsCancelled;E.Status.ReasonCode:='cancelled';E.Lease:=nil;Save;end;
end;

function TRecordingJobs.RemoveFinished(const ID:string):Boolean;
begin
  Result:=False;if not TryBecomeWriter then Exit;
  var E:=Find(ID);
  Result:=(E<>nil) and (E.Status.State in [rsComplete,rsFailed,rsCancelled]);
  if Result then begin FItems.Remove(E);Save;end;
end;

function TRecordingJobs.HasPending:Boolean;
begin
  Result:=False;
  for var R in FRules do if R.Enabled then Exit(True);
  for var R in FSeriesRules do if R.Enabled then Exit(True);
  for var E in FItems do
    if E.Status.State in [rsScheduled,rsStarting,rsRecording,rsStopping] then Exit(True);
end;

function TRecordingJobs.PersistenceError:string;
begin Result:=FPersistenceError;end;

end.
